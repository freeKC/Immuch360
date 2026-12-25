// Issue 32, the row proven to stop every sync: a "mobile-app" asset metadata whose latitude and longitude are JSON
// numbers, which a tool other than the Immich apps can write (the apps write strings). The whole remote sync, from the
// lines of the stream to the app's database, must take it and the rows after it; so must a date or a coordinate that
// cannot be read, which is stored as nothing (both stopped the sync before the port of upstream be9eefbcbe). A JSON
// null in that value already synced before it (the generated client's cast map reads a null as null): its test is a
// guard that it still does.

import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/constants/constants.dart';

import 'sync_stream_harness.dart';

void main() {
  final harness = SyncStreamHarness();

  setUpAll(harness.setUpAll);
  tearDownAll(harness.tearDownAll);
  setUp(harness.setUp);

  Future<void> syncMetadata(Map<String, Object?> value) async {
    harness.lines = [
      syncLine('UserV1', syncUserJson(), 'user-ack'),
      syncLine('AssetV2', syncAssetJson('asset-1'), 'asset-ack'),
      syncLine('AssetMetadataV1', {'assetId': 'asset-1', 'key': kMobileMetadataKey, 'value': value}, 'meta-ack'),
      syncLine('AssetV2', syncAssetJson('asset-2'), 'asset-ack-2'),
      syncLine('SyncCompleteV1', {}, 'complete-ack'),
    ];

    expect(await harness.service.sync(), isTrue);
  }

  test('numbers for latitude and longitude (E3 case m401): synced, stored, and the rows after it too', () async {
    await syncMetadata({'iCloudId': 'cloud-1', 'latitude': 40.7, 'longitude': -74});

    final row = await harness.db.remoteAssetCloudIdEntity.select().getSingle();
    expect(row.assetId, 'asset-1');
    expect(row.cloudId, 'cloud-1');
    expect(row.latitude, 40.7);
    expect(row.longitude, -74);
    final assets = await harness.db.remoteAssetEntity.select().get();
    expect(assets.map((asset) => asset.id), unorderedEquals(['asset-1', 'asset-2']));
    expect(harness.acks, containsAllInOrder(['meta-ack', 'asset-ack-2', 'complete-ack']));
  });

  test('a date or a coordinate that cannot be read: stored as nothing, the sync goes on', () async {
    await syncMetadata({'iCloudId': 'cloud-1', 'createdAt': 'not a date', 'adjustmentTime': true, 'latitude': 'north'});

    final row = await harness.db.remoteAssetCloudIdEntity.select().getSingle();
    expect(row.cloudId, 'cloud-1');
    expect(row.createdAt, isNull);
    expect(row.adjustmentTime, isNull);
    expect(row.latitude, isNull);
    expect(row.longitude, isNull);
    expect(harness.acks, contains('complete-ack'));
  });

  test('a JSON null in the value: stored as nothing, the sync goes on', () async {
    await syncMetadata({
      'iCloudId': null,
      'createdAt': null,
      'adjustmentTime': null,
      'latitude': null,
      'longitude': null,
    });

    final row = await harness.db.remoteAssetCloudIdEntity.select().getSingle();
    expect(row.cloudId, isNull);
    expect(row.createdAt, isNull);
    expect(row.latitude, isNull);
    expect(harness.acks, contains('complete-ack'));
  });

  test('the strings the apps write: stored as before', () async {
    await syncMetadata({
      'iCloudId': 'cloud-1',
      'createdAt': '2024-01-02T03:04:05.000Z',
      'latitude': '40.7128',
      'longitude': '-74.006',
    });

    final row = await harness.db.remoteAssetCloudIdEntity.select().getSingle();
    expect(row.createdAt?.toUtc(), DateTime.utc(2024, 1, 2, 3, 4, 5));
    expect(row.latitude, 40.7128);
    expect(row.longitude, -74.006);
  });
}
