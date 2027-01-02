import 'dart:async';
import 'dart:io';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/events.model.dart';
import 'package:immich_mobile/domain/services/local_panorama.service.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/domain/utils/event_stream.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/models/view_intent/view_intent_payload.extension.dart';
import 'package:immich_mobile/platform/view_intent_api.g.dart';
import 'package:immich_mobile/providers/asset_viewer/asset_viewer.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/local_panorama.provider.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/gallery_permission.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/local_session.provider.dart';
import 'package:immich_mobile/providers/infrastructure/toast.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_open.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_file_path.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_handler.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_pending.provider.dart';
import 'package:immich_mobile/routing/outside_file_pass.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/toast.service.dart';
import 'package:immich_mobile/services/view_intent.service.dart';
import 'package:immich_mobile/services/view_intent_asset_resolver.service.dart';
import 'package:logging/logging.dart';

/// Immuch360: whether the app can read the file at a path given by another app
typedef OpenWithReadCheck = Future<bool> Function(String path);

/// Immuch360: whether the app may read the photos and videos of the device; asked when [ask]
typedef OpenWithMediaAccess = Future<bool> Function({required bool ask});

/// Immuch360: what reading a file given by its path told of its projection (see probeLocalPanoramaFile)
typedef OpenWithProbe = Future<LocalPanoramaProbe?> Function(String path, {required bool isVideo});

/// The view intents of Android: a photo or a video another app hands over ("View", "Open with" in a file browser),
/// by a content link or, from a file browser of a TV box among others, by its file path. A settings file goes to the
/// restore page.
///
/// Immuch360: the photo or video opens in the viewer at once, a session or not: with no session at all, above the
/// welcome page, which stays under it (nothing asks for a server first); while a server session resumes, once it is
/// signed in. A file it cannot read is said in one line with its path, after the permission to read the photos and
/// videos of the device was asked when it was missing; anything that is not a photo or a video too. Its 360° view is
/// told by reading the file, as the scan of the device does. When the user closes the viewer, back to the app that handed
/// the file over (not on the Meta Quest, whose windows are its own), the app staying behind it as it is; a viewer that
/// the app's own navigation takes away (a link, the welcome page, a sign in) leaves the app on screen.
class AndroidViewIntentHandler implements ViewIntentHandler {
  final Ref _ref;
  final ViewIntentService _viewIntentService;
  final ViewIntentAssetResolver _viewIntentAssetResolver;
  final AppRouter _router;
  final OpenWithReadCheck _canRead;
  final OpenWithMediaAccess _mediaAccess;
  final OpenWithProbe _probe;
  final Future<void> Function() _nextFrame;
  final Duration _splashLimit;
  final Duration _returnDelay;
  static final Logger _logger = Logger('ViewIntentHandler');

  /// How long the line of a file it cannot read stays: twice the 4 s of a line, so that what to do (another file
  /// browser, a network share) can be read to its end, on a TV from the sofa too
  static const cannotReadLineTime = Duration(seconds: 8);

  /// The viewer opened for another app, until it closes: its asset, and the page under it. The user closing it goes back
  /// to that app
  ({String assetId, RouteData page})? _openedForAnotherApp;

  /// The viewers opened so far: a file forgotten once its viewer has gone is not one opened since
  int _viewersOpened = 0;

  AndroidViewIntentHandler(
    Ref ref, {
    OpenWithReadCheck? canRead,
    OpenWithMediaAccess? mediaAccess,
    OpenWithProbe? probe,
    Future<void> Function()? nextFrame,
    this._splashLimit = const Duration(seconds: 15),
    this._returnDelay = const Duration(milliseconds: 600),
  }) : _ref = ref,
       _viewIntentService = ref.read(viewIntentServiceProvider),
       _viewIntentAssetResolver = ref.read(viewIntentAssetResolverProvider),
       _router = ref.watch(appRouterProvider),
       _canRead = canRead ?? canReadFile,
       _mediaAccess = mediaAccess ?? (({required bool ask}) => _galleryAccess(ref, ask: ask)),
       _probe = probe ?? _probeInBackground,
       _nextFrame = nextFrame ?? _endOfFrame {
    // A file of its own (a path, a copy) needs no sync: it opens as soon as the server session is signed in, rather
    // than once the device and the server are synced
    ref.listen(authProvider.select((state) => state.isAuthenticated), (_, isAuthenticated) {
      if (isAuthenticated) {
        unawaited(_flushPendingFile());
      }
    });
    final closed = EventStream.shared.listen<ViewerClosedEvent>(_onViewerClosed);
    ref.onDispose(closed.cancel);
  }

  @override
  void init() {
    // Covers cold start from a view intent before the first lifecycle "resumed".
    unawaited(onAppResumed());
  }

  @override
  Future<void> onAppResumed() => _checkForViewIntent();

  @override
  Future<void> flushDeferredViewIntent() => _flushPending();

  Future<void> _checkForViewIntent() async {
    final attachment = await _viewIntentService.consumeViewIntent();
    if (attachment != null) {
      await handle(attachment);
      return;
    }

    if (_ref.read(viewIntentPendingProvider) == null) {
      await _viewIntentService.cleanupStaleTempFiles();
    }
  }

  Future<void> _flushPending() async {
    final pendingAttachment = _ref.read(viewIntentPendingProvider.notifier).takeIfFresh();
    _logger.info('flushPending, pendingAttachment:$pendingAttachment');
    if (pendingAttachment != null) {
      await handle(pendingAttachment);
    }
  }

  /// The pending attachment when it is a file of its own, which waits for no sync of the device
  Future<void> _flushPendingFile() async {
    final pending = _ref.read(viewIntentPendingProvider);
    if (pending != null && pending.path != null && pending.localAssetId == null) {
      await _flushPending();
    }
  }

  bool get _hasSession => _ref.read(authProvider).isAuthenticated || _ref.read(localSessionProvider);

  @override
  Future<void> handle(ViewIntentPayload attachment) async {
    final isAuthenticated = _ref.read(authProvider).isAuthenticated;
    // A session without a server needs no login to open a file
    final isLocalSession = _ref.read(localSessionProvider);
    _logger.info(
      'handle attachment, mimeType:${attachment.mimeType}, localAssetId=${attachment.localAssetId}, path=${attachment.path}, isAuthenticated:$isAuthenticated, isLocalSession:$isLocalSession',
    );

    // A settings file opened with the app ("Open with", application/json) goes to the restore page, a session or not:
    // restoring is how a new device gets one (settings_file_open.dart)
    final path = attachment.path;
    if (attachment.mimeType == settingsFileMimeType && path != null) {
      await _ref.read(settingsFileOpenerProvider)(_router, path, hasSession: isAuthenticated || isLocalSession);
      return;
    }

    // Immuch360: what cannot be opened is said in one line, rather than the app opening on its home page
    if (!attachment.isMedia) {
      _logger.info('Not a photo or a video: ${attachment.shownSource} (${attachment.mimeType})');
      await _say(StaticTranslations.instance.view_intent_not_media(name: attachment.name ?? attachment.shownSource));
      return;
    }
    if (path == null && attachment.localAssetId == null) {
      _logger.info('Could not read ${attachment.shownSource}');
      await _say(
        StaticTranslations.instance.view_intent_cannot_read(path: attachment.shownSource),
        time: cannotReadLineTime,
      );
      return;
    }
    if (path != null && attachment.isFromAnotherApp) {
      final access = await _readAccess(path);
      if (access != _Access.readable) {
        _logger.info('Cannot read $path: $access');
        if (access == _Access.permissionRefused) {
          await _say(StaticTranslations.instance.view_intent_permission_needed(path: path));
        } else {
          await _say(StaticTranslations.instance.view_intent_cannot_read(path: path), time: cannotReadLineTime);
        }
        return;
      }
    }

    var aboveWelcome = false;
    if (!_hasSession) {
      if (!attachment.isFromAnotherApp) {
        _ref.read(viewIntentPendingProvider.notifier).defer(attachment);
        return;
      }
      // The splash page settles first: it replaces the whole stack with the welcome page, or with the tab shell
      // while a server session resumes
      await _untilSplashLeft();
      if (!_hasSession) {
        if (_router.stackData.any((route) => route.name == TabShellRoute.name)) {
          // A server session resumes: opened once it is signed in
          _ref.read(viewIntentPendingProvider.notifier).defer(attachment);
          return;
        }
        aboveWelcome = true;
      }
    }

    final resolvedAsset = await _viewIntentAssetResolver.resolve(attachment);
    _logger.fine('resolved view intent asset: ${resolvedAsset.asset}');
    final filePath = resolvedAsset.viewIntentFilePath;
    if (filePath != null) {
      // Its 360° view, as the scan of the device tells it: shown once read, the viewer open meanwhile
      unawaited(_readProjection(resolvedAsset.asset, filePath));
    }
    await _openAssetViewer(
      resolvedAsset.asset,
      resolvedAsset.timelineService,
      viewIntentFilePath: filePath,
      aboveWelcome: aboveWelcome,
      forAnotherApp: attachment.isFromAnotherApp,
    );
  }

  Future<void> _openAssetViewer(
    BaseAsset asset,
    TimelineService timelineService, {
    String? viewIntentFilePath,
    bool aboveWelcome = false,
    bool forAnotherApp = false,
  }) async {
    // The viewer on screen is not the one closed for another app: a new file replaces it
    _openedForAnotherApp = null;
    _viewersOpened++;
    final base = aboveWelcome ? const WelcomeRoute() : const TabShellRoute();
    // A viewer on screen goes first, a frame before the new one: the duplicate guard would refuse a viewer above a
    // viewer (as DesktopOpenFilesHandler does)
    if (_router.stackData.any((route) => route.name == AssetViewerRoute.name)) {
      await _router.replaceAll([base]);
      await _nextFrame();
    }

    final notifier = _ref.read(assetViewerProvider.notifier);
    notifier.reset();
    if (asset.isVideo) {
      notifier.setControls(false);
    }
    notifier.setAsset(asset);

    if (viewIntentFilePath != null) {
      _ref.read(viewIntentFilePathProvider.notifier).setPath(viewIntentFilePath);
      unawaited(_viewIntentService.setManagedTempFilePath(viewIntentFilePath));
    } else {
      _ref.read(viewIntentFilePathProvider.notifier).clear();
      unawaited(_viewIntentService.cleanupManagedTempFile());
    }

    final viewer = AssetViewerRoute(key: UniqueKey(), initialIndex: 0, timelineService: timelineService);
    if (aboveWelcome) {
      OutsideFilePass.allow(viewer.args);
    }
    await _router.replaceAll([base, viewer]);
    if (forAnotherApp) {
      final pages = _router.stackData;
      final at = pages.lastIndexWhere((route) => route.name == AssetViewerRoute.name);
      _openedForAnotherApp = at < 1 ? null : (assetId: asset.id, page: pages[at - 1]);
    }
  }

  /// The viewer of a file another app handed over has gone: its file is forgotten, then back to that app when the user
  /// closed it
  void _onViewerClosed(ViewerClosedEvent event) {
    final opened = _openedForAnotherApp;
    if (opened == null || opened.assetId != event.asset.id) {
      return;
    }
    _openedForAnotherApp = null;
    OutsideFilePass.clear();
    unawaited(_afterViewerClosed(_viewersOpened, opened.page));
  }

  /// Once the viewer of a file handed over has gone ([viewer], the count of viewers opened when it closed): its file is
  /// forgotten, so that no later viewer of a link (an immich:// link, Play on a screen, a saved splat) nor its 360°
  /// view shows that file in place of its own asset, unless another file has opened since; then back to the app that
  /// gave the file, when the user closed the viewer.
  ///
  /// The viewer says it closed also when the app's own navigation takes it away: the AuthGuard putting a welcome page in
  /// place of the whole stack has Flutter pop the viewer, and a link pops it before its own page opens. What tells them
  /// apart is [under], the page that was under the viewer: the user closing the viewer leaves that very page on top,
  /// while a new stack has pages of its own (the new welcome page is not the one before) and a link has its page there.
  Future<void> _afterViewerClosed(int viewer, RouteData under) async {
    // The headset keeps the app's window where it is, as before (its windows are no task the user goes back from)
    final isHorizonOs = await _ref.read(isHorizonOsProvider.future).catchError((Object _) => false);
    // Once the viewer has gone and its player let go of its picture: the window moved behind in the middle of that
    // came back black, its drawing surface lost (seen on the Google TV emulator, whose every later frame failed). The
    // viewer fading out still shows the file until then.
    await Future<void>.delayed(_returnDelay);
    await _nextFrame();
    if (viewer == _viewersOpened) {
      _ref.read(viewIntentFilePathProvider.notifier).clear();
      // Its copy too, several GB for a long video: before the return, which may close the app
      await _viewIntentService.cleanupManagedTempFile();
    }
    if (isHorizonOs) {
      return;
    }
    if (!identical(_router.stackData.lastOrNull, under)) {
      _logger.info('Viewer of a file handed over taken away by another page: the app stays');
      return;
    }
    _logger.info('Viewer of a file handed over closed: back to the app that gave it');
    await _viewIntentService.returnToCaller();
  }

  Future<_Access> _readAccess(String path) async {
    if (await _canRead(path)) {
      return _Access.readable;
    }
    if (await _mediaAccess(ask: false)) {
      // Allowed already: the file itself is out of reach (gone, or on a disk the app has no right on)
      return _Access.unreadable;
    }
    if (!await _mediaAccess(ask: true)) {
      return _Access.permissionRefused;
    }
    return await _canRead(path) ? _Access.readable : _Access.unreadable;
  }

  Future<void> _readProjection(BaseAsset asset, String path) async {
    try {
      final probe = await _probe(path, isVideo: asset.isVideo);
      if (probe == null) {
        return;
      }
      final localId = asset.localId;
      if (localId == null) {
        return;
      }
      _ref.read(openedFilePanoramasProvider.notifier).addAll({
        localId: LocalPanoramaRecord(
          isPanorama: probe.isPanorama,
          halfSphere: probe.halfSphere,
          raw360: probe.raw360,
          checkedAt: DateTime.now(),
        ),
      });
      _logger.info('${asset.name}: ${probe.isPanorama ? '360°' : 'flat'}');
    } catch (error) {
      _logger.info('Could not read the projection of ${asset.name}: $error');
    }
  }

  Future<void> _untilSplashLeft() async {
    bool left() => !_router.stackData.any((route) => route.name == SplashScreenRoute.name);
    if (left()) {
      return;
    }
    final done = Completer<void>();
    void check() {
      if (!done.isCompleted && left()) {
        done.complete();
      }
    }

    _router.addListener(check);
    try {
      await done.future.timeout(_splashLimit, onTimeout: () {});
    } finally {
      _router.removeListener(check);
    }
  }

  /// One line on the app's snackbar, for [time] when given, else its usual 4 s
  Future<void> _say(String message, {Duration? time}) async {
    await _ref.read(toastServiceProvider).error(message, toast: time == null ? null : ToastOption(timeout: time));
  }
}

enum _Access { readable, unreadable, permissionRefused }

/// Whether the file at [path] opens for reading
Future<bool> canReadFile(String path) async {
  try {
    final file = await File(path).open();
    await file.close();
    return true;
  } catch (_) {
    return false;
  }
}

Future<bool> _galleryAccess(Ref ref, {required bool ask}) async {
  final notifier = ref.read(galleryPermissionNotifier.notifier);
  final status = ask ? await notifier.requestGalleryPermission() : await notifier.getGalleryPermissionStatus();
  return status.hasAccess;
}

Future<LocalPanoramaProbe?> _probeInBackground(String path, {required bool isVideo}) async {
  final probes = await probeLocalPanoramaFilesInBackground([(path: path, isVideo: isVideo, width: null, height: null)]);
  return probes.firstOrNull;
}

/// The end of the next frame, or half a second when no frame comes
Future<void> _endOfFrame() =>
    WidgetsBinding.instance.endOfFrame.timeout(const Duration(milliseconds: 500), onTimeout: () {});
