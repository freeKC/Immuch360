// The iOS side of the light transfer in the CI (lot VQ5-IOS-SEND, plan of 20 December 2026, M1), on fixtures:
// .github/ios/light_steps.sh, the one script of the light steps that the free iOS check calls in its two legs and that
// Codemagic will call (the switch and its define, written for GitHub or for Codemagic; the check of an iOS app built
// with or without the light transfer); .github/ios/ios_app_checks.py (an Info.plist that never shares the Documents
// folder; the privacy manifest against "nm -u"); the privacy manifest of the Runner as committed; and the two iOS
// workflows under the rules of check_workflow.py, the check with its "off" and "on" legs.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'ci_scripts.dart';

const _pubspec = '''
name: fixture
flutter:
  assets:
    - assets/
    # - assets/vorqalux_sender/web-v0.3.0/
    # - assets/light_page/

hooks:
  user_defines:
    immuch_vorqalux:
      light_link: false
''';

final _ios = p.join(repositoryRoot, '.github', 'ios');

/// bash, or null where none runs the script (the Windows mirror)
final String? _bash = () {
  try {
    return Process.runSync('bash', ['--version']).exitCode == 0 ? 'bash' : null;
  } on ProcessException {
    return null;
  }
}();

final Object _skip = skipCiScripts == false && _bash == null
    ? 'no bash to run .github/ios/light_steps.sh'
    : skipCiScripts;

ScriptRun _steps(List<String> arguments, {Map<String, String> environment = const {}}) {
  final run = Process.runSync(
    _bash!,
    [p.join(_ios, 'light_steps.sh'), ...arguments],
    workingDirectory: repositoryRoot,
    // The files of the CI job that runs these tests are never written: only those a test gives
    environment: {'GITHUB_ENV': '', 'CM_ENV': '', ...environment},
  );
  return ScriptRun(run.exitCode, '${run.stdout}${run.stderr}');
}

ScriptRun _checks(List<String> arguments) {
  final command = python!;
  final run = Process.runSync(command.first, [
    ...command.skip(1),
    p.join(_ios, 'ios_app_checks.py'),
    ...arguments,
  ], workingDirectory: repositoryRoot);
  return ScriptRun(run.exitCode, '${run.stdout}${run.stderr}');
}

const _dartWith = 'snapshot ... VORQALUX, the light transfer library (libvorqalux_rx, built from ... ';

/// An iOS app as Flutter builds it: Runner.app/Frameworks/App.framework/App, its flutter_assets, the frameworks of the
/// code assets
Map<String, String> _app(String root, {required bool light}) => {
  '$root/Info.plist': 'plist',
  '$root/Frameworks/App.framework/App': light ? _dartWith : 'snapshot without it',
  '$root/Frameworks/native_core_ffi.framework/native_core_ffi': 'macho',
  if (light) ...{
    '$root/Frameworks/vorqalux_rx.framework/vorqalux_rx': 'macho',
    for (final name in ['vorqalux-sender.js', 'vorqalux-sender.wasm', 'vorqalux-sender-notice.txt'])
      '$root/Frameworks/App.framework/flutter_assets/assets/vorqalux_sender/web-v0.3.0/$name': name,
  },
};

String _plist(Map<String, String> entries) =>
    '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
${entries.entries.map((entry) => '\t<key>${entry.key}</key>\n\t${entry.value}').join('\n')}
</dict>
</plist>
''';

void main() {
  group('light_steps.sh', () {
    test('prepare off: the switch off and an empty define, for GitHub; prepare writes for Codemagic too', () {
      final root = fixtureTree({'pubspec.yaml': _pubspec.replaceFirst('light_link: false', 'light_link: true')});
      final pubspec = p.join(root.path, 'pubspec.yaml');
      final githubEnv = File(p.join(root.path, 'github_env'))..writeAsStringSync('');
      var run = _steps(['prepare', 'off'], environment: {'LIGHT_STEPS_PUBSPEC': pubspec, 'GITHUB_ENV': githubEnv.path});
      expect(run.exitCode, 0, reason: '$run');
      expect(File(pubspec).readAsStringSync(), _pubspec);
      expect(githubEnv.readAsStringSync(), 'LIGHT_LINK_DEFINE=\n');
      final cmEnv = File(p.join(root.path, 'cm_env'))..writeAsStringSync('');
      run = _steps(['prepare', 'off'], environment: {'LIGHT_STEPS_PUBSPEC': pubspec, 'CM_ENV': cmEnv.path});
      expect(run.exitCode, 0, reason: '$run');
      expect(cmEnv.readAsStringSync(), 'LIGHT_LINK_DEFINE=\n', reason: 'Codemagic reads its variables there');
    }, skip: _skip);

    test('a setting other than on or off is refused', () {
      expect(_steps(['prepare', 'maybe']).exitCode, 2);
      expect(_steps(['check', 'on']).exitCode, 2, reason: 'no app');
      expect(_steps(['flip']).exitCode, 2);
    }, skip: _skip);

    test('check: an iOS app with the light transfer, one without it, and neither taken for the other', () {
      final root = fixtureTree({..._app('on/Runner.app', light: true), ..._app('off/Runner.app', light: false)});
      final on = p.join(root.path, 'on', 'Runner.app');
      final off = p.join(root.path, 'off', 'Runner.app');
      final run = _steps(['check', 'on', on]);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('vorqalux_rx.framework/'));
      expect(run.output, contains('compiled Dart with the light transfer 1 of 1'));
      expect(_steps(['check', 'off', off]).exitCode, 0);
      expect(_steps(['check', 'on', off]).exitCode, 1);
      expect(_steps(['check', 'off', on]).exitCode, 1);
    }, skip: _skip);

    test('the key of the library cache: the pin and the Rust toolchain', () {
      final run = _steps(['key']);
      if (run.exitCode != 0 && run.output.contains('not a git repository')) {
        markTestSkipped('no git checkout');
        return;
      }
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output.trim(), matches(RegExp(r'^vorqalux-rx-ios-[0-9a-f]{40}-\d+\.\d+\.\d+$')));
    }, skip: _skip);
  });

  group('ios_app_checks.py', () {
    test('plist: the Documents folder never shared', () {
      final root = fixtureTree({
        'absent/Info.plist': _plist({'CFBundleName': '<string>Immuch360</string>'}),
        'no/Info.plist': _plist({'LSSupportsOpeningDocumentsInPlace': '<string>No</string>'}),
        'false/Info.plist': _plist({'UIFileSharingEnabled': '<false/>'}),
        'shared/Info.plist': _plist({'UIFileSharingEnabled': '<true/>'}),
        'inplace/Info.plist': _plist({'LSSupportsOpeningDocumentsInPlace': '<string>YES</string>'}),
      });
      for (final ok in ['absent', 'no', 'false']) {
        expect(_checks(['plist', p.join(root.path, ok)]).exitCode, 0, reason: ok);
      }
      final shared = _checks(['plist', p.join(root.path, 'shared', 'Info.plist')]);
      expect(shared.exitCode, 1);
      expect(shared.output, contains('UIFileSharingEnabled: True (shares the Documents folder: NOT as expected)'));
      expect(_checks(['plist', p.join(root.path, 'inplace')]).exitCode, 1);
    }, skip: skipCiScripts);

    test("plist: the Runner's Info.plist as committed", () {
      final run = _checks(['plist', p.join(repositoryRoot, 'mobile', 'ios', 'Runner', 'Info.plist')]);
      expect(run.exitCode, 0, reason: '$run');
    }, skip: skipCiScripts);

    test('reasons: a category called and declared passes; one not declared fails, naming the symbol', () {
      final manifest = p.join(repositoryRoot, 'mobile', 'ios', 'Runner', 'PrivacyInfo.xcprivacy');
      final root = fixtureTree({
        'rx.txt': '_free\n_fstat\n_malloc\n_stat\n',
        'boot.txt': '_mach_absolute_time\n_memcpy\n',
        'space.txt': '_statfs\n',
        'runner.txt':
            r'_OBJC_CLASS_$_NSUserDefaults'
            '\n_objc_msgSend\n',
      });
      var run = _checks([
        'reasons',
        '--manifest',
        manifest,
        '--nm-output',
        'vorqalux_rx=${p.join(root.path, 'rx.txt')}',
        '--nm-output',
        'Runner=${p.join(root.path, 'runner.txt')}',
      ]);
      expect(run.exitCode, 0, reason: '$run');
      expect(
        run.output,
        contains('vorqalux_rx: required reason APIs NSPrivacyAccessedAPICategoryFileTimestamp (_fstat _stat)'),
      );
      expect(run.output, contains('NSPrivacyAccessedAPICategoryUserDefaults'));
      run = _checks(['reasons', '--manifest', manifest, '--nm-output', 'x=${p.join(root.path, 'boot.txt')}']);
      expect(run.exitCode, 1);
      expect(
        run.output,
        contains('NOT declared: NSPrivacyAccessedAPICategorySystemBootTime, called by x: _mach_absolute_time'),
      );
      run = _checks(['reasons', '--manifest', manifest, '--nm-output', 'x=${p.join(root.path, 'space.txt')}']);
      expect(run.exitCode, 1, reason: 'free space is declared by the lot that reads it (VQ5-IOS-RX)');
    }, skip: skipCiScripts);

    test('reasons: a manifest that tracks, names a domain or collects data is refused', () {
      final root = fixtureTree({
        'tracks.xcprivacy': _plist({
          'NSPrivacyTracking': '<true/>',
          'NSPrivacyTrackingDomains': '<array><string>example.com</string></array>',
          'NSPrivacyCollectedDataTypes': '<array/>',
          'NSPrivacyAccessedAPITypes': '<array/>',
        }),
        'none.txt': '_free\n',
      });
      final run = _checks([
        'reasons',
        '--manifest',
        p.join(root.path, 'tracks.xcprivacy'),
        '--nm-output',
        'x=${p.join(root.path, 'none.txt')}',
      ]);
      expect(run.exitCode, 1);
      expect(run.output, contains('NSPrivacyTracking is not false'));
      expect(run.output, contains('NSPrivacyTrackingDomains is not an empty list'));
    }, skip: skipCiScripts);
  });

  test("the Runner's privacy manifest: no tracking, no data collected, the reasons of the app's code and libraries", () {
    // A Windows checkout gives the file CRLF line endings
    final manifest = File(
      p.join(repositoryRoot, 'mobile', 'ios', 'Runner', 'PrivacyInfo.xcprivacy'),
    ).readAsStringSync().replaceAll('\r\n', '\n');
    expect(manifest, contains('<key>NSPrivacyTracking</key>\n\t<false/>'));
    expect(manifest, contains('<key>NSPrivacyTrackingDomains</key>\n\t<array/>'));
    expect(manifest, contains('<key>NSPrivacyCollectedDataTypes</key>\n\t<array/>'));
    final categories =
        RegExp(
              r'<string>(NSPrivacyAccessedAPICategory\w+)</string>\s*<key>NSPrivacyAccessedAPITypeReasons</key>\s*<array>(.*?)</array>',
              dotAll: true,
            )
            .allMatches(manifest)
            .map(
              (match) =>
                  '${match.group(1)}: '
                  '${[for (final reason in RegExp(r'<string>([^<]+)</string>').allMatches(match.group(2)!)) reason.group(1)].join(' ')}',
            );
    expect(categories.toList(), [
      'NSPrivacyAccessedAPICategoryFileTimestamp: C617.1',
      'NSPrivacyAccessedAPICategoryUserDefaults: CA92.1 1C8F.1',
    ]);
    // In the Runner target's resources, so that it lands at the root of the app
    final project = File(
      p.join(repositoryRoot, 'mobile', 'ios', 'Runner.xcodeproj', 'project.pbxproj'),
    ).readAsStringSync();
    expect(project, contains('/* PrivacyInfo.xcprivacy in Resources */ = {isa = PBXBuildFile;'));
    final resources = project.substring(project.indexOf('97C146EC1CF9000F007C117D /* Resources */ = {'));
    expect(resources.substring(0, resources.indexOf('};')), contains('/* PrivacyInfo.xcprivacy in Resources */,'));
  }, skip: skipCiScripts);

  group('the iOS workflows', () {
    String workflow(String name) => File(p.join(repositoryRoot, '.github', 'workflows', name)).readAsStringSync();

    test('pinned, read only, no secret (check_workflow.py)', () {
      for (final name in ['immuch360-ios-check.yml', 'immuch360-ios-light-sim.yml']) {
        final run = runCiScript('check_workflow.py', [
          '--workflow',
          p.join(repositoryRoot, '.github', 'workflows', name),
        ]);
        expect(run.exitCode, 0, reason: '$name: $run');
      }
    }, skip: skipCiScripts);

    test('the check builds "off" as Codemagic does and "on" as the candidate, through the one script', () {
      final check = workflow('immuch360-ios-check.yml');
      expect(check, contains("light: ['off', 'on']"));
      expect(check, contains('bash .github/ios/light_steps.sh prepare "\${{ matrix.light }}"'));
      expect(check, contains('mise exec -- flutter build ios --release --no-codesign \$LIGHT_LINK_DEFINE'));
      expect(check, contains('bash .github/ios/light_steps.sh check "\${{ matrix.light }}" "\$app"'));
      expect(check, contains('python3 .github/ios/ios_app_checks.py plist "\$app"'));
      expect(check, contains('python3 .github/ios/ios_app_checks.py reasons --manifest'));
      for (final path in [
        'mobile/packages/immuch_vorqalux/**',
        '.github/desktop/light_link_switch.py',
        '.github/ios/**',
      ]) {
        expect(check, contains("      - '$path'"), reason: path);
      }
      // The triggers stay: a release branch and by hand
      expect(check, contains("    branches: ['release-*']"));
      expect(check, isNot(contains('vq5-ios-send')));
      // No light step lives anywhere else in the check
      expect(RegExp('light_link_switch.py').allMatches(check).length, 1, reason: 'only as a trigger path');
    }, skip: skipCiScripts);

    test('the simulator workflow: free runner, the Xcode of the check, its branches and release-*', () {
      final sim = workflow('immuch360-ios-light-sim.yml');
      expect(sim, contains('runs-on: xcode-27'));
      expect(sim, contains("XCODE_VERSION: '27.2'"));
      expect(sim, contains('  workflow_dispatch:'));
      expect(sim, contains("    branches: ['vq5-ios-send', 'vq5-ios-receive', 'vq6-settings-light', 'release-*']"));
      expect(sim, contains('bash .github/ios/light_steps.sh prepare on'));
      expect(sim, isNot(contains('secrets.')));
    }, skip: skipCiScripts);

    // Runs 50687470880 and 50701469717: a "floor" job over every runtime of the xcode-27 image never ended (killed at
    // its 150 minutes, no log kept). The iPhone and iPad jobs run the page on that image; the floor is one older
    // runtime a job, on the Xcode 26 image.
    test('the simulator workflow: iPhone and iPad on the Xcode of the check, the floor one runtime a job', () {
      final sim = workflow('immuch360-ios-light-sim.yml');
      expect(sim, contains("        job: ['iPhone', 'iPad']"));
      expect(sim, isNot(contains("'floor']")));
      expect(sim, isNot(contains("matrix.job == 'floor'")));
      expect(sim, isNot(contains("matrix.job != 'floor'")));
      final floors = RegExp(
        r'python3 \.github/ios/light_sim\.py floor\b.*',
      ).allMatches(sim).map((match) => match.group(0)!).toList();
      expect(floors, hasLength(1));
      expect(floors.single, contains('--only "\${{ matrix.older }}"'));
      expect(
        sim,
        contains('''        older: \${{ fromJSON(inputs.floor_164_six && '["16.4"]' || '["16.4", "17.5"]') }}'''),
      );
      // The step of the floor gives the driver more time than the driver gives one runtime: it always reports
      final step = sim.substring(sim.indexOf('- name: The WebKit floor of the light page (iOS'));
      final minutes = int.parse(RegExp(r'timeout-minutes: (\d+)').firstMatch(step)!.group(1)!);
      const read =
          'import sys; sys.path.insert(0, sys.argv[1]); import light_sim; '
          'print(light_sim.FLOOR_BOOT_SECONDS, light_sim.FLOOR_TEST_SECONDS)';
      // -B: no __pycache__ left in the repository
      final limits = Process.runSync(python!.first, [...python!.skip(1), '-B', '-c', read, _ios]);
      expect(limits.exitCode, 0, reason: '${limits.stderr}');
      final seconds = '${limits.stdout}'.trim().split(' ').map(int.parse).toList();
      // The first boot of a downloaded runtime took 5 min 15 s (iOS 16.4), the build and the page 17 min (run 50701469717)
      expect(seconds[0], inInclusiveRange(330, 900));
      expect(seconds[1], inInclusiveRange(1500, 3000));
      expect(seconds[0] + seconds[1], lessThan(minutes * 60 - 300), reason: 'the step allows $minutes minutes');
    }, skip: skipCiScripts);

    // Integration of 21 December 2026: the iOS 16.4 job failed some of the time (run 50760855751). By hand, the
    // workflow runs that job alone six times at once, the proof that its page plans its frame every time; a push runs
    // every job once, as before
    test('the simulator workflow by hand: the iOS 16.4 floor job alone, six times, never cancelling a whole run', () {
      final sim = workflow('immuch360-ios-light-sim.yml').replaceAll('\r\n', '\n');
      expect(sim, contains('      floor_164_six:\n'));
      final input = sim.substring(sim.indexOf('      floor_164_six:\n'));
      expect(
        // Its name, description, type and default
        input.split('\n').take(4).join('\n'),
        allOf(contains('type: boolean'), contains('default: false')),
      );
      expect(
        sim,
        contains("        round: \${{ fromJSON(inputs.floor_164_six && '[1, 2, 3, 4, 5, 6]' || '[1]') }}"),
      );
      // The iPhone and iPad jobs do not run with it
      final light = sim.substring(sim.indexOf('\n  light:\n'), sim.indexOf('\n  floor-older:\n'));
      expect(light, contains('!inputs.floor_164_six'));
      // Each round keeps its own logs, and a run of the six never cancels a whole run of the branch (nor the reverse)
      expect(
        sim,
        contains('name: ios-light-sim-floor-xcode-26-ios-\${{ matrix.older }}-round-\${{ matrix.round }}'),
      );
      expect(
        sim,
        contains(
          "  group: \${{ github.workflow }}-\${{ github.ref }}-\${{ inputs.floor_164_six && 'floor-164-six' || 'all' }}",
        ),
      );
    }, skip: skipCiScripts);

    // Review 2 of the lot, R5: the floor's limits are only worth something if command_floor hands them to the simulator
    // and to the test; driven here with a fake simulator and a fake flutter test, on a fake iOS 16.4 runtime
    test('light_sim.py floor gives its simulator FLOOR_BOOT_SECONDS and its test FLOOR_TEST_SECONDS', () {
      final out = Directory.systemTemp.createTempSync('light-sim-floor-limits-');
      addTearDown(() => out.deleteSync(recursive: true));
      const drive = '''
import argparse, sys
sys.path.insert(0, sys.argv[1])
import light_sim
seen = {}
class Simulator:
    def __init__(self, name, kind, runtime, out, boot_seconds=900):
        seen['boot'] = boot_seconds
        self.udid = 'FAKE'
    def privacy(self, bundle):
        pass
    def screenshot(self, path):
        return False
    def shutdown(self):
        pass
class FlutterTest:
    def __init__(self, udid, part, log, extra):
        seen['part'] = part
    def finish(self, seconds):
        seen['test'] = seconds
        return 0
    def found(self, pattern):
        return ['LIGHT_SIM READY']
light_sim.Simulator = Simulator
light_sim.FlutterTest = FlutterTest
light_sim.debug_bundle = lambda: 'fake.bundle.debug'
light_sim.ios_runtimes = lambda: [((16, 4), 'com.apple.CoreSimulator.SimRuntime.iOS-16-4', 'iOS 16.4',
                                   [{'productFamily': 'iPhone', 'name': 'iPhone 8 Plus', 'identifier': 'iPhone-8-Plus'}])]
code = light_sim.command_floor(argparse.Namespace(out=sys.argv[2], only='16.4'))
print('SEEN', code, seen.get('part'), seen.get('boot'), light_sim.FLOOR_BOOT_SECONDS, seen.get('test'),
      light_sim.FLOOR_TEST_SECONDS)
''';
      final run = Process.runSync(python!.first, [...python!.skip(1), '-B', '-c', drive, _ios, out.path]);
      expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
      final seen = '${run.stdout}'.split('\n').firstWhere((line) => line.startsWith('SEEN '), orElse: () => '');
      final fields = seen.trim().split(' ');
      expect(fields, hasLength(7), reason: '${run.stdout}');
      // Exit 0 (the page ran), the floor part, then each limit as the driver holds it
      expect(fields.sublist(1, 3), ['0', 'floor']);
      expect(fields[3], fields[4], reason: 'the simulator boots within FLOOR_BOOT_SECONDS');
      expect(fields[5], fields[6], reason: 'the build and the page within FLOOR_TEST_SECONDS');
    }, skip: skipCiScripts);

    test('light_sim.py floor takes one runtime, named: without --only it is refused before any simulator', () {
      final out = Directory.systemTemp.createTempSync('light-sim-floor-');
      addTearDown(() => out.deleteSync(recursive: true));
      final run = Process.runSync(python!.first, [
        ...python!.skip(1),
        p.join(_ios, 'light_sim.py'),
        'floor',
        '--out',
        out.path,
      ], workingDirectory: repositoryRoot);
      expect(run.exitCode, 2, reason: '${run.stdout}${run.stderr}');
      expect('${run.stderr}', contains('--only'));
      expect(out.listSync(), isEmpty);
    }, skip: skipCiScripts);
  });
}
