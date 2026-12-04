// The DNG files whose image is already demosaiced: PhotometricInterpretation 34892, "LinearRaw", three samples of
// linear camera RGB per pixel. 360° cameras and their studios write them (the PureShot DNG of an Insta360 X3 out of
// Insta360 Studio: 11968 x 5984 pixels of 16 bit RGB, 430 MB in one uncompressed strip), and so do the HDR and
// panorama merges of photo editors. No decoder of the systems reads them everywhere, and the engine would need the
// whole file in memory, so they are read here, by ranges, a few rows at a time, never whole:
//
// - the head (the IFDs and their values) comes from the first 64 KiB, and a few small reads past them: each tag read
//   for what the head needs of it (a matrix its 9 values, the offsets of the strips or tiles as many as the image
//   has, of an image of at most 65,536, a text 256 bytes, the XMP 1 MiB), at most 8 MiB past the first 64 KiB in all;
// - the image is read a band of rows at a time (a strip, or a row of tiles), each row box averaged into the rows and
//   columns of a picture of the size asked for while it is read: the memory taken is that picture, a band of rows and
//   one row of sums, whatever the size of the file;
// - the colours are those of the DNG specification (1.4, chapter 6), for a camera profile without forward matrix:
//   the black level taken off and the white level scaled to 1 (after the linearization table when there is one), the
//   camera neutral divided out (AsShotNeutral, or the white of the calibration illuminant), the clipped highlights
//   left white, then from the camera to XYZ D50 through the inverse of the colour matrix with the Bradford adaptation
//   of the neutral to D50, to linear sRGB, the baseline exposure applied, and the sRGB curve;
// - the orientation and the default crop are honoured.
//
// Read: 8 and 16 bit unsigned samples, three per pixel, chunky; strips or tiles; uncompressed, or Deflate (8, 32946)
// with or without the horizontal predictor, both byte orders. A Deflate strip is inflated as it is read, a range at a
// time, whatever its size; a Deflate tile is inflated into a tile at a time (a row of tiles at most 64 MiB).
//
// A damaged or hostile file fails with a [LinearDngException], never with a large allocation or read: every size the
// file declares is bounded before anything is allocated or read (the sides of the image at most
// [linearDngMaxDimension], those of a tile at most 65536, an uncompressed image within its file, a compressed strip or
// tile no longer than its image could take), each read is at most a band of rows or a tile, and the inflating stops
// once the image of a strip or a tile is whole. Any other error of a damaged file becomes a [LinearDngException]; the
// errors of the reader itself (the file system, the network) come as they are.
// Left out, refused with a [LinearDngException]: the lossless JPEG of compression 7 and the lossy JPEG of 34892,
// floating point samples and their predictors (34892 to 34894), samples in planes, more or fewer than three colours,
// the forward matrices and the hue and saturation maps of a profile, the camera calibration matrices, the tone curve
// of a profile, BlackLevelDeltaH/V. A DNG of sensor data (a colour filter array) is not this reader's: the callers keep
// their own path for it.

import 'dart:io' show File, HttpClient, HttpHeaders, HttpStatus, IOException, RandomAccessFile, ZLibDecoder;
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

// Pure Dart, MIT, in the lock through maplibre_gl (as in tiff_decoder.dart)
// ignore: depend_on_referenced_packages
import 'package:image/image.dart' as img;
import 'package:immich_mobile/domain/services/spherical_probe.dart' show ByteRangeReader;
import 'package:immich_mobile/domain/services/tiff_decoder.dart'
    show TiffPixels, undoHorizontalPredictor, uprightTiffPixels;

/// A LinearRaw DNG this reader does not read, with why (for the log)
class LinearDngException implements Exception {
  const LinearDngException(this.reason);

  final String reason;

  @override
  String toString() => 'LinearDngException: $reason';
}

/// An error status a share answered to a range (the bridge cannot read the file right now, the file gone): an error of
/// the share, not of the file. It carries no address: the bridge's holds its session token.
class ShareStatusException implements IOException {
  const ShareStatusException(this.statusCode);

  final int statusCode;

  @override
  String toString() => 'ShareStatusException: the share answered $statusCode to a range';
}

/// The long side of the largest picture made of a LinearRaw DNG: the texture the 360° viewer takes for a panorama
/// (8192 x 4096, panorama_viewer.widget.dart), 128 MB of RGBA
const linearDngMaxSide = 8192;

/// The longest side of the stored image of a DNG this reader takes: far beyond the gigapixel panoramas, and a row of
/// sums of at most a few MiB
const linearDngMaxDimension = 1 << 18;

/// The longest side of a tile this reader takes
const _maxTileSide = 1 << 16;

/// The most strips or tiles of an image this reader takes: a gigapixel panorama in tiles of 256 x 256 has some
/// fifteen thousand. Their offsets and byte counts take 512 KiB at most, and a file of more (a million tiles of one
/// pixel) is refused rather than read a few bytes at a time.
const linearDngMaxBlocks = 1 << 16;

/// Whether [name] is the name of a DNG file
bool isDngName(String name) => name.toLowerCase().endsWith('.dng');

/// A JPEG preview a DNG carries: [length] bytes at [offset], [width] by [height] pixels
class DngPreview {
  const DngPreview({required this.offset, required this.length, required this.width, required this.height});

  final int offset;
  final int length;
  final int width;
  final int height;
}

/// What a library keeps of a LinearRaw DNG it shows (a few numbers, whatever the file): the size of its picture, its
/// orientation and its largest JPEG preview. The decode reads the head again, in its own isolate.
class DngFacts {
  const DngFacts({required this.uprightWidth, required this.uprightHeight, required this.orientation, this.preview});

  /// The size of the picture as shown: cropped, then turned as its orientation says
  final int uprightWidth;
  final int uprightHeight;

  /// The TIFF orientation (1 to 8)
  final int orientation;

  /// The largest JPEG preview, null without one
  final DngPreview? preview;

  @override
  String toString() => 'DngFacts($uprightWidth x $uprightHeight, orientation $orientation)';
}

/// What the head of a DNG says: its full size image, its colour, its previews and the EXIF the viewers show
class DngHead {
  const DngHead({
    required this.bigEndian,
    required this.width,
    required this.height,
    required this.photometric,
    required this.compression,
    required this.predictor,
    required this.bitsPerSample,
    required this.samplesPerPixel,
    required this.planar,
    required this.unsignedIntegers,
    required this.tiled,
    required this.blockWidth,
    required this.blockHeight,
    required this.offsets,
    required this.byteCounts,
    required this.blackLevel,
    required this.whiteLevel,
    required this.linearization,
    required this.cropLeft,
    required this.cropTop,
    required this.cropWidth,
    required this.cropHeight,
    required this.orientation,
    required this.colorMatrix,
    required this.illuminant,
    required this.asShotNeutral,
    required this.analogBalance,
    required this.baselineExposure,
    required this.previews,
    this.make,
    this.model,
    this.uniqueCameraModel,
    this.dateTimeOriginal,
    this.offsetTimeOriginal,
    this.dateTime,
    this.exposureSeconds,
    this.fNumber,
    this.focalLength,
    this.iso,
    this.xmp,
  });

  final bool bigEndian;

  /// The stored size of the full size image, before its crop and its orientation
  final int width;
  final int height;

  final int photometric;
  final int compression;
  final int predictor;
  final int bitsPerSample;
  final int samplesPerPixel;
  final int planar;
  final bool unsignedIntegers;
  final bool tiled;
  final int blockWidth;
  final int blockHeight;
  final List<int> offsets;
  final List<int> byteCounts;

  /// Per sample (the mean of its repeat pattern), in the units of the stored samples after [linearization]
  final List<double> blackLevel;
  final List<double> whiteLevel;
  final Uint16List? linearization;

  /// The default crop within the stored image (ActiveArea, DefaultCropOrigin and DefaultCropSize)
  final int cropLeft;
  final int cropTop;
  final int cropWidth;
  final int cropHeight;

  /// The TIFF orientation (1 to 8)
  final int orientation;

  /// The colour matrix of the profile (XYZ to camera, 3 x 3 by rows) for [illuminant], null without one
  final List<double>? colorMatrix;

  /// The EXIF LightSource code of the calibration illuminant of [colorMatrix]
  final int illuminant;
  final List<double>? asShotNeutral;
  final List<double> analogBalance;
  final double baselineExposure;

  /// The JPEG previews, the largest first
  final List<DngPreview> previews;

  final String? make;
  final String? model;
  final String? uniqueCameraModel;
  final String? dateTimeOriginal;
  final String? offsetTimeOriginal;
  final String? dateTime;
  final double? exposureSeconds;
  final double? fNumber;
  final double? focalLength;
  final int? iso;

  /// The XMP packet of IFD0 (tag 700), as text
  final String? xmp;

  /// Whether the full size image is demosaiced linear RGB (PhotometricInterpretation 34892)
  bool get isLinearRaw => photometric == linearRawPhotometric;

  /// Why this reader does not read the image, null when it does
  String? get refusal {
    if (!isLinearRaw) {
      return 'the photometric interpretation $photometric, not LinearRaw';
    }
    if (samplesPerPixel != 3) {
      return '$samplesPerPixel samples per pixel';
    }
    if (bitsPerSample != 8 && bitsPerSample != 16) {
      return '$bitsPerSample bit samples';
    }
    if (!unsignedIntegers) {
      return 'floating point or signed samples';
    }
    if (planar != 1) {
      return 'samples in planes';
    }
    if (!const {_none, _deflate, _adobeDeflate}.contains(compression)) {
      return 'the compression $compression';
    }
    if (predictor != 1 && predictor != 2) {
      return 'the predictor $predictor';
    }
    if (blockWidth <= 0 || blockHeight <= 0 || cropWidth <= 0 || cropHeight <= 0) {
      return 'an empty image';
    }
    if (width > linearDngMaxDimension || height > linearDngMaxDimension) {
      return 'an image of $width x $height pixels';
    }
    if (tiled && (blockWidth > _maxTileSide || blockHeight > _maxTileSide)) {
      return 'tiles of $blockWidth x $blockHeight pixels';
    }
    final across = (width + blockWidth - 1) ~/ blockWidth;
    final blocks = across * ((height + blockHeight - 1) ~/ blockHeight);
    if (blocks > linearDngMaxBlocks) {
      return 'an image of $blocks strips or tiles';
    }
    if (offsets.length < blocks || byteCounts.length < blocks) {
      return 'fewer strips or tiles than the image needs';
    }
    if (tiled && blockWidth * blockHeight * _pixelBytes * across > _maxInflated) {
      return 'a row of tiles too large to hold';
    }
    return null;
  }

  /// The bytes of a pixel as stored
  int get _pixelBytes => samplesPerPixel * (bitsPerSample ~/ 8);

  /// Why the image cannot be in a file of [length] bytes, null when it can: an uncompressed image larger than its file
  String? _sizeRefusal(int length) {
    if (compression != _none) {
      return null;
    }
    final rows = tiled ? ((height + blockHeight - 1) ~/ blockHeight) * blockHeight : height;
    final columns = tiled ? ((width + blockWidth - 1) ~/ blockWidth) * blockWidth : width;
    return rows * columns * _pixelBytes > length ? 'an image of $width x $height pixels larger than its file' : null;
  }

  bool get _turned => orientation >= 5 && orientation <= 8;

  /// The size of the picture as shown: cropped, then turned as its orientation says
  int get uprightWidth => _turned ? cropHeight : cropWidth;
  int get uprightHeight => _turned ? cropWidth : cropHeight;

  /// The camera as the viewers name it: the unique camera model of the DNG ("Insta360 X3"), else the EXIF model
  String? get cameraModel => (uniqueCameraModel?.isNotEmpty ?? false) ? uniqueCameraModel : model;

  /// What a library keeps of this head
  DngFacts get facts => DngFacts(
    uprightWidth: uprightWidth,
    uprightHeight: uprightHeight,
    orientation: orientation,
    preview: previews.firstOrNull,
  );
}

/// The photometric interpretation of a demosaiced linear raw image
const linearRawPhotometric = 34892;

/// The long side to read a DNG of [facts] at, for a picture that covers [width] by [height] (as a decoder scales to
/// cover the size asked for), at most [maxSide]; a size of 0 asks for the largest
int linearDngSide(DngFacts facts, {int width = 0, int height = 0, int maxSide = linearDngMaxSide}) {
  final w = facts.uprightWidth;
  final h = facts.uprightHeight;
  final long = math.max(w, h);
  var side = long;
  if (width > 0 || height > 0) {
    final scale = math.max(width / w, height / h);
    if (scale < 1) {
      side = math.max(1, (long * scale).ceil());
    }
  }
  return math.max(1, math.min(side, math.min(long, maxSide)));
}

// The TIFF and DNG tags read here
const _newSubfileType = 254;
const _imageWidth = 256;
const _imageLength = 257;
const _bitsPerSample = 258;
const _compressionTag = 259;
const _photometricTag = 262;
const _make = 271;
const _model = 272;
const _stripOffsets = 273;
const _orientationTag = 274;
const _samplesPerPixel = 277;
const _rowsPerStrip = 278;
const _stripByteCounts = 279;
const _planarConfiguration = 284;
const _dateTimeTag = 306;
const _predictorTag = 317;
const _tileWidth = 322;
const _tileLength = 323;
const _tileOffsets = 324;
const _tileByteCounts = 325;
const _subIfds = 330;
const _sampleFormat = 339;
const _jpegInterchangeFormat = 513;
const _jpegInterchangeFormatLength = 514;
const _xmpTag = 700;
const _exifIfd = 34665;
const _exposureTime = 33434;
const _fNumberTag = 33437;
const _isoTag = 34855;
const _dateTimeOriginalTag = 36867;
const _offsetTimeOriginalTag = 36881;
const _focalLengthTag = 37386;
const _dngVersion = 50706;
const _uniqueCameraModelTag = 50708;
const _linearizationTable = 50712;
const _blackLevelRepeatDim = 50713;
const _blackLevelTag = 50714;
const _whiteLevelTag = 50717;
const _defaultCropOrigin = 50719;
const _defaultCropSize = 50720;
const _colorMatrix1 = 50721;
const _colorMatrix2 = 50722;
const _analogBalanceTag = 50727;
const _asShotNeutralTag = 50728;
const _baselineExposureTag = 50730;
const _calibrationIlluminant1 = 50778;
const _calibrationIlluminant2 = 50779;
const _activeArea = 50829;

// The compressions
const _none = 1;
const _oldJpeg = 6;
const _jpeg = 7;
const _deflate = 8;
const _adobeDeflate = 32946;

// The sizes of the TIFF field types, in bytes
const _typeSizes = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 6: 1, 7: 1, 8: 2, 9: 4, 10: 8, 11: 4, 12: 8, 13: 4};

/// The first bytes of a file, read once for its head: the IFDs of a DNG are nearly always there
const _headWindow = 64 * 1024;

/// The largest value of a tag read (an XMP packet, a linearization table, the offsets of many tiles)
const _maxValueBytes = 4 * 1024 * 1024;

/// The most bytes a head reads past its first [_headWindow]: more than the offsets and byte counts of the most tiles,
/// an XMP packet and a linearization table take
const _maxHeadBytes = 8 * 1024 * 1024;

/// The longest text read of a tag: a make, a model or a date
const _maxTextBytes = 256;

/// The longest XMP packet read
const _maxXmpBytes = 1024 * 1024;

/// The most cells of a black level pattern averaged
const _maxBlackCells = 256;

/// The most entries of a linearization table: one per value of a 16 bit sample
const _maxLinearization = 65536;

class _Entry {
  const _Entry(this.type, this.count, this.at);

  final int type;
  final int count;

  /// Where the value is in the file: in the entry itself when it fits in four bytes
  final int at;
}

/// The reads of a head: from the first [_headWindow] bytes when they hold what is asked, else from the file
class _HeadReader {
  _HeadReader(this._read, this.length);

  final ByteRangeReader _read;
  final int length;
  Uint8List? _window;
  late Endian endian;

  /// The bytes read past the window
  int _spent = 0;

  Future<Uint8List> read(int offset, int count) async {
    if (offset < 0 || count < 0 || offset + count > length) {
      throw const LinearDngException('a value points out of the file');
    }
    final window = _window ??= await _read(0, math.min(_headWindow, length));
    if (offset + count <= window.length) {
      return Uint8List.sublistView(window, offset, offset + count);
    }
    _spent += count;
    if (_spent > _maxHeadBytes) {
      throw const LinearDngException('a head larger than a head may be');
    }
    final bytes = await _read(offset, count);
    if (bytes.length < count) {
      throw const LinearDngException('the file is cut short');
    }
    return bytes;
  }

  Future<Map<int, _Entry>> ifd(int offset, {List<int>? next}) async {
    final count = ByteData.sublistView(await read(offset, 2)).getUint16(0, endian);
    if (count == 0 || count > 1000) {
      throw const LinearDngException('a damaged IFD');
    }
    final table = ByteData.sublistView(await read(offset + 2, count * 12 + 4));
    final entries = <int, _Entry>{};
    for (var index = 0; index < count; index++) {
      final at = index * 12;
      final tag = table.getUint16(at, endian);
      final type = table.getUint16(at + 2, endian);
      final valueCount = table.getUint32(at + 4, endian);
      final size = (_typeSizes[type] ?? 0) * valueCount;
      if (size == 0) {
        continue;
      }
      entries[tag] = _Entry(type, valueCount, size <= 4 ? offset + 2 + at + 8 : table.getUint32(at + 8, endian));
    }
    next?.add(table.getUint32(count * 12, endian));
    return entries;
  }

  /// The first values of [entry], at most [max] of them, as numbers: integers, or doubles for the rationals and
  /// floating point types (a tag holds what the head needs of it; whatever follows is not read). A rational of no
  /// denominator or a floating point value that is not a number is 0, or a [LinearDngException] when [strict] (the tags
  /// of the image, whose values the reader computes with)
  Future<List<num>> numbers(_Entry? entry, {required int max, bool strict = false}) async {
    final values = await _values(entry, max);
    if (values == null) {
      return const [];
    }
    return List<num>.generate(values.count, (index) => values.at(index, strict: strict), growable: false);
  }

  /// The first values of [entry], at most [max] of them, as unsigned 32 bit integers (the offsets and byte counts of
  /// the strips or tiles): empty without the tag. They are SHORT or LONG, as TIFF says (this reader knows no BigTIFF):
  /// any other type is a [LinearDngException]
  Future<Uint32List> unsigned(_Entry? entry, {required int max}) async {
    if (entry != null && max > 0 && entry.type != 3 && entry.type != 4) {
      throw LinearDngException('strip or tile offsets of the TIFF type ${entry.type}');
    }
    final values = await _values(entry, max);
    if (values == null) {
      return Uint32List(0);
    }
    final out = Uint32List(values.count);
    for (var index = 0; index < out.length; index++) {
      out[index] = values.at(index).toInt();
    }
    return out;
  }

  /// The bytes of the first values of [entry], at most [max] of them; null without the tag or for a text
  Future<_Values?> _values(_Entry? entry, int max) async {
    if (entry == null || entry.type == 2 || max <= 0) {
      return null;
    }
    final size = _typeSizes[entry.type]!;
    final count = math.min(entry.count, max);
    if (count * size > _maxValueBytes) {
      throw const LinearDngException('a value too large');
    }
    return _Values(ByteData.sublistView(await read(entry.at, count * size)), entry.type, size, count, endian);
  }

  Future<int?> integer(_Entry? entry) async {
    final values = await numbers(entry, max: 1);
    return values.isEmpty ? null : values.first.toInt();
  }

  /// The text of [entry], its first [max] bytes at most
  Future<String?> text(_Entry? entry, {int max = _maxTextBytes}) async {
    if (entry == null || (entry.type != 2 && entry.type != 1 && entry.type != 7)) {
      return null;
    }
    final bytes = await read(entry.at, math.min(entry.count, max));
    final end = bytes.indexOf(0);
    final value = String.fromCharCodes(end < 0 ? bytes : Uint8List.sublistView(bytes, 0, end)).trim();
    return value.isEmpty ? null : value;
  }
}

/// The values of a tag as read: [count] values of [type], [size] bytes each, in [data]
class _Values {
  const _Values(this.data, this.type, this.size, this.count, this.endian);

  final ByteData data;
  final int type;
  final int size;
  final int count;
  final Endian endian;

  /// The value [index]: a rational of no denominator or a floating point value that is not a number is 0, or a
  /// [LinearDngException] when [strict]
  num at(int index, {bool strict = false}) {
    final at = index * size;
    final value = switch (type) {
      1 || 7 => data.getUint8(at),
      6 => data.getInt8(at),
      3 => data.getUint16(at, endian),
      8 => data.getInt16(at, endian),
      4 || 13 => data.getUint32(at, endian),
      9 => data.getInt32(at, endian),
      5 => _ratio(data.getUint32(at, endian), data.getUint32(at + 4, endian)),
      10 => _ratio(data.getInt32(at, endian), data.getInt32(at + 4, endian)),
      11 => data.getFloat32(at, endian),
      _ => data.getFloat64(at, endian),
    };
    if (value is double && !value.isFinite) {
      if (strict) {
        throw const LinearDngException('a value of the image that is not a number');
      }
      return 0;
    }
    return value;
  }

  // A rational of no denominator: NaN, which [at] takes as it says
  static double _ratio(int numerator, int denominator) => denominator == 0 ? double.nan : numerator / denominator;
}

/// The head of the DNG [read] reads, [length] bytes long: null when it is no TIFF with a DNGVersion tag or has no full
/// size image. Reads its IFDs by ranges. Throws [LinearDngException] on a damaged head, errors of [read] come as they
/// are.
Future<DngHead?> readDngHead(ByteRangeReader read, int length) => _guarded(read, (read) => _readDngHead(read, length));

/// [body] given [read], with the errors [read] throws coming as they are (the file system, the network, a share that
/// does not answer a range) and any other error of a damaged file as a [LinearDngException]
Future<T> _guarded<T>(ByteRangeReader read, Future<T> Function(ByteRangeReader read) body) async {
  try {
    return await body((offset, length) async {
      try {
        return await read(offset, length);
      } catch (error, stack) {
        throw _ReadError(error, stack);
      }
    });
  } on LinearDngException {
    rethrow;
  } on _ReadError catch (error) {
    Error.throwWithStackTrace(error.error, error.stack);
  } catch (error) {
    throw LinearDngException('a damaged file ($error)');
  }
}

/// An error of the reader of a file, carried through [_guarded] as it is
class _ReadError implements Exception {
  const _ReadError(this.error, this.stack);

  final Object error;
  final StackTrace stack;
}

Future<DngHead?> _readDngHead(ByteRangeReader read, int length) async {
  if (length < 16) {
    return null;
  }
  final reader = _HeadReader(read, length);
  final header = await reader.read(0, 8);
  final little = header[0] == 0x49 && header[1] == 0x49;
  final big = header[0] == 0x4D && header[1] == 0x4D;
  if (!little && !big) {
    return null;
  }
  reader.endian = little ? Endian.little : Endian.big;
  final data = ByteData.sublistView(header);
  if (data.getUint16(2, reader.endian) != 42) {
    return null;
  }
  final next = <int>[];
  final ifd0 = await reader.ifd(data.getUint32(4, reader.endian), next: next);
  if (!ifd0.containsKey(_dngVersion)) {
    return null;
  }

  // The full size image: IFD0, or one of its SubIFDs when IFD0 is a preview; the JPEG previews on the way
  final candidates = <Map<int, _Entry>>[ifd0];
  for (final offset in await reader.numbers(ifd0[_subIfds], max: 16)) {
    if (candidates.length < 16 && offset.toInt() > 0) {
      candidates.add(await reader.ifd(offset.toInt()));
    }
  }
  if (next.isNotEmpty && next.first > 0 && next.first < length) {
    try {
      candidates.add(await reader.ifd(next.first));
    } on LinearDngException {
      // A damaged IFD1 loses its thumbnail only
    }
  }
  Map<int, _Entry>? main;
  final previews = <DngPreview>[];
  for (final ifd in candidates) {
    final kind = await reader.integer(ifd[_newSubfileType]) ?? 0;
    if (kind == 0 && main == null && ifd.containsKey(_photometricTag) && !ifd.containsKey(_jpegInterchangeFormat)) {
      main = ifd;
    } else if (kind & 1 == 1 || ifd.containsKey(_jpegInterchangeFormat)) {
      final preview = await _previewOf(reader, ifd);
      if (preview != null) {
        previews.add(preview);
      }
    }
  }
  if (main == null) {
    return null;
  }
  previews.sort((a, b) => (b.width * b.height).compareTo(a.width * a.height));

  final width = await reader.integer(main[_imageWidth]) ?? 0;
  final height = await reader.integer(main[_imageLength]) ?? 0;
  final samples = math.max(1, await reader.integer(main[_samplesPerPixel]) ?? 1);
  final bits = await reader.numbers(main[_bitsPerSample], max: 1);
  final bitsPerSample = bits.isEmpty ? 1 : bits.first.toInt();
  final tiled = main.containsKey(_tileOffsets);
  final rowsPerStrip = await reader.integer(main[_rowsPerStrip]) ?? height;
  final formats = await reader.numbers(main[_sampleFormat], max: 3);

  // The levels, per sample (of the three this reader takes at most): the black level the mean of its repeat pattern
  final repeat = await reader.numbers(main[_blackLevelRepeatDim], max: 2);
  final cells = repeat.length == 2 ? math.max(1, repeat[0].toInt() * repeat[1].toInt()) : 1;
  // A pattern of more cells than a camera writes: its first value
  final pattern = cells <= _maxBlackCells && samples <= 3 ? cells * samples : 0;
  final blacks = await reader.numbers(main[_blackLevelTag], strict: true, max: math.max(1, pattern));
  final black = List<double>.generate(math.min(samples, 3), (sample) {
    if (blacks.isEmpty) {
      return 0;
    }
    if (pattern == 0 || blacks.length < pattern) {
      return blacks.first.toDouble();
    }
    var sum = 0.0;
    for (var cell = 0; cell < cells; cell++) {
      sum += blacks[cell * samples + sample];
    }
    return sum / cells;
  });
  final whites = await reader.numbers(main[_whiteLevelTag], strict: true, max: 3);
  final defaultWhite = bitsPerSample >= 32 || bitsPerSample < 0 ? 0xFFFFFFFF : (1 << bitsPerSample) - 1;
  final white = List<double>.generate(
    math.min(samples, 3),
    (sample) => whites.isEmpty ? defaultWhite.toDouble() : whites[math.min(sample, whites.length - 1)].toDouble(),
  );
  final table = await reader.numbers(main[_linearizationTable], max: _maxLinearization);

  // The crop: the active area, then the default crop within it
  // One value more than taken: a tag of another length is left aside, as it was before it was bounded
  final area = await reader.numbers(main[_activeArea], strict: true, max: 5);
  var top = area.length == 4 ? area[0].toInt() : 0;
  var left = area.length == 4 ? area[1].toInt() : 0;
  var cropHeight = area.length == 4 ? area[2].toInt() - top : height;
  var cropWidth = area.length == 4 ? area[3].toInt() - left : width;
  final origin = await reader.numbers(main[_defaultCropOrigin], strict: true, max: 3);
  final size = await reader.numbers(main[_defaultCropSize], strict: true, max: 3);
  if (origin.length == 2 && size.length == 2) {
    left += origin[0].round();
    top += origin[1].round();
    cropWidth = size[0].round();
    cropHeight = size[1].round();
  }
  left = left.clamp(0, math.max(0, width - 1));
  top = top.clamp(0, math.max(0, height - 1));
  cropWidth = cropWidth.clamp(0, width - left);
  cropHeight = cropHeight.clamp(0, height - top);

  // The colour matrix: the one of a daylight illuminant when there are two
  final matrix1 = await reader.numbers(ifd0[_colorMatrix1], strict: true, max: 9);
  final matrix2 = await reader.numbers(ifd0[_colorMatrix2], strict: true, max: 9);
  final illuminant1 = await reader.integer(ifd0[_calibrationIlluminant1]) ?? 0;
  final illuminant2 = await reader.integer(ifd0[_calibrationIlluminant2]) ?? 0;
  final useSecond =
      matrix2.length >= 9 && (matrix1.length < 9 || _isDaylight(illuminant2) && !_isDaylight(illuminant1));
  final matrix = useSecond ? matrix2 : matrix1;
  final neutral = await reader.numbers(ifd0[_asShotNeutralTag], strict: true, max: 3);
  final balance = await reader.numbers(ifd0[_analogBalanceTag], strict: true, max: 3);
  final exposure = await reader.numbers(ifd0[_baselineExposureTag], strict: true, max: 1);

  // The EXIF, in IFD0 or its EXIF IFD
  final exifOffset = await reader.integer(ifd0[_exifIfd]);
  Map<int, _Entry> exif = const {};
  if (exifOffset != null && exifOffset > 0) {
    try {
      exif = await reader.ifd(exifOffset);
    } on LinearDngException {
      // The EXIF lost, the image kept
    }
  }
  Future<double?> real(int tag) async {
    final values = await reader.numbers(exif[tag] ?? ifd0[tag], max: 1);
    return values.isEmpty || values.first <= 0 ? null : values.first.toDouble();
  }

  final xmp = await reader.text(ifd0[_xmpTag], max: _maxXmpBytes);
  final blockWidth = tiled ? await reader.integer(main[_tileWidth]) ?? 0 : width;
  final blockHeight = tiled
      ? await reader.integer(main[_tileLength]) ?? 0
      : (rowsPerStrip <= 0 || rowsPerStrip > height ? height : rowsPerStrip);
  final photometric = await reader.integer(main[_photometricTag]) ?? -1;
  // The strips or tiles of a LinearRaw image: no more offsets and byte counts are read than it has, none for an image
  // its sizes refuse, and an image of more than [linearDngMaxBlocks] is refused (the image of any other DNG is not
  // this reader's: none read)
  final blocks =
      photometric == linearRawPhotometric &&
          width > 0 &&
          height > 0 &&
          width <= linearDngMaxDimension &&
          height <= linearDngMaxDimension &&
          blockWidth > 0 &&
          blockHeight > 0
      ? ((width + blockWidth - 1) ~/ blockWidth) * ((height + blockHeight - 1) ~/ blockHeight)
      : 0;
  if (blocks > linearDngMaxBlocks) {
    throw LinearDngException('an image of $blocks strips or tiles');
  }
  return DngHead(
    bigEndian: big,
    width: width,
    height: height,
    photometric: photometric,
    compression: await reader.integer(main[_compressionTag]) ?? _none,
    predictor: await reader.integer(main[_predictorTag]) ?? 1,
    bitsPerSample: bitsPerSample,
    samplesPerPixel: samples,
    planar: await reader.integer(main[_planarConfiguration]) ?? 1,
    unsignedIntegers: formats.every((format) => format == 1),
    tiled: tiled,
    blockWidth: blockWidth,
    blockHeight: blockHeight,
    offsets: await reader.unsigned(main[tiled ? _tileOffsets : _stripOffsets], max: blocks),
    byteCounts: await reader.unsigned(main[tiled ? _tileByteCounts : _stripByteCounts], max: blocks),
    blackLevel: black,
    whiteLevel: white,
    linearization: table.isEmpty ? null : Uint16List.fromList([for (final value in table) value.toInt()]),
    cropLeft: left,
    cropTop: top,
    cropWidth: cropWidth,
    cropHeight: cropHeight,
    orientation: (await reader.integer(ifd0[_orientationTag]) ?? 1).clamp(1, 8),
    colorMatrix: matrix.length >= 9 ? [for (final value in matrix.take(9)) value.toDouble()] : null,
    illuminant: useSecond ? illuminant2 : illuminant1,
    asShotNeutral: neutral.length >= 3 && neutral.take(3).every((value) => value > 0)
        ? [for (final value in neutral.take(3)) value.toDouble()]
        : null,
    analogBalance: balance.length >= 3 && balance.take(3).every((value) => value > 0)
        ? [for (final value in balance.take(3)) value.toDouble()]
        : const [1, 1, 1],
    baselineExposure: exposure.isEmpty ? 0 : exposure.first.toDouble().clamp(-10.0, 10.0),
    previews: previews,
    make: await reader.text(ifd0[_make]),
    model: await reader.text(ifd0[_model]),
    uniqueCameraModel: await reader.text(ifd0[_uniqueCameraModelTag]),
    dateTimeOriginal: await reader.text(exif[_dateTimeOriginalTag] ?? ifd0[_dateTimeOriginalTag]),
    offsetTimeOriginal: await reader.text(exif[_offsetTimeOriginalTag]),
    dateTime: await reader.text(ifd0[_dateTimeTag]),
    exposureSeconds: await real(_exposureTime),
    fNumber: await real(_fNumberTag),
    focalLength: await real(_focalLengthTag),
    iso: (await real(_isoTag))?.round(),
    xmp: xmp,
  );
}

/// The largest JPEG preview read: the previews of DNGs are a few MB at most
const _maxPreviewBytes = 32 * 1024 * 1024;

/// The JPEG preview [ifd] holds, null when it holds none this app decodes (a baseline JPEG of 8 bit samples, at most
/// [_maxPreviewBytes] long)
Future<DngPreview?> _previewOf(_HeadReader reader, Map<int, _Entry> ifd) async {
  final compression = await reader.integer(ifd[_compressionTag]) ?? _none;
  final width = await reader.integer(ifd[_imageWidth]) ?? 0;
  final height = await reader.integer(ifd[_imageLength]) ?? 0;
  int? offset;
  int? length;
  if (ifd.containsKey(_jpegInterchangeFormat)) {
    offset = await reader.integer(ifd[_jpegInterchangeFormat]);
    length = await reader.integer(ifd[_jpegInterchangeFormatLength]);
  } else if (compression == _jpeg || compression == _oldJpeg) {
    // One value more than taken: a preview of more strips is left aside
    final offsets = await reader.numbers(ifd[_stripOffsets], max: 2);
    final counts = await reader.numbers(ifd[_stripByteCounts], max: 2);
    if (offsets.length == 1 && counts.length == 1) {
      offset = offsets.first.toInt();
      length = counts.first.toInt();
    }
  }
  final bits = await reader.numbers(ifd[_bitsPerSample], max: 1);
  if (offset == null ||
      length == null ||
      length < 4 ||
      length > _maxPreviewBytes ||
      offset + length > reader.length ||
      width <= 0) {
    return null;
  }
  if (bits.isNotEmpty && bits.first != 8) {
    return null;
  }
  final start = await reader.read(offset, 2);
  if (start[0] != 0xFF || start[1] != 0xD8) {
    return null;
  }
  return DngPreview(offset: offset, length: length, width: width, height: height);
}

// The daylight illuminants of EXIF LightSource: daylight, flash, fine weather, cloudy, shade, D55, D65, D75, D50
bool _isDaylight(int illuminant) => const {1, 4, 9, 10, 11, 20, 21, 22, 23}.contains(illuminant);

/// The XYZ of the white of the EXIF LightSource [illuminant], Y = 1: D65 for the unknown ones
List<double> _illuminantWhite(int illuminant) => switch (illuminant) {
  17 || 3 || 24 => const [1.09850, 1, 0.35585], // Standard light A, tungsten, ISO studio tungsten
  20 => const [0.95682, 1, 0.92149], // D55
  22 => const [0.94972, 1, 1.22638], // D75
  23 => const [0.96422, 1, 0.82521], // D50
  2 || 14 => const [0.99187, 1, 0.67395], // Fluorescent, cool white: F2
  _ => const [0.95047, 1, 1.08883], // D65 and daylight
};

const _d50 = [0.96422, 1.0, 0.82521];

// XYZ (D50) to linear sRGB, the Bradford adapted matrix (Lindbloom)
const _xyzD50ToSrgb = [
  3.1338561, -1.6168667, -0.4906146, //
  -0.9787684, 1.9161415, 0.0334540, //
  0.0719453, -0.2289914, 1.4052427,
];

const _bradford = [
  0.8951, 0.2664, -0.1614, //
  -0.7502, 1.7135, 0.0367, //
  0.0389, -0.0685, 1.0296,
];

List<double> _multiply(List<double> a, List<double> b) => List<double>.generate(9, (index) {
  final row = index ~/ 3;
  final column = index % 3;
  return a[row * 3] * b[column] + a[row * 3 + 1] * b[3 + column] + a[row * 3 + 2] * b[6 + column];
}, growable: false);

List<double> _apply(List<double> m, List<double> v) => [
  m[0] * v[0] + m[1] * v[1] + m[2] * v[2],
  m[3] * v[0] + m[4] * v[1] + m[5] * v[2],
  m[6] * v[0] + m[7] * v[1] + m[8] * v[2],
];

List<double> _diagonal(List<double> v) => [v[0], 0, 0, 0, v[1], 0, 0, 0, v[2]];

List<double> _invert(List<double> m) {
  final a = m[4] * m[8] - m[5] * m[7];
  final b = m[5] * m[6] - m[3] * m[8];
  final c = m[3] * m[7] - m[4] * m[6];
  final determinant = m[0] * a + m[1] * b + m[2] * c;
  if (determinant.abs() < 1e-12 || !determinant.isFinite) {
    throw const LinearDngException('a colour matrix that does not invert');
  }
  final f = 1 / determinant;
  return [
    a * f,
    (m[2] * m[7] - m[1] * m[8]) * f,
    (m[1] * m[5] - m[2] * m[4]) * f,
    b * f,
    (m[0] * m[8] - m[2] * m[6]) * f,
    (m[2] * m[3] - m[0] * m[5]) * f,
    c * f,
    (m[1] * m[6] - m[0] * m[7]) * f,
    (m[0] * m[4] - m[1] * m[3]) * f,
  ];
}

/// The Bradford adaptation of the white [from] to the white [to] (XYZ)
List<double> _adaptation(List<double> from, List<double> to) {
  final source = _apply(_bradford, from);
  final target = _apply(_bradford, to);
  return _multiply(
    _invert(_bradford),
    _multiply(_diagonal([target[0] / source[0], target[1] / source[1], target[2] / source[2]]), _bradford),
  );
}

/// How the camera values of [head] become linear sRGB: [neutral], the camera neutral (its largest value 1) to divide
/// them by, then [matrix] (3 x 3 by rows), whose rows each sum to 1 (a neutral stays neutral)
({List<double> neutral, List<double> matrix}) linearDngColour(DngHead head) {
  final colorMatrix = head.colorMatrix;
  if (colorMatrix == null) {
    // No profile (not a conforming DNG): the camera values are taken for linear sRGB, balanced by the neutral when
    // there is one (divided by it, which takes its colour cast off)
    final neutral = _normalised(head.asShotNeutral ?? const [1, 1, 1]);
    return (neutral: neutral, matrix: _diagonal(const [1, 1, 1]));
  }
  final xyzToCamera = _multiply(_diagonal(head.analogBalance), colorMatrix);
  final neutral = _normalised(head.asShotNeutral ?? _apply(xyzToCamera, _illuminantWhite(head.illuminant)));
  final cameraToXyz = _invert(xyzToCamera);
  final white = _apply(cameraToXyz, neutral);
  if (white[1] <= 0 || white.any((value) => !value.isFinite || value <= 0)) {
    throw const LinearDngException('a camera neutral the colour matrix does not take to a white');
  }
  final whiteXyz = [white[0] / white[1], 1.0, white[2] / white[1]];
  var pcsToCamera = _multiply(xyzToCamera, _invert(_adaptation(whiteXyz, _d50)));
  final scale = _apply(pcsToCamera, _d50).reduce(math.max);
  pcsToCamera = [for (final value in pcsToCamera) value / scale];
  final cameraToPcs = _invert(pcsToCamera);
  return (neutral: neutral, matrix: _multiply(_multiply(_xyzD50ToSrgb, cameraToPcs), _diagonal(neutral)));
}

List<double> _normalised(List<double> values) {
  final largest = values.take(3).reduce(math.max);
  if (largest <= 0 || !largest.isFinite) {
    throw const LinearDngException('a camera neutral of no value');
  }
  return [for (final value in values.take(3)) value / largest];
}

/// The LinearRaw DNG [read] reads, [length] bytes long, as an upright RGBA picture at most [maxSide] pixels on its long
/// side (the head read first, or [head] when the caller has it). Reads the file by ranges, a band of rows at a time.
/// Throws [LinearDngException] for a file it does not read (not a LinearRaw DNG, a kind left out, a damaged or cut
/// file); errors of [read] are not caught.
Future<TiffPixels> decodeLinearDng(ByteRangeReader read, int length, {required int maxSide, DngHead? head}) =>
    _guarded(read, (read) async {
      final dng = head ?? await _readDngHead(read, length);
      if (dng == null) {
        throw const LinearDngException('not a DNG');
      }
      // Every size the file declares bounded before anything is allocated or read
      final refusal = dng.refusal ?? dng._sizeRefusal(length);
      if (refusal != null) {
        throw LinearDngException(refusal);
      }
      final colour = linearDngColour(dng);
      final scaler = _LinearScaler(dng, colour.neutral, colour.matrix, math.max(1, maxSide));
      await _Rows(dng, read, length).forEach(scaler);
      return uprightTiffPixels(scaler.finish(), dng.orientation);
    });

/// The bytes a band of rows takes at most when read at once
const _bandBytes = 4 * 1024 * 1024;

/// The largest row of tiles held
const _maxInflated = 64 * 1024 * 1024;

/// The bytes of a compressed strip or tile read at once
const _inflateRead = 64 * 1024;

/// The bytes given to the inflater at once: what comes out of them is taken a chunk at a time, and the inflating stops
/// once the image is whole
const _inflateSlice = 8 * 1024;

/// The most bytes a strip or a tile of [expected] bytes may take compressed: Deflate grows what it cannot shrink by a
/// few bytes per block of 64 KiB, and zlib adds a few more
int _compressedBound(int expected) => expected + (expected >> 8) + 1024;

/// The rows of the crop of a DNG, top to bottom, read by ranges
class _Rows {
  _Rows(this.head, this._read, this._length)
    : _pixelBytes = head.samplesPerPixel * (head.bitsPerSample ~/ 8),
      _sixteen = head.bitsPerSample == 16;

  final DngHead head;
  final ByteRangeReader _read;
  final int _length;
  final int _pixelBytes;
  final bool _sixteen;

  Future<void> forEach(_LinearScaler scaler) => head.tiled ? _tiles(scaler) : _strips(scaler);

  Future<Uint8List> _range(int offset, int count) async {
    if (offset < 0 || count <= 0 || offset + count > _length) {
      throw const LinearDngException('a strip or a tile is out of the file: the file is cut short');
    }
    final bytes = await _read(offset, count);
    if (bytes.length < count) {
      throw const LinearDngException('the file is cut short');
    }
    return bytes;
  }

  /// The samples of [bytes] as the scaler reads them: 16 bit samples in the order of this computer, in a copy when
  /// they must be turned or aligned (never in the buffer of the reader)
  TypedData _samples(Uint8List bytes, {required bool owned}) {
    if (!_sixteen) {
      return bytes;
    }
    var data = bytes;
    final swap = head.bigEndian != (Endian.host == Endian.big);
    if ((swap && !owned) || data.offsetInBytes.isOdd) {
      data = Uint8List.fromList(bytes);
    }
    if (swap) {
      for (var at = 0; at + 1 < data.length; at += 2) {
        final first = data[at];
        data[at] = data[at + 1];
        data[at + 1] = first;
      }
    }
    return data.buffer.asUint16List(data.offsetInBytes, data.length ~/ 2);
  }

  /// Undoes the horizontal predictor of [rows] rows of [width] pixels at the start of [samples], when there is one
  void _unpredict(Uint8List samples, int width, int rows) {
    if (head.predictor != 2) {
      return;
    }
    undoHorizontalPredictor(
      samples,
      width: width,
      rows: rows,
      samplesPerPixel: head.samplesPerPixel,
      bytesPerSample: head.bitsPerSample ~/ 8,
      endian: head.bigEndian ? Endian.big : Endian.little,
    );
  }

  /// The compressed strip or tile [index], [count] bytes long, inflated as it is read, a range at a time: [take] is
  /// given what comes out, a chunk at a time, until [needed] bytes came out. Its image fills [full] bytes: the stream
  /// may hold no more than that could take compressed. Throws [LinearDngException] when it is damaged or holds fewer
  /// than [needed] bytes.
  Future<void> _inflate(int index, int full, int needed, void Function(List<int> chunk) take) async {
    final offset = head.offsets[index];
    final count = head.byteCounts[index];
    if (count <= 0 || count > _compressedBound(full)) {
      throw LinearDngException('a compressed strip or tile of $count bytes for an image of $full bytes');
    }
    final out = _Inflated(needed, take);
    final inflater = ZLibDecoder().startChunkedConversion(out);
    try {
      for (var at = 0; at < count && !out.whole; at += _inflateRead) {
        final bytes = await _range(offset + at, math.min(_inflateRead, count - at));
        for (var slice = 0; slice < bytes.length && !out.whole; slice += _inflateSlice) {
          inflater.addSlice(bytes, slice, math.min(bytes.length, slice + _inflateSlice), false);
        }
      }
      if (!out.whole) {
        inflater.close();
      }
    } on _Whole {
      // The image is whole: the rest of the stream is not inflated
    } on FormatException catch (error) {
      throw LinearDngException('damaged Deflate data: ${error.message}');
    }
    if (!out.whole) {
      throw const LinearDngException('a strip or a tile shorter than its image: the file is damaged or cut short');
    }
  }

  Future<void> _strips(_LinearScaler scaler) async {
    final rowBytes = head.width * _pixelBytes;
    final rowsPerStrip = head.blockHeight;
    final end = head.cropTop + head.cropHeight;
    final bandRows = math.max(1, _bandBytes ~/ rowBytes);
    final spp = head.samplesPerPixel;
    // A band of the rows of a compressed strip as they are inflated
    Uint8List? band;
    var y = head.cropTop;
    while (y < end) {
      final strip = y ~/ rowsPerStrip;
      final stripTop = strip * rowsPerStrip;
      final stripRows = math.min(rowsPerStrip, head.height - stripTop);
      final last = math.min(stripTop + stripRows, end);
      if (head.compression == _none) {
        final rows = math.min(bandRows, last - y);
        final bytes = await _range(head.offsets[strip] + (y - stripTop) * rowBytes, rows * rowBytes);
        final samples = _samples(bytes, owned: false);
        for (var row = 0; row < rows; row++) {
          scaler.add(y + row, samples, row * head.width * spp);
        }
        y += rows;
        continue;
      }
      // Inflated as it is read, from the top of the strip to the last row needed, a band of rows at a time
      final rows = band ??= Uint8List(math.min(bandRows, rowsPerStrip) * rowBytes);
      var filled = 0;
      var bandTop = stripTop;
      void flush() {
        final count = filled ~/ rowBytes;
        _unpredict(rows, head.width, count);
        final samples = _samples(rows, owned: true);
        for (var row = 0; row < count; row++) {
          final at = bandTop + row;
          if (at >= head.cropTop && at < end) {
            scaler.add(at, samples, row * head.width * spp);
          }
        }
        bandTop += count;
        filled = 0;
      }

      await _inflate(strip, stripRows * rowBytes, (last - stripTop) * rowBytes, (chunk) {
        var from = 0;
        while (from < chunk.length) {
          final taken = math.min(chunk.length - from, rows.length - filled);
          rows.setRange(filled, filled + taken, chunk, from);
          filled += taken;
          from += taken;
          if (filled == rows.length) {
            flush();
          }
        }
      });
      if (filled > 0) {
        flush();
      }
      y = last;
    }
  }

  Future<void> _tiles(_LinearScaler scaler) async {
    final tileWidth = head.blockWidth;
    final tileHeight = head.blockHeight;
    final across = (head.width + tileWidth - 1) ~/ tileWidth;
    // Bounded by the head (DngHead.refusal): a row of tiles is at most _maxInflated
    final tileBytes = tileWidth * tileHeight * _pixelBytes;
    final rowBytes = across * tileWidth * _pixelBytes;
    final band = Uint8List(rowBytes * tileHeight);
    final inflated = head.compression == _none ? null : Uint8List(tileBytes);
    final end = head.cropTop + head.cropHeight;
    for (var down = head.cropTop ~/ tileHeight; down * tileHeight < end; down++) {
      // The tiles of the band side by side, row after row, as one picture as wide as the tiles
      for (var column = 0; column < across; column++) {
        final index = down * across + column;
        final Uint8List tile;
        if (inflated == null) {
          // Read at its size, whatever byte count it declares (the predictor goes with a compression only)
          tile = await _range(head.offsets[index], tileBytes);
        } else {
          var filled = 0;
          await _inflate(index, tileBytes, tileBytes, (chunk) {
            final taken = math.min(chunk.length, tileBytes - filled);
            inflated.setRange(filled, filled + taken, chunk);
            filled += taken;
          });
          tile = inflated;
          _unpredict(tile, tileWidth, tileHeight);
        }
        for (var row = 0; row < tileHeight; row++) {
          band.setRange(
            row * rowBytes + column * tileWidth * _pixelBytes,
            row * rowBytes + (column + 1) * tileWidth * _pixelBytes,
            tile,
            row * tileWidth * _pixelBytes,
          );
        }
      }
      final samples = _samples(band, owned: true);
      final top = down * tileHeight;
      for (var y = math.max(top, head.cropTop); y < math.min(top + tileHeight, end); y++) {
        scaler.add(y, samples, (y - top) * across * tileWidth * head.samplesPerPixel);
      }
    }
  }
}

/// What a strip or a tile inflates to, given to [_take] a chunk at a time until [_needed] bytes came; then [_Whole]
/// stops the inflating
class _Inflated implements Sink<List<int>> {
  _Inflated(this._needed, this._take);

  final int _needed;
  final void Function(List<int> chunk) _take;
  var _received = 0;

  bool get whole => _received >= _needed;

  @override
  void add(List<int> data) {
    if (whole) {
      throw const _Whole();
    }
    final taken = math.min(data.length, _needed - _received);
    _take(taken == data.length ? data : data.sublist(0, taken));
    _received += taken;
    if (whole) {
      throw const _Whole();
    }
  }

  @override
  void close() {}
}

/// Stops the inflating of a strip or a tile once its image is whole
class _Whole implements Exception {
  const _Whole();
}

/// The rows of the crop of a DNG averaged into a picture of at most a given long side, each pixel the mean of the
/// samples it covers, then rendered to sRGB one row of the picture at a time
class _LinearScaler {
  _LinearScaler(this.head, List<double> neutral, this._matrix, int maxSide)
    : _source = head.cropWidth,
      _sourceHeight = head.cropHeight,
      _neutral = neutral,
      _exposure = math.pow(2, head.baselineExposure).toDouble() {
    final long = math.max(_source, _sourceHeight);
    final scale = long <= maxSide ? 1.0 : maxSide / long;
    width = math.min(_source, math.max(1, (_source * scale).round()));
    height = math.min(_sourceHeight, math.max(1, (_sourceHeight * scale).round()));
    _pixels = Uint8List(width * height * 4);
    _sums = Float64List(width * 3);
    _column3 = Int32List(_source);
    _columnCount = Int32List(width);
    for (var x = 0; x < _source; x++) {
      final column = x * width ~/ _source;
      _column3[x] = column * 3;
      _columnCount[column]++;
    }
    // Each stored value: through the linearization table, at most the white level of its sample
    final values = 1 << head.bitsPerSample;
    final table = head.linearization;
    _tables = List.generate(3, (sample) {
      final white = head.whiteLevel[sample];
      final out = Float64List(values);
      for (var value = 0; value < values; value++) {
        final linear = table == null ? value : table[math.min(value, table.length - 1)];
        out[value] = math.min(linear.toDouble(), white);
      }
      return out;
    });
    for (var index = 0; index < _curve.length; index++) {
      final linear = index / (_curve.length - 1);
      final encoded = linear <= 0.0031308 ? 12.92 * linear : 1.055 * math.pow(linear, 1 / 2.4) - 0.055;
      _curve[index] = (encoded * 255 + 0.5).floor().clamp(0, 255);
    }
  }

  final DngHead head;
  final int _source;
  final int _sourceHeight;
  final List<double> _neutral;
  final List<double> _matrix;
  final double _exposure;
  late final int width;
  late final int height;
  late final Uint8List _pixels;
  late final Float64List _sums;
  late final Int32List _column3;
  late final Int32List _columnCount;
  late final List<Float64List> _tables;
  final _curve = Uint8List(16384);
  var _row = 0;
  var _rowsSummed = 0;

  /// The stored row [y], whose samples start at [start] in [samples] (Uint8List or Uint16List)
  void add(int y, TypedData samples, int start) {
    final row = (y - head.cropTop) * height ~/ _sourceHeight;
    if (row != _row && _rowsSummed > 0) {
      _flush();
    }
    _row = row;
    final spp = head.samplesPerPixel;
    var at = start + head.cropLeft * spp;
    final sums = _sums;
    final columns = _column3;
    final red = _tables[0];
    final green = _tables[1];
    final blue = _tables[2];
    if (samples is Uint16List) {
      for (var x = 0; x < _source; x++, at += spp) {
        final to = columns[x];
        sums[to] += red[samples[at]];
        sums[to + 1] += green[samples[at + 1]];
        sums[to + 2] += blue[samples[at + 2]];
      }
    } else {
      final bytes = samples as Uint8List;
      for (var x = 0; x < _source; x++, at += spp) {
        final to = columns[x];
        sums[to] += red[bytes[at]];
        sums[to + 1] += green[bytes[at + 1]];
        sums[to + 2] += blue[bytes[at + 2]];
      }
    }
    _rowsSummed++;
  }

  void _flush() {
    final m = _matrix;
    final black = head.blackLevel;
    final range = [for (var sample = 0; sample < 3; sample++) math.max(1e-9, head.whiteLevel[sample] - black[sample])];
    final top = _curve.length - 1;
    var out = _row * width * 4;
    for (var column = 0; column < width; column++) {
      final count = _columnCount[column] * _rowsSummed;
      final at = column * 3;
      // Black taken off, white at 1, the neutral divided out and the clipped highlights left white
      final r = _balanced(_sums[at], count, black[0], range[0], _neutral[0]);
      final g = _balanced(_sums[at + 1], count, black[1], range[1], _neutral[1]);
      final b = _balanced(_sums[at + 2], count, black[2], range[2], _neutral[2]);
      _sums[at] = 0;
      _sums[at + 1] = 0;
      _sums[at + 2] = 0;
      final linearR = (m[0] * r + m[1] * g + m[2] * b) * _exposure;
      final linearG = (m[3] * r + m[4] * g + m[5] * b) * _exposure;
      final linearB = (m[6] * r + m[7] * g + m[8] * b) * _exposure;
      _pixels[out] = _curve[(linearR.clamp(0.0, 1.0) * top).round()];
      _pixels[out + 1] = _curve[(linearG.clamp(0.0, 1.0) * top).round()];
      _pixels[out + 2] = _curve[(linearB.clamp(0.0, 1.0) * top).round()];
      _pixels[out + 3] = 255;
      out += 4;
    }
    _rowsSummed = 0;
  }

  static double _balanced(double sum, int count, double black, double range, double neutral) {
    final value = (sum / count - black) / range / neutral;
    return value <= 0 ? 0 : (value >= 1 ? 1 : value);
  }

  TiffPixels finish() {
    if (_rowsSummed > 0) {
      _flush();
    }
    return TiffPixels(_pixels, width, height);
  }
}

/// A [ByteRangeReader] over the file [file], opened by the caller
ByteRangeReader fileRangeReader(RandomAccessFile file) => (offset, length) async {
  await file.setPosition(offset);
  return file.read(length);
};

/// The head of the DNG at [path], read by ranges in a background isolate (a crafted head costs its reads there, never
/// the frames of the window); null when it is no DNG. Throws [LinearDngException] on a damaged head, and the errors of
/// the file system.
Future<DngHead?> readDngHeadOfFile(String path) => Isolate.run(() => _readHeadOfFile(path), debugName: 'DNG head');

Future<DngHead?> _readHeadOfFile(String path) async {
  final file = await File(path).open();
  try {
    return await readDngHead(fileRangeReader(file), await file.length());
  } finally {
    await file.close();
  }
}

/// The LinearRaw DNG at [path] decoded as [decodeLinearDng] does, in a background isolate: the file is read there by
/// ranges, and only the picture comes back
Future<TiffPixels> decodeLinearDngFile(String path, {required int maxSide}) =>
    Isolate.run(() => _decodeFile(path, maxSide), debugName: 'LinearRaw DNG');

Future<TiffPixels> _decodeFile(String path, int maxSide) async {
  final file = await File(path).open();
  try {
    return await decodeLinearDng(fileRangeReader(file), await file.length(), maxSide: maxSide);
  } finally {
    await file.close();
  }
}

/// The LinearRaw DNG at [path] as a JPEG of [quality], at most [maxSide] pixels on its long side, decoded and encoded in
/// one background isolate: what the AI features read of it (their own decoders take JPEG)
Future<Uint8List> linearDngJpegOfFile(String path, {int maxSide = linearDngMaxSide, int quality = 95}) =>
    Isolate.run(() async {
      final pixels = await _decodeFile(path, maxSide);
      final image = img.Image.fromBytes(
        width: pixels.width,
        height: pixels.height,
        bytes: pixels.rgba.buffer,
        bytesOffset: pixels.rgba.offsetInBytes,
        numChannels: 4,
      );
      return img.encodeJpg(image, quality: quality);
    }, debugName: 'LinearRaw DNG to JPEG');

/// [jpeg] with the XMP packet [xmp] (the one of a DNG: its GPano projection and crop) in an APP1 segment after its
/// start, as cameras write it; [jpeg] as it is without one, or with one larger than a segment holds
Uint8List jpegWithXmp(Uint8List jpeg, String? xmp) {
  if (xmp == null || jpeg.length < 2 || jpeg[0] != 0xFF || jpeg[1] != 0xD8) {
    return jpeg;
  }
  // The packet as the DNG holds it: its bytes, which the head read one per character
  final packet = Uint8List.fromList([for (final unit in xmp.codeUnits) unit & 0xFF]);
  const namespace = 'http://ns.adobe.com/xap/1.0/\x00';
  final length = 2 + namespace.length + packet.length;
  if (length > 0xFFFF) {
    return jpeg;
  }
  return (BytesBuilder(copy: false)
        ..add(const [0xFF, 0xD8, 0xFF, 0xE1])
        ..add([length >> 8, length & 0xFF])
        ..add(namespace.codeUnits)
        ..add(packet)
        ..add(Uint8List.sublistView(jpeg, 2)))
      .takeBytes();
}

/// The JPEG preview [preview] of the DNG at [path], read by its range
Future<Uint8List> readDngPreviewOfFile(String path, DngPreview preview) async {
  final file = await File(path).open();
  try {
    await file.setPosition(preview.offset);
    final bytes = await file.read(preview.length);
    if (bytes.length < preview.length) {
      throw const LinearDngException('the file is cut short');
    }
    return bytes;
  } finally {
    await file.close();
  }
}

/// Reads [url] by HTTP range requests, with [client]: the head of the file first, which tells its length. Throws
/// [LinearDngException] when the server does not answer a range as asked (it would send the whole file: the answer is
/// left at once, never downloaded), or does not tell the length of the file, and a [ShareStatusException] for an error
/// status (a 503 of a share that cannot read the file right now, a 404); never takes more than it asked for.
Future<({ByteRangeReader read, int length})> httpByteRanges(HttpClient client, Uri url) async {
  Future<(Uint8List, int?)> get(int offset, int length) async {
    final request = await client.getUrl(url);
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-${offset + length - 1}');
    final response = await request.close();
    final range = _contentRange.firstMatch(response.headers.value(HttpHeaders.contentRangeHeader) ?? '');
    final status = response.statusCode;
    if (status != HttpStatus.partialContent || range == null || int.parse(range[1]!) != offset) {
      // Left at once: a server that ignores the range sends the whole file
      try {
        (await response.detachSocket()).destroy();
      } catch (_) {
        // Gone already
      }
      if (status != HttpStatus.partialContent && status != HttpStatus.ok) {
        // An error of the share (the bridge cannot read the file right now, the file gone): not the file's, so not a
        // LinearDngException, which would mark the file as one that does not decode
        throw ShareStatusException(status);
      }
      throw LinearDngException(
        'the share answered ${response.statusCode} ${range == null ? 'without a range' : 'another range'} to a range',
      );
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
      if (builder.length >= length) {
        // What was asked for: the rest of a longer answer is not read
        break;
      }
    }
    final bytes = builder.takeBytes();
    return (bytes.length > length ? Uint8List.sublistView(bytes, 0, length) : bytes, int.tryParse(range[3]!));
  }

  final (head, total) = await get(0, _headWindow);
  if (total == null) {
    throw const LinearDngException('the share does not tell the length of the file');
  }
  final length = total;
  return (
    read: (int offset, int count) async {
      if (offset + count <= head.length) {
        return Uint8List.sublistView(head, offset, offset + count);
      }
      if (offset >= length) {
        return Uint8List(0);
      }
      return (await get(offset, math.min(count, length - offset))).$1;
    },
    length: length,
  );
}

/// The Content-Range of a partial answer: its first and last bytes, and the length of the file ("*" when unknown)
// (as parseContentRange of plex_file_system.dart reads it)
final _contentRange = RegExp(r'^\s*bytes\s+(\d+)-(\d+)/(\d+|\*)\s*$');

/// The head of the DNG at [url] (a share on the media bridge), read by HTTP ranges; null when it is no DNG
Future<DngHead?> readDngHeadOfUrl(HttpClient client, Uri url) async {
  final source = await httpByteRanges(client, url);
  return readDngHead(source.read, source.length);
}

/// The LinearRaw DNG at [url] decoded as [decodeLinearDng] does, read by HTTP ranges in a background isolate
Future<TiffPixels> decodeLinearDngUrl(Uri url, {required int maxSide}) =>
    Isolate.run(() => _decodeUrl(url, maxSide), debugName: 'LinearRaw DNG');

Future<TiffPixels> _decodeUrl(Uri url, int maxSide) async {
  final client = HttpClient()..autoUncompress = false;
  try {
    final source = await httpByteRanges(client, url);
    return await decodeLinearDng(source.read, source.length, maxSide: maxSide);
  } finally {
    client.close(force: true);
  }
}

/// The JPEG preview [preview] of the DNG at [url], read by its HTTP range
Future<Uint8List> readDngPreviewOfUrl(HttpClient client, Uri url, DngPreview preview) async {
  final source = await httpByteRanges(client, url);
  return source.read(preview.offset, preview.length);
}
