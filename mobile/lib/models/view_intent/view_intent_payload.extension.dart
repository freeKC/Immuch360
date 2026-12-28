import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/platform/view_intent_api.g.dart';
import 'package:path/path.dart';

extension ViewIntentPayloadX on ViewIntentPayload {
  String get fileName {
    // Immuch360: the name the other app gave, which the temporary copy of a content link does not keep (a raw .insv
    // of a 360° camera is told by its name)
    final givenName = name;
    if (givenName != null && givenName.isNotEmpty) {
      return givenName;
    }
    final resolvedPath = path;
    if (resolvedPath != null && resolvedPath.isNotEmpty) {
      return basename(resolvedPath);
    }
    return localAssetId ?? 'view_intent_asset';
  }

  // ignore: unused-code
  bool get isImage => mimeType.toLowerCase().startsWith('image/');

  bool get isVideo => mimeType.toLowerCase().startsWith('video/');

  /// Immuch360: a photo or a video, the only files the app opens for another app
  bool get isMedia => isImage || isVideo;

  /// Immuch360: handed over by another app ("Open with"), which the Android side tells by the path or the link it
  /// names in its messages; the files the app gives itself (a light transfer) come without one
  bool get isFromAnotherApp => source != null;

  /// Immuch360: the path or the link to name when the file cannot be opened
  String get shownSource => source ?? path ?? fileName;

  AssetPlaybackStyle get playbackStyle {
    if (isVideo) {
      return AssetPlaybackStyle.video;
    }

    final normalizedMimeType = mimeType.toLowerCase();
    if (normalizedMimeType == 'image/gif' || normalizedMimeType == 'image/webp') {
      return AssetPlaybackStyle.imageAnimated;
    }

    final normalizedPath = path?.toLowerCase();
    if (normalizedPath != null && (normalizedPath.endsWith('.gif') || normalizedPath.endsWith('.webp'))) {
      return AssetPlaybackStyle.imageAnimated;
    }

    return AssetPlaybackStyle.image;
  }
}
