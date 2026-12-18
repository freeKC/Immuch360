// .github/android-lab/first_test_watch.py, which runs each test file of the Android lab (run_lab.sh): a test file in
// which no test began a while after the install of the app is stopped with its children and ends with status 124, so
// the lab ends in minutes with its record rather than at the 60 minute limit of its job (Android lab 50356011390: the
// activity made again 0.5 s after the engine attached, no test ever began). Here with fake test runs in Python.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'ci_scripts.dart';

final _script = p.join('..', 'android-lab', 'first_test_watch.py');

const _install = 'Installing build/app/outputs/flutter-apk/app-phone-debug.apk...      2,310ms';

void main() {
  late Directory root;
  late String log;

  setUp(() {
    root = Directory.systemTemp.createTempSync('immuch360_lab_watch_');
    log = p.join(root.path, 'stress.txt');
  });
  tearDown(() => root.deleteSync(recursive: true));

  /// The watch with a limit of 2 s around a fake test run, the Python [code] given [argument] as sys.argv[1]
  Future<ScriptRun> watch(String code, {String argument = ''}) {
    final run = [...python!, '-c', 'import subprocess, sys, time\n$code', argument];
    return runCiScriptAsync(_script, ['--limit', '2', '--log', log, '--', ...run]);
  }

  group('first_test_watch', skip: Platform.isWindows ? 'the lab runs on Linux (process groups)' : skipCiScripts, () {
    test('no test begun after the install: stopped at the limit with its children, status 124', () async {
      final child = p.join(root.path, 'child.pid');
      final stopwatch = Stopwatch()..start();
      final run = await watch(
        "print('00:00 +0: loading /work/mobile/integration_test/ok_http_receiver_stress_test.dart', flush=True)\n"
        "print('$_install', flush=True)\n"
        "sleeper = subprocess.Popen(['sleep', '600'])\n"
        "open(sys.argv[1], 'w').write(str(sleeper.pid))\n"
        'time.sleep(600)\n',
        argument: child,
      );
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 30)));
      expect(run.exitCode, 124, reason: '$run');
      expect(run.output, contains(_install));
      expect(run.output, contains('::error::no test began 2 s after the install'));
      final written = File(log).readAsStringSync();
      expect(written, contains(_install));
      expect(written, contains('::error::no test began 2 s after the install'));
      // The children of the test run are stopped with it
      final pid = File(child).readAsStringSync();
      expect(Process.runSync('kill', ['-0', pid]).exitCode, isNot(0), reason: 'the child $pid still runs');
    });

    test('a test begun after the install: never stopped, the status of the run', () async {
      final run = await watch(
        "print('$_install', flush=True)\n"
        "print('00:00 +0: ok_http keeps its JNI references through collections of the isolate group', flush=True)\n"
        'time.sleep(4)\n'
        "print('00:04 +1: All tests passed!', flush=True)\n"
        'sys.exit(3)\n',
      );
      expect(run.exitCode, 3, reason: '$run');
      expect(run.output, contains('00:04 +1: All tests passed!'));
      expect(run.output, isNot(contains('no test began')));
    });

    test('the build before the install has no limit', () async {
      final run = await watch(
        "print('00:00 +0: loading /work/mobile/integration_test/lab_rate_app_test.dart', flush=True)\n"
        'time.sleep(4)\n'
        "print('$_install', flush=True)\n"
        "print('00:00 +0: (setUpAll)', flush=True)\n",
      );
      expect(run.exitCode, 0, reason: '$run');
      expect(File(log).readAsStringSync(), contains('00:00 +0: (setUpAll)'));
    });
  });
}
