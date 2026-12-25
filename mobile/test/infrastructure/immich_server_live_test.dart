// The app's own API code against real Immich servers: the sign in, what the sign in page reads, the version rule, the
// search, the whole sync stream and the updates the viewer sends, with the generated client of the app (built from the
// 3.4.3 OpenAPI spec) and its compatibility patches. Then the backup path as a fresh install runs it (lot
// SYNC-FAIL-TRUTH, issue 32): the remote sync itself (SyncStreamService.sync(), the reset of the first run included)
// writing the server's stream into the app's Drift database, the candidates of the backup, one upload with the app's
// upload code and fields, the same file again (a duplicate), the next sync; and an account whose "mobile-app" metadata
// has numbers for its coordinates, the row that stopped every sync of release 61; and the first sync of a device signed
// in by light with a session the other device made for it (lot VQ6-SETTINGS-LIGHT).
//
// Run only on a machine with test servers (the build host ai1; the workflow immuch360-immich-live.yml on a GitHub
// runner): IMMUCH_LIVE_IMMICH lists env files written by the seed of the compat server (URL, email, password of an
// admin; never printed), separated by commas. Without it every test is skipped. The tests upload two photos and make
// one account on each server, and delete them at the end.
//
//   IMMUCH_LIVE_IMMICH=$HOME/immich4-ready/secrets-2384.env,$HOME/immich4-ready/secrets-2385.env \
//     flutter test test/infrastructure/immich_server_live_test.dart

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:background_downloader/background_downloader.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:immich_mobile/constants/constants.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/local/album.drift.dart';
import 'package:immich_mobile/data/db/main/table/local/album_asset.drift.dart';
import 'package:immich_mobile/data/db/main/table/local/asset.drift.dart';
import 'package:immich_mobile/data/db/main/table/remote/asset.drift.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/models/sync_event.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/domain/services/sync_stream.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/infrastructure/repositories/local_asset.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/search_api.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/sync_api.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/sync_migration.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/sync_stream.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/trashed_local_asset.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/user_api.repository.dart';
import 'package:immich_mobile/models/search/search_filter.model.dart';
import 'package:immich_mobile/providers/pairing/phone_pairing.provider.dart';
import 'package:immich_mobile/repositories/asset_api.repository.dart';
import 'package:immich_mobile/repositories/asset_media.repository.dart';
import 'package:immich_mobile/repositories/auth_api.repository.dart';
import 'package:immich_mobile/repositories/folder_api.repository.dart';
import 'package:immich_mobile/repositories/partner_api.repository.dart';
import 'package:immich_mobile/repositories/permission.repository.dart';
import 'package:immich_mobile/repositories/upload.repository.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/services/server_info.service.dart';
import 'package:immich_mobile/utils/option.dart';
import 'package:immich_mobile/utils/semver.dart';
import 'package:immich_mobile/utils/version_compatibility.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openapi/api.dart' hide SearchFilter;

/// The version of the app the stores have today, whose major is behind an Immich 4 server
const _appVersion = SemVer(major: 3, minor: 4, patch: 8);

/// Adds the access token of the sign in to every request, as the native HTTP client of the app does
class _SignedInClient extends http.BaseClient {
  _SignedInClient(this._inner);

  final http.Client _inner;
  String? token;

  /// Each request sent: its method, its path and the body of a plain request
  final sent = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final token = this.token;
    if (token != null) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    sent.add('${request.method} ${request.url.path} ${request is http.Request ? request.body : ''}');
    return _inner.send(request);
  }
}

// The device's media and permissions: the sync reaches them only to move a photo deleted on the server to the trash of
// an Android phone, an option that is off
class _NoDeviceMedia extends Mock implements AssetMediaRepository {}

class _NoDevicePermission extends Mock implements DevicePermissionRepository {}

// Keeps the FileDownloader singleton of the upload repository off the disk and off the platform channels
class _NoStorage extends Fake implements PersistentStorage {
  @override
  Future<void> initialize() async {}
}

final _random = Random.secure();

/// A photo of the device that the server has never seen: a JPEG of the fixtures with bytes of its own after its end
List<int> _newPhoto() => [
  ...File('test/fixtures/android_lab/lab_thumbnail.jpg').readAsBytesSync(),
  ...List.generate(32, (_) => _random.nextInt(256)),
];

String _checksum(List<int> bytes) => base64.encode(sha1.convert(bytes).bytes);

/// A throwaway password, never printed
String _password() {
  const letters = 'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  return List.generate(24, (_) => letters[_random.nextInt(letters.length)]).join();
}

/// The database of a fresh install
/// The users a broken install's database held before the update (issue 32): none, the other users only, or all of them
enum _Kept { none, others, all }

Drift _freshDatabase() => Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));

/// The remote sync as the app builds it, writing into [db]
SyncStreamService _syncService(ApiService api, Drift db) => SyncStreamService(
  syncApiRepository: SyncApiRepository(api),
  syncStreamRepository: SyncStreamRepository(db),
  localAssetRepository: LocalAssetRepository(db),
  trashedLocalAssetRepository: TrashedLocalAssetRepository(db),
  assetMediaRepository: _NoDeviceMedia(),
  permissionRepository: _NoDevicePermission(),
  syncMigrationRepository: SyncMigrationRepository(db),
  api: api,
);

/// The photo [localId] of the device, in its album Camera chosen for the backup, hashed as the app hashes it
Future<void> _devicePhoto(Drift db, String localId, File file) async {
  await db
      .into(db.localAlbumEntity)
      .insertOnConflictUpdate(
        LocalAlbumEntityCompanion.insert(id: 'camera', name: 'Camera', backupSelection: BackupSelection.selected),
      );
  await db
      .into(db.localAssetEntity)
      .insert(
        LocalAssetEntityCompanion.insert(
          id: localId,
          name: file.uri.pathSegments.last,
          type: AssetType.image,
          checksum: Value(_checksum(file.readAsBytesSync())),
        ),
      );
  await db
      .into(db.localAlbumAssetEntity)
      .insert(LocalAlbumAssetEntityCompanion.insert(assetId: localId, albumId: 'camera'));
}

/// The upload of the backup: the app's upload code with the fields it sends (foreground_upload.service.dart)
Future<UploadResult> _upload(File file, String localId) => UploadRepository().uploadFile(
  file: file,
  originalFileName: file.uri.pathSegments.last,
  fields: {
    'deviceAssetId': localId,
    'deviceId': 'immuch360-live-test',
    'fileCreatedAt': DateTime.utc(2026, 12, 24, 12).toIso8601String(),
    'fileModifiedAt': DateTime.utc(2026, 12, 24, 12).toIso8601String(),
    'isFavorite': 'false',
    'duration': '0',
  },
  cancelToken: null,
  logContext: 'live[$localId]',
);

/// Runs the remote sync [sync] as the app does, again a second later when it stops on a FOREIGN KEY of the app's
/// database: a sync while the server's jobs still work on new uploads may meet the exif of a photo before the photo
/// (seen on Immich 3.4.3 and 4.0.0, issue 32's lot); the app's next sync takes both, and so does this one. Any other
/// failure fails the test at once
Future<bool> _sync(SyncStreamService sync) async {
  for (var attempt = 1; ; attempt++) {
    try {
      return await sync.sync();
    } on SqliteException catch (error) {
      if (error.extendedResultCode != 787 || attempt == 10) {
        rethrow;
      }
      // ignore: avoid_print
      print('sync attempt $attempt stopped on ${error.message}; again in a second');
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }
}

/// Syncs [sync] into [db] until the remote asset [id] is there: the server streams a new asset once it is a moment old
/// (the app syncs again on the websocket's event), at most ten times a second apart
Future<RemoteAssetEntityData?> _syncUntil(SyncStreamService sync, Drift db, String id) async {
  for (var attempt = 0; attempt < 10; attempt++) {
    expect(await _sync(sync), isTrue, reason: 'the sync after the upload');
    final asset = await (db.select(db.remoteAssetEntity)..where((asset) => asset.id.equals(id))).getSingleOrNull();
    if (asset != null) {
      return asset;
    }
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  return null;
}

List<String> _doneMigrations() => (jsonDecode(Store.get(StoreKey.syncMigrationStatus, '[]')) as List).cast<String>();

Map<String, String> _readEnv(String path) => {
  for (final line in File(path).readAsLinesSync())
    if (line.contains('=') && !line.trimLeft().startsWith('#'))
      line.substring(0, line.indexOf('=')).trim(): line.substring(line.indexOf('=') + 1).trim(),
};

void main() {
  final files = (Platform.environment['IMMUCH_LIVE_IMMICH'] ?? '').split(',').where((f) => f.trim().isNotEmpty);
  if (files.isEmpty) {
    test('Immich servers', () {}, skip: 'set IMMUCH_LIVE_IMMICH to the env files of the test servers');
    return;
  }

  final storeDb = _freshDatabase();
  setUpAll(() async {
    await StoreService.init(storeRepository: StoreRepository(storeDb));
    FileDownloader(persistentStorage: _NoStorage());
  });
  tearDownAll(storeDb.close);

  for (final file in files) {
    final env = _readEnv(file.trim());
    final url = env['IMMUCH_COMPAT_URL_WSL']!;

    group('Immich at $url', () {
      late http.Client inner;
      late _SignedInClient client;
      late ApiService api;
      late Drift db;
      late SemVer serverVersion;
      late String adminToken;
      late String userId;
      final directory = Directory.systemTemp.createTempSync('immuch360_live_');

      setUpAll(() async {
        inner = http.Client();
        client = _SignedInClient(inner);
        NetworkRepository.client = client;
        api = ApiService();
        // The address typed on the sign in page: /.well-known/immich, then the ping of the API
        final endpoint = await api.resolveEndpoint(url);
        expect(endpoint, '$url/api');
        api.setEndpoint(endpoint);
        db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));

        final login = await AuthApiRepository(api).login(env['IMMUCH_COMPAT_EMAIL']!, env['IMMUCH_COMPAT_PASSWORD']!);
        client.token = adminToken = login.accessToken;
        userId = login.userId;
        // Where the upload repository sends the backup
        await Store.put(StoreKey.serverEndpoint, endpoint);
      });

      tearDownAll(() async {
        await db.close();
        inner.close();
        directory.deleteSync(recursive: true);
      });

      /// Deletes the assets [ids] of the signed in user from the server, trash included
      Future<void> deleteFromServer(List<String> ids) =>
          api.assetsApi.deleteAssets(AssetBulkDeleteDto(ids: ids, force: const Optional.present(true)));

      /// A new photo of the device, as a file
      File newPhotoFile(String name) => File('${directory.path}/$name')..writeAsBytesSync(_newPhoto());

      /// The session of a fresh install: a sign in of its own, whose acknowledgements on the server start empty (the
      /// session of the other tests already acknowledged the stream); the admin's session comes back after the test
      Future<void> freshSession() async {
        final login = await AuthApiRepository(api).login(env['IMMUCH_COMPAT_EMAIL']!, env['IMMUCH_COMPAT_PASSWORD']!);
        client.token = login.accessToken;
        addTearDown(() => client.token = adminToken);
      }

      test('the sign in page reads the version, the features and the config, and warns of nothing', () async {
        final info = ServerInfoService(api, db.backupRepository);
        final version = await info.getServerVersion();
        final features = await info.getServerFeatures();
        final config = await info.getServerConfig();
        expect(version, isNotNull, reason: 'GET /server/version read by the app');
        expect(features, isNotNull, reason: 'GET /server/features read by the app');
        expect(config, isNotNull, reason: 'GET /server/config read by the app');
        expect(features!.passwordLogin, isTrue);
        serverVersion = version!;
        // ignore: avoid_print
        print('server $url: $serverVersion');

        expect(
          getVersionCompatibilityMessage(serverVersion: serverVersion, appVersion: _appVersion),
          isNull,
          reason: 'app $_appVersion on Immich $serverVersion',
        );
        expect(await info.getDiskInfo(), isNotNull, reason: 'GET /server/storage');
      });

      test('the user, the partners and the folders', () async {
        final user = await UserApiRepository(api.usersApi).getMyUser();
        expect(user?.email, env['IMMUCH_COMPAT_EMAIL']);
        final partners = await api.partnersApi.getPartners(PartnerDirection.sharedBy);
        expect(partners, isNotNull);
        expect(await FolderApiRepository(api.viewApi).getAllUniquePaths(), isNotEmpty);
      });

      test('the search by file name finds the photo, and the search with no hit answers an empty page', () async {
        final search = SearchApiRepository(api.searchApi);
        const filter = SearchFilter(
          filename: 'pano_lilienstein',
          people: {},
          location: SearchLocationFilter(),
          camera: SearchCameraFilter(),
          date: SearchDateFilter(),
          display: SearchDisplayFilters(isNotInAlbum: false, isArchive: false, isFavorite: false),
          rating: SearchRatingFilter(),
          mediaType: AssetType.other,
        );
        final found = await search.search(filter, 1);
        expect(found?.assets.items.map((asset) => asset.originalFileName), contains('pano_lilienstein.jpg'));

        final none = await search.search(filter.copyWith(filename: 'no-such-file-name-anywhere'), 1);
        expect(none?.assets.items, isEmpty);
      });

      test('the whole sync stream parses, with the types the app asks for this server', () async {
        final events = <SyncEvent>[];
        await SyncApiRepository(api).streamChanges(
          (batch, abort, reset) async => events.addAll(batch),
          serverVersion: SemVer(major: serverVersion.major, minor: serverVersion.minor, patch: serverVersion.patch),
          httpClient: client,
        );
        final types = {for (final event in events) event.type};
        // ignore: avoid_print
        print('sync stream of $url: ${events.length} events, ${types.map((type) => type.toJson()).toList()..sort()}');
        expect(types, containsAll([SyncEntityType.authUserV2, SyncEntityType.assetV2, SyncEntityType.albumV2]));
        expect(types, isNot(contains(SyncEntityType.assetV1)), reason: 'the version 1 assets are gone in 4.0');
      });

      test('the viewer\'s updates: description, rating, favorite, and the partner in the timeline', () async {
        final assets = AssetApiRepository(api.assetsApi, api.stacksApi, api.trashApi);
        final found = await api.searchApi.searchAssets(
          MetadataSearchDto(
            originalFileName: const Optional.present('flat_wide_street_01'),
            size: const Optional.present(1),
          ),
        );
        final id = found!.assets.items.single.id;

        await assets.updateDescription(id, 'Checked by Immuch360');
        await assets.updateRating(id, 4);
        await assets.update([id], isFavorite: const Option.some(true));
        final changed = await api.assetsApi.getAssetInfo(id);
        expect(changed?.exifInfo.orElse(null)?.description.orElse(null), 'Checked by Immuch360');
        expect(changed?.exifInfo.orElse(null)?.rating.orElse(null), 4);
        expect(changed?.isFavorite, isTrue);

        await assets.updateDescription(id, '');
        await assets.updateRating(id, null);
        await assets.update([id], isFavorite: const Option.some(false));
        final back = await api.assetsApi.getAssetInfo(id);
        expect(back?.isFavorite, isFalse);
        expect(back?.exifInfo.orElse(null)?.rating.orElse(null), isNull);

        // The partner who shares with the user: the one whose photos the timeline may show
        final partner = (await api.partnersApi.getPartners(PartnerDirection.sharedWith))!.single;
        final partners = PartnerApiRepository(api.partnersApi);
        expect((await partners.update(partner.id, inTimeline: true)).inTimeline, isTrue);
        expect((await partners.update(partner.id, inTimeline: false)).inTimeline, isFalse);
      });

      test('the first sync of a fresh install: the reset of the first run, the stream in the database', () async {
        await freshSession();
        final syncDb = _freshDatabase();
        addTearDown(syncDb.close);
        await Store.put(StoreKey.syncMigrationStatus, '[]');

        expect(await _sync(_syncService(api, syncDb)), isTrue, reason: 'SyncStreamService.sync() of a fresh install');

        // The four DELETE /sync/ack of a first run are recorded only once each answered
        expect(
          _doneMigrations(),
          containsAll([
            SyncMigrationTask.v20260701_ResetAlbumsV1.name,
            SyncMigrationTask.v20260128_ResetExifV1.name,
            SyncMigrationTask.v20260128_ResetAssetV1.name,
            SyncMigrationTask.v20260597_ResetAssetV1AssetV2.name,
          ]),
        );
        final mine = await (syncDb.select(
          syncDb.remoteAssetEntity,
        )..where((asset) => asset.ownerId.equals(userId) & asset.deletedAt.isNull())).get();
        final onServer = await api.searchApi.searchAssets(MetadataSearchDto(size: const Optional.present(1000)));
        final users = await syncDb.select(syncDb.userEntity).get();
        final albums = await syncDb.select(syncDb.remoteAlbumEntity).get();
        // ignore: avoid_print
        print(
          'first sync of $url: ${mine.length} assets of the user, ${users.length} users, ${albums.length} albums in '
          'the database; the server finds ${onServer?.assets.items.length} assets of the user in its timeline',
        );
        expect(
          mine.map((asset) => asset.id).toSet(),
          containsAll(onServer!.assets.items.map((asset) => asset.id)),
          reason: 'every asset of the user\'s timeline is in the app\'s database',
        );
        expect(users.map((user) => user.id), contains(userId));
        expect(albums, isNotEmpty, reason: 'the album of the seed');
      });

      /// What a database holds of the server after a sync: the assets of the user, the users, the partners
      Future<(Set<String>, Set<String>, int)> held(Drift syncDb) async => (
        (await (syncDb.select(
          syncDb.remoteAssetEntity,
        )..where((asset) => asset.ownerId.equals(userId))).get()).map((asset) => asset.id).toSet(),
        (await syncDb.select(syncDb.userEntity).get()).map((user) => user.id).toSet(),
        (await syncDb.select(syncDb.partnerEntity).get()).length,
      );

      // Issue 32: a session that synced before, under a database with no user. The server's checkpoints of the session
      // say the users were sent, so its stream brought the photos without their owner, and every sync stopped on
      // SQLite 787 (release 61, route A of the investigation of 25 Dec). A broken install could also hold the other
      // users, not the account: a sync of release 61 wrote the row of a user that had changed since (an upload
      // restamps it), and stopped at the first own photo. After a night the server's quota task restamped every user
      // row: the broken install then held the account too, and stopped at a photo of the partner that never came
      for (final (name, migrationsKept, kept) in [
        ('a restored session on an empty database (an accounts settings file on a new install)', false, _Kept.none),
        ('a sign out, then the account restored on the same install (the pre-sync status kept)', true, _Kept.none),
        ('a restored session whose database holds the other users, not the account', false, _Kept.others),
        ('a restored session broken by release 61, then a night: every user, no partner', false, _Kept.all),
      ]) {
        test('$name: every row comes again, users first', () async {
          await freshSession();
          // The install that made the file: its sync, to the end
          final oldDb = _freshDatabase();
          addTearDown(oldDb.close);
          await Store.put(StoreKey.syncMigrationStatus, '[]');
          expect(await _sync(_syncService(api, oldDb)), isTrue);
          final (assets, users, partners) = await held(oldDb);
          expect(assets, isNotEmpty, reason: 'the photos of the seed');

          // The other install: an empty database on the same session, the file's token
          final newDb = _freshDatabase();
          addTearDown(newDb.close);
          // The Store's cache follows the database through a stream too: its pending events first, then the check
          await pumpEventQueue();
          if (!migrationsKept) {
            await Store.put(StoreKey.syncMigrationStatus, '[]');
            await pumpEventQueue();
          }
          expect(_doneMigrations(), migrationsKept ? isNotEmpty : isEmpty);
          if (kept != _Kept.none) {
            final others = await (oldDb.select(oldDb.userEntity)..where((user) => user.id.equals(userId).not())).get();
            expect(others, isNotEmpty, reason: 'the partner of the seed');
            expect(partners, isPositive, reason: 'what the old session acknowledged and the new database lacks');
            final partnerPhotos = oldDb.select(oldDb.remoteAssetEntity)
              ..where((asset) => asset.ownerId.equals(userId).not());
            expect(await partnerPhotos.get(), isNotEmpty, reason: 'the photos of the partner, as in issue 32');
            // The restore's sign in writes the account into auth_user_entity, as the old install's stream did
            final account = await oldDb.select(oldDb.authUserEntity).get();
            expect(account.map((user) => user.id), [userId]);
            final mine = await (oldDb.select(oldDb.userEntity)..where((user) => user.id.equals(userId))).get();
            await newDb.batch(
              (batch) => batch
                ..insertAll(newDb.userEntity, [...others, if (kept == _Kept.all) ...mine])
                ..insertAll(newDb.authUserEntity, account),
            );
          }
          expect(await _sync(_syncService(api, newDb)), isTrue, reason: 'release 61 stopped on SQLite 787 here');

          final (newAssets, newUsers, newPartners) = await held(newDb);
          // ignore: avoid_print
          print('$name on $url: ${newAssets.length} of ${assets.length} assets, ${newUsers.length} users');
          expect(newUsers, containsAll(users), reason: 'the users, the account first among them');
          expect(newUsers, contains(userId));
          expect(newPartners, partners);
          expect(newAssets, containsAll(assets), reason: 'every photo of the account, the older ones too');
        });
      }

      // Settings by light (lot VQ6-SETTINGS-LIGHT): the new device is signed in with a session the other device made
      // for it (POST /sessions, a child of the other device's own, as AppPairingSessions makes it), never used before.
      // Its first sync, on the empty database of a new install, gets every row with the one reset of an empty database
      // and no other; its next sync resets nothing; the other device's session stays in use
      test('a device signed in by light with a session made for it: its first sync gets every row', () async {
        await freshSession();
        final parentToken = client.token!;
        final oldDb = _freshDatabase();
        addTearDown(oldDb.close);
        await Store.put(StoreKey.syncMigrationStatus, '[]');
        expect(await _sync(_syncService(api, oldDb)), isTrue, reason: 'the sync of the device that sends');
        final (assets, users, partners) = await held(oldDb);
        expect(assets, isNotEmpty, reason: 'the photos of the seed');

        final child = await AppPairingSessions(
          api.sessionsApi,
        ).create(deviceType: 'Android', deviceOS: 'Immuch360 live test');
        addTearDown(() async {
          client.token = parentToken;
          await api.sessionsApi.deleteSession(child.id);
        });
        client.token = child.token;
        final newDb = _freshDatabase();
        addTearDown(newDb.close);
        await pumpEventQueue();
        await Store.put(StoreKey.syncMigrationStatus, '[]');
        await pumpEventQueue();
        // The reset of every checkpoint of the session: DELETE /sync/ack with no types (the pre-sync tasks name theirs)
        int resets() =>
            client.sent.where((line) => line.startsWith('DELETE /api/sync/ack') && !line.contains('"types"')).length;
        client.sent.clear();

        final sync = _syncService(api, newDb);
        expect(await _sync(sync), isTrue, reason: 'the first sync of the child session');
        final (newAssets, newUsers, newPartners) = await held(newDb);
        // ignore: avoid_print
        print(
          'by light on $url: ${newAssets.length} of ${assets.length} assets, ${newUsers.length} users, '
          '${resets()} reset of the session',
        );
        expect(newUsers, containsAll(users));
        expect(newUsers, contains(userId));
        expect(newPartners, partners);
        expect(newAssets, containsAll(assets), reason: 'every photo of the account');
        expect(resets(), 1, reason: 'the reset of an empty database, once, on a session with nothing to reset');

        expect(await _sync(sync), isTrue, reason: 'the next sync of the child session');
        expect(resets(), 1, reason: 'nothing reset again once the database has the account');
        client.token = parentToken;
        expect(await UserApiRepository(api.usersApi).getMyUser(), isNotNull, reason: 'the sender is still signed in');
      });

      test('a backup: one upload with the app\'s fields, the same file again a duplicate, nothing left', () async {
        await freshSession();
        final syncDb = _freshDatabase();
        addTearDown(syncDb.close);
        await Store.put(StoreKey.syncMigrationStatus, '[]');
        final sync = _syncService(api, syncDb);
        expect(await _sync(sync), isTrue);

        final photo = newPhotoFile('IMG_20261224_live.jpg');
        await _devicePhoto(syncDb, 'live-local-1', photo);
        expect((await syncDb.backupRepository.getCandidates(userId)).map((asset) => asset.id), ['live-local-1']);

        final first = await _upload(photo, 'live-local-1');
        expect(first.isSuccess, isTrue, reason: first.errorMessage);
        addTearDown(() => deleteFromServer([first.remoteAssetId!]));
        expect(first.isDuplicate, isFalse);
        expect(first.statusCode, 201);
        final again = await _upload(photo, 'live-local-1');
        expect(again.isSuccess, isTrue, reason: again.errorMessage);
        expect(again.isDuplicate, isTrue);
        expect(again.remoteAssetId, first.remoteAssetId);

        final uploaded = await _syncUntil(sync, syncDb, first.remoteAssetId!);
        expect(uploaded?.checksum, _checksum(photo.readAsBytesSync()));
        expect(await syncDb.backupRepository.getCandidates(userId), isEmpty, reason: 'nothing left to back up');
        // ignore: avoid_print
        print('backup on $url: upload ${first.statusCode}, again ${again.statusCode} (duplicate), synced back');
      });

      test('an account whose mobile-app metadata has numbers (issue 32) syncs and backs up', () async {
        // The account and its photo, made here and deleted at the end; the row as a tool other than the apps writes it
        final email = 'live-numeric-${_random.nextInt(1 << 32)}@immuch.test';
        final password = _password();
        final created = await client.post(
          Uri.parse('$url/api/admin/users'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'email': email, 'password': password, 'name': 'Numeric metadata'}),
        );
        expect(created.statusCode, 201, reason: 'the account of the row, made by the admin of the env file');
        final accountId = (jsonDecode(created.body) as Map)['id'] as String;
        addTearDown(() async {
          client.token = adminToken;
          await client.delete(
            Uri.parse('$url/api/admin/users/$accountId'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'force': true}),
          );
        });
        final login = await AuthApiRepository(api).login(email, password);
        client.token = login.accessToken;

        final photo = newPhotoFile('IMG_20261224_numeric.jpg');
        final uploaded = await _upload(photo, 'numeric-local-1');
        expect(uploaded.isSuccess, isTrue, reason: uploaded.errorMessage);
        final metadata = await client.put(
          Uri.parse('$url/api/assets/${uploaded.remoteAssetId}/metadata'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'items': [
              {
                'key': kMobileMetadataKey,
                'value': {'iCloudId': 'live-cloud', 'latitude': 40.7, 'longitude': -74},
              },
            ],
          }),
        );
        expect(metadata.statusCode, 200);

        final syncDb = _freshDatabase();
        addTearDown(syncDb.close);
        await Store.put(StoreKey.syncMigrationStatus, '[]');
        final sync = _syncService(api, syncDb);
        expect(await _sync(sync), isTrue, reason: 'release 61 threw here and refused every backup');
        final row = await syncDb.select(syncDb.remoteAssetCloudIdEntity).getSingle();
        expect(row.assetId, uploaded.remoteAssetId);
        expect(row.latitude, 40.7);
        expect(row.longitude, -74);

        // The backup goes on: a photo of the device, sent, then synced back
        final next = newPhotoFile('IMG_20261224_after.jpg');
        await _devicePhoto(syncDb, 'numeric-local-2', next);
        final sent = await _upload(next, 'numeric-local-2');
        expect(sent.isSuccess, isTrue, reason: sent.errorMessage);
        expect((await _syncUntil(sync, syncDb, sent.remoteAssetId!))?.checksum, _checksum(next.readAsBytesSync()));
        expect(await syncDb.backupRepository.getCandidates(login.userId), isEmpty);
        // ignore: avoid_print
        print('numeric mobile-app metadata on $url: synced, stored 40.7 / -74, backed up');
      });
    });
  }
}
