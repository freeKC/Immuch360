import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/linear_dng.dart';
import 'package:immich_mobile/domain/services/spherical_probe.dart' show ByteRangeReader;
import 'package:immich_mobile/domain/services/tiff_decoder.dart' show TiffPixels;
import 'package:path/path.dart' as p;

import 'linear_dng_fixture.dart';

/// The sRGB value (0 to 255) of a linear value, as IEC 61966-2-1 gives it
int srgb(double linear) {
  final value = linear.clamp(0.0, 1.0);
  final encoded = value <= 0.0031308 ? 12.92 * value : 1.055 * math.pow(value, 1 / 2.4) - 0.055;
  return (encoded * 255).round();
}

/// A reader over [bytes] that counts what it reads, and never more than [largest] bytes at once
ByteRangeReader countingReader(Uint8List bytes, List<int> reads) => (offset, length) async {
  reads.add(length);
  return Uint8List.sublistView(bytes, math.min(offset, bytes.length), math.min(bytes.length, offset + length));
};

Future<TiffPixels> decode(Uint8List bytes, {int maxSide = 4096}) =>
    decodeLinearDng(countingReader(bytes, []), bytes.length, maxSide: maxSide);

List<int> rgbAt(TiffPixels pixels, int x, int y) {
  final at = (y * pixels.width + x) * 4;
  return [pixels.rgba[at], pixels.rgba[at + 1], pixels.rgba[at + 2]];
}

void expectRgb(List<int> actual, List<int> expected, {int tolerance = 2, String? reason}) {
  for (var channel = 0; channel < 3; channel++) {
    expect(
      (actual[channel] - expected[channel]).abs(),
      lessThanOrEqualTo(tolerance),
      reason: '${reason ?? ''} $actual against $expected',
    );
  }
}

// Four quadrants of known linear values (white 16383): red-ish, green-ish, blue-ish and a mid grey
const white = 16383;
const quadrants = [
  [0.5, 0.2, 0.1],
  [0.1, 0.4, 0.2],
  [0.05, 0.1, 0.6],
  [0.18, 0.18, 0.18],
];

List<int> quadrantSamples(int x, int y, {int width = 64, int height = 32, int top = white}) {
  final index = (y < height ~/ 2 ? 0 : 2) + (x < width ~/ 2 ? 0 : 1);
  return [for (final value in quadrants[index]) (value * top).round()];
}

/// A DNG whose camera values are linear sRGB: the expected colours are the sRGB curve of the samples
Uint8List srgbCameraDng({
  bool bigEndian = false,
  int bits = 16,
  int? tile,
  int? rowsPerStrip,
  bool deflate = false,
  int predictor = 1,
  int orientation = 1,
  int width = 64,
  int height = 32,
}) {
  final top = bits == 16 ? white : 255;
  return buildLinearDng(
    width: width,
    height: height,
    samples: (x, y) => quadrantSamples(x, y, width: width, height: height, top: top),
    bigEndian: bigEndian,
    bits: bits,
    tile: tile,
    rowsPerStrip: rowsPerStrip,
    deflate: deflate,
    predictor: predictor,
    orientation: orientation,
    colorMatrix: srgbColorMatrix,
    neutral: const [1, 1, 1],
    white: top,
    baselineExposure: 0,
  );
}

List<int> expectedQuadrant(int index) => [for (final value in quadrants[index]) srgb(value)];

void main() {
  group('the head', () {
    test('of a PureShot DNG of an Insta360 X3: LinearRaw, its size, camera, date, colour tags and XMP', () async {
      final dng = buildLinearDng(
        samples: (x, y) => quadrantSamples(x, y),
        xmp: '<x:xmpmeta><rdf:Description GPano:ProjectionType="equirectangular"/></x:xmpmeta>',
      );
      final head = (await readDngHead(countingReader(dng, []), dng.length))!;
      expect(head.isLinearRaw, isTrue);
      expect(head.refusal, isNull);
      expect((head.uprightWidth, head.uprightHeight), (64, 32));
      expect(head.cameraModel, 'Insta360 X3');
      expect(head.make, 'Arashi Vision');
      expect(head.dateTimeOriginal, '2026:10:15 15:28:38');
      expect(head.offsetTimeOriginal, '+01:00');
      expect(head.baselineExposure, closeTo(0.5, 1e-6));
      expect(head.whiteLevel, [16383, 16383, 16383]);
      expect(head.asShotNeutral![0], closeTo(0.528584, 1e-6));
      expect(head.xmp, contains('equirectangular'));
      expect(head.previews, isEmpty);
    });

    test('its JPEG preview: where it is and its size', () async {
      final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(60, 0), 0xFF, 0xD9]);
      final dng = buildLinearDng(
        samples: (x, y) => quadrantSamples(x, y),
        previewJpeg: jpeg,
        previewWidth: 640,
        previewHeight: 320,
      );
      final head = (await readDngHead(countingReader(dng, []), dng.length))!;
      expect(head.previews, hasLength(1));
      final preview = head.previews.single;
      expect((preview.width, preview.height, preview.length), (640, 320, jpeg.length));
      expect(Uint8List.sublistView(dng, preview.offset, preview.offset + preview.length), jpeg);
      // The full size image is still the one of IFD0
      expect((head.width, head.height, head.isLinearRaw), (64, 32, true));
    });

    test('a preview that declares more than a preview takes is left aside, never read', () async {
      final huge = Uint8List(33 * 1024 * 1024)..setAll(0, const [0xFF, 0xD8, 0xFF, 0xE0]);
      final dng = buildLinearDng(
        samples: (x, y) => quadrantSamples(x, y),
        previewJpeg: huge,
        previewWidth: 640,
        previewHeight: 320,
      );
      final head = (await readDngHead(countingReader(dng, []), dng.length))!;
      expect(head.previews, isEmpty);
      expect(head.refusal, isNull, reason: 'the image itself is read');
    });

    test('a TIFF without DNGVersion, or no TIFF, is no DNG', () async {
      expect(await readDngHead(countingReader(Uint8List(64), []), 64), isNull);
      final jpegLike = Uint8List.fromList([0xFF, 0xD8, 0xFF, ...List.filled(64, 0)]);
      expect(await readDngHead(countingReader(jpegLike, []), jpegLike.length), isNull);
    });

    test('a DNG of sensor data (a colour filter array) is read but refused by the reader', () async {
      final dng = buildLinearDng(samples: (x, y) => quadrantSamples(x, y), photometric: 32803);
      final head = (await readDngHead(countingReader(dng, []), dng.length))!;
      expect(head.isLinearRaw, isFalse);
      expect(head.refusal, contains('not LinearRaw'));
      await expectLater(decode(dng), throwsA(isA<LinearDngException>()));
    });
  });

  group('the colours', () {
    test('camera values that are linear sRGB come out as their sRGB values', () async {
      final pixels = await decode(srgbCameraDng());
      expect((pixels.width, pixels.height), (64, 32));
      expectRgb(rgbAt(pixels, 5, 5), expectedQuadrant(0));
      expectRgb(rgbAt(pixels, 60, 5), expectedQuadrant(1));
      expectRgb(rgbAt(pixels, 5, 30), expectedQuadrant(2));
      expectRgb(rgbAt(pixels, 60, 30), expectedQuadrant(3));
      expect(pixels.rgba[3], 255);
    });

    test('the matrix of the X3 keeps a neutral neutral: each row of camera to sRGB sums to 1', () async {
      final dng = buildLinearDng(samples: (x, y) => quadrantSamples(x, y));
      final head = (await readDngHead(countingReader(dng, []), dng.length))!;
      final colour = linearDngColour(head);
      for (var row = 0; row < 3; row++) {
        final sum = colour.matrix[row * 3] + colour.matrix[row * 3 + 1] + colour.matrix[row * 3 + 2];
        expect(sum, closeTo(1, 0.002));
      }
      expect(colour.neutral[1], 1);
    });

    test('a grey under the camera neutral of the X3 comes out grey, brightened by the baseline exposure', () async {
      // The camera values of a grey of 18 percent: the neutral times 0.18
      final grey = [for (final value in insta360Neutral) (value * 0.18 * white).round()];
      final pixels = await decode(buildLinearDng(samples: (_, _) => grey));
      final rgb = rgbAt(pixels, 10, 10);
      final expected = srgb(0.18 * math.sqrt2);
      expectRgb(rgb, [expected, expected, expected]);
    });

    test('a clipped highlight stays white rather than turning magenta', () async {
      final pixels = await decode(buildLinearDng(samples: (_, _) => const [white, white, white]));
      expectRgb(rgbAt(pixels, 0, 0), const [255, 255, 255], tolerance: 0);
    });

    test('the black level is taken off and the white level scaled to 1', () async {
      final dng = buildLinearDng(
        samples: (_, _) => const [512 + 1023, 512 + 1023, 512 + 1023],
        colorMatrix: srgbColorMatrix,
        neutral: const [1, 1, 1],
        black: 512,
        white: 512 + 4092,
        baselineExposure: 0,
      );
      final value = srgb(1023 / 4092);
      expectRgb(rgbAt(await decode(dng), 3, 3), [value, value, value]);
    });

    test('without AsShotNeutral, the white of the calibration illuminant is the neutral', () async {
      final dng = buildLinearDng(
        samples: (_, _) => const [3000, 3000, 3000],
        colorMatrix: srgbColorMatrix,
        neutral: null,
        baselineExposure: 0,
      );
      final value = srgb(3000 / white);
      expectRgb(rgbAt(await decode(dng), 3, 3), [value, value, value]);
    });

    test('a chromatic pixel and a raw grey through the real tags of the X3, as computed by hand', () async {
      // Two pixels recomputed by an independent implementation of the DNG 1.4 steps (first audit, 3 Dec 2026)
      final dng = buildLinearDng(samples: (x, _) => x < 32 ? const [8192, 3277, 1638] : const [2949, 2949, 2949]);
      final pixels = await decode(dng);
      expectRgb(rgbAt(pixels, 5, 5), const [255, 45, 148], tolerance: 1);
      expectRgb(rgbAt(pixels, 50, 5), const [208, 102, 224], tolerance: 1);
    });

    test('without a colour matrix, the camera values are balanced by the neutral', () async {
      final dng = buildLinearDng(
        samples: (_, _) => const [1500, 3000, 1500],
        colorMatrix: null,
        neutral: const [0.5, 1, 0.5],
        baselineExposure: 0,
      );
      final value = srgb(3000 / white);
      expectRgb(rgbAt(await decode(dng), 3, 3), [value, value, value]);
    });

    test('the analog balance is part of the camera white: its white comes out grey', () async {
      // Without AsShotNeutral, the neutral is the white of D65 through AnalogBalance x ColorMatrix: (2, 1, 1) here
      final dng = buildLinearDng(
        samples: (_, _) => const [4000, 2000, 2000],
        colorMatrix: srgbColorMatrix,
        neutral: null,
        baselineExposure: 0,
        extraFields: const [
          DngField(50727, 5, [2, 1, 1]),
        ],
      );
      final value = srgb(4000 / white);
      expectRgb(rgbAt(await decode(dng), 3, 3), [value, value, value]);
    });

    test('of two colour matrices, the one of the daylight illuminant', () async {
      // ColorMatrix1 under standard light A, a matrix that would tint everything; ColorMatrix2 under D65
      final dng = buildLinearDng(
        samples: (x, y) => quadrantSamples(x, y),
        colorMatrix: const [1.5, 0, 0, 0, 0.5, 0, 0, 0, 1],
        illuminant: 17,
        neutral: const [1, 1, 1],
        baselineExposure: 0,
        extraFields: const [
          DngField(50722, 10, srgbColorMatrix),
          DngField(50779, 3, [21]),
        ],
      );
      final pixels = await decode(dng);
      expectRgb(rgbAt(pixels, 5, 5), expectedQuadrant(0));
      expectRgb(rgbAt(pixels, 60, 30), expectedQuadrant(3));
    });

    test('a linearization table maps the stored values before the levels', () async {
      final dng = buildLinearDng(
        samples: (_, _) => const [2, 2, 2],
        colorMatrix: srgbColorMatrix,
        neutral: const [1, 1, 1],
        baselineExposure: 0,
        extraFields: const [
          DngField(50712, 3, [0, 1000, 5000, 16383]),
        ],
      );
      final value = srgb(5000 / white);
      expectRgb(rgbAt(await decode(dng), 3, 3), [value, value, value]);
    });
  });

  group('the layouts', () {
    for (final (name, dng) in [
      ('big endian', () => srgbCameraDng(bigEndian: true)),
      ('8 bit samples', () => srgbCameraDng(bits: 8)),
      ('strips of 5 rows', () => srgbCameraDng(rowsPerStrip: 5)),
      ('tiles of 16, little endian', () => srgbCameraDng(tile: 16)),
      ('tiles of 16 past the edges, big endian', () => srgbCameraDng(tile: 16, width: 60, height: 30, bigEndian: true)),
      ('Deflate strips with the predictor', () => srgbCameraDng(deflate: true, predictor: 2, rowsPerStrip: 8)),
      (
        'Deflate tiles, big endian, the predictor',
        () => srgbCameraDng(deflate: true, predictor: 2, tile: 16, bigEndian: true),
      ),
    ]) {
      test('$name: the same colours in the same places', () async {
        final pixels = await decode(dng());
        final w = pixels.width;
        final h = pixels.height;
        expectRgb(rgbAt(pixels, 2, 2), expectedQuadrant(0), tolerance: 3, reason: name);
        expectRgb(rgbAt(pixels, w - 3, 2), expectedQuadrant(1), tolerance: 3, reason: name);
        expectRgb(rgbAt(pixels, 2, h - 3), expectedQuadrant(2), tolerance: 3, reason: name);
        expectRgb(rgbAt(pixels, w - 3, h - 3), expectedQuadrant(3), tolerance: 3, reason: name);
      });
    }

    test('the orientation turns the picture: 6 is a quarter clockwise', () async {
      final pixels = await decode(srgbCameraDng(orientation: 6));
      expect((pixels.width, pixels.height), (32, 64));
      // Turned clockwise, the bottom left quadrant (blue) comes to the top left, the top left (red) to the top right
      expectRgb(rgbAt(pixels, 2, 2), expectedQuadrant(2));
      expectRgb(rgbAt(pixels, 29, 2), expectedQuadrant(0));
      expectRgb(rgbAt(pixels, 29, 61), expectedQuadrant(1));
    });

    test('the default crop, within the active area', () async {
      // The top right quadrant
      var pixels = await decode(
        buildLinearDng(
          samples: (x, y) => quadrantSamples(x, y),
          colorMatrix: srgbColorMatrix,
          neutral: const [1, 1, 1],
          baselineExposure: 0,
          extraFields: const [
            DngField(50719, 4, [32, 0]),
            DngField(50720, 4, [32, 16]),
          ],
        ),
      );
      expect((pixels.width, pixels.height), (32, 16));
      expectRgb(rgbAt(pixels, 1, 1), expectedQuadrant(1));
      expectRgb(rgbAt(pixels, 30, 14), expectedQuadrant(1));
      // The active area the bottom half: the crop's origin is taken from it, the bottom left quadrant
      pixels = await decode(
        buildLinearDng(
          samples: (x, y) => quadrantSamples(x, y),
          colorMatrix: srgbColorMatrix,
          neutral: const [1, 1, 1],
          baselineExposure: 0,
          extraFields: const [
            DngField(50829, 4, [16, 0, 32, 64]),
            DngField(50719, 4, [0, 0]),
            DngField(50720, 4, [32, 16]),
          ],
        ),
      );
      expect((pixels.width, pixels.height), (32, 16));
      expectRgb(rgbAt(pixels, 1, 1), expectedQuadrant(2));
      expectRgb(rgbAt(pixels, 30, 14), expectedQuadrant(2));
    });

    test('a full size image in a SubIFD, as camera DNGs lay it out', () async {
      final dng = withImageInSubIfd(srgbCameraDng());
      final head = (await readDngHead(countingReader(dng, []), dng.length))!;
      expect((head.width, head.height, head.isLinearRaw), (64, 32, true));
      final pixels = await decode(dng);
      expectRgb(rgbAt(pixels, 2, 2), expectedQuadrant(0));
      expectRgb(rgbAt(pixels, 61, 29), expectedQuadrant(3));
    });

    test('scaled down by box averaging: each pixel the mean of what it covers', () async {
      final pixels = await decode(srgbCameraDng(), maxSide: 2);
      expect((pixels.width, pixels.height), (2, 1));
      // The left pixel: the mean of the top left and bottom left quadrants, in linear light
      final left = [for (var c = 0; c < 3; c++) srgb((quadrants[0][c] + quadrants[2][c]) / 2)];
      expectRgb(rgbAt(pixels, 0, 0), left);
    });

    test('a file cut short says so rather than showing a picture', () async {
      final dng = srgbCameraDng();
      final cut = Uint8List.sublistView(dng, 0, dng.length - 500);
      await expectLater(decode(cut), throwsA(isA<LinearDngException>()));
    });

    test('a kind left out is refused: lossless JPEG', () async {
      final dng = srgbCameraDng();
      final head = (await readDngHead(countingReader(dng, []), dng.length))!;
      expect(head.refusal, isNull);
      final jpeg = Uint8List.fromList(dng);
      // Compression 7 in place of 1, in the entry of tag 259
      final data = ByteData.sublistView(jpeg);
      final count = data.getUint16(8, Endian.little);
      for (var index = 0; index < count; index++) {
        final at = 10 + index * 12;
        if (data.getUint16(at, Endian.little) == 259) {
          data.setUint16(at + 8, 7, Endian.little);
        }
      }
      await expectLater(decode(jpeg), throwsA(isA<LinearDngException>()));
    });
  });

  test('a file over 256 MiB is read by ranges, a band at a time, never whole', () async {
    final folder = Directory.systemTemp.createTempSync('immuch360-large-dng');
    try {
      final path = p.join(folder.path, 'large.dng');
      // 8192 x 5500 pixels of 16 bit RGB: 270,336,000 bytes of samples
      writeLargeLinearDng(path, width: 8192, height: 5500, top: const [8000, 2000, 1000]);
      expect(File(path).lengthSync(), greaterThan(256 * 1024 * 1024));
      final reads = <int>[];
      final file = await File(path).open();
      final ByteRangeReader read;
      try {
        read = (offset, length) async {
          reads.add(length);
          await file.setPosition(offset);
          return file.read(length);
        };
        final pixels = await decodeLinearDng(read, await file.length(), maxSide: 256);
        expect((pixels.width, pixels.height), (256, 172));
        // The painted rows on top (64 of 5500: the first row of the picture is mostly them), black below
        expect(rgbAt(pixels, 128, 0)[0], greaterThan(100));
        expect(rgbAt(pixels, 128, 171), [0, 0, 0]);
      } finally {
        await file.close();
      }
      expect(reads.reduce(math.max), lessThanOrEqualTo(4 * 1024 * 1024), reason: 'a band of rows at a time');
      expect(reads.fold<int>(0, (sum, length) => sum + length), greaterThan(256 * 1024 * 1024));
    } finally {
      folder.deleteSync(recursive: true);
    }
  });

  group('damaged or hostile files fail cleanly, bounded before anything is allocated or read', () {
    // A reader over [bytes] that keeps where and how much it reads
    ByteRangeReader tracingReader(Uint8List bytes, List<(int, int)> reads) => (offset, length) async {
      reads.add((offset, length));
      return Uint8List.sublistView(bytes, math.min(offset, bytes.length), math.min(bytes.length, offset + length));
    };

    for (final (name, patch) in <(String, Uint8List Function(Uint8List))>[
      ('a width of 1e8', (dng) => patchDngEntry(dng, 256, 100000000)),
      ('a width of 0xFFFFFFFF', (dng) => patchDngEntry(dng, 256, 0xFFFFFFFF)),
      ('a height of 0xFFFFFFFF', (dng) => patchDngEntry(dng, 257, 0xFFFFFFFF)),
    ]) {
      test('$name is refused by the head, then by the reader without a large allocation', () async {
        final dng = patch(srgbCameraDng());
        final head = (await readDngHead(countingReader(dng, []), dng.length))!;
        // Refused by the head first: the reader of the old code allocated the declared width before any read
        expect(head.refusal, isNotNull, reason: name);
        final before = ProcessInfo.maxRss;
        await expectLater(decode(dng), throwsA(isA<LinearDngException>()));
        expect(ProcessInfo.maxRss - before, lessThan(64 * 1024 * 1024), reason: name);
      });
    }

    test('tiles of 2^31 a side are refused with a LinearDngException, not a RangeError', () async {
      final dng = patchDngEntry(patchDngEntry(srgbCameraDng(tile: 16), 322, 1 << 31), 323, 1 << 31);
      await expectLater(decode(dng), throwsA(isA<LinearDngException>()));
    });

    test('an uncompressed image larger than its file is refused before its rows are read', () async {
      // 60000 x 20000 pixels in a file of a few KB: inside the sane limits, not in the file
      final dng = patchDngEntry(patchDngEntry(patchDngEntry(srgbCameraDng(), 256, 60000), 257, 20000), 278, 20000);
      final reads = <(int, int)>[];
      await expectLater(
        decodeLinearDng(tracingReader(dng, reads), dng.length, maxSide: 256),
        throwsA(isA<LinearDngException>()),
      );
      final image = dngArrayValue(dng, 273, 0);
      expect(reads.where((read) => read.$1 >= image), isEmpty, reason: 'no row read');
    });

    test('an uncompressed tile is read at its size, whatever byte count it declares', () async {
      final dng = srgbCameraDng(tile: 16);
      final first = dngArrayValue(dng, 324, 0);
      // The first tile declares the rest of the file
      final patched = patchDngArray(dng, 325, 0, dng.length - first);
      final reads = <(int, int)>[];
      final pixels = await decodeLinearDng(tracingReader(patched, reads), patched.length, maxSide: 64);
      expectRgb(rgbAt(pixels, 2, 2), expectedQuadrant(0), tolerance: 3);
      const tileBytes = 16 * 16 * 6;
      expect(reads.where((read) => read.$1 >= first).map((read) => read.$2).reduce(math.max), tileBytes);
    });

    test(
      'a compressed strip that declares more bytes than its image could take is refused before it is read',
      () async {
        // 64 x 32 pixels (12 KB) in one strip whose Deflate stream inflates to 64 MiB
        final bomb = deflateBomb(64 * 1024 * 1024);
        final dng = buildLinearDng(samples: (_, _) => const [0, 0, 0], deflate: true, rawBlocks: [bomb]);
        final strip = dngArrayValue(dng, 273, 0);
        final reads = <(int, int)>[];
        await expectLater(
          decodeLinearDng(tracingReader(dng, reads), dng.length, maxSide: 64),
          throwsA(isA<LinearDngException>()),
        );
        expect(reads.where((read) => read.$1 >= strip), isEmpty, reason: 'the strip is never read');
      },
    );

    test(
      'a Deflate strip that inflates past its image stops at the image: read by ranges, never inflated whole',
      () async {
        // 256 x 128 pixels (192 KiB): a stream of 190 KB that would inflate to 190 MiB, within the bytes such an image
        // may take compressed
        final bomb = deflateBomb(190 * 1024 * 1024);
        expect(bomb.length, lessThan(256 * 128 * 6));
        final dng = buildLinearDng(
          width: 256,
          height: 128,
          samples: (_, _) => const [0, 0, 0],
          deflate: true,
          rawBlocks: [bomb],
        );
        final strip = dngArrayValue(dng, 273, 0);
        final reads = <(int, int)>[];
        final before = ProcessInfo.maxRss;
        final pixels = await decodeLinearDng(tracingReader(dng, reads), dng.length, maxSide: 256);
        final grown = ProcessInfo.maxRss - before;
        expect((pixels.width, pixels.height), (256, 128));
        expect(rgbAt(pixels, 100, 100), [0, 0, 0]);
        final stripRead = reads.where((read) => read.$1 >= strip).fold<int>(0, (sum, read) => sum + read.$2);
        expect(stripRead, lessThan(bomb.length ~/ 2), reason: 'the reading stops once the image is whole');
        expect(grown, lessThan(48 * 1024 * 1024), reason: 'never inflated whole');
      },
    );

    for (final (name, bigEndian, predictor) in [('little endian', false, 1), ('big endian, the predictor', true, 2)]) {
      test('a large single Deflate strip is inflated as it is read, a range at a time ($name)', () async {
        // 1024 x 768 pixels of 16 bit RGB in one strip, noisy enough that its stream is megabytes long
        final dng = buildLinearDng(
          width: 1024,
          height: 768,
          samples: (x, y) {
            // A hash of the place: noise that zlib cannot shrink much
            var hash = ((x * 73856093) ^ (y * 19349663)) & 0xFFFFFFFF;
            hash = (hash * 0x45d9f3b) & 0xFFFFFFFF;
            final noise = (hash ^ (hash >> 16)) & 31;
            return [for (final value in quadrantSamples(x, y, width: 1024, height: 768)) value + noise];
          },
          colorMatrix: srgbColorMatrix,
          neutral: const [1, 1, 1],
          baselineExposure: 0,
          deflate: true,
          predictor: predictor,
          bigEndian: bigEndian,
        );
        final reads = <(int, int)>[];
        final pixels = await decodeLinearDng(tracingReader(dng, reads), dng.length, maxSide: 1024);
        expect((pixels.width, pixels.height), (1024, 768));
        expectRgb(rgbAt(pixels, 10, 10), expectedQuadrant(0), tolerance: 3);
        expectRgb(rgbAt(pixels, 1000, 10), expectedQuadrant(1), tolerance: 3);
        expectRgb(rgbAt(pixels, 10, 760), expectedQuadrant(2), tolerance: 3);
        expectRgb(rgbAt(pixels, 1000, 760), expectedQuadrant(3), tolerance: 3);
        expect(dng.length, greaterThan(512 * 1024), reason: 'a strip many times larger than any read');
        expect(reads.map((read) => read.$2).reduce(math.max), lessThanOrEqualTo(64 * 1024));
      });
    }

    for (final (name, fields) in [
      (
        'a default crop of NaN',
        const [
          DngField(50719, 11, [0, 0]),
          DngField(50720, 11, [double.nan, double.nan]),
        ],
      ),
      (
        'a baseline exposure of 0/0',
        const [
          DngField(50730, 10, [(0, 0)]),
        ],
      ),
      (
        'an as shot neutral with a zero denominator',
        const [
          DngField(50728, 5, [(1, 2), (1, 0), (1, 2)]),
        ],
      ),
      ('a colour matrix of infinities', [DngField(50721, 12, List.filled(9, double.infinity))]),
    ]) {
      test('$name gives a LinearDngException', () async {
        final dng = buildLinearDng(samples: (x, y) => quadrantSamples(x, y), extraFields: fields);
        await expectLater(() async {
          final head = await readDngHead(countingReader(dng, []), dng.length);
          return decodeLinearDng(countingReader(dng, []), dng.length, maxSide: 64, head: head);
        }(), throwsA(isA<LinearDngException>()));
      });
    }

    test('an error of the reader itself comes as it is (the file system, the network)', () async {
      final dng = srgbCameraDng();
      var calls = 0;
      Future<Uint8List> failing(int offset, int length) async {
        if (++calls > 1) {
          throw const FileSystemException('gone');
        }
        return Uint8List.sublistView(dng, offset, math.min(dng.length, offset + length));
      }

      await expectLater(
        decodeLinearDng(failing, dng.length + 100000, maxSide: 64),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('a head of hostile tag counts is read within a few MiB, each value no longer than it needs', () {
    const mib = 1024 * 1024;
    final ones = Uint8List(4 * mib)..fillRange(0, 4 * mib, 1);
    // A LinearRaw image of 64 x 32 pixels in strips of one row: 32 strips
    const image = {
      256: (4, 1, 64),
      257: (4, 1, 32),
      258: (3, 1, 16),
      259: (3, 1, 1),
      262: (3, 1, linearRawPhotometric),
      277: (3, 1, 3),
      278: (4, 1, 1),
      284: (3, 1, 1),
      50706: (1, 4, 0x0401),
    };
    const texts = [271, 272, 306, 700, 50708];

    int total(List<int> reads) => reads.fold<int>(0, (sum, length) => sum + length);

    void expectBounded(DngHead head) {
      expect(head.offsets.length, lessThanOrEqualTo(32));
      expect(head.byteCounts.length, lessThanOrEqualTo(32));
      expect(head.offsets, isA<Uint32List>());
      expect(head.linearization?.length ?? 0, lessThanOrEqualTo(65536));
      for (final text in [head.make, head.model, head.uniqueCameraModel, head.dateTime]) {
        expect(text?.length ?? 0, lessThanOrEqualTo(256));
      }
      expect(head.xmp?.length ?? 0, lessThanOrEqualTo(mib));
    }

    test('every numeric and text tag 4 MiB of BYTEs over one region: refused or small, never 80 MiB read', () async {
      final dng = buildSharedValueDng(
        inline: {...image, 50713: (3, 2, 1024 | 1024 << 16)},
        shared: {
          for (final tag in [258, 273, 279, 339, 50712, 50714, 50717, 50719, 50720, 50721, 50722, 50727, 50728, 50730])
            tag: (1, 4 * mib),
          50829: (1, 4 * mib),
          for (final tag in texts) tag: (2, 4 * mib),
        },
        region: ones,
      );
      expect(dng.length, lessThan(5 * mib));
      final reads = <int>[];
      DngHead? head;
      try {
        head = await readDngHead(countingReader(dng, reads), dng.length);
      } on LinearDngException {
        // Refused: as good as a small head
      }
      expect(total(reads), lessThan(2 * mib), reason: 'read ${total(reads)} bytes in ${reads.length} reads');
      if (head != null) {
        expectBounded(head);
      }
    });

    test('a head the reader takes, of 2M offsets and counts, 4M linearization entries and five 4 MiB texts', () async {
      final dng = buildSharedValueDng(
        inline: image,
        shared: {
          for (final tag in [273, 279]) tag: (3, 2 * mib),
          50712: (1, 4 * mib),
          for (final tag in texts) tag: (2, 4 * mib),
        },
        region: ones,
      );
      final reads = <int>[];
      final head = (await readDngHead(countingReader(dng, reads), dng.length))!;
      expect(head.refusal, isNull);
      expect(head.offsets.length, 32, reason: 'the strips the image has');
      expect(head.byteCounts.length, 32);
      expectBounded(head);
      expect(total(reads), lessThan(2 * mib), reason: 'read ${total(reads)} bytes in ${reads.length} reads');
    });

    test('a head whose values together pass 8 MiB is refused', () async {
      // 1M tiles of one pixel: 4 MiB of offsets and 4 MiB of counts, each within what a tag may hold, and an XMP
      final dng = buildSharedValueDng(
        inline: {...image, 256: (4, 1, 1024), 257: (4, 1, 1024), 322: (4, 1, 1), 323: (4, 1, 1)}..remove(278),
        shared: {324: (4, mib), 325: (4, mib), 700: (2, mib)},
        region: ones,
      );
      final reads = <int>[];
      await expectLater(readDngHead(countingReader(dng, reads), dng.length), throwsA(isA<LinearDngException>()));
      expect(total(reads), lessThanOrEqualTo(9 * mib));
    });

    test('1M SubIFD offsets: the few IFDs looked at are read, never the whole tag', () async {
      // Each offset points at IFD0 itself
      final offsets = ByteData(4 * mib);
      for (var at = 0; at < 4 * mib; at += 4) {
        offsets.setUint32(at, 8, Endian.little);
      }
      final dng = buildSharedValueDng(
        inline: {...image, 273: (4, 1, 8), 279: (4, 1, 1)}..[278] = (4, 1, 32),
        shared: {330: (4, mib)},
        region: offsets.buffer.asUint8List(),
      );
      final reads = <int>[];
      await readDngHead(countingReader(dng, reads), dng.length);
      expect(total(reads), lessThan(mib), reason: 'read ${total(reads)} bytes in ${reads.length} reads');
    });

    test('4M tiles of one pixel whose offsets and counts are BYTEs (probe h06): a LinearDngException', () async {
      final dng = buildSharedValueDng(
        inline: {...image, 256: (4, 1, 2048), 257: (4, 1, 2048), 259: (3, 1, 8), 322: (4, 1, 1), 323: (4, 1, 1)}
          ..remove(278),
        shared: {324: (1, 4 * mib), 325: (1, 4 * mib)},
        region: ones,
      );
      final reads = <int>[];
      await expectLater(readDngHead(countingReader(dng, reads), dng.length), throwsA(isA<LinearDngException>()));
      expect(total(reads), lessThan(mib), reason: 'read ${total(reads)} bytes in ${reads.length} reads');
      await expectLater(
        decodeLinearDng(countingReader(dng, []), dng.length, maxSide: 64),
        throwsA(isA<LinearDngException>()),
      );
    });

    test('offsets or byte counts of a type TIFF does not allow for them (BYTE) are refused', () async {
      for (final tag in [273, 279]) {
        final dng = buildSharedValueDng(
          inline: {...image, 273: (4, 32, 0), 279: (4, 32, 0)}..[tag] = (1, 32, 0),
          shared: const {},
          region: Uint8List(0),
        );
        // Every value points at the start of the file, which the head never reads past
        await expectLater(
          readDngHead(countingReader(dng, []), dng.length),
          throwsA(isA<LinearDngException>()),
          reason: 'tag $tag',
        );
      }
    });

    test(
      'at most 65,536 strips or tiles: the head of the most keeps 512 KiB of them, one row more is refused',
      () async {
        Uint8List tiles(int height) => buildSharedValueDng(
          inline: {...image, 256: (4, 1, 256), 257: (4, 1, height), 322: (4, 1, 1), 323: (4, 1, 1)}..remove(278),
          shared: {324: (4, 256 * height), 325: (4, 256 * height)},
          region: ones,
        );
        final most = tiles(256);
        final head = (await readDngHead(countingReader(most, []), most.length))!;
        expect(head.offsets.length, linearDngMaxBlocks);
        expect(
          (head.offsets as Uint32List).lengthInBytes + (head.byteCounts as Uint32List).lengthInBytes,
          lessThanOrEqualTo(512 * 1024),
        );
        final more = tiles(257);
        await expectLater(readDngHead(countingReader(more, []), more.length), throwsA(isA<LinearDngException>()));
        await expectLater(
          decodeLinearDng(countingReader(more, []), more.length, maxSide: 64),
          throwsA(isA<LinearDngException>()),
        );
      },
    );
  });

  test('the side to read: covering the size asked for, at most the texture of a panorama', () {
    const head = DngHead(
      bigEndian: false,
      width: 11968,
      height: 5984,
      photometric: linearRawPhotometric,
      compression: 1,
      predictor: 1,
      bitsPerSample: 16,
      samplesPerPixel: 3,
      planar: 1,
      unsignedIntegers: true,
      tiled: false,
      blockWidth: 11968,
      blockHeight: 5984,
      offsets: [6378],
      byteCounts: [429699072],
      blackLevel: [0, 0, 0],
      whiteLevel: [16383, 16383, 16383],
      linearization: null,
      cropLeft: 0,
      cropTop: 0,
      cropWidth: 11968,
      cropHeight: 5984,
      orientation: 1,
      colorMatrix: insta360ColorMatrix,
      illuminant: 21,
      asShotNeutral: insta360Neutral,
      analogBalance: [1, 1, 1],
      baselineExposure: 0.5,
      previews: [],
    );
    expect(linearDngSide(head.facts), 8192, reason: 'the largest: the texture of a panorama');
    expect(linearDngSide(head.facts, width: 320, height: 320), 640, reason: 'a tile covers its box');
    expect(linearDngSide(head.facts, width: 2560, height: 1440), 2880);
    expect(linearDngSide(head.facts, width: 8191, height: 1), 8191, reason: 'what the 360 viewer asks for');
  });
}
