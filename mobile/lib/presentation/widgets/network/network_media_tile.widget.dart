// The tiles of the network share browser: a photo with its thumbnail (or the one its server made), a video with a
// frame of it, its name written over the picture on a scrim once the picture shows (on the placeholder before), a 360°
// badge on the files that declare a 360° projection, a 3D badge on the 3D photos and videos, a "3D scene" badge on the
// photos that carry a 3D scene and a "360° AI" badge on the panoramas generated beyond the edges of a photo, a badge on
// the files sent to the server before, the selection mark and the progress of an upload, and the folder rows. On a
// computer, an AV2 file (.ivf, .obu whose head says so) gets the "AV2" badge of the 3D splat tiles, on a neutral tile
// until the AV2 decoder is installed, then on a frame that the grabber takes through it.

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/desktop/platform/desktop_apis.dart';
import 'package:immich_mobile/desktop/video/av2_badge.dart';
import 'package:immich_mobile/desktop/video/av2_decoder.dart';
import 'package:immich_mobile/desktop/video/av2_decoding.dart';
import 'package:immich_mobile/desktop/video/av2_playback.dart';
import 'package:immich_mobile/domain/models/flat_stereo.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/models/watch_key.dart';
import 'package:immich_mobile/domain/services/network_file_system.dart';
import 'package:immich_mobile/domain/services/network_media.service.dart';
import 'package:immich_mobile/domain/services/network_video_thumbnail.service.dart';
import 'package:immich_mobile/domain/services/tiff_photos.dart';
import 'package:immich_mobile/domain/services/upload_record_store.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/loaders/image_request.dart';
import 'package:immich_mobile/infrastructure/network/video_thumbnail_disk_cache.dart';
import 'package:immich_mobile/presentation/widgets/images/guarded_image.dart';
import 'package:immich_mobile/presentation/widgets/images/picture_label.widget.dart';
import 'package:immich_mobile/presentation/widgets/images/tiff_image_completer.dart';
import 'package:immich_mobile/presentation/widgets/network/film_download.widget.dart';
import 'package:immich_mobile/presentation/widgets/network/network_linear_dng_image.dart';
import 'package:immich_mobile/presentation/widgets/network/network_server_thumbnail_image.dart';
import 'package:immich_mobile/presentation/widgets/network/network_tiff_image.dart';
import 'package:immich_mobile/presentation/widgets/network/network_upload.widget.dart';
import 'package:immich_mobile/presentation/widgets/tv/remote_focusable.widget.dart';
import 'package:immich_mobile/presentation/widgets/watch_progress/watch_progress_overlay.widget.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/network/film_downloads.provider.dart';
import 'package:immich_mobile/providers/network/network_connections.provider.dart';
import 'package:immich_mobile/providers/network/network_sources.provider.dart';
import 'package:immich_mobile/providers/network/network_upload.provider.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Width the photo thumbnails of the browser are decoded at
const networkThumbnailWidth = 400;

/// Photos larger than this many bytes get no thumbnail: the media bridge streams the whole file for one
const networkThumbnailMaxFileSize = 30 * 1024 * 1024;

/// The thumbnail of a photo of a share at [url] on the media bridge, see [NetworkThumbnailImage]. Tests replace it.
final networkThumbnailImageProvider = Provider<ImageProvider Function(Uri url)>((_) => NetworkThumbnailImage.new);

/// The thumbnail of a photo of a share: the whole file through the media bridge at [url], decoded at most [width]
/// pixels wide, like a ResizeImage of a NetworkImage. A few photos load at a time, so that a folder of large
/// panoramas does not hold many whole files in memory at once.
class NetworkThumbnailImage extends ImageProvider<NetworkThumbnailImage> {
  const NetworkThumbnailImage(this.url, {this.width = networkThumbnailWidth}) : _plain = false;

  /// The whole file decoded as any photo, whatever its name: what a DNG that is not LinearRaw falls back on
  const NetworkThumbnailImage._plain(this.url, {required this.width}) : _plain = true;

  final Uri url;
  final int width;
  final bool _plain;

  /// Most photos loaded and decoded at once
  static const maxConcurrent = 3;

  static int _loading = 0;
  static final _waiting = Queue<Completer<void>>();
  static final _idle = <Completer<void>>[];
  static HttpClient? _client;

  /// Completes once no photo thumbnail is loading nor waiting to, counting those asked for by the frame under way:
  /// the video thumbnails come after the photos on screen
  static Future<void> whenIdle() async {
    // The tiles built in the same frame resolve their photos before this goes on
    await Future<void>.delayed(Duration.zero);
    while (_loading > 0) {
      final idle = Completer<void>();
      _idle.add(idle);
      await idle.future;
    }
  }

  @override
  Future<NetworkThumbnailImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(NetworkThumbnailImage key, ImageDecoderCallback decode) {
    // Immuch360 Desktop: a DNG by ranges, its JPEG preview or its LinearRaw image (see NetworkLinearDngImage); any other
    // DNG as before
    if (!_plain && NetworkLinearDngImage.handles(url)) {
      final dng = NetworkLinearDngImage(
        url,
        maxSide: width * 2,
        preferPreview: true,
        fallback: NetworkThumbnailImage._plain(url, width: width),
        // Read in the turns of the other photos: a few at a time
        inTurn: _inTurn,
      );
      // Known to the image cache as this tile: its errors let that entry go
      return dng.loadAs(key);
    }
    // A TIFF on a device without TIFF decoder: decoded in Dart (see photoDecodePath), in the turns of that decoder,
    // after the photo on screen, and given up once the tile is gone
    if (isDartTiffUrl(url)) {
      return TiffImageStreamCompleter.load(key, (cancel) => _loadTiff(key, cancel), debugLabel: url.path);
    }
    return MultiFrameImageStreamCompleter(codec: _load(key, decode), scale: 1, debugLabel: url.path);
  }

  Future<ui.Codec> _loadTiff(NetworkThumbnailImage key, TiffCancel cancel) async {
    try {
      // Twice the width on the long side: a photo of any shape still covers its tile
      return await loadDartTiff(
        url,
        maxSide: width * 2,
        client: _client ??= HttpClient()..autoUncompress = false,
        work: TiffWork.tile,
        cancel: cancel,
      );
    } catch (_) {
      // Loaded again the next time it is shown, unless it did not decode (see loadDartTiff)
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  Future<ui.Codec> _load(NetworkThumbnailImage key, ImageDecoderCallback decode) async {
    // A photo whose file did not decode in this session, here or in its page, is not read again
    final failure = UndecodablePhotos.instance.failureOf(undecodableShareKey(url));
    if (failure != null) {
      throw failure;
    }
    await _takeTurn();
    try {
      final client = _client ??= HttpClient()..autoUncompress = false;
      final response = await (await client.getUrl(url)).close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw NetworkImageLoadException(statusCode: response.statusCode, uri: url);
      }
      final bytes = await consolidateHttpClientResponseBytes(response);
      if (bytes.isEmpty) {
        throw NetworkImageLoadException(statusCode: response.statusCode, uri: url);
      }
      try {
        // On Android a HEIF, AVIF or raw file goes to the native decoder, twice the width on its long side: never to
        // the fallback decoder of the engine, which decodes at the full size and aborts the app out of memory
        return await decodeEncodedBytes(
          bytes,
          maxWidth: width * 2,
          maxHeight: width * 2,
          source: 'shareTile',
          decode: decode,
          getTargetSize: (intrinsicWidth, _) =>
              intrinsicWidth > width ? ui.TargetImageSize(width: width) : const ui.TargetImageSize(),
          name: url.pathSegments.lastOrNull,
        );
      } catch (error) {
        // Read whole and not decoded: the same next time, so once per session
        UndecodablePhotos.instance.remember(
          undecodableShareKey(url),
          error is ImageDecodeException ? error : ImageDecodeException(error),
        );
        rethrow;
      }
    } catch (_) {
      // Loaded again the next time it is shown, unless it did not decode (see above)
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    } finally {
      _endTurn();
    }
  }

  /// [work] run in one of the [maxConcurrent] turns
  static Future<T> _inTurn<T>(Future<T> Function() work) async {
    await _takeTurn();
    try {
      return await work();
    } finally {
      _endTurn();
    }
  }

  static Future<void> _takeTurn() async {
    if (_loading < maxConcurrent) {
      _loading++;
      return;
    }
    final turn = Completer<void>();
    _waiting.add(turn);
    // Handed over by _endTurn, the count of loads under way staying the same
    await turn.future;
  }

  static void _endTurn() {
    if (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete();
      return;
    }
    _loading--;
    if (_loading == 0 && _idle.isNotEmpty) {
      final idle = _idle.toList();
      _idle.clear();
      for (final waiter in idle) {
        waiter.complete();
      }
    }
  }

  @override
  bool operator ==(Object other) =>
      other is NetworkThumbnailImage && other.url == url && other.width == width && other._plain == _plain;

  @override
  int get hashCode => Object.hash(url, width, _plain);

  @override
  String toString() => 'NetworkThumbnailImage($url, width: $width)';
}

/// The thumbnail of a video of a share, [bytes] being the JPEG frame [NetworkVideoThumbnailService] gave. Known to the
/// image cache by the video alone ([key]), so that a tile shown again finds it there without its bytes, see
/// [NetworkVideoThumbnailImage.isInMemory].
class NetworkVideoThumbnailImage extends ImageProvider<NetworkVideoThumbnailImage> {
  const NetworkVideoThumbnailImage(this.key, {this.bytes});

  final NetworkMediaKey key;
  final Uint8List? bytes;

  /// Whether the thumbnail of the video [key] is in the image cache, loaded or loading
  static bool isInMemory(NetworkMediaKey key) =>
      PaintingBinding.instance.imageCache.statusForKey(NetworkVideoThumbnailImage(key)).tracked;

  @override
  Future<NetworkVideoThumbnailImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(NetworkVideoThumbnailImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(key, decode), scale: 1, debugLabel: key.key.path);

  Future<ui.Codec> _load(NetworkVideoThumbnailImage key, ImageDecoderCallback decode) async {
    try {
      final bytes = key.bytes;
      if (bytes == null || bytes.isEmpty) {
        // Dropped from the image cache between the look and the load: the tile asks again
        throw StateError('No thumbnail bytes for ${key.key.path}');
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      return await decode(
        buffer,
        getTargetSize: (intrinsicWidth, _) => intrinsicWidth > NetworkVideoThumbnailService.maxWidth
            ? const ui.TargetImageSize(width: NetworkVideoThumbnailService.maxWidth)
            : const ui.TargetImageSize(),
      );
    } catch (_) {
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) => other is NetworkVideoThumbnailImage && other.key == key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => 'NetworkVideoThumbnailImage(${key.path})';
}

/// Where the video thumbnails are kept on disk, under the cache folder of the app (the system may empty it)
Future<Directory> networkVideoThumbnailDirectory() async =>
    Directory(p.join((await getApplicationCacheDirectory()).path, 'network_video_thumbnails'));

final networkVideoThumbnailServiceProvider = Provider<NetworkVideoThumbnailService>(
  (_) => NetworkVideoThumbnailService(
    api: PlatformApis.videoThumbnail(),
    diskCache: VideoThumbnailDiskCache(networkVideoThumbnailDirectory),
    waitForPhotos: NetworkThumbnailImage.whenIdle,
  ),
);

/// The JPEG thumbnail of a video of a share served by the media bridge at [NetworkVideoThumbnailRequest.url], null
/// while there is none. Not taken at all once the tile is gone before its turn.
final networkVideoThumbnailProvider = FutureProvider.autoDispose.family<Uint8List?, NetworkVideoThumbnailRequest>((
  ref,
  request,
) {
  var wanted = true;
  ref.onDispose(() => wanted = false);
  return ref.read(networkVideoThumbnailServiceProvider).thumbnail(request.key, request.url, isWanted: () => wanted);
});

typedef NetworkVideoThumbnailRequest = ({NetworkMediaKey key, Uri url});

/// Keeps the last [maxEntries] photo and video thumbnails of the browser decoded in memory, whatever else the image
/// cache of the app holds meanwhile, so that scrolling back to them does not read their files from the share again.
///
/// A thumbnail stays known to the image cache as long as something listens to it: the cache listens to the ones it
/// keeps, until they are dropped.
class NetworkThumbnailCache {
  NetworkThumbnailCache({this.maxEntries = 120});

  final int maxEntries;

  // The least recently shown first
  final _kept = <ImageProvider, (ImageStream, ImageStreamListener)>{};

  /// Keeps [image], already loaded, in memory; it goes last, as the most recently shown
  void retain(ImageProvider image) {
    final kept = _kept.remove(image);
    if (kept != null) {
      _kept[image] = kept;
      return;
    }
    // Loaded already: the image cache gives it back right away
    final stream = image.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener((info, _) => info.dispose(), onError: (_, _) {});
    stream.addListener(listener);
    _kept[image] = (stream, listener);
    while (_kept.length > maxEntries) {
      _release(_kept.remove(_kept.keys.first));
    }
  }

  /// How many thumbnails are kept
  int get length => _kept.length;

  void clear() {
    final kept = _kept.values.toList();
    _kept.clear();
    kept.forEach(_release);
  }

  static void _release((ImageStream, ImageStreamListener)? kept) {
    if (kept != null) {
      kept.$1.removeListener(kept.$2);
    }
  }
}

final networkThumbnailCacheProvider = Provider<NetworkThumbnailCache>((ref) {
  final cache = NetworkThumbnailCache();
  ref.onDispose(cache.clear);
  return cache;
});

/// What the file of a photo or video of a share declares (see [NetworkMediaService.detect]), for the 360° badge of
/// the browser: read on its share, in turn with the other tiles, and not at all once the tile is gone. Null for any
/// other file and while it could not be read.
final networkMediaInfoProvider = FutureProvider.autoDispose.family<NetworkMediaInfo?, NetworkMediaKey>((
  ref,
  key,
) async {
  var wanted = true;
  ref.onDispose(() => wanted = false);
  final entry = NetworkEntry(
    sourceId: key.sourceId,
    path: key.path,
    isDirectory: false,
    size: key.size,
    modified: key.modified,
  );
  if (!entry.isMedia) {
    return null;
  }
  final service = ref.read(networkMediaServiceProvider);
  final fileSystem = await ref.read(networkConnectionsProvider).fileSystem(key.sourceId);
  if (fileSystem case NetworkSequentialReads(readsFromStartOnly: true) when entry.isVideo) {
    // The moov box of a video sits at its end, often: on a device that sends files from their start only, reading it
    // would read the whole video
    return null;
  }
  return service.detect(entry, networkFileReader(fileSystem, key.path), isWanted: () => wanted);
});

/// The 3D badge of a tile: [estimated] for a 3D photo whose relief was estimated by AI ("3D AI", the honesty label of
/// design-final 2026-10-26, section 4.5), the 3D version of a 360° photo too, [stereo] for a real pair (an Apple
/// spatial photo or video) or the side by side file of another tool ("3D"), [scene] for a photo that carries a 3D
/// scene a computer made from it ("3D scene", design-final 2026-10-27, section 9.2), [generatedPanorama] for a 360°
/// panorama a computer generated beyond the edges of a photo, or its 3D version ("360° AI", section 5)
enum NetworkStereoBadge { stereo, estimated, scene, generatedPanorama }

/// The 3D badge of a file of a share that declares [info], null for none (a flat photo, a file not read yet). With
/// [byName] (the flat 3D media told by their file name, experimental, on by default), a video named [name] whose name
/// says it holds two eyes (_SBS, _HSBS, _LR, _TB, _OU, Half-SBS...) and a photo of two eyes one above the other (_TB,
/// _OU, _HTB...) get the 3D badge too, read or not, unless their file declares something else.
NetworkStereoBadge? networkStereoBadgeOf(
  NetworkMediaInfo? info, {
  String? name,
  bool isVideo = false,
  bool byName = false,
}) {
  final declared = _declaredStereoBadge(info);
  // A 360° file, or the raw file of a 360° camera, is no flat 3D media whatever its name
  final sphere = info != null && (info.is360 || info.rawKind != null);
  if (declared != null || !byName || name == null || sphere) {
    return declared;
  }
  final format = isVideo ? guessFlatStereoFormat(fileName: name, isVideo: true) : stackedPhotoFormatOf(name);
  return format != null ? NetworkStereoBadge.stereo : null;
}

/// The 3D badge of what the file declares, see [networkStereoBadgeOf]
NetworkStereoBadge? _declaredStereoBadge(NetworkMediaInfo? info) {
  if (info == null) {
    return null;
  }
  if (info.scene != null) {
    return NetworkStereoBadge.scene;
  }
  final panorama = info.panorama;
  if (panorama != null && panorama.isGenerated) {
    return NetworkStereoBadge.generatedPanorama;
  }
  if (panorama != null && panorama.isEstimatedRelief) {
    return NetworkStereoBadge.estimated;
  }
  if (info.stereoPhoto?.isEstimatedRelief ?? false) {
    return NetworkStereoBadge.estimated;
  }
  return info.isAppleSpatial || info.stereoPhoto != null ? NetworkStereoBadge.stereo : null;
}

/// A photo or a video of a share in the grid of the browser. [url] is its media bridge URL, null when there is none.
class NetworkMediaTile extends HookConsumerWidget {
  const NetworkMediaTile({
    super.key,
    required this.entry,
    required this.url,
    required this.onTap,
    this.onLongPress,
    this.isSelected,
    this.autofocus = false,
    this.frameUrl,
    this.showName = true,
    this.bottomBadges = false,
  });

  final NetworkEntry entry;
  final Uri? url;

  /// Where a frame of a video is taken from when it is not the video itself: the low resolution proxy a drone writes
  /// beside it (.LRF), a few MB read instead of the head of a large video
  final Uri? frameUrl;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// The first item of the page for a remote control
  final bool autofocus;

  /// Whether the file is picked, null when the browser is not picking files
  final bool? isSelected;

  /// Whether the name is written over the picture once it shows (the placeholder writes it always): false where a
  /// caption under the tile writes it (the films of a Plex server)
  final bool showName;

  /// Whether the parent draws marks along the bottom edge over the tile (the drone tiles): the name goes above them
  final bool bottomBadges;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Set once a picture (a photo, a frame of a video, the picture of the server) has drawn: the name is written over it
    // from then on, on its scrim, the placeholder writing it before
    final pictureShown = useValueNotifier(false);
    final is360 = ref.watch(
      networkMediaInfoProvider(networkMediaKey(entry)).select((info) => info.valueOrNull?.is360 ?? false),
    );
    // Apple spatial photos and videos, and the flat photos holding two eyes side by side, told by the same read; the
    // flat 3D media told by their file name too on a Meta Quest, where they open in 3D (experimental, on by default,
    // Settings, Advanced)
    final byName =
        (ref.watch(isHorizonOsProvider).valueOrNull ?? false) &&
        ref.watch(appConfigProvider.select((config) => config.viewer.flat3dByName));
    final stereoBadge = ref.watch(
      networkMediaInfoProvider(networkMediaKey(entry)).select(
        (info) => networkStereoBadgeOf(info.valueOrNull, name: entry.name, isVideo: entry.isVideo, byName: byName),
      ),
    );
    final record = ref.watch(networkUploadRecordsProvider.select((records) => records[UploadRecordStore.keyOf(entry)]));
    final wasSent = isKeptOnServer(record);
    // Sent, then put in the trash of the server, where it will be purged: not shown as safe
    final inTrash = record?.inTrash ?? false;
    final uploadProgress = ref.watch(networkUploadProvider.select((upload) => upload.progress[networkUploadId(entry)]));
    final url = this.url;
    final hasThumbnail = entry.isImage && url != null && (entry.size ?? 0) <= networkThumbnailMaxFileSize;
    // Immuch360 Desktop: the head of an .ivf or .obu says whether it is AV2 (lib/desktop/video/av2_decoding.dart);
    // a frame is asked once it says no AV2 (mpv takes it), or AV2 with the AV2 decoder installed (the grabber opens
    // it through its companion): never while it is read, nor when it could not be read
    final av2Head = entry.isVideo && CurrentPlatform.isDesktop && isAv2VideoPath(entry.name)
        ? ref.watch(networkAv2HeadProvider(networkMediaKey(entry)))
        : null;
    final isAv2 = av2Head?.valueOrNull != null;
    final noAv2 = switch (av2Head) {
      null => true,
      AsyncData(:final value) => value == null,
      _ => false,
    };
    final av2Frame = isAv2 && ref.watch(av2DecoderInstalledProvider);
    final hasFrame = entry.isVideo && url != null && (noAv2 || av2Frame);
    final isSelected = this.isSelected;
    // A film of a Plex server copied to this device, or being copied (see FilmDownloadMark)
    final mayBeDownloaded =
        entry.isVideo && filmDownloadSourceType(ref.watch(networkSourceProvider(entry.sourceId))?.type);
    // A share whose server makes the pictures of its media (a Plex server) shows those, read through its connection
    final serverPictures = switch (ref.watch(networkConnectionsProvider).opened(entry.sourceId)) {
      final NetworkThumbnailSource source => source,
      _ => null,
    };
    Widget withServerThumbnail(Widget picture) => _withServerThumbnail(entry, picture, serverPictures, pictureShown);

    // The title of a Plex film rather than its file name
    final name = entry.shownName;
    // The play mark, the download mark, the sent or trash mark, the watch check, or the parent's marks
    final bottomRow = entry.isVideo || mayBeDownloaded || wasSent || inTrash || bottomBadges;
    return Semantics(
      label: wasSent
          ? '$name, ${context.t.network_upload_sent_before}'
          : inTrash
          ? '$name, ${context.t.network_upload_in_trash_mark}'
          : isAv2
          ? '$name, ${context.t.av2_badge}'
          : name,
      button: true,
      selected: isSelected ?? false,
      onTap: onTap,
      onLongPress: onLongPress,
      excludeSemantics: true,
      // The remote of a TV reaches the tile too: the arrows focus it, OK opens it
      child: RemoteFocusable(
        onTap: onTap,
        onLongPress: onLongPress,
        autofocus: autofocus,
        child: ClipRRect(
          borderRadius: const BorderRadius.all(Radius.circular(4)),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: context.colorScheme.surfaceContainerHighest),
              if (hasThumbnail)
                withServerThumbnail(_PhotoThumbnail(url: url, name: entry.name, shown: pictureShown))
              else if (hasFrame)
                withServerThumbnail(_VideoThumbnail(entry: entry, url: frameUrl ?? url, shown: pictureShown))
              else
                // A photo too large to read for a thumbnail still shows the picture its server made of it
                withServerThumbnail(
                  _Placeholder(icon: entry.isVideo ? Icons.movie_outlined : Icons.image_outlined, name: name),
                ),
              // The tint of a picked file under the name and the marks, which stay as readable
              if (isSelected != null) _SelectionMark(isSelected: isSelected),
              if (showName)
                ValueListenableBuilder(
                  valueListenable: pictureShown,
                  builder: (context, shown, _) => shown
                      ? PictureLabel(
                          key: const Key('network_media_name'),
                          // Above the row of marks along the bottom edge when there is one
                          padding: EdgeInsets.fromLTRB(6, 2, 6, bottomRow ? 28 : 6),
                          child: MiddleEllipsisText(
                            name,
                            // The colour of the theme's style would win over the white of the scrim
                            style: context.textTheme.labelSmall?.copyWith(
                              color: PictureLabelShade.text,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              if (entry.isVideo)
                const Positioned(
                  left: 6,
                  bottom: 6,
                  child: Icon(Icons.play_circle_outline_rounded, color: Colors.white, size: 20, shadows: _shadows),
                ),
              if (mayBeDownloaded) Positioned(left: 30, bottom: 8, child: FilmDownloadMark(entry: entry)),
              if (stereoBadge != null)
                Positioned(
                  key: Key(switch (stereoBadge) {
                    NetworkStereoBadge.estimated => 'network_media_ai_3d_badge',
                    NetworkStereoBadge.scene => 'network_media_scene_badge',
                    NetworkStereoBadge.generatedPanorama => 'network_media_ai_360_badge',
                    NetworkStereoBadge.stereo => 'network_media_spatial_badge',
                  }),
                  // Left of the 360° badge when both show
                  right: is360 ? 28 : 6,
                  top: 6,
                  child: PictureBadge(
                    child: Text(
                      // The honesty label of a relief estimated by AI, "3D scene" for a scene, "360° AI" for a
                      // panorama generated beyond the edges of a photo, "3D" for a real pair or another tool's file
                      switch (stereoBadge) {
                        NetworkStereoBadge.estimated => context.t.ai_immersive_badge,
                        NetworkStereoBadge.scene => context.t.ai_immersive_badge_scene,
                        NetworkStereoBadge.generatedPanorama => context.t.ai_immersive_badge_360,
                        NetworkStereoBadge.stereo => '3D',
                      },
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              if (isAv2)
                Positioned(
                  key: const Key('network_media_av2_badge'),
                  // Where the 3D splat tiles have theirs, beside the selection mark while files are picked
                  left: isSelected != null ? 32 : 6,
                  top: 6,
                  child: const Av2BadgeLabel(),
                ),
              if (is360)
                const Positioned(
                  key: Key('network_media_360_badge'),
                  right: 6,
                  top: 6,
                  child: Icon(Icons.threesixty_rounded, color: Colors.white, size: 18, shadows: _shadows),
                ),
              if (wasSent)
                Positioned(
                  key: const Key('network_media_sent_badge'),
                  right: 6,
                  bottom: 6,
                  child: Tooltip(
                    message: context.t.network_upload_sent_before,
                    child: const Icon(Icons.cloud_done_outlined, color: Colors.white, size: 18, shadows: _shadows),
                  ),
                )
              else if (inTrash)
                Positioned(
                  key: const Key('network_media_in_trash_badge'),
                  right: 6,
                  bottom: 6,
                  child: Tooltip(
                    message: context.t.network_upload_in_trash_mark,
                    child: const Icon(Icons.delete_outline_rounded, color: Colors.white, size: 18, shadows: _shadows),
                  ),
                ),
              // How much of a film was watched, along the bottom edge (see WatchProgressOverlay)
              if (entry.isVideo) WatchProgressOverlay(watchKey: WatchKey.ofEntry(entry)),
              if (uploadProgress != null)
                Positioned.fill(child: NetworkUploadProgressOverlay(progress: uploadProgress)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The picture the server made of [entry] when it tells one (a DLNA media server gives its URL), or when the open
/// connection of its share makes them ([serverPictures], a Plex server), else [picture]
Widget _withServerThumbnail(
  NetworkEntry entry,
  Widget picture,
  NetworkThumbnailSource? serverPictures,
  ValueNotifier<bool> shown,
) {
  final thumbnailUrl = entry.thumbnailUrl;
  if (thumbnailUrl != null) {
    return _ServerThumbnail(
      image: GuardedNetworkImage(thumbnailUrl, source: 'dlnaPicture', maxWidth: _ServerThumbnail.size, maxHeight: 0),
      fallback: picture,
      shown: shown,
    );
  }
  if (serverPictures != null) {
    return _ServerThumbnail(
      image: NetworkServerThumbnailImage(serverPictures, entry, size: _ServerThumbnail.size),
      fallback: picture,
      shown: shown,
    );
  }
  return picture;
}

/// The picture a media server made of a file (DLNA album art or thumbnail resource, a Plex thumbnail), read in Dart
/// from the server: no read of the file through the bridge, no video frame to take. [fallback] (the bridge picture,
/// the video frame) when the server does not give it.
class _ServerThumbnail extends ConsumerWidget {
  const _ServerThumbnail({required this.image, required this.fallback, required this.shown});

  final ImageProvider image;
  final Widget fallback;
  final ValueNotifier<bool> shown;

  /// The server pictures are small already (160 pixels for JPEG_TN): this only bounds a large album art
  static const size = 256;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final image = this.image;
    return Image(
      key: const Key('network_media_server_thumbnail'),
      image: image,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, _) {
        if (frame != null) {
          ref.read(networkThumbnailCacheProvider).retain(image);
          _tellShown(context, shown);
        }
        return child;
      },
      errorBuilder: (context, _, _) => fallback,
    );
  }
}

/// The mark of a tile while the browser is picking files: a check on a tinted tile once picked, an empty circle before
class _SelectionMark extends StatelessWidget {
  const _SelectionMark({required this.isSelected});

  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ColoredBox(
        color: isSelected ? context.primaryColor.withValues(alpha: 0.3) : Colors.transparent,
        child: Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: isSelected
                ? DecoratedBox(
                    key: const Key('network_media_selected'),
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
                    child: Icon(Icons.check_circle_rounded, color: context.primaryColor, size: 22),
                  )
                : const Icon(
                    Icons.radio_button_unchecked_rounded,
                    key: Key('network_media_unselected'),
                    color: Colors.white,
                    size: 22,
                    shadows: _shadows,
                  ),
          ),
        ),
      ),
    );
  }
}

const _shadows = [Shadow(blurRadius: 5.0, color: Color.fromRGBO(0, 0, 0, 0.6))];

/// Tells [shown] after this frame that a picture drew in [context], the tile being still there
void _tellShown(BuildContext context, ValueNotifier<bool> shown) {
  if (shown.value) {
    return;
  }
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (context.mounted) {
      shown.value = true;
    }
  });
}

class _PhotoThumbnail extends ConsumerWidget {
  const _PhotoThumbnail({required this.url, required this.name, required this.shown});

  final Uri url;
  final String name;
  final ValueNotifier<bool> shown;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final image = ref.watch(networkThumbnailImageProvider)(url);
    return Image(
      image: image,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, _) {
        if (frame != null) {
          ref.read(networkThumbnailCacheProvider).retain(image);
          _tellShown(context, shown);
        }
        return child;
      },
      errorBuilder: (context, _, _) => _Placeholder(icon: Icons.broken_image_outlined, name: name),
    );
  }
}

/// A frame of the video, the placeholder until it comes and when there is none
class _VideoThumbnail extends ConsumerWidget {
  const _VideoThumbnail({required this.entry, required this.url, required this.shown});

  final NetworkEntry entry;
  final Uri url;
  final ValueNotifier<bool> shown;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = networkMediaKey(entry);
    final placeholder = _Placeholder(icon: Icons.movie_outlined, name: entry.name);
    // Shown before: decoded in memory still, no need for its bytes
    if (NetworkVideoThumbnailImage.isInMemory(key)) {
      return _image(ref, NetworkVideoThumbnailImage(key), placeholder);
    }
    final bytes = ref.watch(networkVideoThumbnailProvider((key: key, url: url))).valueOrNull;
    if (bytes == null) {
      return placeholder;
    }
    return _image(ref, NetworkVideoThumbnailImage(key, bytes: bytes), placeholder);
  }

  Widget _image(WidgetRef ref, NetworkVideoThumbnailImage image, Widget placeholder) {
    return Image(
      image: image,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, _) {
        if (frame == null) {
          return placeholder;
        }
        ref.read(networkThumbnailCacheProvider).retain(image);
        _tellShown(context, shown);
        return child;
      },
      errorBuilder: (context, _, _) => placeholder,
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.icon, required this.name});

  final IconData icon;
  final String name;

  @override
  Widget build(BuildContext context) {
    final color = context.colorScheme.onSurface.withAlpha(150);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: color, size: 32),
          const SizedBox(height: 6),
          Flexible(
            child: Text(
              name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: context.textTheme.labelSmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// A folder of a share in the browser
class NetworkFolderTile extends StatelessWidget {
  const NetworkFolderTile({super.key, required this.entry, required this.onTap, this.autofocus = false});

  final NetworkEntry entry;
  final VoidCallback onTap;

  /// The first item of the page for a remote control
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 20, right: 12),
      leading: Icon(Icons.folder_outlined, color: context.primaryColor),
      title: Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right_rounded),
      autofocus: autofocus,
      onTap: onTap,
    );
  }
}
