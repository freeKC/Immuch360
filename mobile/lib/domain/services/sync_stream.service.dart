// ignore_for_file: constant_identifier_names

import 'dart:async';
import 'dart:convert';

import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/remote_sync_failure.model.dart';
import 'package:immich_mobile/domain/models/server_capability.model.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/models/sync_event.model.dart';
import 'package:immich_mobile/domain/utils/remote_sync_trace.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/infrastructure/repositories/local_asset.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/sync_api.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/sync_migration.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/sync_session_users.dart';
import 'package:immich_mobile/infrastructure/repositories/sync_stream.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/trashed_local_asset.repository.dart';
import 'package:immich_mobile/repositories/asset_media.repository.dart';
import 'package:immich_mobile/repositories/permission.repository.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/utils/semver.dart';
import 'package:logging/logging.dart';
import 'package:openapi/api.dart';

enum SyncMigrationTask {
  v20260128_ResetExifV1, // EXIF table has incorrect width and height information.
  v20260128_CopyExifWidthHeightToAsset, // Asset table has incorrect width and height for video ratio calculations.
  v20260128_ResetAssetV1, // Asset v2.5.0 has width and height information that were edited assets.
  v20260597_ResetAssetV1AssetV2, // Assets didn't include the uploadedAt column.
  v20260701_ResetAlbumsV1, // Album user migration dropped the owner. Sync fresh albums from the server to re-populate them.
}

class SyncStreamService {
  final Logger _logger = Logger('SyncStreamService');

  final SyncApiRepository _syncApiRepository;
  final SyncStreamRepository _syncStreamRepository;
  final LocalAssetRepository _localAssetRepository;
  final TrashedLocalAssetRepository _trashedLocalAssetRepository;
  final AssetMediaRepository _assetMediaRepository;
  final DevicePermissionRepository _permissionRepository;
  final SyncMigrationRepository _syncMigrationRepository;
  final ApiService _api;
  final Completer<void>? _cancellation;

  SyncStreamService({
    required this._syncApiRepository,
    required this._syncStreamRepository,
    required this._localAssetRepository,
    required this._trashedLocalAssetRepository,
    required this._assetMediaRepository,
    required this._permissionRepository,
    required this._syncMigrationRepository,
    required this._api,
    this._cancellation,
  });

  bool get isCancelled => _cancellation?.isCompleted ?? false;

  /// The users the server sent during the sync that runs
  final Set<String> _usersSent = {};

  Future<bool> sync() async {
    try {
      return await _syncOnce();
    } catch (error) {
      if (!await _resetSessionAfterRefusedRow(error)) {
        rethrow;
      }
      return _syncOnce();
    }
  }

  Future<bool> _syncOnce() async {
    _logger.info("Remote sync request for user");
    RemoteSyncTrace.at(RemoteSyncStep.serverVersion);
    final serverVersion = await _api.serverInfoApi.getServerVersion();
    if (serverVersion == null) {
      _logger.severe("Cannot perform sync: unable to determine server version");
      return false;
    }

    final serverSemVer = SemVer(major: serverVersion.major, minor: serverVersion.minor, patch: serverVersion.patch_);

    final value = Store.get(StoreKey.syncMigrationStatus, "[]");
    final migrations = (jsonDecode(value) as List).cast<String>();
    int previousLength = migrations.length;
    RemoteSyncTrace.at(RemoteSyncStep.resetProgress);
    await _resetSessionIfUsersMissing();
    await _runPreSyncTasks(migrations, serverSemVer);

    if (migrations.length != previousLength) {
      _logger.info("Updated pre-sync migration status: $migrations");
      await Store.put(StoreKey.syncMigrationStatus, jsonEncode(migrations));
    }

    final ownUsersWritten = await _syncStreamRepository.writeSignedInUsersMissing();
    _usersSent.clear();

    // Start the sync stream and handle events
    bool shouldReset = false;
    RemoteSyncTrace.at(RemoteSyncStep.stream);
    await _syncApiRepository.streamChanges(
      _handleEvents,
      serverVersion: serverSemVer,
      onReset: () => shouldReset = true,
      abortSignal: _cancellation?.future,
    );
    if (shouldReset) {
      _logger.info("Resetting sync state as requested by server");
      await _syncApiRepository.streamChanges(
        _handleEvents,
        serverVersion: serverSemVer,
        abortSignal: _cancellation?.future,
      );
    }

    // The signed-in account written before the stream (after the reset above) and still not sent by the server: a
    // row stamped later than its clock, as in upstream issue 30630. Its photos synced all the same
    if (ownUsersWritten.any((id) => !_usersSent.contains(id))) {
      _logger.warning(_ownUserNotSent);
    }

    previousLength = migrations.length;
    RemoteSyncTrace.at(RemoteSyncStep.finish);
    await _runPostSyncTasks(migrations);

    if (migrations.length != previousLength) {
      _logger.info("Updated pre-sync migration status: $migrations");
      await Store.put(StoreKey.syncMigrationStatus, jsonEncode(migrations));
    }

    return true;
  }

  Future<void> _runPreSyncTasks(List<String> migrations, SemVer semVer) async {
    if (!migrations.contains(SyncMigrationTask.v20260701_ResetAlbumsV1.name)) {
      _logger.info("Running pre-sync task: v20260701_ResetAlbumsV1");
      await _syncApiRepository.deleteSyncAck([SyncEntityType.albumV1]);
      migrations.add(SyncMigrationTask.v20260701_ResetAlbumsV1.name);
    }

    if (!migrations.contains(SyncMigrationTask.v20260128_ResetExifV1.name)) {
      _logger.info("Running pre-sync task: v20260128_ResetExifV1");
      await _syncApiRepository.deleteSyncAck([
        SyncEntityType.assetExifV1,
        SyncEntityType.partnerAssetExifV1,
        SyncEntityType.albumAssetExifCreateV1,
        SyncEntityType.albumAssetExifUpdateV1,
      ]);
      migrations.add(SyncMigrationTask.v20260128_ResetExifV1.name);
    }

    if (!migrations.contains(SyncMigrationTask.v20260128_ResetAssetV1.name) &&
        semVer.supports(.assetPayloadChange20260128)) {
      _logger.info("Running pre-sync task: v20260128_ResetAssetV1");
      await _syncApiRepository.deleteSyncAck([
        SyncEntityType.assetV1,
        SyncEntityType.partnerAssetV1,
        SyncEntityType.albumAssetCreateV1,
        SyncEntityType.albumAssetUpdateV1,
      ]);

      migrations.add(SyncMigrationTask.v20260128_ResetAssetV1.name);

      if (!migrations.contains(SyncMigrationTask.v20260128_CopyExifWidthHeightToAsset.name)) {
        migrations.add(SyncMigrationTask.v20260128_CopyExifWidthHeightToAsset.name);
      }
    }

    if (!migrations.contains(SyncMigrationTask.v20260597_ResetAssetV1AssetV2.name) &&
        semVer.supports(.assetPayloadChange20260597)) {
      _logger.info("Running pre-sync task: v20260597_ResetAssetV1AssetV2");
      await _syncApiRepository.deleteSyncAck([SyncEntityType.assetV1, SyncEntityType.assetV2]);
      migrations.add(SyncMigrationTask.v20260597_ResetAssetV1AssetV2.name);
    }
  }

  Future<void> _runPostSyncTasks(List<String> migrations) async {
    if (!migrations.contains(SyncMigrationTask.v20260128_CopyExifWidthHeightToAsset.name)) {
      _logger.info("Running post-sync task: v20260128_CopyExifWidthHeightToAsset");
      await _syncMigrationRepository.v20260128CopyExifWidthHeightToAsset();
      migrations.add(SyncMigrationTask.v20260128_CopyExifWidthHeightToAsset.name);
    }
  }

  Future<void> _handleEvents(List<SyncEvent> events, Function() abort, Function() reset) async {
    final List<SyncEvent> items = [];
    for (final event in events) {
      if (isCancelled) {
        _logger.warning("Sync stream cancelled");
        abort();
        return;
      }

      if (event.type != items.firstOrNull?.type) {
        await _processBatch(items);
      }

      if (event.type == SyncEntityType.syncResetV1) {
        reset();
      }

      items.add(event);
    }

    await _processBatch(items);
  }

  Future<void> _processBatch(List<SyncEvent> batch) async {
    if (batch.isEmpty) {
      return;
    }

    final type = batch.first.type;
    if (type == SyncEntityType.userV1) {
      _usersSent.addAll(batch.map((event) => (event.data as SyncUserV1).id));
    }
    RemoteSyncTrace.at(RemoteSyncStep.write, type.toJson());
    await _handleSyncData(type, batch.map((e) => e.data));
    RemoteSyncTrace.at(RemoteSyncStep.acknowledge);
    await _syncApiRepository.ack([batch.last.ack]);
    RemoteSyncTrace.at(RemoteSyncStep.stream);
    batch.clear();
  }

  Future<void> _handleSyncData(SyncEntityType type, Iterable<Object> data) async {
    _logger.fine("Processing sync data for $type of length ${data.length}");
    switch (type) {
      case SyncEntityType.authUserV1:
        return _syncStreamRepository.updateAuthUsersV1(data.cast());
      case SyncEntityType.authUserV2:
        return _syncStreamRepository.updateAuthUsersV2(data.cast());
      case SyncEntityType.userV1:
        return _syncStreamRepository.updateUsersV1(data.cast());
      case SyncEntityType.userDeleteV1:
        return _syncStreamRepository.deleteUsersV1(data.cast());
      case SyncEntityType.partnerV1:
        return _syncStreamRepository.updatePartnerV1(data.cast());
      case SyncEntityType.partnerDeleteV1:
        return _syncStreamRepository.deletePartnerV1(data.cast());
      case SyncEntityType.assetV1:
        final remoteSyncAssets = data.cast<SyncAssetV1>();
        await _syncStreamRepository.updateAssetsV1(remoteSyncAssets);
        if (CurrentPlatform.isAndroid && Store.get(StoreKey.manageLocalMediaAndroid, false)) {
          await _syncAssetTrashStatus(remoteSyncAssets.where((e) => e.deletedAt != null).map((e) => e.id).toList());
        }
        return;
      case SyncEntityType.assetV2:
        final remoteSyncAssets = data.cast<SyncAssetV2>();
        await _syncStreamRepository.updateAssetsV2(remoteSyncAssets);
        if (CurrentPlatform.isAndroid && Store.get(StoreKey.manageLocalMediaAndroid, false)) {
          await _syncAssetTrashStatus(remoteSyncAssets.where((e) => e.deletedAt != null).map((e) => e.id).toList());
        }
        return;
      case SyncEntityType.assetDeleteV1:
        final remoteSyncAssets = data.cast<SyncAssetDeleteV1>();
        if (CurrentPlatform.isAndroid && Store.get(StoreKey.manageLocalMediaAndroid, false)) {
          await _syncAssetDeletion(remoteSyncAssets.map((e) => e.assetId).toList());
        }
        return _syncStreamRepository.deleteAssetsV1(remoteSyncAssets);
      case SyncEntityType.assetExifV1:
        return _syncStreamRepository.updateAssetsExifV1(data.cast());
      case SyncEntityType.assetEditV1:
        return _syncStreamRepository.updateAssetEditsV1(data.cast());
      case SyncEntityType.assetEditDeleteV1:
        return _syncStreamRepository.deleteAssetEditsV1(data.cast());
      case SyncEntityType.assetMetadataV1:
        return _syncStreamRepository.updateAssetsMetadataV1(data.cast());
      case SyncEntityType.assetMetadataDeleteV1:
        return _syncStreamRepository.deleteAssetsMetadataV1(data.cast());
      case SyncEntityType.partnerAssetV1:
        return _syncStreamRepository.updateAssetsV1(data.cast(), debugLabel: 'partner');
      case SyncEntityType.partnerAssetV2:
        return _syncStreamRepository.updateAssetsV2(data.cast(), debugLabel: 'partner');
      case SyncEntityType.partnerAssetBackfillV1:
        return _syncStreamRepository.updateAssetsV1(data.cast(), debugLabel: 'partner backfill');
      case SyncEntityType.partnerAssetBackfillV2:
        return _syncStreamRepository.updateAssetsV2(data.cast(), debugLabel: 'partner backfill');
      case SyncEntityType.partnerAssetDeleteV1:
        return _syncStreamRepository.deleteAssetsV1(data.cast(), debugLabel: "partner");
      case SyncEntityType.partnerAssetExifV1:
        return _syncStreamRepository.updateAssetsExifV1(data.cast(), debugLabel: 'partner');
      case SyncEntityType.partnerAssetExifBackfillV1:
        return _syncStreamRepository.updateAssetsExifV1(data.cast(), debugLabel: 'partner backfill');
      case SyncEntityType.albumV1:
        return _syncStreamRepository.updateAlbumsV1(data.cast());
      case SyncEntityType.albumV2:
        return _syncStreamRepository.updateAlbumsV2(data.cast());
      case SyncEntityType.albumDeleteV1:
        return _syncStreamRepository.deleteAlbumsV1(data.cast());
      case SyncEntityType.albumUserV1:
        return _syncStreamRepository.updateAlbumUsersV1(data.cast());
      case SyncEntityType.albumUserBackfillV1:
        return _syncStreamRepository.updateAlbumUsersV1(data.cast(), debugLabel: 'backfill');
      case SyncEntityType.albumUserDeleteV1:
        return _syncStreamRepository.deleteAlbumUsersV1(data.cast());
      case SyncEntityType.albumAssetCreateV1:
        return _syncStreamRepository.updateAssetsV1(data.cast(), debugLabel: 'album asset create');
      case SyncEntityType.albumAssetCreateV2:
        return _syncStreamRepository.updateAssetsV2(data.cast(), debugLabel: 'album asset create');
      case SyncEntityType.albumAssetUpdateV1:
        return _syncStreamRepository.updateAssetsV1(data.cast(), debugLabel: 'album asset update');
      case SyncEntityType.albumAssetUpdateV2:
        return _syncStreamRepository.updateAssetsV2(data.cast(), debugLabel: 'album asset update');
      case SyncEntityType.albumAssetBackfillV1:
        return _syncStreamRepository.updateAssetsV1(data.cast(), debugLabel: 'album asset backfill');
      case SyncEntityType.albumAssetBackfillV2:
        return _syncStreamRepository.updateAssetsV2(data.cast(), debugLabel: 'album asset backfill');
      case SyncEntityType.albumAssetExifCreateV1:
        return _syncStreamRepository.updateAssetsExifV1(data.cast(), debugLabel: 'album asset exif create');
      case SyncEntityType.albumAssetExifUpdateV1:
        return _syncStreamRepository.updateAssetsExifV1(data.cast(), debugLabel: 'album asset exif update');
      case SyncEntityType.albumAssetExifBackfillV1:
        return _syncStreamRepository.updateAssetsExifV1(data.cast(), debugLabel: 'album asset exif backfill');
      case SyncEntityType.albumToAssetV1:
        return _syncStreamRepository.updateAlbumToAssetsV1(data.cast());
      case SyncEntityType.albumToAssetBackfillV1:
        return _syncStreamRepository.updateAlbumToAssetsV1(data.cast(), debugLabel: 'backfill');
      case SyncEntityType.albumToAssetDeleteV1:
        return _syncStreamRepository.deleteAlbumToAssetsV1(data.cast());
      // No-op. SyncAckV1 entities are checkpoints in the sync stream
      // to acknowledge that the client has processed all the backfill events
      case SyncEntityType.syncAckV1:
        return;
      // SyncCompleteV1 is used to signal the completion of the sync process. Cleanup stale assets and signal completion
      case SyncEntityType.syncCompleteV1:
        return;
      // return _syncStreamRepository.pruneAssets();
      // Request to reset the client state. Clear everything related to remote entities
      case SyncEntityType.syncResetV1:
        return _syncStreamRepository.reset();
      case SyncEntityType.memoryV1:
      case SyncEntityType.memoryV2:
        return _syncStreamRepository.updateMemoriesV2(data.cast());
      case SyncEntityType.memoryDeleteV1:
        return _syncStreamRepository.deleteMemoriesV1(data.cast());
      case SyncEntityType.memoryToAssetV1:
      case SyncEntityType.memoryToAssetV2:
        return _syncStreamRepository.updateMemoryAssetsV1(data.cast());
      case SyncEntityType.memoryToAssetDeleteV1:
        return _syncStreamRepository.deleteMemoryAssetsV1(data.cast());
      case SyncEntityType.stackV1:
        return _syncStreamRepository.updateStacksV1(data.cast());
      case SyncEntityType.stackDeleteV1:
        return _syncStreamRepository.deleteStacksV1(data.cast());
      case SyncEntityType.partnerStackV1:
        return _syncStreamRepository.updateStacksV1(data.cast(), debugLabel: 'partner');
      case SyncEntityType.partnerStackBackfillV1:
        return _syncStreamRepository.updateStacksV1(data.cast(), debugLabel: 'partner backfill');
      case SyncEntityType.partnerStackDeleteV1:
        return _syncStreamRepository.deleteStacksV1(data.cast(), debugLabel: 'partner');
      case SyncEntityType.userMetadataV1:
        return _syncStreamRepository.updateUserMetadatasV1(data.cast());
      case SyncEntityType.userMetadataDeleteV1:
        return _syncStreamRepository.deleteUserMetadatasV1(data.cast());
      case SyncEntityType.personV1:
        return _syncStreamRepository.updatePeopleV1(data.cast());
      case SyncEntityType.personDeleteV1:
        return _syncStreamRepository.deletePeopleV1(data.cast());
      case SyncEntityType.assetFaceV1:
        return _syncStreamRepository.updateAssetFacesV1(data.cast());
      case SyncEntityType.assetFaceV2:
      case SyncEntityType.assetFaceV3:
        return _syncStreamRepository.updateAssetFacesV3(data.cast());
      case SyncEntityType.assetFaceDeleteV1:
        return _syncStreamRepository.deleteAssetFacesV1(data.cast());
      case SyncEntityType.assetOcrV1:
        return _syncStreamRepository.updateAssetOcrV1(data.cast());
      case SyncEntityType.assetOcrDeleteV1:
        return _syncStreamRepository.deleteAssetOcrV1(data.cast());
    }
  }

  Future<void> handleWsAssetUploadReadyV1Batch(List<dynamic> batchData) async {
    if (batchData.isEmpty || isCancelled) {
      return;
    }

    _logger.info('Processing batch of ${batchData.length} AssetUploadReadyV1 events');

    final List<SyncAssetV1> assets = [];
    final List<SyncAssetExifV1> exifs = [];

    try {
      for (final data in batchData) {
        if (data is! Map<String, dynamic>) {
          continue;
        }

        final payload = data;
        final assetData = payload['asset'];
        final exifData = payload['exif'];

        if (assetData == null || exifData == null) {
          continue;
        }

        final asset = SyncAssetV1.fromJson(assetData);
        final exif = SyncAssetExifV1.fromJson(exifData);

        if (asset != null && exif != null) {
          assets.add(asset);
          exifs.add(exif);
        }
      }

      if (assets.isNotEmpty && exifs.isNotEmpty) {
        await _syncStreamRepository.updateAssetsV1(assets, debugLabel: 'websocket-batch');
        await _syncStreamRepository.updateAssetsExifV1(exifs, debugLabel: 'websocket-batch');
        _logger.info('Successfully processed ${assets.length} assets in batch');
      }
    } catch (error, stackTrace) {
      _logger.severe("Error processing AssetUploadReadyV1 websocket batch events", error, stackTrace);
    }
  }

  Future<void> handleWsAssetUploadReadyV2Batch(List<dynamic> batchData) async {
    if (batchData.isEmpty || isCancelled) {
      return;
    }

    _logger.info('Processing batch of ${batchData.length} AssetUploadReadyV2 events');

    final List<SyncAssetV2> assets = [];
    final List<SyncAssetExifV1> exifs = [];

    try {
      for (final data in batchData) {
        if (data is! Map<String, dynamic>) {
          continue;
        }

        final payload = data;
        final assetData = payload['asset'];
        final exifData = payload['exif'];

        if (assetData == null || exifData == null) {
          continue;
        }

        final asset = SyncAssetV2.fromJson(assetData);
        final exif = SyncAssetExifV1.fromJson(exifData);

        if (asset != null && exif != null) {
          assets.add(asset);
          exifs.add(exif);
        }
      }

      if (assets.isNotEmpty && exifs.isNotEmpty) {
        await _syncStreamRepository.updateAssetsV2(assets, debugLabel: 'websocket-batch');
        await _syncStreamRepository.updateAssetsExifV1(exifs, debugLabel: 'websocket-batch');
        _logger.info('Successfully processed ${assets.length} assets in batch');
      }
    } catch (error, stackTrace) {
      _logger.severe("Error processing AssetUploadReadyV2 websocket batch events", error, stackTrace);
    }
  }

  Future<void> handleWsAssetEditReadyV1(dynamic data) async {
    if (isCancelled) {
      return;
    }
    _logger.info('Processing AssetEditReadyV1 event');

    try {
      if (data is! Map<String, dynamic>) {
        throw ArgumentError("Invalid data format for AssetEditReadyV1 event");
      }

      final payload = data;

      if (payload['asset'] == null) {
        throw ArgumentError("Missing 'asset' field in AssetEditReadyV1 event data");
      }

      final asset = SyncAssetV1.fromJson(payload['asset']);
      if (asset == null) {
        throw ArgumentError("Failed to parse 'asset' field in AssetEditReadyV1 event data");
      }

      List<SyncAssetEditV1> assetEdits = [];

      // Edits are only send on v2.6.0+
      if (payload['edit'] != null && payload['edit'] is List<dynamic>) {
        assetEdits = (payload['edit'] as List<dynamic>)
            .map((e) => SyncAssetEditV1.fromJson(e))
            .whereType<SyncAssetEditV1>()
            .toList();
      }

      await _syncStreamRepository.updateAssetsV1([asset], debugLabel: 'websocket-edit');
      await _syncStreamRepository.replaceAssetEditsV1(asset.id, assetEdits, debugLabel: 'websocket-edit');

      _logger.info(
        'Successfully processed AssetEditReadyV1 event for asset ${asset.id} with ${assetEdits.length} edits',
      );
    } catch (error, stackTrace) {
      _logger.severe("Error processing AssetEditReadyV1 websocket event", error, stackTrace);
    }
  }

  Future<void> handleWsAssetEditReadyV2(dynamic data) async {
    if (isCancelled) {
      return;
    }
    _logger.info('Processing AssetEditReadyV2 event');

    try {
      if (data is! Map<String, dynamic>) {
        throw ArgumentError("Invalid data format for AssetEditReadyV2 event");
      }

      final payload = data;

      if (payload['asset'] == null) {
        throw ArgumentError("Missing 'asset' field in AssetEditReadyV2 event data");
      }

      final asset = SyncAssetV2.fromJson(payload['asset']);
      if (asset == null) {
        throw ArgumentError("Failed to parse 'asset' field in AssetEditReadyV2 event data");
      }

      final assetEdits = (payload['edit'] as List<dynamic>)
          .map((e) => SyncAssetEditV1.fromJson(e))
          .whereType<SyncAssetEditV1>()
          .toList();

      await _syncStreamRepository.updateAssetsV2([asset], debugLabel: 'websocket-edit');
      await _syncStreamRepository.replaceAssetEditsV1(asset.id, assetEdits, debugLabel: 'websocket-edit');

      _logger.info(
        'Successfully processed AssetEditReadyV2 event for asset ${asset.id} with ${assetEdits.length} edits',
      );
    } catch (error, stackTrace) {
      _logger.severe("Error processing AssetEditReadyV2 websocket event", error, stackTrace);
    }
  }

  Future<void> _handleRemoteDeleted(Iterable<String> remoteIds) async {
    if (remoteIds.isEmpty) {
      return Future.value();
    } else {
      final localAssetsToTrash = await _localAssetRepository.getAssetsFromBackupAlbums(remoteIds);
      if (localAssetsToTrash.isNotEmpty) {
        await _trashLocalAssets(localAssetsToTrash);
      } else {
        _logger.info("No assets found in backup-enabled albums for remote assets: $remoteIds");
      }
    }
  }

  Future<void> _trashLocalAssets(Map<String, List<LocalAsset>> localAssetsToTrash) async {
    final localIds = localAssetsToTrash.values.expand((assets) => assets).map((asset) => asset.id).toList();
    _logger.info("Moving to trash ${localIds.join(", ")} assets");
    final movedIds = await _assetMediaRepository.deleteAll(localIds);
    if (movedIds.isNotEmpty) {
      final movedAssetsByAlbum = localAssetsToTrash.map(
        (albumId, assets) => MapEntry(albumId, assets.where((asset) => movedIds.contains(asset.id)).toList()),
      )..removeWhere((_, assets) => assets.isEmpty);

      await _trashedLocalAssetRepository.trashLocalAsset(movedAssetsByAlbum);
    }
  }

  Future<void> _applyRemoteRestoreToLocal() async {
    final assetsToRestore = await _trashedLocalAssetRepository.getToRestore();
    if (assetsToRestore.isNotEmpty) {
      final restoredIds = await _assetMediaRepository.restoreAssetsFromTrash(assetsToRestore);
      await _trashedLocalAssetRepository.applyRestoredAssets(restoredIds);
    } else {
      _logger.info("No remote assets found for restoration");
    }
  }

  Future<void> _syncAssetTrashStatus(List<String> remoteIds) async {
    if (!(await _permissionRepository.hasManageMediaPermission())) {
      _logger.warning("Syncing asset trash status cannot proceed because MANAGE_MEDIA permission is missing");
      return;
    }

    await _handleRemoteDeleted(remoteIds);
    await _applyRemoteRestoreToLocal();
  }

  Future<void> _syncAssetDeletion(List<String> remoteIds) async {
    if (!(await _permissionRepository.hasManageMediaPermission())) {
      _logger.warning("Syncing asset deletion cannot proceed because MANAGE_MEDIA permission is missing");
      return;
    }

    await _handleRemoteDeleted(remoteIds);
  }

  /// The mark of [_resetSessionAfterRefusedRow] in the pre-sync status of the install (not a task of upstream's list)
  static const _refusedRowReset = 'immuch360_ResetAfterRefusedRow';

  /// A row of the stream refused by the app's database because a row it refers to never came (SQLite 787): the
  /// session's checkpoints are ahead of this database. Releases 47 to 61 left such installs behind after a settings
  /// file restored an account: their database filled under the old install's session, and once the server restamped
  /// the user rows (its nightly task) they held every user but stopped for good at a photo of a partner that the
  /// session had acknowledged long before. Every checkpoint of the session is reset and the sync runs again, once per
  /// install: a passing race of the server (the details of a photo just uploaded, before the photo) costs one full
  /// stream at most, and a row still refused stops the sync as before
  Future<bool> _resetSessionAfterRefusedRow(Object error) async {
    final status = (jsonDecode(Store.get(StoreKey.syncMigrationStatus, "[]")) as List).cast<String>();
    if (!RemoteSyncFailure.isForeignKey(error) || status.contains(_refusedRowReset)) {
      return false;
    }
    _logger.warning(
      "A row of the server refers to one this database never received: the server sends everything again, once",
    );
    RemoteSyncTrace.at(RemoteSyncStep.resetProgress);
    await _syncApiRepository.resetSyncAcks();
    await Store.put(StoreKey.syncMigrationStatus, jsonEncode([...status, _refusedRowReset]));
    return true;
  }

  static const _ownUserNotSent =
      "The server did not send the signed-in account's own user record: the app wrote it from the account so that "
      'its photos and videos sync, and the server\'s record replaces it when it comes. If this comes back at every '
      'sync, the account\'s row on the server may be stamped later than the server\'s clock: select id, "updatedAt", '
      '"updateId", now() from "user";';

  /// An app database with no user of the server, under a session that may have synced before: an account restored
  /// from a settings file (on a new install, or after a sign out, which keeps the pre-sync status), the session of
  /// another install. That session's checkpoints say the users were sent, so its stream would bring the photos
  /// without their owner, and the database refuses them. An empty database needs everything: every checkpoint of the
  /// session is reset first, and the stream starts with the users. On a new session there is nothing to reset. The
  /// same for a database that has other users but not the signed-in account: a sync of releases 47 to 61 wrote the
  /// row of a user changed since (an upload restamps it) and stopped at the account's first photo, and the rest of
  /// that session's rows (partners, albums, people, memories) never came
  Future<void> _resetSessionIfUsersMissing() async {
    if (await _syncStreamRepository.hasNoUsers()) {
      _logger.info("No user in the app's database: the server sends everything again");
    } else if (await _syncStreamRepository.lacksSignedInUser()) {
      _logger.info("The signed-in account is not among the app's users: the server sends everything again");
    } else {
      return;
    }
    await _syncApiRepository.resetSyncAcks();
  }
}
