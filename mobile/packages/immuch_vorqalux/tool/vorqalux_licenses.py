#!/usr/bin/env python3
"""Writes lib/src/vorqalux_licenses.dart: the licence page entries of the light transfer's library.

libvorqalux_rx is VORQALUX (Apache-2.0, with its NOTICE) and the crates.io crates it links. Flutter's licence page lists
the Dart packages only, so this reads the dependency closure of the crate vorqalux-capi-rx at the pin, the normal
dependencies only (no build or dev dependency, nothing of the tests), for every target the hook builds, and writes the
licence files each crate carries in its package (LICENSE*, LICENCE*, COPYING*, NOTICE*, UNLICENSE), identical texts
once. VORQALUX's own crates are covered by its LICENSE and NOTICE.

  vorqalux_licenses.py                 write the Dart file from the submodule (cargo metadata, then cargo fetch for the
                                       crate sources, which needs the network once)
  vorqalux_licenses.py --check         exit 1 when the committed file differs from what it would write

Run with the toolchain of the hook (cargo of the channel of native/crates/native_core_ffi/rust-toolchain.toml on the
PATH, or RUSTUP_TOOLCHAIN set to it), at each move of the pin. What it writes is formatted as dart format --page-width
120 leaves it.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import pathlib
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
PACKAGE = HERE.parent
SUBMODULE = PACKAGE / 'third_party' / 'vorqalux'
OUTPUT = PACKAGE / 'lib' / 'src' / 'vorqalux_licenses.dart'
CRATE = 'vorqalux-capi-rx'
# The targets of lib/src/vorqalux_build.dart
TARGETS = (
    'armv7-linux-androideabi',
    'aarch64-linux-android',
    'x86_64-linux-android',
    'x86_64-unknown-linux-gnu',
    'x86_64-pc-windows-msvc',
    'aarch64-apple-darwin',
    'x86_64-apple-darwin',
)
LICENCE_FILES = ('LICENSE', 'LICENCE', 'COPYING', 'NOTICE', 'UNLICENSE')


def cargo(*args: str) -> str:
    return subprocess.run(['cargo', *args, '--manifest-path', str(SUBMODULE / 'Cargo.toml')], check=True,
                          capture_output=True, text=True).stdout


def closure(target: str) -> set:
    """The package ids the crate links on [target]: its normal dependencies, transitively. A procedural macro runs in
    the compiler and is not linked: it and what only it brings are left out"""
    metadata = json.loads(cargo('metadata', '--format-version', '1', '--locked', '--filter-platform', target))
    nodes = {node['id']: node for node in metadata['resolve']['nodes']}
    macros = {package['id'] for package in metadata['packages']
              if any('proc-macro' in target['kind'] for target in package['targets'])}
    start = next(package['id'] for package in metadata['packages'] if package['name'] == CRATE)
    seen, todo = set(), [start]
    while todo:
        current = todo.pop()
        if current in seen or current in macros:
            continue
        seen.add(current)
        for dep in nodes[current]['deps']:
            if any(kind['kind'] is None for kind in dep['dep_kinds']):
                todo.append(dep['pkg'])
    return seen


def licence_texts(manifest_path: str) -> list:
    folder = pathlib.Path(manifest_path).parent
    files = sorted(path for path in folder.iterdir()
                   if path.is_file() and path.name.upper().startswith(LICENCE_FILES))
    return [(path.name, path.read_text(encoding='utf-8', errors='replace').replace('\r\n', '\n').strip() + '\n')
            for path in files]


def fallback_text(package: dict, apache: str) -> str:
    """The licence of a crate whose package carries no licence file (jni 0.22.4 at web-v0.3.0): what its Cargo.toml
    says, then the text of the licence the app takes it under, Apache 2.0 when offered (VORQALUX's own LICENSE is that
    text), else MIT with its authors"""
    licence = package.get('license') or ''
    authors = ', '.join(package.get('authors') or []) or 'its authors'
    head = (f"{package['name']} {package['version']} has no licence file in its package; its Cargo.toml says "
            f"\"{licence}\", authors {authors}, {package.get('repository') or ''}.\n\n")
    if 'Apache-2.0' in licence:
        return head + 'Used under the Apache License 2.0:\n\n' + apache
    if 'MIT' in licence:
        return head + MIT.format(authors=authors)
    raise SystemExit(f"{package['name']} {package['version']}: no licence file and no licence this tool can write")


MIT = """Used under the MIT License:

Copyright (c) {authors}

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
documentation files (the "Software"), to deal in the Software without restriction, including without limitation the
rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit
persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the
Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
"""


def dart_string(text: str) -> str:
    if "'''" in text:
        raise SystemExit("a licence text holds ''': write it another way")
    return "r'''" + text + "'''"


def render() -> str:
    pin = subprocess.run(['git', '-C', str(SUBMODULE), 'rev-parse', 'HEAD'], check=True, capture_output=True,
                         text=True).stdout.strip()
    cargo('fetch', '--locked')
    metadata = json.loads(cargo('metadata', '--format-version', '1', '--locked'))
    packages = {package['id']: package for package in metadata['packages']}
    ids = set()
    for target in TARGETS:
        ids |= closure(target)
    third_party = sorted((packages[i] for i in ids if packages[i]['source'] is not None),
                         key=lambda package: (package['name'], package['version']))
    licence = (SUBMODULE / 'LICENSE').read_text(encoding='utf-8').replace('\r\n', '\n').strip() + '\n'
    texts, text_index, crates = [], {}, []
    for package in third_party:
        found = licence_texts(package['manifest_path'])
        if not found:
            found = [('(Cargo.toml)', fallback_text(package, licence))]
        indices = []
        for _, text in found:
            digest = hashlib.sha256(text.encode()).hexdigest()
            if digest not in text_index:
                text_index[digest] = len(texts)
                texts.append(text)
            indices.append(text_index[digest])
        crates.append((package['name'], package['version'], package.get('license') or '?', indices))
    notice = (SUBMODULE / 'NOTICE').read_text(encoding='utf-8').replace('\r\n', '\n').strip() + '\n'
    lines = [
        '// GENERATED by tool/vorqalux_licenses.py: never edited by hand. The licence page entries of the light',
        "// transfer's library, libvorqalux_rx: VORQALUX (Apache-2.0 and its NOTICE) and the crates of crates.io it",
        f'// links, the normal dependencies of {CRATE} at the pin {pin} for the targets of the hook',
        f'// ({", ".join(TARGETS)}): {len(crates)} crates, {len(texts)} distinct licence texts.',
        '',
        "import 'package:flutter/foundation.dart';",
        '',
        '/// The commit of VORQALUX these entries were written from',
        f"const vorqaluxLicensesPin = '{pin}';",
        '',
        '/// The entries: VORQALUX first, then each crate, its licence texts after a line that names it',
        'Stream<LicenseEntry> vorqaluxLicenseEntries() async* {',
        "  yield LicenseEntryWithLineBreaks(const ['VORQALUX'], '$_vorqaluxIntro\\n\\n$_vorqaluxNotice\\n$_vorqaluxLicense');",
        '  for (final (name, version, licence, texts) in _crates) {',
        '    yield LicenseEntryWithLineBreaks(',
        '      [name],',
        '      [',
        "        '$name $version ($licence), linked into libvorqalux_rx, the receiving library of the light transfer.',",
        '        for (final index in texts) _texts[index],',
        "      ].join('\\n\\n'),",
        '    );',
        '  }',
        '}',
        '',
        'const _vorqaluxIntro =',
        "    'VORQALUX, the light transfer library (libvorqalux_rx, built from its sources at the commit $vorqaluxLicensesPin of '",
        "    'https://github.com/freeKC/VORQALUX): Copyright 2026 APROGSYS, under the Apache License 2.0.';",
        '',
        f'const _vorqaluxNotice = {dart_string(notice)};',
        '',
        f'const _vorqaluxLicense = {dart_string(licence)};',
        '',
        'const _crates = <(String, String, String, List<int>)>[',
    ]
    for name, version, licence_id, indices in crates:
        lines.append(f"  ('{name}', '{version}', '{licence_id}', {indices}),")
    lines += ['];', '', 'const _texts = <String>[']
    for text in texts:
        lines.append(f'  {dart_string(text)},')
    lines += ['];', '']
    return '\n'.join(lines)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--check', action='store_true', help='compare with the committed file instead of writing it')
    args = parser.parse_args(argv)
    if not (SUBMODULE / 'Cargo.toml').exists():
        print(f'{SUBMODULE} is empty: git submodule update --init --depth 1 {SUBMODULE.relative_to(PACKAGE.parents[2])}')
        return 2
    text = render()
    if args.check:
        same = OUTPUT.exists() and OUTPUT.read_text(encoding='utf-8') == text
        print(f'{OUTPUT.name}: ' + ('as written' if same else 'differs from what the pin gives: run the tool'))
        return 0 if same else 1
    OUTPUT.write_text(text, encoding='utf-8')
    print(f'{OUTPUT.name} written')
    return 0


if __name__ == '__main__':
    sys.exit(main())
