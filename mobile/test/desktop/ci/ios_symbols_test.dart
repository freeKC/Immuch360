// .github/desktop/keep_ios_symbols.py, the symbols of the paid iOS build: the dSYMs of the archive the IPA is exported
// from, kept beside it (App Store 3.4.10, build 48, was rejected for a crash and no dSYM of it had been kept), on fake
// archives whose Mach-O files hold only what the script reads.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'ci_scripts.dart';

const _script = 'keep_ios_symbols.py';
const _appUuid = '90AD3DEB-A367-331D-AB18-1D9313C081B6';
const _dartUuid = '85A235F7-1CA2-5A56-2A67-45E3A65C7CD9';
const _flutterUuid = '4C4C4406-5555-3144-A11D-DFFB6B5E42CD';
const _shareUuid = '11111111-2222-3333-4444-555555555555';
const _macroUuid = 'AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE';
const _otherUuid = '9EF20645-3ED7-3D8C-9657-95F73452CF2D';

/// The libraries the app's executable links in the fixtures
const _dylibs = [
  '@rpath/Flutter.framework/Flutter',
  '/usr/lib/libSystem.B.dylib',
  '/System/Library/Frameworks/UIKit.framework/UIKit',
];

/// A 64 bit arm64 Mach-O file with the load commands keep_ios_symbols.py reads: its UUID, its linked libraries and
/// rpaths, LC_BUILD_VERSION (iOS 15.0, SDK 27.2), LC_MAIN, and LC_CODE_SIGNATURE when [signed]. [filetype] 2 is an
/// executable, 6 a dylib, 10 a dSYM's DWARF file.
Uint8List fakeMachO(
  String uuid, {
  int filetype = 2,
  List<String> dylibs = const [],
  List<String> rpaths = const ['@executable_path/Frameworks'],
  bool signed = false,
}) {
  final commands = <List<int>>[];
  List<int> u32(int value) => (ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List();
  List<int> u64(int value) => (ByteData(8)..setUint64(0, value, Endian.little)).buffer.asUint8List();
  List<int> padded(List<int> bytes) => [...bytes, ...List.filled((8 - bytes.length % 8) % 8, 0)];

  final raw = uuid.replaceAll('-', '');
  commands.add([
    ...u32(0x1B),
    ...u32(24),
    for (var i = 0; i < 32; i += 2) int.parse(raw.substring(i, i + 2), radix: 16),
  ]);
  for (final name in dylibs) {
    final text = padded([...utf8.encode(name), 0]);
    commands.add([
      ...u32(0xC),
      ...u32(24 + text.length),
      ...u32(24),
      ...u32(2),
      ...u32(0x10000),
      ...u32(0x10000),
      ...text,
    ]);
  }
  for (final path in rpaths) {
    final text = padded([...utf8.encode(path), 0, 0, 0, 0]);
    commands.add([...u32(0x8000001C), ...u32(12 + text.length), ...u32(12), ...text]);
  }
  commands.add([...u32(0x32), ...u32(24), ...u32(2), ...u32(15 << 16), ...u32((27 << 16) | (2 << 8)), ...u32(0)]);
  if (filetype == 2) {
    commands.add([...u32(0x80000028), ...u32(24), ...u64(0x4000), ...u64(0)]);
  }
  if (signed) {
    commands.add([...u32(0x1D), ...u32(16), ...u32(0x8000), ...u32(0x100)]);
  }
  final body = commands.expand((x) => x).toList();
  return Uint8List.fromList([
    ...u32(0xFEEDFACF),
    ...u32(0x0100000C),
    ...u32(0),
    ...u32(filetype),
    ...u32(commands.length),
    ...u32(body.length),
    ...u32(0),
    ...u32(0),
    ...body,
    ...List.filled(64, 0),
  ]);
}

String _plist(Map<String, String> values, {String? inner}) {
  final entries = values.entries.map((e) => '<key>${e.key}</key><string>${e.value}</string>').join();
  final body = inner == null ? entries : '<key>$inner</key><dict>$entries</dict>';
  return '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>$body</dict></plist>\n';
}

void _write(Directory root, String path, List<int> bytes) {
  File(p.joinAll([root.path, ...path.split('/')]))
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);
}

/// Writes the zip [path] holding the files of [folder], with the zipfile module of the Python that runs the scripts
void _zipFolder(String path, Directory folder) {
  final command = python!;
  final tops = folder.listSync().map((x) => p.basename(x.path)).toList();
  final result = Process.runSync(command.first, [
    ...command.skip(1),
    '-m',
    'zipfile',
    '-c',
    path,
    ...tops,
  ], workingDirectory: folder.path);
  if (result.exitCode != 0) {
    throw StateError('zipfile: ${result.stdout}${result.stderr}');
  }
}

/// The files of the .app of the fixtures under [prefix]: the executable Immuch360, App.framework, Flutter.framework
/// (no dSYM: a prebuilt framework) and the share extension; [appUuid] is the UUID of the executable
void _app(Directory root, String prefix, {String appUuid = _appUuid, bool signed = false}) {
  _write(root, '$prefix/Info.plist', utf8.encode(_plist({'CFBundleExecutable': 'Immuch360'})));
  _write(root, '$prefix/Immuch360', fakeMachO(appUuid, dylibs: _dylibs, signed: signed));
  _write(root, '$prefix/Frameworks/App.framework/Info.plist', utf8.encode(_plist({'CFBundleExecutable': 'App'})));
  _write(root, '$prefix/Frameworks/App.framework/App', fakeMachO(_dartUuid, filetype: 6, signed: signed));
  _write(
    root,
    '$prefix/Frameworks/Flutter.framework/Info.plist',
    utf8.encode(_plist({'CFBundleExecutable': 'Flutter'})),
  );
  _write(root, '$prefix/Frameworks/Flutter.framework/Flutter', fakeMachO(_flutterUuid, filetype: 6, signed: signed));
  _write(
    root,
    '$prefix/PlugIns/ShareExtension.appex/Info.plist',
    utf8.encode(_plist({'CFBundleExecutable': 'ShareExtension'})),
  );
  _write(root, '$prefix/PlugIns/ShareExtension.appex/ShareExtension', fakeMachO(_shareUuid, signed: signed));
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

  /// An archive as xcode-project build-ipa leaves it in xcarchive/: version 3.4.10, build 49, the app above, and the
  /// dSYMs of [dsyms] (name to UUID): by default the executable's, App.framework's, the share extension's and a
  /// macro's (a build tool of the host)
  Directory archive({
    Map<String, String> dsyms = const {
      'Immuch360.app.dSYM': _appUuid,
      'App.framework.dSYM': _dartUuid,
      'ShareExtension.appex.dSYM': _shareUuid,
      'StructuredQueriesMacros.dSYM': _macroUuid,
    },
    String name = 'Runner_1bpg4a5r.xcarchive',
  }) {
    final root = tree({});
    final base = 'xcarchive/$name';
    _write(
      root,
      '$base/Info.plist',
      utf8.encode(
        _plist({
          'ApplicationPath': 'Applications/Immuch360.app',
          'CFBundleShortVersionString': '3.4.10',
          'CFBundleVersion': '49',
        }, inner: 'ApplicationProperties'),
      ),
    );
    _app(root, '$base/Products/Applications/Immuch360.app');
    for (final entry in dsyms.entries) {
      final file = entry.key.replaceAll(RegExp(r'\.(app|framework|appex)?\.?dSYM$'), '');
      _write(root, '$base/dSYMs/${entry.key}/Contents/Info.plist', utf8.encode(_plist({'CFBundleIdentifier': 'x'})));
      _write(root, '$base/dSYMs/${entry.key}/Contents/Resources/DWARF/$file', fakeMachO(entry.value, filetype: 10));
    }
    return root;
  }

  ScriptRun keep(Directory root) => runCiScript(_script, [
    'keep',
    '--archives',
    p.join(root.path, 'xcarchive'),
    '--out',
    p.join(root.path, 'symbols'),
    '--commit',
    '88d1398fed',
  ]);

  group('keep_ios_symbols.py keep', () {
    test('keeps every dSYM in a zip named by the version and build number, the Info.plist and the UUIDs', () {
      final root = archive();
      final run = keep(root);
      expect(run.exitCode, 0, reason: '$run');
      expect(
        run.output,
        contains('archive: Runner_1bpg4a5r.xcarchive, Applications/Immuch360.app, version 3.4.10 build 49'),
      );
      expect(run.output, contains('Immuch360: UUID $_appUuid, Immuch360.app.dSYM'));
      expect(run.output, contains('Frameworks/App.framework/App: UUID $_dartUuid, App.framework.dSYM'));
      expect(run.output, contains('Frameworks/Flutter.framework/Flutter: UUID $_flutterUuid, no dSYM in the archive'));
      expect(run.output, contains('StructuredQueriesMacros.dSYM: UUID $_macroUuid matches no binary of the app'));

      final symbols = p.join(root.path, 'symbols');
      expect(
        Directory(symbols).listSync().map((x) => p.basename(x.path)),
        unorderedEquals([
          'Immuch360-3.4.10-49-dSYMs.zip',
          'Immuch360-3.4.10-49-xcarchive-Info.plist',
          'Immuch360-3.4.10-49-symbols.json',
        ]),
      );
      final listing = Process.runSync(python!.first, [
        ...python!.skip(1),
        '-m',
        'zipfile',
        '-l',
        p.join(symbols, 'Immuch360-3.4.10-49-dSYMs.zip'),
      ]);
      expect(listing.stdout, contains('dSYMs/Immuch360.app.dSYM/Contents/Resources/DWARF/Immuch360'));
      expect(listing.stdout, contains('dSYMs/App.framework.dSYM/Contents/Resources/DWARF/App'));
      expect(listing.stdout, contains('dSYMs/StructuredQueriesMacros.dSYM/Contents/Info.plist'));

      final manifest =
          jsonDecode(File(p.join(symbols, 'Immuch360-3.4.10-49-symbols.json')).readAsStringSync())
              as Map<String, Object?>;
      expect(manifest['version'], '3.4.10');
      expect(manifest['build'], '49');
      expect(manifest['commit'], '88d1398fed');
      final binaries = (manifest['binaries']! as List).cast<Map<String, Object?>>();
      expect(binaries.first, {'binary': 'Immuch360', 'uuid': _appUuid, 'dsym': 'Immuch360.app.dSYM'});
      expect(
        File(p.join(symbols, 'Immuch360-3.4.10-49-xcarchive-Info.plist')).readAsStringSync(),
        contains('<string>3.4.10</string>'),
      );
    });

    test('fails when the archive holds no dSYM of the Dart code, and keeps nothing', () {
      final root = archive(dsyms: const {'Immuch360.app.dSYM': _appUuid});
      final run = keep(root);
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('::error::no App.framework.dSYM in Runner_1bpg4a5r.xcarchive/dSYMs: the Dart code'));
      expect(Directory(p.join(root.path, 'symbols')).existsSync(), isFalse);
    });

    test('fails when the dSYM of the executable is of another build', () {
      final run = keep(archive(dsyms: const {'Immuch360.app.dSYM': _otherUuid, 'App.framework.dSYM': _dartUuid}));
      expect(run.exitCode, 1, reason: '$run');
      expect(
        run.output,
        contains(
          'Immuch360.app.dSYM has UUID $_otherUuid, the binary Immuch360 has $_appUuid: not the symbols of this build',
        ),
      );
    });

    test('refuses a folder without an archive, or with two', () {
      final empty = tree({'xcarchive/notes.txt': 'nothing'});
      final none = keep(empty);
      expect(none.exitCode, 1, reason: '$none');
      expect(none.output, contains('no .xcarchive in'));

      final root = archive();
      final second = p.join(root.path, 'xcarchive', 'Runner_second.xcarchive');
      Directory(second).createSync(recursive: true);
      final two = keep(root);
      expect(two.exitCode, 1, reason: '$two');
      expect(two.output, contains('2 archives in'));
    });
  }, skip: skipCiScripts);

  group('keep_ios_symbols.py verify', () {
    /// The IPA of the fixtures: the signed app, its executable of [appUuid]
    String ipa(Directory root, {String appUuid = _appUuid}) {
      final staging = Directory(p.join(root.path, 'ipa-staging'));
      if (staging.existsSync()) {
        staging.deleteSync(recursive: true);
      }
      staging.createSync(recursive: true);
      _app(staging.parent, 'ipa-staging/Payload/Immuch360.app', appUuid: appUuid, signed: true);
      final path = p.join(root.path, 'immich_mobile.ipa');
      final file = File(path);
      if (file.existsSync()) {
        file.deleteSync();
      }
      _zipFolder(path, staging);
      return path;
    }

    test('passes the IPA of the archive the symbols come from, and names each binary', () {
      final root = archive();
      expect(keep(root).exitCode, 0);
      final run = runCiScript(_script, [
        'verify',
        '--dsyms',
        p.join(root.path, 'symbols', 'Immuch360-3.4.10-49-dSYMs.zip'),
        '--ipa',
        ipa(root),
      ]);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('Immuch360: UUID $_appUuid, Immuch360.app.dSYM of the kept symbols'));
      expect(run.output, contains('Frameworks/Flutter.framework/Flutter: UUID $_flutterUuid, no kept dSYM'));
      expect(run.output, contains('the IPA immich_mobile.ipa is the build of these symbols'));
    });

    test('fails on the IPA of another build', () {
      final root = archive();
      expect(keep(root).exitCode, 0);
      final run = runCiScript(_script, [
        'verify',
        '--dsyms',
        p.join(root.path, 'symbols', 'Immuch360-3.4.10-49-dSYMs.zip'),
        '--ipa',
        ipa(root, appUuid: _otherUuid),
      ]);
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('Immuch360 of the IPA has UUID $_otherUuid, no Immuch360.app.dSYM of that UUID'));
    });
  }, skip: skipCiScripts);

  group('keep_ios_symbols.py macho and compare-macho', () {
    test('reads the load commands, and finds an unsigned build the same as a signed one but for its signature', () {
      final root = tree({});
      _write(root, 'signed', fakeMachO(_appUuid, dylibs: _dylibs, signed: true));
      _write(root, 'unsigned', fakeMachO(_otherUuid, dylibs: _dylibs));
      _write(root, 'other', fakeMachO(_otherUuid, dylibs: [..._dylibs, '/usr/lib/libz.1.dylib']));
      String macho(String name) {
        final run = runCiScript(_script, ['macho', p.join(root.path, name)]);
        expect(run.exitCode, 0, reason: '$run');
        final path = p.join(root.path, '$name.json');
        File(path).writeAsStringSync(run.output);
        return path;
      }

      final signed = macho('signed');
      final info = jsonDecode(File(signed).readAsStringSync()) as Map<String, Object?>;
      expect(info['uuid'], _appUuid);
      expect(info['minos'], '15.0.0');
      expect(info['sdk'], '27.2.0');
      expect(info['entryoff'], 0x4000);
      expect(info['rpaths'], ['@executable_path/Frameworks']);
      expect((info['dylibs']! as List).map((x) => (x as Map)['name']), _dylibs);

      final same = runCiScript(_script, ['compare-macho', signed, macho('unsigned')]);
      expect(same.exitCode, 0, reason: '$same');
      expect(same.output, contains('the same load commands (the UUID and the code signature left aside)'));

      final differs = runCiScript(_script, ['compare-macho', signed, macho('other')]);
      expect(differs.exitCode, 1, reason: '$differs');
      expect(differs.output, contains('differs: dylibs'));
    });
  }, skip: skipCiScripts);

  group('keep_ios_symbols.py check-codemagic', () {
    const keepStep = '''
      - name: Symbols of the archive (dSYMs) and its Info.plist
        script: |
          python3 .github/desktop/keep_ios_symbols.py keep --archives mobile/build/ios/xcarchive \\
            --out mobile/build/ios/symbols --commit "\$CM_COMMIT"
''';
    String codemagic({
      String keep = keepStep,
      bool keepFirst = false,
      String artifact = '      - mobile/build/ios/symbols/*\n',
      String build = '',
    }) {
      const archiveStep = '''
      - name: Signed archive and IPA
        script: |
          cd mobile
          xcode-project build-ipa --workspace ios/Runner.xcworkspace --scheme Runner --config Release
''';
      final steps = keepFirst ? '$keep$archiveStep' : '$archiveStep$keep';
      return '''
workflows:
  ios-full-check:
    scripts:
      - name: Other
        script: echo --split-debug-info elsewhere is not the paid build
  ios-testflight:
    name: Immuch360 iOS signed build and TestFlight upload
    scripts:
      - name: Flutter iOS release build
        script: |
          mise exec -- flutter build ios --release --no-codesign$build
$steps    artifacts:
      - mobile/build/ios/ipa/*.ipa
      - /tmp/xcodebuild_logs/*.log
$artifact    publishing:
      app_store_connect:
        submit_to_testflight: true
''';
    }

    ScriptRun check(String text) {
      final root = tree({'codemagic.yaml': text});
      return runCiScript(_script, ['check-codemagic', '--codemagic', p.join(root.path, 'codemagic.yaml')]);
    }

    test('passes when ios-testflight keeps the symbols of its archive after the archive step', () {
      final run = check(codemagic());
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('ios-testflight keeps the dSYMs and the Info.plist of its archive'));
    });

    test('fails without the step, before the archive, or without an artifact pattern for its files', () {
      final none = check(codemagic(keep: ''));
      expect(none.exitCode, 1, reason: '$none');
      expect(none.output, contains('no step of ios-testflight runs "keep_ios_symbols.py keep"'));

      final early = check(codemagic(keepFirst: true));
      expect(early.exitCode, 1, reason: '$early');
      expect(early.output, contains('runs before "Signed archive and IPA"'));

      final lost = check(codemagic(artifact: ''));
      expect(lost.exitCode, 1, reason: '$lost');
      expect(
        lost.output,
        contains('no artifact pattern of ios-testflight takes the files of mobile/build/ios/symbols'),
      );
    });

    test('fails when the build itself would change: --split-debug-info or --obfuscate', () {
      final run = check(codemagic(build: ' --obfuscate --split-debug-info=build/symbols'));
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('--split-debug-info in ios-testflight'));
      expect(run.output, contains('--obfuscate in ios-testflight'));
    });
  }, skip: skipCiScripts);

  group('this repository', () {
    test('codemagic.yaml keeps the dSYMs and the Info.plist of the archive of the paid iOS build', () {
      final run = runCiScript(_script, ['check-codemagic']);
      expect(run.exitCode, 0, reason: '$run');
    });
  }, skip: skipCiScripts);
}
