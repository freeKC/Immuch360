import 'dart:async';

import 'package:background_downloader/background_downloader.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/constants/constants.dart';
import 'package:immich_mobile/data/data_controller.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/settings_key.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/background_worker.service.dart';
import 'package:immich_mobile/domain/services/hash.service.dart';
import 'package:immich_mobile/domain/services/local_sync.service.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/domain/services/sync_linked_album.service.dart';
import 'package:immich_mobile/domain/services/sync_stream.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/infrastructure/sync.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/services/background_upload.service.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:mocktail/mocktail.dart';

import '../../fixtures/user.stub.dart';
import '../../service.mocks.dart';

class MockDataController extends Mock implements DataController {}

class MockLocalSyncService extends Mock implements LocalSyncService {}

class MockSyncStreamService extends Mock implements SyncStreamService {}

class MockHashService extends Mock implements HashService {}

class MockSyncLinkedAlbumService extends Mock implements SyncLinkedAlbumService {}

void main() {
  late BackgroundWorkerBgService sut;
  late MockLocalSyncService mockLocalSyncService;
  late MockHashService mockHashService;
  late MockSyncStreamService mockRemoteSyncService;
  late MockBackgroundUploadService mockBackgroundUploadService;
  late MockDataController mockDataController;
  late MockNativeSyncApi mockNativeSyncApi;
  late MockForegroundUploadService mockForegroundUploadService;
  late MockSyncLinkedAlbumService mockSyncLinkedAlbumService;
  late int albumSteps;
  late Drift db;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    registerFallbackValue(Completer<void>());
    registerFallbackValue(const UploadCallbacks());

    db = Drift(drift.DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    await SettingsRepository.ensureInitialized(db);
    await SettingsRepository.instance.write(SettingsKey.backupEnabled, true);
    // Immuch360 runs the remote sync, the hashing and the backup with a server session only
    await StoreService.init(storeRepository: StoreRepository(db), listenUpdates: false);
    await Store.put(StoreKey.accessToken, 'token');
    await SettingsRepository.instance.write(SettingsKey.backupSyncAlbums, true);
  });

  tearDownAll(() async {
    debugDefaultTargetPlatformOverride = null;
    await db.close();
  });

  setUp(() async {
    // The cleanup of an earlier test disposed the store: it comes back from the database, with the server session
    await StoreService.init(storeRepository: StoreRepository(db), listenUpdates: false);
    await Store.populateCache();
    await Store.put(StoreKey.accessToken, 'token');

    mockLocalSyncService = MockLocalSyncService();
    mockHashService = MockHashService();
    final mockUserService = MockUserService();
    mockRemoteSyncService = MockSyncStreamService();
    mockBackgroundUploadService = MockBackgroundUploadService();
    mockForegroundUploadService = MockForegroundUploadService();
    mockSyncLinkedAlbumService = MockSyncLinkedAlbumService();

    when(() => mockLocalSyncService.sync()).thenAnswer((_) async {});
    when(() => mockHashService.hashAssets()).thenAnswer((_) async {});
    when(() => mockUserService.tryGetMyUser()).thenReturn(UserStub.admin);
    when(() => mockUserService.watchMyUser()).thenAnswer((_) => const Stream.empty());
    when(() => mockBackgroundUploadService.getActiveTasks(kBackupGroup)).thenAnswer((_) async => []);
    when(() => mockBackgroundUploadService.uploadBackupCandidates(any())).thenAnswer((_) async {});
    when(() => mockBackgroundUploadService.resume()).thenAnswer((_) async {});
    mockDataController = MockDataController();
    when(() => mockDataController.close()).thenAnswer((_) async {});
    mockNativeSyncApi = MockNativeSyncApi();
    when(() => mockNativeSyncApi.cancelHashing()).thenAnswer((_) async {});
    albumSteps = 0;
    when(
      () => mockSyncLinkedAlbumService.syncLinkedAlbums(any(), cancellation: any(named: 'cancellation')),
    ).thenAnswer((_) async => albumSteps += 1);

    sut = BackgroundWorkerBgService(
      dataController: mockDataController,
      apiService: MockApiService(),
      overrides: [
        // The cleanup goes through to the close of the databases
        nativeSyncApiProvider.overrideWithValue(mockNativeSyncApi),
        localSyncServiceProvider.overrideWithValue(mockLocalSyncService),
        syncStreamServiceProvider.overrideWithValue(mockRemoteSyncService),
        hashServiceProvider.overrideWithValue(mockHashService),
        currentUserProvider.overrideWith((ref) => CurrentUserProvider(mockUserService)),
        foregroundUploadServiceProvider.overrideWithValue(mockForegroundUploadService),
        backgroundUploadServiceProvider.overrideWithValue(mockBackgroundUploadService),
        syncLinkedAlbumServiceProvider.overrideWithValue(mockSyncLinkedAlbumService),
      ],
    );
  });

  group('onAndroidUpload', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) async => true);
    });

    tearDown(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);

    void stubUploads(Future<void> Function(UploadCallbacks callbacks) uploads) {
      when(
        () => mockForegroundUploadService.uploadCandidates(
          any(),
          any(),
          callbacks: any(named: 'callbacks'),
          useSequentialUpload: true,
        ),
      ).thenAnswer((invocation) => uploads(invocation.namedArguments[#callbacks] as UploadCallbacks));
    }

    test('syncs again and adds the uploads to their albums when the run ends', () async {
      stubUploads((callbacks) async => callbacks.onSuccess?.call('local-1', 'remote-1'));

      await sut.onAndroidUpload(20);

      verify(() => mockRemoteSyncService.sync()).called(2);
      expect(albumSteps, 1);
    });

    test('adds earlier uploads to their albums when nothing was uploaded', () async {
      stubUploads((_) async {});

      await sut.onAndroidUpload(20);

      expect(albumSteps, 1);
    });

    test('adds the uploads to their albums every 10 uploads', () {
      fakeAsync((async) {
        stubUploads((callbacks) async {
          for (var i = 0; i < 10; i++) {
            callbacks.onSuccess?.call('local-$i', 'remote-$i');
          }
          await Future<void>.delayed(const Duration(minutes: 5));
        });

        unawaited(sut.onAndroidUpload(20));
        async.elapse(const Duration(seconds: 10));

        expect(albumSteps, 1);
      });
    });

    test('runs one album step at a time', () {
      fakeAsync((async) {
        final albumStep = Completer<void>();
        when(
          () => mockSyncLinkedAlbumService.syncLinkedAlbums(any(), cancellation: any(named: 'cancellation')),
        ).thenAnswer((_) {
          albumSteps += 1;
          return albumStep.future;
        });
        stubUploads((callbacks) async {
          for (var i = 0; i < 100; i++) {
            callbacks.onSuccess?.call('local-$i', 'remote-$i');
          }
        });

        unawaited(sut.onAndroidUpload(20));
        async.flushMicrotasks();
        expect(albumSteps, 1);

        albumStep.complete();
        async.flushMicrotasks();
        expect(albumSteps, 2);
      });
    });

    test('leaves the albums alone when the run times out', () {
      fakeAsync((async) {
        stubUploads((callbacks) async {
          callbacks.onSuccess?.call('local-1', 'remote-1');
          await Future<void>.delayed(const Duration(minutes: 20));
        });

        unawaited(sut.onAndroidUpload(20));
        async.elapse(const Duration(minutes: 21));

        expect(albumSteps, 0);
      });
    });
  });

  group('onIosUpload', () {
    test('lists a new batch only after the remote sync finished', () async {
      final remoteSync = Completer<bool>();
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) => remoteSync.future);

      final upload = sut.onIosUpload(true, 20);
      await pumpEventQueue();
      verifyNever(() => mockBackgroundUploadService.uploadBackupCandidates(any()));

      remoteSync.complete(true);
      await upload;
      verify(() => mockBackgroundUploadService.uploadBackupCandidates(UserStub.admin.id)).called(1);
    });

    test('does not list a new batch when the remote sync fails', () async {
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) async => false);

      await sut.onIosUpload(true, 20);

      verifyNever(() => mockBackgroundUploadService.uploadBackupCandidates(any()));
    });

    test('does not list a new batch when the run times out before the remote sync finished', () {
      fakeAsync((async) {
        final remoteSync = Completer<bool>();
        when(() => mockRemoteSyncService.sync()).thenAnswer((_) => remoteSync.future);

        unawaited(sut.onIosUpload(true, 20));
        async.elapse(const Duration(seconds: 20));
        // a cancelled sync can still return true
        remoteSync.complete(true);
        async.flushMicrotasks();

        verifyNever(() => mockBackgroundUploadService.uploadBackupCandidates(any()));
      });
    });

    test('resumes pending uploads without waiting for the remote sync', () async {
      final remoteSync = Completer<bool>();
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) => remoteSync.future);
      when(
        () => mockBackgroundUploadService.getActiveTasks(kBackupGroup),
      ).thenAnswer((_) async => [UploadTask(url: 'https://example.com', filename: 'photo.jpg')]);

      final upload = sut.onIosUpload(true, 20);
      await pumpEventQueue();
      verify(() => mockBackgroundUploadService.resume()).called(1);

      remoteSync.complete(true);
      await upload;
    });

    test('adds earlier uploads to their albums after the remote sync', () async {
      final remoteSync = Completer<bool>();
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) => remoteSync.future);
      when(
        () => mockBackgroundUploadService.getActiveTasks(kBackupGroup),
      ).thenAnswer((_) async => [UploadTask(url: 'https://example.com', filename: 'photo.jpg')]);

      final upload = sut.onIosUpload(true, 20);
      await pumpEventQueue();
      verify(() => mockRemoteSyncService.sync()).called(1);
      expect(albumSteps, 0);

      remoteSync.complete(true);
      await upload;
      expect(albumSteps, 1);
    });

    test('without a server session indexes the device only', () async {
      // The next setUp puts it back: the cleanup of the worker disposes the store, which Store follows since upstream
      // pull request 33442
      await Store.delete(StoreKey.accessToken);

      await sut.onIosUpload(true, 20);

      verify(() => mockLocalSyncService.sync()).called(1);
      verifyNever(() => mockRemoteSyncService.sync());
      verifyNever(() => mockHashService.hashAssets());
      verifyNever(() => mockBackgroundUploadService.getActiveTasks(any()));
    });
  });

  // The native side destroys the engine on the answer of cancel(): until then the databases stay open for the work
  // still running, and they close once
  group('cancel', () {
    test('during the Android upload closes the databases once, after the running local sync returned', () async {
      final localSync = Completer<void>();
      when(() => mockLocalSyncService.sync()).thenAnswer((_) => localSync.future);
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) async => true);

      final upload = sut.onAndroidUpload(20);
      await pumpEventQueue();
      final cancel = sut.cancel();
      await pumpEventQueue();
      verifyNever(() => mockDataController.close());

      localSync.complete();
      await cancel;
      await upload;
      verify(() => mockDataController.close()).called(1);
      // Cancelled: nothing more starts after the local sync
      verifyNever(() => mockRemoteSyncService.sync());
    });

    test('during the iOS upload closes the databases once, after the running local sync returned', () async {
      final localSync = Completer<void>();
      when(() => mockLocalSyncService.sync()).thenAnswer((_) => localSync.future);
      when(() => mockRemoteSyncService.sync()).thenAnswer((_) async => true);

      final upload = sut.onIosUpload(true, 20);
      await pumpEventQueue();
      final cancel = sut.cancel();
      await pumpEventQueue();
      verifyNever(() => mockDataController.close());

      localSync.complete();
      await cancel;
      await upload;
      verify(() => mockDataController.close()).called(1);
    });

    test('before any work closes the databases at once', () async {
      await sut.cancel();

      verify(() => mockDataController.close()).called(1);
    });

    test('closes the databases at the wait limit when the running sync never returns', () {
      fakeAsync((async) {
        when(() => mockLocalSyncService.sync()).thenAnswer((_) => Completer<void>().future);
        unawaited(sut.onAndroidUpload(20));
        async.flushMicrotasks();

        var answered = false;
        unawaited(sut.cancel().then((_) => answered = true));
        async.elapse(BackgroundWorkerBgService.cancelWaitLimit - const Duration(seconds: 1));
        verifyNever(() => mockDataController.close());
        expect(answered, isFalse);

        async.elapse(const Duration(seconds: 2));
        verify(() => mockDataController.close()).called(1);
        expect(answered, isTrue);
      });
    });

    test('twice closes the databases once', () async {
      await Future.wait([sut.cancel(), sut.cancel()]);

      verify(() => mockDataController.close()).called(1);
    });

    test('makes an upload asked afterwards answer once the cleanup is done, without running', () async {
      final cancel = sut.cancel();
      final upload = sut.onAndroidUpload(20);

      expect(await upload, isFalse);
      await cancel;
      verifyNever(() => mockLocalSyncService.sync());
      verify(() => mockDataController.close()).called(1);
    });
  });
}
