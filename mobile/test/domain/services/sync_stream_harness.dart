// The remote sync as the app runs it, for tests: SyncStreamService.sync() with the app's SyncApiRepository reading a
// stream of JSON lines as a server sends them, and the app's SyncStreamRepository writing it into an in-memory Drift
// database. Only the HTTP answers are scripted: the server version, the acks, and the lines of POST /sync/stream (with
// its status, and a cut after the lines when asked).

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:http/http.dart' as http;
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/domain/services/sync_stream.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/sync_api.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/sync_migration.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/sync_stream.repository.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openapi/api.dart';

import '../../api.mocks.dart';
import '../../infrastructure/repository.mock.dart';
import '../../repository.mocks.dart';
import '../../service.mocks.dart';

class _MockApiClient extends Mock implements ApiClient {}

const kHarnessBasePath = 'http://photos.example.org/api';

/// A line of the sync stream
String syncLine(String type, Object? data, String ack) => jsonEncode({'type': type, 'data': data, 'ack': ack});

/// The owner of the assets of the stream
Map<String, Object?> syncUserJson({String id = 'user-1'}) => {
  'id': id,
  'name': 'Test User',
  'email': 'test@example.org',
  'deletedAt': null,
  'hasProfileImage': false,
  'profileChangedAt': '2024-01-01T00:00:00.000Z',
};

/// An asset of the owner, as the stream sends it
Map<String, Object?> syncAssetJson(String id) => SyncAssetV2(
  id: id,
  checksum: 'checksum-$id',
  originalFileName: '$id.jpg',
  type: AssetTypeEnum.IMAGE,
  ownerId: 'user-1',
  isFavorite: false,
  fileCreatedAt: DateTime.utc(2024, 1, 1),
  fileModifiedAt: DateTime.utc(2024, 1, 1),
  createdAt: DateTime.utc(2024, 1, 1),
  localDateTime: DateTime.utc(2024, 1, 1),
  visibility: AssetVisibility.timeline,
  width: null,
  height: null,
  deletedAt: null,
  duration: null,
  libraryId: null,
  livePhotoVideoId: null,
  stackId: null,
  thumbhash: null,
  isEdited: false,
).toJson().cast<String, Object?>();

class SyncStreamHarness {
  late Drift db;
  late SyncStreamService service;
  final api = MockApiService();
  final serverApi = MockServerApi();
  final syncApi = MockSyncApi();

  /// The answer to the next POST /sync/stream: its lines, its status, and the error that cuts it after the lines
  List<String> lines = [];
  int status = 200;
  Object? cut;

  final acks = <String>[];

  Future<void> setUpAll() async {
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    await StoreService.init(storeRepository: StoreRepository(db));
    registerFallbackValue(SyncAckDeleteDto());
    registerFallbackValue(SyncAckSetDto());
  }

  Future<void> tearDownAll() async {
    await Store.clear();
    await db.close();
  }

  Future<void> setUp() async {
    lines = [];
    status = 200;
    cut = null;
    acks.clear();
    await SyncStreamRepository(db).reset();
    await Store.put(StoreKey.syncMigrationStatus, '[]');

    final apiClient = _MockApiClient();
    when(() => apiClient.basePath).thenReturn(kHarnessBasePath);
    when(() => api.apiClient).thenReturn(apiClient);
    when(() => api.serverInfoApi).thenReturn(serverApi);
    when(() => api.syncApi).thenReturn(syncApi);
    when(() => serverApi.getServerVersion()).thenAnswer(
      (_) async => ServerVersionResponseDto(major: 3, minor: 4, patch_: 3, prerelease: null, featureLevel: 2),
    );
    when(() => syncApi.deleteSyncAck(any())).thenAnswer((_) async {});
    when(() => syncApi.sendSyncAck(any())).thenAnswer((invocation) async {
      acks.addAll((invocation.positionalArguments.first as SyncAckSetDto).acks);
    });
    NetworkRepository.client = _ScriptedClient(this);

    service = SyncStreamService(
      syncApiRepository: SyncApiRepository(api),
      syncStreamRepository: SyncStreamRepository(db),
      localAssetRepository: MockLocalAssetRepository(),
      trashedLocalAssetRepository: MockTrashedLocalAssetRepository(),
      assetMediaRepository: MockAssetMediaRepository(),
      permissionRepository: MockPermissionRepository(),
      syncMigrationRepository: SyncMigrationRepository(db),
      api: api,
    );
  }
}

/// Answers POST /sync/stream with the harness's lines
class _ScriptedClient extends http.BaseClient {
  _ScriptedClient(this._harness);

  final SyncStreamHarness _harness;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.url.path.endsWith('/sync/stream')) {
      return http.StreamedResponse(const Stream.empty(), 404);
    }
    final body = StreamController<List<int>>();
    for (final line in _harness.lines) {
      body.add(utf8.encode('$line\n'));
    }
    final cut = _harness.cut;
    if (cut != null) {
      body.addError(cut);
    }
    unawaited(body.close());
    return http.StreamedResponse(body.stream, _harness.status);
  }
}
