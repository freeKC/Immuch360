// .github/ios-first-launch/first_launch.py, the job "First launch" of the iOS check (lot IOS-LAUNCH-INFRA, from the job
// of release-61-ios-b): the parts that need no simulator, and the phases driven with fakes of xcrun, ps, sips and
// Maestro. The idle launches block: each new simulator made ready by .github/ios/light_sim.py (Settings launched
// before the app is installed), one simulator at a time, two launches each watched, a launch whose process ends or a
// crash report of the app fails them. The first screens with Maestro are reported only. The shapes are those the
// probes of the rejection of App Store 3.4.10 met (21 and 22 December 2026): the newest iPhone told apart by the order
// of a listing, tap points that fell between the tiles, the iPad's window switcher read for the app, crash reports of
// the system's services among those of a new simulator, Maestro's driver late on a simulator just booted.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'ci_scripts.dart';

const _script = '../ios-first-launch/first_launch.py';
const _bundle = 'com.aprogsys.immuch360.dev.debug';

Map<String, Object?> _kind(String name, String family) => {
  'name': name,
  'identifier': 'com.apple.CoreSimulator.SimDeviceType.${name.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')}',
  'productFamily': family,
};

Map<String, Object?> _runtime(String version, String build, List<Map<String, Object?>> kinds) => {
  'name': 'iOS $version',
  'version': version,
  'buildversion': build,
  'platform': 'iOS',
  'isAvailable': true,
  'identifier': 'com.apple.CoreSimulator.SimRuntime.iOS-${version.replaceAll('.', '-')}-$build',
  'supportedDeviceTypes': kinds,
};

/// The runtimes of the xcode-27 image as the probe listed them: 27.0, 27.1, 27.2 and a second 27.2 for one device only
List<Map<String, Object?>> _runtimes() {
  final phones = [
    _kind('iPhone 16 Pro', 'iPhone'),
    _kind('iPhone 17', 'iPhone'),
    _kind('iPhone 17 Pro', 'iPhone'),
    _kind('iPhone 17 Pro Max', 'iPhone'),
    _kind('iPhone Air', 'iPhone'),
  ];
  final pads = [
    _kind('iPad (A16)', 'iPad'),
    _kind('iPad Air 13-inch (M3)', 'iPad'),
    _kind('iPad Pro 13-inch (M4)', 'iPad'),
    _kind('iPad Pro 13-inch (M5)', 'iPad'),
  ];
  return [
    _runtime('27.0', '24A434', [...phones, ...pads]),
    _runtime('27.1', '24A94425', [...phones, ...pads]),
    _runtime('27.2', '24B8117', [...phones, ...pads]),
    _runtime('27.2', '24B91016s', [_kind('iPhone Duo', 'iPhone')]),
  ];
}

/// A hierarchy of Maestro: a root of [width] x [height] points holding [children] (bounds and text)
Map<String, Object?> _tree(int width, int height, List<(String, String)> children, {String root = 'Immuch360-Debug'}) =>
    {
      'attributes': {'accessibilityText': root, 'bounds': '[0,0][$width,$height]'},
      'children': [
        for (final (bounds, text) in children)
          {
            'attributes': {'accessibilityText': text, 'bounds': bounds},
            'children': <Object>[],
          },
      ],
    };

/// The status bar of the iPad in the probe's hierarchies
const _status = [
  ('[25,7][82,24]', '12:17\u202fPM'),
  ('[92,7][169,24]', 'Mon Dec 21'),
  ('[955,8][973,24]', 'SSID, 3 of 3 Wi-Fi bars 3 of 3 Wi-Fi bars'),
  ('[977,9][1006,22]', 'Not charging 100% battery power'),
];

/// A 32 bit BMP of [width] x [height] pixels, white, with [magenta] rectangles (left, top, right, bottom) in the colour
/// of the generated photo
Uint8List _bmp(int width, int height, {List<(int, int, int, int)> magenta = const []}) {
  final data = ByteData(54 + width * height * 4);
  data
    ..setUint8(0, 0x42)
    ..setUint8(1, 0x4D)
    ..setUint32(2, 54 + width * height * 4, Endian.little)
    ..setUint32(10, 54, Endian.little)
    ..setUint32(14, 40, Endian.little)
    ..setInt32(18, width, Endian.little)
    ..setInt32(22, height, Endian.little)
    ..setUint16(26, 1, Endian.little)
    ..setUint16(28, 32, Endian.little)
    ..setUint32(30, 0, Endian.little);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final inside = magenta.any((r) => x >= r.$1 && x < r.$3 && y >= r.$2 && y < r.$4);
      // Bottom-up rows, BGRA
      final at = 54 + ((height - 1 - y) * width + x) * 4;
      data
        ..setUint8(at, inside ? 0xF8 : 0xFF)
        ..setUint8(at + 1, inside ? 0x06 : 0xFF)
        ..setUint8(at + 2, inside ? 0xFA : 0xFF)
        ..setUint8(at + 3, 0xFF);
    }
  }
  return data.buffer.asUint8List();
}

/// A crash report (.ips) as macOS writes them: a JSON header line, then the JSON body
String _ips(Map<String, Object?> header, Map<String, Object?> body) => '${jsonEncode(header)}\n${jsonEncode(body)}\n';

/// The Info.plist of the fake app the phases install
const _infoPlist =
    '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>'
    '<key>CFBundleIdentifier</key><string>com.example.app</string>'
    '<key>CFBundleExecutable</key><string>Runner</string></dict></plist>\n';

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

  group('first_launch.py pick', () {
    Map<String, Object?> pick(List<Map<String, Object?>> runtimes) {
      final root = tree({
        'runtimes.json': jsonEncode({'runtimes': runtimes}),
      });
      final run = runCiScript(_script, ['pick', '--runtimes', p.join(root.path, 'runtimes.json')]);
      expect(run.exitCode, 0, reason: '$run');
      return jsonDecode(run.output) as Map<String, Object?>;
    }

    test('the newest iPhone NN Pro and iPad Pro 13-inch on the newest runtime that has them', () {
      final chosen = pick(_runtimes());
      expect(chosen['iphone'], containsPair('device', 'iPhone 17 Pro'));
      expect(chosen['iphone'], containsPair('runtime', 'iOS 27.2'));
      expect(chosen['iphone'], containsPair('build', '24B8117'));
      expect(chosen['ipad'], containsPair('device', 'iPad Pro 13-inch (M5)'));
      expect(chosen['ipad'], containsPair('build', '24B8117'));
    });

    test('the same devices whatever the order of the listing (the probe got an iPhone Duo in one job)', () {
      final reversed = _runtimes().reversed.map((r) {
        final copy = Map<String, Object?>.of(r);
        copy['supportedDeviceTypes'] = (r['supportedDeviceTypes']! as List).reversed.toList();
        return copy;
      }).toList();
      expect(pick(reversed), pick(_runtimes()));
    });
  }, skip: skipCiScripts);

  group('first_launch.py idle and path, with fakes of xcrun, ps, sips and Maestro', () {
    // xcrun: each call written to calls.txt; the runtimes of runtimes.json; a new simulator named UDID-<name>; a launch
    // answers "<bundle>: <pid>" (Settings 99, the app 123), and with FAKE_CRASH the app's launch leaves a crash report
    const xcrun =
        '#!/bin/sh\n'
        'echo "\$@" >> "\$(dirname "\$0")/calls.txt"\n'
        'for last; do :; done\n'
        'case "\$1 \$2" in\n'
        '  "simctl list") cat "\$(dirname "\$0")/runtimes.json" ;;\n'
        '  "simctl create") echo "UDID-\$3" ;;\n'
        '  "simctl launch") echo "\$last: \$( [ "\$last" = com.apple.Preferences ] && echo 99 || echo 123 )"\n'
        '    if [ "\$last" != com.apple.Preferences ] && [ -n "\$FAKE_CRASH" ]; then\n'
        '      cp "\$HOME/crash.ips" "\$HOME/Library/Logs/DiagnosticReports/Runner-2026-12-26-120000.ips"\n'
        '    fi ;;\n'
        'esac\n'
        'exit 0\n';
    // ps: the app's process under each simulator's folder (a simulator's apps are processes of the Mac), none with
    // FAKE_PS=none
    const ps =
        '#!/bin/sh\n'
        'echo "  PID ARGS"\n'
        '[ "\$FAKE_PS" = none ] && exit 0\n'
        'for udid in UDID-first-launch-idle-iphone UDID-first-launch-idle-ipad UDID-first-launch-path-iphone '
        'UDID-first-launch-path-ipad; do\n'
        '  echo "  123 /Users/runner/Library/Developer/CoreSimulator/Devices/\$udid/data/Containers/Bundle/Application/'
        '1F/Runner.app/Runner"\n'
        'done\n';
    const sips =
        '#!/bin/sh\n'
        'echo "sips \$@" >> "\$(dirname "\$0")/calls.txt"\n'
        'while [ \$# -gt 0 ]; do [ "\$1" = --out ] && : > "\$2"; shift; done\n';
    // Maestro: the welcome page and a timeline with a day header for "hierarchy"; "test" fails as Maestro does when its
    // flow file is not where it looks (run 51079782021: "Flow path does not exist"), and with FAKE_DRIVER_LATE its
    // first flow ends on the late driver of a simulator just booted. With FAKE_LATE_PROMPT the notification prompt
    // comes over the welcome page after it was read (run 51937755259 on the iPhone): the first p2-restore fails on its
    // tap, the hierarchy then shows the prompt until answer-prompts.yaml has run
    const maestro =
        '#!/bin/sh\n'
        'bin="\$(dirname "\$0")/../../../bin"\n'
        'echo "maestro \$@" >> "\$bin/calls.txt"\n'
        'case " \$* " in\n'
        '  *" hierarchy "*) if [ -f "\$bin/prompt" ] && [ ! -f "\$bin/answered" ]; then\n'
        '      cat "\$(dirname "\$0")/prompt.json"; else cat "\$(dirname "\$0")/tree.json"; fi ;;\n'
        '  *" test "*) for last; do :; done\n'
        '    [ -f "\$last" ] || { echo "Flow path does not exist: \$PWD/\$last"; exit 1; }\n'
        '    if [ -n "\$FAKE_DRIVER_LATE" ] && [ ! -f "\$bin/late" ]; then\n'
        '      : > "\$bin/late"; echo "iOS driver not ready in time"; exit 1\n'
        '    fi\n'
        '    case "\$last" in\n'
        '      *answer-prompts.yaml) [ -f "\$bin/prompt" ] && : > "\$bin/answered" ;;\n'
        '      *p2-restore.yaml) if [ -n "\$FAKE_LATE_PROMPT" ] && [ ! -f "\$bin/prompt" ]; then\n'
        '          : > "\$bin/prompt"; echo \'Tap on "(?s).*Restore settings from a file.*"... FAILED\'; exit 1\n'
        '        fi ;;\n'
        '    esac ;;\n'
        'esac\n'
        'exit 0\n';

    /// A folder with the fakes, [runtimes] as the listing, the app's Info.plist and a crash report of the app
    Directory fakes(List<Map<String, Object?>> runtimes) {
      final root = tree({
        'bin/xcrun': xcrun,
        'bin/ps': ps,
        'bin/sips': sips,
        'home/.maestro/bin/maestro': maestro,
        'home/.maestro/bin/tree.json': jsonEncode(
          _tree(402, 874, [
            ('[16,338][386,441]', 'Use without a server\nThe photos and videos of this device.'),
            ('[0,88][402,224]', 'December\nMon, Dec 21, 2026'),
            ('[0,800][100,874]', 'Photos\nTab 1 of 4'),
          ]),
        ),
        'home/.maestro/bin/prompt.json': jsonEncode(
          _tree(402, 874, [
            ('[41,300][361,620]', '\u201cImmuch360-Debug\u201d Would Like to Send You Notifications'),
            ('[57,550][190,598]', 'Don\u2019t Allow'),
            ('[210,550][345,598]', 'Allow'),
          ], root: ' '),
        ),
        'home/Library/Logs/DiagnosticReports/.keep': '',
        'home/crash.ips': _ips(
          {'app_name': 'Runner', 'name': 'Runner', 'bundleID': 'com.example.app', 'bug_type': '309'},
          {
            'exception': {'type': 'EXC_BAD_ACCESS', 'signal': 'SIGSEGV'},
          },
        ),
        for (final flow in [
          'answer-prompts',
          'p1-notifications',
          'p2-restore',
          'p3-connect-tv',
          'p4-without-server',
          'p5-open-photo',
          'p6-home',
        ])
          'flows/$flow.yaml': 'appId: x\n',
        'bin/runtimes.json': jsonEncode({'runtimes': runtimes}),
        'Runner.app/Info.plist': _infoPlist,
      });
      for (final script in ['bin/xcrun', 'bin/ps', 'bin/sips', 'home/.maestro/bin/maestro']) {
        Process.runSync('chmod', ['+x', p.join(root.path, script)]);
      }
      return root;
    }

    ScriptRun script(Directory root, List<String> arguments, {Map<String, String> extra = const {}}) => runCiScript(
      _script,
      arguments,
      environment: {
        ...extra,
        'PATH': '${p.join(root.path, 'bin')}:${Platform.environment['PATH']}',
        'HOME': p.join(root.path, 'home'),
        'FIRST_LAUNCH_WATCH': '0.3',
        'FIRST_LAUNCH_SAMPLE': '0.1',
        'FIRST_LAUNCH_PAUSE_SCALE': '0',
        'GITHUB_STEP_SUMMARY': '',
      },
    );

    ScriptRun idle(Directory root, String out, {Map<String, String> extra = const {}}) =>
        script(root, ['idle', '--app', p.join(root.path, 'Runner.app'), '--out', out], extra: extra);

    List<String> calls(Directory root) => File(p.join(root.path, 'bin', 'calls.txt')).readAsLinesSync();

    Map<String, Object?> results(String out) =>
        jsonDecode(File(p.join(out, 'results.json')).readAsStringSync()) as Map<String, Object?>;

    /// The simulators booted at each call, from boot and shutdown, failing when two are booted at once
    void oneAtATime(List<String> lines) {
      final booted = <String>{};
      for (final line in lines) {
        final words = line.split(' ');
        if (words.length >= 3 && words[0] == 'simctl' && words[1] == 'boot') {
          expect(booted, isEmpty, reason: '${words[2]} booted while $booted still runs:\n${lines.join('\n')}');
          booted.add(words[2]);
        } else if (words.length >= 3 && words[0] == 'simctl' && words[1] == 'shutdown') {
          booted.remove(words[2]);
        }
      }
      expect(booted, isEmpty, reason: 'left booted: $booted');
    }

    // The readiness of light_sim.py (Settings launched and shown before the app is installed: a simulator that says it
    // booted may not launch an app yet), one simulator booted at a time (run 51032681069 lost its runner with two), a
    // fresh install, and two launches without a tap, each watched with the app's own output kept
    test('makes each new simulator ready with light_sim.py, one at a time, and watches two launches on each', () {
      final root = fakes(_runtimes());
      final out = p.join(root.path, 'new', 'first-launch');
      final run = idle(root, out);
      expect(run.exitCode, 0, reason: '$run');
      final lines = calls(root);
      oneAtATime(lines);
      const iphone = 'UDID-first-launch-idle-iphone';
      const ipad = 'UDID-first-launch-idle-ipad';
      for (final family in ['iphone', 'ipad']) {
        final udid = 'UDID-first-launch-idle-$family';
        // The app's log, started in the background before Settings: anywhere after the boot
        expect(lines, contains(startsWith('simctl spawn $udid log stream')));
        expect(
          lines,
          containsAllInOrder([
            startsWith('simctl create first-launch-idle-$family '),
            'simctl boot $udid',
            'simctl bootstatus $udid -b',
            'simctl launch $udid com.apple.Preferences',
            startsWith('simctl install $udid '),
            'simctl privacy $udid reset all com.example.app',
            allOf(startsWith('simctl launch --stdout='), endsWith(' $udid com.example.app')),
            'simctl terminate $udid com.example.app',
            allOf(startsWith('simctl launch --stdout='), endsWith(' $udid com.example.app')),
            'simctl shutdown $udid',
            'simctl delete $udid',
          ]),
        );
      }
      expect(lines.indexOf('simctl delete $iphone'), lessThan(lines.indexOf('simctl boot $ipad')));
      expect(
        lines,
        contains(
          startsWith('simctl create first-launch-idle-iphone com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro '),
        ),
      );
      final phases = results(out)['phases']! as List;
      expect(phases.map((phase) => '${(phase as Map)['phase']} ${phase['family']} ${phase['ok']}'), [
        'idle iphone true',
        'idle ipad true',
      ]);
      final steps = ((phases.first as Map)['steps'] as List).cast<Map<String, Object?>>();
      expect(steps.map((step) => step['step']), ['fresh install', 'idle launch 1', 'idle launch 2']);
      expect(steps[1]['watched']! as num, greaterThanOrEqualTo(0.3));
      expect(steps[1]['note'], contains('pid 123 running at each of'));
      expect(run.output, contains('idle launch 2: ok, app running True'));
    });

    test('fails when the app is not running during a launch, and says how long after the launch', () {
      final root = fakes(_runtimes());
      final out = p.join(root.path, 'out');
      final run = idle(root, out, extra: {'FAKE_PS': 'none'});
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('idle launch 1: FAILED'));
      expect(run.output, contains('NOT RUNNING'));
      expect(run.output, contains('s after the launch (pid 123'));
    });

    test('fails on a crash report of the app written during a launch, and says what it shows', () {
      final root = fakes(_runtimes());
      final out = p.join(root.path, 'out');
      final run = idle(root, out, extra: {'FAKE_CRASH': '1'});
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('idle launch 1: FAILED'));
      expect(run.output, contains('crash report Runner-2026-12-26-120000.ips: EXC_BAD_ACCESS (SIGSEGV)'));
    });

    test('stops before any simulator when the image has no iPhone or iPad', () {
      final root = fakes([]);
      final out = p.join(root.path, 'out');
      final run = idle(root, out);
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, isNot(contains('Traceback')));
      expect(run.output, contains('::error::no iphone on the runtimes of this image'));
      expect(calls(root), ['simctl list -j runtimes']);
    });

    // The path is reported only: a step that fails (here the viewer, whose screenshot the fake does not write) leaves
    // the exit code at 0. The flows given by a relative path are found from Maestro's log folder (run 51079782021
    // failed every flow on "Flow path does not exist"), Maestro's driver is started once before the steps, and a flow
    // that ends on the late driver of a simulator just booted runs once more (run 51203550105)
    test('the path is reported only, its flows found by a relative path, a flow run again after a late driver', () {
      final root = fakes(_runtimes());
      final out = p.join(root.path, 'out');
      final flows = p.relative(p.join(root.path, 'flows'), from: Directory.current.path);
      final run = script(
        root,
        ['path', '--app', p.join(root.path, 'Runner.app'), '--flows', flows, '--out', out],
        extra: {'FAKE_DRIVER_LATE': '1'},
      );
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('the path: NOT every step passed (reported only)'));
      final lines = calls(root);
      oneAtATime(lines);
      const udid = 'UDID-first-launch-path-iphone';
      expect(
        lines,
        containsAllInOrder([
          'simctl launch $udid com.apple.Preferences',
          startsWith('simctl addmedia $udid '),
          'maestro --device $udid hierarchy',
          startsWith('simctl install $udid '),
          allOf(startsWith('maestro --device $udid test'), endsWith('p1-notifications.yaml')),
          allOf(startsWith('maestro --device $udid test'), endsWith('p1-notifications.yaml')),
          allOf(startsWith('maestro --device $udid test'), endsWith('p2-restore.yaml')),
        ]),
      );
      final steps = (((results(out)['phases']! as List).first as Map)['steps'] as List).cast<Map<String, Object?>>();
      expect(steps.first['step'], 'fresh install');
      expect(steps.where((step) => step['ok'] == true).map((step) => step['step']), [
        'fresh install',
        'first launch, notification prompt, welcome page',
        'Restore settings from a file, the file picker opened',
        'relaunch, Connect a TV or computer',
        'Use without a server, photo prompt, timeline',
      ]);
      expect(steps.last, containsPair('step', 'the 48 MP photo opened in the viewer'));
      expect(steps.last, containsPair('ok', false));
    });

    // Run 51937755259: on the iPhone the notification prompt came over the welcome page after the page was read, and
    // the tap on "Restore settings from a file" failed under it. A flow that fails while a system prompt holds the
    // screen runs once more after the prompt is answered
    test('a flow that failed under a system prompt runs once more after answer-prompts.yaml', () {
      final root = fakes(_runtimes());
      final out = p.join(root.path, 'out');
      final run = script(
        root,
        [
          'path',
          '--app',
          p.join(root.path, 'Runner.app'),
          '--flows',
          p.join(root.path, 'flows'),
          '--out',
          out,
          '--family',
          'iphone',
        ],
        extra: {'FAKE_LATE_PROMPT': '1'},
      );
      expect(run.exitCode, 0, reason: '$run');
      const udid = 'UDID-first-launch-path-iphone';
      expect(
        calls(root),
        containsAllInOrder([
          allOf(startsWith('maestro --device $udid test'), endsWith('p2-restore.yaml')),
          'maestro --device $udid hierarchy',
          allOf(startsWith('maestro --device $udid test'), endsWith('answer-prompts.yaml')),
          allOf(startsWith('maestro --device $udid test'), endsWith('p2-restore.yaml')),
        ]),
      );
      final steps = (((results(out)['phases']! as List).first as Map)['steps'] as List).cast<Map<String, Object?>>();
      final restore = steps.firstWhere(
        (step) => step['step'] == 'Restore settings from a file, the file picker opened',
      );
      expect(restore['ok'], isTrue, reason: '$steps');
      expect(restore['note'], contains('a notification prompt answered, the flow run again'));
    });
  }, skip: Platform.isWindows ? 'shell scripts stand for xcrun, ps, sips and Maestro' : skipCiScripts);

  group('first_launch.py screen and tile', () {
    String write(Directory root, String name, Object tree) {
      final path = p.join(root.path, name);
      File(path).writeAsStringSync(jsonEncode(tree));
      return path;
    }

    ScriptRun screen(Object hierarchy) {
      final root = tree({});
      return runCiScript(_script, ['screen', '--hierarchy', write(root, 'h.json', hierarchy)]);
    }

    test('tells the iPad window switcher (what the probe read when the welcome texts were "missing") from the app', () {
      final switcher = _tree(1032, 1376, [
        ('[0,0][1032,1376]', 'SBSwitcherWindow:Main'),
        ('[0,0][1032,1376]', 'AppSwitcherContentView'),
        ('[0,0][1032,1376]', 'Immuch360-Debug card:$_bundle:sceneID:$_bundle-default'),
        ..._status,
        ('[1012,1356][1052,1396]', 'Bottom Right Resize Immuch360-Debug resize-grabber'),
      ], root: '');
      expect(screen(switcher).output.trim(), 'switcher');

      final welcome = _tree(1032, 1376, [
        ('[36,751][407,805]', 'Your media. Any screen. Every perspective.'),
        ('[439,487][996,590]', 'Use without a server\nThe photos and videos of this device.'),
        ('[439,852][996,900]', 'Restore settings from a file'),
        ..._status,
      ]);
      expect(screen(welcome).output.trim(), 'app');

      // The iPhone on its native launch screen: the app's name and the status bar only
      final launch = _tree(402, 874, [
        ('[52,22][95,42]', '11:56\u202fAM'),
        ('[288,25][307,38]', 'No signal Cellular'),
        ('[339,26][366,39]', 'Not charging 100% battery power'),
      ]);
      expect(screen(launch).output.trim(), 'empty');

      // A system prompt that came after the flow that would have answered it (run 51161553943: the photo prompt on the
      // iPhone after "Use without a server", the notification prompt on the iPad): the job answers it
      final photos = _tree(402, 874, [
        ('[41,300][361,620]', 'Allow \u201cImmuch360-Debug\u201d to access your photo library?'),
        ('[57,494][345,542]', 'Select Photos'),
        ('[57,550][345,598]', 'Allow Full Access'),
        ('[57,606][345,654]', 'Don\u2019t Allow'),
      ], root: ' ');
      expect(screen(photos).output.trim(), 'prompt');
      final notifications = _tree(1032, 1376, [
        ('[300,500][732,700]', '\u201cImmuch360-Debug\u201d Would Like to Send You Notifications'),
        ('[320,640][500,690]', 'Don\u2019t Allow'),
        ('[530,640][710,690]', 'Allow'),
        ..._status,
      ], root: ' ');
      expect(screen(notifications).output.trim(), 'prompt');
      final answer = File(p.join(repositoryRoot, '.github', 'ios-first-launch', 'flows', 'answer-prompts.yaml'));
      expect(answer.readAsStringSync(), contains('Allow Full Access'));
    });

    test('the tile under the first day header from the hierarchy, or where the photo is on the screenshot', () {
      final root = tree({});
      final timeline = _tree(1032, 1376, [
        ('[0,88][1032,224]', 'December\nMon, Dec 21, 2026'),
        ('[0,1276][258,1356]', 'Photos\nTab 1 of 4'),
        ..._status,
      ]);
      final hierarchy = write(root, 'timeline.json', timeline);
      final byHeader = runCiScript(_script, ['tile', '--hierarchy', hierarchy]);
      expect(byHeader.exitCode, 0, reason: '$byHeader');
      expect(byHeader.output.trim(), '40,264');

      // A screenshot at half the scale of the points: the photo from 100 to 200 pixels across and 300 to 400 down, read
      // in cells of 8 pixels (from 104 to 200 and 304 to 400 whole), so its middle at 152,352 pixels, 304,704 points
      final shot = p.join(root.path, 'shot.bmp');
      File(shot).writeAsBytesSync(_bmp(516, 688, magenta: [(100, 300, 200, 400)]));
      final byColour = runCiScript(_script, ['tile', '--hierarchy', hierarchy, '--screenshot', shot]);
      expect(byColour.exitCode, 0, reason: '$byColour');
      expect(byColour.output.trim(), '304,704');

      final nothing = runCiScript(_script, [
        'tile',
        '--hierarchy',
        write(root, 'empty.json', _tree(402, 874, _status)),
      ]);
      expect(nothing.exitCode, 1, reason: '$nothing');
    });

    test('the viewer shows the generated photo when its colour fills the middle of the screen', () {
      final root = tree({});
      final shown = p.join(root.path, 'viewer.bmp');
      File(shown).writeAsBytesSync(_bmp(300, 600, magenta: [(0, 200, 300, 420)]));
      final run = runCiScript(_script, ['photo', '--screenshot', shown]);
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('100 % of the middle is the photo: shown'));

      final blank = p.join(root.path, 'blank.bmp');
      File(blank).writeAsBytesSync(_bmp(300, 600));
      final none = runCiScript(_script, ['photo', '--screenshot', blank]);
      expect(none.exitCode, 1, reason: '$none');
      expect(none.output, contains('0 % of the middle is the photo: not shown'));
    });
  }, skip: skipCiScripts);

  group('first_launch.py reports and verdict', () {
    final appCrash = _ips(
      {'app_name': 'Immuch360-Debug', 'name': 'Runner', 'bundleID': _bundle, 'bug_type': '309'},
      {
        'exception': {'type': 'EXC_BAD_ACCESS', 'signal': 'SIGSEGV'},
      },
    );
    final jetsam = _ips(
      {'bug_type': '298', 'name': 'JetsamEvent'},
      {
        'processes': [
          {'name': 'Runner', 'coalition': _bundle, 'reason': 'per-process-limit'},
        ],
      },
    );
    final daemon = _ips({'app_name': 'intelligencetasksd', 'name': 'intelligencetasksd', 'bug_type': '309'}, {});
    // The report iOS writes when the job itself stops the app (simctl terminate or shutdown) and the app takes too long
    // to quit: run 51132726370 of release-61-ios-b, at the end of the iPad's demo phase
    final stopped = _ips(
      {'app_name': 'Immuch360-Debug', 'name': 'Immuch360-Debug', 'bundleID': _bundle, 'bug_type': '309'},
      {
        'exception': {'type': 'EXC_CRASH', 'signal': 'SIGKILL'},
        'termination': {'namespace': 'LIBXPC', 'indicator': 'XPC_EXIT_REASON_SIGTERM_TIMEOUT'},
      },
    );

    ScriptRun reports(Map<String, String> files) {
      final root = tree({for (final entry in files.entries) 'reports/${entry.key}': entry.value});
      return runCiScript(_script, [
        'reports',
        '--dir',
        p.join(root.path, 'reports'),
        '--bundle',
        _bundle,
        '--executable',
        'Runner',
      ]);
    }

    test('the reports of the app are told from those of the services of a new simulator', () {
      final run = reports({
        'Runner-2026-12-21-120000.ips': appCrash,
        'JetsamEvent-2026-12-21-120100.ips': jetsam,
        'intelligencetasksd-2026-12-21-120200.ips': daemon,
      });
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('crash: Runner-2026-12-21-120000.ips: EXC_BAD_ACCESS (SIGSEGV)'));
      expect(run.output, contains('killed: JetsamEvent-2026-12-21-120100.ips'));
      expect(run.output, contains('other: intelligencetasksd-2026-12-21-120200.ips'));

      final halted = reports({'Immuch360-Debug-2026-12-22-200848.ips': stopped});
      expect(halted.exitCode, 0, reason: '$halted');
      expect(halted.output, contains('stopped: Immuch360-Debug-2026-12-22-200848.ips'));

      final none = reports({'intelligencetasksd-2026-12-21-120200.ips': daemon});
      expect(none.exitCode, 0, reason: '$none');
    });

    /// A run's results: idle on both devices from [start], then the path; [idleOk] false makes the iPad's second idle
    /// launch fail, [pathOk] false a step of the iPhone's path; [ipadIdle] false leaves the iPad without idle launches
    Map<String, Object?> results(double start, {bool idleOk = true, bool pathOk = true, bool ipadIdle = true}) {
      Map<String, Object?> phase(String name, String family, double from, List<Map<String, Object?>> steps) => {
        'phase': name,
        'family': family,
        'start': from,
        'end': from + 100,
        'ok': steps.every((step) => step['ok'] == true),
        'bundle': _bundle,
        'executable': 'Runner',
        'steps': steps,
      };
      Map<String, Object?> launch(int number, bool ok) => {
        'step': 'idle launch $number',
        'ok': ok,
        'alive': ok,
        'watched': 150.2,
        'note': ok
            ? 'pid 123 running at each of 30 checks, 5 s apart, watched 150.2 s'
            : 'NOT RUNNING 20 s after the launch',
      };
      final install = {'step': 'fresh install', 'ok': true, 'alive': null, 'note': ''};
      return {
        'started': start,
        'devices': {
          'iphone': {'device': 'iPhone 17 Pro', 'runtime': 'iOS 27.2', 'build': '24B8117'},
          'ipad': {'device': 'iPad Pro 13-inch (M5)', 'runtime': 'iOS 27.2', 'build': '24B8117'},
        },
        'phases': [
          phase('idle', 'iphone', start, [install, launch(1, true), launch(2, true)]),
          if (ipadIdle) phase('idle', 'ipad', start + 200, [install, launch(1, true), launch(2, idleOk)]),
          phase('path', 'iphone', start + 400, [
            install,
            {'step': 'first launch, notification prompt, welcome page', 'ok': pathOk, 'alive': true, 'note': ''},
          ]),
          phase('path', 'ipad', start + 600, [install]),
        ],
      };
    }

    ScriptRun verdict(Map<String, Object?> results, {Map<String, double> reports = const {}}) {
      final root = tree({'out/results.json': jsonEncode(results), 'reports/.keep': ''});
      for (final entry in reports.entries) {
        final file = File(p.join(root.path, 'reports', entry.key))
          ..writeAsStringSync(entry.key.startsWith('Runner') ? appCrash : daemon);
        file.setLastModifiedSync(DateTime.fromMillisecondsSinceEpoch((entry.value * 1000).round()));
      }
      final run = runCiScript(
        _script,
        ['verdict', '--out', p.join(root.path, 'out'), '--reports', p.join(root.path, 'reports')],
        // The job summary of the workflow that runs the tests stays out of it
        environment: {'GITHUB_STEP_SUMMARY': ''},
      );
      final kit = File(p.join(root.path, 'out', 'first-launch.json'));
      return ScriptRun(
        run.exitCode,
        '${run.output}\nfirst-launch.json: ${kit.existsSync() ? kit.readAsStringSync() : ''}',
      );
    }

    test('green when both idle launches ran on both devices and only the services of the simulators left reports', () {
      final start = DateTime.now().millisecondsSinceEpoch / 1000 - 5000;
      final run = verdict(results(start), reports: {'logd-2026-12-21.ips': start + 50});
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('it cannot clear the release build on a real iPhone or iPad'));
      expect(run.output, contains('of the app: 0 crash, 0 killed by the system'));
      expect(run.output, contains('| idle | iPad Pro 13-inch (M5) | iOS 27.2 (24B8117) | idle launch 2 | ok |'));
      final kit = jsonDecode(run.output.substring(run.output.indexOf('first-launch.json: ') + 19)) as Map;
      expect(kit['idle_ok'], isTrue);
      expect(
        (kit['idle'] as List).map((entry) => '${(entry as Map)['device']} ${entry['launch']} ${entry['watched']}'),
        [
          'iPhone 17 Pro idle launch 1 150.2',
          'iPhone 17 Pro idle launch 2 150.2',
          'iPad Pro 13-inch (M5) idle launch 1 150.2',
          'iPad Pro 13-inch (M5) idle launch 2 150.2',
        ],
      );
    });

    test('fails on a crash report of the app during the idle launches, on a failed launch, or without them', () {
      final start = DateTime.now().millisecondsSinceEpoch / 1000 - 5000;
      final crash = verdict(results(start), reports: {'Runner-2026-12-21-1.ips': start + 250});
      expect(crash.exitCode, 1, reason: '$crash');
      expect(crash.output, contains('- crash: Runner-2026-12-21-1.ips (idle ipad) FAILS THE JOB: EXC_BAD_ACCESS'));

      final launch = verdict(results(start, idleOk: false));
      expect(launch.exitCode, 1, reason: '$launch');
      expect(launch.output, contains('NOT RUNNING 20 s after the launch'));

      final missing = verdict(results(start, ipadIdle: false));
      expect(missing.exitCode, 1, reason: '$missing');
      expect(missing.output, contains('| idle | iPad Pro 13-inch (M5) | | (the two launches not run) | FAILED |'));
    });

    test('a failed step or a crash of the app in the path is reported and does not fail the job', () {
      final start = DateTime.now().millisecondsSinceEpoch / 1000 - 5000;
      final run = verdict(results(start, pathOk: false), reports: {'Runner-2026-12-21-2.ips': start + 450});
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('- crash: Runner-2026-12-21-2.ips (path iphone) (the path: reported only)'));
      expect(run.output, contains('::warning::a crash report of the app in the path (path iphone)'));
      expect(
        run.output,
        contains('- the path on iPhone 17 Pro: NOT passed (1 of 2 steps; reported only, never blocking)'),
      );
    });
  }, skip: skipCiScripts);

  group('this repository', () {
    final workflow = File(p.join(repositoryRoot, '.github', 'workflows', 'immuch360-ios-check.yml'));
    // Read with LF line endings: the Windows checkout gives these files CRLF, and the checks below end lines in \n

    // The tags and branches of the release kit (release 61: release-61-candidate, v3.4.10-61, ios-v3.4.10-61b), by
    // hand, and no other push: a branch outside release-* starts nothing
    test('the iOS check runs on release branches, on the release kit tags and by hand', () {
      final text = workflow.readAsStringSync().replaceAll('\r\n', '\n');
      final on = text.substring(text.indexOf('\non:\n'), text.indexOf('\npermissions:'));
      expect(on, contains("    branches: ['release-*']\n"));
      expect(on, contains("    tags: ['v[0-9]*.[0-9]*.[0-9]*-*', 'ios-v[0-9]*']\n"));
      expect(on, contains('  workflow_dispatch:\n'));
      expect(on, contains("      - '.github/ios-first-launch/**'\n"));
      expect(on, contains("      - '.github/desktop/keep_ios_symbols.py'\n"));
      expect(on, isNot(contains('pull_request')));
    });

    test('the first launch job: the light off, the idle launches blocking, the path reported only, its limit said', () {
      final text = workflow.readAsStringSync().replaceAll('\r\n', '\n');
      expect(text, contains('  first-launch:\n'));
      expect(text, contains('(debug build, not a release build on a device)'));
      expect(text, contains('ITS LIMIT: it runs a DEBUG build in a SIMULATOR, so it cannot clear the'));
      final job = text.substring(text.indexOf('  first-launch:\n'));
      final head = job.substring(0, job.indexOf('    steps:'));
      // Queued after the other jobs, and run whatever their result: a job left in the queue behind the release build
      // was cancelled unstarted twice on 22 December 2026 ("not acquired by Runner of type hosted")
      expect(head, contains('    needs: [swift-tests, ios]\n'));
      expect(head, contains(r'    if: ${{ !cancelled() }}'));
      expect(head, contains("      MAESTRO_DRIVER_STARTUP_TIMEOUT: '"));
      String stepOf(String name) {
        final at = job.indexOf('      - name: $name');
        expect(at, greaterThanOrEqualTo(0), reason: name);
        final rest = job.substring(at + 8);
        final end = rest.indexOf('\n      - ');
        return end < 0 ? rest : rest.substring(0, end);
      }

      expect(stepOf('The light transfer off, as in the App Store build'), contains('light_steps.sh prepare off'));
      expect(
        stepOf('iOS simulator build (debug, the light transfer off)'),
        contains(r'flutter build ios --simulator --debug $LIGHT_LINK_DEFINE'),
      );
      final idle = stepOf('Idle first and second launch on a new iPhone and a new iPad (blocking)');
      expect(idle, contains('.github/ios-first-launch/first_launch.py idle '));
      expect(idle, isNot(contains('continue-on-error')));
      final path = stepOf('The first screens with Maestro (reported, never fails the job)');
      expect(path, contains('continue-on-error: true'));
      expect(path, contains('.github/ios-first-launch/first_launch.py path '));
      expect(stepOf('Verdict (the idle launches block, the path is reported)'), contains('first_launch.py verdict '));
      expect(stepOf('Simulators deleted'), contains('first_launch.py cleanup '));
      expect(text, isNot(contains('demo.immich.app')));
    });

    // The Files picker runs outside the app: its buttons are not in Maestro's tree of the app (iOS 27 shows a close
    // button, no "Cancel"), and the swipe that closed the iPhone's sheet missed the iPad's (run 51203550105)
    test('the restore flow sees the picker open by the page it covers, and leaves its closing to a relaunch', () {
      final flow = File(
        p.join(repositoryRoot, '.github', 'ios-first-launch', 'flows', 'p2-restore.yaml'),
      ).readAsStringSync().replaceAll('\r\n', '\n');
      expect(flow, isNot(contains('"Cancel"')));
      expect(flow, contains('notVisible: "(?s).*Choose a file.*"'));
      expect(flow, isNot(contains('- swipe:')));
    });

    test('the off leg archives as the paid build does and keeps its symbols with the same command', () {
      final text = workflow.readAsStringSync().replaceAll('\r\n', '\n');
      final archive = text.substring(text.indexOf('      - name: Archive as the paid build archives, without signing'));
      expect(
        archive,
        startsWith(
          '      - name: Archive as the paid build archives, without signing\n'
          "        if: \${{ matrix.light == 'off' }}\n",
        ),
      );
      for (final name in ['Symbols of the archive, as the paid build keeps them', 'The symbols read back']) {
        expect(text, contains("      - name: $name\n        if: \${{ matrix.light == 'off' }}\n"), reason: name);
      }
      expect(text, contains('-archivePath build/ios/xcarchive/'));
      // Under mise exec, as the build step before it: the build hook of the native code calls rustup, and the
      // runner's mise shim of rustup refused the hook's environment ("Config files ... are not trusted", run
      // 50808729057)
      expect(
        text,
        contains('mise exec -- xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -config Release'),
      );
      // Every binary of the archived app (frameworks and extensions too) read with dwarfdump against the dSYMs
      expect(text, contains(r'binaries-dsyms.txt'));
      // The two otool listings under names that differ by more than their case (macOS ignores case)
      expect(text, contains('runner-otool-L.txt'));
      expect(text, contains('runner-otool-load-commands.txt'));
      // The check of an IPA against the kept dSYMs, which the release kit runs on the paid build's IPA, run on real
      // binaries: the archived app
      expect(text, contains('keep_ios_symbols.py verify --dsyms mobile/build/ios/symbols/'));
      expect(
        text,
        contains(
          'keep_ios_symbols.py keep --archives mobile/build/ios/xcarchive \\\n            --out mobile/build/ios/symbols',
        ),
      );
      final run = runCiScript('check_workflow.py', ['--workflow', workflow.path]);
      expect(run.exitCode, 0, reason: '$run');
    });
  }, skip: skipCiScripts);
}
