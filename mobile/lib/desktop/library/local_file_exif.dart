// What the info panel shows of a photo of the folder library, or opened with the program, that no server knows: the
// phones read nothing of their files there either, the server's EXIF does. A DNG tells it in its head, read by ranges
// (linear_dng.dart): its camera (the unique camera model of the DNG, "Insta360 X3", which names the make too), its
// exposure, its size and when it was taken. Any other file shows as before: its name, its size, its date.

import 'dart:io';

import 'package:immich_mobile/desktop/library/desktop_storage_repository.dart';
import 'package:immich_mobile/desktop/library/library_metadata.dart' show exifDateToUtc;
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/exif.model.dart';
import 'package:immich_mobile/domain/services/linear_dng.dart';
import 'package:logging/logging.dart';

final _log = Logger('LocalFileExif');

/// The EXIF of the file of [asset] for the info panel, null when it tells nothing here (see the top of this file).
/// [fileOf] finds the file of an asset, the folder library's by default.
Future<ExifInfo?> localFileExif(LocalAsset asset, {Future<File?> Function(String assetId)? fileOf}) async {
  if (!asset.isImage || !isDngName(asset.name)) {
    return null;
  }
  try {
    final file = await (fileOf ?? DesktopStorageRepository().getFileForAsset)(asset.id);
    if (file == null) {
      return null;
    }
    final head = await readDngHeadOfFile(file.path);
    if (head == null) {
      return null;
    }
    final unique = head.uniqueCameraModel;
    return ExifInfo(
      fileSize: await file.length(),
      width: head.uprightWidth,
      height: head.uprightHeight,
      // The unique camera model names the make itself ("Insta360 X3" rather than "Arashi Vision Insta360 Camera")
      make: unique == null ? head.make : null,
      model: head.cameraModel,
      f: head.fNumber,
      mm: head.focalLength,
      iso: head.iso,
      exposureSeconds: head.exposureSeconds,
      dateTimeOriginal:
          exifDateToUtc(head.dateTimeOriginal, head.offsetTimeOriginal) ?? exifDateToUtc(head.dateTime, null),
    );
  } on LinearDngException catch (error) {
    _log.fine('The head of a DNG does not read: ${error.reason}');
    return null;
  } on FileSystemException catch (error) {
    _log.fine('The file of a photo does not read: ${error.message}');
    return null;
  }
}
