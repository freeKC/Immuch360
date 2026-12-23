// The iOS side of the light transfer in the CI (lot VQ5-IOS-SEND, plan of 20 December 2026, M1), on fixtures:
// .github/ios/light_steps.sh, the one script of the light steps that the free iOS check calls in its two legs and that
// Codemagic will call (the switch and its define, written for GitHub or for Codemagic; the check of an iOS app built
// with or without the light transfer); .github/ios/ios_app_checks.py (an Info.plist that never shares the Documents
// folder; the privacy manifest against "nm -u"); the privacy manifest of the Runner as committed; and the two iOS
// workflows under the rules of check_workflow.py, the check with its "off" and "on" legs; and the floor driver of the
// simulator workflow (.github/ios/light_sim.py floor), driven with fakes: its limits, the evidence each round keeps
// and the verdict it reads from it.

import 'dart:convert';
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
          'print(light_sim.FLOOR_BOOT_SECONDS, light_sim.FLOOR_WARMUP_SECONDS, light_sim.FLOOR_TEST_SECONDS, '
          'light_sim.FLOOR_EVIDENCE_SECONDS)';
      // -B: no __pycache__ left in the repository
      final limits = Process.runSync(python!.first, [...python!.skip(1), '-B', '-c', read, _ios]);
      expect(limits.exitCode, 0, reason: '${limits.stderr}');
      final seconds = '${limits.stdout}'.trim().split(' ').map(int.parse).toList();
      // The first boot of a downloaded runtime took 5 min 15 s (iOS 16.4), the build and the page 17 min (run 50701469717)
      expect(seconds[0], inInclusiveRange(330, 900));
      // Settings launched and seen, then the app's privacy answers (one took 87 s in run 51050874414)
      expect(seconds[1], inInclusiveRange(60, 600));
      expect(seconds[2], inInclusiveRange(1500, 3000));
      // The system log of the round, the crash reports, the app stopped and the simulator shut down
      expect(seconds[3], inInclusiveRange(60, 600));
      expect(seconds.reduce((a, b) => a + b), lessThan(minutes * 60 - 300), reason: 'the step allows $minutes minutes');
    }, skip: skipCiScripts);

    // Follow-up of 23 December 2026: every floor round keeps what tells a simulator that was not ready from an app that
    // crashed or a page that stayed silent, green or red, in the round's artifact
    test('the simulator workflow: the floor job keeps the whole evidence folder of its round', () {
      final sim = workflow('immuch360-ios-light-sim.yml').replaceAll('\r\n', '\n');
      final floor = sim.substring(sim.indexOf('\n  floor-older:\n'));
      final upload = floor.substring(floor.indexOf('actions/upload-artifact@'));
      expect(upload, contains('if: always()'));
      expect(upload, contains('          path: \${{ runner.temp }}/out/\n'));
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
      expect(sim, contains("        round: \${{ fromJSON(inputs.floor_164_six && '[1, 2, 3, 4, 5, 6]' || '[1]') }}"));
      // The iPhone and iPad jobs do not run with it
      final light = sim.substring(sim.indexOf('\n  light:\n'), sim.indexOf('\n  floor-older:\n'));
      expect(light, contains('!inputs.floor_164_six'));
      // Each round keeps its own logs, and a run of the six never cancels a whole run of the branch (nor the reverse)
      expect(sim, contains('name: ios-light-sim-floor-xcode-26-ios-\${{ matrix.older }}-round-\${{ matrix.round }}'));
      expect(
        sim,
        contains(
          "  group: \${{ github.workflow }}-\${{ github.ref }}-\${{ inputs.floor_164_six && 'floor-164-six' || 'all' }}",
        ),
      );
    }, skip: skipCiScripts);

    // Review 2 of the lot, R5: the floor's limits are only worth something if command_floor hands them to the simulator
    // and to the test; driven here with a fake simulator, a fake flutter test and fakes of the evidence, on a fake iOS
    // 16.4 runtime. Follow-up of 23 December 2026: before the app is installed the simulator launches Settings (a
    // system app) and shows it; the system log runs for the whole round; the round ends with its verdict, kept
    const floorDrive = r'''
import argparse, json, pathlib, sys
sys.path.insert(0, sys.argv[1])
import light_sim
out = pathlib.Path(sys.argv[2])
scenario = sys.argv[3]
seen = {}
order = []
LINES = {
    'green': ['Xcode build done.  600.0s', 'LIGHT_SIM SCREEN {"scale":3.0}', 'LIGHT_SIM FILE light-20480.bin 20480 ab',
              'LIGHT_SIM PREPARED', 'LIGHT_SIM PLAN {"type":"plan","ok":true}', 'LIGHT_SIM READY'],
    'refused': ['Xcode build done.  695.0s',
                'Error: Unable to launch com.aprogsys.immuch360.dev.debug on FAKE:',
                'An error was encountered processing the command (domain=FBSOpenApplicationServiceErrorDomain, code=4):',
                'Failed to load "light_send_ios_test.dart": Unable to start the app on the device.'],
}
class Simulator:
    def __init__(self, name, kind, runtime, out, boot_seconds=900):
        seen['boot'] = boot_seconds
        order.append('boot')
        self.udid = 'FAKE'
        self.times = {'create': 0.1, 'boot': 0.2, 'bootstatus': 0.3}
    def warm_up(self, path, seconds):
        seen['warm_up'] = seconds
        order.append('settings')
        return {'ok': True, 'note': 'Settings launched in 1.0 s, screenshot ' + path.name}
    def privacy(self, bundle, timeout=None):
        seen['privacy'] = timeout
        order.append('privacy')
    def screenshot(self, path):
        return False
    def terminate(self, bundle):
        order.append('terminate')
    def shutdown(self):
        order.append('shutdown')
class FlutterTest:
    def __init__(self, udid, part, log, extra):
        seen['part'] = part
        order.append('test')
        self.lines = LINES[scenario]
    def finish(self, seconds, on_line=None):
        seen['test'] = seconds
        for line in self.lines:
            if on_line:
                on_line(line)
        return 0 if scenario == 'green' else 1
    found = light_sim.FlutterTest.found
class SystemLog:
    def __init__(self, udid, path, bundle):
        order.append('log')
        self.path = path
        path.write_text('', encoding='utf-8')
    def stop(self):
        order.append('log stopped')
class ProcessWatch:
    def __init__(self, udid, since):
        pass
    def stop(self, path):
        path.write_text('', encoding='utf-8')
        return []
def log_show(udid, since, path, bundle, seconds):
    seen['evidence'] = seconds
    order.append('log show')
    text = ''
    if scenario == 'refused':
        text = ('2026-12-22 13:56:20.100 E  SpringBoard[77:900] [com.apple.FrontBoard:Common] Bootstrap failed for '
                '<FBApplicationProcess: 0x1; app<com.aprogsys.immuch360.dev.debug>> with error: Launch failed.\n')
    path.write_text(text, encoding='utf-8')
    return text
light_sim.Simulator = Simulator
light_sim.FlutterTest = FlutterTest
light_sim.SystemLog = SystemLog
light_sim.ProcessWatch = ProcessWatch
light_sim.log_show = log_show
light_sim.reports_since = lambda since: []
light_sim.built_app = lambda: ('', '')
light_sim.debug_bundle = lambda: 'com.aprogsys.immuch360.dev.debug'
light_sim.ios_runtimes = lambda: [((16, 4), 'com.apple.CoreSimulator.SimRuntime.iOS-16-4', 'iOS 16.4',
                                   [{'productFamily': 'iPhone', 'name': 'iPhone 8 Plus', 'identifier': 'iPhone-8-Plus'}])]
code = light_sim.command_floor(argparse.Namespace(out=str(out), only='16.4'))
print('SEEN ' + json.dumps({'code': code, 'part': seen.get('part'), 'boot': seen.get('boot'),
                            'warm_up': seen.get('warm_up'), 'test': seen.get('test'), 'evidence': seen.get('evidence'),
                            'limits': [light_sim.FLOOR_BOOT_SECONDS, light_sim.FLOOR_WARMUP_SECONDS,
                                       light_sim.FLOOR_TEST_SECONDS, light_sim.FLOOR_EVIDENCE_SECONDS],
                            'order': order}))
''';

    ({int exitCode, String output, Map<String, dynamic> seen, Directory out}) floor(String scenario) {
      final out = Directory.systemTemp.createTempSync('light-sim-floor-$scenario-');
      addTearDown(() => out.deleteSync(recursive: true));
      final run = Process.runSync(python!.first, [
        ...python!.skip(1),
        '-B',
        '-c',
        floorDrive,
        _ios,
        out.path,
        scenario,
      ]);
      final output = '${run.stdout}${run.stderr}';
      final line = '${run.stdout}'.split('\n').firstWhere((line) => line.startsWith('SEEN '), orElse: () => 'SEEN {}');
      return (
        exitCode: run.exitCode,
        output: output,
        seen: jsonDecode(line.substring(5).trim()) as Map<String, dynamic>,
        out: out,
      );
    }

    test('light_sim.py floor gives its simulator FLOOR_BOOT_SECONDS and its test FLOOR_TEST_SECONDS', () {
      final run = floor('green');
      expect(run.exitCode, 0, reason: run.output);
      final seen = run.seen;
      // Exit 0 (the page ran), the floor part, then each limit as the driver holds it
      expect(seen['code'], 0, reason: run.output);
      expect(seen['part'], 'floor');
      final limits = seen['limits'] as List;
      expect(seen['boot'], limits[0], reason: 'the simulator boots within FLOOR_BOOT_SECONDS');
      expect(seen['warm_up'], limits[1], reason: 'Settings shows within FLOOR_WARMUP_SECONDS');
      expect(seen['test'], limits[2], reason: 'the build and the page within FLOOR_TEST_SECONDS');
      expect(seen['evidence'], limits[3], reason: 'the system log of the round within FLOOR_EVIDENCE_SECONDS');
    }, skip: skipCiScripts);

    test('light_sim.py floor: Settings shown before the app is installed, the system log over the whole round', () {
      final run = floor('green');
      expect(run.exitCode, 0, reason: run.output);
      final order = (run.seen['order'] as List).cast<String>();
      expect(order.first, 'boot');
      expect(order.indexOf('log'), lessThan(order.indexOf('settings')), reason: '$order');
      expect(order.indexOf('settings'), lessThan(order.indexOf('test')), reason: '$order');
      expect(order.indexOf('log show'), greaterThan(order.indexOf('test')), reason: '$order');
      // The app stopped by the job before the shutdown, so that the shutdown writes no report of it
      expect(order.indexOf('terminate'), lessThan(order.indexOf('shutdown')), reason: '$order');
      expect(order.last, 'shutdown');
      expect(run.output, contains('VERDICT iOS 16.4: ran: '));
      expect(run.output, contains('iOS 16.4: the page runs (exit 0)'));
      // The round's evidence, kept in the artifact folder
      final names = run.out.listSync().map((entry) => p.basename(entry.path)).toSet();
      for (final name in [
        'commands.log',
        'system-iOS-16-4.log',
        'system-iOS-16-4-show.log',
        'processes-iOS-16-4.txt',
        'reports-iOS-16-4.txt',
        'verdict-iOS-16-4.json',
      ]) {
        expect(names, contains(name));
      }
      final verdict = jsonDecode(File(p.join(run.out.path, 'verdict-iOS-16-4.json')).readAsStringSync()) as Map;
      expect(verdict['kind'], 'ran');
      expect(verdict['steps'], containsPair('bootstatus', 0.3));
    }, skip: skipCiScripts);

    test('light_sim.py floor: a launch the simulator refused is read as such, with the system line that says so', () {
      final run = floor('refused');
      // The driver of the fakes ran; the floor itself answered 1
      expect(run.exitCode, 0, reason: run.output);
      expect(run.seen['code'], 1);
      final verdict = run.output.split('\n').firstWhere((line) => line.startsWith('VERDICT '), orElse: () => '');
      expect(verdict, startsWith('VERDICT iOS 16.4: launch: the simulator refused or lost the launch'));
      expect(verdict, contains('FBSOpenApplicationServiceErrorDomain, code=4'));
      expect(verdict, contains('Bootstrap failed for <FBApplicationProcess'));
      expect(run.output, contains('iOS 16.4: the page does NOT run (exit 1)'));
    }, skip: skipCiScripts);

    // Which of the four happened in a round, from its evidence: the simulator refused or lost the launch, the app
    // started and crashed, the app ran and the page stayed silent, or the page ran and failed its check
    test('light_sim.py floor_verdict: the simulator, the app, the silent page and the failed page told apart', () {
      const drive = r'''
import json, sys
sys.path.insert(0, sys.argv[1])
import light_sim
B = 'com.aprogsys.immuch360.dev.debug'
BUILT = 'Xcode build done.  695.0s'
REFUSED = [BUILT, 'Error: Unable to launch ' + B + ' on X:',
           'An error was encountered processing the command (domain=FBSOpenApplicationServiceErrorDomain, code=4):']
APP = [BUILT, 'LIGHT_SIM SCREEN {"scale":3.0}', 'LIGHT_SIM SHOWS true', 'LIGHT_SIM FILE light-20480.bin 20480 ab']
TIMEOUT = ['TimeoutException after 0:02:00.000000: Future not completed']
WEBKIT = ('2026-12-23 05:00:01.000 Df Immuch360-Debug[9:9] [com.apple.WebKit:Loading] 0x1 - [pageProxyID=7] '
          'WebPageProxy::didFinishLoadForFrame: frameID=1, isMainFrame=1\n')
CRASH = {'name': 'Immuch360-Debug-2026-12-23-050000.ips', 'kind': 'crash',
         'summary': 'EXC_CRASH (SIGABRT); thread 0 (com.apple.main-thread): libsystem_kernel.dylib __pthread_kill'}
cases = {
    'refused': dict(lines=REFUSED, exit=1, system='', process=False),
    'crash': dict(lines=REFUSED, exit=1, system='', process=True, reports=[CRASH]),
    'stopped': dict(lines=APP + ['LIGHT_SIM PREPARED', 'LIGHT_SIM PLAN {"type":"plan","ok":true}', 'LIGHT_SIM READY'],
                    exit=0, system='', process=True,
                    reports=[{'name': 'Immuch360-Debug-x.ips', 'kind': 'stopped', 'summary': 'SIGTERM_TIMEOUT'}]),
    'not ready': dict(lines=REFUSED, exit=1, system='', process=False,
                      warmup={'ok': False, 'note': 'Settings: simctl launch exit 4 after 120.0 s'}),
    'lost': dict(lines=APP + ['Lost connection to device.'], exit=1, system='', process=True),
    'silent': dict(lines=APP + TIMEOUT, exit=1, system=WEBKIT, process=True),
    'no update': dict(lines=APP + ['LIGHT_SIM ERROR size no size from the web view in 10 s (element 0 x 0 CSS px, '
                                   'visible)', 'LIGHT_SIM PREPARED'] + TIMEOUT, exit=1, system='', process=True),
    'failed': dict(lines=APP + ['LIGHT_SIM PREPARED', 'LIGHT_SIM PLAN {"type":"plan","ok":false,"message":"surface '
                                '1 × 1 px trop petite"}'] + TIMEOUT, exit=1, system='', process=True),
    'ran': dict(lines=APP + ['LIGHT_SIM PREPARED', 'LIGHT_SIM PLAN {"type":"plan","ok":true}', 'LIGHT_SIM READY'],
                exit=0, system='', process=True),
    'no build': dict(lines=['Error (Xcode): Command PhaseScriptExecution failed'], exit=1, system='', process=False),
}
answers = {}
for name, case in cases.items():
    case.setdefault('reports', [])
    case.setdefault('warmup', {'ok': True})
    case['bundle'] = B
    answers[name] = light_sim.floor_verdict(case)
print('ANSWERS ' + json.dumps(answers))
''';
      final run = Process.runSync(python!.first, [...python!.skip(1), '-B', '-c', drive, _ios]);
      expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
      final line = '${run.stdout}'.split('\n').firstWhere((line) => line.startsWith('ANSWERS '), orElse: () => '');
      expect(line, isNotEmpty, reason: '${run.stdout}${run.stderr}');
      final answers = (jsonDecode(line.substring(8)) as Map).map(
        (name, answer) => MapEntry(name as String, (answer as List).cast<String>()),
      );
      expect(answers['refused']![0], 'launch');
      expect(answers['refused']![1], contains('FBSOpenApplicationServiceErrorDomain, code=4'));
      expect(answers['refused']![1], contains('no FrontBoard, SpringBoard or runningboard line names the app'));
      expect(answers['refused']![1], contains('no process of the app seen'));
      expect(answers['crash']![0], 'crash');
      expect(answers['crash']![1], contains('EXC_CRASH (SIGABRT)'));
      // A report the job's own stop wrote (the app slow to quit) is no crash
      expect(answers['stopped']![0], 'ran');
      expect(answers['not ready']![0], 'simulator');
      expect(answers['not ready']![1], contains('Settings: simctl launch exit 4'));
      expect(answers['lost']![0], 'crash');
      expect(answers['lost']![1], contains('no crash report of the app'));
      expect(answers['silent']![0], 'silent');
      expect(answers['silent']![1], contains('the page posted nothing'));
      expect(answers['silent']![1], contains('page loaded'));
      expect(answers['no update']![0], 'silent');
      expect(answers['no update']![1], contains('no rendering update'));
      expect(answers['failed']![0], 'page');
      expect(answers['failed']![1], contains('surface 1 × 1 px'));
      expect(answers['ran']![0], 'ran');
      expect(answers['no build']![0], 'build');
    }, skip: skipCiScripts);

    test('light_sim.py classify_report: a crash of the app, the job stopping it, and reports of other processes', () {
      final root = Directory.systemTemp.createTempSync('light-sim-reports-');
      addTearDown(() => root.deleteSync(recursive: true));
      const bundle = 'com.aprogsys.immuch360.dev.debug';
      void report(String name, Map<String, dynamic> header, Map<String, dynamic> body) =>
          File(p.join(root.path, name)).writeAsStringSync('${jsonEncode(header)}\n${jsonEncode(body)}');
      report(
        'Immuch360-Debug-2026-12-23-050000.ips',
        {'app_name': 'Immuch360-Debug', 'bundleID': bundle, 'bug_type': '309'},
        {
          'exception': {'type': 'EXC_CRASH', 'signal': 'SIGABRT'},
          'termination': {'namespace': 'SIGNAL', 'indicator': 'Abort trap: 6'},
          'asi': {
            'libsystem_c.dylib': ['abort() called'],
          },
          'faultingThread': 0,
          'threads': [
            {
              'queue': 'com.apple.main-thread',
              'frames': [
                {'imageIndex': 0, 'symbol': '__pthread_kill'},
                {'imageIndex': 1, 'symbol': 'abort'},
                {'imageIndex': 2, 'imageOffset': 4096},
              ],
            },
          ],
          'usedImages': [
            {'name': 'libsystem_kernel.dylib'},
            {'name': 'libsystem_c.dylib'},
            {'name': 'Immuch360-Debug'},
          ],
        },
      );
      report(
        'Immuch360-Debug-2026-12-23-051000.ips',
        {'app_name': 'Immuch360-Debug', 'bundleID': bundle, 'bug_type': '309'},
        {
          'exception': {'type': 'EXC_CRASH', 'signal': 'SIGKILL'},
          'termination': {'namespace': 'LIBXPC', 'indicator': 'XPC_EXIT_REASON_SIGTERM_TIMEOUT'},
          'faultingThread': 0,
          'threads': [
            {'frames': <Object>[]},
          ],
          'usedImages': <Object>[],
        },
      );
      report(
        'SpringBoard-2026-12-23-050500.ips',
        {'app_name': 'SpringBoard', 'bug_type': '309'},
        {'note': 'launching $bundle'},
      );
      report('mds-2026-12-23-050500.ips', {'app_name': 'mds', 'bug_type': '309'}, {'note': 'nothing'});
      const drive = '''
import json, pathlib, sys
sys.path.insert(0, sys.argv[1])
import light_sim
root = pathlib.Path(sys.argv[2])
print('KINDS ' + json.dumps({path.name: light_sim.classify_report(path, sys.argv[3], 'Immuch360-Debug')
                             for path in sorted(root.iterdir())}))
''';
      final run = Process.runSync(python!.first, [...python!.skip(1), '-B', '-c', drive, _ios, root.path, bundle]);
      expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
      final line = '${run.stdout}'.split('\n').firstWhere((line) => line.startsWith('KINDS '), orElse: () => '');
      expect(line, isNotEmpty, reason: '${run.stdout}${run.stderr}');
      final kinds = (jsonDecode(line.substring(6)) as Map).map(
        (name, kind) => MapEntry(name as String, (kind as List).cast<String>()),
      );
      final crash = kinds['Immuch360-Debug-2026-12-23-050000.ips']!;
      expect(crash[0], 'crash');
      expect(crash[1], contains('EXC_CRASH (SIGABRT)'));
      expect(crash[1], contains('abort() called'));
      expect(crash[1], contains('thread 0 (com.apple.main-thread)'));
      expect(crash[1], contains('libsystem_kernel.dylib __pthread_kill'));
      expect(crash[1], contains('Immuch360-Debug +4096'));
      expect(kinds['Immuch360-Debug-2026-12-23-051000.ips']![0], 'stopped');
      expect(kinds['SpringBoard-2026-12-23-050500.ips']![0], 'mentions');
      expect(kinds['mds-2026-12-23-050500.ips']![0], 'other');
    }, skip: skipCiScripts);

    // launchctl inside the simulator gave false readings on these runners (lot IOS-61-RESUBMIT, run 51079782021): the
    // app's process is read on the Mac, under the simulator's folder
    test("light_sim.py app_processes: the app's process on the Mac, under its simulator's folder only", () {
      const udid = 'B64EF43E-0987-4340-ADBA-5D225661F334';
      const listing =
          '  PID ARGS\n'
          '  101 /Applications/Xcode_26.3.app/Contents/Developer/Platforms/iPhoneOS.platform/Library/Developer/'
          'CoreSimulator/Profiles/Runtimes/iOS 16.4.simruntime/Contents/Resources/RuntimeRoot/System/Library/'
          'CoreServices/SpringBoard.app/SpringBoard\n'
          '  202 /Users/runner/Library/Developer/CoreSimulator/Devices/$udid/data/Containers/Bundle/Application/'
          '0A1B/Immuch360-Debug.app/Immuch360-Debug --enable-dart-profiling\n'
          '  303 /Users/runner/Library/Developer/CoreSimulator/Devices/11111111-2222-3333-4444-555555555555/data/'
          'Containers/Bundle/Application/0C1D/Immuch360-Debug.app/Immuch360-Debug\n';
      const drive = '''
import json, sys
sys.path.insert(0, sys.argv[1])
import light_sim
print('FOUND ' + json.dumps(light_sim.app_processes(sys.argv[2], sys.argv[3])))
''';
      final run = Process.runSync(python!.first, [...python!.skip(1), '-B', '-c', drive, _ios, listing, udid]);
      expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
      final line = '${run.stdout}'.split('\n').firstWhere((line) => line.startsWith('FOUND '), orElse: () => '');
      expect(line, isNotEmpty, reason: '${run.stdout}${run.stderr}');
      final found = jsonDecode(line.substring(6)) as List;
      expect(found, hasLength(1));
      expect(found.single[0], 202);
      expect(found.single[1], contains('Immuch360-Debug.app/Immuch360-Debug'));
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
