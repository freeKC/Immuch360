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

/// A TIFF value: its tag, its type (3 SHORT, 4 LONG, 5 RATIONAL, 10 SRATIONAL, 2 ASCII, 1 BYTE, 11 FLOAT, 12 DOUBLE)
/// and its values; a rational given as a record (numerator, denominator) is written as it is
class DngField {
  const DngField(this.tag, this.type, this.values);

  final int tag;
  final int type;
  final List<Object> values;
}

/// A LinearRaw DNG of [width] by [height] pixels whose samples [samples] gives; the other arguments as their tags.
/// [tile] writes square tiles of that side rather than strips of [rowsPerStrip] rows; [deflate] compresses each strip
/// or tile with zlib, after the horizontal predictor when [predictor] is 2. [colorMatrix] null writes no ColorMatrix1;
/// [extraFields] are added to IFD0, or replace the field of their tag; [rawBlocks] are written as the strips or tiles
/// in place of the samples (as they are: compressed or not as [deflate] says), their byte counts theirs.
/// [previewJpeg] is written as a JPEG preview of [previewWidth] by [previewHeight] pixels in IFD1, as DNGs carry it.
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
  List<double>? colorMatrix = insta360ColorMatrix,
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
  List<DngField> extraFields = const [],
  List<Uint8List>? rawBlocks,
  Uint8List? previewJpeg,
  int previewWidth = 0,
  int previewHeight = 0,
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
  if (rawBlocks != null) {
    blocks
      ..clear()
      ..addAll(rawBlocks);
  }

  final fields = <DngField>[
    const DngField(254, 4, [0]),
    DngField(256, 4, [width]),
    DngField(257, 4, [height]),
    DngField(258, 3, [bits, bits, bits]),
    DngField(259, 3, [if (deflate) 8 else 1]),
    DngField(262, 3, [photometric]),
    DngField(271, 2, [make]),
    DngField(272, 2, [model]),
    DngField(274, 3, [orientation]),
    const DngField(277, 3, [3]),
    const DngField(284, 3, [1]),
    const DngField(306, 2, ['2026:10:18 19:34:12']),
    if (predictor != 1) DngField(317, 3, [predictor]),
    if (xmp != null) DngField(700, 1, xmp.codeUnits),
    const DngField(50706, 1, [1, 4, 0, 0]),
    const DngField(50707, 1, [1, 1, 0, 0]),
    DngField(50708, 2, [uniqueCameraModel]),
    const DngField(50713, 3, [1, 1]),
    DngField(50714, 4, [black, black, black]),
    DngField(50717, 4, [white, white, white]),
    if (colorMatrix != null) DngField(50721, 10, colorMatrix),
    DngField(50730, 10, [baselineExposure]),
    DngField(50778, 3, [illuminant]),
    if (neutral != null) DngField(50728, 5, neutral),
    if (tile == null) ...[
      DngField(278, 4, [blockHeight]),
    ] else ...[
      DngField(322, 4, [blockWidth]),
      DngField(323, 4, [blockHeight]),
    ],
  ];
  for (final extra in extraFields) {
    fields
      ..removeWhere((field) => field.tag == extra.tag)
      ..add(extra);
  }
  final exif = <DngField>[
    DngField(36867, 2, [dateTimeOriginal]),
    const DngField(36881, 2, ['+01:00']),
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
    DngField(tile == null ? 273 : 324, 4, List.filled(blockCount, 0)),
    DngField(tile == null ? 279 : 325, 4, [for (final block in blocks) block.length]),
    const DngField(34665, 4, [0]),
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
  final offsetsField = DngField(offsetsTag, 4, blockOffsets);
  encodedValues[offsetsTag] = _encode(offsetsField, endian);
  if (blockCount > 1) {
    valueAt[offsetsTag] = offsetsAt;
    values.add(encodedValues[offsetsTag]!);
  }
  final exifAt = 8 + ifd0Size;
  encodedValues[34665] = _encode(DngField(34665, 4, [exifAt]), endian);

  builder.header(8);
  void writeIfd(List<DngField> list, {int next = 0}) {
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
    builder.u32(next);
  }

  // IFD1, the preview, after the image
  final preview = previewJpeg == null
      ? null
      : [
          const DngField(254, 4, [1]),
          DngField(256, 4, [previewWidth]),
          DngField(257, 4, [previewHeight]),
          const DngField(259, 3, [6]),
          DngField(513, 4, [imageAt + 2 + 6 * 12 + 4]),
          DngField(514, 4, [previewJpeg.length]),
        ];
  writeIfd(allFields, next: preview == null ? 0 : imageAt);
  writeIfd(exif);
  builder.bytes(values.takeBytes());
  for (final block in blocks) {
    builder.bytes(block);
  }
  if (preview != null) {
    // Its values in their entries, encoded once IFD0 is written (the same tags)
    for (final field in preview) {
      encodedValues[field.tag] = _encode(field, endian);
    }
    writeIfd(preview);
    builder.bytes(previewJpeg!);
  }
  return builder.take();
}

Uint8List _encode(DngField field, Endian endian) {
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
      case 5 || 10 when value is (int, int):
        final (numerator, denominator) = value;
        data
          ..setUint32(0, numerator, endian)
          ..setUint32(4, denominator, endian);
        out.add(data.buffer.asUint8List(0, 8));
      case 11:
        data.setFloat32(0, (value as num).toDouble(), endian);
        out.add(data.buffer.asUint8List(0, 4));
      case 12:
        data.setFloat64(0, (value as num).toDouble(), endian);
        out.add(data.buffer.asUint8List(0, 8));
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

/// [dng] (made by [buildLinearDng], little endian) with the value of the entry [tag] of IFD0 set to [value]: a SHORT
/// or LONG held in the entry itself
Uint8List patchDngEntry(Uint8List dng, int tag, int value) {
  final out = Uint8List.fromList(dng);
  final data = ByteData.sublistView(out);
  final count = data.getUint16(8, Endian.little);
  for (var index = 0; index < count; index++) {
    final at = 10 + index * 12;
    if (data.getUint16(at, Endian.little) == tag) {
      if (data.getUint16(at + 2, Endian.little) == 3) {
        data.setUint16(at + 8, value, Endian.little);
      } else {
        data.setUint32(at + 8, value, Endian.little);
      }
      return out;
    }
  }
  throw ArgumentError('no tag $tag in IFD0');
}

/// [dng] (made by [buildLinearDng], little endian) with the [index]th LONG of the entry [tag] of IFD0 set to [value]
Uint8List patchDngArray(Uint8List dng, int tag, int index, int value) {
  final out = Uint8List.fromList(dng);
  final data = ByteData.sublistView(out);
  final count = data.getUint16(8, Endian.little);
  for (var entry = 0; entry < count; entry++) {
    final at = 10 + entry * 12;
    if (data.getUint16(at, Endian.little) == tag) {
      final values = data.getUint32(at + 4, Endian.little);
      final start = values == 1 ? at + 8 : data.getUint32(at + 8, Endian.little);
      data.setUint32(start + index * 4, value, Endian.little);
      return out;
    }
  }
  throw ArgumentError('no tag $tag in IFD0');
}

/// The value of the [index]th LONG of the entry [tag] of IFD0 of [dng] (made by [buildLinearDng], little endian)
int dngArrayValue(Uint8List dng, int tag, int index) {
  final data = ByteData.sublistView(dng);
  final count = data.getUint16(8, Endian.little);
  for (var entry = 0; entry < count; entry++) {
    final at = 10 + entry * 12;
    if (data.getUint16(at, Endian.little) == tag) {
      final values = data.getUint32(at + 4, Endian.little);
      final start = values == 1 ? at + 8 : data.getUint32(at + 8, Endian.little);
      return data.getUint32(start + index * 4, Endian.little);
    }
  }
  throw ArgumentError('no tag $tag in IFD0');
}

/// A one IFD DNG (little endian) laid out as a hostile file lays out tags of millions of values in a few MB: the
/// entries [inline] hold their value in the entry itself (tag to type, count and the four bytes as a LONG), the entries
/// [shared] (tag to type and count) all point at the same [region], written once after the IFD
Uint8List buildSharedValueDng({
  required Map<int, (int, int, int)> inline,
  required Map<int, (int, int)> shared,
  required Uint8List region,
}) {
  final tags = {...inline.keys, ...shared.keys}.toList()..sort();
  final regionAt = 8 + 2 + tags.length * 12 + 4;
  final writer = _Writer(Endian.little)
    ..header(8)
    ..u16(tags.length);
  for (final tag in tags) {
    final (type, count, value) = inline[tag] ?? (shared[tag]!.$1, shared[tag]!.$2, regionAt);
    writer
      ..u16(tag)
      ..u16(type)
      ..u32(count)
      ..u32(value);
  }
  writer
    ..u32(0)
    ..bytes(region);
  return writer.take();
}

/// A zlib stream that inflates to [inflated] zero bytes, made a MiB at a time: a few hundred times smaller than that
Uint8List deflateBomb(int inflated) {
  final out = BytesBuilder(copy: false);
  final sink = ZLibEncoder().startChunkedConversion(_Collect(out));
  final zeros = Uint8List(1024 * 1024);
  for (var left = inflated; left > 0; left -= zeros.length) {
    sink.addSlice(zeros, 0, left < zeros.length ? left : zeros.length, false);
  }
  sink.close();
  return out.takeBytes();
}

class _Collect implements Sink<List<int>> {
  _Collect(this._out);

  final BytesBuilder _out;

  @override
  void add(List<int> data) => _out.add(data);

  @override
  void close() {}
}

/// [dng] (made by [buildLinearDng], little endian, one IFD) as camera DNGs are laid out: a new IFD0 at the end of the
/// file, a reduced image (NewSubfileType 1, RGB, 1 x 1, no JPEG) holding the same DNG and colour tags, whose SubIFD is
/// the full size image of [dng] (its IFD0 as it was)
Uint8List withImageInSubIfd(Uint8List dng) {
  final data = ByteData.sublistView(dng);
  final count = data.getUint16(8, Endian.little);
  final entries = <int, Uint8List>{};
  for (var index = 0; index < count; index++) {
    final at = 10 + index * 12;
    entries[data.getUint16(at, Endian.little)] = Uint8List.fromList(Uint8List.sublistView(dng, at, at + 12));
  }
  Uint8List entry(int tag, int type, int value) {
    final bytes = ByteData(12)
      ..setUint16(0, tag, Endian.little)
      ..setUint16(2, type, Endian.little)
      ..setUint32(4, 1, Endian.little)
      ..setUint32(8, value, Endian.little);
    return bytes.buffer.asUint8List();
  }

  entries
    ..[254] = entry(254, 4, 1)
    ..[256] = entry(256, 4, 1)
    ..[257] = entry(257, 4, 1)
    ..[262] = entry(262, 3, 2)
    ..[330] = entry(330, 4, 8);
  final tags = entries.keys.toList()..sort();
  // Word aligned, after the file
  final ifd0 = (dng.length + 1) & ~1;
  final out = Uint8List(ifd0 + 2 + tags.length * 12 + 4)..setAll(0, dng);
  final view = ByteData.sublistView(out)
    ..setUint32(4, ifd0, Endian.little)
    ..setUint16(ifd0, tags.length, Endian.little);
  for (var index = 0; index < tags.length; index++) {
    out.setAll(ifd0 + 2 + index * 12, entries[tags[index]]!);
  }
  view.setUint32(ifd0 + 2 + tags.length * 12, 0, Endian.little);
  return out;
}
