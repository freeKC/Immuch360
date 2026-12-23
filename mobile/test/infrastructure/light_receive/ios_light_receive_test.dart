// Receive by light on iPhone and iPad (lot VQ5-IOS-RX): the camera gets the address of vqrx_submit_frame before each
// start (Swift hands its frames there and never links the library), the rest of LightCameraApi goes to LightCapture as
// it is; a file kept in the app and saved to Files is deleted from the app, cancelled or shared it stays; a free space
// iOS does not give is unknown, not zero.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/infrastructure/light_receive/ios_light_receive.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immich_mobile/platform/light_receive_ios_api.g.dart';
import 'package:path/path.dart' as p;

class _Camera extends LightCameraApi {
  _Camera(this.calls);

  final List<String> calls;

  @override
  Future<bool> hasCamera() async {
    calls.add('hasCamera');
    return true;
  }

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<LightCameraStart> start(int handle) async {
    calls.add('start $handle');
    return LightCameraStart(
      status: LightCameraStatus.started,
      width: 3840,
      height: 2160,
      fps: 30,
      previewWidth: 1280,
      previewHeight: 720,
      sensorOrientation: 90,
      slow: false,
      manualExposure: true,
    );
  }

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<LightCameraStatus?> lost() async => LightCameraStatus.busy;

  @override
  Future<LightCameraCounts> counts() async => LightCameraCounts(frames: 3, accepted: 2, queueFull: 1, refused: 0);

  @override
  Future<int> thermalStatus() async => 3;
}

class _Ios extends LightReceiveIosApi {
  _Ios(this.calls, {this.saves = true, this.free = 5 << 30});

  final List<String> calls;
  final bool saves;
  final int free;

  @override
  Future<void> useSubmitFunction(int address) async => calls.add('address $address');

  @override
  Future<bool> saveToFiles(String path) async {
    calls.add('files ${p.basename(path)} ${File(path).existsSync()}');
    return saves;
  }

  @override
  Future<bool> share(String path) async {
    calls.add('share ${p.basename(path)}');
    return true;
  }

  @override
  Future<int> freeBytes(String path) async => free;
}

void main() {
  test('the address of vqrx_submit_frame goes to Swift before each start; the rest as LightCapture says', () async {
    final calls = <String>[];
    var address = 0x10000;
    final camera = IosLightCamera(camera: _Camera(calls), ios: _Ios(calls), submitAddress: () => address);
    expect(await camera.hasCamera(), isTrue);
    final started = await camera.start(7);
    expect(started.status, LightCameraStatus.started);
    address = 0x20000;
    await camera.stop();
    await camera.start(8);
    expect(calls, ['hasCamera', 'address 65536', 'start 7', 'stop', 'address 131072', 'start 8']);
    expect(await camera.lost(), LightCameraStatus.busy);
    expect((await camera.counts()).queueFull, 1);
    expect(await camera.thermalStatus(), 3);
  });

  test('no address (a library that is not there): the camera is never started', () async {
    final calls = <String>[];
    final camera = IosLightCamera(
      camera: _Camera(calls),
      ios: _Ios(calls),
      submitAddress: () => throw UnsupportedError('the light transfer library is notLoaded'),
    );
    await expectLater(camera.start(7), throwsUnsupportedError);
    expect(calls, isEmpty);
  });

  group('a file kept in the app', () {
    late Directory temp;
    late File kept;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('ios-light-receive');
      kept = File(p.join(temp.path, 'notes.txt'))..writeAsStringSync('notes');
    });

    tearDown(() => temp.deleteSync(recursive: true));

    test('saved to Files: the copy is in Files, the kept file goes', () async {
      final calls = <String>[];
      expect(await PigeonLightKeptActions(_Ios(calls)).saveToFiles(kept.path), isTrue);
      expect(calls, ['files notes.txt true'], reason: 'the sheet had the file to copy');
      expect(kept.existsSync(), isFalse);
    });

    test('Save to Files cancelled, or the file shared: it stays kept', () async {
      final calls = <String>[];
      expect(await PigeonLightKeptActions(_Ios(calls, saves: false)).saveToFiles(kept.path), isFalse);
      expect(kept.existsSync(), isTrue);
      expect(await PigeonLightKeptActions(_Ios(calls)).share(kept.path), isTrue);
      expect(kept.existsSync(), isTrue);
      expect(calls, ['files notes.txt true', 'share notes.txt']);
    });
  });

  test('the free space of the store: what iOS gives, unknown when it gives nothing', () async {
    expect(await iosLightFreeBytes('/store', _Ios([], free: 123)), 123);
    expect(await iosLightFreeBytes('/store', _Ios([], free: -1)), isNull);
  });
}
