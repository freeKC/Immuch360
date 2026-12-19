// The frame counter of the video plugin in the log (lib/desktop/video/video_frame_counts.dart, video enhancement lot 0):
// the counts read from the plugin's channel, the line written beside the frame times of each span, and a plugin that
// does not count (media_kit_360 1.5.0, the macOS plugin), which is asked once and then left alone.

import 'dart:ui' show FrameTiming;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/video/video_frame_counts.dart';
import 'package:immich_mobile/desktop/video/video_frame_timings.dart';

/// A frame whose raster finished at [wall], in microseconds on the wall clock (FramePhase.rasterFinishWallTime)
FrameTiming _frame({int wall = 3200}) => FrameTiming(
  vsyncStart: 0,
  buildStart: 100,
  buildFinish: 1100,
  rasterStart: 1200,
  rasterFinish: 3200,
  rasterFinishWallTime: wall,
);

class _FakeClock implements Stopwatch {
  Duration now = Duration.zero;

  @override
  Duration get elapsed => now;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _span = {
  'armed': true,
  'spanMs': 5000.0,
  'takes': 290,
  'newFrames': 150,
  'shown': 148,
  'repeated': 142,
  'dropped': 2,
  'pending': 0,
  'mostPerTake': 2,
  'avSamples': 148,
  'avLastMs': 4.0,
  'avMeanMs': 2.04,
  'avLargestMs': -12.5,
  'frameDropCount': 1,
  'decoderFrameDropCount': 0,
  'voDelayedFrameCount': 0,
  'mistimedFrameCount': 0,
};

/// The wall clock of the second 0 of a run, in microseconds since the epoch
const _origin = 1800000000000000;

/// What the app is at one second of a run: the kind of video that plays (null for none), the handle of the player of
/// the app's video (null for none), and whether the log takes the fine level
typedef _At = ({String? kind, int? handle, bool fine});

const _start = {'armed': false};

/// The plugin's answer at the end of a span with [takes] takes of the texture, each with a new video frame
Map<String, Object> _counted(int takes, {required double spanMs, int newFrames = -1, int dropped = 0}) => {
  'armed': true,
  'spanMs': spanMs,
  'takes': takes,
  'shown': takes,
  'newFrames': newFrames < 0 ? takes : newFrames,
  'dropped': dropped,
};

/// A run of the watch over [seconds] seconds at 60 Flutter frames a second, the engine handing the frames of each
/// second over at its end, as a release build does (about once a second); [at] gives the app's state from each second
/// on, [drawn] whether Flutter drew in a second (no frame, so no batch, while the window is hidden), [answers] the
/// plugin's answers in the order it is read. Gives the lines written and the reads of the plugin as (second, handle).
Future<({List<String> lines, List<(int, int)> reads})> _run(
  int seconds,
  _At Function(int second) at, {
  required List<Map<String, Object>> answers,
  bool Function(int second)? drawn,
}) async {
  final lines = <String>[];
  final reads = <(int, int)>[];
  final clock = _FakeClock();
  var wall = _origin;
  var state = at(0);
  final watch = VideoFrameTimingsWatch(
    playing: () => state.kind,
    enabled: () => state.fine,
    write: lines.add,
    clock: clock,
    counts: VideoFrameCountsReader(
      handle: () async => state.handle,
      read: (handle) async {
        reads.add(((wall - _origin) ~/ 1000000, handle));
        return PluginFrameCounts.fromMap(answers[reads.length - 1]);
      },
      wallClock: () => wall,
    ),
  );
  for (var second = 1; second <= seconds; second++) {
    clock.now = Duration(seconds: second);
    wall = _origin + second * 1000000;
    state = at(second);
    if (drawn?.call(second) ?? true) {
      watch.onTimings([
        for (var frame = 1; frame <= 60; frame++)
          _frame(wall: _origin + (second - 1) * 1000000 + frame * 1000000 ~/ 60),
      ]);
    }
    await pumpEventQueue();
  }
  return (lines: lines, reads: reads);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.alexmercerind/media_kit_video');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('the counts read from the plugin\'s channel, and the line of a span', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return _span;
    });
    final counts = await readPluginFrameCounts(42);
    expect(calls.single.method, 'VideoOutputManager.FrameCounts');
    expect(calls.single.arguments, {'handle': 42});
    expect(counts!.started, isFalse);
    expect(counts.span, const Duration(seconds: 5));
    expect((counts.takes, counts.shown, counts.repeated), (290, 148, 142));
    expect((counts.newFrames, counts.dropped, counts.pending, counts.mostPerTake), (150, 2, 0, 2));
    expect((counts.avSamples, counts.avLastMs, counts.avMeanMs, counts.avLargestMs), (148, 4.0, 2.04, -12.5));
    expect(
      (counts.frameDropCount, counts.decoderFrameDropCount, counts.voDelayedFrameCount, counts.mistimedFrameCount),
      (1, 0, 0, 0),
    );
    expect(
      counts.describe(flutterFrames: 300),
      '300 Flutter frames in 5.0 s; the texture taken 290 times: 148 with a new video frame, 142 without one; 150 new '
      'video frames drawn into it; 2 drawn over before Flutter took it, 0 waiting for the next take; at most 2 in one '
      'take; A/V offset last 4.0 ms, mean 2.0 ms, largest -12.5 ms (148 readings); mpv since the file opened: 1 frame '
      'dropped, 0 dropped by the decoder, 0 delayed, 0 mistimed',
    );
  });

  test('mpv\'s dropped frames: one in the singular, the others in the plural', () {
    String mpvPart(int drops) {
      final line = PluginFrameCounts.fromMap({..._span, 'frameDropCount': drops}).describe();
      return line.substring(line.indexOf('mpv since the file opened'));
    }

    expect(mpvPart(1), 'mpv since the file opened: 1 frame dropped, 0 dropped by the decoder, 0 delayed, 0 mistimed');
    expect(mpvPart(0), 'mpv since the file opened: 0 frames dropped, 0 dropped by the decoder, 0 delayed, 0 mistimed');
    expect(mpvPart(3), 'mpv since the file opened: 3 frames dropped, 0 dropped by the decoder, 0 delayed, 0 mistimed');
  });

  test('a frame waiting at the previous read is taken in the next span: the line gives no sum it does not hold', () {
    // As the Windows job of media_kit_360's run 50085454873 gave it: 90 new frames drawn, 91 takes with a new frame
    final counts = PluginFrameCounts.fromMap(const {
      'armed': true,
      'spanMs': 3000.0,
      'takes': 91,
      'newFrames': 90,
      'shown': 91,
      'repeated': 0,
      'dropped': 0,
      'pending': 0,
      'mostPerTake': 1,
      'avSamples': 0,
    });
    expect(
      counts.describe(flutterFrames: 294),
      '294 Flutter frames in 3.0 s; the texture taken 91 times: 91 with a new video frame, 0 without one; 90 new video '
      'frames drawn into it; 0 drawn over before Flutter took it, 0 waiting for the next take; at most 1 in one take; '
      'no A/V offset (no audio, or mpv gave none)',
    );
  });

  test('a plugin without the counter: the channel says so', () async {
    // No handler: the engine answers as for a method no plugin implements (media_kit_360 1.5.0)
    expect(() => readPluginFrameCounts(42), throwsA(isA<MissingPluginException>()));
  });

  test('the counts of each span written after its frame times, read from its start', () async {
    final lines = <String>[];
    final reads = <int>[];
    String? playing;
    final clock = _FakeClock();
    var wall = 3000;
    final watch = VideoFrameTimingsWatch(
      playing: () => playing,
      enabled: () => true,
      write: lines.add,
      clock: clock,
      counts: VideoFrameCountsReader(
        handle: () async => 42,
        read: (handle) async {
          reads.add(handle);
          return PluginFrameCounts.fromMap(reads.length == 1 ? const {'armed': false} : _span);
        },
        wallClock: () => wall,
      ),
    );
    playing = 'mp4';
    // The batch that starts the span holds two frames drawn before the start read: the plugin did not count them
    watch.onTimings([_frame(wall: 1000), _frame(wall: 2000)]);
    await pumpEventQueue();
    expect(reads, [42], reason: 'the span starts: the plugin counts from now');
    clock.now += const Duration(seconds: 5);
    wall = 5003000;
    watch.onTimings([_frame(wall: 4000000), _frame(wall: 5000000)]);
    await pumpEventQueue();
    expect(reads, [42, 42]);
    expect(lines, hasLength(2));
    expect(lines.first, startsWith('Frame times while a video plays, mp4: 4 frames in 5.0 s'));
    expect(
      lines.last,
      startsWith(
        'Video frames per Flutter frame, mp4: 2 Flutter frames in 5.0 s; the texture taken 290 times: 148 with a new '
        'video frame, 142 without one;',
      ),
    );
  });

  test('the Flutter frames of a span are the ones drawn between its two reads of the plugin', () async {
    // A release build hands the timings over about once a second: the batch that starts a span holds the frames of
    // the second before the start read, which the plugin did not count. 60 Flutter frames a second, each with a new
    // video frame, the plugin read at 1 s and at 6 s: 300 Flutter frames between the reads, not 360.
    final lines = <String>[];
    final readsAt = <int>[];
    final clock = _FakeClock();
    const origin = 1800000000000000;
    var wall = origin;
    final watch = VideoFrameTimingsWatch(
      playing: () => 'mp4',
      enabled: () => true,
      write: lines.add,
      clock: clock,
      counts: VideoFrameCountsReader(
        handle: () async => 42,
        read: (handle) async {
          readsAt.add(wall);
          return PluginFrameCounts.fromMap(
            readsAt.length == 1
                ? const {'armed': false}
                : const {'armed': true, 'spanMs': 5000.0, 'takes': 300, 'newFrames': 300, 'shown': 300},
          );
        },
        wallClock: () => wall,
      ),
    );
    for (var second = 1; second <= 6; second++) {
      clock.now = Duration(seconds: second);
      wall = origin + second * 1000000;
      watch.onTimings([
        for (var frame = 1; frame <= 60; frame++) _frame(wall: origin + (second - 1) * 1000000 + frame * 1000000 ~/ 60),
      ]);
      await pumpEventQueue();
    }
    expect(readsAt, [origin + 1000000, origin + 6000000], reason: 'the plugin read when the span starts and ends');
    expect(lines, hasLength(2));
    expect(
      lines.last,
      startsWith(
        'Video frames per Flutter frame, mp4: 300 Flutter frames in 5.0 s; the texture taken 300 times: 300 with a '
        'new video frame, 0 without one;',
      ),
    );
  });

  test('a plugin without the counter is asked once, and the frame times are still written', () async {
    final lines = <String>[];
    var reads = 0;
    String? playing = 'ivf';
    final clock = _FakeClock();
    final reader = VideoFrameCountsReader(
      handle: () async => 7,
      read: (handle) async {
        reads++;
        throw MissingPluginException('No implementation found for method VideoOutputManager.FrameCounts');
      },
    );
    final watch = VideoFrameTimingsWatch(
      playing: () => playing,
      enabled: () => true,
      write: lines.add,
      clock: clock,
      counts: reader,
    );
    for (var span = 0; span < 3; span++) {
      watch.onTimings([_frame()]);
      await pumpEventQueue();
      clock.now += const Duration(seconds: 5);
      watch.onTimings([_frame()]);
      await pumpEventQueue();
    }
    expect(reads, 1);
    expect(reader.offered, isFalse);
    expect(lines, hasLength(3));
    expect(lines.every((line) => line.startsWith('Frame times while a video plays, ivf')), isTrue);
    playing = null;
  });

  test('no line when no player plays, or when the player changed during the span', () async {
    int? handle;
    var wall = 0;
    final bounds = <(int, int)>[];
    final reader = VideoFrameCountsReader(
      handle: () async => handle,
      read: (handle) async => PluginFrameCounts.fromMap(_span),
      wallClock: () => wall += 1000,
    );
    int frames(int from, int to) {
      bounds.add((from, to));
      return 10;
    }

    await reader.start();
    expect(await reader.line(frames), isNull, reason: 'no player');
    handle = 1;
    await reader.start();
    handle = 2;
    expect(await reader.line(frames), isNull, reason: 'another player since the start');
    await reader.start();
    expect(await reader.line(frames), startsWith('10 Flutter frames in 5.0 s'));
    expect(bounds, [(wall - 1000, wall)], reason: 'the wall clock at the start read and at this one');
  });

  // Every way a span ends: the Flutter frames of the line and the plugin's counts must cover the same stretch of time,
  // from the start read to the end read. The 5 s clock is the test 'the Flutter frames of a span are the ones drawn
  // between its two reads of the plugin' above.

  test('a span that ends with a pause: the frames of its last batch count, as the plugin counted them', () async {
    // Paused at 3.9 s; the batch of 3 to 4 s is the first one after the pause and ends the span. The plugin, read at
    // 1 s and 4 s, took the texture 174 times; Flutter drew 180 frames between the two reads.
    final run = await _run(
      4,
      (second) => (kind: second < 4 ? 'mp4' : null, handle: 42, fine: true),
      answers: [_start, _counted(174, spanMs: 3000)],
    );
    expect(run.reads, [(1, 42), (4, 42)]);
    expect(run.lines, hasLength(2));
    expect(run.lines.first, startsWith('Frame times while a video plays, mp4: 180 frames in 3.0 s, build'));
    expect(
      run.lines.last,
      startsWith(
        'Video frames per Flutter frame, mp4: 180 Flutter frames in 3.0 s; the texture taken 174 times: 174 with a '
        'new video frame, 0 without one;',
      ),
    );
  });

  test('a span that ends because the log leaves the fine level: the frames of its last batch count', () async {
    // The watch writes with the log's fine level, which no longer takes it there: in the app this line is gathered but
    // not written; the counts it would give still cover the stretch of the plugin's two reads
    final run = await _run(
      4,
      (second) => (kind: 'mp4', handle: 42, fine: second < 4),
      answers: [_start, _counted(180, spanMs: 3000)],
    );
    expect(run.reads, [(1, 42), (4, 42)]);
    expect(run.lines.first, startsWith('Frame times while a video plays, mp4: 180 frames in 3.0 s, build'));
    expect(
      run.lines.last,
      startsWith('Video frames per Flutter frame, mp4: 180 Flutter frames in 3.0 s; the texture taken 180 times'),
    );
  });

  test('a file of another kind in the same player: the first span keeps its last batch, the next starts at its own '
      'read', () async {
    final run = await _run(
      9,
      (second) => (kind: second < 4 ? 'mp4' : 'mkv', handle: 42, fine: true),
      answers: [_start, _counted(180, spanMs: 3000), _start, _counted(300, spanMs: 5000)],
    );
    expect(run.reads, [
      (1, 42),
      (4, 42),
      (4, 42),
      (9, 42),
    ], reason: 'the end read of the first span, then the start read of the next');
    expect(run.lines, hasLength(4));
    expect(run.lines[0], startsWith('Frame times while a video plays, mp4: 180 frames in 3.0 s, build'));
    expect(
      run.lines[1],
      startsWith('Video frames per Flutter frame, mp4: 180 Flutter frames in 3.0 s; the texture taken 180 times'),
    );
    // The frame times of the next span hold the batch that started it, as before; its Flutter frames do not
    expect(run.lines[2], startsWith('Frame times while a video plays, mkv: 360 frames in 5.0 s, build'));
    expect(
      run.lines[3],
      startsWith('Video frames per Flutter frame, mkv: 300 Flutter frames in 5.0 s; the texture taken 300 times'),
    );
  });

  test('the player disposed: no line of counts for its span, and the next video is read from its own start', () async {
    // The page closes at 3.5 s (activeDesktopVideo cleared, no player); another video plays from 5 s in player 43
    final run = await _run(
      10,
      (second) => switch (second) {
        < 4 => (kind: 'mp4', handle: 42, fine: true),
        4 => (kind: null, handle: null, fine: true),
        _ => (kind: 'mp4', handle: 43, fine: true),
      },
      answers: [_start, _start, _counted(300, spanMs: 5000)],
    );
    expect(run.reads, [(1, 42), (5, 43), (10, 43)], reason: 'no end read without a player');
    expect(run.lines, hasLength(3));
    expect(run.lines[0], startsWith('Frame times while a video plays, mp4: 180 frames in 3.0 s, build'));
    expect(run.lines[1], startsWith('Frame times while a video plays, mp4: 360 frames in 5.0 s, build'));
    expect(
      run.lines[2],
      startsWith('Video frames per Flutter frame, mp4: 300 Flutter frames in 5.0 s; the texture taken 300 times'),
    );
  });

  test('a second video opened while one plays, in another player: no line of counts for the span of both', () async {
    // Between two batches the first page closes and the next one plays its video (same kind) in player 43: the span
    // goes on, but its end read would be of another player than its start read
    final run = await _run(
      12,
      (second) => (kind: 'mp4', handle: second < 4 ? 42 : 43, fine: true),
      answers: [_start, _start, _counted(300, spanMs: 5000)],
    );
    expect(run.reads, [(1, 42), (7, 43), (12, 43)]);
    expect(run.lines, hasLength(3));
    expect(run.lines[0], startsWith('Frame times while a video plays, mp4: 360 frames in 5.0 s, build'));
    expect(run.lines[1], startsWith('Frame times while a video plays, mp4: 360 frames in 5.0 s, build'));
    expect(
      run.lines[2],
      startsWith('Video frames per Flutter frame, mp4: 300 Flutter frames in 5.0 s; the texture taken 300 times'),
    );
    // Of another kind: the change of kind ends the first span, with no line of counts, and the next one is read
    final other = await _run(
      9,
      (second) => (kind: second < 4 ? 'mp4' : 'mkv', handle: second < 4 ? 42 : 43, fine: true),
      answers: [_start, _start, _counted(300, spanMs: 5000)],
    );
    expect(other.reads, [(1, 42), (4, 43), (9, 43)]);
    expect(other.lines, hasLength(3));
    expect(other.lines[0], startsWith('Frame times while a video plays, mp4: 180 frames in 3.0 s, build'));
    expect(other.lines[1], startsWith('Frame times while a video plays, mkv: 360 frames in 5.0 s, build'));
    expect(
      other.lines[2],
      startsWith('Video frames per Flutter frame, mkv: 300 Flutter frames in 5.0 s; the texture taken 300 times'),
    );
  });

  test('the window hidden while the video plays on: the span ends at the first batch after it, frames of both ends '
      'counted', () async {
    // Flutter draws nothing from 3 s to 19 s (no batch); mpv goes on drawing into the texture, which nobody takes. The
    // batch of 19 to 20 s ends the span on the clock: the plugin read at 1 s and 20 s, the Flutter frames of 1 to 3 s
    // and of 19 to 20 s.
    final run = await _run(
      20,
      (second) => (kind: 'mp4', handle: 42, fine: true),
      drawn: (second) => second <= 3 || second == 20,
      answers: [_start, _counted(180, spanMs: 19000, newFrames: 1140, dropped: 960)],
    );
    expect(run.reads, [(1, 42), (20, 42)]);
    expect(run.lines, hasLength(2));
    // The frame times keep every batch reported during the span, the one that started it included, as before
    expect(run.lines.first, startsWith('Frame times while a video plays, mp4: 240 frames in 19.0 s, build'));
    expect(
      run.lines.last,
      startsWith(
        'Video frames per Flutter frame, mp4: 180 Flutter frames in 19.0 s; the texture taken 180 times: 180 with a '
        'new video frame, 0 without one; 1140 new video frames drawn into it; 960 drawn over before Flutter took it',
      ),
    );
  });
}
