// .github/desktop/ai/video3d_ci_clip.py, the check of the 3D videos with the real FFmpeg program in the desktop
// workflow: every program it starts has a time limit, so an ffmpeg that never ends stops the check at once with its
// command line, instead of the job's own limit (Desktop run 50355991029, the Intel Mac runner: 61 minutes of silence
// after the test had passed); the drift check says which segment it makes. Here with fake ffmpeg and ffprobe programs.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'ci_scripts.dart';

final _script = p.join('ai', 'video3d_ci_clip.py');

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('immuch360_clip_'));
  tearDown(() => root.deleteSync(recursive: true));

  /// A program [name] of a fake FFmpeg folder, a shell script; gives its path
  String fake(String name, String script) {
    final file = File(p.join(root.path, 'bin', name))
      ..createSync(recursive: true)
      ..writeAsStringSync('#!/bin/sh\n$script\n');
    Process.runSync('chmod', ['755', file.path]);
    return file.path;
  }

  group('drift', skip: Platform.isWindows ? 'the fake programs are shell scripts' : skipCiScripts, () {
    test('an ffmpeg that never ends is stopped at the limit: the check fails at once with its command', () async {
      final ffmpeg = fake('ffmpeg', 'echo "Svt[info]: SVT [version]: SVT-AV1 Encoder Lib v3.1.2" >&2; exec sleep 600');
      final watch = Stopwatch()..start();
      final run = await runCiScriptAsync(
        _script,
        ['drift', ffmpeg, p.join(root.path, 'drift')],
        environment: {'IMMUCH360_CLIP_TIMEOUT': '2'},
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 30)));
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('drift: segment 1 of 12'));
      expect(run.output, isNot(contains('drift: segment 2 of 12')));
      expect(run.output, contains('::error::ffmpeg did not end within 2 s and was stopped: $ffmpeg -nostdin'));
      expect(run.output, contains('what it said last: Svt[info]: SVT [version]: SVT-AV1 Encoder Lib v3.1.2'));
    });

    test('every segment is said as it is made, then the joined files are measured', () async {
      // Each segment and each joined file written where the command says; the last frame at 12 x 899 - 1 frames
      final ffmpeg = fake('ffmpeg', r'for last; do :; done; : > "$last"');
      fake('ffprobe', 'echo 359.926233');
      final run = await runCiScriptAsync(
        _script,
        ['drift', ffmpeg, p.join(root.path, 'drift')],
        environment: {'IMMUCH360_CLIP_TIMEOUT': '20'},
      );
      expect(run.exitCode, 0, reason: '$run');
      for (var segment = 1; segment <= 12; segment++) {
        expect(run.output, contains('drift: segment $segment of 12\n'));
      }
      expect(run.output, contains('with the durations: last frame at 359.926233 s'));
    });
  });
}
