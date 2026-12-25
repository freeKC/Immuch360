import 'dart:async';
import 'dart:io';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/providers/background_sync.provider.dart';
import 'package:immich_mobile/providers/feature_message.provider.dart';
import 'package:immich_mobile/providers/gallery_permission.provider.dart';
import 'package:immich_mobile/providers/infrastructure/local_session.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_handler.provider.dart';
import 'package:immich_mobile/providers/websocket.provider.dart';
import 'package:immich_mobile/repositories/permission.repository.dart';
import 'package:immich_mobile/routing/router.dart';

/// The steps after a sign in, the same for the password form, OAuth and a big screen signed in by a phone: the
/// gallery permission, on Android the media management asked for synced deletions, the sync, the websocket, the end of
/// a session without a server, then the timeline. OAuth connects the websocket too, as upstream does since v3.4.0.
Future<void> completeSignIn(BuildContext context, WidgetRef ref) async {
  await ref.read(galleryPermissionNotifier.notifier).requestGalleryPermission();
  if (_isSyncRemoteDeletionsMode()) {
    if (!context.mounted) {
      return;
    }
    await _askManageMediaPermission(context, ref);
  }
  unawaited(_syncAfterSignIn(ref));
  if (!context.mounted) {
    return;
  }

  ref.read(websocketProvider.notifier).connect();
  unawaited(ref.read(featureMessageServiceProvider).markSeen());
  await ref.read(localSessionProvider.notifier).leave();
  if (!context.mounted) {
    return;
  }

  unawaited(context.router.replaceAll([const TabShellRoute()]));
}

/// The steps of a sign in that an account restored from a settings file still needs before the start screen resumes
/// its session (the start screen then does the rest: the end of a session without a server, the websocket, the sync,
/// the hashing and the backup): the gallery permission, asked only when this install has no access yet, so that the
/// backup albums of the file can be read, and the message of the new release marked as seen. The media management
/// question is not needed: synced deletions never come with a file.
Future<void> completeRestoredSignIn(T Function<T>(ProviderListenable<T> provider) read) async {
  final gallery = read(galleryPermissionNotifier.notifier);
  if (!(await gallery.getGalleryPermissionStatus()).hasAccess) {
    await gallery.requestGalleryPermission();
  }
  await read(featureMessageServiceProvider).markSeen();
}

bool _isSyncRemoteDeletionsMode() => Platform.isAndroid && Store.get(StoreKey.manageLocalMediaAndroid, false);

Future<void> _syncAfterSignIn(WidgetRef ref) async {
  // Read before the first await: the page that signed in goes away meanwhile
  final backgroundManager = ref.read(backgroundSyncProvider);
  final viewIntentHandler = ref.read(viewIntentHandlerProvider);

  await backgroundManager.syncLocal(full: true);
  await backgroundManager.syncRemote();
  await viewIntentHandler.flushDeferredViewIntent();
  await backgroundManager.hashAssets();

  if (SettingsRepository.instance.appConfig.backup.syncAlbums) {
    await backgroundManager.syncLinkedAlbum();
  }
}

Future<void> _askManageMediaPermission(BuildContext context, WidgetRef ref) async {
  final hasPermission = await ref.read(permissionRepositoryProvider).hasManageMediaPermission();
  if (!context.mounted || hasPermission) {
    return;
  }
  await showDialog(
    context: context,
    builder: (BuildContext context) {
      return AlertDialog(
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(10))),
        elevation: 5,
        title: Text(
          context.t.manage_media_access_title,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: context.primaryColor),
        ),
        content: SingleChildScrollView(
          child: ListBody(
            children: [
              Text(context.t.manage_media_access_subtitle, style: const TextStyle(fontSize: 14)),
              const SizedBox(height: 4),
              Text(context.t.manage_media_access_rationale, style: const TextStyle(fontSize: 12)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              context.t.cancel,
              style: TextStyle(fontWeight: FontWeight.w600, color: context.primaryColor),
            ),
          ),
          TextButton(
            onPressed: () {
              unawaited(ref.read(permissionRepositoryProvider).requestManageMediaPermission());
              Navigator.of(context).pop();
            },
            child: Text(
              context.t.manage_media_access_settings,
              style: TextStyle(fontWeight: FontWeight.w600, color: context.primaryColor),
            ),
          ),
        ],
      );
    },
  );
}
