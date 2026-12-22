// .github/ios-first-launch/first_launch.py, the job "First launch" of the iOS check: the parts that need no simulator,
// on the shapes the probes of the rejection of App Store 3.4.10 met on 21 December 2026 (the newest iPhone told apart
// by the order of a listing, tap points at fixed percentages that fell between the tiles, the iPad's window switcher
// read for the app, crash reports of the system's services among those of a new simulator).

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

  group('first_launch.py prepare and the phases', () {
    // Shell scripts stand for xcrun, plutil, sips and Maestro: each call is written to calls.txt. xcrun lists the
    // runtimes of runtimes.json, names a new simulator UDID-<name>, and shows the app running to launchctl.
    const xcrun =
        '#!/bin/sh\n'
        'echo "\$@" >> "\$(dirname "\$0")/calls.txt"\n'
        'case "\$1 \$2" in\n'
        '  "simctl list") cat "\$(dirname "\$0")/runtimes.json" ;;\n'
        '  "simctl create") echo "UDID-\$3" ;;\n'
        '  "simctl spawn") [ "\$4" = launchctl ] && [ "\$FAKE_LAUNCHCTL" = none ] && exit 1\n'
        '    [ "\$4" = launchctl ] && echo "123 0 UIKitApplication:com.example.app[1a2b][rb-legacy]" ;;\n'
        'esac\n'
        'exit 0\n';
    const plutil = '#!/bin/sh\necho \'{"CFBundleIdentifier": "com.example.app", "CFBundleExecutable": "Runner"}\'\n';
    const sips =
        '#!/bin/sh\n'
        'echo "sips \$@" >> "\$(dirname "\$0")/calls.txt"\n'
        'while [ \$# -gt 0 ]; do [ "\$1" = --out ] && : > "\$2"; shift; done\n'
        'echo "pixelWidth: 8064"\n';
    // Maestro: the welcome page and a timeline with a day header for "hierarchy"; "test" fails as Maestro does when
    // its flow file is not where it looks (run 51079782021: "Flow path does not exist")
    const maestro =
        '#!/bin/sh\n'
        'echo "maestro \$@" >> "\$(dirname "\$0")/../../../bin/calls.txt"\n'
        'case " \$* " in\n'
        '  *" hierarchy "*) cat "\$(dirname "\$0")/tree.json" ;;\n'
        '  *" test "*) for last; do :; done\n'
        '    [ -f "\$last" ] || { echo "Flow path does not exist: \$PWD/\$last"; exit 1; } ;;\n'
        'esac\n';
    // A process of the app on the host, under its simulator's folder (ps -Ao args)
    const ps =
        '#!/bin/sh\n'
        'echo "/Users/runner/Library/Developer/CoreSimulator/Devices/A/data/Containers/Bundle/Application/1F/Runner.app/Runner"\n';

    /// A folder with the four scripts, [runtimes] as the listing, and the app's Info.plist
    Directory fakes(List<Map<String, Object?>> runtimes) {
      final root = tree({
        'bin/xcrun': xcrun,
        'bin/plutil': plutil,
        'bin/sips': sips,
        'home/.maestro/bin/maestro': maestro,
        'home/.maestro/bin/tree.json': jsonEncode(
          _tree(402, 874, [
            ('[16,338][386,441]', 'Use without a server\nThe photos and videos of this device.'),
            ('[0,88][402,224]', 'December\nMon, Dec 21, 2026'),
            ('[0,800][100,874]', 'Photos\nTab 1 of 4'),
          ]),
        ),
        'bin/ps': ps,
        'flows/demo-sign-in.yaml': 'appId: x\n',
        'flows/p5-open-photo.yaml': 'appId: x\n',
        'flows/p6-home.yaml': 'appId: x\n',
        'bin/runtimes.json': jsonEncode({'runtimes': runtimes}),
        'Runner.app/Info.plist': '',
      });
      for (final script in ['bin/xcrun', 'bin/plutil', 'bin/sips', 'bin/ps', 'home/.maestro/bin/maestro']) {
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
        'FIRST_LAUNCH_WAIT': '0.3',
        'FIRST_LAUNCH_SAMPLE': '0.1',
        'FIRST_LAUNCH_PAUSE_SCALE': '0',
        'GITHUB_STEP_SUMMARY': '',
      },
    );

    List<String> calls(Directory root) => File(p.join(root.path, 'bin', 'calls.txt')).readAsLinesSync();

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

    // The first run of the job on the runner (run 50808729057, 21 December 2026) stopped at its first write: the
    // output folder did not exist yet.
    test('writes into a new output folder, and stops before any simulator when the image has no iPhone or iPad', () {
      final root = fakes([]);
      final out = p.join(root.path, 'new', 'first-launch');
      final run = script(root, ['prepare', '--app', p.join(root.path, 'Runner.app'), '--out', out]);
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, isNot(contains('Traceback')));
      expect(run.output, contains('::error::no iphone on the runtimes of this image'));
      expect(File(p.join(out, 'simctl-runtimes.json')).existsSync(), isTrue);
      expect(calls(root), ['simctl list -j runtimes']);
    });

    // Run 51032681069 (22 December 2026) kept both simulators booted for an hour and lost its runner in the
    // reviewer's path ("The hosted runner lost communication with the server ... starves it for CPU/Memory"); the
    // probes of 21 December, one simulator at a time, kept theirs
    test('prepares the iPhone, then the iPad, never two simulators booted at once', () {
      final root = fakes(_runtimes());
      final out = p.join(root.path, 'out');
      final run = script(root, ['prepare', '--app', p.join(root.path, 'Runner.app'), '--out', out]);
      expect(run.exitCode, 0, reason: '$run');
      final lines = calls(root);
      oneAtATime(lines);
      const iphone = 'UDID-first-launch-iphone';
      const ipad = 'UDID-first-launch-ipad';
      expect(lines, containsAllInOrder(['simctl boot $iphone', 'simctl shutdown $iphone', 'simctl boot $ipad']));
      expect(lines, contains(startsWith('simctl addmedia $ipad ')));
      final results = jsonDecode(File(p.join(out, 'results.json')).readAsStringSync()) as Map<String, Object?>;
      expect((results['devices']! as List).map((d) => (d as Map)['udid']), [iphone, ipad]);
    });

    test('each phase boots one simulator, starts its log, and shuts it down before the next', () {
      final root = fakes(_runtimes());
      final out = p.join(root.path, 'out');
      writeFiles(Directory(out), {
        'results.json': jsonEncode({
          'started': 0,
          'phases': <Object>[],
          'devices': [
            {'family': 'iphone', 'udid': 'A', 'device': 'iPhone 17 Pro', 'runtime': 'iOS 27.2'},
            {'family': 'ipad', 'udid': 'B', 'device': 'iPad Pro 13-inch (M5)', 'runtime': 'iOS 27.2'},
          ],
        }),
      });
      final run = script(root, [
        'idle',
        '--app',
        p.join(root.path, 'Runner.app'),
        '--flows',
        p.join(root.path, 'flows'),
        '--out',
        out,
      ]);
      expect(run.exitCode, 0, reason: '$run');
      final lines = calls(root);
      oneAtATime(lines);
      expect(
        lines,
        containsAllInOrder([
          'simctl boot A',
          startsWith('simctl spawn A log stream'),
          'simctl install A ${p.join(root.path, 'Runner.app')}',
          'simctl launch A com.example.app',
          'simctl shutdown A',
          'simctl boot B',
          'simctl launch B com.example.app',
          'simctl shutdown B',
        ]),
      );
    });

    /// results.json of a prepared run with the iPhone A (and the iPad B when [both])
    void prepared(String out, {bool both = true}) => writeFiles(Directory(out), {
      'results.json': jsonEncode({
        'started': 0,
        'phases': <Object>[],
        'devices': [
          {'family': 'iphone', 'udid': 'A', 'device': 'iPhone 17 Pro', 'runtime': 'iOS 27.2'},
          if (both) {'family': 'ipad', 'udid': 'B', 'device': 'iPad Pro 13-inch (M5)', 'runtime': 'iOS 27.2'},
        ],
      }),
    });

    // The job runs from the repository's root with --flows .github/ios-first-launch/flows, and Maestro runs in its log
    // folder: the flows must be found from there (run 51079782021 failed every flow on "Flow path does not exist")
    test('finds the flows given by a relative path, whatever folder Maestro runs in', () {
      final root = fakes(_runtimes());
      final out = p.join(root.path, 'out');
      prepared(out, both: false);
      final flows = p.relative(p.join(root.path, 'flows'), from: Directory.current.path);
      final run = script(root, ['demo', '--app', p.join(root.path, 'Runner.app'), '--flows', flows, '--out', out]);
      expect(run.exitCode, 0, reason: '$run');
      final results = jsonDecode(File(p.join(out, 'results.json')).readAsStringSync()) as Map<String, Object?>;
      final steps = ((results['phases']! as List).single as Map)['steps'] as List;
      expect(steps.where((step) => (step as Map)['ok'] != true), isEmpty, reason: '$steps');
      expect(calls(root), contains(contains('demo-sign-in.yaml')));
    });

    // Run 51079782021: the iPad's first idle launch read "NOT RUNNING" while its screenshot shows the app on screen;
    // launchctl did not answer in time on the simulator just booted
    test('takes the app for running when its process is on the host, though launchctl does not answer', () {
      final root = fakes(_runtimes());
      final out = p.join(root.path, 'out');
      prepared(out, both: false);
      final run = script(
        root,
        ['idle', '--app', p.join(root.path, 'Runner.app'), '--flows', p.join(root.path, 'flows'), '--out', out],
        extra: {'FAKE_LAUNCHCTL': 'none'},
      );
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('idle launch 1: ok, app running True'));
    });
  }, skip: Platform.isWindows ? 'shell scripts stand for xcrun, plutil, sips, ps and Maestro' : skipCiScripts);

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
        'exception': {'type': 'EXC_BAD_ACCESS'},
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
    // to quit: run 51132726370, at the end of the iPad's demo phase
    final stopped = _ips(
      {'app_name': 'Immuch360-Debug', 'name': 'Immuch360-Debug', 'bundleID': _bundle, 'bug_type': '309'},
      {
        'exception': {'type': 'EXC_CRASH', 'signal': 'SIGKILL'},
        'termination': {'namespace': 'LIBXPC', 'indicator': 'XPC_EXIT_REASON_SIGTERM_TIMEOUT'},
      },
    );

    test('the reports of the app are told from those of the services of a new simulator', () {
      final root = tree({
        'reports/Runner-2026-12-21-120000.ips': appCrash,
        'reports/JetsamEvent-2026-12-21-120100.ips': jetsam,
        'reports/intelligencetasksd-2026-12-21-120200.ips': daemon,
      });
      final run = runCiScript(_script, [
        'reports',
        '--dir',
        p.join(root.path, 'reports'),
        '--bundle',
        _bundle,
        '--executable',
        'Runner',
      ]);
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('crash: Runner-2026-12-21-120000.ips'));
      expect(run.output, contains('killed: JetsamEvent-2026-12-21-120100.ips'));
      expect(run.output, contains('other: intelligencetasksd-2026-12-21-120200.ips'));

      final stop = tree({'reports/Immuch360-Debug-2026-12-22-200848.ips': stopped});
      final halted = runCiScript(_script, [
        'reports',
        '--dir',
        p.join(stop.path, 'reports'),
        '--bundle',
        _bundle,
        '--executable',
        'Runner',
      ]);
      expect(halted.exitCode, 0, reason: '$halted');
      expect(halted.output, contains('stopped: Immuch360-Debug-2026-12-22-200848.ips'));

      final quiet = tree({'reports/intelligencetasksd-2026-12-21-120200.ips': daemon});
      final none = runCiScript(_script, [
        'reports',
        '--dir',
        p.join(quiet.path, 'reports'),
        '--bundle',
        _bundle,
        '--executable',
        'Runner',
      ]);
      expect(none.exitCode, 0, reason: '$none');
    });

    /// A run's results: idle and path green on both devices from [start], demo after them; [pathOk] false makes a step
    /// of the iPad's path fail, [demoOk] false one of the demo
    Map<String, Object?> results(double start, {bool pathOk = true, bool demoOk = true}) {
      Map<String, Object?> phase(String name, String family, double from, bool ok) => {
        'phase': name,
        'family': family,
        'start': from,
        'end': from + 100,
        'ok': ok,
        'bundle': _bundle,
        'executable': 'Runner',
        'steps': [
          {'step': 'a step', 'ok': ok, 'alive': ok, 'note': ok ? 'fine' : 'NOT RUNNING 20 s after the launch'},
        ],
      };
      return {
        'started': start,
        'devices': [
          {'family': 'iphone', 'device': 'iPhone 17 Pro', 'runtime': 'iOS 27.2', 'udid': 'A'},
          {'family': 'ipad', 'device': 'iPad Pro 13-inch (M5)', 'runtime': 'iOS 27.2', 'udid': 'B'},
        ],
        'phases': [
          phase('idle', 'iphone', start, true),
          phase('idle', 'ipad', start + 200, true),
          phase('path', 'iphone', start + 400, true),
          phase('path', 'ipad', start + 600, pathOk),
          phase('demo', 'iphone', start + 800, demoOk),
          phase('demo', 'ipad', start + 1000, true),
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
      // The job summary of the workflow that runs the tests stays out of it
      return runCiScript(
        _script,
        ['verdict', '--out', p.join(root.path, 'out'), '--reports', p.join(root.path, 'reports')],
        environment: {'GITHUB_STEP_SUMMARY': ''},
      );
    }

    test('green when every step passed and only the services of the simulators left reports', () {
      final start = DateTime.now().millisecondsSinceEpoch / 1000 - 5000;
      final run = verdict(results(start), reports: {'logd-2026-12-21.ips': start + 450});
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('it cannot clear the release build on a real iPhone or iPad'));
      expect(run.output, contains('of the app: 0 crash, 0 killed by the system'));
    });

    test("fails on a crash report of the app during the reviewer's path, or on a failed step", () {
      final start = DateTime.now().millisecondsSinceEpoch / 1000 - 5000;
      final crash = verdict(results(start), reports: {'Runner-2026-12-21-1.ips': start + 450});
      expect(crash.exitCode, 1, reason: '$crash');
      expect(crash.output, contains('crash: Runner-2026-12-21-1.ips (path iphone) FAILS THE JOB'));

      final step = verdict(results(start, pathOk: false));
      expect(step.exitCode, 1, reason: '$step');
      expect(step.output, contains('NOT RUNNING 20 s after the launch'));
    });

    test('a crash or a failed step while signed in to demo.immich.app is reported and does not fail the job', () {
      final start = DateTime.now().millisecondsSinceEpoch / 1000 - 5000;
      final run = verdict(results(start, demoOk: false), reports: {'Runner-2026-12-21-2.ips': start + 850});
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('crash: Runner-2026-12-21-2.ips (demo iphone) (reported only)'));
    });
  }, skip: skipCiScripts);

  group('this repository', () {
    final workflow = File(p.join(repositoryRoot, '.github', 'workflows', 'immuch360-ios-check.yml'));

    test('the iOS check runs the first launch job on release branches, and says its limit', () {
      final text = workflow.readAsStringSync();
      expect(text, contains("branches: ['release-*']"));
      expect(text, contains('  first-launch:\n'));
      expect(text, contains('(debug build, not a release build on a device)'));
      expect(text, contains('it cannot clear the release build on a real iPhone or iPad'));
      expect(text, contains("- '.github/ios-first-launch/**'"));
      for (final phase in ['prepare', 'idle', 'path', 'demo', 'verdict', 'cleanup']) {
        expect(text, contains('.github/ios-first-launch/first_launch.py $phase '), reason: phase);
      }
      // Queued after the release build, not beside it: the macOS jobs of this repository run about one at a time, and
      // a job left in the queue behind the build was cancelled unstarted twice on 22 December 2026 ("The job was not
      // acquired by Runner of type hosted even after multiple attempts", runs 51032681069 and 51068244720); it still
      // runs when the build failed
      final job = text.substring(text.indexOf('  first-launch:\n'));
      final head = job.substring(0, job.indexOf('    steps:'));
      expect(head, contains('    needs: [swift-tests, ios]\n'));
      expect(head, contains(r"    if: ${{ !cancelled() }}"));
      // Maestro's driver given time to start on a simulator just booted (run 51079782021: "iOS driver not ready in
      // time, consider increasing timeout by configuring MAESTRO_DRIVER_STARTUP_TIMEOUT")
      expect(head, contains("      MAESTRO_DRIVER_STARTUP_TIMEOUT: '"));
      final demo = text.substring(text.indexOf('Sign in to demo.immich.app'));
      expect(demo.substring(0, demo.indexOf('run:')), contains('continue-on-error: true'));
    });

    // The Files picker runs outside the app: its buttons are not in Maestro's tree of the app (iOS 27 shows a close
    // button, no "Cancel": run 51132726370 waited for "Cancel" in vain while the picker was on screen)
    test('the restore flow checks the picker by the page it covers and closes it with a swipe', () {
      final flow = File(
        p.join(repositoryRoot, '.github', 'ios-first-launch', 'flows', 'p2-restore.yaml'),
      ).readAsStringSync();
      expect(flow, isNot(contains('"Cancel"')));
      expect(flow, contains('notVisible: "(?s).*Choose a file.*"'));
      expect(flow, contains('- swipe:'));
    });

    test('the iOS check archives as the paid build does and keeps its symbols with the same command', () {
      final text = workflow.readAsStringSync();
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
      // The check of an IPA against the kept dSYMs (ios_build61b.py symbols) run on real binaries: the archived app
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
