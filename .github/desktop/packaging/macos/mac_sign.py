#!/usr/bin/env python3
"""Signs the macOS app of Immuch360 Desktop with the Developer ID of the project, on the runner of the release workflow.

The certificate is "Developer ID Application: Frédéric RENAUD (667AL77CC2)", issued by Apple's Developer ID
Certification Authority (G2) under Apple Root CA. The job sign-macos of .github/workflows/immuch360-desktop-release.yml
imports it into a keychain of its own and runs this script, which never reads a secret: it gets the SHA-1 of the
identity and the path of that keychain. Only the container command handles the decoded PKCS#12 container of the
secrets, through openssl, which reads its password from the environment variable named; the private key stays
encrypted with that password in every file and pipe, and nothing of it is printed.

  mac_sign.py container --p12 FILE --password-env NAME --out FILE
      what the container holds, said without a secret (its algorithms, its key and certificate bags, each
      certificate's subject, SHA-1 and end date, and whether it is the certificate of the key), then the container
      the keychain imports, written to --out with the same password: the one key and its one certificate, each once,
      in the algorithms the macOS keychain reads (PBE-SHA1-3DES, a SHA-1 MAC). macOS refuses a container that holds
      an item twice ("The specified item already exists in the keychain", even in a new keychain); two different
      keys, no key, or no certificate of the key is an error

  mac_sign.py plan --app APP
      the order of the signatures, one line each, kind and path in the app: every piece of code of the bundle signed
      inside out, the deepest first (a framework inside a framework before it, a helper of a framework before the
      framework), each framework by its version folder (Versions/A), each app, bundle or plug-in that holds code by its
      folder, a Mach-O file that is the main executable of none by itself, the app last. A bundle without an
      executable (the resource bundles of the plugins) is a resource of the bundle around it, and the links of the
      frameworks (Versions/Current, the name at the top) are never followed.
  mac_sign.py entitlements --app APP --release FILE --out FILE [--out-without-exceptions FILE]
      the entitlements the signature of the built app carries, which must be those of FILE (Release.entitlements of
      mobile/macos/Runner, which Xcode signs the build with) once get-task-allow is dropped (Xcode adds it to an app
      signed to run locally), written to --out with the exceptions of the hardened runtime below and nothing else;
      --out-without-exceptions writes them without the exceptions (the probe's counterproof)
  mac_sign.py identity --keychain FILE --name NAME
      the SHA-1 of the one valid code signing identity of the keychain named NAME; none or two is an error
  mac_sign.py sign --app APP --identity SHA1 [--keychain FILE] --entitlements FILE
      codesign --force --timestamp --options runtime --sign SHA1 on each item of the plan in its order, the
      entitlements on the app alone; a call refused for the timestamp service is tried twice more. Never --deep.
  mac_sign.py check --app APP --team TEAM --identity-name NAME [--notarized] [--dmg FILE] [--summary FILE]
      codesign --verify --deep --strict --verbose=2 of the app; codesign -dv --verbose=4 of the app with the chain
      NAME, Developer ID Certification Authority, Apple Root CA, TeamIdentifier TEAM, the hardened runtime and a secure
      timestamp; every Mach-O file of the bundle with TeamIdentifier TEAM and the hardened runtime; and spctl -a -t exec
      -vv, which must answer "accepted" with source=Notarized Developer ID when the run notarised the app (--notarized),
      and "rejected" with source=Unnotarized Developer ID when it did not. --dmg checks the signature of the disk
      image, and its answer of spctl -a -t open --context context:primary-signature: accepted as notarised with
      --notarized, said otherwise. --summary appends the table to the run summary.
  mac_sign.py probe --app APP --source C --library FILE [--arch ARCH] --identity SHA1 [--keychain FILE] --work DIR
      the proof of the exception of the hardened runtime: a small program (dlopen_probe.c) built for ARCH, signed
      like the app, with the entitlements of the signed app, then without the exceptions, opens the library as the
      app opens ONNX Runtime by dart:ffi; it must load with the first and be refused with the second.

tools.json (--tools) names the commands codesign, spctl, security and openssl; the tests point the first three at
fakes (openssl is the real one: OpenSSL 1.1 or 3, -legacy given to OpenSSL 3 to read RC2). Only the Python
standard library is used, as on every runner. Exit codes: 0 good, 1 a signature is not as it must be, 2 bad
arguments or missing files.
"""
from __future__ import annotations

import argparse
import json
import os
import pathlib
import plistlib
import re
import subprocess
import sys
import time
import unicodedata

# The bundles that hold code of their own, signed by their folder (a framework by its version folder)
CODE_BUNDLES = ('.app', '.appex', '.xpc', '.bundle', '.plugin', '.framework')
CHAIN = ('Developer ID Certification Authority', 'Apple Root CA')
# The exceptions of the hardened runtime the app needs, each with its proof (the probe step of sign-macos):
#   disable-library-validation: ONNX Runtime, which the app downloads (onnxruntime-1.31.0-osx-arm64.dylib.gz and
#   onnxruntime-1.23.2-osx-x86_64.dylib.gz of ai-components-1, as Microsoft built them) and opens by dart:ffi
#   (lib/desktop/ai/ort/ort_session.dart), is signed by Microsoft, team UBF8T346G9: library validation, which the
#   hardened runtime turns on, refuses in a process of the team 667AL77CC2 a library of another team, so the depth
#   model, the 3D videos and Enhance (AI) would no longer start. mac_sign.py probe shows it on the runner
HARDENED_RUNTIME_EXCEPTIONS = {
    'com.apple.security.cs.disable-library-validation': True,
}
# The entitlement Xcode adds to an app signed to run locally (Sign to Run Locally), so that a debugger may attach to
# it: never in a Developer ID signature, which the notary service refuses with it
DROPPED = ('com.apple.security.get-task-allow',)
TIMESTAMP_FAILURE = re.compile(r'timestamp service is not available|timestamp.*(?:failed|unavailable)', re.IGNORECASE)


class Refused(Exception):
    """An argument or a file that is not what the command needs (exit 2)"""


def load_tools(path: pathlib.Path | None) -> dict:
    tools = {'codesign': ['codesign'], 'spctl': ['spctl'], 'security': ['security'], 'openssl': ['openssl']}
    if path is not None:
        tools.update(json.loads(path.read_text(encoding='utf-8')))
    return tools


def run(command: list, check: bool = False, given: str | None = None) -> subprocess.CompletedProcess:
    result = subprocess.run(command, input=given, capture_output=True, text=True, encoding='utf-8', errors='replace')
    if check and result.returncode != 0:
        raise SystemExit(f'{" ".join(command[:2])}... failed ({result.returncode}): {result.stdout}{result.stderr}')
    return result


def is_macho(path: pathlib.Path) -> bool:
    """A regular file (not a link) that starts as a Mach-O file, thin or universal. CAFEBABE is also the start of a
    Java class, whose version follows it: a universal file gives the number of its slices there, fewer than 45"""
    if path.is_symlink() or not path.is_file():
        return False
    with path.open('rb') as file:
        head = file.read(8)
    if len(head) < 8:
        return False
    if head[:4] in (b'\xfe\xed\xfa\xce', b'\xfe\xed\xfa\xcf', b'\xce\xfa\xed\xfe', b'\xcf\xfa\xed\xfe'):
        return True
    return head[:4] in (b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf') and int.from_bytes(head[4:8], 'big') < 45


def bundle_executable(bundle: pathlib.Path) -> pathlib.Path | None:
    """The main executable of an app, bundle or plug-in folder (Contents/MacOS/<CFBundleExecutable>), or of the
    version folder of a framework (Versions/A/<CFBundleExecutable or the framework's name>); None when there is none"""
    if bundle.parent.name == 'Versions' and bundle.parent.parent.suffix == '.framework':
        name = bundle.parent.parent.stem
        info = bundle / 'Resources' / 'Info.plist'
        if info.is_file():
            name = plistlib.loads(info.read_bytes()).get('CFBundleExecutable', name)
        executable = bundle / name
    else:
        info = bundle / 'Contents' / 'Info.plist'
        if not info.is_file():
            return None
        name = plistlib.loads(info.read_bytes()).get('CFBundleExecutable')
        if not name:
            return None
        executable = bundle / 'Contents' / 'MacOS' / name
    return executable if is_macho(executable) else None


def macho_files(app: pathlib.Path) -> list:
    """Every Mach-O file of the bundle, links never followed, in the order of their paths"""
    found = []
    for root, dirs, files in os.walk(app):
        dirs[:] = sorted(name for name in dirs if not (pathlib.Path(root) / name).is_symlink())
        found += [pathlib.Path(root) / name for name in sorted(files) if is_macho(pathlib.Path(root) / name)]
    return found


def signing_plan(app: pathlib.Path) -> list:
    """(kind, path) of each signature, the deepest first, the app last"""
    if app.suffix != '.app' or bundle_executable(app) is None:
        raise Refused(f'{app} is not an app bundle with its executable')
    items = {}
    for root, dirs, _ in os.walk(app):
        dirs[:] = sorted(name for name in dirs if not (pathlib.Path(root) / name).is_symlink())
        folder = pathlib.Path(root)
        if folder.suffix == '.framework':
            versions = folder / 'Versions'
            for version in sorted(versions.iterdir()) if versions.is_dir() else []:
                if not version.is_symlink() and version.is_dir() and bundle_executable(version) is not None:
                    items[version] = 'framework'
        elif folder.suffix in CODE_BUNDLES and folder != app and bundle_executable(folder) is not None:
            items[folder] = 'bundle'
    executables = {bundle_executable(bundle) for bundle in items} | {bundle_executable(app)}
    for path in macho_files(app):
        if path not in executables:
            items[path] = 'file'
    def depth_first(item):
        relative = item[0].relative_to(app)
        return -len(relative.parts), relative.as_posix()
    ordered = sorted(items.items(), key=depth_first)
    return [(kind, path) for path, kind in ordered] + [('app', app)]


def plan(args) -> int:
    app = args.app.absolute()
    for kind, path in signing_plan(app):
        print(f'{kind}\t{path.relative_to(app).as_posix() if path != app else "."}')
    return 0


def read_plist(text: str) -> dict:
    return plistlib.loads(text.encode('utf-8')) if text.strip() else {}


def entitlements(args) -> int:
    tools = load_tools(args.tools)
    result = run([*tools['codesign'], '-d', '--entitlements', '-', '--xml', str(args.app)])
    built = read_plist(result.stdout)
    dropped = [key for key in DROPPED if key in built]
    built = {key: value for key, value in built.items() if key not in DROPPED}
    release = plistlib.loads(args.release.read_bytes())
    if built != release:
        keys = sorted({key for key in set(built) | set(release) if built.get(key) != release.get(key)})
        print(f'the entitlements of the built app differ from {args.release.name}: {", ".join(keys)}')
        print(f'built: {json.dumps(built, sort_keys=True)}\n{args.release.name}: {json.dumps(release, sort_keys=True)}')
        return 1
    signed = {**release, **HARDENED_RUNTIME_EXCEPTIONS}
    args.out.write_bytes(plistlib.dumps(signed))
    if args.out_without_exceptions:
        args.out_without_exceptions.write_bytes(plistlib.dumps(release))
    print(f'entitlements of the build, as {args.release.name}: {", ".join(f"{k}={v}" for k, v in release.items())}')
    for key in dropped:
        print(f'{key} dropped: Xcode adds it to an app signed to run locally')
    print(f'exceptions of the hardened runtime added: {", ".join(HARDENED_RUNTIME_EXCEPTIONS)}')
    return 0


def same_name(printed: str, name: str) -> bool:
    """Whether a name printed by security or codesign is NAME: its bytes may come as octal escapes (\\303\\251 for
    é), its accented letters composed or not"""
    def plain(text: str) -> str:
        raw = re.sub(rb'\\([0-7]{3})', lambda match: bytes([int(match.group(1), 8)]), text.encode('utf-8'))
        return unicodedata.normalize('NFC', raw.decode('utf-8', errors='replace'))
    return plain(printed) == plain(name)


def identity(args) -> int:
    tools = load_tools(args.tools)
    result = run([*tools['security'], 'find-identity', '-v', '-p', 'codesigning', str(args.keychain)])
    listed = re.findall(r'^\s*\d+\)\s+([0-9A-F]{40})\s+"(.*)"\s*$', result.stdout, re.MULTILINE)
    found = [sha1 for sha1, name in listed if same_name(name, args.name)]
    if len(found) != 1:
        print(f'{len(found)} valid code signing identities named {args.name} in the keychain; it lists:\n'
              f'{result.stdout.strip()}', file=sys.stderr)
        return 1
    print(found[0])
    return 0


PEM_CERTIFICATE = re.compile(r'-----BEGIN CERTIFICATE-----\n.*?-----END CERTIFICATE-----\n?', re.DOTALL)
PEM_KEY = re.compile(r'-----BEGIN ([A-Z ]*)PRIVATE KEY-----\n.*?-----END \1PRIVATE KEY-----\n?', re.DOTALL)


def bags(text: str) -> dict:
    """The key and certificate bags and the algorithms openssl pkcs12 -info names"""
    lines = [line.strip() for line in text.splitlines()]
    return {
        'keys': sum(1 for line in lines if line.startswith('Shrouded Keybag') or line == 'Key bag'),
        'certificates': sum(1 for line in lines if line == 'Certificate bag'),
        'algorithms': list(dict.fromkeys(line for line in lines
                                         if line.startswith(('MAC:', 'MAC Iteration', 'PKCS7 Encrypted data:',
                                                             'Shrouded Keybag:')))),
    }


def said(text: str) -> str:
    """The first lines of what openssl answered, on one line"""
    return ' / '.join(text.strip().splitlines()[:3]) or 'no answer'


def plural(count: int, word: str) -> str:
    return f'{count} {word}{"" if count == 1 else "s"}'


def container(args) -> int:
    tools = load_tools(args.tools)
    openssl = tools['openssl']
    if not os.environ.get(args.password_env):
        raise Refused(f'no password in the variable {args.password_env}')
    if not args.p12.is_file():
        raise Refused(f'no container {args.p12}')
    version = run([*openssl, 'version']).stdout
    major = re.match(r'OpenSSL (\d+)', version)
    # OpenSSL 3 reads the RC2 of a legacy container (the macOS keychain's own algorithms) only with -legacy
    legacy = ['-legacy'] if major and int(major.group(1)) >= 3 else []
    password = f'env:{args.password_env}'

    def read(path: pathlib.Path, *options: str) -> subprocess.CompletedProcess:
        return run([*openssl, 'pkcs12', *legacy, '-in', str(path), '-passin', password, *options])

    info = read(args.p12, '-info', '-noout')
    if info.returncode != 0:
        print(f'the container cannot be read by {version.strip()}: {said(info.stderr)}')
        return 1
    held = bags(f'{info.stdout}{info.stderr}')
    keys = [match.group(0) for match in PEM_KEY.finditer(read(args.p12, '-nocerts', '-passout', password).stdout)]
    certificates = PEM_CERTIFICATE.findall(read(args.p12, '-nokeys').stdout)
    print(f'the container: {"; ".join(held["algorithms"])}')
    public_keys = []
    for key in keys:
        public = run([*openssl, 'pkey', '-pubout', '-passin', password], given=key)
        if public.returncode != 0:
            print(f'a key of the container cannot be read: {said(public.stderr)}')
            return 1
        public_keys.append(public.stdout)
    distinct = list(dict.fromkeys(public_keys))
    print(f'{plural(held["keys"], "key bag")} ({plural(len(distinct), "key")}), '
          f'{plural(held["certificates"], "certificate bag")}')
    if len(distinct) != 1:
        print('no private key in the container' if not distinct else
              f'{len(distinct)} different keys in the container: which identity it holds cannot be told')
        return 1
    if len(keys) > 1:
        print(f'the key is in the container {len(keys)} times: the container for the keychain holds it once')
    mine = {}
    for number, certificate in enumerate(certificates, 1):
        shown = run([*openssl, 'x509', '-noout', '-subject', '-nameopt', 'RFC2253,-esc_msb', '-fingerprint', '-sha1',
                     '-enddate'], given=certificate).stdout
        public = run([*openssl, 'x509', '-noout', '-pubkey'], given=certificate).stdout
        subject = re.search(r'^subject=\s*(.*)$', shown, re.MULTILINE)
        sha1 = re.search(r'Fingerprint=([0-9A-Fa-f:]+)', shown)
        end = re.search(r'^notAfter=(.*)$', shown, re.MULTILINE)
        sha1 = sha1.group(1).replace(':', '').upper() if sha1 else 'unknown'
        of_key = public == distinct[0]
        print(f'certificate {number}: {subject.group(1).strip() if subject else "no subject"}, SHA-1 {sha1}, until '
              f'{end.group(1).strip() if end else "unknown"}, {"of the key" if of_key else "not of the key, left out"}')
        if of_key:
            mine.setdefault(sha1, []).append(certificate)
    if len(mine) != 1:
        print('no certificate of the key in the container' if not mine else
              f'{len(mine)} different certificates of the key in the container: which one signs cannot be told')
        return 1
    sha1, copies = next(iter(mine.items()))
    if len(copies) > 1:
        print(f'its certificate is in the container {len(copies)} times: the container for the keychain holds it once')
    folder = args.out.parent
    folder.mkdir(parents=True, exist_ok=True)
    key_file, certificate_file = folder / 'container-key.pem', folder / 'container-certificate.pem'
    try:
        for path, text in ((key_file, keys[0]), (certificate_file, copies[0])):
            descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with os.fdopen(descriptor, 'w', encoding='utf-8') as file:
                file.write(text)
        made = run([*openssl, 'pkcs12', '-export', '-inkey', str(key_file), '-passin', password, '-in',
                    str(certificate_file), '-passout', password, '-keypbe', 'PBE-SHA1-3DES', '-certpbe',
                    'PBE-SHA1-3DES', '-macalg', 'sha1', '-out', str(args.out)])
    finally:
        for path in (key_file, certificate_file):
            path.unlink(missing_ok=True)
    if made.returncode != 0:
        print(f'openssl could not write the container for the keychain: {said(made.stderr)}')
        return 1
    os.chmod(args.out, 0o600)
    written = read(args.out, '-info', '-noout')
    again = bags(f'{written.stdout}{written.stderr}')
    if written.returncode != 0 or again['keys'] != 1 or again['certificates'] != 1:
        print(f'the container for the keychain holds {plural(again["keys"], "key bag")} and '
              f'{plural(again["certificates"], "certificate bag")}, one of each expected')
        return 1
    print(f'container for the keychain: the key and its certificate, once each (SHA-1 {sha1}): '
          f'{"; ".join(again["algorithms"])}')
    return 0


def codesign_sign(tools: dict, path: pathlib.Path, args, with_entitlements: pathlib.Path | None) -> None:
    command = [*tools['codesign'], '--force', '--timestamp', '--options', 'runtime', '--sign', args.identity]
    if args.keychain:
        command += ['--keychain', str(args.keychain)]
    if with_entitlements is not None:
        command += ['--entitlements', str(with_entitlements)]
    command.append(str(path))
    for attempt in range(3):
        result = run(command)
        if result.returncode == 0:
            return
        output = f'{result.stdout}{result.stderr}'.strip()
        if attempt < 2 and TIMESTAMP_FAILURE.search(output):
            print(f'{path.name}: the timestamp service did not answer, again in {10 * (attempt + 1)} s')
            time.sleep(10 * (attempt + 1))
            continue
        raise SystemExit(f'codesign refused {path}: {output}')


def sign(args) -> int:
    tools = load_tools(args.tools)
    app = args.app.absolute()
    items = signing_plan(app)
    if not args.entitlements.is_file():
        raise Refused(f'no entitlements file {args.entitlements}')
    for kind, path in items:
        codesign_sign(tools, path, args, args.entitlements if kind == 'app' else None)
        print(f'signed {kind} {path.relative_to(app).as_posix() if path != app else app.name}')
    print(f'{len(items)} signatures, inside out, with the hardened runtime and a secure timestamp')
    return 0


def display(tools: dict, path: pathlib.Path) -> dict:
    """What codesign -dv --verbose=4 says of a signature"""
    result = run([*tools['codesign'], '-dv', '--verbose=4', str(path)])
    text = f'{result.stdout}{result.stderr}'
    flags = re.search(r'^CodeDirectory .*\bflags=(0x[0-9a-f]+)\(([^)]*)\)', text, re.MULTILINE)
    team = re.search(r'^TeamIdentifier=(.*)$', text, re.MULTILINE)
    timestamp = re.search(r'^Timestamp=(.*)$', text, re.MULTILINE)
    return {
        'authorities': re.findall(r'^Authority=(.*)$', text, re.MULTILINE),
        'team': team.group(1).strip() if team else 'not set',
        'runtime': bool(flags and 'runtime' in flags.group(2).split(',')),
        'flags': flags.group(0).split('flags=')[1].split()[0] if flags else 'none',
        'timestamp': timestamp.group(1).strip() if timestamp else None,
        'text': text,
    }


def gatekeeper(tools: dict, arguments: list, notarized: bool, what: str) -> tuple:
    """(passed, line) for the answer of spctl"""
    result = run([*tools['spctl'], *arguments])
    text = f'{result.stdout}{result.stderr}'
    source = re.search(r'^source=(.*)$', text, re.MULTILINE)
    source = source.group(1).strip() if source else ''
    if 'override=security disabled' in text:
        return False, f'{what}: Gatekeeper assessments are disabled on this runner, no answer ({text.strip()})'
    accepted = result.returncode == 0 and re.search(r': accepted$', text, re.MULTILINE) is not None
    if notarized:
        passed = accepted and source == 'Notarized Developer ID'
        expected = 'as expected once notarised'
    else:
        passed = not accepted and 'rejected' in text and source == 'Unnotarized Developer ID'
        expected = 'as expected without notarisation'
    answer = f'{"accepted" if accepted else "rejected"}, source={source or "none"}'
    if passed:
        return True, f'{what}: {answer}, {expected}'
    return False, f'{what}: {answer}, not what was expected ({text.strip()})'


def check(args) -> int:
    tools = load_tools(args.tools)
    app = args.app.absolute()
    failures, lines = [], []

    verify = run([*tools['codesign'], '--verify', '--deep', '--strict', '--verbose=2', str(app)])
    verify_text = f'{verify.stdout}{verify.stderr}'.strip()
    print(verify_text)
    if verify.returncode != 0:
        failures.append(f'codesign --verify --deep --strict refuses the app: {verify_text}')
    else:
        lines.append('codesign --verify --deep --strict --verbose=2: valid on disk, satisfies its Designated '
                     'Requirement')

    top = display(tools, app)
    print(top['text'].strip())
    wanted = [args.identity_name, *CHAIN]
    if len(top['authorities']) < 3 or not all(same_name(a, b) for a, b in zip(top['authorities'], wanted)):
        chain = ' > '.join(top['authorities']) or 'no authority'
        failures.append(f'the app is signed by {chain}, not {" > ".join(wanted)}')
    else:
        lines.append(f'Authority: {args.identity_name} > {" > ".join(CHAIN)}')
    if top['team'] != args.team:
        failures.append(f'the app has TeamIdentifier {top["team"]}, not {args.team}')
    else:
        lines.append(f'TeamIdentifier: {args.team}')
    if not top['runtime']:
        failures.append(f'the app has no hardened runtime (flags {top["flags"]})')
    else:
        lines.append(f'flags: {top["flags"]}')
    if not top['timestamp']:
        failures.append('the app has no secure timestamp (Timestamp=)')
    else:
        lines.append(f'Timestamp: {top["timestamp"]}')

    # Every Mach-O file, each read on its own: one that a signature does not cover fails here by its name
    files = macho_files(app)
    unsigned = []
    for path in files:
        seen = display(tools, path)
        name = path.relative_to(app).as_posix()
        if seen['team'] != args.team:
            unsigned.append(f'{name}: TeamIdentifier {seen["team"]}')
        elif not seen['runtime']:
            unsigned.append(f'{name}: no hardened runtime (flags {seen["flags"]})')
    failures += unsigned
    if not unsigned:
        lines.append(f'{len(files)} Mach-O files, each with TeamIdentifier {args.team} and the hardened runtime')

    passed, line = gatekeeper(tools, ['-a', '-t', 'exec', '-vv', str(app)], args.notarized, 'spctl -a -t exec')
    (lines if passed else failures).append(line)

    if args.dmg:
        dmg_verify = run([*tools['codesign'], '--verify', '--strict', '--verbose=2', str(args.dmg)])
        if dmg_verify.returncode != 0:
            failures.append(f'the DMG: {(dmg_verify.stdout + dmg_verify.stderr).strip()}')
        dmg = display(tools, args.dmg)
        signer = dmg['authorities'][0] if dmg['authorities'] else ''
        if dmg['team'] != args.team or not same_name(signer, args.identity_name):
            failures.append(f'the DMG is signed by {" > ".join(dmg["authorities"]) or "nobody"}, team {dmg["team"]}')
        else:
            lines.append(f'DMG: signed by {args.identity_name}, TeamIdentifier {args.team}')
        assessment = ['-a', '-t', 'open', '--context', 'context:primary-signature', '-vv', str(args.dmg)]
        if args.notarized:
            passed, line = gatekeeper(tools, assessment, True, 'spctl -a -t open (DMG)')
            (lines if passed else failures).append(line)
        else:
            # Before notarisation, what Gatekeeper says of a signed disk image is said, not held to a value: the app
            # inside is the one assessed above
            result = run([*tools['spctl'], *assessment])
            text = f'{result.stdout}{result.stderr}'
            source = re.search(r'^source=(.*)$', text, re.MULTILINE)
            accepted = result.returncode == 0 and re.search(r': accepted$', text, re.MULTILINE) is not None
            lines.append(f'spctl -a -t open (DMG): {"accepted" if accepted else "rejected"}, '
                         f'source={source.group(1).strip() if source else "none"}, said')

    for line in lines:
        print(f'ok: {line}')
    for failure in failures:
        print(f'FAILED: {failure}')
    if args.summary:
        with args.summary.open('a', encoding='utf-8') as summary:
            summary.write('\n#### The signature of the macOS app\n\n| Check | Result |\n|---|---|\n')
            for line in lines:
                summary.write(f'| {line.replace("|", "/")} | ok |\n')
            for failure in failures:
                summary.write(f'| {failure.replace("|", "/")} | **failed** |\n')
    return 1 if failures else 0


def probe(args) -> int:
    """The probe signed as the app, with and without the exceptions, opening the library"""
    tools = load_tools(args.tools)
    work = args.work
    work.mkdir(parents=True, exist_ok=True)
    program = work / f'dlopen_probe-{args.arch}'
    run(['xcrun', 'clang', '-O2', '-Wall', '-Werror', '-arch', args.arch, '-mmacosx-version-min=12.0', '-o',
         str(program), str(args.source)], check=True)
    signed = read_plist(run([*tools['codesign'], '-d', '--entitlements', '-', '--xml', str(args.app)]).stdout)
    if not signed:
        print(f'the signature of {args.app} carries no entitlements')
        return 1
    plain = {key: value for key, value in signed.items() if key not in HARDENED_RUNTIME_EXCEPTIONS}
    results = {}
    for name, values in (('with', signed), ('without', plain)):
        entitlements_file = work / f'probe-{name}.entitlements'
        entitlements_file.write_bytes(plistlib.dumps(values))
        codesign_sign(tools, program, args, entitlements_file)
        shown = display(tools, program)
        result = run(['arch', f'-{args.arch}', str(program), str(args.library)])
        output = f'{result.stdout}{result.stderr}'.strip()
        results[name] = (result.returncode, output)
        print(f'{name} the exceptions ({", ".join(HARDENED_RUNTIME_EXCEPTIONS)}), flags {shown["flags"]}, team '
              f'{shown["team"]}: exit {result.returncode}\n{output}')
    loaded = results['with'][0] == 0
    refused = results['without'][0] != 0 and 'Team ID' in results['without'][1]
    if loaded and refused:
        print(f'{args.library.name} ({args.arch}): loaded with the entitlements of the app, refused by library '
              'validation without the exception: the exception is needed')
        return 0
    if loaded and results['without'][0] == 0:
        print(f'{args.library.name} ({args.arch}): loaded without the exception too: it is not needed')
    else:
        print(f'{args.library.name} ({args.arch}): not loaded with the entitlements of the app')
    return 1


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    commands = parser.add_subparsers(dest='command', required=True)

    def command(name: str, help_text: str):
        sub = commands.add_parser(name, help=help_text)
        sub.add_argument('--tools', type=pathlib.Path, help='tools.json: the commands codesign, spctl and security')
        return sub

    sub = command('plan', 'the order of the signatures')
    sub.add_argument('--app', type=pathlib.Path, required=True)
    sub = command('entitlements', 'the entitlements of the build, with the exceptions of the hardened runtime')
    sub.add_argument('--app', type=pathlib.Path, required=True)
    sub.add_argument('--release', type=pathlib.Path, required=True)
    sub.add_argument('--out', type=pathlib.Path, required=True)
    sub.add_argument('--out-without-exceptions', type=pathlib.Path)
    sub = command('identity', 'the SHA-1 of the signing identity of the keychain')
    sub.add_argument('--keychain', type=pathlib.Path, required=True)
    sub.add_argument('--name', required=True)
    sub = command('container', 'the container of the identity the keychain imports')
    sub.add_argument('--p12', type=pathlib.Path, required=True)
    sub.add_argument('--password-env', required=True, help='the environment variable that holds its password')
    sub.add_argument('--out', type=pathlib.Path, required=True)
    sub = command('sign', 'sign the app inside out')
    sub.add_argument('--app', type=pathlib.Path, required=True)
    sub.add_argument('--identity', required=True)
    sub.add_argument('--keychain', type=pathlib.Path)
    sub.add_argument('--entitlements', type=pathlib.Path, required=True)
    sub = command('check', 'check the signature of the app')
    sub.add_argument('--app', type=pathlib.Path, required=True)
    sub.add_argument('--team', required=True)
    sub.add_argument('--identity-name', required=True)
    sub.add_argument('--notarized', action='store_true', help='the run notarised the app')
    sub.add_argument('--dmg', type=pathlib.Path)
    sub.add_argument('--summary', type=pathlib.Path)
    sub = command('probe', 'the proof of the exceptions of the hardened runtime')
    sub.add_argument('--app', type=pathlib.Path, required=True)
    sub.add_argument('--source', type=pathlib.Path, required=True)
    sub.add_argument('--library', type=pathlib.Path, required=True)
    sub.add_argument('--arch', default='arm64', choices=('arm64', 'x86_64'))
    sub.add_argument('--identity', required=True)
    sub.add_argument('--keychain', type=pathlib.Path)
    sub.add_argument('--work', type=pathlib.Path, required=True)
    args = parser.parse_args(argv)
    try:
        return {'plan': plan, 'entitlements': entitlements, 'identity': identity, 'container': container,
                'sign': sign, 'check': check, 'probe': probe}[args.command](args)
    except Refused as refused:
        print(refused, file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
