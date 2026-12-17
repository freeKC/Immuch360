// The camd track of a long Osmo 360 II recording (pull request 30): its record stream spread over several samples of
// the track, the first one holding the ftyp, free and mdat boxes, its mdat declaring the size of the whole stream, the
// later ones the bare records that carry on from it, the video data between them. Also the first Osmo 360 layout (a
// camd box after moov), which must read as before, and the presentation times of the stabilisation table, which must
// rise. The layout of the later samples is the one the pull request describes: no long recording was at hand. A long
// recording is stood in for by records padded to its size in bytes, in a file that is never built whole. The tests use
// only what the readers had before the follow-up of the review, so that they also run against the commit of the pull
// request alone, but for the count of the bytes walked (walked of readDjiMotion).

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/raw/camera_motion.dart';
import 'package:immich_mobile/domain/models/raw/stabilization.dart';
import 'package:immich_mobile/domain/services/raw/dji_motion.dart';
import 'package:immich_mobile/domain/services/raw/dji_osv.dart';
import 'package:immich_mobile/domain/services/raw/dual_fisheye_math.dart';
import 'package:immich_mobile/domain/services/raw/stabilization.dart';
import 'package:immich_mobile/domain/services/spherical_probe.dart';
import 'package:logging/logging.dart';

import '../../../fixtures/raw/dji_motion_slices.dart';
import '../../../fixtures/raw/dji_osv.stub.dart';
import '../../../fixtures/raw/insta360.stub.dart';
import '../spherical_probe_fixtures.dart';

// A reader of [file] that logs its reads in [reads]; [short] gives fewer bytes than asked at the offsets it names. A
// read at a negative offset throws, as it does on a file.
ByteRangeReader _reader(Uint8List file, {List<(int, int)>? reads, Map<int, int> short = const {}}) =>
    (int offset, int length) async {
      reads?.add((offset, length));
      if (offset < 0) {
        throw RangeError('a read at $offset');
      }
      final start = math.min(offset, file.length);
      final int given = math.min(length, short[offset] ?? length);
      final end = math.min(file.length, start + given);
      return Uint8List.sublistView(file, start, end);
    };

Future<CameraMotionTrack?> _read(
  Uint8List file, {
  List<(int, int)>? reads,
  Map<int, int> short = const {},
  int maxLength = djiMaxMotionLength,
  int chunkLength = djiMotionChunkLength,
}) => readDjiMotion(
  _reader(file, reads: reads, short: short),
  file.length,
  maxLength: maxLength,
  chunkLength: chunkLength,
);

const _twoTo32 = 0x100000000;

// djiMaxCamdRuns of dji_osv.dart, written out so that this file also builds against the readers of the pull request
const _maxRuns = 1024;

// The log records of the test running
final _logs = <LogRecord>[];

// The log lines of [level] or above, "logger: message"
List<String> _lines(Level level) => [
  for (final record in _logs)
    if (record.level >= level) '${record.loggerName}: ${record.message}',
];

// The quaternion of a turn of [degrees] about the unit [axis]
List<double> _turn(List<double> axis, double degrees) {
  final half = degrees * math.pi / 360;
  final s = math.sin(half);
  return [math.cos(half), axis[0] * s, axis[1] * s, axis[2] * s];
}

// The records of an Osmo 360 II camd stream, as [djiOsv2Records] writes them, cut where each frame begins: the header
// and the config first, then the attitude and second track records of frame k in piece k + 1
List<List<int>> _pieces(int frames) {
  const stamp0 = 2465177400;
  return [
    djiOsv2Records(),
    for (var k = 0; k < frames; k++)
      [
        ...pbBytesField(
          3,
          djiAttitudeRecord2(
            frameStampUs: stamp0 + (k * 1e6 / 50).round(),
            index: 2 * k,
            runStampUs: (stamp0 + (k * 1e6 / 50).round() - 777) % _twoTo32,
            run: [
              for (var m = 0; m < 20; m++) _turn(const [1, 0, 0], 2.0 * k + 0.1 * m),
            ],
            frameRate: 50,
          ),
        ),
        ...pbBytesField(3, djiSecondTrackRecord(index: 2 * k)),
      ],
  ];
}

// The offset in the stream of [pieces] where piece [index] begins
int _startOf(List<List<int>> pieces, int index) => pieces.take(index).fold(0, (sum, piece) => sum + piece.length);

const _ftypFree = [
  0, 0, 0, 20, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6f, 0x6d, 0, 0, 0, 0, 0x69, 0x73, 0x6f, 0x6d, //
  0, 0, 0, 8, 0x66, 0x72, 0x65, 0x65,
];

/// An Osmo 360 II file whose camd track spreads the record stream [records] over several samples, cut at [cuts]
/// (offsets in the stream). The first sample holds the ftyp and free boxes of the camd stream and the header of an mdat
/// that declares [declared] bytes of payload (the whole stream by default), then the stream up to the first cut; each
/// later sample the stream up to the next cut. [gap] bytes of video data lie before the first sample and between two.
/// [extra] adds samples of its own (offset in the file, size) after them; [contiguous] puts each sample right after the
/// one before; [table] gives the samples the track lists from those laid out, in its order (the samples and [extra] by
/// default), their offsets as co64 when [co64]. Gives the file and where each sample lies.
({Uint8List file, List<(int, int)> samples, int payloadStart, int moovStart}) _spreadFile(
  List<int> records,
  List<int> cuts, {
  int? declared,
  int gap = 333,
  bool contiguous = false,
  List<(int, int)> extra = const [],
  List<(int, int)> Function(List<(int, int)> samples)? table,
  bool co64 = false,
}) {
  final bounds = [0, ...cuts, records.length];
  final parts = [
    for (var i = 0; i + 1 < bounds.length; i++)
      [
        if (i == 0) ...[..._ftypFree, ...mp4Uint32(8 + (declared ?? records.length)), ...ascii.encode('mdat')],
        ...records.sublist(bounds[i], bounds[i + 1]),
      ],
  ];
  // The media data of the file: video stand-ins and the samples, from offset mp4Ftyp.length + 8
  final media = <int>[];
  final samples = <(int, int)>[];
  final mediaStart = mp4Ftyp.length + 8;
  for (final (i, part) in parts.indexed) {
    if (!contiguous || i == 0) {
      media.addAll(List.filled(gap, 0x22));
    }
    samples.add((mediaStart + media.length, part.length));
    media.addAll(part);
  }
  final all = table?.call(samples) ?? [...samples, ...extra];
  final file = mp4File(
    djiOsvMoov(more: [_camdTrack(all, co64: co64)]),
    moovAtEnd: true,
    mdat: mp4Box('mdat', media),
  );
  return (
    file: file,
    samples: samples,
    payloadStart: samples.first.$1 + _ftypFree.length + 8,
    moovStart: mediaStart + media.length,
  );
}

/// An Osmo 360 II file whose camd track has [parts] as its samples, laid out as [_spreadFile] lays them out
({Uint8List file, List<(int, int)> samples, int moovStart}) _partsFile(List<List<int>> parts, {int gap = 333}) {
  final media = <int>[];
  final samples = <(int, int)>[];
  final mediaStart = mp4Ftyp.length + 8;
  for (final part in parts) {
    media.addAll(List.filled(gap, 0x22));
    samples.add((mediaStart + media.length, part.length));
    media.addAll(part);
  }
  final file = mp4File(djiOsvMoov(more: [_camdTrack(samples)]), moovAtEnd: true, mdat: mp4Box('mdat', media));
  return (file: file, samples: samples, moovStart: mediaStart + media.length);
}

// The camd track (track 13 of the sample) whose samples are [samples] (offset in the file, size), in that order, one a
// chunk; the offsets as co64 when [co64], 64-bit and signed as a file can hold them
List<int> _camdTrack(List<(int, int)> samples, {bool co64 = false}) => mp4Track(
  mp4FullBox('stsd', [...mp4Uint32(1), ...mp4Box('camd', mp4Zeros(16))]),
  trackId: 13,
  handlerType: 'meta',
  handlerName: 'CAM camd',
  timescale: 25000,
  timeToSample: [(samples.length, 1000)],
  stsz: [
    ...mp4Stsz(sizes: [for (final (_, size) in samples) size]),
    ...mp4FullBox('stsc', [...mp4Uint32(1), ...mp4Uint32(1), ...mp4Uint32(1), ...mp4Uint32(1)]),
    if (co64)
      ...mp4FullBox('co64', [...mp4Uint32(samples.length), for (final (offset, _) in samples) ..._int64(offset)])
    else
      ...mp4FullBox('stco', [...mp4Uint32(samples.length), for (final (offset, _) in samples) ...mp4Uint32(offset)]),
  ],
);

// [value] as 8 big endian bytes, a negative one in two's complement
List<int> _int64(int value) => (ByteData(8)..setInt64(0, value)).buffer.asUint8List();

/// A file too large to build in memory: [segments] of bytes at their offsets, zeros everywhere else, [length] bytes in
/// all
class _SparseFile {
  _SparseFile(this.length, this.segments);

  final int length;
  final List<(int, Uint8List)> segments;

  /// A reader of the file that logs its reads in [reads]; a read at a negative offset throws, as it does on a file
  ByteRangeReader reader({List<(int, int)>? reads}) => (int offset, int count) async {
    reads?.add((offset, count));
    if (offset < 0) {
      throw RangeError('a read at $offset');
    }
    final start = math.min(offset, length);
    final end = math.min(length, start + count);
    final out = Uint8List(end - start);
    for (final (at, bytes) in segments) {
      final from = math.max(start, at);
      final to = math.min(end, at + bytes.length);
      if (from < to) {
        out.setRange(from - start, to - start, bytes, from - at);
      }
    }
    return out;
  };
}

/// An Osmo 360 II file whose camd track holds the record stream that [stream] gives (its real bytes at their offsets in
/// the stream, zeros between them, [streamLength] bytes in all), cut at [cuts] (offsets in the stream, none inside a
/// segment), [gap] bytes of video data before each sample, as [_spreadFile] lays it out. The mdat of the first sample
/// declares the whole stream, or [declared] bytes with a 64-bit header.
({_SparseFile file, int payloadStart, int moovStart}) _sparseFile(
  List<(int, List<int>)> stream,
  int streamLength,
  List<int> cuts, {
  int gap = 4096,
  int? declared,
}) {
  final mdatHeader = declared == null
      ? [...mp4Uint32(8 + streamLength), ...ascii.encode('mdat')]
      : [...mp4Uint32(1), ...ascii.encode('mdat'), ..._int64(16 + declared)];
  final head = [..._ftypFree, ...mdatHeader];
  final bounds = [0, ...cuts, streamLength];
  final mediaStart = mp4Ftyp.length + 8;
  final samples = <(int, int)>[];
  var at = mediaStart;
  for (var i = 0; i + 1 < bounds.length; i++) {
    at += gap;
    final size = bounds[i + 1] - bounds[i] + (i == 0 ? head.length : 0);
    samples.add((at, size));
    at += size;
  }
  final moovStart = at;
  final segments = <(int, Uint8List)>[
    (0, Uint8List.fromList([...mp4Ftyp, ...mp4Uint32(moovStart - mp4Ftyp.length), ...ascii.encode('mdat')])),
    (samples.first.$1, Uint8List.fromList(head)),
  ];
  var sample = 0;
  for (final (offset, bytes) in stream) {
    while (offset >= bounds[sample + 1]) {
      sample++;
    }
    final inSample = offset - bounds[sample] + (sample == 0 ? head.length : 0);
    segments.add((samples[sample].$1 + inSample, Uint8List.fromList(bytes)));
  }
  final moov = djiOsvMoov(more: [_camdTrack(samples)]);
  segments.add((moovStart, Uint8List.fromList(moov)));
  return (
    file: _SparseFile(moovStart + moov.length, segments),
    payloadStart: samples.first.$1 + head.length,
    moovStart: moovStart,
  );
}

/// The record stream of a long recording without its cost: the records of [frames] frames of [_pieces], each followed
/// by a top level field of [padding] zero bytes that the reader walks over (a recording of the same length in bytes),
/// cut into samples of about [sampleLength] bytes in the middle of a padding. Gives the file as [_sparseFile] does, and
/// the records alone.
({_SparseFile file, int payloadStart, int moovStart, int streamLength, List<int> records}) _longFile(
  int frames, {
  int padding = 1000000,
  int sampleLength = 10000000,
  int? declared,
}) {
  final pieces = _pieces(frames);
  final stream = <(int, List<int>)>[(0, pieces.first)];
  final cuts = <int>[];
  var length = pieces.first.length;
  for (final piece in pieces.skip(1)) {
    final bytes = [...piece, ...pbKey(7, 2), ...pbVarint(padding)];
    stream.add((length, bytes));
    length += bytes.length;
    if (length + padding ~/ 2 - (cuts.lastOrNull ?? 0) >= sampleLength) {
      cuts.add(length + padding ~/ 2);
    }
    length += padding;
  }
  final f = _sparseFile(stream, length, cuts, declared: declared);
  return (
    file: f.file,
    payloadStart: f.payloadStart,
    moovStart: f.moovStart,
    streamLength: length,
    records: [for (final piece in pieces) ...piece],
  );
}

// The reads of [reads] that start in the media data of [file] at or after [from], before [to]
List<(int, int)> _readsIn(List<(int, int)> reads, int from, int to) => [
  for (final read in reads)
    if (read.$1 >= from && read.$1 < to) read,
];

void _expectSameTrack(CameraMotionTrack? actual, CameraMotionTrack expected) {
  expect(actual, isNotNull);
  expect(actual!.frameTimes, expected.frameTimes);
  expect(actual.frameOrientations, expected.frameOrientations);
  expect((actual.cameraModel, actual.firmware), (expected.cameraModel, expected.firmware));
}

void _print(String line) {
  // ignore: avoid_print
  print(line);
}

void main() {
  late StreamSubscription<LogRecord> logs;
  setUpAll(() {
    Logger.root.level = Level.ALL;
    logs = Logger.root.onRecord.listen(_logs.add);
  });
  tearDownAll(() => logs.cancel());
  setUp(_logs.clear);

  group('a camd track of several samples', () {
    test('reads every orientation of the stream, in order and once, a record cut across two samples', () async {
      final pieces = _pieces(12);
      final records = [for (final piece in pieces) ...piece];
      // Inside the length of the record of frame 3 (its key, then a length of two bytes), inside frame 8's record
      final cuts = [_startOf(pieces, 4) + 2, _startOf(pieces, 9) + 37];
      final spread = _spreadFile(records, cuts);
      final whole = (await _read(djiOsv2File(records)))!;

      expect(whole.frameTimes, hasLength(12));
      for (final chunkLength in [djiMotionChunkLength, 1024]) {
        final track = await _read(spread.file, chunkLength: chunkLength);

        _expectSameTrack(track, whole);
        expect(track!.truncated, isFalse);
        for (var i = 1; i < track.frameTimes.length; i++) {
          expect(track.frameTimes[i], greaterThan(track.frameTimes[i - 1]), reason: 'frame $i');
        }
      }
      // The calibration lies in the first sample
      final dji = await readDjiOsvCalibration(_reader(spread.file));
      expect((dji?.model, dji?.serial, dji?.calibration.lenses.length), (djiModel2, djiSerial2, 2));
    });

    test('reads one sample whose mdat declares more than the sample holds: calibration and motion', () async {
      final pieces = _pieces(5);
      final records = [for (final piece in pieces) ...piece];
      final spread = _spreadFile(records, const [], declared: records.length + 5000000);
      final whole = (await _read(djiOsv2File(records)))!;

      _expectSameTrack(await _read(spread.file), whole);
      final dji = await readDjiOsvCalibration(_reader(spread.file));
      expect((dji?.model, dji?.calibration.cameraModel), (djiModel2, djiModel2));
    });

    test('keeps the frames before a sample that lies past the end of the file, and reads nothing there', () async {
      final pieces = _pieces(8);
      final records = [for (final piece in pieces) ...piece];
      final cut = _startOf(pieces, 5);
      final reads = <(int, int)>[];
      final probe = _spreadFile(records.sublist(0, cut), const []);
      // The mdat declares the bytes of the two samples past the end too
      final spread = _spreadFile(
        records,
        [cut],
        declared: records.length + 1200,
        extra: [(probe.file.length + 1000000, 600), (0x7fffffff, 600)],
      );
      final whole = (await _read(djiOsv2File(records)))!;

      final track = await _read(spread.file, reads: reads);

      _expectSameTrack(track, whole);
      expect(reads.where((read) => read.$1 >= spread.file.length), isEmpty, reason: '$reads');
    });

    test('stops at maxLength: truncated, and no byte past the budget read', () async {
      final pieces = _pieces(12);
      final records = [for (final piece in pieces) ...piece];
      final cuts = [_startOf(pieces, 4) + 9, _startOf(pieces, 9) + 3];
      final spread = _spreadFile(records, cuts);
      final firstPayload = spread.samples.first.$2 - _ftypFree.length - 8;
      final budget = firstPayload + spread.samples[1].$2 ~/ 2;
      final reads = <(int, int)>[];
      final whole = (await _read(djiOsv2File(records)))!;

      final track = await _read(spread.file, reads: reads, maxLength: budget, chunkLength: 1024);

      expect(track, isNotNull);
      expect(track!.truncated, isTrue);
      final count = track.frameTimes.length;
      expect(count, inInclusiveRange(4, 11));
      expect(track.frameTimes, whole.frameTimes.sublist(0, count));
      expect(track.frameOrientations, whole.frameOrientations!.sublist(0, 4 * count));
      final data = [
        for (final (offset, length) in reads)
          if (offset >= spread.payloadStart && offset < spread.moovStart) (offset, length),
      ];
      expect(data.fold(0, (sum, read) => sum + read.$2), lessThanOrEqualTo(budget), reason: '$data');
      expect(data.where((read) => read.$1 >= spread.samples[2].$1), isEmpty, reason: '$data');
      // The budget stopped the walk in a record, which is not cut short in the file
      expect(_lines(Level.ALL).where((line) => line.contains('cut short')), isEmpty);
      expect(_lines(Level.WARNING), isEmpty);
    });

    test('says that the last record is cut short when the records end inside one', () async {
      final pieces = _pieces(6);
      final records = [for (final piece in pieces) ...piece];
      final cut = records.sublist(0, records.length - 10);
      final spread = _spreadFile(cut, [_startOf(pieces, 3) + 5]);

      final whole = (await _read(djiOsv2File(records)))!;

      final track = await _read(spread.file, chunkLength: 1024);

      // The attitude record of the last frame is whole, its second record is not
      _expectSameTrack(track, whole);
      expect(track!.truncated, isFalse);
      expect(
        _lines(Level.INFO).where((line) => line.contains('the last record of the camd box is cut short')),
        hasLength(1),
      );
    });

    test('reads a stream cut into hundreds of tiny samples apart from one another the same, one read each', () async {
      final pieces = _pieces(10);
      final records = [for (final piece in pieces) ...piece];
      final first = _startOf(pieces, 1);
      final cuts = [for (var at = first; at < records.length; at += 4) at];
      final spread = _spreadFile(records, cuts, gap: 17);
      final whole = (await _read(djiOsv2File(records)))!;
      final reads = <(int, int)>[];
      final watch = Stopwatch()..start();

      final track = await _read(spread.file, reads: reads);

      _print('${cuts.length + 1} samples: ${reads.length} reads, ${watch.elapsedMilliseconds} ms');
      expect(cuts.length, inInclusiveRange(500, _maxRuns - 1));
      _expectSameTrack(track, whole);
      expect(track!.truncated, isFalse);
      // The place of the mdat in the first sample, then one read a sample
      final data = _readsIn(reads, spread.samples.first.$1, spread.moovStart);
      expect(data, hasLength(1 + spread.samples.length), reason: '${data.take(8)}');
      expect(_lines(Level.WARNING), isEmpty);
    });

    test('reads the records of at most $_maxRuns places, then says the motion is truncated', () async {
      final pieces = _pieces(14);
      final records = [for (final piece in pieces) ...piece];
      final first = _startOf(pieces, 1);
      final cuts = [for (var at = first; at < records.length; at += 3) at];
      final spread = _spreadFile(records, cuts, gap: 17);
      final whole = (await _read(djiOsv2File(records)))!;
      final reads = <(int, int)>[];

      final track = await _read(spread.file, reads: reads);

      expect(spread.samples.length, greaterThan(_maxRuns + 100));
      expect(track, isNotNull);
      expect(track!.truncated, isTrue);
      final count = track.frameTimes.length;
      expect(count, inInclusiveRange(1, whole.frameTimes.length - 1));
      expect(track.frameTimes, whole.frameTimes.sublist(0, count));
      expect(track.frameOrientations, whole.frameOrientations!.sublist(0, 4 * count));
      final data = _readsIn(reads, spread.samples.first.$1, spread.moovStart);
      expect(data.length, lessThanOrEqualTo(1 + _maxRuns), reason: '${data.length} reads');
      expect(data.where((read) => read.$1 >= spread.samples[_maxRuns].$1), isEmpty);
      expect(_lines(Level.WARNING), [contains('more than $_maxRuns places')]);
    });

    test('reads samples that follow one another in one go, whatever their number', () async {
      final pieces = _pieces(10);
      final records = [for (final piece in pieces) ...piece];
      final first = _startOf(pieces, 1);
      final cuts = [for (var at = first; at < records.length; at++) at];
      final spread = _spreadFile(records, cuts, contiguous: true);
      final reads = <(int, int)>[];

      final track = await _read(spread.file, reads: reads);

      _print('${cuts.length + 1} one byte samples in a row: ${reads.length} reads');
      _expectSameTrack(track, (await _read(djiOsv2File(records)))!);
      expect(cuts.length, greaterThan(3000));
      expect(reads.length, lessThan(100));
      // The place of the mdat in the first sample, then the whole stream in one read
      expect(_readsIn(reads, spread.samples.first.$1, spread.moovStart), hasLength(2));
    });

    test('keeps only whole frames, in order, when the reader gives fewer bytes in the middle of a sample', () async {
      final pieces = _pieces(12);
      final records = [for (final piece in pieces) ...piece];
      final cuts = [_startOf(pieces, 2) + 9, _startOf(pieces, 9) + 3];
      final spread = _spreadFile(records, cuts);
      final whole = (await _read(djiOsv2File(records)))!;
      // The second read of 1024 bytes of the second sample gives 100
      final short = {spread.samples[1].$1 + 1024: 100};
      expect(spread.samples[1].$2, greaterThan(1024 + 1024));

      final reads = <(int, int)>[];

      final track = await _read(spread.file, reads: reads, short: short, chunkLength: 1024);

      expect(track, isNotNull);
      final count = track!.frameTimes.length;
      _print('a short read in the middle of sample 2: $count frames of ${whole.frameTimes.length}');
      expect(track.frameTimes, whole.frameTimes.sublist(0, count));
      expect(track.frameOrientations, whole.frameOrientations!.sublist(0, 4 * count));
      // The walk stops there, with the warning and its counts, and drops the record it was piecing together
      expect(reads.last, (spread.samples[1].$1 + 1024, 1024));
      const endsEarly = 'DjiMotion: Dji motion: the media data of the camd box ends early, 1124 of';
      expect(_lines(Level.WARNING), ['$endsEarly ${spread.samples[1].$2} bytes read (place 2 of 3)']);
      expect(_lines(Level.ALL).where((line) => line.contains('cut short')), isEmpty);
    });

    test('a sample past the end of the file takes none of the bytes the mdat declares: the next one is read', () async {
      final pieces = _pieces(12);
      final records = [for (final piece in pieces) ...piece];
      final cuts = [_startOf(pieces, 4) + 2, _startOf(pieces, 9) + 37];
      // The mdat declares the records alone; the table lists a sample past the end before the last one
      final spread = _spreadFile(
        records,
        cuts,
        table: (samples) => [...samples.take(2), (0x7fffff00, 600), samples[2]],
      );
      final whole = (await _read(djiOsv2File(records)))!;
      final reads = <(int, int)>[];

      final track = await _read(spread.file, reads: reads);

      expect(spread.samples[2].$2, greaterThan(600));
      _expectSameTrack(track, whole);
      expect(track!.truncated, isFalse);
      expect(reads.where((read) => read.$1 >= spread.file.length), isEmpty, reason: '$reads');
      expect(
        _lines(Level.ALL).where((line) => line.contains('cut short') || line.contains(' bytes of records')),
        isEmpty,
      );
      expect(_lines(Level.WARNING), isEmpty);
    });

    test('a sample that the end of the file cuts is the last one read: no later sample carries on from it', () async {
      final pieces = _pieces(12);
      final records = [for (final piece in pieces) ...piece];
      // Frames 0 to 7 in the first two samples, 37 bytes of the record of frame 8 at the end of the second
      final cuts = [_startOf(pieces, 4) + 2, _startOf(pieces, 9) + 37];
      // A table of four samples, to know the length of the file
      final probe = _spreadFile(records, cuts, table: (samples) => [...samples.take(2), (0, 600), samples[2]]);
      // The table lists, before the last sample, one whose first 100 bytes are the last ones of the file
      final spread = _spreadFile(
        records,
        cuts,
        table: (samples) => [...samples.take(2), (probe.file.length - 100, 600), samples[2]],
      );
      final whole = (await _read(djiOsv2File(records)))!;
      final reads = <(int, int)>[];

      final track = await _read(spread.file, reads: reads);

      expect(spread.file.length, probe.file.length);
      expect(track, isNotNull);
      expect(track!.frameTimes, whole.frameTimes.sublist(0, 8));
      expect(track.frameOrientations, whole.frameOrientations!.sublist(0, 4 * 8));
      expect(_readsIn(reads, spread.samples[2].$1, spread.samples[2].$1 + spread.samples[2].$2), isEmpty);
      expect(reads.where((read) => read.$1 >= spread.file.length), isEmpty, reason: '$reads');
    });

    test('a first sample that the end of the file cuts is the only place read', () async {
      final pieces = _pieces(12);
      final records = [for (final piece in pieces) ...piece];
      final cuts = [_startOf(pieces, 4) + 2, _startOf(pieces, 9) + 37];
      // The mdat declares more than the first sample holds, and the first sample runs 100 KB past the end of the file
      final spread = _spreadFile(
        records,
        cuts,
        declared: records.length + 1000000,
        table: (samples) => [(samples[0].$1, 100000), ...samples.skip(1)],
      );
      final reads = <(int, int)>[];

      await _read(spread.file, reads: reads);

      expect(spread.samples.first.$1 + 100000, greaterThan(spread.file.length));
      // Its place runs to the end of the file, over the later samples: they are not read again as places of their own
      for (final (offset, _) in spread.samples.skip(1)) {
        expect(reads.where((read) => read.$1 == offset), isEmpty, reason: '$reads');
      }
      expect(reads.where((read) => read.$1 >= spread.file.length), isEmpty, reason: '$reads');
    });

    test('stops at a later sample whose offset is negative, and reads nothing there nor after it', () async {
      final pieces = _pieces(12);
      final records = [for (final piece in pieces) ...piece];
      // Frames 0 to 7 in the first two samples, 37 bytes of the record of frame 8 at the end of the second
      final cuts = [_startOf(pieces, 4) + 2, _startOf(pieces, 9) + 37];
      final whole = (await _read(djiOsv2File(records)))!;
      // co64 values of 2^64 - 5 and of 2^63, which a 64-bit reader takes as negative
      for (final negative in [-5, -0x7fffffffffffffff - 1]) {
        _logs.clear();
        final spread = _spreadFile(
          records,
          cuts,
          co64: true,
          table: (samples) => [...samples.take(2), (negative, samples[2].$2), samples[2]],
        );
        final reads = <(int, int)>[];

        final track = await _read(spread.file, reads: reads);

        expect(track, isNotNull, reason: '$negative');
        expect(track!.frameTimes, whole.frameTimes.sublist(0, 8), reason: '$negative');
        expect(track.frameOrientations, whole.frameOrientations!.sublist(0, 4 * 8));
        expect(reads.where((read) => read.$1 < 0), isEmpty, reason: '$reads');
        expect(_readsIn(reads, spread.samples[2].$1, spread.moovStart), isEmpty, reason: '$reads');
        expect(_lines(Level.WARNING), isEmpty);
      }
    });

    test('walks each byte of a record pieced together from a thousand places a few times at most', () async {
      final pieces = _pieces(4);
      // A record of a megabyte, which the reader walks over, between frames 1 and 2
      final padding = [...pbKey(7, 2), ...pbVarint(1000000), ...List.filled(1000000, 0)];
      final records = [...pieces[0], ...pieces[1], ...pieces[2], ...padding, ...pieces[3], ...pieces[4]];
      final cuts = [for (var at = _startOf(pieces, 3); at < records.length; at += 1000) at];
      final spread = _spreadFile(records, cuts, gap: 17);
      final whole = (await _read(djiOsv2File([for (final piece in pieces) ...piece])))!;

      expect(cuts.length, inInclusiveRange(900, _maxRuns - 1));
      for (final chunkLength in [djiMotionChunkLength, 1024]) {
        final reads = <(int, int)>[];
        var walked = 0;

        final track = await readDjiMotion(
          _reader(spread.file, reads: reads),
          spread.file.length,
          chunkLength: chunkLength,
          walked: (length) => walked += length,
        );

        _expectSameTrack(track, whole);
        final data = _readsIn(reads, spread.payloadStart, spread.moovStart);
        final read = data.fold(0, (sum, read) => sum + read.$2);
        _print('chunks of $chunkLength: ${data.length} reads, $read bytes read, $walked walked');
        // One read a place, two in the first one with chunks of 1024 bytes
        expect(data.length, inInclusiveRange(cuts.length + 1, cuts.length + 2));
        expect(walked, inInclusiveRange(read, 3 * read), reason: 'chunks of $chunkLength');
      }
    });

    test('reads a record cut across two samples far apart whole', () async {
      final pieces = _pieces(8);
      final records = [for (final piece in pieces) ...piece];
      // Inside the record of frame 4, and three bytes later, so that one sample holds only three bytes of it
      final cuts = [_startOf(pieces, 5) + 40, _startOf(pieces, 5) + 43];
      final spread = _spreadFile(records, cuts, gap: 50000);
      final whole = (await _read(djiOsv2File(records)))!;

      for (final chunkLength in [djiMotionChunkLength, 1024]) {
        final track = await _read(spread.file, chunkLength: chunkLength);

        _expectSameTrack(track, whole);
        expect(track!.frameTimes, hasLength(8));
      }
      expect(_lines(Level.WARNING), isEmpty);
    });
  });

  group('a long recording', () {
    // djiMaxMotionLength and djiMaxMotionFrames of dji_motion.dart, written out so that this group also runs against
    // the readers before them
    const ceiling = 1 << 30;
    const maxFrames = 1 << 20;

    test('reads every record of a track that holds more than 64 MiB of them', () async {
      final long = _longFile(72);
      final whole = (await _read(djiOsv2File(long.records)))!;
      final reads = <(int, int)>[];

      final track = await readDjiMotion(long.file.reader(reads: reads), long.file.length);

      expect(long.streamLength, greaterThan(64 * 1024 * 1024));
      _expectSameTrack(track, whole);
      expect(track!.frameTimes, hasLength(72));
      expect(track.truncated, isFalse);
      final data = _readsIn(reads, long.payloadStart, long.moovStart);
      expect(data.fold(0, (sum, read) => sum + read.$2), long.streamLength);
      expect(_lines(Level.WARNING), isEmpty);
    });

    test('reads 1 GiB of records at most, whatever its mdat declares, and says the motion is truncated', () async {
      // A 64-bit mdat that declares 2^62 bytes, samples that hold more than the ceiling
      final long = _longFile(1100, declared: 1 << 62);
      final whole = (await _read(djiOsv2File(long.records)))!;
      final reads = <(int, int)>[];

      final track = await readDjiMotion(long.file.reader(reads: reads), long.file.length);

      expect(long.streamLength, greaterThan(ceiling));
      expect(track, isNotNull);
      expect(track!.truncated, isTrue);
      final count = track.frameTimes.length;
      expect(count, inInclusiveRange(1000, 1099));
      expect(track.frameTimes, whole.frameTimes.sublist(0, count));
      expect(track.frameOrientations, whole.frameOrientations!.sublist(0, 4 * count));
      final data = _readsIn(reads, long.payloadStart, long.moovStart);
      expect(data.fold(0, (sum, read) => sum + read.$2), ceiling);
      expect(_lines(Level.INFO).where((line) => line.contains('the first $ceiling read')), hasLength(1));
    });

    test(
      'walks 4 records a frame at most: a crafted track of records without attitude, or of bare fields, stops there',
      () async {
        final pieces = _pieces(6);
        final whole = (await _read(djiOsv2File([for (final piece in pieces) ...piece])))!;
        // A record of 6 bytes without attitude (an index alone, 1-1), a varint field of 2 bytes (field 1)
        for (final filler in [pbBytesField(3, pbBytesField(1, pbVarintField(1, 2))), pbVarintField(1, 0)]) {
          _logs.clear();
          final records = [
            for (final piece in pieces.take(4)) ...piece,
            for (var i = 0; i < 5000; i++) ...filler,
            for (final piece in pieces.skip(4)) ...piece,
          ];
          final spread = _spreadFile(records, [_startOf(pieces, 4) + 3000]);

          final track = await readDjiMotion(_reader(spread.file), spread.file.length, maxFrames: 1000);

          expect(track, isNotNull, reason: '$filler');
          // The header, the config and frames 0 to 2 (8 records), then 3992 fillers: frames 3 to 5 come after the 4000th
          expect(track!.frameTimes, whole.frameTimes.sublist(0, 3), reason: '$filler');
          expect(track.truncated, isTrue);
          expect(_lines(Level.WARNING), [contains('more than 1000 frames or 4000 records')]);
        }
      },
    );

    test('keeps $maxFrames frames at most of a crafted track of tiny records, and says it is truncated', () async {
      // A record of 12 bytes that makes a frame: the quaternion of the frame (2-22), w = 1 alone
      final tiny = pbBytesField(3, pbBytesField(2, pbBytesField(22, pbFloatField(1, 1))));
      final head = djiOsv2Records();
      final stream = Uint8List(head.length + (maxFrames + 100) * tiny.length)..setAll(0, head);
      for (var at = head.length; at < stream.length; at += tiny.length) {
        stream.setAll(at, tiny);
      }
      final f = _sparseFile([(0, stream)], stream.length, const []);

      final track = await readDjiMotion(f.file.reader(), f.file.length);

      expect(tiny, hasLength(12));
      expect(track, isNotNull);
      expect(track!.frameTimes, hasLength(maxFrames));
      expect(track.frameOrientations, hasLength(4 * maxFrames));
      expect(track.truncated, isTrue);
      expect(_lines(Level.WARNING), [contains('more than $maxFrames frames')]);
    });
  });

  group('the mdat of the first sample of a camd track', () {
    test('bounds the records by its declared size: the moov of the camd content after them is not read', () async {
      final pieces = _pieces(12);
      final records = [for (final piece in pieces) ...piece];
      final stream = [...records, ...mp4Box('moov', mp4Zeros(120))];
      final cuts = [_startOf(pieces, 4) + 2, _startOf(pieces, 9) + 37];
      final spread = _spreadFile(stream, cuts, declared: records.length);
      final whole = (await _read(djiOsv2File(records)))!;
      final reads = <(int, int)>[];

      final track = await _read(spread.file, reads: reads, chunkLength: 1024);

      _expectSameTrack(track, whole);
      expect(track!.truncated, isFalse);
      expect(_lines(Level.WARNING), isEmpty);
      final innerMoov = spread.samples.last.$1 + (records.length - cuts.last);
      final last = _readsIn(reads, spread.samples.last.$1, spread.moovStart);
      expect(last, isNotEmpty);
      expect(last.where((read) => read.$1 + read.$2 > innerMoov), isEmpty, reason: '$last');
    });

    test('reads what the samples hold when they hold less than it declares, and says so', () async {
      final pieces = _pieces(12);
      final records = [for (final piece in pieces) ...piece];
      final spread = _spreadFile(records, [_startOf(pieces, 4) + 2], declared: records.length + 5000);
      final whole = (await _read(djiOsv2File(records)))!;

      _expectSameTrack(await _read(spread.file), whole);
      expect(_lines(Level.WARNING), isEmpty);
      expect(_lines(Level.INFO).where((line) => line.contains('holds ${records.length} of the')), hasLength(1));
    });

    test('one sample that holds the whole of it is read alone, as before: the samples after it are not', () async {
      final pieces = _pieces(6);
      final records = [for (final piece in pieces) ...piece];
      final f = _partsFile([djiCamdContent(records), List.filled(3000, 0x1a)]);
      final whole = (await _read(djiOsv2File(records)))!;
      final reads = <(int, int)>[];

      _expectSameTrack(await _read(f.file, reads: reads), whole);
      expect(_readsIn(reads, f.samples[1].$1, f.moovStart), isEmpty);
      expect(_lines(Level.WARNING), isEmpty);
    });

    test('gives nothing for a 64-bit header with 8 to 15 bytes left in the sample, and throws nothing', () async {
      for (final left in [8, 12, 15]) {
        final first = [
          ..._ftypFree,
          0,
          0,
          0,
          1,
          ...ascii.encode('mdat'),
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0x40,
        ].sublist(0, 28 + left);
        final f = _partsFile([first, List.filled(64, 0x22)]);

        expect(await findDjiCamdMdat(_reader(f.file), fileSize: f.file.length), isNull, reason: '$left bytes left');
        expect(await readDjiOsvCalibration(_reader(f.file)), isNull);
        expect(await _read(f.file), isNull);
      }
    });

    test('a box before it that runs past the end of the sample is refused, nothing read past the sample', () async {
      final pieces = _pieces(3);
      final records = [for (final piece in pieces) ...piece];
      final first = [
        ..._ftypFree.sublist(0, 20),
        ...mp4Uint32(0x7fffffff),
        ...ascii.encode('free'),
        ...mp4Uint32(8 + records.length),
        ...ascii.encode('mdat'),
        ...records,
      ];
      final f = _partsFile([first, List.filled(64, 0x22)]);
      final end = f.samples.first.$1 + f.samples.first.$2;
      final reads = <(int, int)>[];

      expect(await findDjiCamdMdat(_reader(f.file, reads: reads), fileSize: f.file.length), isNull);
      expect(await _read(f.file, reads: reads), isNull);
      expect(_readsIn(reads, end, f.moovStart), isEmpty);
      // Nor a read far away, where the declared size of that box would end
      expect(reads.where((read) => read.$1 >= f.file.length), isEmpty);
    });

    test('an empty one gives no motion, and nothing past it is read', () async {
      final pieces = _pieces(6);
      final records = [for (final piece in pieces) ...piece];
      final f = _partsFile([
        [..._ftypFree, ...mp4Uint32(8), ...ascii.encode('mdat')],
        records,
      ]);
      final reads = <(int, int)>[];

      expect(await _read(f.file, reads: reads), isNull);
      final end = f.samples.first.$1 + f.samples.first.$2;
      expect(_readsIn(reads, end, f.moovStart), isEmpty, reason: '$reads');
    });

    test('none in the first sample: no motion, even when a later sample starts on a record', () async {
      final pieces = _pieces(12);
      final records = [for (final piece in pieces) ...piece];
      final cut = _startOf(pieces, 4);
      final f = _partsFile([
        [..._ftypFree, ...mp4Uint32(8 + records.length), ...ascii.encode('mdaX'), ...records.sublist(0, cut)],
        records.sublist(cut),
      ]);

      expect(await _read(f.file), isNull);
      expect(_lines(Level.INFO), contains('DjiOsv: Osmo 360 file: its camd track has no media data'));
    });

    test('the calibration and the motion start from the same first sample, an empty one included', () async {
      final pieces = _pieces(6);
      final records = [for (final piece in pieces) ...piece];
      final f = _partsFile([const [], djiCamdContent(records)]);

      final mdat = await findDjiCamdMdat(_reader(f.file), fileSize: f.file.length);
      final dji = await readDjiOsvCalibration(_reader(f.file));
      final track = await _read(f.file);

      expect((mdat, dji, track), (null, null, null));
      // and the sample after it is read by both once it is the first one
      final g = _partsFile([djiCamdContent(records)]);
      expect(await readDjiOsvCalibration(_reader(g.file)), isNotNull);
      expect(await _read(g.file), isNotNull);
    });
  });

  group('the camd box of the first Osmo 360, as before', () {
    test('reads the media data of the camd box chunk after chunk, nothing past it', () async {
      final records = djiMotionCamdRecords([
        for (final (attitude, second) in djiMotionSliceRecords) (base64.decode(attitude), base64.decode(second)),
      ]);
      final file = djiOsvFile(camd: djiCamdBox(records));
      final mdat = (await findDjiCamdMdat(_reader(file), fileSize: file.length))!;
      final reads = <(int, int)>[];

      final track = await _read(file, reads: reads, chunkLength: 1024);

      expect(track!.frameTimes, hasLength(djiMotionSliceFrames.length));
      expect(track.truncated, isFalse);
      final data = [
        for (final read in reads)
          if (read.$1 >= mdat.start) read,
      ];
      expect(data.first.$1, mdat.start);
      for (var i = 1; i < data.length; i++) {
        expect(data[i].$1, data[i - 1].$1 + data[i - 1].$2, reason: '$data');
      }
      expect(data.last.$1 + data.last.$2, mdat.start + records.length);
      // and a budget short of the media data still cuts it there
      final cut = await _read(file, maxLength: records.length ~/ 2);
      expect(cut!.truncated, isTrue);
      expect(cut.frameTimes.length, lessThan(djiMotionSliceFrames.length));
    });

    test('reads nothing past an empty mdat of the camd box', () async {
      final camd = djiCamdBox(const []);
      final file = mp4File(djiOsvMoov(), moovAtEnd: true, trailing: [...camd, ...mp4Box('free', mp4Zeros(5000))]);
      final camdEnd = file.length - 5008;
      final reads = <(int, int)>[];

      expect(await _read(file, reads: reads), isNull);
      // The walk to the camd box reads 64 KiB from the start of the file, before and after the change
      final inCamd = reads.where((read) => read.$1 >= camdEnd - camd.length);
      expect(inCamd.where((read) => read.$1 + read.$2 > camdEnd), isEmpty, reason: '$reads');
    });
  });

  group('the presentation times of a table', () {
    CameraOrientationTrack still(int count, double rate) => CameraOrientationTrack(
      label: 'DJI attitude',
      times: Float64List.fromList([for (var i = 0; i < count; i++) i / rate]),
      orientations: Float64List.fromList([
        for (var i = 0; i < count; i++) ...const [1.0, 0.0, 0.0, 0.0],
      ]),
    );

    test('rise when a track of 59.94 frames a second is put on a video of 59.902', () {
      const count = 2000;
      final frameTimes = Float64List.fromList([for (var i = 0; i < count; i++) i / 59.94]);
      const frameDurationUs = 1e6 / 59.902;

      final table = stabilizationOfOrientations(
        still(count, 59.94),
        frameTimes: frameTimes,
        viewToBody: Mat3.identity,
        frameDurationUs: frameDurationUs,
      )!;

      final times = table.presentationTimesUs;
      for (var i = 1; i < count; i++) {
        expect(times[i], greaterThan(times[i - 1]), reason: 'frame $i: ${times[i - 1]} then ${times[i]}');
      }
      // Each frame stays on its place on the timeline, or 1 us after the frame before it
      for (var i = 0; i < count; i++) {
        final snapped = ((frameTimes[i] * 1e6 / frameDurationUs).round() * frameDurationUs).round();
        expect(times[i] - snapped, inInclusiveRange(0, 1), reason: 'frame $i');
      }
      expect(times[789], times[788] + 1);
      // Said once, with the count
      const held = 'Stabilization: Stabilization: 1 of 2000 frames fell on the video frame of the one before them,';
      expect(_lines(Level.INFO).where((line) => line.contains('held 1 us')), ['$held each held 1 us after it']);
    });

    test('leave times that do not rise as they come, for the renderers to refuse', () {
      Int64List timesOf(List<double> frameTimes, {double? frameDurationUs, bool onVideoTimeline = true}) =>
          stabilizationOfOrientations(
            still(10, 25),
            frameTimes: Float64List.fromList(frameTimes),
            viewToBody: Mat3.identity,
            frameDurationUs: frameDurationUs,
            framesOnVideoTimeline: onVideoTimeline,
          )!.presentationTimesUs;

      // Decreasing on the timeline of the video, snapped or not
      expect(timesOf([5, 4, 3, 2], frameDurationUs: 40000), [5000000, 4000000, 3000000, 2000000]);
      expect(timesOf([5, 4, 3, 2]), [5000000, 4000000, 3000000, 2000000]);
      // Equal, snapped or not
      expect(timesOf([1, 1, 1], frameDurationUs: 40000), [1000000, 1000000, 1000000]);
      expect(timesOf([1, 1, 1]), [1000000, 1000000, 1000000]);
      // On the clock of a camera: decreasing times, a frame duration of 0
      expect(timesOf([3, 2, 1], onVideoTimeline: false), [0, -1000000, -2000000]);
      expect(timesOf([0, 0.04, 0.08], frameDurationUs: 0, onVideoTimeline: false), [0, 0, 0]);
      expect(_lines(Level.INFO).where((line) => line.contains('held 1 us')), isEmpty);
    });

    test('keep the GoPro clock of the existing tests to the microsecond', () {
      // As in stabilization_test: frames at 30 a second from 10 ms, on the timeline of the video
      final times = Float64List.fromList([for (var i = 0; i <= 300; i++) i / 100]);
      final frameTimes = Float64List.fromList([for (var i = 0; i < 90; i++) 0.01 + i / 30]);
      final table = stabilizationOfOrientations(
        CameraOrientationTrack(
          label: 'GoPro CORI',
          times: times,
          orientations: Float64List.fromList([
            for (var i = 0; i < times.length; i++) ...const [1.0, 0.0, 0.0, 0.0],
          ]),
        ),
        frameTimes: frameTimes,
        viewToBody: Mat3.identity,
      )!;

      expect(table.presentationTimesUs, [for (var i = 0; i < 90; i++) ((0.01 + i / 30) * 1e6).round()]);
    });

    test('keep the times a reader gives before the first frame of the video', () {
      final frameTimes = Float64List.fromList([-0.08, -0.04, 0, 0.04, 0.08]);

      final timeline = stabilizationOfOrientations(
        still(10, 25),
        frameTimes: frameTimes,
        viewToBody: Mat3.identity,
        frameDurationUs: 40000,
      )!;
      final untimed = stabilizationOfOrientations(still(10, 25), frameTimes: frameTimes, viewToBody: Mat3.identity)!;

      _print('negative times: ${timeline.presentationTimesUs} and ${untimed.presentationTimesUs}');
      expect(timeline.presentationTimesUs, [-80000, -40000, 0, 40000, 80000]);
      expect(untimed.presentationTimesUs, [-80000, -40000, 0, 40000, 80000]);
    });
  });
}
