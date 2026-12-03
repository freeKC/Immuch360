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
    expect(linearDngSide(head), 8192, reason: 'the largest: the texture of a panorama');
    expect(linearDngSide(head, width: 320, height: 320), 640, reason: 'a tile covers its box');
    expect(linearDngSide(head, width: 2560, height: 1440), 2880);
    expect(linearDngSide(head, width: 8191, height: 1), 8191, reason: 'what the 360 viewer asks for');
  });
}
