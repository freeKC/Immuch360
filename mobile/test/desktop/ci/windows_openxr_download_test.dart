// The download of the OpenXR loader of the headset view in the Windows build of media_kit_video
// (windows/download_checked.cmake of media_kit_360, from the branch lot-ci-steady-2 of 18 December 2026): a failed
// attempt, a refusal of the server or an archive with another SHA-256, is tried again after a pause and checked again,
// so that one network cut does not stop the Windows build (Desktop run 50371779099: "Could not connect to server"),
// and only an archive with the right SHA-256 is left where the build takes it. Run through `cmake -P` against a server
// of the test, on any computer with a CMake; skipped while the pinned media_kit_video has no such file.

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../test_utils/package_root.dart';

// The video package comes from media_kit_360 by git tag: its folder in the pub cache
final String _function = p.join(packageRoot('media_kit_video'), 'windows', 'download_checked.cmake');

bool _hasCmake() {
  try {
    return Process.runSync('cmake', ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

final Object _skip = !File(_function).existsSync()
    ? 'no $_function: the pinned media_kit_video does not have it yet'
    : !_hasCmake()
    ? 'needs cmake'
    : false;

const _archive = 'the OpenXR.Loader package';

void main() {
  late Directory root;
  late File script;
  late HttpServer server;
  // The statuses of the next answers of the server, then the archive
  late List<int> refusals;
  late int asked;

  String path(String name) => p.join(root.path, name).replaceAll(r'\', '/');
  final sha = sha256.convert(_archive.codeUnits).toString();

  setUp(() async {
    root = Directory.systemTemp.createTempSync('download_checked_test');
    script = File(path('run.cmake'))
      ..writeAsStringSync(
        'include("${_function.replaceAll(r'\', '/')}")\n'
        'media_kit_video_download("\${URL}" "\${SHA}" "\${OUT}")\n',
      );
    refusals = [];
    asked = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      asked++;
      final response = request.response;
      if (refusals.isNotEmpty) {
        response
          ..statusCode = refusals.removeAt(0)
          ..write('<html>refused</html>');
      } else {
        response.write(_archive);
      }
      await response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    root.deleteSync(recursive: true);
  });

  /// cmake -P on the function, not blocking the server of the test
  Future<ProcessResult> run(String expected, {int attempts = 4, int pause = 0}) => Process.run('cmake', [
    '-DURL=http://127.0.0.1:${server.port}/OpenXR.Loader.1.1.65.nupkg',
    '-DSHA=$expected',
    '-DOUT=${path('OpenXR.Loader.nupkg')}',
    '-DIMMUCH360_DOWNLOAD_ATTEMPTS=$attempts',
    '-DIMMUCH360_DOWNLOAD_PAUSE=$pause',
    '-P',
    script.path,
  ]);

  /// What CMake printed, its lines joined: it wraps the text of a warning
  String output(ProcessResult result) => '${result.stdout}${result.stderr}'.replaceAll(RegExp(r'\s+'), ' ');

  test('refused once (503): downloaded at the second attempt, checked', () async {
    refusals = [503];
    final result = await run(sha);
    expect(result.exitCode, 0, reason: output(result));
    expect(output(result), contains('attempt 1 of 4 to download'));
    expect(output(result), contains('(attempt 2 of 4)'));
    expect(File(path('OpenXR.Loader.nupkg')).readAsStringSync(), _archive);
    expect(File(path('OpenXR.Loader.nupkg.part')).existsSync(), isFalse);
  }, skip: _skip);

  test('an archive with another SHA-256 is tried again, never left as the archive', () async {
    final result = await run('0' * 64, attempts: 2);
    expect(result.exitCode, isNot(0));
    expect(output(result), contains('SHA-256 $sha of ${_archive.length} bytes, ${'0' * 64} expected'));
    expect(output(result), contains('could not be downloaded with its SHA-256 in 2 attempts'));
    expect(asked, 2);
    expect(File(path('OpenXR.Loader.nupkg')).existsSync(), isFalse);
    expect(File(path('OpenXR.Loader.nupkg.part')).existsSync(), isFalse);
  }, skip: _skip);

  test('refused at every attempt: the configure stops with each attempt, the pause doubling', () async {
    refusals = [503, 502, 503];
    final watch = Stopwatch()..start();
    final result = await run(sha, attempts: 3, pause: 1);
    expect(result.exitCode, isNot(0));
    expect(output(result), contains('trying again in 1 seconds'));
    expect(output(result), contains('trying again in 2 seconds'));
    expect(watch.elapsed, greaterThanOrEqualTo(const Duration(seconds: 3)));
    for (final attempt in [1, 2, 3]) {
      expect(output(result), contains('attempt $attempt: download error'));
    }
    expect(File(path('OpenXR.Loader.nupkg')).existsSync(), isFalse);
  }, skip: _skip);

  test('an archive already there with its SHA-256 is kept, nothing downloaded', () async {
    File(path('OpenXR.Loader.nupkg')).writeAsStringSync(_archive);
    final result = await run(sha.toUpperCase(), attempts: 1);
    expect(result.exitCode, 0, reason: output(result));
    expect(asked, 0);
  }, skip: _skip);
}
