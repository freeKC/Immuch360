// Receive by light on iPhone and iPad (lot VQ5-IOS-RX): the Dart side of Runner/Core/LightCapture.swift and
// LightReceiveIosApiImpl.swift. The camera gets the address of the library's vqrx_submit_frame before each start (the
// library Dart loaded: Swift hands the frames there on its capture queue and never links VORQALUX); Photos, the free
// space of the store, and the "Save to Files" sheet and the share sheet of a kept file go through LightReceiveIosApi.

import 'dart:io';

import 'package:immich_mobile/domain/services/light_receive/light_receive_ios_landing.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immich_mobile/platform/light_receive_ios_api.g.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart' show lightSubmitFrameAddress;
import 'package:logging/logging.dart';

final _log = Logger('LightReceiveIos');

/// LightCameraApi of iPhone and iPad: [camera] (LightCapture.swift), given the address of vqrx_submit_frame before
/// each start
class IosLightCamera extends LightCameraApi {
  IosLightCamera({LightCameraApi? camera, LightReceiveIosApi? ios, int Function()? submitAddress})
    : _camera = camera ?? LightCameraApi(),
      _ios = ios ?? LightReceiveIosApi(),
      _submitAddress = submitAddress ?? lightSubmitFrameAddress;

  final LightCameraApi _camera;
  final LightReceiveIosApi _ios;
  final int Function() _submitAddress;

  @override
  Future<bool> hasCamera() => _camera.hasCamera();

  @override
  Future<bool> hasPermission() => _camera.hasPermission();

  @override
  Future<bool> requestPermission() => _camera.requestPermission();

  @override
  Future<LightCameraStart> start(int handle) async {
    await _ios.useSubmitFunction(_submitAddress());
    return _camera.start(handle);
  }

  @override
  Future<void> stop() => _camera.stop();

  @override
  Future<LightCameraStatus?> lost() => _camera.lost();

  @override
  Future<LightCameraCounts> counts() => _camera.counts();

  @override
  Future<int> thermalStatus() => _camera.thermalStatus();
}

/// [LightPhotos] through LightReceiveIosApi
class PigeonLightPhotos implements LightPhotos {
  PigeonLightPhotos([LightReceiveIosApi? api]) : _api = api ?? LightReceiveIosApi();

  final LightReceiveIosApi _api;

  @override
  Future<LightPhotosAccess> access() => _api.photosAccess();

  @override
  Future<LightPhotosAccess> requestAccess() => _api.requestPhotosAccess();

  @override
  Future<LightPhotosSaved> save(String path, {required bool video, String? album}) =>
      _api.saveToPhotos(path, video, album);
}

/// [LightKeptActions] through LightReceiveIosApi
class PigeonLightKeptActions implements LightKeptActions {
  PigeonLightKeptActions([LightReceiveIosApi? api]) : _api = api ?? LightReceiveIosApi();

  final LightReceiveIosApi _api;

  @override
  Future<bool> saveToFiles(String path) async {
    final saved = await _api.saveToFiles(path);
    if (saved) {
      try {
        await File(path).delete();
      } on FileSystemException catch (error) {
        _log.info('A file saved to Files stays kept in the app: $error');
      }
    }
    return saved;
  }

  @override
  Future<bool> share(String path) => _api.share(path);
}

/// The free space of the volume of [path] on iPhone and iPad, null when iOS does not say
Future<int?> iosLightFreeBytes(String path, [LightReceiveIosApi? api]) async {
  final free = await (api ?? LightReceiveIosApi()).freeBytes(path);
  return free < 0 ? null : free;
}
