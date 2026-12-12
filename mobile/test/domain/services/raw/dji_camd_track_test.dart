// The camd track of a long Osmo 360 II recording (pull request 30): its record stream spread over several samples of
// the track, the first one holding the ftyp, free and mdat boxes, its mdat declaring the size of the whole stream, the
// later ones the bare records that carry on from it, the video data between them. Also the first Osmo 360 layout (a
// camd box after moov), which must read as before, and the presentation times of the stabilisation table, which must
// rise. The layout of the later samples is the one the pull request describes: no long recording was at hand.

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

import '../../../fixtures/raw/dji_motion_slices.dart';
import '../../../fixtures/raw/dji_osv.stub.dart';
import '../../../fixtures/raw/insta360.stub.dart';
import '../spherical_probe_fixtures.dart';

// A reader of [file] that logs its reads in [reads]; [short] gives fewer bytes than asked at the offsets it names
ByteRangeReader _reader(Uint8List file, {List<(int, int)>? reads, Map<int, int> short = const {}}) =>
    (int offset, int length) async {
      reads?.add((offset, length));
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
/// one before. Gives the file and where each sample lies.
({Uint8List file, List<(int, int)> samples, int payloadStart, int moovStart}) _spreadFile(
  List<int> records,
  List<int> cuts, {
  int? declared,
  int gap = 333,
  bool contiguous = false,
  List<(int, int)> extra = const [],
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
  final all = [...samples, ...extra];
  final camdTrack = mp4Track(
    mp4FullBox('stsd', [...mp4Uint32(1), ...mp4Box('camd', mp4Zeros(16))]),
    trackId: 13,
    handlerType: 'meta',
    handlerName: 'CAM camd',
    timescale: 25000,
    timeToSample: [(all.length, 1000)],
    stsz: [
      ...mp4Stsz(sizes: [for (final (_, size) in all) size]),
      ...mp4FullBox('stsc', [...mp4Uint32(1), ...mp4Uint32(1), ...mp4Uint32(1), ...mp4Uint32(1)]),
      ...mp4FullBox('stco', [...mp4Uint32(all.length), for (final (offset, _) in all) ...mp4Uint32(offset)]),
    ],
  );
  final file = mp4File(djiOsvMoov(more: [camdTrack]), moovAtEnd: true, mdat: mp4Box('mdat', media));
  return (
    file: file,
    samples: samples,
    payloadStart: samples.first.$1 + _ftypFree.length + 8,
    moovStart: mediaStart + media.length,
  );
}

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
      final spread = _spreadFile(records, [cut], extra: [(probe.file.length + 1000000, 600), (0x7fffffff, 600)]);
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
    });

    test('reads a stream cut into thousands of tiny samples the same', () async {
      final pieces = _pieces(10);
      final records = [for (final piece in pieces) ...piece];
      final first = _startOf(pieces, 1);
      final cuts = [for (var at = first; at < records.length; at += 3) at];
      final spread = _spreadFile(records, cuts, gap: 17);
      final whole = (await _read(djiOsv2File(records)))!;
      final reads = <(int, int)>[];
      final watch = Stopwatch()..start();

      final track = await _read(spread.file, reads: reads);

      _print('${cuts.length + 1} samples: ${reads.length} reads, ${watch.elapsedMilliseconds} ms');
      expect(cuts.length, greaterThan(1000));
      _expectSameTrack(track, whole);
    });

    test(
      'reads samples that follow one another in one go, whatever their number',
      () async {
        final pieces = _pieces(10);
        final records = [for (final piece in pieces) ...piece];
        final first = _startOf(pieces, 1);
        final cuts = [for (var at = first; at < records.length; at++) at];
        final spread = _spreadFile(records, cuts, contiguous: true);
        final reads = <(int, int)>[];

        final track = await _read(spread.file, reads: reads);

        _print('${cuts.length + 1} one byte samples in a row: ${reads.length} reads');
        _expectSameTrack(track, (await _read(djiOsv2File(records)))!);
        expect(reads.length, lessThan(100));
      },
      skip:
          'Fails with pull request 30: each sample of the camd track is read on its own, so a track of n contiguous '
          'one byte samples costs n reads and n copies of the record being pieced together (review code-2)',
    );

    test('keeps only whole frames, in order, when the reader gives fewer bytes in the middle of a sample', () async {
      final pieces = _pieces(12);
      final records = [for (final piece in pieces) ...piece];
      final cuts = [_startOf(pieces, 2) + 9, _startOf(pieces, 9) + 3];
      final spread = _spreadFile(records, cuts);
      final whole = (await _read(djiOsv2File(records)))!;
      // The second read of 1024 bytes of the second sample gives 100
      final short = {spread.samples[1].$1 + 1024: 100};
      expect(spread.samples[1].$2, greaterThan(1024 + 1024));

      final track = await _read(spread.file, short: short, chunkLength: 1024);

      expect(track, isNotNull);
      final count = track!.frameTimes.length;
      _print('a short read in the middle of sample 2: $count frames of ${whole.frameTimes.length}');
      expect(track.frameTimes, whole.frameTimes.sublist(0, count));
      expect(track.frameOrientations, whole.frameOrientations!.sublist(0, 4 * count));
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

    test(
      'reads nothing past an empty mdat of the camd box',
      () async {
        final camd = djiCamdBox(const []);
        final file = mp4File(djiOsvMoov(), moovAtEnd: true, trailing: [...camd, ...mp4Box('free', mp4Zeros(5000))]);
        final camdEnd = file.length - 5008;
        final reads = <(int, int)>[];

        expect(await _read(file, reads: reads), isNull);
        // The walk to the camd box reads 64 KiB from the start of the file, before and after the change
        final inCamd = reads.where((read) => read.$1 >= camdEnd - camd.length);
        expect(inCamd.where((read) => read.$1 + read.$2 > camdEnd), isEmpty, reason: '$reads');
      },
      skip:
          'Fails with pull request 30: an mdat of length 0 becomes a run of length 0, which readDjiMotion takes as '
          '"to the end of the file" (review code-2)',
    );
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

    test(
      'keep the times a reader gives before the first frame of the video',
      () {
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
      },
      skip:
          'Fails with pull request 30: previousUs starts at -1, so the times before 0 become 0, 1, 2 us (review '
          'code-2; base 8b852dfd53 keeps -80000, -40000, 0)',
    );
  });
}
