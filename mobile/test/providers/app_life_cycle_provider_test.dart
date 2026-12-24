import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/log.model.dart';
import 'package:immich_mobile/domain/services/device_permission.service.dart';
import 'package:immich_mobile/domain/services/log.service.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';
import 'package:immich_mobile/models/auth/auth_state.model.dart';
import 'package:immich_mobile/models/server_info/server_version.model.dart';
import 'package:immich_mobile/providers/app_life_cycle.provider.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/background_sync.provider.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/providers/gallery_permission.provider.dart';
import 'package:immich_mobile/providers/infrastructure/local_session.provider.dart';
import 'package:immich_mobile/providers/infrastructure/memory.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/permission.provider.dart';
import 'package:immich_mobile/providers/server_info.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_light.provider.dart';
import 'package:immich_mobile/providers/websocket.provider.dart';
import 'package:immich_mobile/utils/upload_speed_calculator.dart';
import 'package:mocktail/mocktail.dart';
import 'package:permission_handler/permission_handler.dart';

import '../infrastructure/repository.mock.dart';
import '../repository.mocks.dart';
import '../service.mocks.dart';
import 'infrastructure/local_session.fake.dart';

class FakeLogMessage extends Fake implements LogMessage {}

class TestAuthNotifier extends AuthNotifier {
  TestAuthNotifier(Ref ref)
    : super(
        MockAuthService(),
        MockApiService(),
        MockUserService(),
        MockSecureStorageService(),
        MockWidgetService(),
        ref,
      ) {
    state = const AuthState(
      deviceId: 'device-1',
      userId: 'user-1',
      userEmail: 'user@example.com',
      name: 'User',
      profileImagePath: '',
      isAdmin: false,
      isAuthenticated: true,
    );
  }

  @override
  Future<String?> setOpenApiServiceEndpoint() async => 'http://test-server.com';

  void setAuthenticated(bool isAuthenticated) {
    state = state.copyWith(isAuthenticated: isAuthenticated);
  }
}

class TestWebsocketNotifier extends WebsocketNotifier {
  TestWebsocketNotifier(super.ref);

  int connectCount = 0;
  int disconnectCount = 0;
  bool throwOnConnect = true;
  final connectCalled = Completer<void>();

  @override
  void connect() {
    connectCount++;
    if (!connectCalled.isCompleted) {
      connectCalled.complete();
    }
    if (throwOnConnect) {
      throw StateError('unexpected websocket connection');
    }
  }

  @override
  void disconnect() => disconnectCount++;
}

class TestDriftBackupNotifier extends BackupNotifier {
  TestDriftBackupNotifier() : super(MockForegroundUploadService(), MockBackgroundUploadService(), UploadSpeedManager());
}

class TestNotificationPermissionNotifier extends NotificationPermissionNotifier {
  @override
  Future<PermissionStatus> getNotificationPermission() async => state;
}

class TestGalleryPermissionNotifier extends GalleryPermissionNotifier {
  TestGalleryPermissionNotifier() : super(DevicePermissionService(MockPermissionRepository()));

  @override
  Future<DevicePermissionStatus> getGalleryPermissionStatus() async => state;
}

/// The children of Settings by light, their clean up counted
class TestSettingsLightChildren extends SettingsLightChildrenNotifier {
  int cleanUps = 0;

  @override
  List<SettingsLightChild> build() => const [];

  @override
  Future<void> cleanUp({DateTime? now}) async => cleanUps++;
}

void main() {
  late LogService logService;
  late Completer<ServerVersion?> serverVersion;
  late MockServerInfoService serverInfoService;
  late MockBackgroundWorkerLockService lockService;
  late MockBackgroundWorkerFgService fgService;
  late MockBackgroundSyncManager backgroundSync;
  late ProviderContainer container;
  late TestWebsocketNotifier websocket;
  late AppLifeCycleNotifier lifeCycle;
  late Future<void> resume;
  late int serverVersionCount;
  late int memoryLaneBuilds;
  late List<String> localSessionCalls;
  late TestSettingsLightChildren settingsLight;

  setUpAll(() async {
    final logRepository = MockLogRepository();
    final settingsRepository = MockSettingsRepository();
    registerFallbackValue(FakeLogMessage());
    when(() => logRepository.truncate(limit: any(named: 'limit'))).thenAnswer((_) async {});
    when(() => logRepository.insert(any())).thenAnswer((_) async => true);
    when(() => settingsRepository.appConfig).thenReturn(const AppConfig(logLevel: LogLevel.info));
    logService = await LogService.init(
      logRepository: logRepository,
      settingsRepository: settingsRepository,
      storeService: MockStoreService(),
      shouldBuffer: false,
    );
  });

  tearDownAll(() => logService.dispose());

  setUp(() {
    serverVersion = Completer<ServerVersion?>();
    serverInfoService = MockServerInfoService();
    lockService = MockBackgroundWorkerLockService();
    fgService = MockBackgroundWorkerFgService();
    backgroundSync = MockBackgroundSyncManager();
    serverVersionCount = 0;
    memoryLaneBuilds = 0;
    localSessionCalls = [];

    when(() => serverInfoService.getServerVersion()).thenAnswer((_) {
      serverVersionCount++;
      return serverVersionCount == 1 ? serverVersion.future : Future<ServerVersion?>.value();
    });
    when(() => lockService.lock()).thenAnswer((_) async {});
    when(() => lockService.unlock()).thenAnswer((_) async {});
    when(() => fgService.wasLaunchedInBackground()).thenAnswer((_) async => false);
    when(() => backgroundSync.cancelResumeSyncs()).thenAnswer((_) async {});
    when(() => backgroundSync.syncLocal(full: any(named: 'full'))).thenAnswer((_) async => true);
    when(() => backgroundSync.syncRemote()).thenAnswer((_) async => true);
    when(() => backgroundSync.hashAssets()).thenAnswer((_) async {});

    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(TestAuthNotifier.new),
        serverInfoProvider.overrideWith((_) => ServerInfoNotifier(serverInfoService)),
        websocketProvider.overrideWith((ref) {
          return websocket = TestWebsocketNotifier(ref);
        }),
        backupProvider.overrideWith((_) => TestDriftBackupNotifier()),
        backgroundWorkerLockServiceProvider.overrideWithValue(lockService),
        backgroundWorkerFgServiceProvider.overrideWithValue(fgService),
        backgroundSyncProvider.overrideWithValue(backgroundSync),
        appConfigProvider.overrideWithValue(defaultConfig),
        notificationPermissionProvider.overrideWith((_) => TestNotificationPermissionNotifier()),
        galleryPermissionNotifier.overrideWith((_) => TestGalleryPermissionNotifier()),
        memoryLaneProvider.overrideWith((_) {
          memoryLaneBuilds++;
          return const [];
        }),
        localSessionProvider.overrideWith(FakeLocalSessionNotifier.new),
        localPanoramaScanProvider.overrideWithValue(() async => localSessionCalls.add('scan')),
        settingsLightChildrenProvider.overrideWith(() => settingsLight = TestSettingsLightChildren()),
      ],
    );
    lifeCycle = container.read(appStateProvider.notifier);
    container.read(settingsLightChildrenProvider);
    container.read(websocketProvider);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    container.dispose();
  });

  Future<void> startResume() async {
    await lifeCycle.handleAppPause();
    resume = lifeCycle.handleAppResume();
    await untilCalled(() => serverInfoService.getServerVersion());
  }

  Future<void> releaseResume() async {
    serverVersion.complete();
    await resume;
  }

  group('Settings by light: the clean up of the sessions made for other devices', () {
    test('at a return of the app after a pause', () async {
      websocket.throwOnConnect = false;
      await startResume();
      await releaseResume();
      await Future<void>.delayed(Duration.zero);
      expect(settingsLight.cleanUps, 1);
    });

    test('on a computer, which never goes through a pause: at the start of the session, not at each focus', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      // The window gets the focus again: Flutter says resumed, never paused before it
      await lifeCycle.handleAppResume();
      await lifeCycle.handleAppResume();
      expect(settingsLight.cleanUps, 0);
      // The splash resumed the saved session at the start of the app
      await lifeCycle.handleSessionResumed();
      expect(settingsLight.cleanUps, 1);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await lifeCycle.handleSessionResumed();
      expect(settingsLight.cleanUps, 2);
    });

    test('the splash asks it once the saved session is resumed, before the syncs, on every platform', () {
      final splash = File('lib/pages/common/splash_screen.page.dart').readAsStringSync();
      final resumed = splash.indexOf('if (!sessionResumed) {');
      final call = splash.indexOf('unawaited(lifeCycle.handleSessionResumed());');
      final connect = splash.indexOf('wsProvider.connect();');
      expect(resumed, greaterThan(0));
      expect(call, greaterThan(resumed));
      expect(connect, greaterThan(call));
      // No platform condition between the session resumed and the call
      expect(splash.substring(resumed, call), isNot(contains('CurrentPlatform')));
      expect(splash.substring(resumed, call), isNot(contains('Platform.is')));
    });
  });

  test('pause during resume does not reconnect websocket', () async {
    await startResume();
    await untilCalled(() => backgroundSync.syncLocal(full: false));
    await lifeCycle.handleAppPause();
    await releaseResume();

    expect(lifeCycle.state, AppLifeCycleEnum.paused);
    expect(serverVersionCount, 1);
    expect(websocket.disconnectCount, 2);
    expect(websocket.connectCount, 0);
  });

  test('local sync starts before the server answers', () async {
    websocket.throwOnConnect = false;
    await startResume();
    await untilCalled(() => backgroundSync.syncLocal(full: false));
    verifyNever(() => backgroundSync.syncRemote());

    await releaseResume();
    verify(() => backgroundSync.syncRemote()).called(1);
  });

  test('local sync runs after a short inactive moment', () async {
    websocket.throwOnConnect = false;
    await startResume();
    lifeCycle.handleAppInactivity();
    await resume;
    verifyNever(() => backgroundSync.syncLocal(full: false));

    await lifeCycle.handleAppResume();
    verify(() => backgroundSync.syncLocal(full: false)).called(1);
  });

  test('inactive resume retries when the app resumes again', () async {
    await startResume();
    await untilCalled(() => backgroundSync.syncLocal(full: false));
    lifeCycle.handleAppInactivity();
    await releaseResume();

    unawaited(lifeCycle.handleAppResume());
    await websocket.connectCalled.future;

    expect(lifeCycle.state, AppLifeCycleEnum.resumed);
    expect(serverVersionCount, 2);
    expect(websocket.disconnectCount, 1);
    expect(websocket.connectCount, 1);
  });

  test('pause after an inactive abort resumes once', () async {
    await startResume();
    lifeCycle.handleAppInactivity();
    await releaseResume();
    await lifeCycle.handleAppPause();

    unawaited(lifeCycle.handleAppResume());
    await websocket.connectCalled.future;
    unawaited(lifeCycle.handleAppResume());
    await Future<void>.delayed(Duration.zero);

    expect(lifeCycle.state, AppLifeCycleEnum.resumed);
    expect(serverVersionCount, 2);
    expect(websocket.disconnectCount, 2);
    expect(websocket.connectCount, 1);
  });

  test('resume re-queries the memory lane', () async {
    container.listen(memoryLaneProvider, (_, _) {});
    expect(memoryLaneBuilds, 1);

    await lifeCycle.handleAppPause();
    websocket.throwOnConnect = false;
    serverVersion.complete();
    await lifeCycle.handleAppResume();
    await Future<void>.delayed(Duration.zero);

    expect(memoryLaneBuilds, 2);
  });

  test('first resume runs when the app was launched in the background', () async {
    when(() => fgService.wasLaunchedInBackground()).thenAnswer((_) async => true);
    websocket.throwOnConnect = false;
    serverVersion.complete();
    await lifeCycle.handleAppResume();

    expect(lifeCycle.state, AppLifeCycleEnum.resumed);
    expect(serverVersionCount, 1);
    expect(websocket.connectCount, 1);
    verify(() => backgroundSync.syncLocal(full: true)).called(1);

    await lifeCycle.handleAppPause();
    await lifeCycle.handleAppResume();

    verify(() => backgroundSync.syncLocal(full: false)).called(1);
  });

  test('first resume runs when the splash requested a full resume', () async {
    websocket.throwOnConnect = false;
    serverVersion.complete();
    lifeCycle.requestFullResume();
    await lifeCycle.handleAppResume();

    expect(serverVersionCount, 1);
    expect(websocket.connectCount, 1);
    verify(() => backgroundSync.syncLocal(full: true)).called(1);
  });

  test('a background launch does not resume twice without a pause', () async {
    when(() => fgService.wasLaunchedInBackground()).thenAnswer((_) async => true);
    websocket.throwOnConnect = false;
    serverVersion.complete();
    await lifeCycle.handleAppResume();
    await lifeCycle.handleAppResume();

    expect(serverVersionCount, 1);
    expect(websocket.connectCount, 1);
    verify(() => backgroundSync.syncLocal(full: true)).called(1);
  });

  test('pause before the first sync keeps the full sync for the next resume', () async {
    when(() => fgService.wasLaunchedInBackground()).thenAnswer((_) async => true);
    websocket.throwOnConnect = false;
    resume = lifeCycle.handleAppResume();
    await untilCalled(() => serverInfoService.getServerVersion());
    await lifeCycle.handleAppPause();
    await releaseResume();

    await lifeCycle.handleAppResume();

    verify(() => backgroundSync.syncLocal(full: true)).called(1);
  });

  test('full sync runs again when it was cancelled', () async {
    when(() => backgroundSync.syncLocal(full: true)).thenAnswer((_) async => false);
    websocket.throwOnConnect = false;
    serverVersion.complete();
    lifeCycle.requestFullResume();
    await lifeCycle.handleAppResume();
    verify(() => backgroundSync.syncLocal(full: true)).called(1);

    await lifeCycle.handleAppPause();
    await lifeCycle.handleAppResume();
    verify(() => backgroundSync.syncLocal(full: true)).called(1);
  });

  group('without a server', () {
    setUp(() async {
      (container.read(authProvider.notifier) as TestAuthNotifier).setAuthenticated(false);
      await container.read(localSessionProvider.notifier).enter();
      when(() => backgroundSync.syncLocal(full: any(named: 'full'))).thenAnswer((invocation) async {
        localSessionCalls.add('syncLocal');
        return true;
      });
    });

    test('resume only indexes the device, then looks for 360° media', () async {
      await lifeCycle.handleAppPause();
      await lifeCycle.handleAppResume();

      expect(lifeCycle.state, AppLifeCycleEnum.resumed);
      expect(localSessionCalls, ['syncLocal', 'scan']);
      verify(() => backgroundSync.syncLocal(full: false)).called(1);
      verifyNever(() => backgroundSync.syncRemote());
      verifyNever(() => backgroundSync.hashAssets());
      verifyNever(() => backgroundSync.syncCloudIds());
      verifyNever(() => backgroundSync.syncLinkedAlbum());
      expect(serverVersionCount, 0);
      expect(websocket.connectCount, 0);
    });

    test('a background launch still gets its full sync', () async {
      when(() => fgService.wasLaunchedInBackground()).thenAnswer((_) async => true);

      await lifeCycle.handleAppResume();

      expect(localSessionCalls, ['syncLocal', 'scan']);
      verify(() => backgroundSync.syncLocal(full: true)).called(1);
      verifyNever(() => backgroundSync.syncRemote());
    });

    test('connecting a server brings the whole resume back', () async {
      await container.read(localSessionProvider.notifier).leave();
      (container.read(authProvider.notifier) as TestAuthNotifier).setAuthenticated(true);
      websocket.throwOnConnect = false;
      serverVersion.complete();

      await lifeCycle.handleAppPause();
      await lifeCycle.handleAppResume();

      expect(localSessionCalls, ['syncLocal'], reason: 'no scan for 360° media of the device');
      verify(() => backgroundSync.syncRemote()).called(1);
      verify(() => backgroundSync.hashAssets()).called(1);
      expect(serverVersionCount, 1);
      expect(websocket.connectCount, 1);
    });
  });

  test('first resume is skipped on a normal launch', () async {
    await lifeCycle.handleAppResume();

    expect(lifeCycle.state, AppLifeCycleEnum.resumed);
    expect(serverVersionCount, 0);
    expect(websocket.connectCount, 0);
  });
}
