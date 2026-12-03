// LinearRaw DNG files made for the tests (no photograph, nobody's file): a small image of known linear camera values,
// written as Insta360 Studio writes the PureShot DNG of an X3 (one IFD, PhotometricInterpretation 34892, 16 bit RGB,
// uncompressed, the colour tags of the camera), or in the other layouts the reader takes.

import 'dart:io';
import 'dart:typed_data';

/// The colour tags of the PureShot DNG of an Insta360 X3 (Insta360 Studio 5.6.4): ColorMatrix1 under D65,
/// AsShotNeutral, WhiteLevel 16383, BlackLevel 0, BaselineExposure 0.5
const insta360ColorMatrix = [0.7476, -0.1681, -0.034, -0.3875, 1.1754, 0.2403, -0.0725, 0.2163, 0.6999];
const insta360Neutral = [0.528584, 1.0, 0.502762];

/// XYZ (D65) to linear sRGB (IEC 61966-2-1): as a colour matrix, it makes the camera values linear sRGB themselves
const srgbColorMatrix = [
  3.2404542,
  -1.5371385,
  -0.4985314,
  -0.9692660,
  1.8760108,
  0.0415560,
  0.0556434,
  -0.2040259,
  1.0572252,
];

/// The linear camera values of a pixel, each from 0 to [white]
typedef DngSamples = List<int> Function(int x, int y);

/// A TIFF value: its tag, its type (3 SHORT, 4 LONG, 5 RATIONAL, 10 SRATIONAL, 2 ASCII, 1 BYTE) and its values
class _Field {
  const _Field(this.tag, this.type, this.values);

  final int tag;
  final int type;
  final List<Object> values;
}

/// A LinearRaw DNG of [width] by [height] pixels whose samples [samples] gives; the other arguments as their tags.
/// [tile] writes square tiles of that side rather than strips of [rowsPerStrip] rows; [deflate] compresses each strip
/// or tile with zlib, after the horizontal predictor when [predictor] is 2.
Uint8List buildLinearDng({
  int width = 64,
  int height = 32,
  required DngSamples samples,
  bool bigEndian = false,
  int bits = 16,
  int? rowsPerStrip,
  int? tile,
  bool deflate = false,
  int predictor = 1,
  int orientation = 1,
  List<double> colorMatrix = insta360ColorMatrix,
  int illuminant = 21,
  List<double>? neutral = insta360Neutral,
  int white = 16383,
  int black = 0,
  double baselineExposure = 0.5,
  String? xmp,
  String make = 'Arashi Vision',
  String model = 'Insta360 Camera',
  String uniqueCameraModel = 'Insta360 X3',
  String dateTimeOriginal = '2026:10:15 15:28:38',
  int photometric = 34892,
}) {
  final endian = bigEndian ? Endian.big : Endian.little;
  final bytesPerSample = bits ~/ 8;
  final blockWidth = tile ?? width;
  final blockHeight = tile ?? (rowsPerStrip ?? height);
  final across = (width + blockWidth - 1) ~/ blockWidth;
  final down = (height + blockHeight - 1) ~/ blockHeight;

  // Each strip or tile, its pixels row by row (a tile padded past the image with zeros)
  final blocks = <Uint8List>[];
  for (var band = 0; band < down; band++) {
    for (var column = 0; column < across; column++) {
      final rows = tile != null
          ? blockHeight
          : (band * blockHeight + blockHeight > height ? height - band * blockHeight : blockHeight);
      final block = Uint8List(blockWidth * rows * 3 * bytesPerSample);
      final view = ByteData.sublistView(block);
      for (var row = 0; row < rows; row++) {
        for (var x = 0; x < blockWidth; x++) {
          final sourceX = column * blockWidth + x;
          final sourceY = band * blockHeight + row;
          final values = sourceX < width && sourceY < height ? samples(sourceX, sourceY) : const [0, 0, 0];
          for (var sample = 0; sample < 3; sample++) {
            final at = ((row * blockWidth + x) * 3 + sample) * bytesPerSample;
            if (bits == 16) {
              view.setUint16(at, values[sample], endian);
            } else {
              view.setUint8(at, values[sample]);
            }
          }
        }
      }
      if (predictor == 2) {
        _applyPredictor(block, blockWidth, rows, bytesPerSample, endian);
      }
      blocks.add(deflate ? Uint8List.fromList(zlib.encode(block)) : block);
    }
  }

  final fields = <_Field>[
    const _Field(254, 4, [0]),
    _Field(256, 4, [width]),
    _Field(257, 4, [height]),
    _Field(258, 3, [bits, bits, bits]),
    _Field(259, 3, [if (deflate) 8 else 1]),
    _Field(262, 3, [photometric]),
    _Field(271, 2, [make]),
    _Field(272, 2, [model]),
    _Field(274, 3, [orientation]),
    const _Field(277, 3, [3]),
    const _Field(284, 3, [1]),
    const _Field(306, 2, ['2026:10:18 19:34:12']),
    if (predictor != 1) _Field(317, 3, [predictor]),
    if (xmp != null) _Field(700, 1, xmp.codeUnits),
    const _Field(50706, 1, [1, 4, 0, 0]),
    const _Field(50707, 1, [1, 1, 0, 0]),
    _Field(50708, 2, [uniqueCameraModel]),
    const _Field(50713, 3, [1, 1]),
    _Field(50714, 4, [black, black, black]),
    _Field(50717, 4, [white, white, white]),
    _Field(50721, 10, colorMatrix),
    _Field(50730, 10, [baselineExposure]),
    _Field(50778, 3, [illuminant]),
    if (neutral != null) _Field(50728, 5, neutral),
    if (tile == null) ...[
      _Field(278, 4, [blockHeight]),
    ] else ...[
      _Field(322, 4, [blockWidth]),
      _Field(323, 4, [blockHeight]),
    ],
  ];
  final exif = <_Field>[
    _Field(36867, 2, [dateTimeOriginal]),
    const _Field(36881, 2, ['+01:00']),
  ];

  // The layout: the header, IFD0, the EXIF IFD, the values that do not fit in their entries, then the image
  final blockCount = blocks.length;
  final ifd0Entries = fields.length + 3; // the offsets, their byte counts and the EXIF pointer
  final ifd0Size = 2 + ifd0Entries * 12 + 4;
  final exifSize = 2 + exif.length * 12 + 4;
  final builder = _Writer(endian);
  final valuesStart = 8 + ifd0Size + exifSize;
  // The values first, to know where they are
  final values = BytesBuilder();
  int place(List<int> bytes) {
    final at = valuesStart + values.length;
    values.add(bytes);
    if (values.length.isOdd) {
      values.addByte(0);
    }
    return at;
  }

  final allFields = [
    ...fields,
    _Field(tile == null ? 273 : 324, 4, List.filled(blockCount, 0)),
    _Field(tile == null ? 279 : 325, 4, [for (final block in blocks) block.length]),
    const _Field(34665, 4, [0]),
  ]..sort((a, b) => a.tag.compareTo(b.tag));

  final encodedValues = <int, Uint8List>{};
  for (final field in [...allFields, ...exif]) {
    encodedValues[field.tag] = _encode(field, endian);
  }
  final valueAt = <int, int>{};
  for (final field in [...allFields, ...exif]) {
    final bytes = encodedValues[field.tag]!;
    if (bytes.length > 4 && field.tag != 273 && field.tag != 324) {
      valueAt[field.tag] = place(bytes);
    }
  }
  // The offsets of the blocks, after every other value
  final offsetsTag = tile == null ? 273 : 324;
  final offsetsBytes = blockCount * 4;
  final offsetsAt = blockCount > 1 ? valuesStart + values.length : -1;
  var imageAt = valuesStart + values.length + (blockCount > 1 ? offsetsBytes : 0);
  final blockOffsets = <int>[];
  for (final block in blocks) {
    blockOffsets.add(imageAt);
    imageAt += block.length;
  }
  final offsetsField = _Field(offsetsTag, 4, blockOffsets);
  encodedValues[offsetsTag] = _encode(offsetsField, endian);
  if (blockCount > 1) {
    valueAt[offsetsTag] = offsetsAt;
    values.add(encodedValues[offsetsTag]!);
  }
  final exifAt = 8 + ifd0Size;
  encodedValues[34665] = _encode(_Field(34665, 4, [exifAt]), endian);

  builder.header(8);
  void writeIfd(List<_Field> list) {
    builder.u16(list.length);
    for (final field in list) {
      final bytes = encodedValues[field.tag]!;
      builder
        ..u16(field.tag)
        ..u16(field.type)
        ..u32(field.type == 2 ? bytes.length : field.values.length);
      if (bytes.length <= 4) {
        builder.bytes(Uint8List(4)..setAll(0, bytes));
      } else {
        builder.u32(valueAt[field.tag]!);
      }
    }
    builder.u32(0);
  }

  writeIfd(allFields);
  writeIfd(exif);
  builder.bytes(values.takeBytes());
  for (final block in blocks) {
    builder.bytes(block);
  }
  return builder.take();
}

Uint8List _encode(_Field field, Endian endian) {
  final out = BytesBuilder();
  final data = ByteData(8);
  for (final value in field.values) {
    switch (field.type) {
      case 1:
        out.addByte(value as int);
      case 2:
        out
          ..add((value as String).codeUnits)
          ..addByte(0);
      case 3:
        data.setUint16(0, value as int, endian);
        out.add(data.buffer.asUint8List(0, 2));
      case 4:
        data.setUint32(0, value as int, endian);
        out.add(data.buffer.asUint8List(0, 4));
      case 5 || 10:
        final number = (value as num).toDouble();
        final numerator = (number * 1000000).round();
        if (field.type == 5) {
          data.setUint32(0, numerator, endian);
        } else {
          data.setInt32(0, numerator, endian);
        }
        data.setUint32(4, 1000000, endian);
        out.add(data.buffer.asUint8List(0, 8));
    }
  }
  return out.takeBytes();
}

void _applyPredictor(Uint8List block, int width, int rows, int bytesPerSample, Endian endian) {
  final view = ByteData.sublistView(block);
  for (var row = 0; row < rows; row++) {
    for (var x = width - 1; x >= 1; x--) {
      for (var sample = 0; sample < 3; sample++) {
        final at = ((row * width + x) * 3 + sample) * bytesPerSample;
        final left = at - 3 * bytesPerSample;
        if (bytesPerSample == 2) {
          view.setUint16(at, (view.getUint16(at, endian) - view.getUint16(left, endian)) & 0xFFFF, endian);
        } else {
          block[at] = (block[at] - block[left]) & 0xFF;
        }
      }
    }
  }
}

class _Writer {
  _Writer(this.endian);

  final Endian endian;
  final _out = BytesBuilder();
  final _scratch = ByteData(4);

  void header(int firstIfd) {
    _out.add(endian == Endian.little ? 'II'.codeUnits : 'MM'.codeUnits);
    u16(42);
    u32(firstIfd);
  }

  void u16(int value) {
    _scratch.setUint16(0, value, endian);
    _out.add(_scratch.buffer.asUint8List(0, 2));
  }

  void u32(int value) {
    _scratch.setUint32(0, value, endian);
    _out.add(_scratch.buffer.asUint8List(0, 4));
  }

  void bytes(List<int> bytes) => _out.add(bytes);

  Uint8List take() => _out.takeBytes();
}

/// A LinearRaw DNG at [path] of [width] by [height] pixels of 16 bit RGB in one uncompressed strip, larger than what
/// is read whole: its head and its first [paintedRows] rows of the camera values [top] written, the rest of the file
/// left a hole (zeros, sparse where the file system makes it so). Never held in memory.
void writeLargeLinearDng(
  String path, {
  required int width,
  required int height,
  required List<int> top,
  int paintedRows = 64,
}) {
  final head = buildLinearDng(width: 1, height: 1, samples: (_, _) => const [0, 0, 0], baselineExposure: 0);
  // The same head, then the strip of the large image at the place its strip offset says
  final small = _patchSize(head, width, height);
  final file = File(path).openSync(mode: FileMode.write);
  try {
    file.writeFromSync(small.bytes);
    final row = Uint8List(width * 6);
    final view = ByteData.sublistView(row);
    for (var x = 0; x < width; x++) {
      for (var sample = 0; sample < 3; sample++) {
        view.setUint16((x * 3 + sample) * 2, top[sample], Endian.little);
      }
    }
    file.setPositionSync(small.stripAt);
    for (var y = 0; y < paintedRows; y++) {
      file.writeFromSync(row);
    }
    file.setPositionSync(small.stripAt + width * height * 6 - 1);
    file.writeByteSync(0);
  } finally {
    file.closeSync();
  }
}

/// The head of a 1 by 1 DNG made by [buildLinearDng] (little endian, one strip) changed to say [width] by [height]:
/// the bytes before its strip, and where the strip starts
({Uint8List bytes, int stripAt}) _patchSize(Uint8List dng, int width, int height) {
  final data = ByteData.sublistView(dng);
  final count = data.getUint16(8, Endian.little);
  var stripAt = 0;
  for (var index = 0; index < count; index++) {
    final at = 8 + 2 + index * 12;
    final tag = data.getUint16(at, Endian.little);
    switch (tag) {
      case 256:
        data.setUint32(at + 8, width, Endian.little);
      case 257 || 278:
        data.setUint32(at + 8, height, Endian.little);
      case 279:
        data.setUint32(at + 8, width * height * 6, Endian.little);
      case 273:
        stripAt = data.getUint32(at + 8, Endian.little);
    }
  }
  return (bytes: Uint8List.sublistView(dng, 0, stripAt), stripAt: stripAt);
}
