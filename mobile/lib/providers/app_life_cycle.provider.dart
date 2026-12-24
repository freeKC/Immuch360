import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/log.service.dart';
import 'package:immich_mobile/domain/services/media_bridge.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/background_sync.provider.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/providers/gallery_permission.provider.dart';
import 'package:immich_mobile/providers/infrastructure/local_session.provider.dart';
import 'package:immich_mobile/providers/infrastructure/media_bridge.provider.dart';
import 'package:immich_mobile/providers/infrastructure/memory.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/pairing/paired_screen_check.provider.dart';
import 'package:immich_mobile/providers/permission.provider.dart';
import 'package:immich_mobile/providers/server_info.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_light.provider.dart';
import 'package:immich_mobile/providers/websocket.provider.dart';
import 'package:logging/logging.dart';

enum AppLifeCycleEnum { active, inactive, paused, resumed, detached, hidden }

class AppLifeCycleNotifier extends StateNotifier<AppLifeCycleEnum> {
  final Ref _ref;
  bool _wasPaused = false;
  bool _firstLaunch = true;
  bool _fullSyncPending = false;

  // Add operation coordination
  Completer<void>? _resumeOperation;
  Completer<void>? _pauseOperation;

  final _log = Logger("AppLifeCycleNotifier");

  AppLifeCycleNotifier(this._ref) : super(AppLifeCycleEnum.active);

  /// A suspended app can lose the listening socket of the network share bridge without any event: once back in the
  /// foreground the bridge is bound again on the same port, so the URLs the players hold stay valid.
  Future<void> _rebindMediaBridge() async {
    // A computer keeps its sockets, and comes back to "resumed" each time its window gets the focus again: binding
    // again there would cut the videos the players stream from the bridge
    if (CurrentPlatform.isDesktop) {
      return;
    }
    try {
      final bridge = _ref.read(mediaBridgeProvider);
      if (bridge is! LocalMediaBridge || !bridge.isRunning) {
        return;
      }
      await bridge.stop();
      await bridge.start();
    } catch (error, stackTrace) {
      _log.warning("Could not bind the network share bridge again", error, stackTrace);
    }
  }

  void requestFullResume() => _fullSyncPending = true;

  Future<void> handleAppResume() async {
    state = AppLifeCycleEnum.resumed;
    _log.info("App resumed");
    unawaited(_rebindMediaBridge());

    // Prevent overlapping resume operations
    if (_resumeOperation != null && !_resumeOperation!.isCompleted) {
      await _resumeOperation!.future;
      return;
    }

    // Cancel any ongoing pause operation
    if (_pauseOperation != null && !_pauseOperation!.isCompleted) {
      _pauseOperation!.complete();
    }

    _resumeOperation = Completer<void>();

    try {
      await _performResume();
    } catch (e, stackTrace) {
      _log.severe("Error during app resume", e, stackTrace);
    } finally {
      if (!_resumeOperation!.isCompleted) {
        _resumeOperation!.complete();
      }
      _resumeOperation = null;
    }
  }

  Future<void> _performResume() async {
    if (_firstLaunch) {
      // a delta sync can miss photos taken after a background launch
      _fullSyncPending =
          await _ref.read(backgroundWorkerFgServiceProvider).wasLaunchedInBackground() || _fullSyncPending;
      _firstLaunch = false;
    }

    // no need to resume because app was never really paused
    if (!_wasPaused && !_fullSyncPending) {
      _log.info("Resume skipped, app was never paused");
      return;
    }
    _wasPaused = false;

    await _handleBetaTimelineResume();
  }

  Future<void> _checkServer() async {
    final isAuthenticated = _ref.read(authProvider).isAuthenticated;

    // Needs to be logged in
    if (isAuthenticated) {
      // switch endpoint if needed
      await _ref.read(authProvider.notifier).setOpenApiServiceEndpoint();

      await _ref.read(serverInfoProvider.notifier).getServerVersion();
      // A big screen a phone signed in: back to its sign-in page if the phone signed it out meanwhile
      unawaited(_ref.read(pairedScreenCheckProvider).check());
      // Settings by light: the sessions made for other devices, unused for a day, deleted on a recent server
      unawaited(_cleanUpSettingsLight());
    }
  }

  /// Once the splash resumed the saved session at a start of the app, on every platform: a computer never goes
  /// through "paused" (Flutter enters it on iOS and Android only), so the resume alone would never reach it there
  Future<void> handleSessionResumed() => _cleanUpSettingsLight();

  /// Never in the way of the resume: a store not ready or a server that does not answer only skips it this time
  Future<void> _cleanUpSettingsLight() async {
    try {
      await _ref.read(settingsLightChildrenProvider.notifier).cleanUp();
    } catch (error) {
      _log.fine('Settings by light: no clean up this time: ${error.runtimeType}');
    }
  }

  Future<void> _safeRun(Future<void> Function() action, String debugName) async {
    if (!_shouldContinueOperation()) {
      return;
    }

    try {
      await action();
    } catch (e, stackTrace) {
      _log.warning("Error during $debugName operation", e, stackTrace);
    }
  }

  /// Without a server only the assets of this device are indexed and searched for 360° ones
  Future<void> _handleBetaTimelineResume() async {
    final hasServer = _ref.read(hasServerProvider);
    // not awaited yet, local sync should not wait for the server
    final serverCheck = _safeRun(_checkServer, "checkServer");

    unawaited(_ref.read(backgroundWorkerLockServiceProvider).lock());

    // Give isolates time to complete any ongoing database transactions
    await Future.delayed(const Duration(milliseconds: 500));

    if (!_shouldContinueOperation()) {
      _wasPaused = true;
      return;
    }

    final backgroundManager = _ref.read(backgroundSyncProvider);

    // Drop any sync that froze mid-flight while the app was suspended so resume
    // starts fresh instead of awaiting the stale task (#28082). cancelResumeSyncs
    // clears the task refs synchronously, so the syncs below see a clean slate.
    unawaited(backgroundManager.cancelResumeSyncs());

    if (!hasServer) {
      await _safeRun(() {
        final full = CurrentPlatform.isAndroid || _fullSyncPending;
        _fullSyncPending = false;
        return _ref.read(localSessionRefreshProvider)(full: full);
      }, "syncLocal");
      await serverCheck;
      await _checkPermissions();
      return;
    }

    final localSync = _safeRun(() async {
      final full = CurrentPlatform.isAndroid || _fullSyncPending;
      final finished = await backgroundManager.syncLocal(full: full);
      if (full && finished) {
        _fullSyncPending = false;
      }
    }, "syncLocal");

    await serverCheck;

    if (!_shouldContinueOperation()) {
      _wasPaused = true;
      return;
    }
    _ref.read(websocketProvider.notifier).connect();

    final isAlbumLinkedSyncEnable = _ref.read(appConfigProvider).backup.syncAlbums;

    try {
      bool syncSuccess = false;
      await Future.wait([
        localSync,
        _safeRun(() async {
          syncSuccess = await backgroundManager.syncRemote();
        }, "syncRemote"),
      ]);
      _ref.invalidate(memoryLaneProvider);
      _ref.invalidate(allMemoriesProvider);
      if (syncSuccess) {
        await Future.wait([
          _safeRun(backgroundManager.hashAssets, "hashAssets").then((_) {
            unawaited(_resumeBackup());
          }),
          _resumeBackup(),
          _safeRun(backgroundManager.syncCloudIds, "syncCloudIds"),
        ]);
      } else {
        await _safeRun(backgroundManager.hashAssets, "hashAssets");
      }

      if (isAlbumLinkedSyncEnable) {
        await _safeRun(backgroundManager.syncLinkedAlbum, "syncLinkedAlbum");
      }
    } catch (e, stackTrace) {
      _log.severe("Error during background sync", e, stackTrace);
    }

    await _checkPermissions();
  }

  Future<void> _checkPermissions() async {
    await _ref.read(notificationPermissionProvider.notifier).getNotificationPermission();

    await _ref.read(galleryPermissionNotifier.notifier).getGalleryPermissionStatus();
  }

  Future<void> _resumeBackup() async {
    final isEnableBackup = _ref.read(appConfigProvider).backup.enabled;

    if (isEnableBackup) {
      final currentUser = Store.tryGet(StoreKey.currentUser);
      if (currentUser != null) {
        await _safeRun(
          () => _ref.read(backupProvider.notifier).startForegroundBackup(currentUser.id),
          "handleBackupResume",
        );
      }
    }
  }

  // Helper method to check if operations should continue
  bool _shouldContinueOperation() {
    return [AppLifeCycleEnum.resumed, AppLifeCycleEnum.active].contains(state) &&
        (_resumeOperation?.isCompleted == false || _resumeOperation == null);
  }

  void handleAppInactivity() {
    state = AppLifeCycleEnum.inactive;
    // do not stop/clean up anything on inactivity: issued on every orientation change
  }

  Future<void> handleAppPause() async {
    state = AppLifeCycleEnum.paused;
    _wasPaused = true;
    _log.info("App paused");

    // Prevent overlapping pause operations
    if (_pauseOperation != null && !_pauseOperation!.isCompleted) {
      await _pauseOperation!.future;
      return;
    }

    // Cancel any ongoing resume operation
    if (_resumeOperation != null && !_resumeOperation!.isCompleted) {
      _resumeOperation!.complete();
    }

    _pauseOperation = Completer<void>();

    try {
      unawaited(_ref.read(backgroundWorkerLockServiceProvider).unlock());
      await _performPause();
    } catch (e, stackTrace) {
      _log.severe("Error during app pause", e, stackTrace);
    } finally {
      if (!_pauseOperation!.isCompleted) {
        _pauseOperation!.complete();
      }
      _pauseOperation = null;
    }
  }

  Future<void> _performPause() {
    if (_ref.read(authProvider).isAuthenticated) {
      _ref.read(backupProvider.notifier).stopForegroundBackup(reason: "the app being sent to the background");

      _ref.read(websocketProvider.notifier).disconnect();
    }

    return LogService.I.flush().catchError((_) {});
  }

  Future<void> handleAppDetached() async {
    state = AppLifeCycleEnum.detached;

    unawaited(_ref.read(backgroundWorkerLockServiceProvider).unlock());

    // Flush logs before closing database
    try {
      await LogService.I.flush();
    } catch (_) {}
  }

  void handleAppHidden() {
    state = AppLifeCycleEnum.hidden;
    // do not stop/clean up anything on inactivity: issued on every orientation change
  }
}

final appStateProvider = StateNotifierProvider<AppLifeCycleNotifier, AppLifeCycleEnum>((ref) {
  return AppLifeCycleNotifier(ref);
});
