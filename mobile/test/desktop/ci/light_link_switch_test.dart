// .github/desktop/light_link_switch.py on fixtures: the switch of the light transfer moves the user-define of the
// pubspec, the define of the build commands and the asset lines of Send by light (lot VQ1) together, keeps the line
// endings it finds, refuses a pubspec without its block or its asset lines, and its check tells a package built with
// the light transfer (the library, the Dart code that carries its licence entry and the three files of VORQALUX's web
// sender) from one built without it, for an APK, an App Bundle, a Linux bundle, a Windows folder and a macOS app.

import 'dart:io';

// Pure Dart, already in the lock, as in test/desktop/ai/splat/splat_probe_real_test.dart
// ignore: depend_on_referenced_packages
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'ci_scripts.dart';

const _pubspec = '''
name: fixture
flutter:
  uses-material-design: true
  assets:
    - assets/
    # Send by light, in the GitHub builds only
    # - assets/vorqalux_sender/web-v0.3.0/
    # - assets/light_page/

hooks:
  user_defines:
    immuch_vorqalux:
      light_link: false

flutter_launcher_icons:
  image_path_android: 'icon.png'
''';

/// The Dart code of a build with the light transfer: its licence entry is compiled in
const _dartWith = 'snapshot ... VORQALUX, the light transfer library (libvorqalux_rx, built from ... ';
const _dartWithout = 'snapshot without it';

/// The pubspec with the switch on: the user-define, and the two asset lines out of their comment
String _on(String pubspec) => pubspec
    .replaceFirst('light_link: false', 'light_link: true')
    .replaceFirst('# - assets/vorqalux_sender/', '- assets/vorqalux_sender/')
    .replaceFirst('# - assets/light_page/', '- assets/light_page/');

/// The three files of VORQALUX's web sender as Flutter packs the assets, under [prefix] (an APK's assets/, an App
/// Bundle's base/assets/, data/ of Linux and Windows, the Resources of macOS's App.framework)
Map<String, String> _sender(String prefix) => {
  for (final name in ['vorqalux-sender.js', 'vorqalux-sender.wasm', 'vorqalux-sender-notice.txt'])
    '${prefix}flutter_assets/assets/vorqalux_sender/web-v0.3.0/$name': name,
};

File _zip(Directory root, String name, Map<String, String> files) {
  final archive = Archive();
  for (final MapEntry(key: path, value: text) in files.entries) {
    archive.addFile(ArchiveFile.string(path, text));
  }
  return File(p.join(root.path, name))..writeAsBytesSync(ZipEncoder().encode(archive));
}

void main() {
  group('light_link_switch.py', () {
    test('on and off move the user-define and the define of the build together', () {
      final root = fixtureTree({'pubspec.yaml': _pubspec});
      final pubspec = p.join(root.path, 'pubspec.yaml');
      final githubEnv = p.join(root.path, 'github_env');
      File(githubEnv).writeAsStringSync('');

      var run = runCiScript('light_link_switch.py', ['status', '--pubspec', pubspec]);
      expect(run.output, contains('light transfer: off'));

      run = runCiScript('light_link_switch.py', ['on', '--pubspec', pubspec], environment: {'GITHUB_ENV': githubEnv});
      expect(run.exitCode, 0, reason: '$run');
      expect(File(pubspec).readAsStringSync(), _on(_pubspec));
      expect(File(githubEnv).readAsStringSync(), 'LIGHT_LINK_DEFINE=--dart-define=IMMUCH360_LIGHT_LINK=true\n');

      run = runCiScript('light_link_switch.py', ['off', '--pubspec', pubspec], environment: {'GITHUB_ENV': githubEnv});
      expect(run.exitCode, 0, reason: '$run');
      expect(File(pubspec).readAsStringSync(), _pubspec);
      expect(File(githubEnv).readAsLinesSync().last, 'LIGHT_LINK_DEFINE=');
    }, skip: skipCiScripts);

    test('a pubspec with CRLF line endings, as a Windows checkout may give it, keeps them', () {
      final crlf = _pubspec.replaceAll('\n', '\r\n');
      final root = fixtureTree({'pubspec.yaml': crlf});
      final pubspec = p.join(root.path, 'pubspec.yaml');
      final githubEnv = p.join(root.path, 'github_env');
      File(githubEnv).writeAsStringSync('');
      final run = runCiScript(
        'light_link_switch.py',
        ['on', '--pubspec', pubspec],
        environment: {'GITHUB_ENV': githubEnv},
      );
      expect(run.exitCode, 0, reason: '$run');
      expect(File(pubspec).readAsStringSync(), _on(crlf));
      // No \r in the define: a "true\r" would leave the light transfer out of the build
      expect(File(githubEnv).readAsStringSync(), 'LIGHT_LINK_DEFINE=--dart-define=IMMUCH360_LIGHT_LINK=true\n');
      expect(runCiScript('light_link_switch.py', ['status', '--pubspec', pubspec]).output.trim(), 'light transfer: on');
    }, skip: skipCiScripts);

    test('a pubspec without the block of the switch is refused, not guessed', () {
      final root = fixtureTree({'pubspec.yaml': 'name: fixture\n'});
      final run = runCiScript('light_link_switch.py', ['on', '--pubspec', p.join(root.path, 'pubspec.yaml')]);
      expect(run.exitCode, isNot(0), reason: '$run');
      expect(run.output, contains('light_link: block is not in the pubspec once'));
      expect(File(p.join(root.path, 'pubspec.yaml')).readAsStringSync(), 'name: fixture\n');
    }, skip: skipCiScripts);

    test('a pubspec without the asset lines of Send by light, or with one of them only, is refused', () {
      for (final broken in [
        _pubspec.replaceFirst('    # - assets/light_page/\n', ''),
        _pubspec.replaceFirst('# - assets/light_page/', '- assets/light_page/'),
      ]) {
        final root = fixtureTree({'pubspec.yaml': broken});
        final pubspec = p.join(root.path, 'pubspec.yaml');
        final run = runCiScript('light_link_switch.py', ['on', '--pubspec', pubspec]);
        expect(run.exitCode, isNot(0), reason: '$run');
        expect(run.output, contains('asset line'));
        expect(File(pubspec).readAsStringSync(), broken, reason: 'never written');
      }
    }, skip: skipCiScripts);

    test('status refuses a pubspec whose asset lines and hook switch differ', () {
      final root = fixtureTree({'pubspec.yaml': _pubspec.replaceFirst('light_link: false', 'light_link: true')});
      final run = runCiScript('light_link_switch.py', ['status', '--pubspec', p.join(root.path, 'pubspec.yaml')]);
      expect(run.exitCode, isNot(0), reason: '$run');
      expect(run.output, contains('differ'));
    }, skip: skipCiScripts);

    test('check: an APK with the library and the Dart code of the light transfer, an App Bundle without either', () {
      final root = fixtureTree({});
      final apk = _zip(root, 'with.apk', {
        'lib/arm64-v8a/libapp.so': _dartWith,
        'lib/arm64-v8a/libvorqalux_rx.so': 'elf',
        'lib/x86_64/libapp.so': _dartWith,
        'lib/x86_64/libvorqalux_rx.so': 'elf',
        ..._sender('assets/'),
      });
      final bundle = _zip(root, 'without.aab', {'base/lib/arm64-v8a/libapp.so': _dartWithout});

      var run = runCiScript('light_link_switch.py', ['check', '--expect', 'on', apk.path]);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('as expected (on)'));
      run = runCiScript('light_link_switch.py', ['check', '--expect', 'off', bundle.path]);
      expect(run.exitCode, 0, reason: '$run');

      // Each the other way round
      expect(runCiScript('light_link_switch.py', ['check', '--expect', 'off', apk.path]).exitCode, 1);
      expect(runCiScript('light_link_switch.py', ['check', '--expect', 'on', bundle.path]).exitCode, 1);
    }, skip: skipCiScripts);

    test('check: the web sender of Send by light, all three files with the switch on, none with it off', () {
      final root = fixtureTree({});
      const library = {'lib/arm64-v8a/libapp.so': _dartWith, 'lib/arm64-v8a/libvorqalux_rx.so': 'elf'};
      final whole = _zip(root, 'whole.apk', {...library, ..._sender('assets/')});
      final noSender = _zip(root, 'no-sender.apk', library);
      final twoOfThree = _zip(root, 'two.apk', {
        ...library,
        ...(_sender('assets/')..removeWhere((name, _) => name.endsWith('.wasm'))),
      });
      final offWithSender = _zip(root, 'off.aab', {
        'base/lib/arm64-v8a/libapp.so': _dartWithout,
        ..._sender('base/assets/'),
      });
      var run = runCiScript('light_link_switch.py', ['check', '--expect', 'on', whole.path]);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('web sender files 3 of 3'));
      for (final package in [noSender, twoOfThree]) {
        run = runCiScript('light_link_switch.py', ['check', '--expect', 'on', package.path]);
        expect(run.exitCode, 1, reason: '${p.basename(package.path)}: $run');
      }
      run = runCiScript('light_link_switch.py', ['check', '--expect', 'off', offWithSender.path]);
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('web sender files 3 of 3'));
    }, skip: skipCiScripts);

    test('check: the library without the Dart code, or the Dart code without the library, is refused both ways', () {
      final root = fixtureTree({});
      final libraryOnly = _zip(root, 'library-only.apk', {
        'lib/arm64-v8a/libapp.so': _dartWithout,
        'lib/arm64-v8a/libvorqalux_rx.so': 'elf',
      });
      final dartOnly = _zip(root, 'dart-only.apk', {'lib/arm64-v8a/libapp.so': _dartWith});
      for (final package in [libraryOnly, dartOnly]) {
        for (final expect_ in ['on', 'off']) {
          final run = runCiScript('light_link_switch.py', ['check', '--expect', expect_, package.path]);
          expect(run.exitCode, 1, reason: '${p.basename(package.path)} $expect_: $run');
          expect(run.output, contains('NOT as expected'));
        }
      }
    }, skip: skipCiScripts);

    test('check: the Linux bundle, the Windows folder and the macOS app', () {
      final root = fixtureTree({
        'linux/bundle/lib/libapp.so': _dartWith,
        'linux/bundle/lib/libvorqalux_rx.so': 'elf',
        ..._sender('linux/bundle/data/'),
        'windows/data/app.so': _dartWith,
        'windows/vorqalux_rx.dll': 'pe',
        ..._sender('windows/data/'),
        'macos/Immuch360.app/Contents/Frameworks/App.framework/Versions/A/App': _dartWith,
        'macos/Immuch360.app/Contents/Frameworks/vorqalux_rx.framework/Versions/A/vorqalux_rx': 'macho',
        ..._sender('macos/Immuch360.app/Contents/Frameworks/App.framework/Versions/A/Resources/'),
        'off/lib/libapp.so': _dartWithout,
      });
      final run = runCiScript('light_link_switch.py', [
        'check',
        '--expect',
        'on',
        p.join(root.path, 'linux', 'bundle'),
        p.join(root.path, 'windows'),
        p.join(root.path, 'macos', 'Immuch360.app'),
      ]);
      expect(run.exitCode, 0, reason: '$run');
      expect(runCiScript('light_link_switch.py', ['check', '--expect', 'off', p.join(root.path, 'off')]).exitCode, 0);
    }, skip: skipCiScripts);

    test('check: a folder without compiled Dart is not a package', () {
      final root = fixtureTree({'readme.txt': 'nothing'});
      final run = runCiScript('light_link_switch.py', ['check', '--expect', 'off', root.path]);
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('no compiled Dart code found'));
    }, skip: skipCiScripts);

    test("this repository's pubspec, as committed, keeps the switch off", () {
      final show = Process.runSync('git', ['show', 'HEAD:mobile/pubspec.yaml'], workingDirectory: repositoryRoot);
      if (show.exitCode != 0) {
        markTestSkipped('no git checkout of the repository: ${show.stderr}');
        return;
      }
      final root = fixtureTree({'pubspec.yaml': '${show.stdout}'});
      final run = runCiScript('light_link_switch.py', ['status', '--pubspec', p.join(root.path, 'pubspec.yaml')]);
      expect(run.output.trim(), 'light transfer: off');
    }, skip: skipCiScripts);
  });
}
