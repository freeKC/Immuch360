import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'ci_scripts.dart';

/// The two phone plugin lists of a plugin baseline, and the desktop ones of a plugins file
const _android = ['connectivity_plus', 'path_provider_android', 'photo_manager'];
const _ios = ['connectivity_plus', 'path_provider_foundation', 'photo_manager'];

String _pluginsFile({List<String> android = _android, List<String> ios = _ios, List<String> windows = const []}) {
  List<Map<String, Object>> entries(List<String> names) => [
    for (final name in names) {'name': name, 'path': '/pub/$name/', 'dependencies': <String>[]},
  ];
  return jsonEncode({
    'plugins': {
      'android': entries(android),
      'ios': entries(ios),
      'windows': entries(windows),
      'linux': [],
      'macos': [],
    },
  });
}

const _goodWorkflow = '''
name: Fixture
on:
  pull_request:
permissions:
  contents: read
jobs:
  windows:
    runs-on: windows-2022
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - uses: subosito/flutter-action@1a449444c387b1966244ae4d4f8c696479add0b2 # v2.23.0
        with:
          flutter-version: 3.47.2
      - run: flutter build windows
''';

/// The shape of .github/workflows/immuch360-desktop-release.yml: the build workflow called with read permissions, a
/// release job that writes the contents, on desktop-v* tags and by hand
const _releaseWorkflow = '''
name: Release fixture
on:
  push:
    tags: ['desktop-v*']
  workflow_dispatch:
permissions: {}
jobs:
  build:
    uses: ./.github/workflows/immuch360-desktop.yml
    permissions:
      contents: read
  release:
    needs: build
    runs-on: ubuntu-24.04
    permissions:
      contents: write
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - run: python3 .github/desktop/desktop_release.py --repo "\$GITHUB_REPOSITORY" --tag "\$GITHUB_REF_NAME"
        env:
          GH_TOKEN: \${{ github.token }}
''';

/// The job of a release workflow that signs the Windows files, with the credentials of the signing account in the env
/// of the step that signs
const _signJob = r'''
  sign-windows:
    needs: build
    runs-on: windows-2022
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - name: Sign
        env:
          AZURE_TENANT_ID: ${{ secrets.AZURE_TENANT_ID }}
          AZURE_CLIENT_ID: ${{ secrets.AZURE_CLIENT_ID }}
          AZURE_CLIENT_SECRET: ${{ secrets.AZURE_CLIENT_SECRET }}
        run: python .github/desktop/windows_sign.py bundle
''';

/// The job of a release workflow that signs the macOS app with the Developer ID of the project, the certificate and
/// the notary key in the env of the steps that use them
const _signMacJob = r'''
  sign-macos:
    needs: build
    runs-on: macos-15
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - name: Keychain
        env:
          APPLE_DEVID_P12_BASE64: ${{ secrets.APPLE_DEVID_P12_BASE64 }}
          APPLE_DEVID_P12_PASSWORD: ${{ secrets.APPLE_DEVID_P12_PASSWORD }}
        run: security import "$RUNNER_TEMP/devid.p12"
      - name: Notarise
        env:
          APPLE_NOTARY_KEY_P8_BASE64: ${{ secrets.APPLE_NOTARY_KEY_P8_BASE64 }}
          APPLE_NOTARY_KEY_ID: ${{ secrets.APPLE_NOTARY_KEY_ID }}
          APPLE_NOTARY_ISSUER_ID: ${{ secrets.APPLE_NOTARY_ISSUER_ID }}
        run: xcrun notarytool submit app.zip --wait
''';

/// The two jobs of the desktop workflow that build stable-diffusion.cpp (lot P2), as immuch360-desktop.yml has them
const _sdcppJobs = r'''
  sdcpp-windows:
    runs-on: windows-2022
    needs: codegen
    if: ${{ inputs.sdcpp || needs.codegen.outputs.sdcpp_lock_changed == 'true' }}
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - run: python .github/desktop/ai/sdcpp_build.py pack --system windows-x64
      - name: Upload the archive
        uses: actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a # v7.0.1
        with:
          path: dist/${{ steps.lock.outputs.artifact }}
  sdcpp-linux:
    runs-on: ubuntu-22.04
    needs: codegen
    if: ${{ inputs.sdcpp || needs.codegen.outputs.sdcpp_lock_changed == 'true' }}
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - run: python3 .github/desktop/ai/sdcpp_build.py pack --system linux-x64
''';

/// The two jobs of the desktop workflow that build COLMAP (lot SP1 of the splat maker), as immuch360-desktop.yml has them
const _colmapJobs = r'''
  colmap-windows:
    runs-on: windows-2022
    needs: codegen
    if: ${{ inputs.colmap || needs.codegen.outputs.colmap_lock_changed == 'true' }}
    timeout-minutes: 300
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - uses: actions/cache/restore@55cc8345863c7cc4c66a329aec7e433d2d1c52a9 # v6.1.0
        with:
          path: ${{ runner.temp }}/vcpkg-archives
          key: colmap-vcpkg-${{ steps.lock.outputs.cache_key }}-${{ github.run_id }}
      - run: python .github/desktop/ai/colmap_build.py pack --system windows-x64
      - name: Upload the archive
        uses: actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a # v7.0.1
        with:
          path: dist/${{ steps.lock.outputs.artifact }}
  colmap-linux:
    runs-on: ubuntu-22.04
    needs: codegen
    if: ${{ inputs.colmap || needs.codegen.outputs.colmap_lock_changed == 'true' }}
    timeout-minutes: 300
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - run: python3 .github/desktop/ai/colmap_build.py pack --system linux-x64
''';

/// The two jobs of the desktop workflow that build Brush (lot SP2 of the splat scenes), as immuch360-desktop.yml has
/// them
const _brushJobs = r'''
  brush-windows:
    runs-on: windows-2022
    needs: codegen
    if: ${{ inputs.brush || needs.codegen.outputs.brush_lock_changed == 'true' }}
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - run: python .github/desktop/ai/brush_build.py pack --system windows-x64
      - name: Upload the archive
        uses: actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a # v7.0.1
        with:
          path: dist/${{ steps.lock.outputs.artifact }}
  brush-linux:
    runs-on: ubuntu-22.04
    needs: codegen
    if: ${{ inputs.brush || needs.codegen.outputs.brush_lock_changed == 'true' }}
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - run: python3 .github/desktop/ai/brush_build.py pack --system linux-x64
''';

/// The release workflow with the with_sdcpp input, as immuch360-desktop-release.yml has it: passed to the build only,
/// and the release job never running with it nor with sign_test
const _releaseWithSdcpp = '''
name: Release fixture
on:
  push:
    tags: ['desktop-v*']
  workflow_dispatch:
    inputs:
      sign_test:
        type: boolean
      with_sdcpp:
        type: boolean
permissions: {}
jobs:
  build:
    uses: ./.github/workflows/immuch360-desktop.yml
    permissions:
      contents: read
    with:
      sdcpp: \${{ inputs.with_sdcpp == true }}
  release:
    needs: build
    if: \${{ !inputs.sign_test && !inputs.with_sdcpp }}
    runs-on: ubuntu-24.04
    permissions:
      contents: write
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - run: python3 .github/desktop/desktop_release.py
''';

/// The release workflow with the with_splat input (lot SP14): COLMAP and Brush passed to the build only, and the release
/// job never running with it nor with sign_test
final _releaseWithSplat = _releaseWithSdcpp
    .replaceFirst('      with_sdcpp:\n        type: boolean\n', '      with_splat:\n        type: boolean\n')
    .replaceFirst(
      'sdcpp: \${{ inputs.with_sdcpp == true }}',
      'colmap: \${{ inputs.with_splat == true }}\n      brush: \${{ inputs.with_splat == true }}',
    )
    .replaceFirst('!inputs.with_sdcpp', '!inputs.with_splat');

const _mise = '''
[tools]
java = "21.0.2"

[tools."aqua:flutter/flutter"]
version = "3.47.2"
''';

/// A small ELF file as keep_android_symbols.py reads it: 64 or 32 bit, little endian, with a GNU build ID note holding
/// [buildId] (hexadecimal; no note when empty), a .text section holding [text] when it is not empty, and a symbol
/// table section when [symtab]
List<int> _elf(String buildId, {bool is64 = true, bool symtab = true, String text = ''}) {
  final id = [for (var i = 0; i < buildId.length; i += 2) int.parse(buildId.substring(i, i + 2), radix: 16)];
  // The note: owner GNU, type NT_GNU_BUILD_ID
  final note = id.isEmpty ? <int>[] : [4, 0, 0, 0, id.length, 0, 0, 0, 3, 0, 0, 0, ...'GNU'.codeUnits, 0, ...id];
  final code = text.codeUnits;
  final symbols = List.filled(symtab ? 24 : 0, 0);
  final names = [0, ...'.text'.codeUnits, 0];
  final word = is64 ? 8 : 4;
  final headerSize = is64 ? 64 : 52;
  final textAt = headerSize + note.length;
  final symbolsAt = textAt + code.length;
  final namesAt = symbolsAt + symbols.length;
  // Name, type (SHT_NOTE 7, SHT_PROGBITS 1, SHT_SYMTAB 2, SHT_STRTAB 3), offset and size of each section
  final sections = [
    (0, 0, 0, 0),
    if (note.isNotEmpty) (0, 7, headerSize, note.length),
    if (code.isNotEmpty) (1, 1, textAt, code.length),
    if (symtab) (0, 2, symbolsAt, symbols.length),
    (0, 3, namesAt, names.length),
  ];
  final bytes = <int>[];
  void put(int value, int size) => bytes.addAll([for (var i = 0; i < size; i++) (value >> (8 * i)) & 0xFF]);

  // The header of a shared object, its section headers at the end, the names last of them
  bytes.addAll([0x7F, 0x45, 0x4C, 0x46, if (is64) 2 else 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
  put(3, 2);
  put(is64 ? 183 : 40, 2);
  put(1, 4);
  put(0, word * 2);
  put(namesAt + names.length, word);
  put(0, 4);
  put(headerSize, 2);
  put(is64 ? 56 : 32, 2);
  put(0, 2);
  put(is64 ? 64 : 40, 2);
  put(sections.length, 2);
  put(sections.length - 1, 2);
  bytes.addAll([...note, ...code, ...symbols, ...names]);
  for (final (name, type, offset, size) in sections) {
    put(name, 4);
    put(type, 4);
    put(0, word * 2);
    put(offset, word);
    put(size, word);
    put(0, 8 + word * 2);
  }
  return bytes;
}

/// Writes the zip [path] holding [entries] (names with forward slashes, their bytes), with the zipfile module of the
/// Python that runs the scripts
void _zip(String path, Map<String, List<int>> entries) {
  final staging = Directory.systemTemp.createTempSync('immuch360_zip_');
  try {
    for (final entry in entries.entries) {
      final file = File(p.joinAll([staging.path, ...entry.key.split('/')]));
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(entry.value);
    }
    final command = python!;
    final tops = {for (final name in entries.keys) name.split('/').first};
    final arguments = [...command.skip(1), '-m', 'zipfile', '-c', path, ...tops];
    final result = Process.runSync(command.first, arguments, workingDirectory: staging.path);
    if (result.exitCode != 0) {
      throw StateError('zipfile: ${result.stdout}${result.stderr}');
    }
  } finally {
    staging.deleteSync(recursive: true);
  }
}

void main() {
  final folders = <Directory>[];

  Directory tree(Map<String, String> files) {
    final root = fixtureTree(files);
    folders.add(root);
    return root;
  }

  tearDown(() {
    for (final folder in folders) {
      if (folder.existsSync()) {
        folder.deleteSync(recursive: true);
      }
    }
    folders.clear();
  });

  group('check_plugin_baseline.py', () {
    ScriptRun check(Directory root, String plugins, {List<String> extra = const []}) {
      writeFiles(root, {'plugins.json': plugins});
      return runCiScript('check_plugin_baseline.py', [
        '--plugins',
        p.join(root.path, 'plugins.json'),
        '--baseline',
        p.join(root.path, 'baseline.json'),
        ...extra,
      ]);
    }

    test('passes when the Android and iOS lists equal the baseline', () {
      final root = tree({
        'baseline.json': jsonEncode({'android': _android, 'ios': _ios}),
      });
      final run = check(root, _pluginsFile());
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('android: 3 plugins, as the baseline'));
    });

    test('fails when a package joins the Android build, and names it', () {
      final root = tree({
        'baseline.json': jsonEncode({'android': _android, 'ios': _ios}),
      });
      final run = check(root, _pluginsFile(android: [..._android, 'window_manager']));
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains("android: plugins added ['window_manager'], removed []"));
    });

    test('fails when a plugin leaves the iOS build', () {
      final root = tree({
        'baseline.json': jsonEncode({'android': _android, 'ios': _ios}),
      });
      final run = check(root, _pluginsFile(ios: _ios.sublist(1)));
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains("removed ['connectivity_plus']"));
    });

    test('lets the desktop lists grow', () {
      final root = tree({
        'baseline.json': jsonEncode({'android': _android, 'ios': _ios}),
      });
      final run = check(root, _pluginsFile(windows: ['window_manager', 'screen_retriever_windows']));
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('windows 2'));
    });

    test('asks for pub get when the plugin file is missing', () {
      final root = tree({'baseline.json': '{}'});
      final run = runCiScript('check_plugin_baseline.py', [
        '--plugins',
        p.join(root.path, 'missing.json'),
        '--baseline',
        p.join(root.path, 'baseline.json'),
      ]);
      expect(run.exitCode, 2, reason: '$run');
      expect(run.output, contains('flutter pub get'));
    });

    test('--update writes the phone lists only, which then pass', () {
      final root = tree({'baseline.json': '{}'});
      expect(check(root, _pluginsFile(windows: ['window_manager']), extra: ['--update']).exitCode, 0);
      final baseline = jsonDecode(File(p.join(root.path, 'baseline.json')).readAsStringSync()) as Map<String, dynamic>;
      expect(baseline.keys, unorderedEquals(['android', 'ios']));
      expect(baseline['android'], _android);
      expect(check(root, _pluginsFile()).exitCode, 0);
    });
  }, skip: skipCiScripts);

  group('check_platform_ternaries.py', () {
    ScriptRun check(Directory root, Map<String, int> allowed) {
      writeFiles(root, {'allowlist.json': jsonEncode(allowed)});
      return runCiScript('check_platform_ternaries.py', [
        '--root',
        root.path,
        '--allowlist',
        p.join(root.path, 'allowlist.json'),
      ]);
    }

    test('passes with the ternaries of the allow list', () {
      final root = tree({'mobile/lib/a.dart': 'final dir = Platform.isIOS ? "Documents" : "DCIM";\n'});
      final run = check(root, {'mobile/lib/a.dart': 1});
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('1 iOS or Android ternaries in 1 files, none new'));
    });

    test('fails on a new one, also when the question mark is on the next line', () {
      final root = tree({
        'mobile/lib/a.dart':
            'final a = Platform.isIOS ? 1 : 2;\nfinal b = CurrentPlatform.isAndroid\n    ? 3\n    : 4;\n',
      });
      final run = check(root, {'mobile/lib/a.dart': 1});
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('mobile/lib/a.dart: 2 iOS or Android ternaries, 1 allowed'));
    });

    test('fails on a ternary in a file the list does not name', () {
      final root = tree({'mobile/lib/new.dart': 'final a = Platform.isAndroid ? 1 : 2;\n'});
      expect(check(root, {}).exitCode, 1);
    });

    test('does not count ?? and ?. nor generated files', () {
      final root = tree({
        'mobile/lib/a.dart': 'final a = flag(Platform.isIOS ?? false);\nfinal b = maybe?.isIOS;\n',
        'mobile/lib/a.g.dart': 'final a = Platform.isIOS ? 1 : 2;\n',
        'mobile/lib/b.freezed.dart': 'final a = Platform.isAndroid ? 1 : 2;\n',
      });
      expect(check(root, {}).exitCode, 0);
    });

    test('says when a file has fewer than allowed, without failing', () {
      final root = tree({'mobile/lib/a.dart': 'final a = 1;\n'});
      final run = check(root, {'mobile/lib/a.dart': 1});
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('fewer ternaries than allowed in: mobile/lib/a.dart'));
    });
  }, skip: skipCiScripts);

  group('check_desktop_imports.py', () {
    ScriptRun check(Directory root) => runCiScript('check_desktop_imports.py', ['--root', root.path]);

    test('lets lib/desktop import the desktop packages', () {
      final root = tree({
        'mobile/lib/desktop/window/window_setup.dart': "import 'package:window_manager/window_manager.dart';\n",
        'mobile/lib/desktop/video/player.dart': "import 'package:media_kit/media_kit.dart';\n",
      });
      final run = check(root);
      expect(run.exitCode, 0, reason: '$run');
    });

    test('lets a shared file hand over to lib/desktop', () {
      final root = tree({
        'mobile/lib/main.dart': "import 'package:immich_mobile/desktop/platform/desktop_apis.dart';\n",
        'mobile/lib/other.dart': "import 'package:media_kit_extra/thing.dart';\n",
        // The darwin side of a plugin serves iOS too
        'mobile/lib/auth.dart': "import 'package:local_auth_darwin/local_auth_darwin.dart';\n",
      });
      final run = check(root);
      expect(run.exitCode, 0, reason: '$run');
    });

    test('fails on a desktop package imported or exported by a shared file, main_desktop.dart included', () {
      final root = tree({
        'mobile/lib/main_desktop.dart': "import 'package:window_manager/window_manager.dart';\n",
        'mobile/lib/services/video.dart': "export 'package:media_kit/media_kit.dart' show Player;\n",
        'mobile/lib/utils/win.dart': "import\n    'package:win32/win32.dart';\n",
      });
      final run = check(root);
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('mobile/lib/main_desktop.dart: imports package:window_manager'));
      expect(run.output, contains('mobile/lib/services/video.dart: imports package:media_kit'));
      expect(run.output, contains('mobile/lib/utils/win.dart: imports package:win32'));
    });

    test('fails on the desktop side of a federated plugin imported by a shared file', () {
      final root = tree({
        'mobile/lib/utils/files.dart': "import 'package:path_provider_windows/path_provider_windows.dart';\n",
        'mobile/lib/utils/picker.dart': "import 'package:file_selector_linux/file_selector_linux.dart';\n",
        'mobile/lib/desktop/library/roots.dart': "import 'package:path_provider_windows/path_provider_windows.dart';\n",
      });
      final run = check(root);
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('mobile/lib/utils/files.dart: imports package:path_provider_windows'));
      expect(run.output, contains('mobile/lib/utils/picker.dart: imports package:file_selector_linux'));
      expect(run.output, isNot(contains('roots.dart')));
    });
  }, skip: skipCiScripts);

  group('check_platform_audit.py', () {
    String audit(List<String> rows) => [
      '# Platform audit',
      '',
      '| Line (build 20) | What the line decides | Windows, Linux, macOS |',
      '|---|---|---|',
      for (final row in rows) '| `$row` | something | right |',
      '',
      '## Desktop gates added outside these lines',
      '',
      '| File | Hand over |',
      '|---|---|',
      '| `lib/main.dart` | the start |',
    ].join('\n');

    ScriptRun check(Directory root) => runCiScript('check_platform_audit.py', ['--root', root.path]);

    const twoLines = 'if (Platform.isAndroid) {}\nfinal ios = CurrentPlatform.isIOS;\n';

    test('passes when each platform line of a file has a row', () {
      final root = tree({
        'mobile/lib/a.dart': twoLines,
        'mobile/lib/desktop/platform/PLATFORM-AUDIT.md': audit(['lib/a.dart:1', 'lib/a.dart:2']),
      });
      final run = check(root);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('2 platform lines in 1 files'));
    });

    test('fails on a platform line without a row, and names the file', () {
      final root = tree({
        'mobile/lib/a.dart': '$twoLines\nfinal x = Platform.isIOS && true;\n',
        'mobile/lib/b.dart': 'final y = Platform.isAndroid;\n',
        'mobile/lib/desktop/platform/PLATFORM-AUDIT.md': audit(['lib/a.dart:1', 'lib/a.dart:2']),
      });
      final run = check(root);
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('mobile/lib/a.dart: 3 platform lines, 2 rows'));
      expect(run.output, contains('mobile/lib/b.dart: 1 platform lines, 0 rows'));
    });

    test('leaves out lib/desktop, generated files and lines without a platform test', () {
      final root = tree({
        'mobile/lib/desktop/x.dart': 'final a = Platform.isIOS;\n',
        'mobile/lib/a.g.dart': 'final a = Platform.isAndroid;\n',
        'mobile/lib/c.dart': 'final a = Platform.isWindows || CurrentPlatform.isDesktop;\n',
        'mobile/lib/desktop/platform/PLATFORM-AUDIT.md': audit([]),
      });
      expect(check(root).exitCode, 0);
    });

    test('says which rows lost their line, without failing', () {
      final root = tree({
        'mobile/lib/a.dart': 'final a = 1;\n',
        'mobile/lib/desktop/platform/PLATFORM-AUDIT.md': audit(['lib/a.dart:1']),
      });
      final run = check(root);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('the table can drop them): lib/a.dart'));
    });

    test('stops when the table is missing', () {
      final root = tree({'mobile/lib/a.dart': twoLines});
      expect(check(root).exitCode, 2);
    });
  }, skip: skipCiScripts);

  group('check_pigeon_desktop.py', () {
    ScriptRun check(Directory root, Map<String, String> reasons) {
      writeFiles(root, {'not-on-desktop.json': jsonEncode(reasons)});
      return runCiScript('check_pigeon_desktop.py', [
        '--root',
        root.path,
        '--not-on-desktop',
        p.join(root.path, 'not-on-desktop.json'),
      ]);
    }

    const pigeon = '''
@HostApi()
abstract class SyncApi {
  void sync();
}

@HostApi(dartHostTestHandler: 'TestTvApi')
abstract class TvApi {
  bool isTv();
}

@FlutterApi()
abstract class SyncEvents {
  void done();
}
''';

    test('passes when each host API has a desktop class or a reason', () {
      final root = tree({
        'mobile/pigeon/sync_api.dart': pigeon,
        'mobile/lib/desktop/library/folder_sync.dart':
            'class FolderSyncApi extends Base<int> implements SyncApi {\n  void sync() {}\n}\n',
      });
      final run = check(root, {'TvApi': 'Android TV only'});
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('SyncApi: FolderSyncApi in mobile/lib/desktop/library/folder_sync.dart'));
      expect(run.output, contains('TvApi: not on the computers, Android TV only'));
      expect(run.output, isNot(contains('SyncEvents')));
    });

    test('fails on a host API with neither, a class named in a comment not counting', () {
      final root = tree({
        'mobile/pigeon/sync_api.dart': pigeon,
        'mobile/lib/desktop/library/folder_sync.dart': '// This class keeps what the class SyncApi {} asked\n',
      });
      final run = check(root, {'TvApi': 'Android TV only'});
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('SyncApi (mobile/pigeon/sync_api.dart): no desktop class'));
    });

    test('says when a reason is no longer needed', () {
      final root = tree({
        'mobile/pigeon/sync_api.dart': pigeon,
        'mobile/lib/desktop/sync.dart': 'class A implements SyncApi {}\nclass B implements TvApi {}\n',
      });
      final run = check(root, {'TvApi': 'Android TV only', 'GoneApi': 'removed upstream'});
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('TvApi now has a desktop class'));
      expect(run.output, contains('GoneApi is no longer a pigeon host API'));
    });
  }, skip: skipCiScripts);

  group('check_android_manifest.py', () {
    const head =
        '<manifest xmlns:android="http://schemas.android.com/apk/res/android"\n'
        '  xmlns:tools="http://schemas.android.com/tools">\n';

    /// A manifest whose MainActivity holds [filters] (the text of its intent filters), [after] after the application
    String manifest(String filters, {String after = ''}) =>
        '$head  <application>\n    <activity android:name=".MainActivity" android:exported="true">\n'
        '$filters    </activity>\n  </application>\n$after</manifest>\n';

    /// An intent filter with [action], [categories] and the [data] elements given by their attributes
    String filter({
      String action = 'android.intent.action.VIEW',
      List<String> categories = const ['DEFAULT', 'BROWSABLE'],
      List<String> data = const [],
      String attributes = '',
    }) => [
      '      <intent-filter$attributes>',
      '        <action android:name="$action" />',
      for (final category in categories) '        <category android:name="android.intent.category.$category" />',
      for (final attributes in data) '        <data $attributes />',
      '      </intent-filter>',
      '',
    ].join('\n');

    ScriptRun check(Directory root, {List<String> options = const []}) =>
        runCiScript('check_android_manifest.py', ['--root', root.path, ...options]);

    test('passes on custom schemes with DEFAULT and BROWSABLE, whatever the flavour and debug manifests hold', () {
      final root = tree({
        'mobile/android/app/src/main/AndroidManifest.xml': manifest(
          [
            filter(data: ['android:scheme="content" android:mimeType="image/*"']),
            filter(data: ['android:scheme="immich"']),
            filter(data: ['android:scheme="immuch360" android:host="pair"']),
            // Sharing to the app is no link: SEND with a type and no scheme
            filter(action: 'android.intent.action.SEND', categories: ['DEFAULT'], data: ['android:mimeType="video/*"']),
          ].join(),
          // Asking whether a browser is installed claims no link
          after:
              '  <queries>\n    <intent>\n      <action android:name="android.intent.action.VIEW" />\n'
              '      <data android:scheme="https" />\n    </intent>\n  </queries>\n',
        ),
        'mobile/android/app/src/quest/AndroidManifest.xml': '$head  <application />\n</manifest>\n',
        'mobile/android/app/src/debug/AndroidManifest.xml': '$head</manifest>\n',
      });
      final run = check(root);
      expect(run.exitCode, 0, reason: '$run');
      expect(
        run.output,
        contains(
          'mobile/android/app/src/main/AndroidManifest.xml: 4 intent filters, schemes content, immich, immuch360, '
          'hosts pair',
        ),
      );
      expect(run.output, contains('mobile/android/app/src/quest/AndroidManifest.xml: 0 intent filters'));
      expect(run.output, contains('3 manifests: no web link to a domain the project does not own, no autoVerify'));
    });

    test("fails on the web links and the autoVerify of another domain, the shape of Immich's filter", () {
      final root = tree({
        'mobile/android/app/src/main/AndroidManifest.xml': manifest(
          filter(
            attributes: ' android:autoVerify="true"',
            data: [
              'android:scheme="https"',
              'android:host="my.immich.app" android:path="/"',
              'android:host="my.immich.app" android:pathPrefix="/albums/"',
            ],
          ),
        ),
      });
      final run = check(root);
      expect(run.exitCode, 1, reason: '$run');
      expect(
        run.output,
        contains('AndroidManifest.xml:5: .MainActivity: web links to my.immich.app, not a domain of the project'),
      );
      expect(run.output, contains('AndroidManifest.xml:5: .MainActivity: autoVerify="true": only a domain of the'));
    });

    test('fails on a web filter with no host, and on an autoVerify that names no web domain', () {
      final root = tree({
        'mobile/android/app/src/main/AndroidManifest.xml': manifest(
          filter(data: ['android:scheme="http"']) +
              filter(attributes: ' android:autoVerify="true"', data: ['android:scheme="immich"']),
        ),
      });
      final run = check(root);
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('web links with no host: the filter would take every http or https address'));
      expect(run.output, contains('AndroidManifest.xml:11: .MainActivity: autoVerify="true"'));
    });

    test('fails on a VIEW filter of a custom scheme without BROWSABLE or DEFAULT, not on another action', () {
      final root = tree({
        'mobile/android/app/src/main/AndroidManifest.xml': manifest(
          [
            filter(categories: ['DEFAULT'], data: ['android:scheme="content" android:mimeType="video/*"']),
            filter(categories: ['BROWSABLE'], data: ['android:scheme="immich"']),
            // An NFC tag is no link to open from a browser
            filter(
              action: 'android.nfc.action.NDEF_DISCOVERED',
              categories: ['DEFAULT'],
              data: ['android:scheme="immich"'],
            ),
          ].join(),
        ),
      });
      final run = check(root);
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('AndroidManifest.xml:5: .MainActivity: VIEW on content:// without the BROWSABLE'));
      expect(run.output, contains('AndroidManifest.xml:10: .MainActivity: VIEW on immich:// without the DEFAULT'));
      expect(RegExp('VIEW on').allMatches(run.output), hasLength(2));
    });

    test('passes the web links of a domain of the project, and leaves out what tools:node removes', () {
      final root = tree({
        'mobile/android/app/src/main/AndroidManifest.xml': manifest(
          filter(
            attributes: ' android:autoVerify="true"',
            data: ['android:scheme="https" android:host="Photos.Example.org"'],
          ),
        ),
        'mobile/android/app/src/quest/AndroidManifest.xml':
            '$head  <application>\n'
            '    <activity android:name=".Gone" tools:node="remove">\n${filter(data: ['android:scheme="https"'])}'
            '    </activity>\n  </application>\n</manifest>\n',
      });
      final run = check(root, options: ['--our-host', 'photos.example.org']);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('hosts photos.example.org'));
      expect(run.output, contains('mobile/android/app/src/quest/AndroidManifest.xml: 0 intent filters'));

      final notOurs = check(root);
      expect(notOurs.exitCode, 1, reason: '$notOurs');
      expect(notOurs.output, contains('web links to photos.example.org'));
    });

    test('reads the manifests it is given, a merged one, and says when there is nothing to read', () {
      final root = tree({
        'build/merged/AndroidManifest.xml': manifest(filter(data: ['android:scheme="content"'], categories: [])),
        'broken.xml': '<manifest><application></manifest>\n',
      });
      final merged = runCiScript('check_android_manifest.py', [
        '--root',
        root.path,
        p.join(root.path, 'build', 'merged', 'AndroidManifest.xml'),
      ]);
      expect(merged.exitCode, 1, reason: '$merged');
      expect(
        merged.output,
        contains(
          'build/merged/AndroidManifest.xml:5: .MainActivity: VIEW on content:// without the DEFAULT and '
          'BROWSABLE categories',
        ),
      );

      final broken = runCiScript('check_android_manifest.py', ['--root', root.path, p.join(root.path, 'broken.xml')]);
      expect(broken.exitCode, 2, reason: '$broken');
      expect(broken.output, contains('broken.xml: cannot be read as XML'));

      final none = check(root);
      expect(none.exitCode, 2, reason: '$none');
      expect(none.output, contains('no manifest matches mobile/android/app/src/*/AndroidManifest.xml'));
    });
  }, skip: skipCiScripts);

  group('check_phone_projects.py', () {
    ScriptRun check(List<String> changed) {
      final root = tree({'changed.txt': changed.join('\n')});
      return runCiScript('check_phone_projects.py', ['--changed-from', p.join(root.path, 'changed.txt')]);
    }

    test('passes when the phone projects are left alone', () {
      final run = check(['mobile/lib/main.dart', 'mobile/windows/runner/main.cpp', 'README.md', 'mobile/ios_notes.md']);
      expect(run.exitCode, 0, reason: '$run');
    });

    // Files no entry of phone-projects-exempt.json names: an exempt one at its blob passes, as it should
    test('fails on a file under mobile/android or mobile/ios, and names it', () {
      final run = check(['mobile/lib/main.dart', 'mobile/android/build.gradle', 'mobile/ios/Podfile']);
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('changed: mobile/android/build.gradle'));
      expect(run.output, contains('changed: mobile/ios/Podfile'));
    });

    test('counts the native code of a vendored package, not its Dart side', () {
      final dart = check([
        'mobile/packages/background_downloader/lib/src/desktop/desktop_downloader.dart',
        'mobile/packages/flutter_secure_storage_windows/lib/src/dpapi.dart',
      ]);
      expect(dart.exitCode, 0, reason: '$dart');

      final native = check([
        'mobile/packages/background_downloader/android/src/main/kotlin/TaskWorker.kt',
        'mobile/packages/dart_smb2/ios/dart_smb2.podspec',
        'mobile/packages/some_plugin/darwin/Classes/Plugin.swift',
      ]);
      expect(native.exitCode, 1, reason: '$native');
      expect(native.output, contains('changed: mobile/packages/background_downloader/android/src/main/kotlin/'));
      expect(native.output, contains('changed: mobile/packages/dart_smb2/ios/dart_smb2.podspec'));
      expect(native.output, contains('changed: mobile/packages/some_plugin/darwin/Classes/Plugin.swift'));
    });
  }, skip: skipCiScripts);

  group('check_phone_packages.py', () {
    String entry(String name, {String version = '1.0.0', String sha = 'a1', String dependency = 'transitive'}) =>
        '''
  $name:
    dependency: $dependency
    description:
      name: $name
      sha256: "$sha"
      url: "https://pub.dev"
    source: hosted
    version: "$version"
''';

    String lock(List<String> entries, {String flutter = '3.47.2'}) =>
        '# Generated by pub\npackages:\n${entries.join()}sdks:\n  dart: ">=3.9.0 <4.0.0"\n  flutter: "$flutter"\n';

    final base = lock([entry('path_provider', version: '2.1.5'), entry('wakelock_plus', version: '1.3.3')]);

    ScriptRun check(String now) {
      final root = tree({
        'base.lock': base,
        'now.lock': now,
        'desktop.json': jsonEncode({'window_manager': 'the window of the computers'}),
      });
      return runCiScript('check_phone_packages.py', [
        '--base-lock',
        p.join(root.path, 'base.lock'),
        '--lock',
        p.join(root.path, 'now.lock'),
        '--desktop-packages',
        p.join(root.path, 'desktop.json'),
      ]);
    }

    test('passes when the packages are those of the phone branch', () {
      final run = check(base);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('2 packages'));
    });

    test('lets a desktop package in, and a package change from transitive to direct', () {
      final run = check(
        lock([
          entry('path_provider', version: '2.1.5', dependency: '"direct main"'),
          entry('wakelock_plus', version: '1.3.3'),
          entry('window_manager', version: '0.5.2'),
        ], flutter: '>=3.47.0'),
      );
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('desktop only, not compared: window_manager'));
      expect(run.output, contains('for the record, SDK constraints'));
    });

    test('fails when a package of the phones moves to another version, and names it', () {
      final run = check(lock([entry('path_provider', version: '2.1.5'), entry('wakelock_plus', version: '1.3.4')]));
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('wakelock_plus: changed, 1.3.3 to 1.3.4'));
      expect(run.output, isNot(contains('path_provider')));
    });

    test('fails on the same version from another source', () {
      final run = check(
        lock([entry('path_provider', version: '2.1.5', sha: 'b2'), entry('wakelock_plus', version: '1.3.3')]),
      );
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('path_provider: changed, same version, other source or checksum'));
    });

    test('fails when a package outside the desktop list joins or leaves', () {
      final added = check(
        lock([entry('path_provider', version: '2.1.5'), entry('wakelock_plus', version: '1.3.3'), entry('media_kit')]),
      );
      expect(added.exitCode, 1, reason: '$added');
      expect(added.output, contains('media_kit: added (1.0.0)'));

      final removed = check(lock([entry('wakelock_plus', version: '1.3.3')]));
      expect(removed.exitCode, 1, reason: '$removed');
      expect(removed.output, contains('path_provider: removed (was 2.1.5)'));
    });

    test('refuses a file that is no lock', () {
      final run = check('name: immich_mobile\n');
      expect(run.exitCode, 2, reason: '$run');
    });
  }, skip: skipCiScripts);

  group('check_apk_sizes.py', () {
    ScriptRun check(Map<String, int> apks, {List<String> options = const []}) {
      final root = tree({
        'reference.json': jsonEncode({'arm64-v8a': 100000, 'universal': 200000, 'quest': 100000, 'aab': 150000}),
      });
      for (final entry in apks.entries) {
        File(p.join(root.path, entry.key)).writeAsBytesSync(List.filled(entry.value, 0));
      }
      return runCiScript('check_apk_sizes.py', [
        '--reference-json',
        p.join(root.path, 'reference.json'),
        ...options,
        for (final name in apks.keys) p.join(root.path, name),
      ]);
    }

    test('passes when each kind stays within 1 % of the reference, whatever the naming', () {
      final run = check({
        'app-arm64-v8a-phone-release.apk': 100900,
        'Immuch360-v3.3.0-rc.0-21-release.apk': 199000,
        'app-quest-release.apk': 100000,
        'app-phone-release.aab': 150100,
        'app-x86_64-phone-release.apk': 5000,
      });
      expect(run.exitCode, 0, reason: '$run');
      expect(
        run.output,
        contains('app-arm64-v8a-phone-release.apk: arm64-v8a, 100900 bytes against 100000 (+0.900 %)'),
      );
      expect(run.output, contains('Immuch360-v3.3.0-rc.0-21-release.apk: universal'));
      expect(run.output, contains('app-x86_64-phone-release.apk: x86_64, 5000 bytes, nothing to compare with'));
    });

    test('fails on a package that grew or shrank by more than 1 %', () {
      final run = check({'app-arm64-v8a-phone-release.apk': 101100, 'app-quest-release.apk': 98000});
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('(+1.100 %), more than 1 %'));
      expect(run.output, contains('(-2.000 %), more than 1 %'));
    });

    test('--kind-threshold gives one kind its own threshold, the other kinds keep 1 %', () {
      // The release that adds LiteRT to the Quest APK alone: about +6.5 % there, nothing elsewhere
      const options = ['--kind-threshold', 'quest=7'];
      final run = check({'app-quest-release.apk': 106500, 'app-phone-release.aab': 150100}, options: options);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('(+6.500 %), ok (threshold of the quest kind: 7 %)'));
      // The other kinds say nothing of a threshold of their own (Windows ends the lines with \r\n)
      expect(
        LineSplitter.split(run.output),
        contains('app-phone-release.aab: aab, 150100 bytes against 150000 (+0.067 %), ok'),
      );

      final phone = check({
        'app-quest-release.apk': 106500,
        'app-arm64-v8a-phone-release.apk': 101100,
      }, options: options);
      expect(phone.exitCode, 1, reason: '$phone');
      expect(phone.output, contains('(+1.100 %), more than 1 %'));

      final over = check({'app-quest-release.apk': 107100}, options: options);
      expect(over.exitCode, 1, reason: '$over');
      expect(over.output, contains('(+7.100 %), more than 7 % (threshold of the quest kind: 7 %)'));

      final ordinary = check({'app-quest-release.apk': 106500});
      expect(ordinary.exitCode, 1, reason: '$ordinary');
      expect(ordinary.output, contains('(+6.500 %), more than 1 %'));
    });

    test('against release 31 each kind has the one-time threshold of build 32, a threshold by hand wins', () {
      // Build 32 brings the AI immersive features: on 29 October 2026 its Quest APK was +7.94 % against release 31 and
      // its phone packages +1.23 to +2.88 % (the AI texts in 88 languages). The sizes come from the file, --release
      // names the release they stand for
      const against31 = ['--release', 'v3.3.0-rc.0-31'];
      final run = check({
        'app-quest-release.apk': 107940,
        'app-phone-release.aab': 154300,
        'app-arm64-v8a-phone-release.apk': 101226,
        'Immuch360-v3.3.0-rc.0-32-release.apk': 203850,
      }, options: against31);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('quest: one-time threshold of 8.5 % against v3.3.0-rc.0-31'));
      expect(run.output, contains('aab: one-time threshold of 3.5 % against v3.3.0-rc.0-31'));
      expect(run.output, contains('(+7.940 %), ok (threshold of the quest kind: 8.5 %)'));
      expect(run.output, contains('(+2.867 %), ok (threshold of the aab kind: 3.5 %)'));
      expect(run.output, contains('(+1.226 %), ok (threshold of the arm64-v8a kind: 2 %)'));
      expect(run.output, contains('(+1.925 %), ok (threshold of the universal kind: 2.5 %)'));

      final over = check({
        'app-quest-release.apk': 108600,
        'app-arm64-v8a-phone-release.apk': 102100,
      }, options: against31);
      expect(over.exitCode, 1, reason: '$over');
      expect(over.output, contains('(+8.600 %), more than 8.5 % (threshold of the quest kind: 8.5 %)'));
      expect(over.output, contains('(+2.100 %), more than 2 % (threshold of the arm64-v8a kind: 2 %)'));

      // The release after build 32 compares with build 32 and the ordinary threshold again
      final next = check(
        {'app-quest-release.apk': 107940, 'app-arm64-v8a-phone-release.apk': 101226},
        options: ['--release', 'v3.3.0-rc.0-32'],
      );
      expect(next.exitCode, 1, reason: '$next');
      expect(next.output, contains('(+7.940 %), more than 1 %'));
      expect(next.output, contains('(+1.226 %), more than 1 %'));
      expect(next.output, isNot(contains('one-time')));

      // A threshold given by hand wins over the table, for its own kind only
      final byHand = check(
        {'app-quest-release.apk': 107940, 'app-phone-release.aab': 154300},
        options: [...against31, '--kind-threshold', 'quest=7'],
      );
      expect(byHand.exitCode, 1, reason: '$byHand');
      expect(byHand.output, contains('(+7.940 %), more than 7 % (threshold of the quest kind: 7 %)'));
      expect(byHand.output, contains('(+2.867 %), ok (threshold of the aab kind: 3.5 %)'));
      expect(byHand.output, isNot(contains('quest: one-time')));
      expect(byHand.output, contains('aab: one-time threshold of 3.5 % against v3.3.0-rc.0-31'));
    });

    test('against release 45 every kind has the one-time threshold of build 46, the Quest the largest (libmpv)', () {
      // Release 46 puts libmpv in the Quest APK alone, about +7.67 % against release 45, then the Dart and Kotlin of its
      // lots and the translations of its texts in every package (measured on 12 November 2026 at the integration).
      // The sizes come from the file, --release names the release
      const against45 = ['--release', 'v3.4.0-45'];
      final run = check({
        'app-quest-release.apk': 109300,
        'app-arm64-v8a-phone-release.apk': 101800,
      }, options: against45);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('quest: one-time threshold of 9.5 % against v3.4.0-45'));
      expect(run.output, contains('(+9.300 %), ok (threshold of the quest kind: 9.5 %)'));
      expect(run.output, contains('(+1.800 %), ok (threshold of the arm64-v8a kind: 1.9 %)'));

      final over = check({'app-quest-release.apk': 109600, 'app-phone-release.aab': 154650}, options: against45);
      expect(over.exitCode, 1, reason: '$over');
      expect(over.output, contains('(+9.600 %), more than 9.5 % (threshold of the quest kind: 9.5 %)'));
      expect(over.output, contains('(+3.100 %), more than 3 % (threshold of the aab kind: 3 %)'));
    });

    test('against release 53 every kind has the one-time threshold of build 61, the Quest APK the smallest', () {
      // Release 61 brings libvorqalux_rx.so into the APKs published on GitHub only, and the shared Dart and texts of
      // everything since 53 into every package: the App Bundle of Google Play and the Quest APK, built without the
      // light transfer, grow less (measured on 19 December 2026 at the candidate). The sizes come from the file
      const against53 = ['--release', 'v3.4.8-53'];
      final run = check({
        'app-arm64-v8a-phone-release.apk': 104200,
        'app-phone-release.apk': 211000,
        'app-quest-release.apk': 101900,
        'app-phone-release.aab': 155400,
      }, options: against53);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('quest: one-time threshold of 2 % against v3.4.8-53'));
      expect(run.output, contains('(+4.200 %), ok (threshold of the arm64-v8a kind: 4.3 %)'));
      expect(run.output, contains('(+5.500 %), ok (threshold of the universal kind: 5.6 %)'));
      expect(run.output, contains('(+1.900 %), ok (threshold of the quest kind: 2 %)'));

      final over = check({'app-quest-release.apk': 102100, 'app-phone-release.aab': 155700}, options: against53);
      expect(over.exitCode, 1, reason: '$over');
      expect(over.output, contains('(+2.100 %), more than 2 % (threshold of the quest kind: 2 %)'));
      expect(over.output, contains('(+3.800 %), more than 3.7 % (threshold of the aab kind: 3.7 %)'));
    });

    test('against release 61 four kinds have the one-time threshold of build 62, the two others keep 1 %', () {
      // Release 62 grows by its compiled Dart and texts alone (measured on 26 December 2026 at the candidate): the App
      // Bundle, armeabi-v7a, x86_64 and the universal APK over 1 %, arm64-v8a and the Quest APK under it. The sizes
      // come from the file
      const against61 = ['--release', 'v3.4.10-61'];
      final run = check({
        'app-arm64-v8a-phone-release.apk': 100900,
        'app-phone-release.apk': 203500,
        'app-quest-release.apk': 100800,
        'app-phone-release.aab': 153100,
      }, options: against61);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('aab: one-time threshold of 2.1 % against v3.4.10-61'));
      expect(run.output, contains('(+1.750 %), ok (threshold of the universal kind: 1.8 %)'));
      expect(run.output, contains('(+2.067 %), ok (threshold of the aab kind: 2.1 %)'));
      expect(
        LineSplitter.split(run.output),
        contains('app-arm64-v8a-phone-release.apk: arm64-v8a, 100900 bytes against 100000 (+0.900 %), ok'),
      );
      expect(run.output, isNot(contains('quest: one-time')));

      final over = check({'app-quest-release.apk': 101100, 'app-phone-release.aab': 153200}, options: against61);
      expect(over.exitCode, 1, reason: '$over');
      expect(over.output, contains('(+1.100 %), more than 1 %'));
      expect(over.output, contains('(+2.133 %), more than 2.1 % (threshold of the aab kind: 2.1 %)'));
    });

    test('against release 35 the Quest APK has the one-time threshold of the splats, the phone packages keep 1 %', () {
      // The release of the Gaussian splats: the splat module is in the Quest APK alone, +0.908 % against release 35 on
      // 30 October 2026, 0.09 point under 1 %. The sizes come from the file, --release names the release they stand for
      const against35 = ['--release', 'v3.3.0-rc.0-35'];
      final run = check({
        'app-quest-release.apk': 101400,
        'app-arm64-v8a-phone-release.apk': 100492,
        'app-phone-release.aab': 150700,
      }, options: against35);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('quest: one-time threshold of 1.5 % against v3.3.0-rc.0-35'));
      expect(run.output, contains('(+1.400 %), ok (threshold of the quest kind: 1.5 %)'));
      expect(
        LineSplitter.split(run.output),
        contains('app-arm64-v8a-phone-release.apk: arm64-v8a, 100492 bytes against 100000 (+0.492 %), ok'),
      );
      expect(run.output, isNot(contains('aab: one-time')));

      final over = check({
        'app-quest-release.apk': 101600,
        'app-arm64-v8a-phone-release.apk': 101100,
      }, options: against35);
      expect(over.exitCode, 1, reason: '$over');
      expect(over.output, contains('(+1.600 %), more than 1.5 % (threshold of the quest kind: 1.5 %)'));
      expect(over.output, contains('(+1.100 %), more than 1 %'));

      // The release after it compares with it and the ordinary threshold again
      final next = check({'app-quest-release.apk': 101400}, options: ['--release', 'v3.3.0-rc.0-36']);
      expect(next.exitCode, 1, reason: '$next');
      expect(next.output, contains('(+1.400 %), more than 1 %'));
      expect(next.output, isNot(contains('one-time')));
    });

    test('against release 40 every kind has the one-time threshold of build 41, the release after it keeps 1 %', () {
      // Build 41 carries every lot of 3 November 2026 (the splat viewer, the splat maker, the AV2 videos, the 8K fix,
      // the deep links): the packages of the integration head with the eight lots grew by +2.033 % (Quest) to +4.017 %
      // (armeabi-v7a) against release 40 (integration-41 at 0836d0792, run 41923695671). The entry is keyed by the
      // release compared with (second review of the splat viewer, 3 November 2026: keyed v3.3.0-rc.0-41, it never
      // applied to build 41). The sizes come from the file, --release names the release they stand for
      const against40 = ['--release', 'v3.3.0-rc.0-40'];
      final run = check({
        'app-quest-release.apk': 101800,
        'app-arm64-v8a-phone-release.apk': 101900,
        'app-phone-release.aab': 154300,
        'Immuch360-v3.3.0-rc.0-41-release.apk': 204400,
      }, options: against40);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('quest: one-time threshold of 2.6 % against v3.3.0-rc.0-40'));
      expect(run.output, contains('armeabi-v7a: one-time threshold of 4.6 % against v3.3.0-rc.0-40'));
      expect(run.output, contains('x86_64: one-time threshold of 4 % against v3.3.0-rc.0-40'));
      expect(run.output, contains('(+1.800 %), ok (threshold of the quest kind: 2.6 %)'));
      expect(run.output, contains('(+1.900 %), ok (threshold of the arm64-v8a kind: 2.7 %)'));
      expect(run.output, contains('(+2.867 %), ok (threshold of the aab kind: 4.2 %)'));
      expect(run.output, contains('(+2.200 %), ok (threshold of the universal kind: 3.3 %)'));

      final over = check({'app-quest-release.apk': 102700, 'app-phone-release.aab': 156400}, options: against40);
      expect(over.exitCode, 1, reason: '$over');
      expect(over.output, contains('(+2.700 %), more than 2.6 % (threshold of the quest kind: 2.6 %)'));
      expect(over.output, contains('(+4.267 %), more than 4.2 % (threshold of the aab kind: 4.2 %)'));

      // Build 42 compares with build 41 and the ordinary threshold again
      final next = check({'app-quest-release.apk': 101800}, options: ['--release', 'v3.3.0-rc.0-41']);
      expect(next.exitCode, 1, reason: '$next');
      expect(next.output, contains('(+1.800 %), more than 1 %'));
      expect(next.output, isNot(contains('one-time')));
    });

    test('--kind-threshold refuses an unknown kind or a value that is no percent', () {
      for (final value in ['watch=7', 'quest', 'quest=x', 'quest=-1']) {
        final run = check({'app-quest-release.apk': 100000}, options: ['--kind-threshold', value]);
        expect(run.exitCode, 2, reason: '$value: $run');
        expect(run.output, contains('--kind-threshold'), reason: value);
      }
    });
  }, skip: skipCiScripts);

  group('check_workflow.py', () {
    ScriptRun check(String workflow, {String mise = _mise}) {
      final root = tree({'workflow.yml': workflow, 'mise.toml': mise});
      return runCiScript('check_workflow.py', [
        '--workflow',
        p.join(root.path, 'workflow.yml'),
        '--mise',
        p.join(root.path, 'mise.toml'),
      ]);
    }

    test('passes a pinned workflow without secrets', () {
      final run = check(_goodWorkflow);
      expect(run.exitCode, 0, reason: '$run');
    });

    test('fails on a moving runner label', () {
      final run = check(_goodWorkflow.replaceFirst('windows-2022', 'windows-latest'));
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('runner windows-latest is not a pinned label'));
    });

    test('an Intel Mac by its pinned label passes (the 3D videos on an Intel Mac, lot L06); a moving one fails', () {
      expect(check(_goodWorkflow.replaceFirst('windows-2022', 'macos-15-intel')).exitCode, 0);
      final run = check(_goodWorkflow.replaceFirst('windows-2022', 'macos-latest-large'));
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('runner macos-latest-large is not a pinned label'));
    });

    test('the image of one Xcode major by its label passes (xcode-27, the iOS 27 SDK); a moving one fails', () {
      expect(check(_goodWorkflow.replaceFirst('windows-2022', 'xcode-27')).exitCode, 0);
      final run = check(_goodWorkflow.replaceFirst('windows-2022', 'xcode-latest'));
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('runner xcode-latest is not a pinned label'));
    });

    test('fails on an action pinned to a tag only, or without its version comment', () {
      expect(check(_goodWorkflow.replaceFirst(RegExp(r'checkout@\w+ # v7.0.1'), 'checkout@v7')).exitCode, 1);
      final run = check(_goodWorkflow.replaceFirst(' # v2.23.0', ''));
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('has no version comment'));
    });

    test('fails when the Windows Flutter differs from mise.toml', () {
      final run = check(_goodWorkflow, mise: _mise.replaceFirst('3.47.2', '3.48.0'));
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('Flutter 3.47.2, mobile/mise.toml has 3.48.0'));
    });

    test('an Xcode named by XCODE_VERSION passes; the newest a pattern finds, or none named, fails', () {
      const macos = '''
  macos:
    runs-on: macos-15
    env:
      XCODE_VERSION: '26.3'
    steps:
      - run: |
          xcode="/Applications/Xcode_\$XCODE_VERSION.app"
          sudo xcode-select -s "\$xcode/Contents/Developer"
''';
      final named = check('$_goodWorkflow$macos');
      expect(named.exitCode, 0, reason: '$named');

      // A weekly image update may add a beta that sorts after the releases
      final newest = check(
        '$_goodWorkflow$macos'.replaceFirst(
          r'xcode="/Applications/Xcode_$XCODE_VERSION.app"',
          r'xcode=$(ls -d /Applications/Xcode_26.*.app | sort -V | tail -1)',
        ),
      );
      expect(newest.exitCode, 1, reason: '$newest');
      expect(newest.output, contains('an Xcode found by a pattern'));

      final unnamed = check('$_goodWorkflow$macos'.replaceFirst("      XCODE_VERSION: '26.3'\n", ''));
      expect(unnamed.exitCode, 1, reason: '$unnamed');
      expect(unnamed.output, contains('xcode-select without an XCODE_VERSION'));
    });

    test('fails on a secret, a write access, a kept token or pull_request_target', () {
      expect(
        check(_goodWorkflow.replaceFirst('run: flutter', r'run: echo ${{ secrets.KEY_JKS }} && flutter')).exitCode,
        1,
      );
      expect(check(_goodWorkflow.replaceFirst('contents: read', 'contents: read\n  packages: write')).exitCode, 1);
      expect(check(_goodWorkflow.replaceFirst('persist-credentials: false', 'fetch-depth: 0')).exitCode, 1);
      expect(check(_goodWorkflow.replaceFirst('  pull_request:', '  pull_request_target:')).exitCode, 1);
      expect(check(_goodWorkflow.replaceFirst('permissions:\n  contents: read\n', '')).exitCode, 1);
    });

    test('the jobs of stable-diffusion.cpp: on the images of the desktop builds, when asked, never as a package', () {
      const good = '$_goodWorkflow$_sdcppJobs';
      final run = check(good);
      expect(run.exitCode, 0, reason: '$run');
      for (final (workflow, message) in [
        (
          good.replaceFirst('runs-on: ubuntu-22.04', 'runs-on: ubuntu-24.04'),
          'the job sdcpp-linux runs on ubuntu-24.04: stable-diffusion.cpp builds on ubuntu-22.04',
        ),
        (
          good.replaceFirst('runs-on: windows-2022\n    needs: codegen', 'runs-on: windows-2025\n    needs: codegen'),
          'the job sdcpp-windows runs on windows-2025',
        ),
        (
          good.replaceFirst(
            "    if: \${{ inputs.sdcpp || needs.codegen.outputs.sdcpp_lock_changed == 'true' }}\n    steps:\n      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1\n        with:\n          persist-credentials: false\n      - run: python3",
            '    steps:\n      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1\n        with:\n          persist-credentials: false\n      - run: python3',
          ),
          'the job sdcpp-linux runs on every event',
        ),
        (
          good.replaceFirst(
            '          path: dist/',
            '          name: Immuch360-Desktop-sdcpp.zip\n          path: dist/',
          ),
          'the job sdcpp-windows uploads Immuch360-Desktop-sdcpp.zip',
        ),
        (
          good.replaceFirst('  sdcpp-linux:', '  sdcpp-macos:'),
          'the job sdcpp-macos builds stable-diffusion.cpp on no known',
        ),
      ]) {
        expect(workflow, isNot(good));
        final refused = check(workflow);
        expect(refused.exitCode, 1, reason: '$refused');
        expect(refused.output, contains(message));
      }
    });

    test('the jobs of COLMAP: on the images of the desktop builds, when asked, never as a package', () {
      const good = '$_goodWorkflow$_sdcppJobs$_colmapJobs';
      final run = check(good);
      expect(run.exitCode, 0, reason: '$run');
      for (final (workflow, message) in [
        (
          good.replaceFirst(
            'runs-on: ubuntu-22.04\n    needs: codegen\n    if: \${{ inputs.colmap',
            'runs-on: ubuntu-24.04\n    needs: codegen\n    if: \${{ inputs.colmap',
          ),
          'the job colmap-linux runs on ubuntu-24.04: COLMAP builds on ubuntu-22.04',
        ),
        (
          good.replaceFirst(
            'runs-on: windows-2022\n    needs: codegen\n    if: \${{ inputs.colmap',
            'runs-on: windows-2025\n    needs: codegen\n    if: \${{ inputs.colmap',
          ),
          'the job colmap-windows runs on windows-2025',
        ),
        (
          good.replaceFirst(
            "    if: \${{ inputs.colmap || needs.codegen.outputs.colmap_lock_changed == 'true' }}\n    timeout-minutes: 300\n    steps:\n      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1\n        with:\n          persist-credentials: false\n      - run: python3",
            '    timeout-minutes: 300\n    steps:\n      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1\n        with:\n          persist-credentials: false\n      - run: python3',
          ),
          'the job colmap-linux runs on every event: its "if:" must read inputs.colmap',
        ),
        (
          good.replaceFirst(
            '          path: dist/\${{ steps.lock.outputs.artifact }}\n  colmap-linux:',
            '          name: Immuch360-Desktop-colmap.zip\n          path: dist/\${{ steps.lock.outputs.artifact }}\n  colmap-linux:',
          ),
          'the job colmap-windows uploads Immuch360-Desktop-colmap.zip',
        ),
        (
          good.replaceFirst('  colmap-linux:', '  colmap-macos:'),
          'the job colmap-macos builds COLMAP on no known system',
        ),
        // The sdcpp input does not ask for COLMAP
        (
          good.replaceFirst('if: \${{ inputs.colmap || needs', 'if: \${{ inputs.sdcpp || needs'),
          'the job colmap-windows runs on every event',
        ),
      ]) {
        expect(workflow, isNot(good));
        final refused = check(workflow);
        expect(refused.exitCode, 1, reason: '$refused');
        expect(refused.output, contains(message));
      }
    });

    test('the jobs of Brush: on the images of the desktop builds, when asked, never as a package', () {
      const good = '$_goodWorkflow$_sdcppJobs$_brushJobs';
      final run = check(good);
      expect(run.exitCode, 0, reason: '$run');
      for (final (workflow, message) in [
        (
          good.replaceFirst(
            "runs-on: ubuntu-22.04\n    needs: codegen\n    if: \${{ inputs.brush",
            "runs-on: ubuntu-24.04\n    needs: codegen\n    if: \${{ inputs.brush",
          ),
          'the job brush-linux runs on ubuntu-24.04: Brush builds on ubuntu-22.04',
        ),
        (
          good.replaceFirst(
            "runs-on: windows-2022\n    needs: codegen\n    if: \${{ inputs.brush",
            "runs-on: windows-2025\n    needs: codegen\n    if: \${{ inputs.brush",
          ),
          'the job brush-windows runs on windows-2025',
        ),
        (
          good.replaceFirst(
            "    if: \${{ inputs.brush || needs.codegen.outputs.brush_lock_changed == 'true' }}\n    steps:\n      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1\n        with:\n          persist-credentials: false\n      - run: python3",
            '    steps:\n      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1\n        with:\n          persist-credentials: false\n      - run: python3',
          ),
          'the job brush-linux runs on every event: its "if:" must read inputs.brush',
        ),
        (
          good.replaceFirst(
            "    if: \${{ inputs.brush || needs.codegen.outputs.brush_lock_changed == 'true' }}\n    steps:\n      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1\n        with:\n          persist-credentials: false\n      - run: python .github",
            "    if: \${{ inputs.sdcpp || needs.codegen.outputs.sdcpp_lock_changed == 'true' }}\n    steps:\n      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1\n        with:\n          persist-credentials: false\n      - run: python .github",
          ),
          'the job brush-windows runs on every event',
        ),
        (
          good.replaceFirst(
            '          path: dist/\${{ steps.lock.outputs.artifact }}\n  brush-linux:',
            '          name: Immuch360-Desktop-brush.zip\n          path: dist/\${{ steps.lock.outputs.artifact }}\n  brush-linux:',
          ),
          'the job brush-windows uploads Immuch360-Desktop-brush.zip',
        ),
        (good.replaceFirst('  brush-linux:', '  brush-macos:'), 'the job brush-macos builds Brush on no known'),
      ]) {
        expect(workflow, isNot(good));
        final refused = check(workflow);
        expect(refused.exitCode, 1, reason: '$refused');
        expect(refused.output, contains(message));
      }
    });

    group('--release', () {
      ScriptRun release(String workflow) {
        final root = tree({'workflow.yml': workflow, 'mise.toml': _mise});
        return runCiScript('check_workflow.py', [
          '--release',
          '--workflow',
          p.join(root.path, 'workflow.yml'),
          '--mise',
          p.join(root.path, 'mise.toml'),
        ]);
      }

      test('passes the release workflow: contents written, on desktop-v* tags and by hand', () {
        final run = release(_releaseWorkflow);
        expect(run.exitCode, 0, reason: '$run');
        // The same workflow is refused by the rules of the build workflow, which never writes
        final strict = check(_releaseWorkflow);
        expect(strict.exitCode, 1, reason: '$strict');
        expect(strict.output, contains('a write access (contents: write)'));
      });

      test('fails on a pull request, a branch, another tag, or a push without tags', () {
        for (final (workflow, message) in [
          (_releaseWorkflow.replaceFirst('  workflow_dispatch:', '  pull_request:'), 'runs on pull_request'),
          (_releaseWorkflow.replaceFirst('  workflow_dispatch:', '  pull_request_target:'), 'pull_request_target'),
          (_releaseWorkflow.replaceFirst('  workflow_dispatch:', '  workflow_run:'), 'runs on workflow_run'),
          (_releaseWorkflow.replaceFirst("tags: ['desktop-v*']", "tags: ['desktop-v*', 'v*']"), 'the tags v*'),
          (_releaseWorkflow.replaceFirst("tags: ['desktop-v*']", 'branches: [desktop]'), 'branches or paths'),
          (_releaseWorkflow.replaceFirst("    tags: ['desktop-v*']\n", ''), 'push without a tag filter'),
          (_releaseWorkflow.replaceFirst("tags: ['desktop-v*']", "tags:\n      - 'v*'"), 'the tags v*'),
        ]) {
          final run = release(workflow);
          expect(run.exitCode, 1, reason: '$run');
          expect(run.output, contains(message));
        }
      });

      test('fails on any other write access, a secret, an unpinned action or a kept token', () {
        expect(
          release(_releaseWorkflow.replaceFirst('contents: write', 'contents: write\n      packages: write')).exitCode,
          1,
        );
        expect(
          release(
            _releaseWorkflow.replaceFirst('permissions:\n      contents: write', 'permissions: write-all'),
          ).exitCode,
          1,
        );
        expect(release(_releaseWorkflow.replaceFirst('github.token', 'secrets.RELEASE_TOKEN')).exitCode, 1);
        expect(release(_releaseWorkflow.replaceFirst(RegExp(r'checkout@\w+ # v7.0.1'), 'checkout@v7')).exitCode, 1);
        expect(release(_releaseWorkflow.replaceFirst('persist-credentials: false', 'fetch-depth: 0')).exitCode, 1);
        expect(release(_releaseWorkflow.replaceFirst('permissions: {}\n', '')).exitCode, 1);
      });

      test('with_sdcpp goes to the build only, and the job that writes never runs with it nor with sign_test', () {
        final run = release(_releaseWithSdcpp);
        expect(run.exitCode, 0, reason: '$run');
        for (final (workflow, message) in [
          (
            _releaseWithSdcpp.replaceFirst('sdcpp: \${{ inputs.with_sdcpp == true }}', 'sdcpp: true'),
            'the job build passes sdcpp: true',
          ),
          (
            _releaseWithSdcpp.replaceFirst(' && !inputs.with_sdcpp', ''),
            'the job release writes the contents and may run with with_sdcpp',
          ),
          (
            _releaseWithSdcpp.replaceFirst('!inputs.sign_test && ', ''),
            'the job release writes the contents and may run with sign_test',
          ),
        ]) {
          expect(workflow, isNot(_releaseWithSdcpp));
          final refused = release(workflow);
          expect(refused.exitCode, 1, reason: '$refused');
          expect(refused.output, contains(message));
        }
        // Without the input, a release workflow is held to nothing more
        expect(release(_releaseWorkflow).exitCode, 0);
      });

      test('with_splat goes to the build only, as colmap and brush, and the job that writes never runs with it', () {
        final run = release(_releaseWithSplat);
        expect(run.exitCode, 0, reason: '$run');
        expect(_releaseWithSplat, contains('brush: \${{ inputs.with_splat == true }}'));
        for (final (workflow, message) in [
          (
            _releaseWithSplat.replaceFirst('colmap: \${{ inputs.with_splat == true }}', 'colmap: true'),
            'the job build passes colmap: true',
          ),
          (
            _releaseWithSplat.replaceFirst(
              'brush: \${{ inputs.with_splat == true }}',
              'brush: \${{ inputs.with_sdcpp }}',
            ),
            'the job build passes brush: \${{ inputs.with_sdcpp }}',
          ),
          (
            _releaseWithSplat.replaceFirst(' && !inputs.with_splat', ''),
            'the job release writes the contents and may run with with_splat',
          ),
        ]) {
          expect(workflow, isNot(_releaseWithSplat));
          final refused = release(workflow);
          expect(refused.exitCode, 1, reason: '$refused');
          expect(refused.output, contains(message));
        }
      });

      test('lets the credentials of the signing account into the steps of sign-windows that run a command only', () {
        const signed = '$_releaseWorkflow$_signJob';
        final run = release(signed);
        expect(run.exitCode, 0, reason: '$run');
        expect(run.output, contains('no secret but the signing credentials in the run steps of sign-windows'));
        // Never in the workflow that builds pull request code
        expect(check(signed).exitCode, 1);

        const sign = '        run: python .github/desktop/windows_sign.py bundle';
        const action = '        uses: azure/artifact-signing-action@c7ab2a863ab5f9a846ddb8265964877ef296ee82 # v2.0.0';
        const tenant = 'AZURE_TENANT_ID: \${{ secrets.AZURE_TENANT_ID }}\n';
        const readOnly = '    permissions:\n      contents: read\n    steps:';
        for (final (workflow, message) in [
          // Another secret, or a credential under another name
          (signed.replaceFirst('secrets.AZURE_TENANT_ID', 'secrets.RELEASE_TOKEN'), 'line 35: a secret'),
          (signed.replaceFirst('AZURE_CLIENT_ID: \${{', 'GH_TOKEN: \${{'), 'line 36: a secret'),
          // Another job, the env of the job, a step that uses an action
          (signed.replaceFirst('  sign-windows:', '  sign:'), 'line 35: a secret'),
          (
            signed
                .replaceFirst('          $tenant', '')
                .replaceFirst(readOnly, readOnly.replaceFirst('    steps:', '    env:\n      $tenant    steps:')),
            'line 30: a secret',
          ),
          (signed.replaceFirst(sign, action), 'line 35: a secret'),
          // The job that holds the secrets may not write
          (
            signed.replaceFirst(readOnly, readOnly.replaceFirst('read', 'write')),
            'the sign-windows job holds secrets and may not write',
          ),
        ]) {
          expect(workflow, isNot(signed));
          final refused = release(workflow);
          expect(refused.exitCode, 1, reason: '$refused');
          expect(refused.output, contains(message));
        }
      });
      test('lets the certificate and the notary key into the steps of sign-macos that run a command only', () {
        const signed = '$_releaseWorkflow$_signJob$_signMacJob';
        final run = release(signed);
        expect(run.exitCode, 0, reason: '$run');
        expect(
          run.output,
          contains('no secret but the signing credentials in the run steps of sign-windows and sign-macos'),
        );
        expect(release('$_releaseWorkflow$_signMacJob').exitCode, 0);
        // Never in the workflow that builds pull request code
        expect(check('$_releaseWorkflow$_signMacJob').exitCode, 1);

        const readOnly = '    runs-on: macos-15\n    permissions:\n      contents: read\n';
        for (final (workflow, message) in [
          // The credentials of one job in the other
          (
            signed.replaceFirst(
              'AZURE_TENANT_ID: \${{ secrets.AZURE_TENANT_ID }}',
              'APPLE_DEVID_P12_PASSWORD: \${{ secrets.APPLE_DEVID_P12_PASSWORD }}',
            ),
            'line 35: a secret',
          ),
          (
            signed.replaceFirst(
              'APPLE_NOTARY_KEY_ID: \${{ secrets.APPLE_NOTARY_KEY_ID }}',
              'AZURE_CLIENT_SECRET: \${{ secrets.AZURE_CLIENT_SECRET }}',
            ),
            'a secret',
          ),
          // Another secret, a credential under another name, another job
          (signed.replaceFirst('secrets.APPLE_NOTARY_ISSUER_ID', 'secrets.RELEASE_TOKEN'), 'a secret'),
          (signed.replaceFirst('APPLE_DEVID_P12_BASE64: \${{', 'P12: \${{'), 'a secret'),
          (signed.replaceFirst('  sign-macos:', '  sign-mac:'), 'a secret'),
          // A step that uses an action
          (
            signed.replaceFirst(
              '        run: xcrun notarytool submit app.zip --wait',
              '        uses: actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a # v7.0.1',
            ),
            'a secret',
          ),
          // The job that holds the secrets may not write
          (
            signed.replaceFirst(readOnly, readOnly.replaceFirst('read', 'write')),
            'the sign-macos job holds secrets and may not write',
          ),
        ]) {
          expect(workflow, isNot(signed));
          final refused = release(workflow);
          expect(refused.exitCode, 1, reason: '$refused');
          expect(refused.output, contains(message));
        }
      });
    });
  }, skip: skipCiScripts);

  group('keep_android_symbols.py', () {
    // GNU build IDs: libflutter.so of the Quest builds 28 and 41, whose Breakpad form the M1 trace of the Meta Horizon
    // Store shows, the libapp.so of a phone build and the one of a Quest build
    const flutterId = 'fdf0a0a6f673cdcfc6c0e5f8dc7c8828d63fb3b6';
    const phoneAppId = '5fa5ed2f224cf75dbe04e04e9e1d5672';
    const questAppId = '3f3463a721a991e5367f9a2331cac0d4';
    const mapping = '# compiler: R8\n# compiler_version: 8.11.26\n# pg_map_id: 5a1d2c3\napp.alextran.immich.A -> a:\n';
    const symbolsPath = 'BUNDLE-METADATA/com.android.tools.build.debugsymbols';

    /// The files of a release build as the workflow hands them to the script: the mappings of the four builds (each
    /// [mapping] unless [mappings] gives another), the bundle with [proguardMap] and the libapp.so.sym of
    /// [symbolAbis], the Quest APK whose libapp.so has [apkAppId], and the native-debug-symbols.zip of the Quest build,
    /// or the unstripped libraries of the intermediates instead when [intermediates]
    Directory build({
      Map<String, String> mappings = const {},
      String proguardMap = mapping,
      List<String> symbolAbis = const ['arm64-v8a', 'armeabi-v7a', 'x86_64'],
      String apkAppId = questAppId,
      bool intermediates = false,
    }) {
      final root = tree({});
      for (final name in const ['phone-universal', 'phone-split', 'phone-bundle', 'quest']) {
        writeFiles(root, {'mappings/$name.txt': mappings[name] ?? mapping});
      }
      final bundle = <String, List<int>>{
        'base/manifest/AndroidManifest.xml': [0x12, 0x0B, ...'versionCode'.codeUnits, 0x1A, 7, ...'3030042'.codeUnits],
        'BUNDLE-METADATA/com.android.tools.build.obfuscation/proguard.map': utf8.encode(proguardMap),
      };
      for (final abi in const ['arm64-v8a', 'armeabi-v7a', 'x86_64']) {
        bundle['base/lib/$abi/libapp.so'] = utf8.encode('stripped');
        if (symbolAbis.contains(abi)) {
          bundle['$symbolsPath/$abi/libapp.so.sym'] = _elf(phoneAppId, is64: abi != 'armeabi-v7a');
        }
      }
      _zip(p.join(root.path, 'app.aab'), bundle);
      // libsqlite3.so and libsmb2.so have no build ID, as the libraries of the build hooks
      _zip(p.join(root.path, 'quest.apk'), {
        'lib/arm64-v8a/libapp.so': _elf(apkAppId, symtab: false),
        'lib/arm64-v8a/libflutter.so': _elf(flutterId, symtab: false),
        'lib/arm64-v8a/libsqlite3.so': _elf('', symtab: false, text: '0123456789abcdef'),
        'lib/arm64-v8a/libsmb2.so': _elf('', symtab: false, text: 'the shipped code'),
      });
      final symbols = {
        'arm64-v8a/libapp.so.sym': _elf(questAppId),
        'arm64-v8a/libflutter.so.sym': _elf(flutterId),
        'arm64-v8a/libnot_shipped.so.sym': _elf('ab' * 20),
        'arm64-v8a/libsqlite3.so.sym': _elf('', text: '0123456789abcdef'),
        'arm64-v8a/libsmb2.so.sym': _elf('', text: 'another build...'),
      };
      if (!intermediates) {
        _zip(p.join(root.path, 'native-debug-symbols.zip'), symbols);
        return root;
      }
      for (final entry in symbols.entries) {
        final name = p.basenameWithoutExtension(entry.key);
        final library = 'intermediates/merged_native_libs/questRelease/merge/out/lib/arm64-v8a/$name';
        final file = File(p.joinAll([root.path, ...library.split('/')]));
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(entry.value);
      }
      return root;
    }

    ScriptRun keep(Directory root) {
      return runCiScript('keep_android_symbols.py', [
        'keep',
        '--out',
        p.join(root.path, 'symbols'),
        '--mappings',
        p.join(root.path, 'mappings'),
        '--bundle',
        p.join(root.path, 'app.aab'),
        '--quest-apk',
        p.join(root.path, 'quest.apk'),
        '--quest-symbols',
        p.join(root.path, 'native-debug-symbols.zip'),
        '--intermediates',
        p.join(root.path, 'intermediates'),
        '--label',
        'v3.3.0-rc.0-44',
        '--commit',
        '0123abc',
      ]);
    }

    ScriptRun verify(Directory root) {
      return runCiScript('keep_android_symbols.py', [
        'verify',
        '--manifest',
        p.join(root.path, 'symbols', 'manifest.json'),
        '--apk',
        p.join(root.path, 'quest.apk'),
        '--bundle',
        p.join(root.path, 'app.aab'),
      ]);
    }

    Map<String, Object?> manifest(Directory root) {
      final file = File(p.join(root.path, 'symbols', 'manifest.json'));
      return jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    }

    Map<String, Object?> library(Map<String, Object?> manifest, String flavour, String abi, String name) {
      final libraries = (manifest['libraries']! as List).cast<Map<String, Object?>>();
      return libraries.singleWhere((x) => x['flavour'] == flavour && x['abi'] == abi && x['name'] == name);
    }

    test('keeps the mappings and the Quest symbols, named as the libraries, with their GNU and Breakpad IDs', () {
      final root = build();
      final run = keep(root);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('phone mapping: the 3 phone builds gave the same file, kept once'));
      expect(run.output, contains('Quest symbols from: AGP native-debug-symbols.zip'));
      expect(run.output, contains('libnot_shipped.so: not in quest.apk, left out'));

      final symbols = p.join(root.path, 'symbols');
      expect(File(p.join(symbols, 'quest', 'arm64-v8a', 'libapp.so')).readAsBytesSync(), _elf(questAppId));
      expect(File(p.join(symbols, 'quest', 'arm64-v8a', 'libnot_shipped.so')).existsSync(), isFalse);
      expect(File(p.join(symbols, 'phone', 'mapping.txt')).readAsStringSync(), mapping);
      expect(File(p.join(symbols, 'quest', 'mapping.txt')).readAsStringSync(), mapping);
      final readme = File(p.join(symbols, 'README.txt')).readAsStringSync();
      expect(readme, contains('build v3.3.0-rc.0-44 (commit 0123abc, version code 3030042)'));

      final kept = manifest(root);
      expect(kept['version_code'], '3030042');
      expect(kept['commit'], '0123abc');
      // The Breakpad ID of libflutter.so is the one of the M1 trace of the Meta Horizon Store
      final flutter = library(kept, 'quest', 'arm64-v8a', 'libflutter.so');
      expect(flutter['gnu_build_id'], flutterId);
      expect(flutter['breakpad_id'], 'a6a0f0fd73f6cfcdc6c0e5f8dc7c88280');
      expect(flutter['symtab'], isTrue);
      expect(library(kept, 'quest', 'arm64-v8a', 'libapp.so')['file'], 'quest/arm64-v8a/libapp.so');
      // The 32 bit symbol table of the bundle is read as the 64 bit ones are
      expect(library(kept, 'phone', 'armeabi-v7a', 'libapp.so')['gnu_build_id'], phoneAppId);
      expect(library(kept, 'phone', 'x86_64', 'libapp.so')['breakpad_id'], '2feda55f4c225df7be04e04e9e1d56720');
      // A library without a build ID is kept when its code is the APK's, with the Breakpad ID of its .text: the first
      // 16 bytes "0123456789abcdef" as a GUID, its first three fields byte swapped
      final sqlite = library(kept, 'quest', 'arm64-v8a', 'libsqlite3.so');
      expect(sqlite['gnu_build_id'], isNull);
      expect(sqlite['breakpad_id'], '333231303534373638396162636465660');
      expect(run.output, contains('libsmb2.so: build ID None of the symbol file, None in quest.apk, and another'));
      expect(File(p.join(symbols, 'quest', 'arm64-v8a', 'libsmb2.so')).existsSync(), isFalse);
      final mappings = (kept['mappings']! as List).cast<Map<String, Object?>>();
      expect(mappings.map((x) => x['file']), ['phone/mapping.txt', 'quest/mapping.txt']);
      expect(mappings.first['compiler_version'], '8.11.26');
    });

    test('takes the unstripped libraries of the intermediates when the build made no native-debug-symbols.zip', () {
      final root = build(intermediates: true);
      final run = keep(root);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('Quest symbols from: AGP intermediates, unstripped libraries'));
      expect(File(p.join(root.path, 'symbols', 'quest', 'arm64-v8a', 'libapp.so')).readAsBytesSync(), _elf(questAppId));
    });

    test('fails when the mapping of the bundle build is not the proguard.map of the bundle', () {
      final run = keep(build(proguardMap: '$mapping# another build\n'));
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('is not the proguard.map of the bundle'));
    });

    test('fails when the bundle lacks the libapp.so.sym of an ABI', () {
      final run = keep(build(symbolAbis: const ['arm64-v8a', 'x86_64']));
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('the bundle holds no $symbolsPath/armeabi-v7a/libapp.so.sym'));
    });

    test('fails when the libapp.so of the Quest APK has another build ID than its symbols', () {
      final run = keep(build(apkAppId: phoneAppId));
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('libapp.so: build ID $questAppId of the symbol file, $phoneAppId in quest.apk'));
    });

    test('keeps each phone mapping with a warning when the phone builds gave different ones', () {
      final root = build(mappings: {'phone-split': '$mapping# the split build\n'});
      final run = keep(root);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('::warning::the phone builds gave different R8 mappings, each one is kept'));
      final phone = Directory(p.join(root.path, 'symbols', 'phone')).listSync().map((x) => p.basename(x.path));
      expect(phone, unorderedEquals(['mapping-bundle.txt', 'mapping-split.txt', 'mapping-universal.txt']));
    });

    test('verify checks a downloaded Quest APK and bundle against the manifest', () {
      final root = build();
      expect(keep(root).exitCode, 0);
      final same = verify(root);
      expect(same.exitCode, 0, reason: '$same');
      expect(same.output, contains('quest.apk: libapp.so build ID $questAppId as the symbols'));
      expect(same.output, contains('quest.apk: libsqlite3.so without build ID, its .text as the symbols'));
      expect(same.output, contains('app.aab: R8 mapping and libapp.so.sym of arm64-v8a, armeabi-v7a, x86_64 present'));

      _zip(p.join(root.path, 'quest.apk'), {'lib/arm64-v8a/libapp.so': _elf(phoneAppId, symtab: false)});
      final other = verify(root);
      expect(other.exitCode, 1, reason: '$other');
      expect(other.output, contains('quest.apk: libapp.so has build ID $phoneAppId, the symbols $questAppId'));
    });
  }, skip: skipCiScripts);

  // The gates on the repository itself, as the gates job runs them
  group('this repository', () {
    test('desktop packages are imported under lib/desktop only', () {
      final run = runCiScript('check_desktop_imports.py', []);
      expect(run.exitCode, 0, reason: '$run');
    });

    test('no new iOS or Android ternary', () {
      final run = runCiScript('check_platform_ternaries.py', []);
      expect(run.exitCode, 0, reason: '$run');
    });

    test('every platform line has a verdict in PLATFORM-AUDIT.md', () {
      final run = runCiScript('check_platform_audit.py', []);
      expect(run.exitCode, 0, reason: '$run');
    });

    test('every pigeon host API is answered on the computers', () {
      final run = runCiScript('check_pigeon_desktop.py', []);
      expect(run.exitCode, 0, reason: '$run');
    });

    test('the Android manifests claim no web link of another domain and pass the app checks of Google Play', () {
      final run = runCiScript('check_android_manifest.py', []);
      expect(run.exitCode, 0, reason: '$run');
    });

    test('the desktop workflow is pinned and without secrets', () {
      final run = runCiScript('check_workflow.py', []);
      expect(run.exitCode, 0, reason: '$run');
    });

    test('the release workflow is pinned and runs on desktop-v* tags only', () {
      final run = runCiScript('check_workflow.py', ['--release']);
      expect(run.exitCode, 0, reason: '$run');
    });

    test(
      'the Android and iOS plugin lists equal the baseline',
      () {
        final run = runCiScript('check_plugin_baseline.py', []);
        expect(run.exitCode, 0, reason: '$run');
      },
      // A skip of its own replaces the group's, so the group's reason is kept here: without the scripts (the Windows
      // mirror holds mobile/ only) the test would run and fail
      skip: skipCiScripts != false
          ? skipCiScripts
          : File(p.join(repositoryRoot, 'mobile', '.flutter-plugins-dependencies')).existsSync()
          ? false
          : 'no .flutter-plugins-dependencies (flutter pub get)',
    );
  }, skip: skipCiScripts);
}
