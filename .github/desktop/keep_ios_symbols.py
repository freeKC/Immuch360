#!/usr/bin/env python3
"""The symbols of an iOS build: the dSYMs of the archive an IPA is exported from, kept beside it, so that a crash log
of that build can be read to the function and the line.

The paid iOS build (codemagic.yaml, workflow ios-testflight) archives the app with xcodebuild and exports the IPA from
that archive. Until build 48 (3.4.10) only the IPA and the xcodebuild log were kept: the dSYMs of the app's executable
(<App>.app.dSYM), of the Dart code (App.framework.dSYM) and of the frameworks stayed on the build machine, so the
rejection of 3.4.10 ("The app crashed after the initial launch") could not have been read even with a crash log. This
script keeps them. It reads the archive only: how the app is compiled, linked, stripped, signed and exported does not
change.

  keep_ios_symbols.py keep --archives DIR --out DIR [--commit SHA]
      DIR holds one .xcarchive (or is one; xcode-project build-ipa writes mobile/build/ios/xcarchive/Runner_*.xcarchive).
      Writes to OUT, named by the app, its version and its build number (from the archive's Info.plist):
        <App>-<version>-<build>-dSYMs.zip           every dSYM of the archive, under dSYMs/
        <App>-<version>-<build>-xcarchive-Info.plist the archive's Info.plist
        <App>-<version>-<build>-symbols.json         the UUID of each binary of the app and the dSYM that matches it
      Fails when the dSYM of the app's executable or of App.framework is missing, or when its UUID is not the one of
      its binary in the archive; a framework or extension without a dSYM is named, without failing.
  keep_ios_symbols.py verify --dsyms ZIP --ipa IPA
      The UUIDs of the binaries of an IPA against the dSYMs of a kept zip: fails when the app's executable or
      App.framework has no dSYM of its UUID (the IPA is not of the archive the symbols come from).
  keep_ios_symbols.py macho FILE [--member PATH]
      The load commands of a Mach-O file, or of the member PATH of a zip (an IPA), as JSON: UUID, the kinds of load
      commands, linked libraries, rpaths, minimum OS, SDK, entry point, size of __TEXT,__text.
  keep_ios_symbols.py compare-macho A.json B.json
      Two of those: the same linked libraries, rpaths, minimum OS, SDK and kinds of load commands, the UUID and the
      code signature left aside (an unsigned build against a signed one).
  keep_ios_symbols.py check-codemagic [--codemagic FILE]
      codemagic.yaml keeps them: in the workflow ios-testflight a step runs "keep_ios_symbols.py keep" on the
      archive folder of build-ipa after the step "Signed archive and IPA", the artifacts name its OUT folder, and no
      build command carries --split-debug-info or --obfuscate (the symbols are kept, the code is built as before).

Only the standard library: it runs on the Codemagic and GitHub macOS machines and in the tests on Linux.
"""
from __future__ import annotations

import argparse
import fnmatch
import json
import pathlib
import plistlib
import re
import struct
import sys
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
CODEMAGIC = ROOT / 'codemagic.yaml'
WORKFLOW = 'ios-testflight'
ARCHIVE_STEP = 'Signed archive and IPA'
# Where xcode-project build-ipa writes the archive when run from mobile/ (its default --archive-directory)
ARCHIVE_DIR = 'mobile/build/ios/xcarchive'
OUT_DIR = 'mobile/build/ios/symbols'

MH_MAGIC_64 = 0xFEEDFACF
MH_MAGIC = 0xFEEDFACE
FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF
CPU_ARM64 = 0x0100000C
LC_NAMES = {
    0x1: 'LC_SEGMENT', 0x2: 'LC_SYMTAB', 0xB: 'LC_DYSYMTAB', 0xC: 'LC_LOAD_DYLIB', 0xD: 'LC_ID_DYLIB',
    0xE: 'LC_LOAD_DYLINKER', 0x19: 'LC_SEGMENT_64', 0x1B: 'LC_UUID', 0x1D: 'LC_CODE_SIGNATURE',
    0x1E: 'LC_SEGMENT_SPLIT_INFO', 0x20: 'LC_LAZY_LOAD_DYLIB', 0x21: 'LC_ENCRYPTION_INFO', 0x22: 'LC_DYLD_INFO',
    0x80000022: 'LC_DYLD_INFO_ONLY', 0x24: 'LC_VERSION_MIN_MACOSX', 0x25: 'LC_VERSION_MIN_IPHONEOS',
    0x26: 'LC_FUNCTION_STARTS', 0x29: 'LC_DATA_IN_CODE', 0x2A: 'LC_SOURCE_VERSION', 0x2C: 'LC_ENCRYPTION_INFO_64',
    0x2F: 'LC_VERSION_MIN_TVOS', 0x31: 'LC_NOTE', 0x32: 'LC_BUILD_VERSION', 0x80000018: 'LC_LOAD_WEAK_DYLIB',
    0x8000001C: 'LC_RPATH', 0x8000001F: 'LC_REEXPORT_DYLIB', 0x80000023: 'LC_LOAD_UPWARD_DYLIB',
    0x80000028: 'LC_MAIN', 0x80000033: 'LC_DYLD_EXPORTS_TRIE', 0x80000034: 'LC_DYLD_CHAINED_FIXUPS',
    0x35: 'LC_FILESET_ENTRY', 0x36: 'LC_ATOM_INFO',
}
DYLIB_COMMANDS = {'LC_LOAD_DYLIB', 'LC_LOAD_WEAK_DYLIB', 'LC_REEXPORT_DYLIB', 'LC_LAZY_LOAD_DYLIB',
                  'LC_LOAD_UPWARD_DYLIB'}
# What an unsigned build of the same code may differ in from the signed one
NOT_COMPARED = {'LC_CODE_SIGNATURE'}


class Refused(Exception):
    pass


def say(text: str) -> None:
    print(text, flush=True)


# ---------------------------------------------------------------- Mach-O


def _version(value: int) -> str:
    return f'{value >> 16}.{(value >> 8) & 0xFF}.{value & 0xFF}'


def _slice_offset(handle) -> int | None:
    """The offset of the arm64 slice (or the only one) of a Mach-O file, or None when it is not one"""
    handle.seek(0)
    head = handle.read(8)
    if len(head) < 8:
        return None
    big = struct.unpack('>I', head[:4])[0]
    little = struct.unpack('<I', head[:4])[0]
    if little in (MH_MAGIC_64, MH_MAGIC):
        return 0
    if big in (FAT_MAGIC, FAT_MAGIC_64):
        count = struct.unpack('>I', head[4:8])[0]
        entry = 32 if big == FAT_MAGIC_64 else 20
        table = handle.read(count * entry)
        slices = []
        for index in range(count):
            row = table[index * entry:(index + 1) * entry]
            cpu = struct.unpack('>i', row[:4])[0] & 0xFFFFFFFF
            offset = struct.unpack('>Q', row[8:16])[0] if big == FAT_MAGIC_64 else struct.unpack('>I', row[8:12])[0]
            slices.append((cpu, offset))
        for cpu, offset in slices:
            if cpu == CPU_ARM64:
                return offset
        return slices[0][1] if slices else None
    return None


def read_macho(handle) -> dict | None:
    """The load commands of the arm64 slice of the Mach-O in the open binary file handle (seekable), or None"""
    base = _slice_offset(handle)
    if base is None:
        return None
    handle.seek(base)
    header = handle.read(32)
    magic = struct.unpack('<I', header[:4])[0]
    is64 = magic == MH_MAGIC_64
    _, cpu, _, filetype, ncmds, sizeofcmds = struct.unpack('<IiiIII', header[:24])
    handle.seek(base + (32 if is64 else 28))
    data = handle.read(sizeofcmds)
    info = {'cpu': 'arm64' if (cpu & 0xFFFFFFFF) == CPU_ARM64 else hex(cpu & 0xFFFFFFFF), 'filetype': filetype,
            'uuid': None, 'commands': [], 'dylibs': [], 'rpaths': [], 'id': None, 'platform': None,
            'minos': None, 'sdk': None, 'entryoff': None, 'text_size': None}
    offset = 0
    for _ in range(ncmds):
        if offset + 8 > len(data):
            break
        cmd, size = struct.unpack('<II', data[offset:offset + 8])
        body = data[offset:offset + size]
        name = LC_NAMES.get(cmd, hex(cmd))
        info['commands'].append(name)
        if name == 'LC_UUID':
            raw = body[8:24]
            hexed = raw.hex().upper()
            info['uuid'] = f'{hexed[:8]}-{hexed[8:12]}-{hexed[12:16]}-{hexed[16:20]}-{hexed[20:]}'
        elif name in DYLIB_COMMANDS or name == 'LC_ID_DYLIB':
            start = struct.unpack('<I', body[8:12])[0]
            text = body[start:].split(b'\0', 1)[0].decode('utf-8', 'replace')
            if name == 'LC_ID_DYLIB':
                info['id'] = text
            else:
                info['dylibs'].append({'kind': name, 'name': text})
        elif name == 'LC_RPATH':
            start = struct.unpack('<I', body[8:12])[0]
            info['rpaths'].append(body[start:].split(b'\0', 1)[0].decode('utf-8', 'replace'))
        elif name == 'LC_BUILD_VERSION':
            platform, minos, sdk = struct.unpack('<III', body[8:20])
            info['platform'], info['minos'], info['sdk'] = platform, _version(minos), _version(sdk)
        elif name == 'LC_VERSION_MIN_IPHONEOS':
            minos, sdk = struct.unpack('<II', body[8:16])
            info['minos'], info['sdk'] = _version(minos), _version(sdk)
        elif name == 'LC_MAIN':
            info['entryoff'] = struct.unpack('<Q', body[8:16])[0]
        elif name == 'LC_SEGMENT_64' and body[8:24].rstrip(b'\0') == b'__TEXT':
            nsects = struct.unpack('<I', body[64:68])[0]
            for index in range(nsects):
                section = body[72 + index * 80:72 + (index + 1) * 80]
                if section[:16].rstrip(b'\0') == b'__text':
                    info['text_size'] = struct.unpack('<Q', section[40:48])[0]
        offset += size
    return info


def macho_file(path: pathlib.Path) -> dict | None:
    try:
        with open(path, 'rb') as handle:
            return read_macho(handle)
    except OSError:
        return None


def macho_member(archive: zipfile.ZipFile, name: str) -> dict | None:
    with archive.open(name) as handle:
        return read_macho(handle)


# ---------------------------------------------------------------- the archive


def find_archive(folder: pathlib.Path) -> pathlib.Path:
    if folder.suffix == '.xcarchive' and folder.is_dir():
        return folder
    found = sorted(path for path in folder.glob('*.xcarchive') if path.is_dir()) if folder.is_dir() else []
    if not found:
        raise Refused(f'no .xcarchive in {folder}: the archive step did not run, or wrote it elsewhere')
    if len(found) > 1:
        raise Refused(f'{len(found)} archives in {folder} ({", ".join(path.name for path in found)}): which one the '
                      f'IPA came from is not known')
    return found[0]


def app_binaries(app: pathlib.Path) -> dict:
    """The executables of an .app folder: its own, those of its frameworks and app extensions, its dylibs; by their
    path in the app"""
    def executable(bundle: pathlib.Path) -> pathlib.Path | None:
        plist = bundle / 'Info.plist'
        if plist.is_file():
            with open(plist, 'rb') as handle:
                name = plistlib.load(handle).get('CFBundleExecutable')
            if name and (bundle / name).is_file():
                return bundle / name
        guess = bundle / bundle.stem
        return guess if guess.is_file() else None

    found = {}
    main = executable(app)
    if main:
        found[main.relative_to(app).as_posix()] = main
    for bundle in sorted(list(app.glob('Frameworks/*.framework')) + list(app.glob('PlugIns/*.appex'))):
        binary = executable(bundle)
        if binary:
            found[binary.relative_to(app).as_posix()] = binary
    for dylib in sorted(app.glob('Frameworks/*.dylib')):
        found[dylib.relative_to(app).as_posix()] = dylib
    return found


def dsym_files(dsyms: pathlib.Path) -> dict:
    """The DWARF files of each dSYM of a folder: {dSYM name: [(path, uuid)]}"""
    found = {}
    for dsym in sorted(dsyms.glob('*.dSYM')):
        rows = []
        for dwarf in sorted((dsym / 'Contents' / 'Resources' / 'DWARF').glob('*')):
            info = macho_file(dwarf)
            if info and info['uuid']:
                rows.append((dwarf, info['uuid']))
        found[dsym.name] = rows
    return found


def required_dsyms(app_name: str, main: str) -> dict:
    """The binaries whose dSYM must be kept, by their path in the app, and the dSYM named for each"""
    return {main: f'{app_name}.app.dSYM', 'Frameworks/App.framework/App': 'App.framework.dSYM'}


def command_keep(args) -> int:
    archive = find_archive(pathlib.Path(args.archives))
    with open(archive / 'Info.plist', 'rb') as handle:
        info = plistlib.load(handle)
    properties = info.get('ApplicationProperties') or {}
    application = properties.get('ApplicationPath')
    version = properties.get('CFBundleShortVersionString')
    build = properties.get('CFBundleVersion')
    if not (application and version and build):
        raise Refused(f'{archive.name}/Info.plist has no ApplicationProperties with ApplicationPath, '
                      f'CFBundleShortVersionString and CFBundleVersion')
    app = archive / 'Products' / application
    if not app.is_dir():
        raise Refused(f'{archive.name}: no {application} under Products')
    app_name = app.stem
    say(f'archive: {archive.name}, {application}, version {version} build {build}')
    binaries = {rel: macho_file(path) for rel, path in app_binaries(app).items()}
    main = next(iter(binaries), None)
    if main is None:
        raise Refused(f'{application} has no executable')
    dsyms = dsym_files(archive / 'dSYMs')
    by_uuid = {uuid: name for name, rows in dsyms.items() for _, uuid in rows}
    problems = []
    rows = []
    required = required_dsyms(app_name, main)
    for rel, macho in binaries.items():
        uuid = macho['uuid'] if macho else None
        dsym = by_uuid.get(uuid) if uuid else None
        rows.append({'binary': rel, 'uuid': uuid, 'dsym': dsym})
        if dsym:
            say(f'{rel}: UUID {uuid}, {dsym}')
        else:
            say(f'{rel}: UUID {uuid}, no dSYM in the archive')
        if rel in required:
            wanted = required[rel]
            if wanted not in dsyms:
                problems.append(f'no {wanted} in {archive.name}/dSYMs: the {"Dart code" if rel.endswith("/App") else "app executable"} '
                                f'{rel} could not be symbolicated')
            elif dsym != wanted:
                theirs = ', '.join(uuid for _, uuid in dsyms[wanted]) or 'none'
                problems.append(f'{wanted} has UUID {theirs}, the binary {rel} has {uuid}: not the symbols of this '
                                f'build')
    for name, entries in dsyms.items():
        for _, uuid in entries:
            if not any(row['uuid'] == uuid for row in rows):
                say(f'{name}: UUID {uuid} matches no binary of the app (a build tool or a host library)')
    if problems:
        for problem in problems:
            say(f'::error::{problem}')
        return 1
    out = pathlib.Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    stem = f'{app_name}-{version}-{build}'
    zipped = out / f'{stem}-dSYMs.zip'
    count = 0
    with zipfile.ZipFile(zipped, 'w', zipfile.ZIP_DEFLATED, allowZip64=True) as archive_zip:
        for dsym in sorted((archive / 'dSYMs').glob('*.dSYM')):
            count += 1
            for path in sorted(dsym.rglob('*')):
                if path.is_file():
                    archive_zip.write(path, ('dSYMs' / path.relative_to(archive / 'dSYMs')).as_posix())
    plist = out / f'{stem}-xcarchive-Info.plist'
    plist.write_bytes((archive / 'Info.plist').read_bytes())
    manifest = {'app': app_name, 'version': version, 'build': build, 'commit': args.commit, 'archive': archive.name,
                'dsyms_zip': zipped.name, 'binaries': rows,
                'dsyms': {name: [uuid for _, uuid in entries] for name, entries in dsyms.items()}}
    manifest_path = out / f'{stem}-symbols.json'
    manifest_path.write_text(json.dumps(manifest, indent=1) + '\n', encoding='utf-8')
    say(f'kept: {zipped.name} ({count} dSYMs, {zipped.stat().st_size} bytes), {plist.name}, {manifest_path.name}')
    return 0


# ---------------------------------------------------------------- verify an IPA


def command_verify(args) -> int:
    dsym_uuids = {}
    with zipfile.ZipFile(args.dsyms) as kept:
        for name in kept.namelist():
            parts = name.split('/')
            if len(parts) == 6 and parts[0] == 'dSYMs' and parts[2:5] == ['Contents', 'Resources', 'DWARF']:
                info = macho_member(kept, name)
                if info and info['uuid']:
                    dsym_uuids[info['uuid']] = parts[1]
    problems = []
    with zipfile.ZipFile(args.ipa) as ipa:
        names = ipa.namelist()
        apps = sorted({name.split('/')[1] for name in names if name.startswith('Payload/') and
                       name.split('/')[1].endswith('.app')})
        if len(apps) != 1:
            raise Refused(f'{args.ipa}: {len(apps)} apps under Payload')
        app = apps[0]
        prefix = f'Payload/{app}/'

        def executable(bundle: str) -> str | None:
            plist = f'{prefix}{bundle}Info.plist'
            if plist not in names:
                return None
            name = plistlib.loads(ipa.read(plist)).get('CFBundleExecutable')
            return f'{bundle}{name}' if name and f'{prefix}{bundle}{name}' in names else None

        binaries = []
        main = executable('')
        if main:
            binaries.append(main)
        bundles = sorted({re.sub(r'^((?:Frameworks/[^/]+\.framework|PlugIns/[^/]+\.appex)/).*$', r'\1', name[len(prefix):])
                          for name in names if name.startswith(prefix) and
                          re.match(r'^(Frameworks/[^/]+\.framework|PlugIns/[^/]+\.appex)/', name[len(prefix):])})
        for bundle in bundles:
            binary = executable(bundle)
            if binary:
                binaries.append(binary)
        required = required_dsyms(app[:-len('.app')], main or '')
        for rel in binaries:
            info = macho_member(ipa, prefix + rel)
            uuid = info['uuid'] if info else None
            dsym = dsym_uuids.get(uuid)
            say(f'{rel}: UUID {uuid}, ' + (f'{dsym} of the kept symbols' if dsym else 'no kept dSYM'))
            if rel in required and dsym != required[rel]:
                problems.append(f'{rel} of the IPA has UUID {uuid}, no {required[rel]} of that UUID in {args.dsyms}')
    if problems:
        for problem in problems:
            say(f'::error::{problem}')
        return 1
    say(f'the IPA {pathlib.Path(args.ipa).name} is the build of these symbols: its executable and App.framework '
        f'match their dSYMs')
    return 0


# ---------------------------------------------------------------- load commands


def command_macho(args) -> int:
    if args.member:
        with zipfile.ZipFile(args.file) as archive:
            info = macho_member(archive, args.member)
    else:
        info = macho_file(pathlib.Path(args.file))
    if info is None:
        raise Refused(f'{args.member or args.file} is not a Mach-O file')
    print(json.dumps(info, indent=1))
    return 0


def compared(info: dict) -> dict:
    return {'commands': sorted(name for name in info['commands'] if name not in NOT_COMPARED),
            'dylibs': info['dylibs'], 'rpaths': info['rpaths'], 'minos': info['minos'], 'sdk': info['sdk'],
            'platform': info['platform'], 'cpu': info['cpu'], 'filetype': info['filetype']}


def command_compare(args) -> int:
    first = json.loads(pathlib.Path(args.a).read_text(encoding='utf-8'))
    second = json.loads(pathlib.Path(args.b).read_text(encoding='utf-8'))
    a, b = compared(first), compared(second)
    differences = [key for key in a if a[key] != b[key]]
    say(f'{len(first["dylibs"])} and {len(second["dylibs"])} linked libraries, {len(first["rpaths"])} and '
        f'{len(second["rpaths"])} rpaths, minos {first["minos"]} and {second["minos"]}, sdk {first["sdk"]} and '
        f'{second["sdk"]}; __TEXT,__text {first["text_size"]} and {second["text_size"]} bytes; UUID {first["uuid"]} '
        f'and {second["uuid"]}')
    for key in differences:
        say(f'differs: {key}: {a[key]} against {b[key]}')
    if differences:
        return 1
    say('the same load commands (the UUID and the code signature left aside)')
    return 0


# ---------------------------------------------------------------- codemagic.yaml


def workflow_block(text: str, workflow: str) -> list:
    lines = text.splitlines()
    start = next((index for index, line in enumerate(lines) if re.match(rf'^  {re.escape(workflow)}:\s*$', line)), None)
    if start is None:
        return []
    end = next((index for index in range(start + 1, len(lines)) if re.match(r'^  \S', lines[index]) or
                re.match(r'^\S', lines[index])), len(lines))
    return lines[start:end]


def codemagic_findings(text: str) -> list:
    block = workflow_block(text, WORKFLOW)
    if not block:
        return [f'no workflow {WORKFLOW} in codemagic.yaml']
    findings = []
    steps = []
    artifacts = []
    section = None
    for line in block:
        if re.match(r'^    scripts:\s*$', line):
            section = 'scripts'
            continue
        if re.match(r'^    artifacts:\s*$', line):
            section = 'artifacts'
            continue
        if re.match(r'^    \S', line):
            section = None
            continue
        if section == 'scripts':
            named = re.match(r'^      - name:\s*(.+?)\s*$', line)
            if named:
                steps.append([named.group(1), []])
            elif steps:
                steps[-1][1].append(line)
        elif section == 'artifacts':
            item = re.match(r'^      -\s*(\S+)\s*$', line)
            if item:
                artifacts.append(item.group(1))
    names = [name for name, _ in steps]
    script_text = '\n'.join('\n'.join(body) for _, body in steps)
    if ARCHIVE_STEP not in names:
        findings.append(f'no step "{ARCHIVE_STEP}" in {WORKFLOW}')
    keeping = [index for index, (_, body) in enumerate(steps)
               if re.search(r'keep_ios_symbols\.py\s+keep\b', '\n'.join(body))]
    if not keeping:
        findings.append(f'no step of {WORKFLOW} runs "keep_ios_symbols.py keep": the dSYMs of the archive are lost '
                        f'with the build machine')
    elif ARCHIVE_STEP in names and keeping[0] < names.index(ARCHIVE_STEP):
        findings.append(f'"keep_ios_symbols.py keep" runs before "{ARCHIVE_STEP}", when there is no archive yet')
    else:
        body = ' '.join(line.strip().rstrip('\\') for line in steps[keeping[0]][1])
        archives = re.search(r'--archives\s+(\S+)', body)
        out = re.search(r'--out\s+(\S+)', body)
        if not archives or archives.group(1).strip('"\'') != ARCHIVE_DIR:
            findings.append(f'"keep_ios_symbols.py keep" does not read {ARCHIVE_DIR}, where build-ipa writes the '
                            f'archive')
        if not out:
            findings.append('"keep_ios_symbols.py keep" has no --out')
        else:
            folder = out.group(1).strip('"\'')
            if not any(fnmatch.fnmatch(f'{folder}/x-dSYMs.zip', pattern) for pattern in artifacts):
                findings.append(f'no artifact pattern of {WORKFLOW} takes the files of {folder} (artifacts: '
                                f'{", ".join(artifacts) or "none"})')
    if re.search(r'--archive-directory', script_text):
        findings.append('build-ipa is given another --archive-directory: keep_ios_symbols.py would not find the '
                        'archive')
    for flag in ('--split-debug-info', '--obfuscate'):
        if flag in script_text:
            findings.append(f'{flag} in {WORKFLOW}: the app would not be built as the build it replaces')
    if not any(pattern.endswith('.ipa') for pattern in artifacts):
        findings.append(f'{WORKFLOW} no longer keeps the IPA')
    return findings


def command_check_codemagic(args) -> int:
    path = pathlib.Path(args.codemagic)
    findings = codemagic_findings(path.read_text(encoding='utf-8'))
    for finding in findings:
        say(f'::error::{finding}')
    if findings:
        return 1
    say(f'{path.name}: {WORKFLOW} keeps the dSYMs and the Info.plist of its archive, after "{ARCHIVE_STEP}", as '
        f'artifacts; the build commands are unchanged')
    return 0


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    commands = parser.add_subparsers(dest='command', required=True)
    keep = commands.add_parser('keep')
    keep.add_argument('--archives', required=True)
    keep.add_argument('--out', required=True)
    keep.add_argument('--commit', default=None)
    verify = commands.add_parser('verify')
    verify.add_argument('--dsyms', required=True)
    verify.add_argument('--ipa', required=True)
    macho = commands.add_parser('macho')
    macho.add_argument('file')
    macho.add_argument('--member', default=None)
    compare = commands.add_parser('compare-macho')
    compare.add_argument('a')
    compare.add_argument('b')
    check = commands.add_parser('check-codemagic')
    check.add_argument('--codemagic', default=str(CODEMAGIC))
    args = parser.parse_args(argv)
    handlers = {'keep': command_keep, 'verify': command_verify, 'macho': command_macho,
                'compare-macho': command_compare, 'check-codemagic': command_check_codemagic}
    try:
        return handlers[args.command](args)
    except Refused as error:
        say(f'::error::{error}')
        return 1


if __name__ == '__main__':
    sys.exit(main())
