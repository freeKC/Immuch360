// A remote sync that stops says where (issue 32): the step (the server version, the reset of the first run, the stream
// request and its HTTP status, a stream cut before its end, a line the app cannot read, a write into the app's
// database, an acknowledgement), the kind of data it was on, and the cause, in the result the pages show and in one
// line of the log, without the server's address, a token or a value of the library. The sync runs as in the app:
// SyncStreamService.sync() over the lines of a stream, written by the app's repository.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:immich_mobile/domain/models/remote_sync_failure.model.dart';
import 'package:immich_mobile/domain/utils/remote_sync_trace.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openapi/api.dart';

import 'sync_stream_harness.dart';

void main() {
  final harness = SyncStreamHarness();
  late List<LogRecord> logs;
  late StreamSubscription<LogRecord> logSubscription;

  setUpAll(harness.setUpAll);
  tearDownAll(harness.tearDownAll);
  setUp(() async {
    await harness.setUp();
    logs = [];
    // The tests run with the logs off (flutter_test_config.dart): these read them
    Logger.root.level = Level.ALL;
    logSubscription = Logger.root.onRecord.listen(logs.add);
  });
  tearDown(() async {
    Logger.root.level = Level.OFF;
    await logSubscription.cancel();
  });

  Future<RemoteSyncFailure> failure() async {
    final result = await RemoteSyncTrace.run(harness.service.sync);
    expect(result.isSuccess, isFalse);
    return result.failure!;
  }

  LogRecord failureLog() => logs.singleWhere((record) => record.message.startsWith('Remote sync failed'));

  test('a sync that ends well is a success, and logs no failure', () async {
    harness.lines = [syncLine('UserV1', syncUserJson(), '1'), syncLine('SyncCompleteV1', {}, '2')];

    final result = await RemoteSyncTrace.run(harness.service.sync);

    expect(result.isSuccess, isTrue);
    expect(logs.where((record) => record.message.startsWith('Remote sync failed')), isEmpty);
  });

  group('the network step', () {
    test('the server version: the HTTP status of the answer', () async {
      when(() => harness.serverApi.getServerVersion()).thenThrow(ApiException(401, '{"message":"Invalid user token"}'));

      final stopped = await failure();

      expect(stopped.step, RemoteSyncStep.serverVersion);
      expect(stopped.cause, RemoteSyncCause.http);
      expect(stopped.httpStatus, 401);
      expect(failureLog().message, 'Remote sync failed: step serverVersion, HTTP 401, cause http (ApiException)');
    });

    test('the server version, with no answer: the sync gives false at that step', () async {
      when(() => harness.serverApi.getServerVersion()).thenAnswer((_) async => null);

      final stopped = await failure();

      expect(stopped.step, RemoteSyncStep.serverVersion);
      expect(stopped.cause, RemoteSyncCause.other);
    });

    test('the server unreachable: a connection error, not an HTTP status the server never sent', () async {
      when(() => harness.serverApi.getServerVersion()).thenThrow(
        ApiException.withInner(
          400,
          'Socket operation failed: GET /server/version',
          http.ClientException('Failed host lookup', Uri.parse(kHarnessBasePath)),
          StackTrace.empty,
        ),
      );

      final stopped = await failure();

      expect(stopped.step, RemoteSyncStep.serverVersion);
      expect(stopped.cause, RemoteSyncCause.connection);
      expect(stopped.httpStatus, isNull);
    });

    test('the reset of the first run (DELETE /sync/ack)', () async {
      when(() => harness.syncApi.deleteSyncAck(any())).thenThrow(ApiException(500, 'Internal server error'));

      final stopped = await failure();

      expect(stopped.step, RemoteSyncStep.resetProgress);
      expect(stopped.httpStatus, 500);
    });

    test('the stream request: its HTTP status', () async {
      harness.status = 502;

      final stopped = await failure();

      expect(stopped.step, RemoteSyncStep.stream);
      expect(stopped.cause, RemoteSyncCause.http);
      expect(stopped.httpStatus, 502);
      expect(stopped.dataType, isNull);
    });

    test('a stream cut before its end: the connection, after the rows already written and acknowledged', () async {
      harness.lines = [syncLine('UserV1', syncUserJson(), 'user-ack'), syncLine('AssetV2', syncAssetJson('a1'), '2')];
      harness.cut = http.ClientException('Connection closed while receiving data', Uri.parse('$kHarnessBasePath/sync'));

      final stopped = await failure();

      expect(stopped.step, RemoteSyncStep.stream);
      expect(stopped.cause, RemoteSyncCause.connection);
      final log = failureLog();
      expect(log.message, 'Remote sync failed: step stream, cause connection (ClientException)');
      expect(log.message, isNot(contains('photos.example.org')), reason: 'no address in the line');
    });

    test('an acknowledgement the server refused', () async {
      harness.lines = [syncLine('UserV1', syncUserJson(), 'user-ack')];
      when(() => harness.syncApi.sendSyncAck(any())).thenThrow(ApiException(500, 'Internal server error'));

      final stopped = await failure();

      expect(stopped.step, RemoteSyncStep.acknowledge);
      expect(stopped.httpStatus, 500);
    });
  });

  group('the reading of a line', () {
    test('a line that is not JSON', () async {
      harness.lines = ['{"type":"UserV1","data":'];

      final stopped = await failure();

      expect(stopped.step, RemoteSyncStep.read);
      expect(stopped.cause, RemoteSyncCause.unreadable);
    });

    test('a type the app does not know: its name, and the kind of data it names', () async {
      harness.lines = [
        syncLine('AlbumV9', {'id': 'album-1'}, '1'),
      ];

      final stopped = await failure();

      expect(stopped.step, RemoteSyncStep.read);
      expect(stopped.dataType, 'AlbumV9');
      expect(stopped.dataKind, RemoteSyncDataKind.albums);
    });

    test('a row without a field the app requires: its type', () async {
      harness.lines = [
        syncLine('UserV1', syncUserJson(), '1'),
        syncLine('AssetV2', {...syncAssetJson('a1'), 'checksum': null}, '2'),
      ];

      final stopped = await failure();

      expect(stopped.step, RemoteSyncStep.read);
      expect(stopped.dataType, 'AssetV2');
      expect(stopped.dataKind, RemoteSyncDataKind.assets);
      expect(failureLog().message, startsWith('Remote sync failed: step read, data AssetV2, cause unreadable ('));
    });

    test('nothing of the line but its type name reaches the result', () async {
      harness.lines = [syncLine('Album V9 <secret@example.org>', {}, '1')];

      final stopped = await failure();

      expect(stopped.dataType, 'AlbumV9secretexampleorg');
      expect(failureLog().message, isNot(contains('@')));
    });
  });

  group('the write into the app\'s database', () {
    test('a row the database refuses (FOREIGN KEY): the kind of data and the database', () async {
      harness.lines = [
        syncLine('UserV1', syncUserJson(), '1'),
        syncLine('AssetExifV1', {'assetId': 'no-such-asset', 'fileSizeInByte': 1}, '2'),
      ];

      final stopped = await failure();

      expect(stopped.step, RemoteSyncStep.write);
      expect(stopped.dataType, 'AssetExifV1');
      expect(stopped.dataKind, RemoteSyncDataKind.exif);
      expect(stopped.cause, RemoteSyncCause.database);
      expect(
        failureLog().message,
        'Remote sync failed: step write, data AssetExifV1, cause database (SqliteException)',
      );
      // The refused row also asks the server for everything again, once per install: the same stream ran twice
      expect(harness.acks.toSet(), {'1'}, reason: 'nothing acknowledged past the row that was not written');
    });

    test('a value of a form the app does not expect: the kind of data and the value', () async {
      harness.lines = [
        syncLine('UserV1', syncUserJson(), '1'),
        syncLine('AssetV2', syncAssetJson('a1'), '2'),
        syncLine('AssetEditV1', {
          'id': 'edit-1',
          'assetId': 'a1',
          'action': 'crop',
          'parameters': {'x': null, 'y': 0, 'width': 10, 'height': 10},
          'sequence': 0,
        }, '3'),
      ];

      final stopped = await failure();

      expect(stopped.step, RemoteSyncStep.write);
      expect(stopped.dataType, 'AssetEditV1');
      expect(stopped.dataKind, RemoteSyncDataKind.edits);
      expect(stopped.cause, RemoteSyncCause.unreadable);
      expect(harness.acks, ['1', '2']);
    });
  });

  test('guard, for the background worker: the same log line, and the error of the sync unchanged', () async {
    harness.status = 503;

    await expectLater(RemoteSyncTrace.guard(harness.service.sync), throwsA(isA<ApiException>()));

    expect(failureLog().message, 'Remote sync failed: step stream, HTTP 503, cause http (ApiException)');
  });

  test('the steps are marked only inside a traced sync: a sync outside one runs as before', () async {
    harness.lines = [syncLine('UserV1', syncUserJson(), '1')];

    expect(await harness.service.sync(), isTrue);
    expect(logs.where((record) => record.message.startsWith('Remote sync failed')), isEmpty);
  });
}
