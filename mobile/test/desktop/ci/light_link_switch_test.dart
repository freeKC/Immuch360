// .github/desktop/light_link_switch.py on fixtures: the switch of the light transfer moves the user-define of the
// pubspec and the define of the build commands together, keeps the line endings it finds, refuses a pubspec without
// its block, and its check tells a package built with the light transfer (the library and the Dart code that carries
// its licence entry) from one built without it, for an APK, an App Bundle, a Linux bundle, a Windows folder and a
// macOS app.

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
      expect(File(pubspec).readAsStringSync(), _pubspec.replaceFirst('light_link: false', 'light_link: true'));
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
      expect(File(pubspec).readAsStringSync(), crlf.replaceFirst('light_link: false', 'light_link: true'));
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

    test('check: an APK with the library and the Dart code of the light transfer, an App Bundle without either', () {
      final root = fixtureTree({});
      final apk = _zip(root, 'with.apk', {
        'lib/arm64-v8a/libapp.so': _dartWith,
        'lib/arm64-v8a/libvorqalux_rx.so': 'elf',
        'lib/x86_64/libapp.so': _dartWith,
        'lib/x86_64/libvorqalux_rx.so': 'elf',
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
        'windows/data/app.so': _dartWith,
        'windows/vorqalux_rx.dll': 'pe',
        'macos/Immuch360.app/Contents/Frameworks/App.framework/Versions/A/App': _dartWith,
        'macos/Immuch360.app/Contents/Frameworks/vorqalux_rx.framework/Versions/A/vorqalux_rx': 'macho',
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
