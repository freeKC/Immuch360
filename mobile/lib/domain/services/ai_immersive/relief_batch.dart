// A whole folder converted to AI relief in one go on the Meta Quest (GitHub issue 19): the headset makes the depth map
// of each photo, one after the other, and keeps it in its relief cache, where the immersive viewer finds it when the
// photo shows, in relief at once rather than after seconds of the model. The headset does the work
// (ImmersiveApi.makeReliefMap, relief/ReliefJob.kt makeMap); here is the queue: n of N, Cancel, the photos the cache
// knows already counted as ready, a pause while the viewer shows a photo (one model in memory at a time), and a stop
// when the headset refuses every photo (too warm, not enough memory, no depth model). Pure: what it calls comes as
// functions.

import 'dart:async';

import 'package:immich_mobile/domain/models/ai_immersive/stereo_pair_requests.dart';
import 'package:logging/logging.dart';

final _log = Logger('ReliefBatch');

/// How the map of one photo went, as the headset names it (ReliefMapOutcome in relief/ReliefJob.kt)
enum ReliefMapOutcome {
  /// Made by the model and kept in the relief cache
  made,

  /// In the relief cache already
  cached,

  /// The batch was cancelled before this photo
  stopped,
  tooWarm,
  notEnoughMemory,
  notInThisVersion,
  modelMissing,
  modelDamaged,

  /// The model or the cache failed on this photo
  failed,

  /// The photo could not be downloaded or decoded
  unreadable;

  /// The outcome and the message the headset answered with ("tooWarm", "failed: message"); a name this build does
  /// not know is a failure
  static ({ReliefMapOutcome outcome, String detail}) parse(String answer) {
    final colon = answer.indexOf(': ');
    final name = colon < 0 ? answer : answer.substring(0, colon);
    final detail = colon < 0 ? '' : answer.substring(colon + 2);
    for (final outcome in values) {
      if (outcome.name == name) {
        return (outcome: outcome, detail: detail);
      }
    }
    return (outcome: failed, detail: answer);
  }

  /// Whether the headset would refuse every photo after this one: the batch stops
  bool get stopsBatch => switch (this) {
    tooWarm || notEnoughMemory || notInThisVersion || modelMissing || modelDamaged => true,
    _ => false,
  };
}

/// The most photos a batch takes, the first ones of the folder: the relief cache of the headset keeps about 280 maps
/// of the model (ReliefCache.MAX_BYTES, the maps read the longest ago going first), so that the last photos of a batch
/// never push out its first ones
const reliefBatchMaxPhotos = 250;

/// How often a batch paused for the viewer looks whether it closed
const reliefBatchViewerPoll = Duration(seconds: 2);

/// One photo of a batch, ready for the headset: where it reads the photo, and the relief request the viewer would get
/// for it (the same key of the cache)
class ReliefBatchPhoto {
  const ReliefBatchPhoto({required this.url, required this.request});

  final String url;
  final DepthReliefRequest request;
}

enum ReliefBatchState {
  /// Before [ReliefBatch.run]
  ready,
  running,

  /// Waits while the immersive viewer is open
  paused,
  finished,
  cancelled,

  /// The headset refuses the photos: [ReliefBatchProgress.stopReason] says why
  stopped,
}

/// Where a batch is: [done] of [total] photos, [made] by the model, [kept] from the cache, [passed] over (a photo that
/// has its own 3D view or is 360°, or that could not be read or converted), the name of the photo it works on
class ReliefBatchProgress {
  const ReliefBatchProgress({
    required this.total,
    this.done = 0,
    this.made = 0,
    this.kept = 0,
    this.passed = 0,
    this.state = ReliefBatchState.ready,
    this.current,
    this.stopReason,
  });

  final int total;
  final int done;
  final int made;
  final int kept;
  final int passed;
  final ReliefBatchState state;
  final String? current;
  final ReliefMapOutcome? stopReason;

  /// Whether the batch is over, whichever way
  bool get isOver => switch (state) {
    ReliefBatchState.finished || ReliefBatchState.cancelled || ReliefBatchState.stopped => true,
    _ => false,
  };

  ReliefBatchProgress _with({
    int? done,
    int? made,
    int? kept,
    int? passed,
    ReliefBatchState? state,
    String? current,
    ReliefMapOutcome? stopReason,
  }) => ReliefBatchProgress(
    total: total,
    done: done ?? this.done,
    made: made ?? this.made,
    kept: kept ?? this.kept,
    passed: passed ?? this.passed,
    state: state ?? this.state,
    current: current ?? this.current,
    stopReason: stopReason ?? this.stopReason,
  );

  @override
  String toString() =>
      'ReliefBatchProgress($done of $total, made $made, kept $kept, passed $passed, $state'
      '${stopReason == null ? '' : ', $stopReason'})';
}

/// The queue of a folder: each of [items] (the first [reliefBatchMaxPhotos]) is made ready by [prepare] (null passes it
/// over), then its map asked with [makeMap] (ImmersiveApi.makeReliefMap), one at a time. [viewerOpen] tells whether
/// the immersive viewer is open: the batch then waits, after [endMaps] gave the memory of its model back, and goes on
/// once it closed. [endMaps] runs at the end too, whatever the end. [onProgress] is told each step.
class ReliefBatch<T> {
  ReliefBatch({
    required List<T> items,
    required this.nameOf,
    required this.prepare,
    required this.makeMap,
    required this.endMaps,
    required this.viewerOpen,
    this.onProgress,
    this.viewerPoll = reliefBatchViewerPoll,
  }) : items = List.unmodifiable(items.take(reliefBatchMaxPhotos)),
       _progress = ReliefBatchProgress(
         total: items.length < reliefBatchMaxPhotos ? items.length : reliefBatchMaxPhotos,
       );

  final List<T> items;
  final String Function(T item) nameOf;
  final Future<ReliefBatchPhoto?> Function(T item) prepare;
  final Future<String> Function(String url, String depthRelief) makeMap;
  final Future<void> Function() endMaps;
  final bool Function() viewerOpen;
  final void Function(ReliefBatchProgress progress)? onProgress;
  final Duration viewerPoll;

  ReliefBatchProgress _progress;
  bool _cancelled = false;
  bool _started = false;

  ReliefBatchProgress get progress => _progress;

  /// Stops the batch: the map under way ends on the headset and is kept, nothing more is asked
  void cancel() {
    if (_cancelled || _progress.isOver) {
      return;
    }
    _cancelled = true;
    _log.info('Relief of the folder cancelled at ${_progress.done} of ${_progress.total}');
    unawaited(_endMaps());
  }

  void _emit(ReliefBatchProgress progress) {
    _progress = progress;
    onProgress?.call(progress);
  }

  Future<void> _endMaps() async {
    try {
      await endMaps();
    } catch (error) {
      _log.warning('The headset did not end the relief maps: $error');
    }
  }

  /// Runs the queue once; the progress at its end
  Future<ReliefBatchProgress> run() async {
    if (_started) {
      throw StateError('A relief batch runs once');
    }
    _started = true;
    _emit(_progress._with(state: ReliefBatchState.running));
    try {
      for (final item in items) {
        if (!await _waitForViewer()) {
          break;
        }
        final name = nameOf(item);
        _emit(_progress._with(current: name));
        final outcome = await _convert(item, name);
        if (_cancelled) {
          // The map under way was kept by the headset: counted as it went
          if (outcome != null && outcome != ReliefMapOutcome.stopped) {
            _count(outcome);
          }
          break;
        }
        if (outcome != null && outcome.stopsBatch) {
          _log.info('Relief of the folder stopped at ${_progress.done} of ${_progress.total}: $outcome');
          _emit(_progress._with(state: ReliefBatchState.stopped, stopReason: outcome));
          return _progress;
        }
        _count(outcome);
      }
      final state = _cancelled ? ReliefBatchState.cancelled : ReliefBatchState.finished;
      _emit(_progress._with(state: state));
      _log.info('Relief of the folder: $_progress');
      return _progress;
    } finally {
      await _endMaps();
    }
  }

  /// Counts the photo just done: null for one passed over before the headset was asked
  void _count(ReliefMapOutcome? outcome) {
    final p = _progress;
    _emit(switch (outcome) {
      ReliefMapOutcome.made => p._with(done: p.done + 1, made: p.made + 1),
      ReliefMapOutcome.cached => p._with(done: p.done + 1, kept: p.kept + 1),
      _ => p._with(done: p.done + 1, passed: p.passed + 1),
    });
  }

  /// The map of [item]; null when it was passed over before the headset was asked
  Future<ReliefMapOutcome?> _convert(T item, String name) async {
    final ReliefBatchPhoto? photo;
    try {
      photo = await prepare(item);
    } catch (error) {
      _log.info('$name passed over in the relief of the folder: $error');
      return null;
    }
    if (photo == null || _cancelled) {
      return null;
    }
    try {
      final answer = ReliefMapOutcome.parse(await makeMap(photo.url, photo.request.toJsonString()));
      if (answer.outcome != ReliefMapOutcome.made && answer.outcome != ReliefMapOutcome.cached) {
        _log.info('Relief map of $name: ${answer.outcome} ${answer.detail}');
      }
      return answer.outcome;
    } catch (error) {
      _log.warning('The headset could not make the relief map of $name: $error');
      return ReliefMapOutcome.failed;
    }
  }

  /// Waits while the immersive viewer is open, its model given back first; false once cancelled
  Future<bool> _waitForViewer() async {
    if (!viewerOpen()) {
      return !_cancelled;
    }
    _log.info('Relief of the folder paused while the viewer is open');
    _emit(_progress._with(state: ReliefBatchState.paused));
    await _endMaps();
    while (viewerOpen() && !_cancelled) {
      await Future<void>.delayed(viewerPoll);
    }
    if (_cancelled) {
      return false;
    }
    _log.info('Relief of the folder goes on');
    _emit(_progress._with(state: ReliefBatchState.running));
    return true;
  }
}
