import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:image/image.dart' as img;
import 'package:immich_mobile/desktop/library/local_image_codec.dart';
import 'package:immich_mobile/desktop/library/thumbnail_cache.dart';
import 'package:immich_mobile/desktop/platform/desktop_local_image_api.dart';
import 'package:immich_mobile/desktop/video/av2_playback.dart';
import 'package:immich_mobile/desktop/video/video_thumbnail_grabber.dart';
import 'package:immich_mobile/domain/services/linear_dng.dart' show DngFacts;
import 'package:immich_mobile/domain/services/tiff_photos.dart';
import 'package:path/path.dart' as p;

import '../../domain/services/linear_dng_fixture.dart';
import '../video/fake_playback_engine.dart';
import 'local_image_fixtures.dart';

/// The AV2 videos of the app as the thumbnails meet them: [refusal] says why a video does not play now (its decoder
/// not installed, AV2 videos off), else its companion serves it
class _Av2Gate extends Av2Playbacks {
  _Av2Gate(this.refusal)
    : super(companion: () async => null, runner: (_) => throw UnimplementedError(), enabled: () => true);

  final Exception? Function() refusal;

  @override
  Future<String> open(Av2Bytes bytes, {bool forThumbnail = false}) async {
    await bytes.close();
    final thrown = refusal();
    if (thrown != null) {
      throw thrown;
    }
    return 'http://127.0.0.1:50123/AbCdEfGhIjKlMnOp0123456789abcdef/video.y4m';
  }

  @override
  Future<void> release(String resource) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory library;
  late ThumbnailCache cache;
  late Map<String, File> files;
  late List<String> asked;
  late List<DesktopLocalImageApi> made;
  var nextRequest = 1000;

  DesktopLocalImageApi api({int concurrentDecodes = 3, bool tiffInDart = false}) {
    final images = DesktopLocalImageApi(
      fileForAsset: (id) async {
        asked.add(id);
        return files[id];
      },
      thumbnails: cache,
      concurrentDecodes: concurrentDecodes,
      tiffInDart: tiffInDart,
    );
    made.add(images);
    return images;
  }

  /// The bytes of an encoded answer, the buffer freed with malloc as the image request does
  Uint8List takeEncoded(Map<String, int>? answer) {
    expect(answer, isNotNull);
    expect(answer!.keys.toSet(), {'pointer', 'length'}, reason: 'the encoded shape LocalImageRequest reads');
    final pointer = Pointer<Uint8>.fromAddress(answer['pointer']!);
    final bytes = Uint8List.fromList(pointer.asTypedList(answer['length']!));
    malloc.free(pointer);
    return bytes;
  }

  Future<ui.Image> decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  }

  Future<ui.Color> pixel(ui.Image image, int x, int y) async {
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final offset = (y * image.width + x) * 4;
    return ui.Color.fromARGB(255, data.getUint8(offset), data.getUint8(offset + 1), data.getUint8(offset + 2));
  }

  Future<Uint8List> pngOf(int width, int height) async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      ui.Paint()..color = const ui.Color(0xFF208040),
    );
    final image = await recorder.endRecording().toImage(width, height);
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    image.dispose();
    return png.buffer.asUint8List();
  }

  File put(String id, String name, List<int> bytes) {
    final file = File(p.join(library.path, name))..writeAsBytesSync(bytes);
    files[id] = file;
    return file;
  }

  Future<Map<String, int>?> request(
    DesktopLocalImageApi api,
    String id, {
    int width = 320,
    int height = 320,
    bool isVideo = false,
    bool preferEncoded = false,
    int? requestId,
  }) => api.requestImage(
    id,
    requestId: requestId ?? nextRequest++,
    width: width,
    height: height,
    isVideo: isVideo,
    preferEncoded: preferEncoded,
  );

  setUp(() {
    root = Directory.systemTemp.createTempSync('immuch360-local-images');
    library = Directory(p.join(root.path, 'library'))..createSync();
    cache = ThumbnailCache(directory: () async => Directory(p.join(root.path, 'thumbs')));
    files = {};
    asked = [];
    made = [];
  });

  tearDown(() async {
    // A thumbnail written in the background may still be open when a test ends, and Windows refuses to delete an
    // open file: the folder goes once every write is done
    await Future.wait([for (final images in made) images.idle()]);
    root.deleteSync(recursive: true);
  });

  group('thumbnails', () {
    test('a photo turned by its EXIF orientation is cut to cover the box, upright', () async {
      put('f1', 'turned.jpg', rotatedJpeg);
      final images = api();

      final thumbnail = await decode(takeEncoded(await request(images, 'f1')));

      // 400 by 800 once turned, scaled by 0.8 to cover 320 by 320
      expect((thumbnail.width, thumbnail.height), (320, 640));
      final top = await pixel(thumbnail, 160, 40);
      final bottom = await pixel(thumbnail, 160, 600);
      expect(top.r, greaterThan(0.6), reason: 'red on top');
      expect(top.b, lessThan(0.4));
      expect(bottom.b, greaterThan(0.6), reason: 'blue below');
      expect(bottom.r, lessThan(0.4));
      thumbnail.dispose();
      await images.idle();
    });

    test('is made once, then read from the cache folder', () async {
      put('f1', 'green.png', await pngOf(640, 480));
      final images = api();

      final first = takeEncoded(await request(images, 'f1'));
      await images.idle();
      final cached = Directory(p.join(root.path, 'thumbs'))
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith(ThumbnailCache.extension))
          .toList();
      expect(cached, hasLength(1));
      expect(cached.single.readAsBytesSync(), first);
      expect(sniffImageFormat(first), SniffedFormat.jpeg, reason: 'an opaque picture is kept as a JPEG');

      // What the cache holds is what comes back, without decoding the file again
      final marker = await pngOf(7, 5);
      cached.single.writeAsBytesSync(marker);
      expect(takeEncoded(await request(images, 'f1')), marker);
    });

    test('a file edited in place gets a new thumbnail', () async {
      final file = put('f1', 'green.png', await pngOf(640, 480));
      final images = api();
      takeEncoded(await request(images, 'f1'));
      await images.idle();

      file.writeAsBytesSync(await pngOf(500, 500));
      file.setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
      final again = await decode(takeEncoded(await request(images, 'f1')));
      expect((again.width, again.height), (320, 320));
      again.dispose();
    });

    test('a picture with transparency keeps it: a PNG rather than a JPEG', () async {
      final recorder = ui.PictureRecorder();
      // A green square in the middle of a transparent 600 by 600 picture
      ui.Canvas(
        recorder,
      ).drawRect(const ui.Rect.fromLTWH(200, 200, 200, 200), ui.Paint()..color = const ui.Color(0xFF208040));
      final drawn = await recorder.endRecording().toImage(600, 600);
      final png = (await drawn.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      drawn.dispose();
      put('t1', 'logo.png', png);
      final images = api();

      final bytes = takeEncoded(await request(images, 't1'));
      expect(sniffImageFormat(bytes), SniffedFormat.png);
      final thumbnail = await decode(bytes);
      final corner = (await thumbnail.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
      expect(corner.getUint8(3), 0, reason: 'the corner stays transparent');
      thumbnail.dispose();
      await images.idle();
    });

    test('the 1024 bucket serves the boxes above the timeline tiles', () async {
      put('f1', 'panorama.png', await pngOf(2560, 1280));
      final images = api();
      final thumbnail = await decode(takeEncoded(await request(images, 'f1', width: 600, height: 400)));
      // Scaled by 0.8 to cover 1024 by 1024
      expect((thumbnail.width, thumbnail.height), (2048, 1024));
      thumbnail.dispose();
      await images.idle();
    });
  });

  group('the file itself', () {
    test('for an unsized request, a large box and an animated image', () async {
      put('f1', 'turned.jpg', rotatedJpeg);
      final images = api();
      expect(takeEncoded(await request(images, 'f1', width: 0, height: 0)), rotatedJpeg);
      expect(takeEncoded(await request(images, 'f1', width: 3200, height: 2000)), rotatedJpeg);
      expect(takeEncoded(await request(images, 'f1', preferEncoded: true)), rotatedJpeg);
      expect(Directory(p.join(root.path, 'thumbs')).existsSync(), isFalse, reason: 'nothing cached for these');
    });
  });

  group('video frames', () {
    DesktopLocalImageApi withFrames(Future<Uint8List?> Function(String path, int box) grab) =>
        DesktopLocalImageApi(fileForAsset: (id) async => files[id], thumbnails: cache, videoFrame: grab);

    test('a video gets a frame of itself, grabbed once and then read from the thumbnail cache', () async {
      final frame = await pngOf(64, 36);
      final file = put('v1', 'clip.mp4', [0, 1, 2, 3]);
      final grabs = <(String, int)>[];
      final images = withFrames((path, box) async {
        grabs.add((path, box));
        return frame;
      });

      expect(takeEncoded(await request(images, 'v1', isVideo: true)), frame);
      await images.idle();
      expect(takeEncoded(await request(images, 'v1', isVideo: true)), frame);
      expect(grabs, [(file.path, 320)], reason: 'the second time from the cache');

      // The viewer's larger request gets the frame of the largest box
      expect(takeEncoded(await request(images, 'v1', isVideo: true, width: 0, height: 0)), frame);
      expect(grabs.last, (file.path, 1024));
      await images.idle();
    });

    test('an AV2 video asked for before its decoder is installed, or while AV2 videos are off, gets the film tile, '
        'then its frame once it can: it is not taken for a file without one', () async {
      final frame = await pngOf(64, 36);
      put('v1', 'phare.ivf', [0, 1, 2, 3]);
      final players = FakePlayers(
        onCreate: (engine) => engine
          ..autoLoad = const Duration(seconds: 10)
          ..frame = frame,
      );
      Exception? refusal = const Av2DecoderMissing();
      final grabber = VideoThumbnailGrabber(pool: players.pool, av2: () => _Av2Gate(() => refusal));
      final images = withFrames(
        (path, box) =>
            grabber.grab(path, time: DesktopLocalImageApi.videoFrameTime, box: (width: box, height: box, cover: true)),
      );
      // The order of the owner's test of the AV2 videos: the folder opened, then a video played (plan, 6.3)
      final before = takeEncoded(await request(images, 'v1', isVideo: true));
      expect(before, isNot(frame));
      expect(players.made, isEmpty, reason: 'nothing to grab, nothing downloaded');
      refusal = const Av2TurnedOff();
      expect(takeEncoded(await request(images, 'v1', isVideo: true)), before);
      // The first playback installed the decoder, AV2 videos on
      refusal = null;
      expect(takeEncoded(await request(images, 'v1', isVideo: true)), frame);
      await images.idle();
    });

    test('a video that gives no frame gets the film tile, and is not grabbed again in the session', () async {
      put('v1', 'broken.mp4', [0, 1, 2, 3]);
      var grabs = 0;
      final images = withFrames((path, box) async {
        grabs++;
        return null;
      });
      final tile = takeEncoded(await request(images, 'v1', isVideo: true));
      expect(sniffImageFormat(tile), SniffedFormat.png);
      takeEncoded(await request(images, 'v1', isVideo: true));
      expect(grabs, 1);
      expect(Directory(p.join(root.path, 'thumbs')).existsSync(), isFalse, reason: 'tiles are not cached on disk');
    });
  });

  group('AV2 videos', () {
    final av2 = File('test/fixtures/av2/av2-256x144-8bit.ivf').readAsBytesSync();
    final obu = File('test/fixtures/av2/av2-256x144-10bit.obu').readAsBytesSync();
    final av1 = File('test/fixtures/av2/av1-256x144-8bit.ivf').readAsBytesSync();

    setUp(() => DesktopLocalImageApi.av2FrameGrab = null);
    tearDown(() => DesktopLocalImageApi.av2FrameGrab = null);

    test('are never handed to mpv: before the decoder, the film tile says AV2, the same for every AV2 video', () async {
      put('a1', 'clip.ivf', av2);
      put('a2', 'clip.obu', obu);
      put('v1', 'one.mp4', [0, 1, 2]);
      final grabbed = <String>[];
      final images = DesktopLocalImageApi(
        fileForAsset: (id) async => files[id],
        thumbnails: cache,
        videoFrame: (path, box) async {
          grabbed.add(path);
          return null;
        },
      );

      final tile = takeEncoded(await request(images, 'a1', isVideo: true));
      expect(takeEncoded(await request(images, 'a2', isVideo: true)), tile);
      expect(grabbed, isEmpty, reason: 'mpv has no decoder for AV2');
      final film = takeEncoded(await request(images, 'v1', isVideo: true));
      expect(film, isNot(tile), reason: 'the word AV2 on the tile');
      expect(Directory(p.join(root.path, 'thumbs')).existsSync(), isFalse, reason: 'tiles are not cached on disk');
    });

    test('once the decoder is installed, a frame through it, kept in the thumbnail cache', () async {
      final frame = await pngOf(64, 36);
      final file = put('a1', 'clip.ivf', av2);
      final grabs = <(String, int)>[];
      DesktopLocalImageApi.av2FrameGrab = (path, box) async {
        grabs.add((path, box));
        return frame;
      };
      final images = DesktopLocalImageApi(
        fileForAsset: (id) async => files[id],
        thumbnails: cache,
        videoFrame: (path, box) async => fail('mpv asked for an AV2 video'),
      );
      expect(takeEncoded(await request(images, 'a1', isVideo: true)), frame);
      await images.idle();
      expect(takeEncoded(await request(images, 'a1', isVideo: true)), frame);
      expect(grabs, [(file.path, 320)]);
    });

    test('an AV2 video the decoder gives no frame of keeps the AV2 tile', () async {
      put('a1', 'clip.ivf', av2);
      put('a2', 'other.ivf', av2);
      final images = DesktopLocalImageApi(
        fileForAsset: (id) async => files[id],
        thumbnails: cache,
        av2Frame: (path, box) async => path.endsWith('other.ivf') ? null : await pngOf(8, 8),
      );
      final tile = takeEncoded(await request(images, 'a2', isVideo: true));
      DesktopLocalImageApi.av2FrameGrab = null;
      final before = DesktopLocalImageApi(fileForAsset: (id) async => files[id], thumbnails: cache);
      expect(takeEncoded(await request(before, 'a2', isVideo: true)), tile);
      await images.idle();
    });

    test('an IVF of AV1 is a video as any other', () async {
      final file = put('v1', 'av1.ivf', av1);
      final grabbed = <String>[];
      final images = DesktopLocalImageApi(
        fileForAsset: (id) async => files[id],
        thumbnails: cache,
        videoFrame: (path, box) async {
          grabbed.add(path);
          return null;
        },
      );
      takeEncoded(await request(images, 'v1', isVideo: true));
      expect(grabbed, [file.path]);
    });
  });

  group('tiles', () {
    test('a video gets the film tile at the size of its bucket, the same for every video', () async {
      put('v1', 'one.mp4', [0, 1, 2]);
      put('v2', 'two.mov', [3, 4, 5]);
      final images = api();

      final first = takeEncoded(await request(images, 'v1', isVideo: true));
      final second = takeEncoded(await request(images, 'v2', isVideo: true));
      expect(second, first);
      final tile = await decode(first);
      expect((tile.width, tile.height), (320, 320));
      tile.dispose();

      final large = await decode(takeEncoded(await request(images, 'v1', isVideo: true, width: 0, height: 0)));
      expect((large.width, large.height), (1024, 1024));
      large.dispose();
    });

    test('a file the engine cannot decode gets the tile of its format, for thumbnails and originals', () async {
      put('h1', 'IMG_0001.HEIC', fakeHeic);
      final images = api();

      final thumbnail = takeEncoded(await request(images, 'h1'));
      expect(sniffImageFormat(thumbnail), SniffedFormat.png);
      final original = await decode(takeEncoded(await request(images, 'h1', width: 0, height: 0)));
      expect((original.width, original.height), (1024, 1024));
      original.dispose();
      await images.idle();
      expect(Directory(p.join(root.path, 'thumbs')).existsSync(), isFalse, reason: 'tiles are not cached on disk');
    });

    test('a TIFF on Linux: its thumbnail by the Dart decoder, kept in the cache; its file for the viewers', () async {
      final tiff = File('test/fixtures/tiff/rgb8_lzw_pred.tif').readAsBytesSync();
      final head = readTiffHead(tiff)!;
      put('t1', 'scan.tif', tiff);
      final images = api(tiffInDart: true);

      final encoded = takeEncoded(await request(images, 't1', width: 64, height: 64));
      expect(sniffImageFormat(encoded), SniffedFormat.jpeg, reason: 'an opaque TIFF is kept as a JPEG');
      final thumbnail = await decode(encoded);
      final short = math.min(head.width, head.height);
      // The bucket of a 64 pixel box is 320: the thumbnail covers it, never enlarged
      expect(math.min(thumbnail.width, thumbnail.height), math.min(short, 320));
      thumbnail.dispose();
      await images.idle();
      final cached = Directory(
        p.join(root.path, 'thumbs'),
      ).listSync(recursive: true).whereType<File>().where((file) => file.path.endsWith(ThumbnailCache.extension));
      expect(cached, hasLength(1));

      // An unsized request (the viewers, LocalTiffImageRequest): the file as it is
      expect(takeEncoded(await request(images, 't1', width: 0, height: 0, preferEncoded: true)), tiff);
    });

    test('a TIFF with transparency on Linux keeps it: a PNG of the picture, not the tile', () async {
      // 64 by 32, its alpha from 0 to 255 (make_tiffs.py); the tile of a bucket is square and opaque, a PNG too
      put('t2', 'alpha.tif', File('test/fixtures/tiff/rgba8_deflate_pred.tif').readAsBytesSync());
      final images = api(tiffInDart: true);
      final encoded = takeEncoded(await request(images, 't2', width: 64, height: 64));
      expect(sniffImageFormat(encoded), SniffedFormat.png);
      final thumbnail = await decode(encoded);
      expect(thumbnail.width, 2 * thumbnail.height, reason: 'the shape of the picture, not the square tile');
      final pixels = (await thumbnail.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
      expect(pixels.getUint8(3), lessThan(255), reason: 'the corner of the picture is partly transparent');
      thumbnail.dispose();
      await images.idle();
    });

    test('a camera raw file built on TIFF keeps its tile on Linux, by its name or by its tags', () async {
      final tiff = File('test/fixtures/tiff/rgb8_lzw_pred.tif').readAsBytesSync();
      put('r1', 'DSC_0001.NEF', tiff);
      put('r2', 'renamed.tif', _dngStructure());
      final images = api(tiffInDart: true);
      for (final id in ['r1', 'r2']) {
        final tile = await decode(takeEncoded(await request(images, id, width: 64, height: 64)));
        expect((tile.width, tile.height), (320, 320), reason: '$id: the tile of its bucket');
        tile.dispose();
      }
      await images.idle();
    }, skip: Platform.isLinux ? false : 'the engine of this system reads a TIFF under a raw name itself');

    test('a TIFF elsewhere goes to the engine, as before: a tile where the engine reads no TIFF', () async {
      put('t3', 'scan.tif', File('test/fixtures/tiff/rgb8_lzw_pred.tif').readAsBytesSync());
      final images = api();
      final original = takeEncoded(await request(images, 't3', width: 0, height: 0, preferEncoded: true));
      // The engine of Windows (WIC) and macOS (Core Graphics) reads it: the file itself; Linux's reads no TIFF: the
      // tile of the largest bucket
      expect(sniffImageFormat(original), Platform.isLinux ? SniffedFormat.png : SniffedFormat.tiff);
      await images.idle();
    });

    test('an empty file gets a tile too', () async {
      put('e1', 'empty.jpg', const []);
      expect(sniffImageFormat(takeEncoded(await request(api(), 'e1'))), SniffedFormat.png);
    });

    test('labels are the extensions in capitals', () {
      expect(formatLabel(r'C:\Photos\IMG_0001.heic'), 'HEIC');
      expect(formatLabel('/photos/raw.dng'), 'DNG');
      expect(formatLabel('/photos/no_extension'), isNull);
    });
  });

  group('LinearRaw DNG', () {
    // 64 x 32, its four quadrants of known colours (see linear_dng_fixture.dart), the camera values linear sRGB
    Uint8List quadrantsDng({int photometric = 34892}) => buildLinearDng(
      samples: (x, y) => [
        for (final value in [
          [0.5, 0.2, 0.1],
          [0.1, 0.4, 0.2],
          [0.05, 0.1, 0.6],
          [0.18, 0.18, 0.18],
        ][(y < 16 ? 0 : 2) + (x < 32 ? 0 : 1)])
          (value * 16383).round(),
      ],
      colorMatrix: srgbColorMatrix,
      neutral: const [1, 1, 1],
      baselineExposure: 0,
      photometric: photometric,
    );

    /// The pixels of a decoded answer, the buffer freed with malloc as the image request does
    (int, int, Uint8List) takeDecoded(Map<String, int>? answer) {
      expect(answer, isNotNull);
      expect(answer!.keys.toSet(), {'pointer', 'width', 'height', 'rowBytes'}, reason: 'the decoded shape');
      final pointer = Pointer<Uint8>.fromAddress(answer['pointer']!);
      final rgba = Uint8List.fromList(pointer.asTypedList(answer['rowBytes']! * answer['height']!));
      malloc.free(pointer);
      return (answer['width']!, answer['height']!, rgba);
    }

    void expectNear(ui.Color colour, List<int> rgb) {
      expect((colour.r * 255 - rgb[0]).abs(), lessThan(10), reason: '$colour against $rgb');
      expect((colour.g * 255 - rgb[1]).abs(), lessThan(10), reason: '$colour against $rgb');
      expect((colour.b * 255 - rgb[2]).abs(), lessThan(10), reason: '$colour against $rgb');
    }

    test('a LinearRaw DNG gets a thumbnail in its colours, kept in the cache, not the tile of its format', () async {
      put('l1', 'IMG_20261015_152835_00_001_PureShot.dng', quadrantsDng());
      final images = api();
      final encoded = takeEncoded(await request(images, 'l1', width: 64, height: 64));
      expect(sniffImageFormat(encoded), SniffedFormat.jpeg, reason: 'a picture, not the PNG tile of DNG');
      final thumbnail = await decode(encoded);
      expect((thumbnail.width, thumbnail.height), (64, 32), reason: 'its own shape, never enlarged');
      // sRGB of 0.5, 0.2, 0.1 and of 0.05, 0.1, 0.6
      expectNear(await pixel(thumbnail, 8, 8), [188, 124, 89]);
      expectNear(await pixel(thumbnail, 8, 24), [63, 89, 203]);
      thumbnail.dispose();
      await images.idle();
      final cached = Directory(
        p.join(root.path, 'thumbs'),
      ).listSync(recursive: true).whereType<File>().where((file) => file.path.endsWith(ThumbnailCache.extension));
      expect(cached, hasLength(1));
    });

    test('the viewers get its picture at the size they ask, decoded, never the file', () async {
      put('l2', 'pano.DNG', quadrantsDng());
      final images = api();
      final (width, height, rgba) = takeDecoded(await request(images, 'l2', width: 0, height: 0));
      expect((width, height), (64, 32));
      for (final (channel, value) in [188, 124, 89, 255].indexed) {
        expect((rgba[channel] - value).abs(), lessThanOrEqualTo(3), reason: 'channel $channel of the top left pixel');
      }
      final (smallWidth, smallHeight, _) = takeDecoded(await request(images, 'l2', width: 1600, height: 1600));
      expect((smallWidth, smallHeight), (64, 32), reason: 'never enlarged');
    });

    test('a LinearRaw DNG over the 256 MiB a file is read whole gets its thumbnail and its picture', () async {
      final path = p.join(library.path, 'large_PureShot.dng');
      writeLargeLinearDng(path, width: 8192, height: 5500, top: const [8000, 2000, 1000]);
      expect(File(path).lengthSync(), greaterThan(DesktopLocalImageApi.maxImageBytes));
      files['l3'] = File(path);
      final images = api();
      final thumbnail = await decode(takeEncoded(await request(images, 'l3', width: 320, height: 320)));
      expect((thumbnail.width, thumbnail.height), (477, 320), reason: 'covering the box of its bucket');
      thumbnail.dispose();
      final (width, height, _) = takeDecoded(await request(images, 'l3', width: 2048, height: 1024));
      expect((width, height), (2048, 1375));
      await images.idle();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('its JPEG preview makes the thumbnail when as large as the bucket, unless the DNG is turned', () async {
      // The preview red, the image blue: which one made the thumbnail shows
      final red = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 640, height: 320)..clear(img.ColorRgb8(220, 20, 20)), quality: 95),
      );
      Uint8List blueDng({int orientation = 1}) => buildLinearDng(
        samples: (_, _) => const [819, 1638, 9830],
        colorMatrix: srgbColorMatrix,
        neutral: const [1, 1, 1],
        baselineExposure: 0,
        orientation: orientation,
        previewJpeg: red,
        previewWidth: 640,
        previewHeight: 320,
      );
      put('l5', 'preview.dng', blueDng());
      put('l6', 'turned.dng', blueDng(orientation: 6));
      final images = api();
      final fromPreview = await decode(takeEncoded(await request(images, 'l5', width: 64, height: 64)));
      expectNear(await pixel(fromPreview, 4, 4), [220, 20, 20]);
      fromPreview.dispose();
      // Turned a quarter: the preview is not, the reader turns the image
      final fromReader = await decode(takeEncoded(await request(images, 'l6', width: 64, height: 64)));
      expect(fromReader.height, greaterThan(fromReader.width), reason: 'upright');
      expectNear(await pixel(fromReader, 4, 4), [63, 89, 203]);
      fromReader.dispose();
      await images.idle();
    });

    test('a DNG of sensor data keeps its path: the tile where the engine reads none', () async {
      put('l4', 'mosaic.dng', quadrantsDng(photometric: 32803));
      final images = api();
      final tile = takeEncoded(await request(images, 'l4', width: 64, height: 64));
      expect(sniffImageFormat(tile), SniffedFormat.png);
      final image = await decode(tile);
      expect((image.width, image.height), (320, 320), reason: 'the tile of its bucket');
      image.dispose();
      await images.idle();
    }, skip: Platform.isLinux ? false : 'the engine of this system may read the DNG itself');

    test('of each LinearRaw DNG a few facts are kept, never its head, and nothing once it does not decode', () async {
      // A head that weighs: an XMP of 1 MiB, a linearization table of 65536 entries, 4096 tiles
      put(
        'k1',
        'heavy_PureShot.dng',
        buildLinearDng(
          width: 64,
          height: 64,
          tile: 1,
          samples: (_, _) => const [819, 1638, 9830],
          xmp: 'x' * (1024 * 1024 - 1),
          extraFields: [DngField(50712, 3, List<int>.generate(65536, (value) => value))],
        ),
      );
      // A head the reader takes, over a strip that does not inflate
      put(
        'k2',
        'damaged_PureShot.dng',
        buildLinearDng(
          samples: (_, _) => const [1, 2, 3],
          deflate: true,
          rawBlocks: [Uint8List.fromList(List.filled(200, 0x55))],
        ),
      );
      final images = api();
      final thumbnail = await decode(takeEncoded(await request(images, 'k1', width: 64, height: 64)));
      expect((thumbnail.width, thumbnail.height), (64, 64));
      thumbnail.dispose();
      final kept = images.dngHeadsKept;
      expect(kept, hasLength(1));
      expect(kept.values.single, isA<DngFacts>(), reason: 'a few numbers, not the head: ${kept.values.single}');
      expect((kept.values.single! as DngFacts).uprightWidth, 64);

      final tile = takeEncoded(await request(images, 'k2', width: 64, height: 64));
      expect(sniffImageFormat(tile), SniffedFormat.png, reason: 'the tile of its format');
      expect(
        images.dngHeadsKept.keys.where((version) => version.contains('damaged_PureShot')),
        isEmpty,
        reason: 'let go once marked as a file that does not decode',
      );
      expect(sniffImageFormat(takeEncoded(await request(images, 'k2', width: 64, height: 64))), SniffedFormat.png);
      await images.idle();
    });
  });

  group('nothing to show', () {
    test('an asset without a file, or a file gone since', () async {
      final images = api();
      expect(await request(images, 'unknown'), isNull);
      put('g1', 'gone.jpg', rotatedJpeg).deleteSync();
      expect(await request(images, 'g1'), isNull);
      expect(await request(images, 'g1', width: 0, height: 0), isNull);
    });

    test('a file that cannot be read is no image rather than an error', () async {
      // A folder where the library had a file: the stat says it is no file
      files['d1'] = File(library.path);
      expect(await request(api(), 'd1'), isNull);
    });
  });

  group('cancelling', () {
    test('a request cancelled before its answer gets null and no buffer', () async {
      put('f1', 'turned.jpg', rotatedJpeg);
      final images = api();
      final answer = request(images, 'f1', requestId: 1);
      await images.cancelRequest(1);
      expect(await answer, isNull);
    });

    test('cancelling a request that already ended changes nothing for the next one with that id', () async {
      put('f1', 'turned.jpg', rotatedJpeg);
      final images = api();
      takeEncoded(await request(images, 'f1', requestId: 7));
      await images.cancelRequest(7);
      takeEncoded(await request(images, 'f1', requestId: 7));
      await images.idle();
    });
  });

  group('JPEG thumbnails', () {
    Uint8List pixels(int width, int height, {int alpha = 0xFF}) {
      final rgba = Uint8List(width * height * 4);
      for (var index = 0; index < rgba.length; index += 4) {
        rgba
          ..[index] = 0x20
          ..[index + 1] = 0x80
          ..[index + 2] = 0x40
          ..[index + 3] = alpha;
      }
      return rgba;
    }

    test('an opaque picture becomes a JPEG of its size and colour', () async {
      final jpeg = opaqueJpeg(pixels(40, 30), 40, 30)!;
      expect(sniffImageFormat(jpeg), SniffedFormat.jpeg);
      final image = await decode(jpeg);
      expect((image.width, image.height), (40, 30));
      final colour = await pixel(image, 20, 15);
      expect((colour.r * 255 - 0x20).abs(), lessThan(8));
      expect((colour.g * 255 - 0x80).abs(), lessThan(8));
      expect((colour.b * 255 - 0x40).abs(), lessThan(8));
      image.dispose();
    });

    test('a pixel that is not fully opaque, or pixels that do not match the size, give none', () {
      final rgba = pixels(4, 4);
      rgba[4 * 7 + 3] = 0xFE;
      expect(opaqueJpeg(rgba, 4, 4), isNull);
      expect(opaqueJpeg(pixels(4, 4, alpha: 0), 4, 4), isNull);
      expect(opaqueJpeg(pixels(4, 4), 5, 4), isNull);
    });

    test('pixels starting inside a larger buffer are read from their start', () {
      final whole = Uint8List(16 + 8 * 8 * 4)..setAll(16, pixels(8, 8));
      final view = Uint8List.sublistView(whole, 16);
      expect(sniffImageFormat(opaqueJpeg(view, 8, 8)!), SniffedFormat.jpeg);
    });
  });

  test('cover sizes scale by the larger ratio and never enlarge', () {
    expect(coverSize(800, 400, 320), (640, 320));
    expect(coverSize(400, 800, 320), (320, 640));
    expect(coverSize(300, 200, 320), (300, 200));
    expect(coverSize(10000, 1000, 320), (3200, 320));
    expect(coverSize(0, 0, 320), (0, 0));
  });

  test('the thumbhash answer keeps the decoded shape of the phones', () async {
    final answer = await api().getThumbhash('1QcSHQRnh493V4dIh4eXh1h4kJUI');
    expect(answer.keys.toSet(), {'pointer', 'width', 'height', 'rowBytes'});
    expect(answer['rowBytes'], answer['width']! * 4);
    malloc.free(Pointer<Uint8>.fromAddress(answer['pointer']!));
  });
}

/// A TIFF whose tags say DNG (DNGVersion), with a tiny RGB image, under any name
Uint8List _dngStructure() {
  const fields = <(int, int, int)>[
    (256, 3, 4),
    (257, 3, 2),
    (258, 3, 8),
    (259, 3, 1),
    (262, 3, 2),
    (273, 4, 0),
    (277, 3, 3),
    (278, 3, 2),
    (279, 4, 24),
    (50706, 4, 0x01040000),
  ];
  final dataAt = 8 + 2 + fields.length * 12 + 4;
  final out = ByteData(dataAt + 24)
    ..setUint8(0, 0x49)
    ..setUint8(1, 0x49)
    ..setUint16(2, 42, Endian.little)
    ..setUint32(4, 8, Endian.little)
    ..setUint16(8, fields.length, Endian.little);
  for (var index = 0; index < fields.length; index++) {
    final (tag, type, value) = fields[index];
    final at = 10 + index * 12;
    out
      ..setUint16(at, tag, Endian.little)
      ..setUint16(at + 2, type, Endian.little)
      ..setUint32(at + 4, 1, Endian.little);
    final written = tag == 273 ? dataAt : value;
    if (type == 3) {
      out.setUint16(at + 8, written, Endian.little);
    } else {
      out.setUint32(at + 8, written, Endian.little);
    }
  }
  return out.buffer.asUint8List();
}
