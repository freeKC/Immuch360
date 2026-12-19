// The frame counter of the video plugin in the log, at the fine level, beside the frame times of Flutter
// (video_frame_timings.dart): for each span of playback, how many new video frames the Flutter frames showed. The
// plugin media_kit_360 counts, from its version after 1.5.0 (IMMUCH360-NOTE.md of media_kit_video, patch 25), each
// take of the player's texture by Flutter: with a new video frame (shown), without one (repeated), and the new frames
// drawn over before Flutter took them; with mpv's A/V offset and its own drop counts. A plugin that does not count
// (1.5.0, or the macOS plugin) answers that it has no such call: nothing more is asked or written then. The call goes
// straight to the plugin's channel, so that this file needs nothing of the plugin's Dart side and builds with any
// version of it. No frame rate or smoothness is claimed from these lines: they are what one computer did with one
// video.

import 'package:flutter/services.dart';
import 'package:immich_mobile/desktop/video/media_kit_controller_adapter.dart';

/// The counts of one span, as the plugin gives them (VideoOutputManager.FrameCounts)
class PluginFrameCounts {
  const PluginFrameCounts({
    required this.started,
    required this.span,
    this.takes = 0,
    this.shown = 0,
    this.repeated = 0,
    this.newFrames = 0,
    this.dropped = 0,
    this.pending = 0,
    this.mostPerTake = 0,
    this.avSamples = 0,
    this.avLastMs,
    this.avMeanMs,
    this.avLargestMs,
    this.frameDropCount,
    this.decoderFrameDropCount,
    this.voDelayedFrameCount,
    this.mistimedFrameCount,
  });

  factory PluginFrameCounts.fromMap(Map<Object?, Object?> map) {
    int count(String key) => (map[key] as num?)?.toInt() ?? 0;
    int? mpvCount(String key) => (map[key] as num?)?.toInt();
    final samples = count('avSamples');
    double? offset(String key) => samples > 0 ? (map[key] as num?)?.toDouble() : null;
    return PluginFrameCounts(
      started: map['armed'] != true,
      span: Duration(microseconds: (((map['spanMs'] as num?) ?? 0) * 1000).round()),
      takes: count('takes'),
      shown: count('shown'),
      repeated: count('repeated'),
      newFrames: count('newFrames'),
      dropped: count('dropped'),
      pending: count('pending'),
      mostPerTake: count('mostPerTake'),
      avSamples: samples,
      avLastMs: offset('avLastMs'),
      avMeanMs: offset('avMeanMs'),
      avLargestMs: offset('avLargestMs'),
      frameDropCount: mpvCount('frameDropCount'),
      decoderFrameDropCount: mpvCount('decoderFrameDropCount'),
      voDelayedFrameCount: mpvCount('voDelayedFrameCount'),
      mistimedFrameCount: mpvCount('mistimedFrameCount'),
    );
  }

  /// This read started the plugin's counter: nothing is counted in it
  final bool started;
  final Duration span;

  /// Takes of the texture by Flutter, with a new video frame ([shown]) or without ([repeated])
  final int takes;
  final int shown;
  final int repeated;

  /// New video frames drawn into the texture; [dropped] drawn over before a take; [pending] not taken yet
  final int newFrames;
  final int dropped;
  final int pending;
  final int mostPerTake;

  /// mpv's A/V offset in milliseconds, read with each new frame; null without a reading
  final int avSamples;
  final double? avLastMs;
  final double? avMeanMs;
  final double? avLargestMs;

  /// mpv's counts since the file opened; null when mpv did not give them
  final int? frameDropCount;
  final int? decoderFrameDropCount;
  final int? voDelayedFrameCount;
  final int? mistimedFrameCount;

  static String _ms(double value) => value.toStringAsFixed(1);

  /// The line of the log, as the plugin's VideoFrameCounts.describe words it; [flutterFrames] the Flutter frames the
  /// engine reported for the same span
  String describe({int? flutterFrames}) {
    if (started) {
      return 'the counter starts now';
    }
    final seconds = (span.inMicroseconds / 1e6).toStringAsFixed(1);
    final takesPart = flutterFrames == null
        ? 'the texture taken $takes times in $seconds s'
        : '$flutterFrames Flutter frames in $seconds s; the texture taken $takes times';
    final offsets = avSamples > 0
        ? 'A/V offset last ${_ms(avLastMs ?? 0)} ms, mean ${_ms(avMeanMs ?? 0)} ms, largest '
              '${_ms(avLargestMs ?? 0)} ms ($avSamples readings)'
        : 'no A/V offset (no audio, or mpv gave none)';
    final drops = frameDropCount;
    final mpv = drops == null
        ? ''
        : '; mpv since the file opened: $drops ${drops == 1 ? 'frame' : 'frames'} dropped, '
              '${decoderFrameDropCount ?? 0} dropped by the decoder, ${voDelayedFrameCount ?? 0} delayed, '
              '${mistimedFrameCount ?? 0} mistimed';
    // The new frames drawn and the takes with a new frame are said apart: a frame waiting at the previous read is
    // drawn in that span and taken in this one
    return '$takesPart: $shown with a new video frame, $repeated without one; $newFrames new video frames drawn into '
        'it; $dropped drawn over before Flutter took it, $pending waiting for the next take; at most $mostPerTake in '
        'one take; $offsets$mpv';
  }
}

const _videoChannel = MethodChannel('com.alexmercerind/media_kit_video');

/// The plugin's counts of the player [handle] since its previous read (the first read starts its counter); null when
/// the player has no video output; [MissingPluginException] when the plugin has no counter
Future<PluginFrameCounts?> readPluginFrameCounts(int handle) async {
  final value = await _videoChannel.invokeMethod<Object?>('VideoOutputManager.FrameCounts', {'handle': handle});
  return value is Map ? PluginFrameCounts.fromMap(value) : null;
}

/// The handle of the player of the app's video that plays now (activeDesktopVideo), null when none holds a player
Future<int?> playingPlayerHandle() async {
  final player = activeDesktopVideo.value?.videoController.value?.player;
  return player == null ? null : await player.handle;
}

/// The wall clock in microseconds since the epoch, the clock of FramePhase.rasterFinishWallTime
int wallClockMicros() => DateTime.now().microsecondsSinceEpoch;

/// Reads the plugin's counts over the spans of [VideoFrameTimingsWatch]: [start] when a span starts (the counts since
/// then are what the next read gives), [line] when it ends. Stops asking once the plugin says it has no counter. The
/// wall clock at each read bounds the Flutter frames of the span: the engine hands the timings over late (about once a
/// second in a release build), so the batch that starts a span holds frames drawn before the plugin counted.
class VideoFrameCountsReader {
  VideoFrameCountsReader({
    Future<int?> Function()? handle,
    Future<PluginFrameCounts?> Function(int handle)? read,
    int Function()? wallClock,
  }) : _handle = handle ?? playingPlayerHandle,
       _read = read ?? readPluginFrameCounts,
       _wallClock = wallClock ?? wallClockMicros;

  final Future<int?> Function() _handle;
  final Future<PluginFrameCounts?> Function(int handle) _read;
  final int Function() _wallClock;

  /// False once the plugin answered that it has no counter
  bool get offered => _offered;
  bool _offered = true;
  int? _spanHandle;
  int? _spanStart;

  Future<PluginFrameCounts?> _readOf(int handle) async {
    try {
      return await _read(handle);
    } on MissingPluginException {
      _offered = false;
      return null;
    }
  }

  /// A span starts: the counts of the playing player begin now
  Future<void> start() async {
    if (!_offered) {
      return;
    }
    final handle = await _handle();
    _spanHandle = handle;
    if (handle != null) {
      _spanStart = _wallClock();
      await _readOf(handle);
    }
  }

  /// The counts since [start] as one line, with the Flutter frames of the span: [flutterFramesBetween] gives how many
  /// finished their raster after the wall clock time of the start read and up to that of this read (microseconds);
  /// null when the plugin does not count, no player plays, or the player changed since [start]
  Future<String?> line(int Function(int fromMicros, int toMicros) flutterFramesBetween) async {
    final started = _spanHandle;
    final from = _spanStart;
    _spanHandle = null;
    _spanStart = null;
    if (!_offered || started == null || from == null) {
      return null;
    }
    final handle = await _handle();
    if (handle != started) {
      return null;
    }
    final to = _wallClock();
    final counts = await _readOf(handle!);
    if (counts == null || counts.started) {
      return null;
    }
    return counts.describe(flutterFrames: flutterFramesBetween(from, to));
  }
}
