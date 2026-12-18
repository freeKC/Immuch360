import 'dart:async';
import 'dart:ui' as ui;

import 'package:async/async.dart';
import 'package:flutter/widgets.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/splat/splat_photo_xmp.dart';
import 'package:immich_mobile/domain/services/tiff_photos.dart';
import 'package:immich_mobile/infrastructure/loaders/image_request.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/presentation/widgets/images/file_tiff_image.dart';
import 'package:immich_mobile/presentation/widgets/images/guarded_image.dart';
import 'package:immich_mobile/presentation/widgets/images/local_image_provider.dart';
import 'package:immich_mobile/presentation/widgets/images/remote_image_provider.dart';
import 'package:immich_mobile/presentation/widgets/timeline/constants.dart';
import 'package:logging/logging.dart';
import 'package:openapi/api.dart';

const kLargeDecodedImageBytes = 100 * 1024 * 1024;

// The provider is also the cache key and can be resolved more than once.
// Keep mutable state per load so cancelling one cannot affect the next load.
class ImageLoader {
  static final _log = Logger('ImageLoader');
  static final _latest = <ImageProvider, ImageLoader>{};

  final ImageProvider key;
  bool isCancelled = false;
  bool isFinished = false;
  bool isTooLarge = false;
  ImageRequest? request;
  CancelableOperation<ImageInfo?>? cachedOperation;

  ImageLoader(this.key) {
    _latest[key] = this;
  }

  ImageInfo? getInitialImage(ImageProvider provider) {
    final completer = CancelableCompleter<ImageInfo?>();
    final cachedStream = provider.resolve(ImageConfiguration.empty);
    ImageInfo? cachedImage;
    final listener = ImageStreamListener((image, synchronousCall) {
      if (synchronousCall) {
        cachedImage = image;
      }

      if (!completer.isCompleted) {
        completer.complete(image);
      }
    }, onError: completer.completeError);

    cachedStream.addListener(listener);
    if (cachedImage != null) {
      cachedStream.removeListener(listener);
      return cachedImage;
    }

    unawaited(
      completer.operation.valueOrCancellation().whenComplete(() {
        cachedStream.removeListener(listener);
      }),
    );
    cachedOperation = completer.operation;
    return null;
  }

  /// Loads [request] and yields its image. [onDecodeFailure] is told when its bytes came and did not decode (see
  /// [ImageDecodeException]): the image shown before it, a preview, then stays the last one, without an error.
  Stream<ImageInfo> loadRequest(
    ImageRequest request,
    ImageDecoderCallback decode, {
    required bool isFinal,
    void Function(Exception error)? onDecodeFailure,
  }) async* {
    if (isCancelled) {
      this.request = null;
      return;
    }

    try {
      final image = await request.load(decode);
      if (isCancelled || image == null) {
        image?.dispose();
        return;
      }
      isFinished = isFinal;
      isTooLarge = isFinal && image.sizeBytes > kLargeDecodedImageBytes;
      yield image;
    } catch (e, stack) {
      if (isCancelled) {
        return;
      }
      if (onDecodeFailure != null && e is Exception && (e is ImageDecodeException || e is TiffDecodeException)) {
        _log.warning('Image not decoded on this device, the previous one stays', e);
        isFinished = isFinished || isFinal;
        onDecodeFailure(e);
        return;
      }
      if (isFinal) {
        isFinished = true;
        PaintingBinding.instance.imageCache.evict(key);
        rethrow;
      }
      _log.warning('Non-fatal image load error', e, stack);
    } finally {
      this.request = null;
    }
  }

  Future<ui.Codec?> loadCodecRequest(ImageRequest request, {required bool isFinal}) async {
    if (isCancelled) {
      this.request = null;
      return null;
    }

    try {
      final codec = await request.loadCodec();
      if (isCancelled || codec == null) {
        codec?.dispose();
        return null;
      }
      isFinished = isFinal;
      return codec;
    } catch (e) {
      if (isCancelled) {
        return null;
      }
      if (isFinal) {
        isFinished = true;
        PaintingBinding.instance.imageCache.evict(key);
        rethrow;
      }
      return null;
    } finally {
      this.request = null;
    }
  }

  Stream<ImageInfo> loadProvider(ImageProvider provider) async* {
    final image = getInitialImage(provider);
    if (image != null) {
      yield image;
    }
    yield* initialImageStream();
  }

  Stream<ImageInfo> initialImageStream() async* {
    final cachedOperation = this.cachedOperation;
    if (isCancelled || cachedOperation == null) {
      return;
    }

    try {
      final cachedImage = await cachedOperation.valueOrCancellation();
      if (isCancelled || cachedImage == null) {
        return;
      }
      yield cachedImage;
    } catch (e, stack) {
      if (isCancelled) {
        return;
      }
      _log.severe('Error loading initial image', e, stack);
    } finally {
      this.cachedOperation = null;
    }
  }

  void cancel() {
    isCancelled = true;
    final hasActiveWork = !isFinished;

    final request = this.request;
    if (request != null) {
      this.request = null;
      request.cancel();
    }

    final operation = cachedOperation;
    if (operation != null) {
      cachedOperation = null;
      unawaited(operation.cancel());
    }

    if (_latest[key] != this) {
      return;
    }
    _latest.remove(key);

    if (hasActiveWork || isTooLarge) {
      PaintingBinding.instance.imageCache.evict(key);
    }
  }
}

ImageProvider getFullImageProvider(
  BaseAsset asset, {
  Size size = const Size(1080, 1920),
  bool edited = true,
  String? localFilePath,
  Size? remoteThumbnailSize,
  // Immuch360 Desktop: the original once the photo is zoomed in past its preview, "Load original image" off (see
  // RemoteFullImageProvider.zoomOriginal); never for an animated picture, a TIFF decoded in Dart or a splat photo
  bool zoomOriginal = false,
  // Only the preview, never the original: the big neighbours of the viewer (AssetPreloader)
  bool previewOnly = false,
}) {
  final zoom =
      zoomOriginal &&
      asset.isImage &&
      !asset.isAnimatedImage &&
      !SettingsRepository.instance.appConfig.image.loadOriginal;
  // Create new provider and cache it
  final ImageProvider provider;
  if (localFilePath != null) {
    // A TIFF opened with "Open with" on a device without TIFF decoder: decoded in Dart (see photoDecodePath). Any other
    // file by the engine for its own formats, and on Android by the native decoder for the others (a HEIF, an AVIF, a
    // raw file), at most the largest texture: never by the fallback decoder of the engine (see GuardedFileImage)
    provider = photoDecodePath(localFilePath, fromServer: false) == PhotoDecodePath.dartTiff
        ? FileTiffImage(localFilePath)
        : GuardedFileImage(localFilePath, source: 'openWith', undecodableKey: 'open:$localFilePath');
  } else if (_showsFromDevice(asset)) {
    final id = asset is LocalAsset ? asset.id : (asset as RemoteAsset).localId!;
    provider = LocalFullImageProvider(
      id: id,
      size: size,
      assetType: asset.type,
      isAnimated: asset.isAnimatedImage,
      width: asset.width,
      height: asset.height,
      checksum: asset.checksum,
      decodeInDart: photoDecodePathOfAsset(asset) == PhotoDecodePath.dartTiff,
      zoomOriginal: zoom && photoDecodePathOfAsset(asset) != PhotoDecodePath.dartTiff,
      // A TIFF decoded in Dart is read once from its file, at the size the setting asks
      previewOnly: previewOnly && photoDecodePathOfAsset(asset) != PhotoDecodePath.dartTiff,
    );
  } else {
    final String assetId;
    final String thumbhash;
    if (asset is LocalAsset && asset.hasRemote) {
      assetId = asset.remoteId!;
      thumbhash = "";
    } else if (asset is RemoteAsset) {
      assetId = asset.id;
      thumbhash = asset.thumbHash ?? "";
    } else {
      throw ArgumentError("Unsupported asset type: ${asset.runtimeType}");
    }
    provider = RemoteFullImageProvider(
      assetId: assetId,
      thumbhash: thumbhash,
      assetType: asset.type,
      isAnimated: asset.isAnimatedImage,
      edited: edited,
      thumbnailSize: remoteThumbnailSize,
      serverJpegForOriginal: photoDecodePathOfAsset(asset) == PhotoDecodePath.serverPreview,
      // A photo named like a splat photo: its file is mostly the scene, the preview shows the same picture
      previewOnly: previewOnly || isSplatPhotoCandidate(asset.name),
      preload: previewOnly,
      zoomOriginal: zoom && !isSplatPhotoCandidate(asset.name),
    );
  }

  return provider;
}

/// How the viewers decode the photo [asset] (see photoDecodePath): from the server when they show its server side,
/// as [getFullImageProvider] chooses; a video, a photo this device decodes, keep the platform's decoders
PhotoDecodePath photoDecodePathOfAsset(BaseAsset asset) => asset.isImage
    ? photoDecodePath(asset.name, fromServer: !_showsFromDevice(asset) && asset.hasRemote)
    : PhotoDecodePath.platform;

/// Whether the viewers and the tiles show [asset] from its file on the device ([_shouldUseLocalAsset]), but for a TIFF
/// the server has too on a device without TIFF decoder: the JPEG the server made of it shows then, rather than its file
/// decoded on the device
bool _showsFromDevice(BaseAsset asset) =>
    _shouldUseLocalAsset(asset) &&
    !(asset.isImage &&
        asset.hasRemote &&
        photoDecodePath(asset.name, fromServer: true) == PhotoDecodePath.serverPreview);

/// Immuch360 Desktop: what else keys the thumbnail of a file of the device for the callers that give no variant of
/// their own (the image of the viewer while a video opens, the overview of the timeline, the covers of the local
/// albums), as the tiles give theirs; set by the window for the AV2 videos (av2ThumbnailVariantsProvider,
/// lib/desktop/video/av2_badge.dart), null on the phones
Object? Function(BaseAsset asset)? localThumbnailVariantOf;

ImageProvider? getThumbnailImageProvider(
  BaseAsset asset, {
  Size size = kThumbnailResolution,

  /// Physical size to decode for remote thumbnails, or null for the source size.
  Size? remoteSize,

  /// The picture of the server for a remote asset: its thumbnail, or its preview for the larger tiles of a TV.
  AssetMediaSize remoteType = AssetMediaSize.thumbnail,
  bool edited = true,

  /// What else keys the thumbnail of the file of the device (LocalThumbProvider.variant), else [localThumbnailVariantOf]
  Object? localVariant,
}) {
  if (_showsFromDevice(asset)) {
    final id = asset is LocalAsset ? asset.id : (asset as RemoteAsset).localId!;
    return LocalThumbProvider(
      id: id,
      size: size,
      assetType: asset.type,
      checksum: asset.checksum,
      // Linux's folder library makes the tiles of its TIFFs itself (tiffTilesDecodedByProviders)
      decodeInDart: tiffTilesDecodedByProviders && photoDecodePathOfAsset(asset) == PhotoDecodePath.dartTiff,
      variant: localVariant ?? localThumbnailVariantOf?.call(asset),
    );
  }

  final assetId = asset is RemoteAsset ? asset.id : (asset as LocalAsset).remoteId;
  final thumbhash = asset is RemoteAsset ? asset.thumbHash ?? "" : "";
  return assetId != null
      ? RemoteImageProvider.thumbnail(
          assetId: assetId,
          thumbhash: thumbhash,
          edited: edited,
          decodeSize: remoteSize,
          type: remoteType,
        )
      : null;
}

bool _shouldUseLocalAsset(BaseAsset asset) =>
    asset.hasLocal &&
    (!asset.hasRemote || !SettingsRepository.instance.appConfig.image.preferRemote) &&
    !asset.isEdited;
