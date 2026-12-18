import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/services/tiff_photos.dart';
import 'package:immich_mobile/infrastructure/loaders/image_request.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/presentation/widgets/images/animated_image_stream_completer.dart';
import 'package:immich_mobile/presentation/widgets/images/image_provider.dart';
import 'package:immich_mobile/presentation/widgets/images/one_frame_multi_image_stream_completer.dart';
import 'package:immich_mobile/utils/image_url_builder.dart';
import 'package:openapi/api.dart';

class RemoteImageProvider extends ImageProvider<RemoteImageProvider> {
  final String url;
  final bool edited;

  /// Physical size to decode, or null for the source size.
  final Size? decodeSize;

  const RemoteImageProvider({required this.url, this.edited = true, this.decodeSize});

  /// The picture the server made for [assetId]: its small thumbnail, or the [type] asked (the larger preview for the
  /// tiles of a TV)
  RemoteImageProvider.thumbnail({
    required String assetId,
    required String thumbhash,
    this.edited = true,
    this.decodeSize,
    AssetMediaSize type = AssetMediaSize.thumbnail,
  }) : url = getThumbnailUrlForRemoteId(assetId, type: type, thumbhash: thumbhash, edited: edited);

  @override
  Future<RemoteImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture(this);
  }

  @override
  ImageStreamCompleter loadImage(RemoteImageProvider key, ImageDecoderCallback decode) {
    final loader = ImageLoader(key);
    return OneFramePlaceholderImageStreamCompleter(
      _codec(loader, key, decode),
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<String>('URL', key.url),
      ],
      onLastListenerRemoved: loader.cancel,
    );
  }

  Stream<ImageInfo> _codec(ImageLoader loader, RemoteImageProvider key, ImageDecoderCallback decode) {
    final request = loader.request = RemoteImageRequest(uri: key.url, decodeSize: key.decodeSize);
    return loader.loadRequest(request, decode, isFinal: true);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is RemoteImageProvider) {
      return url == other.url && edited == other.edited && decodeSize == other.decodeSize;
    }
    return false;
  }

  @override
  int get hashCode => url.hashCode ^ edited.hashCode ^ decodeSize.hashCode;
}

class RemoteFullImageProvider extends ImageProvider<RemoteFullImageProvider> {
  final String assetId;
  final String thumbhash;
  final AssetType assetType;
  final bool isAnimated;
  final bool edited;

  /// Physical size of the thumbnail shown before the preview.
  final Size? thumbnailSize;

  /// Whether this device does not decode the original (a TIFF on Android, see photoDecodePath): with "load original",
  /// the largest JPEG the server makes of it replaces the preview instead (its full size conversion, or the preview
  /// itself while that conversion is off), as browsers show a HEIF or a raw file
  final bool serverJpegForOriginal;

  /// The preview of the server only, never the original, even with "Load original image": a splat photo, whose file
  /// is mostly its scene (plan of 3 November 2026, section 4), and a big neighbour the viewer preloads (see [preload])
  final bool previewOnly;

  /// The preview of a big neighbour the viewer loads ahead (AssetPreloader, upstream pull request 33481), with
  /// [previewOnly]: no thumbnail first, as nothing shows it, and its own bucket of the image cache (CustomImageCache).
  /// The photo the viewer shows then takes that preview from the cache. A splat photo on screen is previewOnly without
  /// preload: its thumbnail shows while its preview comes, as for any photo
  final bool preload;

  /// Immuch360 Desktop: the original after all, the picture zoomed in past the preview (desktop_photo_zoom.dart) while
  /// "Load original image" is off. The picture on screen stays while it comes, and stays if it does not come.
  final bool zoomOriginal;

  const RemoteFullImageProvider({
    required this.assetId,
    required this.thumbhash,
    required this.assetType,
    required this.isAnimated,
    this.edited = true,
    this.thumbnailSize,
    this.serverJpegForOriginal = false,
    this.previewOnly = false,
    this.preload = false,
    this.zoomOriginal = false,
  }) : assert(!preload || previewOnly, 'a preload loads the preview only');

  /// The key of the original of [assetId] among the photos that did not decode in the session (see UndecodablePhotos)
  static String undecodableKey(String assetId, {required bool edited}) => 'remote:$assetId:$edited';

  @override
  Future<RemoteFullImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture(this);
  }

  @override
  ImageStreamCompleter loadImage(RemoteFullImageProvider key, ImageDecoderCallback decode) {
    final loader = ImageLoader(key);
    if (key.isAnimated) {
      return AnimatedImageStreamCompleter(
        stream: _animatedCodec(loader, key, decode),
        scale: 1.0,
        initialImage: loader.getInitialImage(
          RemoteImageProvider.thumbnail(assetId: key.assetId, thumbhash: key.thumbhash, decodeSize: key.thumbnailSize),
        ),
        informationCollector: () => <DiagnosticsNode>[
          DiagnosticsProperty<ImageProvider>('Image provider', this),
          DiagnosticsProperty<String>('Asset Id', key.assetId),
          DiagnosticsProperty<bool>('isAnimated', key.isAnimated),
        ],
        onLastListenerRemoved: loader.cancel,
      );
    }

    if (key.zoomOriginal) {
      return OneFramePlaceholderImageStreamCompleter(
        _zoomCodec(loader, key, decode),
        // What showed before, the preview, from the cache
        initialImage: loader.getInitialImage(key._shown),
        informationCollector: () => <DiagnosticsNode>[
          DiagnosticsProperty<ImageProvider>('Image provider', this),
          DiagnosticsProperty<String>('Asset Id', key.assetId),
        ],
        onLastListenerRemoved: loader.cancel,
      );
    }

    return OneFramePlaceholderImageStreamCompleter(
      _codec(loader, key, decode),
      initialImage: key.preload
          ? null
          : loader.getInitialImage(
              RemoteImageProvider.thumbnail(
                assetId: key.assetId,
                thumbhash: key.thumbhash,
                edited: key.edited,
                decodeSize: key.thumbnailSize,
              ),
            ),
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<String>('Asset Id', key.assetId),
        DiagnosticsProperty<bool>('isAnimated', key.isAnimated),
      ],
      onLastListenerRemoved: loader.cancel,
    );
  }

  Stream<ImageInfo> _codec(ImageLoader loader, RemoteFullImageProvider key, ImageDecoderCallback decode) async* {
    yield* loader.initialImageStream();

    if (loader.isCancelled) {
      return;
    }

    // An original that did not decode in this session is not read again: the preview is the last image then
    final undecodable = undecodableKey(key.assetId, edited: key.edited);
    final loadOriginal =
        assetType == AssetType.image &&
        !key.previewOnly &&
        SettingsRepository.instance.appConfig.image.loadOriginal &&
        UndecodablePhotos.instance.failureOf(undecodable) == null;
    // The preview a preload of a big neighbour left in the cache (AssetPreloader), or the preview read now
    final preloadKey = RemoteFullImageProvider(
      assetId: key.assetId,
      thumbhash: key.thumbhash,
      assetType: key.assetType,
      isAnimated: key.isAnimated,
      edited: key.edited,
      serverJpegForOriginal: key.serverJpegForOriginal,
      previewOnly: true,
      preload: true,
    );
    final previews = !key.preload && PaintingBinding.instance.imageCache.statusForKey(preloadKey).tracked
        ? loader.loadProvider(preloadKey)
        : loader.loadRequest(loader.request = _previewRequest(key), decode, isFinal: !loadOriginal);
    var previewShown = false;
    await for (final preview in previews) {
      previewShown = true;
      yield preview;
    }

    if (!loadOriginal || key.previewOnly) {
      return;
    }

    if (loader.isCancelled) {
      return;
    }

    // An original this device does not decode (see serverJpegForOriginal): the full size JPEG of the server instead
    final originalRequest = loader.request = key.serverJpegForOriginal
        ? RemoteImageRequest(
            uri: getThumbnailUrlForRemoteId(
              key.assetId,
              type: AssetMediaSize.fullsize,
              thumbhash: key.thumbhash,
              edited: key.edited,
            ),
          )
        : _originalRequest(key);
    // Over a preview, an original that does not decode leaves the preview on screen, and is not tried again
    yield* loader.loadRequest(
      originalRequest,
      decode,
      isFinal: true,
      onDecodeFailure: previewShown ? (error) => UndecodablePhotos.instance.remember(undecodable, error) : null,
    );
  }

  /// The provider of the same picture without [zoomOriginal]: the one the viewer showed until the zoom
  RemoteFullImageProvider get _shown => RemoteFullImageProvider(
    assetId: assetId,
    thumbhash: thumbhash,
    assetType: assetType,
    isAnimated: isAnimated,
    edited: edited,
    thumbnailSize: thumbnailSize,
    serverJpegForOriginal: serverJpegForOriginal,
    previewOnly: previewOnly,
    preload: preload,
  );

  /// The picture shown, then the original (or the full size JPEG of the server, see [serverJpegForOriginal]); not
  /// final, so that a failure leaves the picture shown on screen rather than an error
  Stream<ImageInfo> _zoomCodec(ImageLoader loader, RemoteFullImageProvider key, ImageDecoderCallback decode) async* {
    yield* loader.initialImageStream();
    final undecodable = undecodableKey(key.assetId, edited: key.edited);
    if (loader.isCancelled || UndecodablePhotos.instance.failureOf(undecodable) != null) {
      return;
    }
    final originalRequest = loader.request = key.serverJpegForOriginal
        ? RemoteImageRequest(
            uri: getThumbnailUrlForRemoteId(
              key.assetId,
              type: AssetMediaSize.fullsize,
              thumbhash: key.thumbhash,
              edited: key.edited,
            ),
          )
        : _originalRequest(key);
    yield* loader.loadRequest(
      originalRequest,
      decode,
      isFinal: false,
      onDecodeFailure: (error) => UndecodablePhotos.instance.remember(undecodable, error),
    );
  }

  Stream<Object> _animatedCodec(ImageLoader loader, RemoteFullImageProvider key, ImageDecoderCallback decode) async* {
    yield* loader.initialImageStream();

    if (loader.isCancelled) {
      return;
    }

    final previewRequest = loader.request = _previewRequest(key);
    yield* loader.loadRequest(previewRequest, decode, isFinal: false);

    if (loader.isCancelled) {
      return;
    }

    // always try original for animated, since previews don't support animation
    final originalRequest = loader.request = _originalRequest(key);
    final codec = await loader.loadCodecRequest(originalRequest, isFinal: true);
    if (codec == null) {
      if (loader.isCancelled) {
        return;
      }
      throw StateError('Failed to load animated codec for asset ${key.assetId}');
    }
    yield codec;
  }

  RemoteImageRequest _previewRequest(RemoteFullImageProvider key) => RemoteImageRequest(
    uri: getThumbnailUrlForRemoteId(
      key.assetId,
      type: AssetMediaSize.preview,
      thumbhash: key.thumbhash,
      edited: key.edited,
    ),
  );

  RemoteImageRequest _originalRequest(RemoteFullImageProvider key) =>
      RemoteImageRequest(uri: getOriginalUrlForRemoteId(key.assetId, edited: key.edited));

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is RemoteFullImageProvider) {
      return assetId == other.assetId &&
          thumbhash == other.thumbhash &&
          isAnimated == other.isAnimated &&
          edited == other.edited &&
          serverJpegForOriginal == other.serverJpegForOriginal &&
          previewOnly == other.previewOnly &&
          preload == other.preload &&
          zoomOriginal == other.zoomOriginal;
    }

    return false;
  }

  @override
  int get hashCode =>
      assetId.hashCode ^
      thumbhash.hashCode ^
      isAnimated.hashCode ^
      edited.hashCode ^
      serverJpegForOriginal.hashCode ^
      previewOnly.hashCode ^
      Object.hash(zoomOriginal, 'zoom') ^
      Object.hash(preload, 'preload');
}
