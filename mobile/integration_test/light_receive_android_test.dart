// Receive by light on Android, on an emulator only (lot VQ3-ANDROID-RX; never on a device of the owner), in a debug
// build of the phone flavour with the light transfer on (light_link: true under hooks: of pubspec.yaml). The receive
// session of the page with VORQALUX's library, the landing through LightLandingApi (MediaStore), and in place of the
// camera the test frame source of the debug build: PGM states replayed through LightFrameSink, the camera's own path
// to RxNative.nativeSubmitFrame, each state held over two frames 50 ms apart, a refused frame lost and counted (the
// feeding of states-not-rebuilt.md of lot VQ2). Then the emulator's own back camera: it opens, its preview texture
// shows, its frames reach the library's counters (wiring only: the emulated scene carries no signal).
//
// The cases come from the host, as for integration_test/light_link_android_test.dart: <case>.bin and the states of
// <case>/ written by VORQALUX's send_states at the pin, served on the host's loopback, which the emulator reaches at
// 10.0.2.2. A case's file is offered as <case>.bin: a JPEG lands as <case>.jpg, anything else under its name.
//
//   python3 -m http.server 8971 --bind 127.0.0.1 --directory <folder of the cases>
//   flutter test integration_test/light_receive_android_test.dart -d <emulator> --flavor phone \
//     --dart-define=IMMUCH360_LIGHT_LINK=true --dart-define=IMMUCH360_LIGHT_LINK_CASES=f20k,jpeg1m \
//     --dart-define=IMMUCH360_LIGHT_LINK_STATES=http://10.0.2.2:8971 --dart-define=LIGHT_RECEIVE_CAMERA=true
//
// What happens goes to the standard output on lines that begin with LIGHT_RECEIVE (the host takes a screenshot of the
// preview on LIGHT_RECEIVE PREVIEW). Without the cases the replay tests are skipped; without LIGHT_RECEIVE_CAMERA the
// camera test is.

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_session.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const _cases = String.fromEnvironment('IMMUCH360_LIGHT_LINK_CASES');
const _states = String.fromEnvironment('IMMUCH360_LIGHT_LINK_STATES');
const _camera = bool.fromEnvironment('LIGHT_RECEIVE_CAMERA');

void _say(String line) {
  // ignore: avoid_print
  print('LIGHT_RECEIVE $line');
}

/// [path] of the host into [to]; false when the host has no such file
Future<bool> _fetch(HttpClient client, String path, File to) async {
  final request = await client.getUrl(Uri.parse('$_states/$path'));
  final response = await request.close();
  if (response.statusCode != HttpStatus.ok) {
    await response.drain<void>();
    return false;
  }
  await to.parent.create(recursive: true);
  await response.pipe(to.openWrite());
  return true;
}

/// The case [name]: its file, the name it is offered under, its states
typedef ReceiveCase = ({File source, String offered, Directory states});

/// [name].bin, [name].name and the states of [name]/ from the host into [folder]
Future<ReceiveCase> fetchReceiveCase(HttpClient client, String name, Directory folder) async {
  final source = File(p.join(folder.path, '$name.bin'));
  expect(await _fetch(client, '$name.bin', source), isTrue, reason: '$_states/$name.bin');
  // send_states offers the file under the name it read it from
  final offered = '$name.bin';
  final states = Directory(p.join(folder.path, name))..createSync(recursive: true);
  var count = 0;
  while (await _fetch(
    client,
    '$name/state_${'$count'.padLeft(6, '0')}.pgm',
    File(p.join(states.path, 'state_${'$count'.padLeft(6, '0')}.pgm')),
  )) {
    count++;
  }
  expect(count, greaterThan(0), reason: 'no state under $_states/$name/');
  return (source: source, offered: offered, states: states);
}

/// The test frame source of the debug build in place of the camera: the states of [states] replayed lap after lap
/// through the camera's own path (LightFrameSink), each state over two frames 50 ms apart, one state in [dropEvery]
/// left out at another place each lap, until stopped
class ReplayCamera extends LightCameraApi {
  ReplayCamera(this.states, {this.dropEvery = 0, this.onLap});

  final Directory states;
  final int dropEvery;
  final void Function(int lap, LightLinkReplay? replay)? onLap;
  bool _stop = false;
  Future<void>? _laps;
  var laps = 0;

  @override
  Future<bool> hasCamera() async => true;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<LightCameraStart> start(int handle) async {
    _stop = false;
    _laps = () async {
      while (!_stop) {
        final replay = await LightLinkAndroid.submitStates(
          handle,
          states.path,
          dropEvery: dropEvery,
          dropOffset: laps,
          hold: 2,
          intervalMs: 50,
        );
        laps++;
        onLap?.call(laps, replay);
      }
    }();
    return LightCameraStart(
      status: LightCameraStatus.started,
      textureId: null,
      width: 1280,
      height: 720,
      fps: 20,
      previewWidth: 0,
      previewHeight: 0,
      sensorOrientation: 0,
      slow: false,
      manualExposure: true,
    );
  }

  @override
  Future<void> stop() async {
    _stop = true;
    await LightLinkAndroid.stopStates();
    await _laps;
  }

  @override
  Future<LightCameraStatus?> lost() async => null;

  @override
  Future<int> thermalStatus() async => -1;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final skip = !Platform.isAndroid || _cases.isEmpty || _states.isEmpty
      ? 'Android with IMMUCH360_LIGHT_LINK_CASES and IMMUCH360_LIGHT_LINK_STATES only'
      : null;
  final cases = <String, ReceiveCase>{};
  late Directory work;

  setUpAll(() async {
    if (skip != null) {
      return;
    }
    expect(lightLinkStatus(), LightLinkStatus.available, reason: 'built with the light transfer on');
    work = Directory(p.join((await getApplicationSupportDirectory()).path, 'light_receive_test'))
      ..createSync(recursive: true);
    final client = HttpClient();
    try {
      for (final name in _cases.split(',').where((name) => name.isNotEmpty)) {
        cases[name] = await fetchReceiveCase(client, name, work);
        _say('CASE $name offered as ${cases[name]!.offered}, ${cases[name]!.source.lengthSync()} bytes');
      }
    } finally {
      client.close();
    }
  });

  Future<void> until(bool Function() condition, String what, {Duration limit = const Duration(minutes: 4)}) async {
    final watch = Stopwatch()..start();
    while (!condition() && watch.elapsed < limit) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(condition(), isTrue, reason: 'waited ${watch.elapsed} for $what');
  }

  LightReceiveSession sessionOf(ReplayCamera camera, String store) => LightReceiveSession(
    store: const LibraryLightReceiveStore(),
    camera: camera,
    landing: PigeonLightLanding(),
    storeRoot: store,
    freeBytes: (_) async => null,
  );

  for (final name in _cases.split(',').where((name) => name.isNotEmpty)) {
    for (final dropEvery in [0, 10]) {
      test(
        '$name${dropEvery > 0 ? ', one state in $dropEvery dropped' : ''}: replayed as a camera, received, landed by '
        'its content, SHA-256 equal',
        () async {
          final run = cases[name]!;
          final store = p.join(work.path, 'store-$name-$dropEvery');
          final camera = ReplayCamera(
            run.states,
            dropEvery: dropEvery,
            onLap: (lap, replay) => _say('LAP $name drop $dropEvery lap $lap: $replay'),
          );
          final reception = sessionOf(camera, store);
          addTearDown(reception.close);
          final watch = Stopwatch()..start();
          await reception.start();
          expect(reception.phase, LightReceivePhase.searching);
          await until(() => reception.phase == LightReceivePhase.offer, 'the offer of $name');
          expect(reception.offer!.name, run.offered);
          expect(reception.offer!.size, run.source.lengthSync());
          await reception.receive();
          await until(
            () => reception.phase == LightReceivePhase.landed || reception.phase == LightReceivePhase.failed,
            'the end of $name',
          );
          expect(reception.phase, LightReceivePhase.landed, reason: '${reception.failure}');
          final landed = reception.landed!;
          final type = reception.landedType!;
          _say(
            'LANDED $name drop $dropEvery in ${watch.elapsed.inMilliseconds} ms, ${camera.laps} laps: ${landed.name} '
            '${type.mimeType} at ${landed.path}, asset ${landed.assetId}',
          );
          expect(landed.path, isNotNull);
          final bytes = File(landed.path!).readAsBytesSync();
          expect(
            sha256.convert(bytes),
            sha256.convert(run.source.readAsBytesSync()),
            reason: 'SHA-256 of ${landed.path}',
          );
          if (type.isMedia) {
            expect(landed.path, contains('/DCIM/Immuch360/'));
            expect(landed.assetId, isNotNull, reason: 'a row of the gallery');
          } else {
            expect(landed.path, contains('/Download/Immuch360/'));
            expect(landed.assetId, isNull);
          }
          final left = (await LightReceiver.sessions(store))! as Map;
          expect(left['sessions'], isEmpty, reason: 'the session is deleted once the file is out');
        },
        skip: skip,
        timeout: const Timeout(Duration(minutes: 10)),
      );
    }
  }

  test(
    'a reception stopped at half resumes: the offer says how far it went, the file comes whole',
    () async {
      final name = _cases.split(',').lastWhere((name) => name.isNotEmpty);
      final run = cases[name]!;
      final store = p.join(work.path, 'store-resume');
      final size = run.source.lengthSync();
      var reception = sessionOf(ReplayCamera(run.states), store);
      await reception.start();
      await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
      await reception.receive();
      // Half of the symbols the file needs (its checked bytes move by whole chunks)
      await until(() {
        final progress = reception.progress;
        return progress != null && progress.symbolsNeeded > 0 && progress.symbolsUseful * 2 >= progress.symbolsNeeded;
      }, 'half of the file');
      final half = reception.progress!;
      await reception.close();
      _say(
        'RESUME stopped at ${half.symbolsUseful} of ${half.symbolsNeeded} symbols, ${half.verifiedBytes} of $size bytes '
        'checked, complete ${half.complete}',
      );

      reception = sessionOf(ReplayCamera(run.states), store);
      addTearDown(reception.close);
      await reception.start();
      await until(() => reception.phase == LightReceivePhase.offer, 'the offer again');
      expect(reception.offer!.resumable, isTrue);
      expect(reception.offer!.resumedBytes, greaterThanOrEqualTo(half.verifiedBytes));
      _say('RESUME offered again at ${reception.offer!.resumedBytes} of $size bytes');
      await reception.receive();
      await until(() => reception.phase == LightReceivePhase.landed, 'the landing');
      final bytes = File(reception.landed!.path!).readAsBytesSync();
      expect(sha256.convert(bytes), sha256.convert(run.source.readAsBytesSync()));
      _say('RESUME LANDED ${reception.landed!.name} at ${reception.landed!.path}');
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 10)),
  );

  testWidgets(
    'the back camera of the emulator opens, its preview texture shows, its frames reach the library',
    (tester) async {
      final camera = LightCameraApi();
      expect(await camera.hasCamera(), isTrue);
      // The host grants the camera (pm grant): no system dialog to tap in a test
      final watch = Stopwatch()..start();
      while (!await camera.hasPermission() && watch.elapsed < const Duration(seconds: 90)) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
      }
      expect(await camera.hasPermission(), isTrue, reason: 'adb shell pm grant <package> android.permission.CAMERA');
      // The emulator's camera gives 1280 x 720 at most: wiring only, the floor of 1920 x 1080 lowered for this test
      await LightLinkAndroid.allowSmallCamera();
      final store = p.join((await getApplicationSupportDirectory()).path, 'light_receive_camera');
      final receiver = await LightReceiver.open(storeRoot: store);
      try {
        final started = await camera.start(receiver.handle);
        _say(
          'CAMERA ${started.status.name} ${started.width}x${started.height} at ${started.fps} fps, preview '
          '${started.previewWidth}x${started.previewHeight}, texture ${started.textureId}, sensor '
          '${started.sensorOrientation}, slow ${started.slow}, manual exposure ${started.manualExposure}',
        );
        expect(started.status, LightCameraStatus.started);
        expect(started.textureId, isNotNull);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              backgroundColor: Colors.black,
              body: Center(
                child: AspectRatio(
                  aspectRatio: started.previewWidth / started.previewHeight,
                  child: Texture(textureId: started.textureId!),
                ),
              ),
            ),
          ),
        );
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        _say('PREVIEW');
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final counts = await camera.counts();
        final progress = receiver.progress();
        _say(
          'COUNTS frames ${counts.frames}, accepted ${counts.accepted}, queue full ${counts.queueFull}, refused '
          '${counts.refused}; library: submitted ${progress.framesSubmitted}, accepted ${progress.framesAccepted}, '
          'processed ${progress.framesProcessed}; thermal ${await camera.thermalStatus()}',
        );
        expect(counts.frames, greaterThan(0));
        expect(counts.accepted, greaterThan(0));
        expect(progress.framesSubmitted, greaterThan(0), reason: 'the frames reach the receiver Dart opened');
        // The texture goes with the camera: off the screen first
        await tester.pumpWidget(const SizedBox());
        await camera.stop();
        final after = (await camera.counts()).frames;
        await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
        expect((await camera.counts()).frames, after, reason: 'no frame after stop');
      } finally {
        await receiver.destroy();
      }
      binding.reportData = {'camera': true};
    },
    skip: !Platform.isAndroid || !_camera,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
