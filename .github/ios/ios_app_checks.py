#!/usr/bin/env python3
"""Checks of a built iOS app for the free iOS compile check (.github/workflows/immuch360-ios-check.yml) and the free
iOS simulator workflow of Send by light (immuch360-ios-light-sim.yml), lot VQ5-IOS-SEND.

  ios_app_checks.py plist APP_OR_INFO_PLIST
      The app's Info.plist never shares its Documents folder: UIFileSharingEnabled and LSSupportsOpeningDocumentsInPlace
      are not true (the database of the app is in Documents on the phones, database.dart; the Files app must never see
      it). Either key may be absent or false.

  ios_app_checks.py strings APP_OR_RUNNER_FOLDER
      The app's InfoPlist.strings (lot VQ5-IOS-RX): en.lproj and fr.lproj each hold NSCameraUsageDescription, not
      empty, and the English one says what Info.plist says. Either the built app (Xcode may write the strings as a
      binary property list) or mobile/ios/Runner as committed (the text form).

  ios_app_checks.py reasons --manifest PrivacyInfo.xcprivacy [--nm-output NAME=FILE ...] [BINARY ...]
      The privacy manifest of the app is well formed (no tracking, no tracking domain, no collected data) and declares
      a reason for every category of Apple's required reason APIs that the binaries call: "nm -u" of each binary (the
      Runner, vorqalux_rx, native_core_ffi) is printed and its undefined symbols are matched against the C and
      Objective-C names of those APIs. A category called and not declared fails: an upload missing it would be refused
      (ITMS-91053), and the one paid build of a release would be lost. --nm-output gives the output of "nm -u" saved
      in a file instead of a binary (the tests use it).

Only what a symbol shows is found: a Swift or Objective-C method called by selector (systemUptime, the URL resource
keys of file dates and free space) leaves no undefined symbol, so the manifest also keeps what the app's own sources
are known to use (see the comment of mobile/ios/Runner/PrivacyInfo.xcprivacy).
"""
from __future__ import annotations

import argparse
import pathlib
import plistlib
import re
import subprocess
import sys

# The undefined symbols of Apple's required reason APIs, by category (developer.apple.com, "Describing use of required
# reason API"), as they appear in "nm -u" of an arm64 Mach-O: a leading underscore, and the $INODE64 and 64 variants of
# the stat family. getattrlist and its kin are listed by Apple under both the file timestamp and the disk space APIs.
CATEGORIES = {
    'NSPrivacyAccessedAPICategoryFileTimestamp': (
        'stat', 'fstat', 'fstatat', 'lstat', 'getattrlist', 'getattrlistbulk', 'fgetattrlist', 'getattrlistat',
        'setattrlist', 'setattrlistbulk',
    ),
    'NSPrivacyAccessedAPICategorySystemBootTime': ('mach_absolute_time',),
    'NSPrivacyAccessedAPICategoryDiskSpace': (
        'statfs', 'statvfs', 'fstatfs', 'fstatvfs', 'getattrlist', 'fgetattrlist', 'getattrlistat',
    ),
    'NSPrivacyAccessedAPICategoryUserDefaults': ('OBJC_CLASS_$_NSUserDefaults',),
}
SYMBOL = re.compile(r'^_(?P<name>[A-Za-z_$][\w$]*?)(?:\$INODE64|64)?$')
REASON = re.compile(r'^[0-9A-F]{4}\.\d$')


def info_plist(path: pathlib.Path) -> pathlib.Path:
    return path / 'Info.plist' if path.is_dir() else path


def check_plist(path: pathlib.Path) -> int:
    with open(info_plist(path), 'rb') as handle:
        info = plistlib.load(handle)
    failed = False
    for key in ('UIFileSharingEnabled', 'LSSupportsOpeningDocumentsInPlace'):
        value = info.get(key)
        shared = value is True or (isinstance(value, str) and value.strip().lower() in ('yes', 'true', '1'))
        print(f'{key}: {value!r}{" (shares the Documents folder: NOT as expected)" if shared else ""}')
        failed = failed or shared
    return 1 if failed else 0


# The usage strings that the app localises, and the languages of its InfoPlist.strings
LOCALISED_KEYS = ('NSCameraUsageDescription',)
STRINGS_LANGUAGES = ('en', 'fr')


def parse_strings(data: bytes) -> dict:
    """The entries of a .strings file: a property list (binary or XML, as Xcode may write it), else the text form
    ("key" = "value"; with /* */ and // comments, in UTF-8 or UTF-16). A ValueError for anything else"""
    try:
        parsed = plistlib.loads(data)
        if isinstance(parsed, dict):
            return parsed
    except Exception:  # noqa: BLE001 - not a property list: the text form
        pass
    if data.startswith((b'\xff\xfe', b'\xfe\xff')):
        text = data.decode('utf-16')
    else:
        text = data.decode('utf-8-sig')
    entries = {}
    at = 0

    def skip() -> int:
        nonlocal at
        while at < len(text):
            if text[at].isspace():
                at += 1
            elif text.startswith('/*', at):
                end = text.find('*/', at + 2)
                if end < 0:
                    raise ValueError('a comment that never ends')
                at = end + 2
            elif text.startswith('//', at):
                end = text.find('\n', at)
                at = len(text) if end < 0 else end + 1
            else:
                break
        return at

    def quoted() -> str:
        nonlocal at
        if at >= len(text) or text[at] != '"':
            raise ValueError(f'a quoted string expected at {at}')
        at += 1
        out = []
        while at < len(text) and text[at] != '"':
            if text[at] == '\\':
                at += 1
                if at >= len(text):
                    break
                out.append({'n': '\n', 't': '\t', '"': '"', '\\': '\\'}.get(text[at], text[at]))
            else:
                out.append(text[at])
            at += 1
        if at >= len(text):
            raise ValueError('a string that never ends')
        at += 1
        return ''.join(out)

    while skip() < len(text):
        key = quoted()
        skip()
        if at >= len(text) or text[at] != '=':
            raise ValueError(f'"=" expected after {key!r}')
        at += 1
        skip()
        value = quoted()
        skip()
        if at >= len(text) or text[at] != ';':
            raise ValueError(f'";" expected after the value of {key!r}')
        at += 1
        entries[key] = value
    return entries


def check_strings(folder: pathlib.Path) -> int:
    with open(folder / 'Info.plist', 'rb') as handle:
        info = plistlib.load(handle)
    failed = False
    for language in STRINGS_LANGUAGES:
        path = folder / f'{language}.lproj' / 'InfoPlist.strings'
        if not path.is_file():
            print(f'{path}: missing (NOT as expected)')
            failed = True
            continue
        try:
            entries = parse_strings(path.read_bytes())
        except ValueError as error:
            print(f'{path}: not a strings file: {error} (NOT as expected)')
            failed = True
            continue
        for key in LOCALISED_KEYS:
            value = entries.get(key)
            if not isinstance(value, str) or not value.strip():
                print(f'{path}: no {key} (NOT as expected)')
                failed = True
            elif language == 'en' and value != info.get(key):
                print(f'{path}: {key} is not the text of Info.plist (NOT as expected)')
                failed = True
            else:
                print(f'{path}: {key} ({len(value)} characters)')
    return 1 if failed else 0


def undefined_symbols(binary: pathlib.Path) -> list:
    result = subprocess.run(['nm', '-u', str(binary)], capture_output=True, text=True, check=True)
    return result.stdout.splitlines()


def categories_of(symbols: list) -> dict:
    """{category: sorted symbols} for the required reason APIs among [symbols] (lines of "nm -u")"""
    found = {}
    for line in symbols:
        symbol = line.strip().split()[-1] if line.strip() else ''
        match = SYMBOL.match(symbol)
        if not match:
            continue
        name = match.group('name')
        for category, names in CATEGORIES.items():
            if name in names:
                found.setdefault(category, set()).add(symbol)
    return {category: sorted(symbols) for category, symbols in found.items()}


def read_manifest(path: pathlib.Path) -> tuple:
    """The declared {category: reasons} and the problems of the manifest's form"""
    with open(path, 'rb') as handle:
        manifest = plistlib.load(handle)
    problems = []
    if manifest.get('NSPrivacyTracking') is not False:
        problems.append('NSPrivacyTracking is not false')
    if manifest.get('NSPrivacyTrackingDomains') != []:
        problems.append('NSPrivacyTrackingDomains is not an empty list')
    if manifest.get('NSPrivacyCollectedDataTypes') != []:
        problems.append('NSPrivacyCollectedDataTypes is not an empty list')
    declared = {}
    for entry in manifest.get('NSPrivacyAccessedAPITypes', []):
        category = entry.get('NSPrivacyAccessedAPIType')
        reasons = entry.get('NSPrivacyAccessedAPITypeReasons') or []
        if category not in CATEGORIES and category != 'NSPrivacyAccessedAPICategoryActiveKeyboards':
            problems.append(f'unknown category {category!r}')
        if not reasons or not all(isinstance(reason, str) and REASON.match(reason) for reason in reasons):
            problems.append(f'{category}: reasons {reasons!r} are not codes such as C617.1')
        if category in declared:
            problems.append(f'{category} is declared twice')
        declared[category] = reasons
    return declared, problems


def check_reasons(manifest: pathlib.Path, outputs: list, binaries: list) -> int:
    declared, problems = read_manifest(manifest)
    for problem in problems:
        print(f'{manifest}: {problem}')
    print(f'{manifest}: declared ' + (', '.join(f'{c} {r}' for c, r in sorted(declared.items())) or 'nothing'))
    used = {}
    sources = [(name, pathlib.Path(path).read_text(encoding='utf-8').splitlines()) for name, path in outputs]
    sources += [(str(binary), undefined_symbols(binary)) for binary in binaries]
    for name, symbols in sources:
        found = categories_of(symbols)
        print(f'--- nm -u {name}: {len(symbols)} undefined symbols')
        for line in symbols:
            print(f'    {line.strip()}')
        print(f'--- {name}: required reason APIs '
              + (', '.join(f'{c} ({" ".join(s)})' for c, s in sorted(found.items())) or 'none'))
        for category, symbols_found in found.items():
            used.setdefault(category, set()).update(f'{name}: {symbol}' for symbol in symbols_found)
    missing = sorted(category for category in used if category not in declared)
    for category in missing:
        print(f'NOT declared: {category}, called by {", ".join(sorted(used[category]))}')
    return 1 if missing or problems else 0


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest='action', required=True)
    plist = sub.add_parser('plist')
    plist.add_argument('app', type=pathlib.Path)
    strings = sub.add_parser('strings')
    strings.add_argument('folder', type=pathlib.Path)
    reasons = sub.add_parser('reasons')
    reasons.add_argument('--manifest', type=pathlib.Path, required=True)
    reasons.add_argument('--nm-output', action='append', default=[], metavar='NAME=FILE')
    reasons.add_argument('binaries', nargs='*', type=pathlib.Path)
    args = parser.parse_args(argv)
    if args.action == 'plist':
        return check_plist(args.app)
    if args.action == 'strings':
        return check_strings(args.folder)
    outputs = []
    for item in args.nm_output:
        name, sep, path = item.partition('=')
        if not sep:
            parser.error(f'--nm-output {item}: NAME=FILE')
        outputs.append((name, path))
    if not outputs and not args.binaries:
        parser.error('reasons needs binaries or --nm-output')
    return check_reasons(args.manifest, outputs, args.binaries)


if __name__ == '__main__':
    sys.exit(main())
