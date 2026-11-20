import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/asset_metadata.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart' hide AssetVisibility;
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/asset.service.dart';
import 'package:immich_mobile/domain/services/gpano_sidecar.dart';
import 'package:immich_mobile/domain/services/network_file_reader.dart';
import 'package:immich_mobile/domain/services/network_file_system.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/extensions/network_capability_extensions.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/repositories/backup.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/storage.repository.dart';
import 'package:immich_mobile/platform/connectivity_api.g.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/infrastructure/storage.provider.dart';
import 'package:immich_mobile/repositories/asset_media.repository.dart';
import 'package:immich_mobile/repositories/upload.repository.dart';
import 'package:logging/logging.dart';
import 'package:openapi/api.dart';
import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart' show PMProgressHandler;

/// Callbacks for upload progress and status updates
class UploadCallbacks {
  final void Function(String id, String filename, int bytes, int totalBytes)? onProgress;
  final void Function(String localId, String remoteId)? onSuccess;
  final void Function(String id, String errorMessage)? onError;
  final void Function(String id, double progress)? onICloudProgress;

  const UploadCallbacks({this.onProgress, this.onSuccess, this.onError, this.onICloudProgress});
}

/// Callbacks of the uploads of files that are not assets of this device, by the id of their [UploadSource]
class SourceUploadCallbacks {
  /// A file of a share as it is right before it is sent: [entry] has the size and the date the request announces
  final void Function(String id, NetworkEntry entry)? onSending;
  final void Function(String id, int bytes, int totalBytes)? onProgress;

  /// [isDuplicate] when the server already had the file, [remoteId] being the asset it had
  final void Function(String id, String remoteId, {required bool isDuplicate})? onSuccess;
  final void Function(String id, String errorMessage)? onError;

  const SourceUploadCallbacks({this.onSending, this.onProgress, this.onSuccess, this.onError});
}

/// A file to send that is not an asset of this device: a file shared to the app, a file of a network share
class UploadSource {
  const UploadSource({
    required this.id,
    required this.filename,
    required this.length,
    required this.openRead,
    required this.createdAt,
    required this.modifiedAt,
    required this.deviceAssetId,
    this.isFavorite = false,
    this.sidecarXmp,
    this.headers = const {},
    this.metadataJson,
  });

  /// What the callbacks get
  final String id;
  final String filename;
  final int length;

  /// A new stream of the [length] bytes of the file from the first one, each time it is called: a request sent again
  /// reads the file again
  final Stream<List<int>> Function() openRead;
  final DateTime createdAt;
  final DateTime modifiedAt;
  final String deviceAssetId;
  final bool isFavorite;

  /// An XMP sidecar sent with the file (see gpanoSidecarXmp), named after it; null for none
  final String? sidecarXmp;

  /// More headers of the request: the x-immich-checksum of a splat photo, which lets the server answer a duplicate
  /// before the body is read
  final Map<String, String> headers;

  /// The metadata field of the request, a JSON list of {key, value} items (servers 2.5.0 and later); null for none
  final String? metadataJson;
}

/// A file of a network share to send to the server, read on [fileSystem]
class NetworkUploadItem {
  const NetworkUploadItem({required this.fileSystem, required this.entry, this.sidecarXmp});

  final NetworkFileSystem fileSystem;
  final NetworkEntry entry;

  /// The XMP sidecar that goes with the file, null for none: the GPano tags of a drone sphere (see gpanoSidecarXmp)
  final String? sidecarXmp;

  /// What the callbacks get for this file: its share and its path
  String get id => networkUploadId(entry);
}

/// The id of a file of a share in the callbacks and the progress of its upload
String networkUploadId(NetworkEntry entry) => '${entry.sourceId}:${entry.path}';

/// The deviceAssetId of a file of a share: stable for the file at this place, whatever device sends it, and apart from
/// the ids of the assets of the device. A file imported from a drone or a card (see NetworkEntry.isImported) by its
/// name and size, the same through the drone, a card reader or another plug.
String networkDeviceAssetId(NetworkEntry entry) => entry.isImported
    ? 'import-${sha1.convert(utf8.encode('${entry.name}${entry.size}'))}'
    : 'share-${sha1.convert(utf8.encode('${entry.sourceId}${entry.path}'))}';

/// The share of a file being sent, noting whether it gave fewer bytes than asked: the reader never asks past the size
/// announced, so the file got shorter since its stat
class _ShortReadWatch implements NetworkFileSystem {
  _ShortReadWatch(this._share);

  final NetworkFileSystem _share;
  bool fellShort = false;

  @override
  NetworkSource get source => _share.source;

  @override
  Future<List<NetworkEntry>> list(String path) => _share.list(path);

  @override
  Future<NetworkEntry> stat(String path) => _share.stat(path);

  @override
  Future<Uint8List> readRange(String path, int offset, int length) async {
    final bytes = await _share.readRange(path, offset, length);
    if (bytes.length < length) {
      fellShort = true;
    }
    return bytes;
  }

  @override
  Future<void> close() => _share.close();
}

final foregroundUploadServiceProvider = Provider((ref) {
  // ignore: dispose-provided-instances
  return ForegroundUploadService(
    ref.watch(uploadRepositoryProvider),
    ref.watch(storageRepositoryProvider),
    ref.watch(driftProvider).backupRepository,
    ref.watch(connectivityApiProvider),
    ref.watch(assetMediaRepositoryProvider),
    ref.watch(assetServiceProvider),
  );
});

/// Service for handling foreground HTTP uploads
///
/// This service handles synchronous uploads using HTTP client with
/// concurrent worker pools. Used for manual backups, auto backups
/// (foreground mode), and share intent uploads.
class ForegroundUploadService {
  ForegroundUploadService(
    this._uploadRepository,
    this._storageRepository,
    this._backupRepository,
    this._connectivityApi,
    this._assetMediaRepository,
    this._assetService,
  );

  final UploadRepository _uploadRepository;
  final StorageRepository _storageRepository;
  final BackupRepository _backupRepository;
  final ConnectivityApi _connectivityApi;
  final AssetMediaRepository _assetMediaRepository;
  final AssetService _assetService;
  final Logger _logger = Logger('ForegroundUploadService');

  /// Set to stop the uploads of the assets of this device and of the files shared to the app
  bool shouldAbortUpload = false;

  /// Set to stop the uploads of the files of the network shares. Apart from [shouldAbortUpload]: a backup that is
  /// cancelled or that starts must not stop nor restart an upload from a share, and the other way round.
  bool shouldAbortNetworkUpload = false;

  Future<({int total, int remainder, int processing})> getBackupCounts(String userId) {
    return _backupRepository.getAllCounts(userId);
  }

  Future<List<LocalAsset>> getBackupCandidates(String userId, {bool onlyHashed = true}) {
    return _backupRepository.getCandidates(userId, onlyHashed: onlyHashed);
  }

  /// Bulk upload of backup candidates from selected albums
  Future<void> uploadCandidates(
    String userId,
    Completer<void> cancelToken, {
    UploadCallbacks callbacks = const UploadCallbacks(),
    bool useSequentialUpload = false,
  }) async {
    final candidates = await _backupRepository.getCandidates(userId);
    if (candidates.isEmpty) {
      return;
    }

    final networkCapabilities = await _connectivityApi.getCapabilities();
    final hasWifi = networkCapabilities.isUnmetered;
    _logger.info('Network capabilities: $networkCapabilities, hasWifi/isUnmetered: $hasWifi');

    if (useSequentialUpload) {
      await _uploadSequentially(items: candidates, cancelToken: cancelToken, hasWifi: hasWifi, callbacks: callbacks);
    } else {
      await _executeWithWorkerPool<LocalAsset>(
        items: candidates,
        cancelToken: cancelToken,
        shouldSkip: (asset) {
          final requireWifi = _shouldRequireWiFi(asset);
          return requireWifi && !hasWifi;
        },
        processItem: (asset) => uploadSingleAsset(asset, cancelToken, callbacks: callbacks),
      );
    }
  }

  /// Sequential upload - used for background isolate where concurrent HTTP clients may cause issues
  Future<void> _uploadSequentially({
    required List<LocalAsset> items,
    required Completer<void> cancelToken,
    required bool hasWifi,
    required UploadCallbacks callbacks,
  }) async {
    await _storageRepository.clearCache();
    shouldAbortUpload = false;

    for (final asset in items) {
      if (shouldAbortUpload || cancelToken.isCompleted) {
        break;
      }

      final requireWifi = _shouldRequireWiFi(asset);
      if (requireWifi && !hasWifi) {
        _logger.warning('Skipping upload for ${asset.id} because it requires WiFi');
        continue;
      }

      await uploadSingleAsset(asset, cancelToken, callbacks: callbacks);
    }
  }

  /// Manually upload picked local assets
  Future<void> uploadManual(
    List<LocalAsset> localAssets, {
    Completer<void>? cancelToken,
    UploadCallbacks callbacks = const UploadCallbacks(),
  }) async {
    if (localAssets.isEmpty) {
      return;
    }

    await _executeWithWorkerPool<LocalAsset>(
      items: localAssets,
      cancelToken: cancelToken,
      processItem: (asset) => uploadSingleAsset(asset, cancelToken, callbacks: callbacks, reportUnsupported: true),
    );
  }

  /// Upload files from shared intent
  Future<void> uploadShareIntent(
    List<File> files, {
    Completer<void>? cancelToken,
    void Function(String fileId, int bytes, int totalBytes)? onProgress,
    void Function(String fileId, String remoteAssetId)? onSuccess,
    void Function(String fileId, String errorMessage)? onError,
  }) async {
    if (files.isEmpty) {
      return;
    }
    await _executeWithWorkerPool<File>(
      items: files,
      cancelToken: cancelToken,
      processItem: (file) async {
        final fileId = p.hash(file.path).toString();

        final UploadResult result;
        try {
          // ignore: avoid_slow_async_io
          final stats = await file.stat();
          result = await _uploadSingleFile(
            UploadSource(
              id: fileId,
              filename: p.basename(file.path),
              length: stats.size,
              openRead: file.openRead,
              createdAt: stats.changed,
              modifiedAt: stats.modified,
              deviceAssetId: fileId,
            ),
            cancelToken: cancelToken,
            onProgress: (bytes, totalBytes) => onProgress?.call(fileId, bytes, totalBytes),
            logContext: 'shareIntent[$fileId]',
          );
        } catch (error) {
          onError?.call(fileId, error.toString());
          return;
        }

        if (result.isSuccess) {
          onSuccess?.call(fileId, result.remoteAssetId!);
        } else if (!result.isCancelled && result.errorMessage != null) {
          _logger.warning("Error(${result.statusCode}) uploading $fileId", result.error ?? result.errorMessage);
          onError?.call(fileId, result.errorMessage!);
        }
      },
    );
  }

  /// Sends one file that is not an asset of this device and not a file of a share: the splat photo a SplatSaveJob
  /// wrote, with its checksum header and its metadata. Stopped by [cancelToken] only.
  Future<UploadResult> uploadSource(
    UploadSource source, {
    Completer<void>? cancelToken,
    void Function(int bytes, int totalBytes)? onProgress,
  }) => _uploadSingleFile(
    source,
    cancelToken: cancelToken,
    onProgress: onProgress,
    logContext: 'source[${source.deviceAssetId}]',
  );

  /// Sends files of the network shares, one at a time: a video or a large file of an SMB share takes the stream pool
  /// of its connection (six reads at once) for itself, which a second file read meanwhile would only slow down.
  /// Stopped by [cancelToken] and by [cancelNetworkUploads], never by the cancel of a backup.
  Future<void> uploadNetworkFiles(
    List<NetworkUploadItem> items, {
    required Completer<void> cancelToken,
    SourceUploadCallbacks callbacks = const SourceUploadCallbacks(),
  }) async {
    if (items.isEmpty) {
      return;
    }

    await _executeWithWorkerPool<NetworkUploadItem>(
      items: items,
      cancelToken: cancelToken,
      fromNetworkShares: true,
      concurrentWorkers: 1,
      processItem: (item) => _uploadNetworkFile(item, cancelToken, callbacks),
    );
  }

  Future<void> _uploadNetworkFile(
    NetworkUploadItem item,
    Completer<void> cancelToken,
    SourceUploadCallbacks callbacks,
  ) async {
    final entry = item.entry;
    final id = item.id;
    final deviceAssetId = networkDeviceAssetId(entry);
    try {
      // The listing may be older than the file: one still being copied to the share has grown since, and would go
      // out cut at its listed size. The size and the date of now are what the request announces, what the reader
      // reads and what the record keeps; the listing stands in for what a share leaves out of its stat.
      final current = await item.fileSystem.stat(entry.path);
      final size = current.size ?? entry.size;
      if (size == null) {
        callbacks.onError?.call(id, 'The share gives no size for ${entry.name}');
        return;
      }
      final modified = current.modified ?? entry.modified;
      callbacks.onSending?.call(
        id,
        NetworkEntry(
          sourceId: entry.sourceId,
          path: entry.path,
          isDirectory: false,
          size: size,
          modified: modified,
          mimeType: entry.mimeType,
        ),
      );

      // A share knows when a file was last changed only; the server reads the date the photo was taken from the file
      final date = (modified ?? DateTime.now()).toUtc();
      final share = _ShortReadWatch(item.fileSystem);
      final source = UploadSource(
        id: id,
        filename: entry.name,
        length: size,
        openRead: () => readWholeFile(share, entry.path, size, isCancelled: () => cancelToken.isCompleted),
        createdAt: date,
        modifiedAt: date,
        deviceAssetId: deviceAssetId,
        sidecarXmp: item.sidecarXmp,
      );

      // No x-immich-checksum header: hashing the file first would read it from the share twice. The server hashes
      // what it receives and answers "duplicate" for a file it already has, once the whole file went over.
      final result = await _uploadSingleFile(
        source,
        cancelToken: cancelToken,
        onProgress: (bytes, totalBytes) => callbacks.onProgress?.call(id, bytes, totalBytes),
        logContext: 'networkShare[$deviceAssetId]',
      );

      if (result.isSuccess && result.remoteAssetId != null) {
        callbacks.onSuccess?.call(id, result.remoteAssetId!, isDuplicate: result.isDuplicate);
      } else if (result.isCancelled || cancelToken.isCompleted) {
        // The reader may stop the request before the abort does: either way the user cancelled, nothing failed
        shouldAbortNetworkUpload = true;
      } else {
        // The listing and the stat disagree, then the share gave fewer bytes than the stat: the file is still being
        // written. Said plainly, whatever the HTTP client made of the error of the reader.
        final isBeingWritten = share.fellShort && entry.size != null && entry.size != size;
        final errorMessage = isBeingWritten
            ? '${entry.name} is still being written on the share (${entry.size} bytes listed, $size when its upload '
                  'started, then fewer could be read): send it again once it is complete'
            : result.errorMessage ?? 'Upload failed with status ${result.statusCode}';
        // The error goes as the error of the record, as upstream's upload lines (211773f778): LogService then hides
        // the server's host and IP that an HTTP client error prints on their own
        _logger.warning(
          "Error(${result.statusCode}) uploading ${entry.path} from a share",
          isBeingWritten ? errorMessage : result.error ?? errorMessage,
        );
        callbacks.onError?.call(id, errorMessage);
        if (errorMessage == "Quota has been exceeded!") {
          shouldAbortNetworkUpload = true;
        }
      }
    } catch (error, stackTrace) {
      _logger.warning("Error uploading ${entry.path} from a share", error, stackTrace);
      callbacks.onError?.call(id, error.toString());
    }
  }

  /// Stops the uploads of the assets of this device, and with them those of the network shares: called on logout
  void cancel() {
    shouldAbortUpload = true;
    shouldAbortNetworkUpload = true;
  }

  /// Stops the uploads of the files of the network shares only
  void cancelNetworkUploads() {
    shouldAbortNetworkUpload = true;
  }

  /// Generic worker pool for concurrent uploads
  ///
  /// [items] - List of items to process
  /// [cancelToken] - Token to cancel the operation
  /// [processItem] - Function to process each item with an HTTP client
  /// [shouldSkip] - Optional function to skip items (e.g., WiFi requirement check)
  /// [concurrentWorkers] - Number of concurrent workers (default: 3)
  /// [fromNetworkShares] - Files of the network shares, stopped by [shouldAbortNetworkUpload] instead of
  /// [shouldAbortUpload]
  Future<void> _executeWithWorkerPool<T>({
    required List<T> items,
    required Completer<void>? cancelToken,
    required Future<void> Function(T item) processItem,
    bool Function(T item)? shouldSkip,
    int concurrentWorkers = 3,
    bool fromNetworkShares = false,
  }) async {
    if (fromNetworkShares) {
      // The files of a share are not in the cache of the assets of the device, which a backup running meanwhile uses
      shouldAbortNetworkUpload = false;
    } else {
      await _storageRepository.clearCache();
      shouldAbortUpload = false;
    }
    bool isAborted() => fromNetworkShares ? shouldAbortNetworkUpload : shouldAbortUpload;

    int currentIndex = 0;

    Future<void> worker() async {
      while (true) {
        if (isAborted() || (cancelToken != null && cancelToken.isCompleted)) {
          break;
        }

        final index = currentIndex;
        if (index >= items.length) {
          break;
        }
        currentIndex++;

        final item = items[index];

        if (shouldSkip?.call(item) ?? false) {
          continue;
        }

        await processItem(item);
      }
    }

    final workerFutures = <Future<void>>[];
    for (int i = 0; i < concurrentWorkers; i++) {
      workerFutures.add(worker());
    }

    await Future.wait(workerFutures);
  }

  @visibleForTesting
  Future<void> uploadSingleAsset(
    LocalAsset asset,
    Completer<void>? cancelToken, {
    required UploadCallbacks callbacks,
    bool reportUnsupported = false,
  }) async {
    final t = StaticTranslations.instance;
    // A computer has its own wording: its files are those of the folders of the library
    final assetNotFoundOnDevice = CurrentPlatform.isDesktop
        ? t.asset_not_found_on_computer
        : CurrentPlatform.isAndroid
        ? t.asset_not_found_on_device_android
        : t.asset_not_found_on_device_ios;
    File? file;
    File? livePhotoFile;

    try {
      final remoteId = (await _assetService.getLocalAsset(asset.id))?.remoteId;
      if (remoteId != null) {
        await _handleUploadSuccess(asset, remoteId, callbacks);
        return;
      }

      final entity = await _storageRepository.getAssetEntityForAsset(asset);
      if (entity == null) {
        callbacks.onError?.call(asset.localId!, assetNotFoundOnDevice);
        return;
      }

      final isAvailableLocally = await _storageRepository.isAssetAvailableLocally(asset.id);

      if (!isAvailableLocally && CurrentPlatform.isIOS) {
        _logger.info("Loading iCloud asset ${asset.id} - ${asset.name}");

        // Create progress handler for iCloud download
        PMProgressHandler? progressHandler;
        StreamSubscription? progressSubscription;

        progressHandler = PMProgressHandler();
        progressSubscription = progressHandler.stream.listen((event) {
          callbacks.onICloudProgress?.call(asset.localId!, event.progress);
        });

        try {
          file = await _storageRepository.loadFileFromCloud(asset.id, progressHandler: progressHandler);
          if (entity.isLivePhoto) {
            livePhotoFile = await _storageRepository.loadMotionFileFromCloud(
              asset.id,
              progressHandler: progressHandler,
            );
          }
        } finally {
          await progressSubscription.cancel();
        }
      } else {
        // Get files locally
        file = await _storageRepository.getFileForAsset(asset.id);
        if (file == null) {
          _logger.warning("Failed to get file ${asset.id} - ${asset.name}");
          callbacks.onError?.call(asset.localId!, assetNotFoundOnDevice);
          return;
        }

        // For live photos, get the motion video file
        if (entity.isLivePhoto) {
          livePhotoFile = await _storageRepository.getMotionFileForAsset(asset);
          if (livePhotoFile == null) {
            _logger.warning("Failed to obtain motion part of the livePhoto - ${asset.name}");
            callbacks.onError?.call(asset.localId!, assetNotFoundOnDevice);
          }
        }
      }

      if (file == null) {
        _logger.warning("Failed to obtain file from iCloud for asset ${asset.id} - ${asset.name}");
        callbacks.onError?.call(asset.localId!, t.asset_not_found_on_icloud);
        return;
      }

      final fileName = await _assetMediaRepository.getOriginalFilename(asset.id) ?? asset.name;
      // Some apps (e.g. DJI/Fusion) return names without an extension; fall back to the asset name for those.
      final extension = p.extension(file.path).isNotEmpty ? p.extension(file.path) : p.extension(asset.name);
      final originalFileName = p.setExtension(fileName, extension);
      if (await _backupRepository.markIfUnsupported(asset.id, extension)) {
        _logger.info("Skipping ${asset.id}, the server does not accept $originalFileName");
        if (reportUnsupported) {
          callbacks.onError?.call(asset.localId!, t.unsupported_file_type(file: originalFileName, type: extension));
        }
        return;
      }

      final deviceId = Store.get(StoreKey.deviceId);

      final fields = {
        // deviceAssetId/deviceId required by server v2.7.5 and below (drop in v4.0 per #27818).
        'deviceAssetId': asset.localId!,
        'deviceId': deviceId,
        'fileCreatedAt': asset.createdAt.toUtc().toIso8601String(),
        'fileModifiedAt': asset.updatedAt.toUtc().toIso8601String(),
        'isFavorite': asset.isFavorite.toString(),
        'duration': (asset.durationMs ?? 0).toString(),
      };

      // Upload live photo video first if available
      String? livePhotoVideoId;
      if (entity.isLivePhoto && livePhotoFile != null) {
        final livePhotoTitle = p.setExtension(originalFileName, p.extension(livePhotoFile.path));

        final onProgress = callbacks.onProgress;
        final livePhotoResult = await _uploadRepository.uploadFile(
          file: livePhotoFile,
          originalFileName: livePhotoTitle,
          // Visibility hidden on upload to prevent the server from running regular jobs on the live photo asset
          fields: {...fields, 'visibility': AssetVisibility.hidden.toString()},
          cancelToken: cancelToken,
          onProgress: onProgress != null
              ? (bytes, totalBytes) => onProgress(asset.localId!, livePhotoTitle, bytes, totalBytes)
              : null,
          logContext: 'livePhotoVideo[${asset.localId}]',
        );

        if (livePhotoResult.isSuccess && livePhotoResult.remoteAssetId != null) {
          livePhotoVideoId = livePhotoResult.remoteAssetId;
        }
      }

      if (livePhotoVideoId != null) {
        fields['livePhotoVideoId'] = livePhotoVideoId;
      }

      // Add cloudId metadata only to the still image, not the motion video, becasue when the sync id happens, the motion video can get associated with the wrong still image.
      if (CurrentPlatform.isIOS && asset.cloudId != null) {
        fields['metadata'] = jsonEncode([
          RemoteAssetMetadataItem(
            key: RemoteAssetMetadataKey.mobileApp,
            value: RemoteAssetMobileAppMetadata(
              cloudId: asset.cloudId,
              createdAt: asset.createdAt.toIso8601String(),
              adjustmentTime: asset.adjustmentTime?.toIso8601String(),
              latitude: asset.latitude?.toString(),
              longitude: asset.longitude?.toString(),
            ),
          ),
        ]);
      }

      final onProgress = callbacks.onProgress;
      final result = await _uploadRepository.uploadFile(
        file: file,
        originalFileName: originalFileName,
        fields: fields,
        cancelToken: cancelToken,
        onProgress: onProgress != null
            ? (bytes, totalBytes) => onProgress(asset.localId!, originalFileName, bytes, totalBytes)
            : null,
        logContext: 'asset[${asset.localId}]',
      );

      if (result.isSuccess && result.remoteAssetId != null) {
        await _handleUploadSuccess(asset, result.remoteAssetId!, callbacks);
      } else if (result.isCancelled) {
        shouldAbortUpload = true;
      } else if (result.errorMessage != null) {
        _logger.severe(
          () =>
              "Error(${result.statusCode}) uploading ${asset.localId} | $originalFileName | Created on ${asset.createdAt}",
          result.error ?? result.errorMessage,
        );

        callbacks.onError?.call(asset.localId!, result.errorMessage!);

        if (result.errorMessage == "Quota has been exceeded!") {
          shouldAbortUpload = true;
        }
      }
    } catch (error, stackTrace) {
      _logger.severe(() => "Error backup asset: $error", stackTrace);
      callbacks.onError?.call(asset.localId!, error.toString());
    } finally {
      if (Platform.isIOS) {
        try {
          await file?.delete();
          await livePhotoFile?.delete();
        } catch (error, stackTrace) {
          _logger.severe(() => "ERROR deleting file: $error", stackTrace);
        }
      }
    }
  }

  Future<void> _handleUploadSuccess(LocalAsset asset, String remoteId, UploadCallbacks callbacks) async {
    callbacks.onSuccess?.call(asset.localId!, remoteId);
    try {
      await _assetService.stackEditedUpload(asset.localId!, remoteId, asset.checksum);
    } catch (error) {
      _logger.warning("Failed to stack the upload of ${asset.localId}: $error");
    }
  }

  /// Sends one file that is not an asset of this device, from [source]
  Future<UploadResult> _uploadSingleFile(
    UploadSource source, {
    required Completer<void>? cancelToken,
    void Function(int bytes, int totalBytes)? onProgress,
    required String logContext,
  }) async {
    try {
      final fields = {
        // deviceAssetId/deviceId required by server v2.7.5 and below (drop in v4.0 per #27818).
        'deviceAssetId': source.deviceAssetId,
        'deviceId': Store.get(StoreKey.deviceId),
        'fileCreatedAt': source.createdAt.toUtc().toIso8601String(),
        'fileModifiedAt': source.modifiedAt.toUtc().toIso8601String(),
        'isFavorite': source.isFavorite.toString(),
        'duration': '0',
        if (source.metadataJson != null) 'metadata': source.metadataJson!,
      };

      final sidecarXmp = source.sidecarXmp;
      return await _uploadRepository.uploadStream(
        openRead: source.openRead,
        length: source.length,
        filename: source.filename,
        fields: fields,
        headers: source.headers,
        sidecar: sidecarXmp == null ? null : (filename: gpanoSidecarName(source.filename), xmp: sidecarXmp),
        cancelToken: cancelToken,
        onProgress: onProgress,
        logContext: logContext,
      );
    } catch (e) {
      return UploadResult(isSuccess: false, isCancelled: false, errorMessage: e.toString(), error: e);
    }
  }

  bool _shouldRequireWiFi(LocalAsset asset) {
    final backup = SettingsRepository.instance.appConfig.backup;
    if (asset.isVideo && backup.useCellularForVideos) {
      return false;
    }
    if (!asset.isVideo && backup.useCellularForPhotos) {
      return false;
    }
    return true;
  }
}
