#!/usr/bin/env python3
"""The switch of the light transfer (VORQALUX, mobile/packages/immuch_vorqalux) for the CI, and its check on what a build
made.

The light transfer ships in the builds published on GitHub only, not in the store builds (Google Play, the Meta Horizon
Store, the App Store), until VORQALUX has answered on the RaptorQ IPR disclosures (decision of 17 December 2026). It
has two halves, which this script moves together so that they never differ:

  * the user-define light_link under hooks: of mobile/pubspec.yaml (false in git), which tells the build hook of
    immuch_vorqalux to build libvorqalux_rx;
  * --dart-define=IMMUCH360_LIGHT_LINK=true, which builds the Dart side and the licence page entry in, and which
    mobile/android/app/build.gradle reads to compile the Kotlin side and keep the library in the APK.

  light_link_switch.py on        light_link: true, and LIGHT_LINK_DEFINE=--dart-define=IMMUCH360_LIGHT_LINK=true in
                                 $GITHUB_ENV (when set) for the build commands of the next steps
  light_link_switch.py off       light_link: false, and LIGHT_LINK_DEFINE empty
  light_link_switch.py status    print the switch
  light_link_switch.py check --expect on|off PACKAGE ...
                                 a built APK, App Bundle, ZIP, or folder (a Linux bundle, the Windows folder, a .app)
                                 holds the library and the Dart code of the light transfer (on), or neither (off)

--pubspec points at another file (the tests use fixtures).
"""
from __future__ import annotations

import argparse
import os
import pathlib
import re
import sys
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
PUBSPEC = ROOT / 'mobile' / 'pubspec.yaml'
DEFINE = '--dart-define=IMMUCH360_LIGHT_LINK=true'
# Either line ending: a Windows checkout may give the pubspec CRLF, which the script keeps as it finds it
SWITCH = re.compile(r'^(hooks:\r?\n  user_defines:\r?\n    immuch_vorqalux:\r?\n      light_link: )(true|false)(?=\r?\n|\Z)',
                    re.MULTILINE)
# The library on each system, as Flutter packages a code asset
LIBRARY = re.compile(r'(^|/)(libvorqalux_rx\.so|vorqalux_rx\.dll|libvorqalux_rx\.dylib|vorqalux_rx\.framework/)')
# The compiled Dart of the app: libapp.so (Android, Linux), app.so (Windows), App.framework/App (macOS)
DART = re.compile(r'(^|/)(libapp\.so|app\.so|App\.framework/(Versions/A/)?App)$')
# A text of the licence page entry, compiled into the Dart code only with the switch (vorqalux_licenses.dart)
MARKER = b'VORQALUX, the light transfer library'


def read_switch(text: str) -> bool:
    found = SWITCH.findall(text)
    if len(found) != 1:
        raise SystemExit('the hooks: user_defines: immuch_vorqalux: light_link: block is not in the pubspec once')
    return found[0][1] == 'true'


def write_switch(text: str, on: bool) -> str:
    read_switch(text)
    return SWITCH.sub(lambda match: match.group(1) + ('true' if on else 'false'), text)


def entries(package: pathlib.Path):
    """(name, reader of its bytes) for each file of a package: a zip (APK, AAB, ZIP) or a folder"""
    if package.is_dir():
        for path in sorted(package.rglob('*')):
            if path.is_file():
                yield path.relative_to(package).as_posix(), path.read_bytes
    else:
        with zipfile.ZipFile(package) as archive:
            for name in archive.namelist():
                yield name, (lambda name=name: archive.read(name))


def inspect(package: pathlib.Path) -> tuple:
    """The files of the library in [package], and how many of its compiled Dart files carry the light transfer"""
    libraries, dart, marked = [], 0, 0
    for name, read in entries(package):
        if LIBRARY.search(name):
            libraries.append(name)
        if DART.search(name):
            dart += 1
            if MARKER in read():
                marked += 1
    return libraries, dart, marked


def check(packages: list, expect_on: bool) -> int:
    failed = False
    for package in packages:
        libraries, dart, marked = inspect(package)
        if dart == 0:
            print(f'{package}: no compiled Dart code found (libapp.so, app.so or App.framework/App)')
            failed = True
            continue
        if expect_on:
            ok = bool(libraries) and marked == dart
        else:
            ok = not libraries and marked == 0
        verdict = 'as expected' if ok else 'NOT as expected'
        print(f'{package}: {verdict} ({"on" if expect_on else "off"}): library files {libraries or "none"}, '
              f'compiled Dart with the light transfer {marked} of {dart}')
        failed = failed or not ok
    return 1 if failed else 0


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('action', choices=['on', 'off', 'status', 'check'])
    parser.add_argument('packages', nargs='*', type=pathlib.Path)
    parser.add_argument('--expect', choices=['on', 'off'])
    parser.add_argument('--pubspec', type=pathlib.Path, default=PUBSPEC)
    # Intermixed: the packages may follow --expect (Python before 3.12 stops the list of positionals at an option)
    args = parser.parse_intermixed_args(argv)

    if args.action == 'check':
        if not args.expect or not args.packages:
            parser.error('check needs --expect and at least one package')
        return check(args.packages, args.expect == 'on')

    with open(args.pubspec, encoding='utf-8', newline='') as pubspec:
        text = pubspec.read()
    if args.action == 'status':
        print(f'light transfer: {"on" if read_switch(text) else "off"}')
        return 0
    on = args.action == 'on'
    # The line endings as read, and \n alone in GITHUB_ENV, where a \r would end up in the define on Windows
    # The new text first: a pubspec without the block is refused before it is opened for writing, never emptied
    switched = write_switch(text, on)
    with open(args.pubspec, 'w', encoding='utf-8', newline='') as pubspec:
        pubspec.write(switched)
    github_env = os.environ.get('GITHUB_ENV')
    if github_env:
        with open(github_env, 'a', encoding='utf-8', newline='') as env:
            env.write(f'LIGHT_LINK_DEFINE={DEFINE if on else ""}\n')
    print(f'light transfer: {args.action} (light_link: {"true" if on else "false"} in {args.pubspec.name}'
          f'{", LIGHT_LINK_DEFINE=" + (DEFINE if on else "") if github_env else ""})')
    return 0


if __name__ == '__main__':
    sys.exit(main())
