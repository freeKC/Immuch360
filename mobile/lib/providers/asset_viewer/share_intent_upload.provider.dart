import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/models/upload/share_intent_attachment.model.dart';
import 'package:immich_mobile/platform/view_intent_api.g.dart';
import 'package:immich_mobile/presentation/pages/settings_file/settings_file_import.page.dart';
import 'package:immich_mobile/providers/infrastructure/toast.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_io.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_open.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_handler.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_handler_stub.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:immich_mobile/services/share_intent_service.dart';
import 'package:immich_mobile/services/share_reading_notice.dart';
import 'package:immich_mobile/services/shared_copies.service.dart';
import 'package:immich_mobile/services/toast.service.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final shareIntentUploadProvider = StateNotifierProvider<ShareIntentUploadStateNotifier, List<ShareIntentAttachment>>(
  (ref) => ShareIntentUploadStateNotifier(
    ref.watch(appRouterProvider),
    ref.read(foregroundUploadServiceProvider),
    ref.read(shareIntentServiceProvider),
    toasts: ref.read(toastServiceProvider),
    openInViewer: switch (ref.read(viewIntentHandlerProvider)) {
      StubViewIntentHandler() => null,
      final handler => handler.handle,
    },
  ),
);

/// Whether the file named [fileName] is a proxy, flight data or sound file a camera or a drone writes beside its media
/// (see NetworkEntry.companionExtensions): never uploaded, the server refuses them
bool isCompanionFileName(String fileName) {
  final dot = fileName.lastIndexOf('.');
  return dot >= 0 && NetworkEntry.companionExtensions.contains(fileName.substring(dot + 1).toLowerCase());
}

/// The text of the file at [path] when it is a settings file (a .json file that says so), null otherwise
String? readSettingsFileAttachment(String path) {
  if (!path.toLowerCase().endsWith('.json')) {
    return null;
  }
  try {
    final file = File(path);
    if (file.lengthSync() > settingsFileMaxBytes) {
      return null;
    }
    final text = file.readAsStringSync();
    return SettingsFile.looksLikeSettingsFile(text) ? text : null;
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

/// How long the lines of a share that no server can take stay: twice the 4 s of a line, to read the ways forward
const shareNeedsServerTime = Duration(seconds: 8);

class ShareIntentUploadStateNotifier extends StateNotifier<List<ShareIntentAttachment>> {
  final AppRouter router;
  final ForegroundUploadService _foregroundUploadService;
  final ShareIntentService _shareIntentService;
  final ToastService? _toasts;

  /// What opens a file of another app in the viewer ("Open with", AndroidViewIntentHandler); null on iPhone and iPad,
  /// which have no such viewer
  final Future<void> Function(ViewIntentPayload file)? _openInViewer;
  final SharedCopies _copies;

  /// The files an upload reads now: their copies stay until its end, whatever becomes of the page
  final _uploading = <String>{};
  final Logger _logger = Logger('ShareIntentUploadStateNotifier');

  ShareIntentUploadStateNotifier(
    this.router,
    this._foregroundUploadService,
    this._shareIntentService, {
    this._toasts,
    this._openInViewer,
    SharedCopies? copies,
  }) : _copies = copies ?? SharedCopies(),
       super([]);

  void init() {
    _shareIntentService.onSharedMedia = onSharedMedia;
    _shareIntentService.onReading = ShareReadingNotice(router, _toasts).onReading;
    _shareIntentService.init();
  }

  void onSharedMedia(List<ShareIntentAttachment> received) {
    // A settings file shared to the app (on iOS: Files, Share, Immuch360; on Android: Share to, application/json)
    // opens the restore page, never an upload; another .json file is no media: it is refused in one line
    var shared = received;
    for (final attachment in received) {
      final text = readSettingsFileAttachment(attachment.path);
      if (text != null) {
        shared = received.where((other) => other != attachment).toList();
        _discardCopies([attachment]);
        // Once the app's first page is the navigator's own: at a cold start the splash page may still be there, and a
        // page pushed on it goes with it (lot VQ3-ANDROID-RX)
        unawaited(
          untilAppFirstPage(router).then(
            (_) => router.navigatorKey.currentState?.push(
              MaterialPageRoute<void>(builder: (_) => SettingsFileImportPage(initialText: text)),
            ),
          ),
        );
        break;
      }
    }
    final notSettings = shared.where((attachment) => attachment.path.toLowerCase().endsWith('.json')).toList();
    if (notSettings.isNotEmpty) {
      _logger.info('Refused ${notSettings.length} .json files shared to the app that are no settings files');
      shared = shared.where((attachment) => !notSettings.contains(attachment)).toList();
      _discardCopies(notSettings);
      unawaited(Future.sync(() => _toasts?.error(StaticTranslations.instance.settings_file_not_a_settings_file)));
    }
    // A file manager may share the .LRF proxy of a DJI video as a video, or its .SRT along with it: the server refuses
    // them, and they are no media of their own
    final attachments = shared.where((attachment) => !isCompanionFileName(attachment.fileName)).toList();
    final skipped = shared.length - attachments.length;
    if (skipped > 0) {
      _logger.info('Skipped $skipped proxy or flight data files shared to the app');
      _discardCopies(shared.where((attachment) => isCompanionFileName(attachment.fileName)));
      unawaited(Future.sync(() => _toasts?.info(StaticTranslations.instance.share_skipped_companions(count: skipped))));
    }
    if (attachments.isEmpty) {
      return;
    }
    if (_isLocalSession) {
      _logger.info('${attachments.length} files shared to the app in a session without a server');
      unawaited(_openWithoutServer(attachments));
      return;
    }
    if (Store.tryGet(StoreKey.accessToken) == null) {
      _logger.info('${attachments.length} files shared to the app with no session: nowhere to send them');
      _discardCopies(attachments);
      unawaited(_tellNoSession(attachments.length));
      return;
    }
    router.removeWhere((route) => route.name == "ShareIntentRoute");
    clearAttachments();
    addAttachments(attachments);
    unawaited(router.push(ShareIntentRoute(attachments: attachments)));
  }

  static bool get _isLocalSession => Store.get(StoreKey.localSession, false);

  /// In a session without a server nothing can be uploaded: a photo or a video opens in the viewer, as a file of "Open
  /// with" does, which also deletes its copy once it is closed. Of several, the first; a line then says how many came
  /// and that a server keeps them
  Future<void> _openWithoutServer(List<ShareIntentAttachment> attachments) async {
    final open = _openInViewer;
    final shown = open == null ? null : attachments.where((attachment) => attachment.mediaMimeType != null).firstOrNull;
    _discardCopies(attachments.where((attachment) => !identical(attachment, shown)));
    await untilAppFirstPage(router);
    final mimeType = shown?.mediaMimeType;
    if (open != null && shown != null && mimeType != null) {
      await open(ViewIntentPayload(path: shown.path, mimeType: mimeType, name: shown.fileName, source: shown.fileName));
    } else if (open != null) {
      await _toasts?.error(StaticTranslations.instance.view_intent_not_media(name: attachments.first.fileName));
      return;
    }
    if (shown == null || attachments.length > 1) {
      await _tellServerKeeps(attachments.length);
    }
  }

  Future<void> _tellServerKeeps(int count) async => _toasts?.info(
    StaticTranslations.instance.share_received_needs_server(count: count),
    toast: const ToastOption(timeout: shareNeedsServerTime),
  );

  /// Deletes the copies Android made of [attachments], which nothing reads any more; a file shared from where it is,
  /// and the files of the iPhone, stay
  void _discardCopies(Iterable<ShareIntentAttachment> attachments) =>
      unawaited(_copies.discard([for (final attachment in attachments) attachment.path]));

  /// The page of a share has gone: its files are needed no more, but those an upload still reads, which goes on
  void pageClosed(List<ShareIntentAttachment> attachments) =>
      _discardCopies(attachments.where((attachment) => !_uploading.contains(attachment.path)));

  /// With no session the page of the share is not opened: the AuthGuard would put the welcome page in place of every
  /// page, the viewer of a file opened from another app included. What is on screen stays, and one line says what a
  /// share needs. Where no viewer opens a shared file (iPhone, iPad), a server is the one way forward
  Future<void> _tellNoSession(int count) async {
    await untilAppFirstPage(router);
    if (_openInViewer == null) {
      await _tellServerKeeps(count);
      return;
    }
    await _toasts?.error(
      StaticTranslations.instance.share_needs_server,
      toast: const ToastOption(timeout: shareNeedsServerTime),
    );
  }

  void addAttachments(List<ShareIntentAttachment> attachments) {
    if (attachments.isEmpty) {
      return;
    }
    state = [...state, ...attachments];
  }

  void removeAttachment(ShareIntentAttachment attachment) {
    final updatedState = state.where((element) => element != attachment).toList();
    if (updatedState.length != state.length) {
      state = updatedState;
    }
  }

  void clearAttachments() {
    if (state.isEmpty) {
      return;
    }

    state = [];
  }

  Future<void> uploadAll(List<File> files) async {
    for (final file in files) {
      final fileId = p.hash(file.path).toString();
      _updateStatus(fileId, UploadStatus.running);
    }

    final paths = [for (final file in files) file.path];
    _uploading.addAll(paths);
    try {
      await _foregroundUploadService.uploadShareIntent(
        files,
        onProgress: (fileId, bytes, totalBytes) {
          final progress = totalBytes > 0 ? bytes / totalBytes : 0.0;
          _updateProgress(fileId, progress);
        },
        onSuccess: (fileId, _) {
          _updateStatus(fileId, UploadStatus.complete, progress: 1.0);
        },
        onError: (fileId, _) {
          _updateStatus(fileId, UploadStatus.failed);
        },
      );
    } finally {
      // The page offers no second try: sent or not, the copies have served
      _uploading.removeAll(paths);
      unawaited(_copies.discard(paths));
    }
  }

  void _updateStatus(String fileId, UploadStatus status, {double? progress}) {
    final id = int.parse(fileId);
    state = [
      for (final attachment in state)
        if (attachment.id == id)
          attachment.copyWith(status: status, uploadProgress: progress ?? attachment.uploadProgress)
        else
          attachment,
    ];
  }

  void _updateProgress(String fileId, double progress) {
    final id = int.parse(fileId);
    state = [
      for (final attachment in state)
        if (attachment.id == id) attachment.copyWith(uploadProgress: progress) else attachment,
    ];
  }
}
