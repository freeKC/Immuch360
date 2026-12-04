// Immuch360 Desktop: a DNG of a network share, through the media bridge. A LinearRaw DNG (the PureShot DNG of an
// Insta360 X3, see linear_dng.dart) is read by HTTP ranges, never whole, and decoded at the size of the view; its JPEG
// preview serves a thumbnail when it carries one large enough. Any other DNG (sensor data) takes the path of the other
// photos of a share: the whole file, decoded by the engine and the decoders of the system (GuardedNetworkImage).

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:immich_mobile/domain/services/linear_dng.dart';
import 'package:immich_mobile/domain/services/tiff_photos.dart' show UndecodablePhotos;
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/infrastructure/loaders/image_request.dart' show codecOfTiffPixels;
import 'package:immich_mobile/presentation/widgets/images/guarded_image.dart' show decodeEncodedBytes;
import 'package:immich_mobile/presentation/widgets/network/network_tiff_image.dart' show undecodableShareKey;

/// The DNG of a share at [url], at most [maxSide] pixels on its long side; [fallback] for a DNG that is not LinearRaw
class NetworkLinearDngImage extends ImageProvider<NetworkLinearDngImage> {
  const NetworkLinearDngImage(
    this.url, {
    required this.maxSide,
    required this.fallback,
    this.preferPreview = false,
    this.inTurn,
  });

  final Uri url;
  final int maxSide;

  /// What shows a DNG this reader does not take: the provider of any other photo of a share
  final ImageProvider fallback;

  /// A thumbnail: the JPEG preview of the DNG when it is at least [maxSide] / 2 on its long side and the DNG upright
  final bool preferPreview;

  /// Runs the reading of the DNG in one of the turns of its caller (the few tiles of a share loaded at once), the
  /// fallback outside it (it takes its own); at once when null
  final Future<T> Function<T>(Future<T> Function() work)? inTurn;

  static HttpClient? _client;

  /// The DNGs of shares whose JPEG preview the engine did not decode in this session: their tiles come from the reader
  /// at once, the preview never downloaded again
  static final _previewsNotDecoded = <Uri>{};

  /// Whether [url] names a DNG this provider is for: on the computers, whose shares this reader serves
  static bool handles(Uri url, {bool? desktop}) =>
      (desktop ?? CurrentPlatform.isDesktop) && isDngName(url.pathSegments.lastOrNull ?? '');

  @override
  Future<NetworkLinearDngImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(NetworkLinearDngImage key, ImageDecoderCallback decode) => loadAs(key);

  /// The picture of this DNG for the image cache's entry [cacheKey] (this provider, or the provider of a tile that
  /// hands its loading over): an error lets the entry go, so that the next time it is shown asks the share again,
  /// unless the file was remembered as one that does not decode
  ImageStreamCompleter loadAs(Object cacheKey) => _DngCompleter(this, cacheKey, debugLabel: url.path);

  /// The head of the DNG, null when it is no LinearRaw DNG this reader takes; the errors of the share (a connection
  /// dropped, a bridge stopped, an error status) come as they are
  Future<DngHead?> _head() async {
    try {
      final head = await readDngHeadOfUrl(_client ??= HttpClient()..autoUncompress = false, url);
      return head != null && head.refusal == null ? head : null;
    } on LinearDngException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is NetworkLinearDngImage &&
      other.url == url &&
      other.maxSide == maxSide &&
      other.preferPreview == preferPreview &&
      other.fallback == fallback &&
      other.inTurn == inTurn;

  @override
  int get hashCode => Object.hash(url, maxSide, preferPreview, fallback, inTurn);

  @override
  String toString() => 'NetworkLinearDngImage(${url.path}, maxSide: $maxSide)';
}

/// The picture of a [NetworkLinearDngImage]: from the reader, or from its fallback
class _DngCompleter extends ImageStreamCompleter {
  _DngCompleter(this._key, this._cacheKey, {String? debugLabel}) {
    this.debugLabel = debugLabel;
    unawaited(_load());
  }

  final NetworkLinearDngImage _key;
  final Object _cacheKey;
  ImageStream? _fallbackStream;
  ImageStreamListener? _fallbackListener;

  Future<void> _load() async {
    final failureKey = undecodableShareKey(_key.url);
    final failure = UndecodablePhotos.instance.failureOf(failureKey);
    if (failure != null) {
      reportError(exception: failure, silent: true);
      return;
    }
    try {
      final codec = await (_key.inTurn ?? _now)(() async {
        final head = await _key._head();
        if (head == null) {
          return null;
        }
        final preview = head.previews.firstOrNull;
        final notDecoded = NetworkLinearDngImage._previewsNotDecoded;
        // The preview is stored as the image: the Orientation of the DNG turns both, the reader only does it
        if (_key.preferPreview &&
            preview != null &&
            head.orientation == 1 &&
            math.max(preview.width, preview.height) * 2 >= _key.maxSide &&
            !notDecoded.contains(_key.url)) {
          final bytes = await readDngPreviewOfUrl(NetworkLinearDngImage._client!, _key.url, preview);
          try {
            return await decodeEncodedBytes(
              bytes,
              maxWidth: _key.maxSide,
              maxHeight: _key.maxSide,
              source: 'shareDngPreview',
              name: _key.url.pathSegments.lastOrNull,
            );
          } catch (_) {
            // A preview the engine does not decode: the reader makes the tile, as in the library, and the preview is
            // not downloaded again in this session
            if (notDecoded.length >= 2000) {
              notDecoded.clear();
            }
            notDecoded.add(_key.url);
          }
        }
        final side = linearDngSide(head.facts, width: _key.maxSide, height: _key.maxSide);
        final long = math.max(head.uprightWidth, head.uprightHeight);
        // The long side at most maxSide, as the other photos of a share
        final pixels = await decodeLinearDngUrl(_key.url, maxSide: math.min(side, math.min(long, _key.maxSide)));
        return codecOfTiffPixels(pixels);
      });
      if (codec == null) {
        _useFallback();
        return;
      }
      try {
        final frame = await codec.getNextFrame();
        _set(ImageInfo(image: frame.image, debugLabel: debugLabel));
      } finally {
        codec.dispose();
      }
    } on LinearDngException catch (error, stack) {
      UndecodablePhotos.instance.remember(failureKey, error);
      _fail(error, stack, 'decoding a LinearRaw DNG of a share');
    } catch (error, stack) {
      // The share unreachable (a connection dropped, the bridge stopped or answering an error): the error state, tried
      // again the next time
      _fail(error, stack, 'reading a DNG of a share');
    }
  }

  /// The error state, the entry of the image cache let go as the other photos of a share do: the next time asks the
  /// share again, or finds the file remembered as one that does not decode
  void _fail(Object error, StackTrace? stack, [String? context]) {
    scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(_cacheKey));
    reportError(exception: error, stack: stack, context: context == null ? null : ErrorDescription(context));
  }

  static Future<T> _now<T>(Future<T> Function() work) => work();

  /// [image] shown, or let go when nobody wants it any more (the completer disposed meanwhile)
  void _set(ImageInfo image) {
    try {
      setImage(image);
    } on StateError {
      image.dispose();
    }
  }

  void _useFallback() {
    final stream = _key.fallback.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (image, _) => _set(image),
      onChunk: reportImageChunkEvent,
      onError: (error, stack) => _fail(error, stack),
    );
    _fallbackStream = stream;
    _fallbackListener = listener;
    stream.addListener(listener);
  }

  @override
  void onDisposed() {
    final listener = _fallbackListener;
    if (listener != null) {
      _fallbackStream?.removeListener(listener);
    }
    super.onDisposed();
  }
}
