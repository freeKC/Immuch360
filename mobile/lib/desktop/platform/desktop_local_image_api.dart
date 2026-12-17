import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:flutter/services.dart';
import 'package:immich_mobile/desktop/library/decode_queue.dart';
import 'package:immich_mobile/desktop/library/desktop_storage_repository.dart';
import 'package:immich_mobile/desktop/library/local_image_codec.dart';
import 'package:immich_mobile/desktop/library/thumbnail_cache.dart';
import 'package:immich_mobile/desktop/video/av2_decoding.dart';
import 'package:immich_mobile/desktop/video/av2_playback.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/video_thumbnail_grabber.dart';
import 'package:immich_mobile/domain/services/linear_dng.dart';
import 'package:immich_mobile/domain/services/tiff_photos.dart';
import 'package:immich_mobile/platform/local_image_api.g.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:thumbhash/thumbhash.dart' as thumbhash_codec;

/// LocalImageApi on the computers. The images of the folder library are files: the answer is always encoded bytes in
/// a malloc buffer, {pointer, length}, which LocalImageRequest decodes at the requested size and frees.
///
/// - Thumbnails (a box up to 1024 pixels) come from the thumbnail cache, made on first use by the engine's decoder at
///   the size of their bucket, a few at a time, the latest requested first, so that a fast scroll does not queue the
///   whole timeline.
/// - Larger and unsized requests, and animated images (preferEncoded), get the file itself: the engine decodes it at
///   the requested size (EXIF orientation included).
/// - A video gets a frame taken by the desktop player's frame grabber (video_thumbnail_grabber.dart), kept in the
///   thumbnail cache like the photos' thumbnails; the film tile without libmpv, or when the video gives no frame.
/// - An AV2 video (.ivf, .obu whose head says AV2) is never handed to mpv, which has no decoder for it: its frame comes
///   through the AV2 decoder once installed ([av2FrameGrab], set with its playbacks), else the film tile says "AV2" and
///   nothing is downloaded (store/m2/av2-2026-11-02/plan-2026-11-02.md, section 1.2).
/// - A file the engine cannot decode (HEIC or a camera raw file without a decoder of the system) gets a tile with
///   the format's name.
/// - A TIFF on Linux, whose engine has no TIFF decoder (see tiff_photos.dart): its thumbnails are decoded by the Dart
///   decoder and kept in the cache as the others are; a larger request gets the file itself, which the viewers decode
///   with the same decoder (LocalTiffImageRequest). A camera raw file built on TIFF (DNG, NEF) keeps its tile.
/// - A LinearRaw DNG (demosaiced linear RGB: the PureShot DNG of an Insta360 X3, the HDR and panorama merges of photo
///   editors, see linear_dng.dart), whatever its size: read by ranges, never whole. Its thumbnail comes from its JPEG
///   preview when it carries one as large as the bucket, else from the reader, and is kept in the cache; the viewers
///   get its picture decoded at the size they ask ({pointer, width, height, rowBytes}), at most the 8192 pixels of a
///   panorama's texture. A DNG of sensor data keeps the path of the other raw files.
class DesktopLocalImageApi implements LocalImageApi {
  DesktopLocalImageApi({
    Future<File?> Function(String assetId)? fileForAsset,
    ThumbnailCache? thumbnails,
    int concurrentDecodes = 3,
    this._videoFrame,
    this._av2Frame,
    bool? tiffInDart,
  }) : _fileForAsset = fileForAsset ?? _libraryFile,
       _thumbnails = thumbnails ?? ThumbnailCache.shared,
       _tiffInDart = tiffInDart ?? Platform.isLinux,
       _queue = DecodeQueue(concurrentDecodes),
       _videoQueue = DecodeQueue(1);

  @override
  // ignore: non_constant_identifier_names
  final BinaryMessenger? pigeonVar_binaryMessenger = null;

  @override
  // ignore: non_constant_identifier_names
  final String pigeonVar_messageChannelSuffix = '';

  /// The largest image file read whole; beyond it (a gigapixel panorama, a mislabelled file) the tile is shown rather
  /// than hundreds of megabytes held in memory for one picture. A LinearRaw DNG is never read whole: no limit for it.
  static const maxImageBytes = 256 * 1024 * 1024;

  /// How long the last picture of a LinearRaw DNG made for a viewer is kept: the 360° viewer asks for its preview,
  /// then its original, both at the size of its texture
  static const linearDngKeep = Duration(seconds: 30);

  static final _storage = DesktopStorageRepository();
  static final _log = Logger('DesktopLocalImageApi');

  static Future<File?> _libraryFile(String assetId) => _storage.getFileForAsset(assetId);

  final Future<File?> Function(String assetId) _fileForAsset;
  final ThumbnailCache _thumbnails;
  final DecodeQueue _queue;

  /// The frame grabs, one at a time, the latest requested first, apart from the photos: a grab may take seconds (an
  /// 8K video, a slow disk), and the photos of the timeline do not wait for it
  final DecodeQueue _videoQueue;
  final VideoFrameGrab? _videoFrame;
  final VideoFrameGrab? _av2Frame;

  /// Whether the TIFFs are decoded by the Dart decoder rather than the engine: on Linux (the tests set it)
  final bool _tiffInDart;

  /// A frame of an AV2 video through the AV2 decoder: [appVideoFrame], set with the app's AV2 playbacks at the start of
  /// the window (av2PlaybacksProvider), whose grabber opens the video through its decoder and gives no frame yet
  /// (VideoFrameNotYet) before it is installed; null without them (the tests): an AV2 video gets the film tile that
  /// says AV2
  static VideoFrameGrab? av2FrameGrab;

  /// The word of the tile of an AV2 video, the same in every language, as its badge
  static const av2TileLabel = 'AV2';

  /// Where in a video its thumbnail is taken: past a black first frame or a fade in, as for the share tiles
  /// (NetworkVideoThumbnailService.frameTimeMs)
  static const videoFrameTime = Duration(seconds: 1);

  /// The frame grab of the app once libmpv loaded at start, null before and without it
  static VideoFrameGrab? get _appVideoFrame => desktopVideoAvailable ? _grabLibraryFrame : null;

  /// A frame of [path] by the frame grab of the app, none without libmpv: the grab of the AV2 videos
  /// ([av2FrameGrab]), whose companion the grabber starts
  static Future<Uint8List?> appVideoFrame(String path, int box) async {
    final grab = _appVideoFrame;
    return grab == null ? null : grab(path, box);
  }

  static Future<Uint8List?> _grabLibraryFrame(String path, int box) =>
      VideoThumbnailGrabber.shared.grab(path, time: videoFrameTime, box: (width: box, height: box, cover: true));

  /// The LinearRaw DNGs read one at a time, the tiles as the viewers: each reads its whole file
  final _dngQueue = DecodeQueue(1);
  Future<void> _dngViewerTurn = Future.value();

  /// What is kept of the DNGs met in this session, by file version: a few facts of each LinearRaw DNG the reader takes
  /// (never its head, which may hold many offsets and a large XMP: the decode reads it again), null for any other DNG
  final _dngFacts = <String, DngFacts?>{};

  /// The last picture made of a LinearRaw DNG for a viewer, by file version and side, kept [linearDngKeep]
  ({String key, TiffPixels pixels})? _lastDng;
  Timer? _lastDngTimer;

  final _running = <int>{};
  final _cancelled = <int>{};
  final _tiles = <String, Future<Uint8List>>{};

  /// Files the engine could not decode in this session, by file version, so that they are not read again
  final _undecodable = <String>{};
  final _writes = <Future<void>>{};

  @override
  Future<Map<String, int>?> requestImage(
    String assetId, {
    required int requestId,
    required int width,
    required int height,
    required bool isVideo,
    required bool preferEncoded,
  }) async {
    _running.add(requestId);
    try {
      final image = await _encodedImage(assetId, requestId, width, height, isVideo, preferEncoded);
      if (image == null || _cancelled.contains(requestId)) {
        return null;
      }
      if (image is TiffPixels) {
        return decodedBuffer(image);
      }
      final bytes = image as Uint8List;
      return bytes.isEmpty ? null : encodedBuffer(bytes);
    } on FileSystemException catch (error) {
      // Moved, deleted or locked since the last scan: nothing to show, and the next scan tells the timeline
      _log.fine('No image for a file of the library: ${error.message}');
      return null;
    } finally {
      _running.remove(requestId);
      _cancelled.remove(requestId);
    }
  }

  @override
  Future<void> cancelRequest(int requestId) async {
    if (_running.contains(requestId)) {
      _cancelled.add(requestId);
      _queue.cancel(requestId);
      _videoQueue.cancel(requestId);
      _dngQueue.cancel(requestId);
    }
  }

  /// Nothing to release: the computers never hold back the next big decode (iOS does, upstream pull request 33981)
  @override
  Future<void> releaseHeldImage() async {}

  /// {pointer, width, height, rowBytes} of the RGBA pixels of [thumbhash] (base64) in a malloc buffer, the shape the phones
  /// answer with; ThumbhashImageRequest frees it. The phones decode in the Rust native core (native/, since upstream
  /// c0d1dc923), the computers with the same algorithm in the pure Dart thumbhash package: the native core's buffer
  /// comes from the C runtime's calloc, which malloc.free of package:ffi (CoTaskMemFree on Windows) cannot free
  @override
  Future<Map<String, int>> getThumbhash(String thumbhash) async {
    final image = thumbhash_codec.thumbHashToRGBA(base64Decode(thumbhash));
    final pixels = image.rgba;
    final pointer = malloc<Uint8>(pixels.length);
    pointer.asTypedList(pixels.length).setAll(0, pixels);
    return {'pointer': pointer.address, 'width': image.width, 'height': image.height, 'rowBytes': image.width * 4};
  }

  /// Waits for the thumbnails being written to the cache
  @visibleForTesting
  Future<void> idle() => Future.wait(_writes.toList());

  /// What is kept of the DNGs met in this session, by file version
  @visibleForTesting
  Map<String, Object?> get dngHeadsKept => Map.unmodifiable(_dngFacts);

  /// The encoded image (Uint8List) or the decoded picture (TiffPixels, a LinearRaw DNG for a viewer) of [assetId]
  Future<Object?> _encodedImage(
    String assetId,
    int requestId,
    int width,
    int height,
    bool isVideo,
    bool preferEncoded,
  ) async {
    final file = await _fileForAsset(assetId);
    if (file == null || _cancelled.contains(requestId)) {
      return null;
    }

    final bucket = preferEncoded ? null : ThumbnailCache.bucketFor(width, height);
    final tileSize = bucket ?? ThumbnailCache.buckets.last;
    if (isVideo) {
      return _videoImage(file, assetId, requestId, tileSize);
    }

    final FileStat stat;
    try {
      // ignore: avoid_slow_async_io
      stat = await file.stat();
    } on FileSystemException {
      return null;
    }
    if (stat.type != FileSystemEntityType.file || _cancelled.contains(requestId)) {
      return null;
    }
    final label = formatLabel(file.path);
    final version = '${file.path}|${stat.size}|${stat.modified.millisecondsSinceEpoch}';
    if (stat.size == 0 || _undecodable.contains(version)) {
      return _tile(tileSize, label: label);
    }
    // A LinearRaw DNG, whatever its size: by ranges (see linear_dng.dart)
    if (isDngName(file.path)) {
      final facts = await _dngFactsOf(file.path, version);
      if (_cancelled.contains(requestId)) {
        return null;
      }
      if (facts != null) {
        return _linearDngImage(file, facts, assetId, requestId, stat, version, bucket, width, height, preferEncoded);
      }
    }
    if (stat.size > maxImageBytes) {
      return _tile(tileSize, label: label);
    }
    // By its name first: a camera raw file built on TIFF never is one (isTiffPhoto), then by its first bytes
    final tiff = _tiffInDart && isTiffPhoto(file.path);

    if (bucket == null) {
      final bytes = await file.readAsBytes();
      if (_cancelled.contains(requestId)) {
        return null;
      }
      if (tiff && hasTiffSignature(bytes)) {
        // The viewers decode it in Dart (LocalTiffImageRequest), and say so when it does not decode
        return bytes;
      }
      if (await engineCanDecode(bytes)) {
        return bytes;
      }
      _markUndecodable(version);
      return _tile(tileSize, label: label);
    }

    final source = ThumbnailSource(assetId: assetId, length: stat.size, modified: stat.modified);
    final cached = await _thumbnails.read(source, bucket);
    if (cached != null || _cancelled.contains(requestId)) {
      return cached;
    }
    return _queue.run('$version|$bucket', requestId, () async {
      final encoded = await file.readAsBytes();
      final thumbnail = tiff && hasTiffSignature(encoded)
          ? await _tiffThumbnail(encoded, bucket)
          : await renderThumbnail(encoded, bucket);
      if (thumbnail == null) {
        _markUndecodable(version);
        return _tile(bucket, label: label);
      }
      final write = _thumbnails.write(source, bucket, thumbnail);
      _writes.add(write);
      unawaited(write.whenComplete(() => _writes.remove(write)));
      return thumbnail;
    });
  }

  /// [version] remembered as a file that does not decode in this session, and what was kept of it let go
  void _markUndecodable(String version) {
    _undecodable.add(version);
    _dngFacts.remove(version);
  }

  /// The facts of the DNG at [path] when it is a LinearRaw DNG this reader takes, else null; its head read once per
  /// [version]
  Future<DngFacts?> _dngFactsOf(String path, String version) async {
    if (_dngFacts.containsKey(version)) {
      return _dngFacts[version];
    }
    DngFacts? facts;
    try {
      final read = await readDngHeadOfFile(path);
      if (read != null && read.refusal == null) {
        facts = read.facts;
      } else if (read != null && read.isLinearRaw) {
        _log.info('A LinearRaw DNG of the library is not read here: ${read.refusal}');
      }
    } on LinearDngException catch (error) {
      _log.fine('A DNG of the library has a damaged head: ${error.reason}');
    } on FileSystemException {
      return null;
    }
    if (_dngFacts.length > 2000) {
      _dngFacts.clear();
    }
    return _dngFacts[version] = facts;
  }

  /// The thumbnail or the picture of the LinearRaw DNG [file] of [facts]: see the top of this class
  Future<Object?> _linearDngImage(
    File file,
    DngFacts facts,
    String assetId,
    int requestId,
    FileStat stat,
    String version,
    int? bucket,
    int width,
    int height,
    bool preferEncoded,
  ) async {
    final label = formatLabel(file.path);
    if (bucket == null) {
      final side = linearDngSide(facts, width: width, height: height);
      final pixels = await _linearDngPicture(file.path, version, side, requestId);
      if (pixels == null) {
        return _cancelled.contains(requestId) ? null : await _tile(ThumbnailCache.buckets.last, label: label);
      }
      // Asked encoded (an animation is not one): a JPEG of the picture
      return preferEncoded ? await thumbnailOfPixels(pixels.rgba, pixels.width, pixels.height) : pixels;
    }
    final source = ThumbnailSource(assetId: assetId, length: stat.size, modified: stat.modified);
    final cached = await _thumbnails.read(source, bucket);
    if (cached != null || _cancelled.contains(requestId)) {
      return cached;
    }
    return _dngQueue.run('$version|$bucket', requestId, () async {
      final thumbnail = await _linearDngThumbnail(file.path, facts, bucket);
      if (thumbnail == null) {
        _markUndecodable(version);
        return _tile(bucket, label: label);
      }
      final write = _thumbnails.write(source, bucket, thumbnail);
      _writes.add(write);
      unawaited(write.whenComplete(() => _writes.remove(write)));
      return thumbnail;
    });
  }

  /// A thumbnail of the LinearRaw DNG at [path] covering a [box] by [box] square: its largest JPEG preview when it
  /// carries one at least that large and is upright as stored (the preview is stored as the image, the Orientation of
  /// the DNG applies to both), else the picture of the reader, which turns it; null when neither reads
  static Future<Uint8List?> _linearDngThumbnail(String path, DngFacts facts, int box) async {
    final preview = facts.preview;
    if (preview != null && facts.orientation == 1 && math.max(preview.width, preview.height) >= box) {
      try {
        final thumbnail = await renderThumbnail(await readDngPreviewOfFile(path, preview), box);
        if (thumbnail != null) {
          return thumbnail;
        }
      } on LinearDngException catch (error) {
        _log.fine('The preview of a DNG does not read: ${error.reason}');
      }
    }
    try {
      final pixels = await decodeLinearDngFile(
        path,
        maxSide: linearDngSide(facts, width: box, height: box),
      );
      return await thumbnailOfPixels(pixels.rgba, pixels.width, pixels.height);
    } on LinearDngException catch (error) {
      _log.info('A LinearRaw DNG of the library does not decode: ${error.reason}');
      return null;
    }
  }

  /// The picture of the LinearRaw DNG at [path] [side] pixels on its long side, for a viewer: one at a time, the last
  /// one kept a while; null when the request was cancelled before its turn, or the file does not decode
  Future<TiffPixels?> _linearDngPicture(String path, String version, int side, int requestId) async {
    final key = '$version|$side';
    final last = _lastDng;
    if (last != null && last.key == key) {
      return last.pixels;
    }
    final turn = Completer<void>();
    final previous = _dngViewerTurn;
    _dngViewerTurn = turn.future;
    try {
      await previous;
      final kept = _lastDng;
      if (kept != null && kept.key == key) {
        return kept.pixels;
      }
      if (_cancelled.contains(requestId)) {
        return null;
      }
      final pixels = await decodeLinearDngFile(path, maxSide: side);
      _lastDng = (key: key, pixels: pixels);
      _lastDngTimer?.cancel();
      _lastDngTimer = Timer(linearDngKeep, () => _lastDng = null);
      return pixels;
    } on LinearDngException catch (error) {
      _log.info('A LinearRaw DNG of the library does not decode: ${error.reason}');
      _markUndecodable(version);
      return null;
    } finally {
      turn.complete();
    }
  }

  /// A thumbnail of the TIFF [bytes] covering a [box] by [box] square, decoded by the Dart decoder in its turns (the tiles
  /// after the photos of the viewers); null when it does not decode or is a camera raw file
  static Future<Uint8List?> _tiffThumbnail(Uint8List bytes, int box) async {
    try {
      final (pixels, _) = await decodeTiffFitting(() async => bytes, cover: box, work: TiffWork.tile);
      return await thumbnailOfPixels(pixels.rgba, pixels.width, pixels.height);
    } on TiffDecodeException catch (error) {
      _log.fine('A TIFF of the library does not decode: ${error.reason}');
      return null;
    } on TiffDecodeCancelled {
      return null;
    }
  }

  /// A frame of the video [file] covering a [box] by [box] square, from the thumbnail cache or grabbed once; the film
  /// tile without a frame grab or when the video gives no frame. Any request of a video, the larger ones too, gets a
  /// thumbnail: the viewer shows it until the player shows the video.
  Future<Uint8List?> _videoImage(File file, String assetId, int requestId, int box) async {
    var grab = _videoFrame ?? _appVideoFrame;
    // An AV2 video: through the AV2 decoder, else its tile; never mpv, which has no decoder for it
    final av2 = isAv2VideoPath(file.path) && await readAv2HeadOfFile(file.path) != null;
    final label = av2 ? av2TileLabel : null;
    if (av2) {
      grab = _av2Frame ?? av2FrameGrab;
    }
    if (_cancelled.contains(requestId)) {
      return null;
    }
    if (grab == null) {
      return _tile(box, video: true, label: label);
    }
    final take = grab;
    final FileStat stat;
    try {
      // ignore: avoid_slow_async_io
      stat = await file.stat();
    } on FileSystemException {
      return null;
    }
    if (stat.type != FileSystemEntityType.file || _cancelled.contains(requestId)) {
      return null;
    }
    final version = '${file.path}|${stat.size}|${stat.modified.millisecondsSinceEpoch}';
    if (stat.size == 0 || _undecodable.contains(version)) {
      return _tile(box, video: true, label: label);
    }
    final source = ThumbnailSource(assetId: assetId, length: stat.size, modified: stat.modified);
    final cached = await _thumbnails.read(source, box);
    if (cached != null || _cancelled.contains(requestId)) {
      return cached;
    }
    return _videoQueue.run('$version|$box', requestId, () async {
      final Uint8List? frame;
      try {
        frame = await take(file.path, box);
      } on VideoFrameNotYet {
        // An AV2 video before its decoder is installed, or while AV2 videos are off: asked again next time
        return _tile(box, video: true, label: label);
      }
      if (frame == null || frame.isEmpty) {
        _undecodable.add(version);
        return _tile(box, video: true, label: label);
      }
      final write = _thumbnails.write(source, box, frame);
      _writes.add(write);
      unawaited(write.whenComplete(() => _writes.remove(write)));
      return frame;
    });
  }

  /// The tile for a video (with the word [label] for an AV2 video), or for a file of the [label] format the engine
  /// cannot show; made once per kind, word and size
  Future<Uint8List> _tile(int size, {bool video = false, String? label}) {
    final key = '$video|${label ?? ''}|$size';
    return _tiles.putIfAbsent(key, () async => _drawTile(key, size, label, video: video));
  }

  Future<Uint8List> _drawTile(String key, int size, String? label, {required bool video}) async {
    try {
      return await renderTile(
        size: size,
        icon: video ? Icons.movie_outlined : Icons.image_not_supported_outlined,
        label: label,
      );
    } catch (_) {
      // A failed drawing is tried again next time rather than kept
      // (the entry removed is this very drawing, whose failure the caller sees)
      _tiles.remove(key)?.ignore();
      rethrow;
    }
  }
}

/// A JPEG of a frame of the video at [path] covering a [box] by [box] square, null when it gives none
typedef VideoFrameGrab = Future<Uint8List?> Function(String path, int box);

/// The format of [path] as the tile shows it: its extension in capitals (HEIC, DNG), null without one
String? formatLabel(String path) {
  final extension = p.extension(path).replaceFirst('.', '').toUpperCase();
  if (extension.isEmpty) {
    return null;
  }
  return extension.length > 6 ? extension.substring(0, 6) : extension;
}

/// [pixels] copied into a malloc buffer, {pointer, width, height, rowBytes}: the decoded shape the image requests read,
/// then free with malloc.free (image_request.dart)
Map<String, int> decodedBuffer(TiffPixels pixels) {
  final pointer = malloc<Uint8>(pixels.rgba.length);
  pointer.asTypedList(pixels.rgba.length).setAll(0, pixels.rgba);
  return {'pointer': pointer.address, 'width': pixels.width, 'height': pixels.height, 'rowBytes': pixels.width * 4};
}

/// [bytes] copied into a malloc buffer, {pointer, length}: the encoded shape the image requests read, then free with
/// malloc.free (image_request.dart)
Map<String, int> encodedBuffer(Uint8List bytes) {
  final pointer = malloc<Uint8>(bytes.length);
  pointer.asTypedList(bytes.length).setAll(0, bytes);
  return {'pointer': pointer.address, 'length': bytes.length};
}
