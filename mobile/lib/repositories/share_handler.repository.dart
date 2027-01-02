import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/models/upload/share_intent_attachment.model.dart';
import 'package:share_handler/share_handler.dart';

final shareHandlerRepositoryProvider = Provider((ref) => ShareHandlerRepository());

/// What Android says of the files shared to the app while it copies them (ShareReading of
/// packages/share_handler_android): a copy runs, none runs any more, a file could not be read
enum ShareReading { reading, idle, unreadable }

class ShareHandlerRepository {
  ShareHandlerRepository();

  /// The channel of our copy of share_handler_android; the iOS plugin has none
  static const _readingChannel = EventChannel('com.shoutsocial.share_handler/reading');

  void Function(ShareReading state)? onReading;

  void Function(List<ShareIntentAttachment> attachments)? onSharedMedia;

  Future<void> init() async {
    final handler = ShareHandlerPlatform.instance;
    final copiesFirst = CurrentPlatform.isAndroid;
    if (copiesFirst) {
      // For the life of the app, as the stream below
      _readingChannel.receiveBroadcastStream().listen((event) {
        final state = ShareReading.values.asNameMap()[event];
        if (state != null) {
          onReading?.call(state);
        }
      });
      // Before the wait for the share that started the app, which lasts as long as its copy: a share that comes
      // meanwhile must find a listener. The plugin gives each share one way only
      _listen(handler);
    }

    final media = await handler.getInitialSharedMedia();
    if (media != null && media.attachments != null) {
      onSharedMedia?.call(_buildPayload(media.attachments!));
    }

    if (!copiesFirst) {
      _listen(handler);
    }
  }

  void _listen(ShareHandlerPlatform handler) {
    handler.sharedMediaStream.listen((SharedMedia media) {
      if (media.attachments != null) {
        onSharedMedia?.call(_buildPayload(media.attachments!));
      }
    });
  }

  List<ShareIntentAttachment> _buildPayload(List<SharedAttachment?> attachments) {
    final payload = <ShareIntentAttachment>[];

    for (final attachment in attachments) {
      if (attachment == null) {
        continue;
      }

      final type = switch (attachment.type) {
        SharedAttachmentType.image => ShareIntentAttachmentType.image,
        SharedAttachmentType.video => ShareIntentAttachmentType.video,
        SharedAttachmentType.audio || SharedAttachmentType.file => ShareIntentAttachmentType.other,
      };

      final fileLength = File(attachment.path).lengthSync();

      payload.add(
        ShareIntentAttachment(
          path: attachment.path,
          type: type,
          status: UploadStatus.enqueued,
          uploadProgress: 0.0,
          fileLength: fileLength,
        ),
      );
    }

    return payload;
  }
}
