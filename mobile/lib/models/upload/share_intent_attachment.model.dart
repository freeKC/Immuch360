import 'dart:io';

import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/utils/bytes_units.dart';
import 'package:path/path.dart';

part 'share_intent_attachment.model.freezed.dart';

/// [other]: neither a photo nor a video by the type its app gave, which may be a raw video of a 360° camera all the same
enum ShareIntentAttachmentType { image, video, other }

enum UploadStatus { enqueued, running, complete, failed }

@Freezed(equal: false)
abstract class ShareIntentAttachment with _$ShareIntentAttachment {
  const ShareIntentAttachment._();

  const factory ShareIntentAttachment({
    required String path,
    required ShareIntentAttachmentType type,
    required UploadStatus status,
    @Default(0.0) double uploadProgress,
    @Default(0) int fileLength,
  }) = _ShareIntentAttachment;

  int get id => hash(path);

  File get file => File(path);

  String get fileName => basename(file.path);

  bool get isImage => type == ShareIntentAttachmentType.image;

  // ignore: unused-code
  bool get isVideo => type == ShareIntentAttachmentType.video;

  /// The family of types the viewer opens it with: by its name first, as OpenWithMedia.kt does for "Open with" (the raw
  /// files of 360° cameras come as unknown types), then by the type given. Null when it is no photo nor video
  String? get mediaMimeType {
    final dot = fileName.lastIndexOf('.');
    final extension = dot < 0 ? '' : fileName.substring(dot + 1).toLowerCase();
    if (NetworkEntry.videoExtensions.contains(extension)) {
      return 'video/*';
    }
    if (NetworkEntry.imageExtensions.contains(extension)) {
      return 'image/*';
    }
    return switch (type) {
      ShareIntentAttachmentType.image => 'image/*',
      ShareIntentAttachmentType.video => 'video/*',
      ShareIntentAttachmentType.other => null,
    };
  }

  String get fileSize => formatHumanReadableBytes(fileLength, 2);

  // Identity is sourced from the backing file, not from upload progress
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }

    return other is ShareIntentAttachment && other.path == path && other.type == type;
  }

  @override
  int get hashCode {
    return path.hashCode ^ type.hashCode;
  }
}
