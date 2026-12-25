// An app database that holds no user of the server, under a session that has synced before (issue 32): an account
// restored from a settings file on a new install, or on the same install after a sign out. The session's checkpoints
// on the server say the users were sent long ago, so its stream brings the photos without their owner. The sync runs
// as in the app (SyncStreamService.sync() over the lines of a stream, written by the app's repository into an
// in-memory Drift database), against a server that keeps the checkpoints of one session: the stream sends only what
// comes after them, an acknowledgement moves them, and DELETE /sync/ack removes some, or all when no type is given.
// The same holds for a database that holds other users but not the account: a broken sync of releases 47 to 61 wrote
// the row of another user that had changed since, and stopped at the first own photo. The server also says when the
// signed-in user's own row is missing from its stream (a row stamped later than the server's clock, as in upstream
// issue 30630).

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/data/db/main/table/user/auth_user.drift.dart';
import 'package:immich_mobile/data/db/main/table/user/user.drift.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/sync_stream.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openapi/api.dart';

import 'sync_stream_harness.dart';

const _me = 'user-1';
const _partner = 'user-2';

/// Every pre-sync task done: the status a sign out keeps on the install
final _allTasksDone = jsonEncode(SyncMigrationTask.values.map((task) => task.name).toList());

/// The rows of a server, stamped in the order the server wrote them, and the checkpoints of one session
class _Server {
  final rows = <String, List<(int, Map<String, Object?>)>>{
    'UserV1': [],
    'PartnerV1': [],
    'AssetV2': [],
    'PartnerAssetV2': [],
    'PartnerAssetExifV1': [],
  };
  final checkpoints = <String, int>{};

  /// Users the server leaves out of its stream: a row stamped later than the server's clock
  final hidden = <String>{};

  /// What DELETE /sync/ack asked: the types, or null for all of them
  final deletes = <List<String>?>[];
  var streams = 0;
  var _stamp = 0;

  void add(String type, Map<String, Object?> data) => rows[type]!.add((++_stamp, data));

  /// The session of an install that synced everything: each type acknowledged up to its last row
  void syncedEverything() {
    for (final MapEntry(key: type, value: list) in rows.entries) {
      if (list.isNotEmpty) {
        checkpoints[type] = list.last.$1;
      }
    }
    checkpoints['SyncCompleteV1'] = _stamp;
  }

  List<String> stream() {
    streams++;
    return [
      for (final MapEntry(key: type, value: list) in rows.entries)
        for (final (stamp, data) in list)
          if (stamp > (checkpoints[type] ?? 0) && !(type == 'UserV1' && hidden.contains(data['id'])))
            syncLine(type, data, '$type|$stamp'),
      syncLine('SyncCompleteV1', {}, 'SyncCompleteV1|$_stamp'),
    ];
  }

  void ack(List<String> acks) {
    for (final ack in acks) {
      final [type, stamp] = ack.split('|');
      checkpoints[type] = int.parse(stamp);
    }
  }

  void delete(SyncAckDeleteDto dto) {
    final types = dto.types.isPresent ? dto.types.value?.map((type) => type.toJson()).toList() : null;
    deletes.add(types);
    if (types == null) {
      checkpoints.clear();
    } else {
      checkpoints.removeWhere((type, _) => types.contains(type));
    }
  }

  /// The resets of every checkpoint of the session
  int get fullResets => deletes.where((types) => types == null).length;
}

/// Answers POST /sync/stream from the server's rows and the session's checkpoints
class _ServerClient extends http.BaseClient {
  _ServerClient(this._server);

  final _Server _server;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.url.path.endsWith('/sync/stream')) {
      return http.StreamedResponse(const Stream.empty(), 404);
    }
    final body = _server.stream().map((line) => utf8.encode('$line\n'));
    return http.StreamedResponse(Stream.fromIterable(body), 200);
  }
}

Map<String, Object?> _partnerJson() => {'sharedById': _partner, 'sharedWithId': _me, 'inTimeline': true};

/// The details of the photo [id], as the stream sends them, with nothing known but the photo
Map<String, Object?> _exifJson(String id) => SyncAssetExifV1(
  assetId: id,
  city: null,
  country: null,
  dateTimeOriginal: null,
  description: null,
  exifImageHeight: null,
  exifImageWidth: null,
  exposureTime: null,
  fNumber: null,
  fileSizeInByte: null,
  focalLength: null,
  fps: null,
  iso: null,
  latitude: null,
  lensModel: null,
  longitude: null,
  make: null,
  model: null,
  modifyDate: null,
  orientation: null,
  profileDescription: null,
  projectionType: null,
  rating: null,
  state: null,
  timeZone: null,
).toJson().cast<String, Object?>();

/// The mark of the one reset after a refused row, kept in the pre-sync status of the install
const _refusedRowReset = 'immuch360_ResetAfterRefusedRow';

void main() {
  final harness = SyncStreamHarness();
  late _Server server;
  late List<LogRecord> logs;
  late StreamSubscription<LogRecord> logSubscription;

  setUpAll(harness.setUpAll);
  tearDownAll(harness.tearDownAll);
  setUp(() async {
    await harness.setUp();
    server = _Server()
      ..add('UserV1', syncUserJson(id: _me))
      ..add('UserV1', {...syncUserJson(id: _partner), 'email': 'partner@example.org'})
      ..add('PartnerV1', _partnerJson())
      ..add('AssetV2', syncAssetJson('a1'))
      ..add('AssetV2', syncAssetJson('a2'));
    NetworkRepository.client = _ServerClient(server);
    when(() => harness.syncApi.deleteSyncAck(any())).thenAnswer((invocation) async {
      server.delete(invocation.positionalArguments.first as SyncAckDeleteDto);
    });
    when(() => harness.syncApi.sendSyncAck(any())).thenAnswer((invocation) async {
      server.ack((invocation.positionalArguments.first as SyncAckSetDto).acks);
    });
    logs = [];
    // The tests run with the logs off (flutter_test_config.dart): these read them
    Logger.root.level = Level.ALL;
    logSubscription = Logger.root.onRecord.listen(logs.add);
  });
  tearDown(() async {
    Logger.root.level = Level.OFF;
    await logSubscription.cancel();
  });

  Drift db() => harness.db;

  Future<List<String>> assetIds() async =>
      (await db().select(db().remoteAssetEntity).get()).map((asset) => asset.id).toList()..sort();

  Future<List<String>> userIds() async =>
      (await db().select(db().userEntity).get()).map((user) => user.id).toList()..sort();

  /// The signed-in account, as a sign in or a restore writes it (auth_user_entity, which no foreign key uses)
  Future<void> signedInAs(String id) => db()
      .into(db().authUserEntity)
      .insert(
        AuthUserEntityCompanion.insert(id: id, name: 'Test User', email: 'test@example.org', avatarColor: .primary),
      );

  /// The pre-sync status of the install. The Store's cache also follows the database through a stream, whose event
  /// for the harness's own write may come after this one: it is let through first, and the value checked
  Future<void> migrationStatus(String value) async {
    await pumpEventQueue();
    await Store.put(StoreKey.syncMigrationStatus, value);
    await pumpEventQueue();
    expect(Store.get(StoreKey.syncMigrationStatus), value);
  }

  Iterable<LogRecord> warnings() => logs.where((record) => record.level == Level.WARNING);

  group('an empty database under a session that synced before', () {
    test('an account restored on a new install: users first, then every photo', () async {
      // The old install synced everything; the new one has no pre-sync status, as after a reinstall
      server.syncedEverything();
      await migrationStatus('[]');
      await signedInAs(_me);

      expect(await harness.service.sync(), isTrue);

      expect(server.fullResets, 1, reason: 'every checkpoint of the session reset before the first stream');
      expect(server.deletes.first, isNull, reason: 'the reset comes before the pre-sync tasks');
      expect(await userIds(), [_me, _partner]);
      expect(await db().select(db().partnerEntity).get(), hasLength(1));
      expect(await assetIds(), ['a1', 'a2']);
      expect(warnings(), isEmpty, reason: 'the server sent the account itself');
    });

    test('a sign out keeps the pre-sync status, then an account is restored on the same install', () async {
      // The pre-sync tasks do not run again, so the session's checkpoints all stay current
      server.syncedEverything();
      await migrationStatus(_allTasksDone);
      await signedInAs(_me);

      expect(await harness.service.sync(), isTrue);

      expect(await assetIds(), ['a1', 'a2'], reason: 'the older photos of the server are in the database');
      expect(await userIds(), [_me, _partner]);
      expect(server.fullResets, 1);

      // A new photo of the account, later: its owner is there
      server.add('AssetV2', syncAssetJson('a3'));
      expect(await harness.service.sync(), isTrue);
      expect(await assetIds(), ['a1', 'a2', 'a3']);
      expect(server.fullResets, 1, reason: 'the database has its users now');
    });
  });

  test('an install broken by releases 47 to 61 whose database holds another user: the old session\'s rows come back, '
      'and no warning', () async {
    // The old install synced everything
    server.syncedEverything();
    // Later the partner uploaded a photo, which restamps the partner's row. A sync of the broken install wrote that
    // row, acknowledged it and stopped at the first own photo; the pre-sync tasks had removed the AssetV2 checkpoint
    server.add('UserV1', {...syncUserJson(id: _partner), 'email': 'partner@example.org'});
    server.checkpoints['UserV1'] = server.rows['UserV1']!.last.$1;
    server.checkpoints.remove('AssetV2');
    await migrationStatus(_allTasksDone);
    await signedInAs(_me);
    await db()
        .into(db().userEntity)
        .insert(UserEntityCompanion.insert(id: _partner, name: 'Partner', email: 'partner@example.org'));

    expect(await harness.service.sync(), isTrue);

    expect(server.fullResets, 1, reason: 'the account is not among the users: every checkpoint reset');
    expect(server.deletes.first, isNull, reason: 'the reset comes before the stream');
    expect(await userIds(), [_me, _partner]);
    expect(await db().select(db().partnerEntity).get(), hasLength(1), reason: 'the partner of the old session');
    expect(await assetIds(), ['a1', 'a2']);
    expect(warnings(), isEmpty, reason: 'the server sent the account itself: not a clock fault');

    // The next sync: the account is among the users now, nothing more is reset
    server.add('AssetV2', syncAssetJson('a3'));
    expect(await harness.service.sync(), isTrue);
    expect(server.fullResets, 1);
    expect(await assetIds(), ['a1', 'a2', 'a3']);
  });

  group('a sync stopped on a row whose parent this database never received', () {
    /// A photo of the partner and its details on the server
    void partnerPhoto(String id) => server
      ..add('PartnerAssetV2', {...syncAssetJson(id), 'ownerId': _partner})
      ..add('PartnerAssetExifV1', _exifJson(id));

    /// The state of an install broken by releases 47 to 61 after a night: the pre-sync tasks of the restored install
    /// removed the checkpoints of the photos and of their details; the server's nightly task restamped every user row,
    /// which its next sync wrote with the own photos, and it stopped at the details of a photo of the partner
    Future<void> brokenThenANight({String status = ''}) async {
      server.syncedEverything();
      server.checkpoints
        ..remove('AssetV2')
        ..remove('PartnerAssetExifV1');
      final done = [...SyncMigrationTask.values.map((task) => task.name), if (status.isNotEmpty) status];
      await migrationStatus(jsonEncode(done));
      await signedInAs(_me);
      await db()
          .into(db().userEntity)
          .insert(UserEntityCompanion.insert(id: _me, name: 'Test User', email: 'test@example.org'));
      await db()
          .into(db().userEntity)
          .insert(UserEntityCompanion.insert(id: _partner, name: 'Partner', email: 'partner@example.org'));
    }

    test('an install broken by release 61, then a night: the session is reset once, and every row comes', () async {
      partnerPhoto('p1');
      await brokenThenANight();

      expect(await harness.service.sync(), isTrue);

      expect(server.fullResets, 1, reason: 'the refused row told that the session is ahead of this database');
      expect(await db().select(db().partnerEntity).get(), hasLength(1), reason: 'the partner of the old session');
      expect(await assetIds(), ['a1', 'a2', 'p1']);
      expect(await db().select(db().remoteExifEntity).get(), hasLength(1));
      expect(warnings().single.message, contains('never received'));
      expect(Store.get(StoreKey.syncMigrationStatus), contains(_refusedRowReset), reason: 'done once per install');

      // The next sync: nothing to reset
      partnerPhoto('p2');
      expect(await harness.service.sync(), isTrue);
      expect(server.fullResets, 1);
      expect(await assetIds(), ['a1', 'a2', 'p1', 'p2']);
    });

    test('once per install: a later refused row stops the sync as before', () async {
      partnerPhoto('p1');
      await brokenThenANight(status: _refusedRowReset);

      await expectLater(harness.service.sync(), throwsA(isA<Exception>()));

      expect(server.fullResets, 0);
    });

    test('a row still refused after the reset: the sync stops, and the next one does not reset again', () async {
      // Details of a photo the server never sends: no reset can bring its parent
      server.add('PartnerAssetExifV1', _exifJson('never-sent'));
      await brokenThenANight();

      await expectLater(harness.service.sync(), throwsA(isA<Exception>()));
      expect(server.fullResets, 1);

      await expectLater(harness.service.sync(), throwsA(isA<Exception>()));
      expect(server.fullResets, 1, reason: 'one reset per install at most');
    });
  });

  test('a fresh sign in: one reset of an empty session, then nothing changes', () async {
    await migrationStatus('[]');
    await signedInAs(_me);

    expect(await harness.service.sync(), isTrue);

    expect(server.fullResets, 1, reason: 'the one call an empty database makes; it resets nothing here');
    expect(server.deletes.whereType<List<String>>(), hasLength(4), reason: 'the four pre-sync tasks, as before');
    expect(server.streams, 1);
    expect(await userIds(), [_me, _partner]);
    expect(await assetIds(), ['a1', 'a2']);
    expect(warnings(), isEmpty);

    server.add('AssetV2', syncAssetJson('a3'));
    expect(await harness.service.sync(), isTrue);
    expect(server.fullResets, 1, reason: 'no reset once the database has users');
    expect(server.deletes, hasLength(5), reason: 'nothing more asked of the server');
    expect(await assetIds(), ['a1', 'a2', 'a3']);
  });

  test('a database that already has its users: nothing is reset', () async {
    await migrationStatus(_allTasksDone);
    await signedInAs(_me);
    expect(await harness.service.sync(), isTrue);
    final deletesBefore = server.deletes.length;
    server.add('AssetV2', syncAssetJson('a3'));

    expect(await harness.service.sync(), isTrue);

    expect(server.deletes, hasLength(deletesBefore), reason: 'no DELETE /sync/ack at all');
    expect(await assetIds(), ['a1', 'a2', 'a3']);
  });

  group('the server does not send the account\'s own user (a row stamped ahead of its clock)', () {
    test('a database with other users: the account written from the signed-in user, and a warning', () async {
      server.hidden.add(_me);
      await migrationStatus(_allTasksDone);
      await signedInAs(_me);
      // An earlier sync wrote the partner and stopped at the first photo
      await db()
          .into(db().userEntity)
          .insert(UserEntityCompanion.insert(id: _partner, name: 'Partner', email: 'partner@example.org'));
      server.checkpoints['UserV1'] = server.rows['UserV1']!.last.$1;

      expect(await harness.service.sync(), isTrue);

      expect(server.fullResets, 1, reason: 'the account was not among the users: a reset first, as for route A');
      final mine = await (db().select(db().userEntity)..where((user) => user.id.equals(_me))).getSingle();
      expect(mine.email, 'test@example.org', reason: 'the row of the signed-in user');
      expect(await assetIds(), ['a1', 'a2']);
      expect(warnings().single.message, contains('did not send'), reason: 'the full stream did not bring it either');
      expect(warnings().single.loggerName, 'SyncStreamService');

      // The written row stays until the server's own comes: one reset only
      expect(await harness.service.sync(), isTrue);
      expect(server.fullResets, 1);
      expect(warnings(), hasLength(1));
    });

    test('a new install: the account written from the signed-in user, the warning once the stream ended', () async {
      server.hidden.add(_me);
      await migrationStatus('[]');
      await signedInAs(_me);

      expect(await harness.service.sync(), isTrue);

      expect(await userIds(), [_me, _partner]);
      expect(await assetIds(), ['a1', 'a2']);
      expect(warnings().single.message, contains('did not send'));
    });

    test('the server\'s own row replaces the one written from the signed-in user when it comes', () async {
      server.hidden.add(_me);
      await migrationStatus('[]');
      await signedInAs(_me);
      expect(await harness.service.sync(), isTrue);

      // The server's clock caught up: its row comes, with its own values
      server.hidden.clear();
      server.add('UserV1', {...syncUserJson(id: _me), 'name': 'Name on the server'});
      expect(await harness.service.sync(), isTrue);

      final mine = await (db().select(db().userEntity)..where((user) => user.id.equals(_me))).getSingle();
      expect(mine.name, 'Name on the server');
    });
  });

  test('a database whose own user came by the stream: nothing written, no warning', () async {
    await migrationStatus(_allTasksDone);
    await signedInAs(_me);
    expect(await harness.service.sync(), isTrue);
    logs.clear();
    server.add('AssetV2', syncAssetJson('a3'));

    expect(await harness.service.sync(), isTrue);

    expect(warnings(), isEmpty);
    expect(await userIds(), [_me, _partner]);
    expect(await assetIds(), ['a1', 'a2', 'a3']);
  });
}
