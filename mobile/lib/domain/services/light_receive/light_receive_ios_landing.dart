// Where a file received by light lands on iPhone and iPad (lot VQ5-IOS-RX; plan of 17 December 2026, D10 and D21),
// with the access to Photos the app already has for its backup (no new kind of prompt):
//
// * a photo or a video, recognised by its first bytes: with full access, in Photos and in the album "Immuch360" (made
//   when missing), then opened in the viewer; with limited or add-only access, in Photos without an album (add-only can
//   neither find nor make one, limited finds none), and the page says where it went; never asked yet, the system asks
//   once; refused, the file is kept in the app as below; Photos refusing the file although the access is there, or a
//   Matroska or WebM video (Photos does not import them, so it is neither given nor asked), the file is kept in the
//   app as below, said as not taken by Photos (never as no access, which allowing Photos again would not change);
// * anything else, a settings .json included (never routed to Restore, D21): kept under the app's Application Support
//   folder (never Documents, which holds the app's database on phones and is never shared: the Info.plist sets neither
//   UIFileSharingEnabled nor LSSupportsOpeningDocumentsInPlace), never opened by the app, until the user saves it with
//   the system's "Save to Files" sheet or shares it; kept files are deleted after [lightReceiveKeepFiles].
//
// A kept file never replaces another: a free name is taken beside it.

import 'dart:io';

import 'package:immich_mobile/domain/services/light_receive/light_receive_landing.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immich_mobile/platform/light_receive_ios_api.g.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('LightReceiveIos');

/// The folder of the files kept in the app, under its Application Support folder
const lightReceiveKeptFolder = 'light-received';

/// How long a file kept in the app waits for the user to save it to Files or share it
const lightReceiveKeepFiles = Duration(days: 7);

/// Photos, as the iPhone's landing uses it (LightReceiveIosApi; a fake in the tests)
abstract interface class LightPhotos {
  Future<LightPhotosAccess> access();

  /// The system asks once; the access after it
  Future<LightPhotosAccess> requestAccess();

  /// Adds the photo or video at [path] (its name is the one Photos keeps), to [album] when one is given
  Future<LightPhotosSaved> save(String path, {required bool video, String? album});
}

/// What the page offers for a file kept in the app
abstract interface class LightKeptActions {
  /// The system's "Save to Files" sheet: true once the user saved a copy, after which the kept file is deleted
  Future<bool> saveToFiles(String path);

  /// The share sheet: true when the user shared it (the file stays kept)
  Future<bool> share(String path);
}

/// The photos and videos Photos does not import (it takes what AVFoundation and Image I/O read): Matroska and WebM
const lightPhotosRefusedTypes = {'video/x-matroska'};

/// Whether a landed file is kept in the app, for the page to offer Save to Files and Share
bool lightReceiveKeptInApp(LightLanded landed) =>
    landed.place == LightLandPlace.kept || landed.place == LightLandPlace.notTaken;

/// Whether the page opens a landed photo or video in the viewer: on Android always (the gallery album), on iPhone and
/// iPad only when it is in the album, with full access (add-only cannot read it back, and limited is said in words)
bool lightReceiveOpensViewer(LightLanded landed) =>
    landed.place == null || (landed.place == LightLandPlace.album && landed.assetId != null);

/// The landing of iPhone and iPad (see the top of this file)
class IosLightLanding implements LightLandingTarget {
  IosLightLanding({required this.photos, required this.keptFolder, required this.stageFolder, required this.album});

  final LightPhotos photos;

  /// Where files are kept until the user saves them (Application Support/[lightReceiveKeptFolder])
  final Directory keptFolder;

  /// Where a photo or a video waits under its landing name while Photos takes it (the store's own file may bear
  /// another extension, which Photos would refuse)
  final Directory stageFolder;
  final String album;

  @override
  Future<LightLanded> land(File file, {required String name, required LightReceivedType type}) async {
    if (type.isMedia) {
      if (lightPhotosRefusedTypes.contains(type.mimeType)) {
        _log.info('Photos does not import ${type.mimeType}: the received ${type.kind.name} is kept in the app');
        return keep(file, name: name, place: LightLandPlace.notTaken);
      }
      var access = await photos.access();
      if (access == LightPhotosAccess.notDetermined) {
        access = await photos.requestAccess();
      }
      if (access == LightPhotosAccess.full ||
          access == LightPhotosAccess.limited ||
          access == LightPhotosAccess.addOnly) {
        final landed = await _toPhotos(file, name: name, type: type, inAlbum: access == LightPhotosAccess.full);
        // Photos had the access and did not take it: allowing Photos again would change nothing
        return landed ?? await keep(file, name: name, place: LightLandPlace.notTaken);
      } else {
        _log.info('No access to Photos (${access.name}): the received ${type.kind.name} is kept in the app');
      }
    }
    return keep(file, name: name);
  }

  Future<LightLanded?> _toPhotos(
    File file, {
    required String name,
    required LightReceivedType type,
    required bool inAlbum,
  }) async {
    Directory? stage;
    try {
      await stageFolder.create(recursive: true);
      stage = await stageFolder.createTemp('photo-');
      final staged = await file.copy(p.join(stage.path, p.basename(name)));
      final saved = await photos.save(
        staged.path,
        video: type.kind == LightReceivedKind.video,
        album: inAlbum ? album : null,
      );
      final id = saved.assetId;
      if (id == null) {
        _log.warning('Photos did not take the received ${type.kind.name}: ${saved.error}');
        return null;
      }
      if (inAlbum && !saved.inAlbum) {
        _log.info('The received ${type.kind.name} is in Photos, not in the album: ${saved.error}');
      }
      return LightLanded(
        status: LightLandStatus.landed,
        name: p.basename(name),
        assetId: id,
        place: saved.inAlbum ? LightLandPlace.album : LightLandPlace.photos,
      );
    } on FileSystemException catch (error) {
      _log.warning('The received ${type.kind.name} could not be handed to Photos: $error');
      return null;
    } finally {
      try {
        await stage?.delete(recursive: true);
      } on FileSystemException catch (error) {
        _log.fine('The staged copy for Photos stays: $error');
      }
    }
  }

  /// [file] kept in [keptFolder] under [name], or a free name beside a file of that name; [place] says why
  Future<LightLanded> keep(File file, {required String name, LightLandPlace place = LightLandPlace.kept}) async {
    try {
      await keptFolder.create(recursive: true);
      final free = lightFreeName(
        p.basename(name),
        (candidate) => FileSystemEntity.typeSync(p.join(keptFolder.path, candidate)) != FileSystemEntityType.notFound,
      );
      final target = p.join(keptFolder.path, free);
      await file.copy(target);
      return LightLanded(status: LightLandStatus.landed, name: free, path: target, place: place);
    } on FileSystemException catch (error) {
      _log.warning('A received file could not be kept: $error');
      return LightLanded(status: LightLandStatus.failed, name: name);
    }
  }

  /// Deletes the kept files older than [lightReceiveKeepFiles] at [now]
  Future<void> purge(DateTime now) async {
    if (!keptFolder.existsSync()) {
      return;
    }
    await for (final entry in keptFolder.list()) {
      if (entry is! File) {
        continue;
      }
      try {
        if (now.difference(entry.lastModifiedSync()) > lightReceiveKeepFiles) {
          await entry.delete();
        }
      } on FileSystemException catch (error) {
        _log.info('An old kept file could not be deleted: $error');
      }
    }
  }
}
