// The stream an Immich server converts while the video plays (HLS, Immich 3.0 and later, real-time transcoding turned
// on by its administrator), served to the player of the app by the local media bridge. The player only ever sees an
// address on 127.0.0.1: the requests to the server are made here, through the app's HTTP client, which carries the
// session, the custom headers, the client certificate and the certificates the user trusts as for every other media.
// No key is ever put in an address.
//
// What the server does, read in its code at 3.0.0, 3.4.3 and 4.0.1 and seen on running servers:
// - the main playlist makes a session. Its segments stay on the server's disk until a DELETE, or five minutes without
//   a request;
// - a session has one ffmpeg, which converts from the segment asked onwards. Asking more than one segment further than
//   it is, or an earlier one than it started from, starts it again there. So the segments are asked one at a time, the
//   one of the position first, then the init file with that number in a header (without it, the server would start at
//   the beginning of the video);
// - a segment is waited for 15 s, then the answer is 404, as for a session that no longer exists. Only the playlist of
//   the session tells them apart: it answers as long as the session lives, and starts nothing. A session that lives is
//   asked for the segment again: opening another one would start the conversion again on a server already too slow;
// - a segment may be kept by a cache for a day: every request says no-store, so that a video neither fills the HTTP
//   cache of the app nor is read from it.

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:immich_mobile/domain/services/network_file_system.dart';
import 'package:immich_mobile/domain/services/realtime/hls_master.dart';
import 'package:immich_mobile/domain/services/realtime/realtime_sessions.dart';
import 'package:immich_mobile/domain/services/video_link_rule.dart';
import 'package:logging/logging.dart';

final _log = Logger('ImmichRealtimeStream');

enum RealtimeFailure {
  /// The administrator did not turn the function on, or the server is older than it
  off,

  /// The server has not read the video yet (its metadata job)
  notReady,

  /// No size the server offers suits
  noVariant,

  /// The server refused the session of the app, or this video to this user
  refused,

  /// No answer, or an error of the server or of a proxy
  unreachable,

  /// The session lives and its segment did not come, three times 15 s in a row
  tooSlow,

  /// The server ended the session again and again
  sessionLost,

  /// An answer that is not what Immich sends
  malformed,

  /// The server now converts with other settings: the player must load the playlist again
  changed,

  /// The stream is closed
  stopped,
}

class RealtimeStreamException implements Exception {
  const RealtimeStreamException(this.failure, this.message);

  final RealtimeFailure failure;

  /// For the log: never an address, a header or a key
  final String message;

  @override
  String toString() => 'RealtimeStreamException(${failure.name}): $message';
}

enum RealtimePhase {
  /// Nothing was asked to the server yet
  idle,

  /// A session is being opened, up to the first segment
  opening,
  ready,

  /// The session was ended; the requests of the player wait ([RealtimeHold])
  held,

  /// The player must load the playlist again, at [RealtimeStreamState.position]
  reload,
  failed,
  stopped,
}

@immutable
class RealtimeStreamState {
  const RealtimeStreamState(this.phase, {this.failure, this.position});

  final RealtimePhase phase;

  /// Why, with [RealtimePhase.failed]. A later request that succeeds brings [RealtimePhase.ready] back.
  final RealtimeFailure? failure;
  final Duration? position;

  @override
  bool operator ==(Object other) =>
      other is RealtimeStreamState && other.phase == phase && other.failure == failure && other.position == position;

  @override
  int get hashCode => Object.hash(phase, failure, position);

  @override
  String toString() => 'RealtimeStreamState(${phase.name}, ${failure?.name}, $position)';
}

/// How long the stream waits; the tests shorten it
@immutable
class RealtimeTimings {
  const RealtimeTimings({
    this.main = const Duration(seconds: 20),
    this.lateMain = const Duration(seconds: 60),
    this.playlist = const Duration(seconds: 10),
    this.segment = const Duration(seconds: 25),
    this.silence = const Duration(seconds: 20),
    this.again = const Duration(seconds: 1),
  });

  /// The main playlist: the server gives itself 5 s to make a session
  final Duration main;

  /// An answer later than [main] is still awaited this long, for the session it names to be ended
  final Duration lateMain;

  /// The playlist of a size, and the end of a session
  final Duration playlist;

  /// The answer about a segment: more than the 15 s the server waits for it
  final Duration segment;

  /// A body that brings nothing for this long
  final Duration silence;

  /// Before asking again after a 404 or a failure that came at once
  final Duration again;
}

/// What the stream measured: the server and the link apart, as a server that converts slowly is not a slow connection
class RealtimeMeter {
  RealtimeMeter({DateTime Function()? clock}) : link = VideoLinkMeter(clock: clock);

  /// The bytes of the segments, from the first byte of each answer to its last
  final VideoLinkMeter link;

  /// From the first request of the last segment to its first byte, the 404 in between included
  Duration? get serverWait => _serverWait;
  Duration? _serverWait;
}

/// Picks the size to play among those of the server, null when none suits
typedef RealtimeVariantChoice = HlsVariant? Function(HlsMaster master);

/// The server's live conversion of one video. Making one asks nothing to the server: the first [open], or the first
/// request of a player, does. [stop] must be called when the viewer closes.
class ImmichRealtimeStream implements NetworkConversion, RealtimeSessionHolder {
  /// [endpoint] gives the address of the server's API as the app has it ("http://NAS:2283/api"), at each request: the
  /// app may move from the address at home to the one outside. [client] gives the app's HTTP client.
  ImmichRealtimeStream({
    required this._assetId,
    required this._endpoint,
    required this._client,
    required this._sessions,
    required this._choose,
    this.timings = const RealtimeTimings(),
    this.maxMemory = defaultMaxMemory,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       meter = RealtimeMeter(clock: clock);

  static const defaultMaxMemory = 32 * 1024 * 1024;
  static const playlistName = 'video.m3u8';
  static const initName = 'init.mp4';
  static String segmentName(int index) => '$index.m4s';
  static final _segmentName = RegExp(r'^(0|[1-9][0-9]{0,8})\.m4s$');

  /// The number of the segment the player will ask after the init file (the server's ImmichHeader.HlsInitSegment)
  static const segmentHeader = 'x-immich-hls-msn';

  /// Requests of one segment to a session that lives
  static const _maxTries = 3;

  /// Sessions opened one after the other because the server had ended the one before, without a segment in between
  static const _maxReopenings = 2;

  /// Redirections to another server followed for one DELETE
  static const _maxSendings = 3;

  /// A segment this close to another is the same place of the video: the server goes on from one to the other
  static const _near = 2;

  final String _assetId;
  final String? Function() _endpoint;
  final http.Client Function() _client;
  final RealtimeSessions _sessions;
  final RealtimeVariantChoice _choose;
  final RealtimeTimings timings;

  /// The most bytes of segments kept, the one being received included
  final int maxMemory;
  final DateTime Function() _clock;
  final RealtimeMeter meter;

  final ValueNotifier<RealtimeStreamState> _state = ValueNotifier(const RealtimeStreamState(RealtimePhase.idle));
  ValueListenable<RealtimeStreamState> get state => _state;

  _Session? _current;
  Future<_Session?>? _opening;

  /// Changes when the sessions asked so far are no longer wanted: one that is answered after that is ended at once
  int _epoch = 0;
  int _reopenings = 0;
  bool _stopped = false;
  final Set<RealtimeHold> _holds = {};
  Completer<void>? _gate;

  /// What the server still has to answer about sessions to end
  final Set<Future<void>> _pending = {};

  /// The size, the playlist and the init file the player has
  HlsVariant? _variant;
  HlsMedia? _media;
  Uint8List? _init;

  /// A new session gave another playlist or init file than the player has
  bool _reload = false;

  final LinkedHashMap<int, Uint8List> _segments = LinkedHashMap();
  final Map<int, _Job> _jobs = {};
  _Job? _running;
  bool _working = false;

  /// The last failure told, which reaches both those who wait for a session and those who wait for a segment
  RealtimeStreamException? _told;

  /// Stops the request under way for [_running]
  Completer<void>? _cancel;

  /// The last segment asked, where the player is
  int? _latest;
  Duration _startAt = Duration.zero;
  int _opens = 0;
  Completer<void>? _leaveOpen;
  Future<void>? _lastOpen;

  /// The server typed with http that sends to https, by the address typed
  final Map<String, Uri> _upgraded = {};

  /// The size being played, once known
  HlsVariant? get variant => _variant;

  /// The length of the video, once known
  Duration? get duration => _media?.duration;

  /// The bytes of segments held
  int get heldBytes => _segments.values.fold(0, (sum, bytes) => sum + bytes.length);

  @override
  String get playlist => playlistName;

  @override
  GeneratedFile? file(String name) => null;

  /// Opens the stream at [at]: completes once a player can start there, with the playlist, the init file and the
  /// first segment in memory. Called again while it opens (a jump), only the last position counts, and both calls
  /// complete with it. Throws a [RealtimeStreamException].
  Future<void> open({Duration at = Duration.zero}) {
    if (_stopped) {
      return Future.error(const RealtimeStreamException(RealtimeFailure.stopped, 'the stream is closed'));
    }
    _leaveOpen?.complete();
    final leave = _leaveOpen = Completer<void>();
    _startAt = at;
    _reopenings = 0;
    letGo(RealtimeHold.viewer);
    letGo(RealtimeHold.otherStream);
    return _lastOpen = _open(++_opens, at, leave);
  }

  Future<void> _open(int serial, Duration at, Completer<void> leave) async {
    try {
      if (_reload) {
        _adopt();
      }
      final media = _media ?? (await _wanted(leave.future)).media;
      if (serial == _opens) {
        await _segment(media.indexAt(at), leave: leave.future);
      }
    } on _Left {
      // Another position was asked meanwhile, see below
    }
    if (serial != _opens) {
      return _lastOpen;
    }
    _leaveOpen = null;
    if (!_stopped && _holds.isEmpty) {
      // From memory, when the place was held already
      _state.value = const RealtimeStreamState(RealtimePhase.ready);
    }
  }

  /// The viewer left the video: the session ends, the requests of its player wait
  Future<void> suspend() => hold(RealtimeHold.viewer);

  /// The viewer is back on the video: the next request opens a session. Opens nothing itself.
  void resume() {
    letGo(RealtimeHold.viewer);
    letGo(RealtimeHold.otherStream);
  }

  @override
  Future<void> hold(RealtimeHold why) {
    if (_stopped) {
      return _settled();
    }
    final first = _holds.isEmpty;
    _holds.add(why);
    if (first) {
      _gate = Completer<void>();
      _epoch++;
      _stopRequest();
      final current = _current;
      if (current != null) {
        unawaited(_end(current));
      }
      _state.value = const RealtimeStreamState(RealtimePhase.held);
    }
    return _settled();
  }

  @override
  void letGo(RealtimeHold why) {
    if (!_holds.remove(why) || _holds.isNotEmpty || _stopped) {
      return;
    }
    _reopenings = 0;
    _gate?.complete();
    _gate = null;
    // Last: a listener may hold the stream again, with another gate
    _state.value = _reload
        ? RealtimeStreamState(RealtimePhase.reload, position: _positionOf(_latest))
        : const RealtimeStreamState(RealtimePhase.idle);
  }

  /// Ends the stream for good: the session on the server, one being opened included, then nothing more is served
  @override
  Future<void> stop() {
    if (!_stopped) {
      _stopped = true;
      _epoch++;
      _stopRequest();
      final current = _current;
      if (current != null) {
        unawaited(_end(current));
      }
      for (final job in _jobs.values) {
        job.fail(const RealtimeStreamException(RealtimeFailure.stopped, 'the stream is closed'));
      }
      _jobs.clear();
      _segments.clear();
      _gate?.complete();
      _gate = null;
      _sessions.release(this);
      _state.value = const RealtimeStreamState(RealtimePhase.stopped);
    }
    return _settled();
  }

  /// Once the server answered about every session to end
  Future<void> _settled() async {
    while (_pending.isNotEmpty) {
      await Future.wait(_pending.toList());
    }
  }

  void _track(Future<void> work) {
    late final Future<void> tracked;
    tracked = work.then<void>((_) {}, onError: (Object _) {}).whenComplete(() => _pending.remove(tracked));
    _pending.add(tracked);
  }

  /// A file of the bridge: the playlist, the init file, a segment. A request the player gave up ([abort]) is finished
  /// all the same, for the player asks again (Media3 gives up after 8 s, a server may take 15): only a request for
  /// another place of the video stops it.
  @override
  Future<GeneratedFile?> fetch(String name, {Future<void>? abort}) async {
    if (_stopped) {
      return null;
    }
    try {
      if (name == playlistName) {
        return _generated(utf8.encode(await _playlist(abort)), 'application/vnd.apple.mpegurl');
      }
      if (name == initName) {
        return _generated(await _initFile(abort), 'video/mp4');
      }
      final number = _segmentName.firstMatch(name)?.group(1);
      final index = number == null ? null : int.parse(number);
      if (index == null || index >= (_media?.durations.length ?? 0)) {
        return null;
      }
      return _generated(await _segment(index, leave: abort), 'video/mp4');
    } on _Left {
      return null;
    } on RealtimeStreamException catch (error) {
      if (error.failure == RealtimeFailure.stopped) {
        return null;
      }
      rethrow;
    }
  }

  /// The player's own cache must not keep them either
  static GeneratedFile _generated(Uint8List bytes, String type) =>
      GeneratedFile(bytes, type, headers: const {'cache-control': 'no-store'});

  Future<String> _playlist(Future<void>? abort) async {
    if (_reload) {
      _adopt();
    }
    final media = _media ?? (await _wanted(abort)).media;
    return media.write(init: initName, segment: segmentName);
  }

  Future<Uint8List> _initFile(Future<void>? abort) async {
    final known = _init;
    if (known != null && !_reload) {
      return known;
    }
    final media = _media ?? (await _wanted(abort)).media;
    // It comes with the first segment of a session: the one the player is at, or where the stream was opened
    await _segment(_latest ?? media.indexAt(_startAt), leave: abort);
    return _init!;
  }

  /// The player loads the playlist of the last session: what it had from the one before is over
  void _adopt() {
    _reload = false;
    _media = _current?.media;
    _init = _current?.init;
    if (_init == null) {
      // That session is over too: the next one tells everything again
      _media = null;
      _segments.clear();
    }
  }

  // The segments, one at a time

  Future<Uint8List> _segment(int index, {Future<void>? leave}) async {
    _latest = index;
    final running = _running;
    if (running != null && running.index != index) {
      if (running.waiters == 0 || (running.index - index).abs() > _near) {
        // The player is elsewhere: what was asked for the place it left stops, and the new place goes first
        _stopRequest();
      }
    }
    if (_reload) {
      throw const RealtimeStreamException(RealtimeFailure.changed, 'the playlist must be loaded again');
    }
    final held = _segments.remove(index);
    if (held != null) {
      // The last one used
      _segments[index] = held;
      return held;
    }
    final job = _jobs.putIfAbsent(index, () => _Job(index));
    job.waiters++;
    unawaited(_work());
    final gone = Completer<Uint8List>();
    unawaited(
      leave?.whenComplete(() {
        if (!gone.isCompleted) {
          gone.completeError(const _Left());
        }
      }),
    );
    try {
      return await Future.any([job.done.future, gone.future]);
    } finally {
      gone.future.ignore();
      job.waiters--;
      if (job.waiters == 0 && identical(_jobs[index], job)) {
        if (!identical(_running, job)) {
          _jobs.remove(index);
        } else if (_latest != index) {
          _stopRequest();
        }
      }
    }
  }

  /// The next segment to ask: where the player is, the earliest first, as the server converts forwards
  _Job _next() {
    final latest = _latest;
    _Job? best;
    for (final job in _jobs.values) {
      if (latest != null && (job.index - latest).abs() > _near) {
        continue;
      }
      if (best == null || job.index < best.index) {
        best = job;
      }
    }
    return best ?? _jobs.values.last;
  }

  Future<void> _work() async {
    if (_working) {
      return;
    }
    _working = true;
    try {
      while (_jobs.isNotEmpty && !_stopped) {
        final gate = _gate;
        if (gate != null) {
          // Held: a player may leave meanwhile, and then nothing is opened for it
          await gate.future;
          continue;
        }
        final session = _current;
        if (session == null) {
          try {
            await _session();
          } catch (error) {
            _failAll(_failureOf(error));
          }
          // What is asked first is chosen once the session is there: the player may have moved meanwhile
          continue;
        }
        final job = _running = _next();
        Uint8List? bytes;
        try {
          bytes = await _convert(session, job);
        } catch (error) {
          final failure = _failureOf(error);
          _failed(failure, job.index);
          if (failure.failure == RealtimeFailure.changed) {
            // The others were asked for the playlist that is over
            _failAll(failure);
          } else {
            _jobs.remove(job.index);
            job.fail(failure);
          }
          continue;
        } finally {
          _running = null;
        }
        if (bytes != null) {
          _jobs.remove(job.index);
          job.finish(bytes);
        } else if (job.waiters == 0) {
          _jobs.remove(job.index);
        }
      }
    } finally {
      _working = false;
    }
  }

  static RealtimeStreamException _failureOf(Object error) => error is RealtimeStreamException
      ? error
      : RealtimeStreamException(RealtimeFailure.unreachable, 'a request failed: ${error.runtimeType}');

  void _failAll(RealtimeStreamException failure) {
    final jobs = _jobs.values.toList();
    _jobs.clear();
    for (final job in jobs) {
      job.fail(failure);
    }
  }

  void _failed(RealtimeStreamException error, int? index) {
    if (_stopped || _holds.isNotEmpty || identical(error, _told)) {
      return;
    }
    _told = error;
    _log.info('The stream of $_assetId: ${error.message} (${error.failure.name})');
    _state.value = error.failure == RealtimeFailure.changed
        ? RealtimeStreamState(RealtimePhase.reload, position: _positionOf(index))
        : RealtimeStreamState(RealtimePhase.failed, failure: error.failure, position: _positionOf(index));
  }

  Duration? _positionOf(int? index) => index == null ? null : _media?.startOf(index);

  void _stopRequest() {
    final cancel = _cancel;
    if (cancel != null && !cancel.isCompleted) {
      cancel.complete();
    }
  }

  /// The segment of [job] from [session]; null when there is something else to do first: the player went elsewhere,
  /// or the session is over
  Future<Uint8List?> _convert(_Session session, _Job job) async {
    final asked = _clock();
    final cancel = _cancel = Completer<void>();
    try {
      for (var attempt = 1; ; attempt++) {
        final sent = _clock();
        final answer = await _segmentOf(session, job.index, asked: asked, abort: cancel.future);
        if (!identical(session, _current)) {
          return null;
        }
        if (answer.status == 200) {
          return _received(session, job.index, answer.body);
        }
        if (answer.status != 404) {
          throw _refusal(answer);
        }
        // Too slow, or gone: the playlist of the session tells
        final check = await _ask(session.playlistPath, limit: timings.playlist, abort: cancel.future);
        if (check.status == 404) {
          _lost(session);
          return null;
        }
        if (check.status != 200) {
          throw _refusal(check);
        }
        if (attempt == _maxTries) {
          throw RealtimeStreamException(
            RealtimeFailure.tooSlow,
            'the server did not convert segment ${job.index} in ${_clock().difference(asked).inSeconds} s',
          );
        }
        _log.fine('The server has not converted segment ${job.index} yet, attempt $attempt');
        final early = timings.again - _clock().difference(sent);
        if (early > Duration.zero) {
          await Future.any([Future<void>.delayed(early), cancel.future]);
        }
      }
    } on _Left {
      // Closed, held, or the player went elsewhere
      return null;
    } finally {
      _cancel = null;
    }
  }

  /// The segment [index] of [session], once its init file is there too: an answer other than 200 is about either
  Future<_Answer> _segmentOf(
    _Session session,
    int index, {
    required DateTime asked,
    required Future<void> abort,
  }) async {
    final answer = await _ask(
      session.path('seg_$index.m4s'),
      limit: timings.segment,
      abort: abort,
      measured: () => meter._serverWait = _clock().difference(asked),
    );
    if (answer.status != 200 || session.init != null) {
      return answer;
    }
    final init = await _ask(
      session.path(initName),
      headers: {segmentHeader: '$index'},
      limit: timings.segment,
      abort: abort,
    );
    if (init.status != 200) {
      return init;
    }
    session.init = init.body;
    return answer;
  }

  /// The server ended [session] by itself. It is ended all the same, for a server that only forgot a part of it.
  void _lost(_Session session) {
    unawaited(_end(session));
    if (++_reopenings > _maxReopenings) {
      throw const RealtimeStreamException(RealtimeFailure.sessionLost, 'the server ended each session');
    }
    _log.info('The server ended the session of $_assetId, another one is opened');
  }

  Uint8List _received(_Session session, int index, Uint8List bytes) {
    _reopenings = 0;
    if (!session.checked) {
      session.checked = true;
      final known = _init;
      if (known != null && (!listEquals(known, session.init) || !_media!.sameSegments(session.media))) {
        _reload = true;
        _segments.clear();
      }
    }
    _keep(index, bytes);
    if (_reload) {
      throw const RealtimeStreamException(RealtimeFailure.changed, 'the server converts with other settings');
    }
    _init = session.init;
    if (_holds.isEmpty) {
      _state.value = const RealtimeStreamState(RealtimePhase.ready);
    }
    return bytes;
  }

  void _keep(int index, Uint8List bytes) {
    _makeRoom(bytes.length);
    _segments[index] = bytes;
  }

  /// Forgets the segments used the longest ago, so that [needed] more bytes stay within [maxMemory]
  void _makeRoom(int needed) {
    var held = heldBytes;
    while (held + needed > maxMemory && _segments.isNotEmpty) {
      held -= _segments.remove(_segments.keys.first)!.length;
    }
  }

  // The session

  /// The session of the moment for one who waits for it until [leave], held or not
  Future<_Session> _wanted(Future<void>? leave) async {
    var left = false;
    unawaited(leave?.whenComplete(() => left = true));
    while (true) {
      final gate = _gate;
      if (gate != null) {
        await Future.any([gate.future, ?leave]);
      }
      if (_stopped) {
        throw const RealtimeStreamException(RealtimeFailure.stopped, 'the stream is closed');
      }
      if (left) {
        throw const _Left();
      }
      if (_gate == null) {
        final session = await _session();
        if (session != null) {
          return session;
        }
      }
    }
  }

  /// The session of the moment, opened when there is none: one opening for all who wait. Null when it was no longer
  /// wanted once there, or gone already: whoever still waits asks again.
  Future<_Session?> _session() {
    final current = _current;
    if (current != null) {
      return Future.value(current);
    }
    return _opening ??= _openSession().whenComplete(() => _opening = null);
  }

  Future<_Session?> _openSession() async {
    try {
      if (_reopenings > _maxReopenings) {
        throw const RealtimeStreamException(RealtimeFailure.sessionLost, 'the server ended each session');
      }
      final epoch = _epoch;
      _state.value = const RealtimeStreamState(RealtimePhase.opening);
      if (epoch != _epoch) {
        // A listener of the state closed or left the stream
        return null;
      }
      await _sessions.take(this, after: _settled());
      if (epoch != _epoch) {
        return null;
      }
      final making = _newSession(epoch);
      _track(making);
      return _current = await making;
    } on RealtimeStreamException catch (error) {
      _failed(error, _latest);
      rethrow;
    }
  }

  /// A new session with the playlist of its size; null when it is no longer wanted, or gone already
  Future<_Session?> _newSession(int epoch) async {
    final master = await _newMaster(epoch);
    if (master == null) {
      return null;
    }
    // The same size as before, which the player has
    final known = _variant;
    final variant = (known == null ? null : master.variantOf(known.index)) ?? _chosen(master);
    final session = _Session(master.sessionId, variant?.index ?? 0);
    if (epoch != _epoch) {
      unawaited(_end(session));
      return null;
    }
    var kept = false;
    try {
      if (variant == null) {
        throw const RealtimeStreamException(RealtimeFailure.noVariant, 'no size of the server suits');
      }
      final answer = await _ask(session.playlistPath, limit: timings.playlist);
      if (epoch != _epoch) {
        return null;
      }
      if (answer.status == 404) {
        _lost(session);
        return null;
      }
      if (answer.status != 200) {
        throw _refusal(answer);
      }
      session.media = HlsMedia.parse(_text(answer.body));
      _variant = variant;
      _media ??= session.media;
      _log.info('The server converts $_assetId: size ${variant.index}, ${session.media.durations.length} segments');
      kept = true;
      return session;
    } on HlsFormatException catch (error) {
      throw RealtimeStreamException(RealtimeFailure.malformed, 'the playlist of a size, $error');
    } finally {
      if (!kept) {
        unawaited(_end(session));
      }
    }
  }

  /// A rule that fails finds no size, so that the session made is ended as for any other answer
  HlsVariant? _chosen(HlsMaster master) {
    try {
      return _choose(master);
    } catch (error, stack) {
      _log.severe('The size of the stream could not be chosen', error, stack);
      return null;
    }
  }

  /// The main playlist, which makes a session. The request is never cut: the session would be made all the same, and
  /// nobody could end it. An answer that comes once the session is no longer wanted ends it.
  Future<HlsMaster?> _newMaster(int epoch) {
    var late = false;
    Future<HlsMaster?> read() async {
      final answer = await _ask('main.m3u8', limit: timings.lateMain);
      if (answer.status != 200) {
        throw _refusal(answer, opening: true);
      }
      final text = _text(answer.body);
      final HlsMaster master;
      try {
        master = HlsMaster.parse(text);
      } on HlsFormatException catch (error) {
        final session = HlsMaster.sessionIn(text);
        if (session != null) {
          await _delete(session);
        }
        throw RealtimeStreamException(RealtimeFailure.malformed, 'the main playlist, $error');
      }
      if (late || epoch != _epoch) {
        await _delete(master.sessionId);
        return null;
      }
      return master;
    }

    final reading = read();
    _track(reading);
    return reading.timeout(
      timings.main,
      onTimeout: () {
        late = true;
        throw const RealtimeStreamException(RealtimeFailure.unreachable, 'the server did not make a session');
      },
    );
  }

  /// Ends [session] on the server, once
  Future<void> _end(_Session session) {
    if (identical(_current, session)) {
      _current = null;
    }
    return session.ending ??= _delete(session.id);
  }

  Future<void> _delete(String sessionId) {
    Future<void> send() async {
      for (var attempt = 1; attempt <= 2; attempt++) {
        try {
          final answer = await _ask(sessionId, method: 'DELETE', limit: timings.playlist);
          if (answer.status >= 500) {
            // A proxy, or a server that could not: the session may still be there
            throw _refusal(answer);
          }
          _log.fine('The session of $_assetId is ended: HTTP ${answer.status}');
          return;
        } on RealtimeStreamException catch (error) {
          _log.info('The session of $_assetId was not ended: ${error.message}');
          if (attempt == 1) {
            await Future<void>.delayed(timings.again);
          }
        }
      }
    }

    final sent = send();
    _track(sent);
    return sent;
  }

  // The requests

  RealtimeStreamException _refusal(_Answer answer, {bool opening = false}) {
    final text = utf8.decode(answer.body.take(4096).toList(), allowMalformed: true);
    final failure = switch (answer.status) {
      400 when opening && text.contains('is not enabled') => RealtimeFailure.off,
      404 when opening && text.contains('Cannot GET') => RealtimeFailure.off,
      404 when opening && text.contains('No supported variants') => RealtimeFailure.noVariant,
      404 when opening => RealtimeFailure.notReady,
      400 || 401 || 403 => RealtimeFailure.refused,
      _ => RealtimeFailure.unreachable,
    };
    return RealtimeStreamException(failure, 'the server answered HTTP ${answer.status}');
  }

  static String _text(Uint8List body) => utf8.decode(body, allowMalformed: true);

  /// The address of [path] under the stream of the video, from the server as it was typed: capitals in its name, its
  /// usual port and a user name in it are the business of the HTTP client, as for the other media of the app
  Uri _uriOf(String base, String path) {
    final api = base.replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.parse('$api/assets/$_assetId/video/stream/$path');
    final secure = _upgraded[base];
    return secure == null ? uri : uri.replace(scheme: 'https', port: secure.port);
  }

  /// Whether [to], where the server sends a request of [from], is the same server over https
  static bool _isHttpsUpgrade(Uri from, Uri to) =>
      from.isScheme('http') && to.isScheme('https') && to.host == from.host && to.path == from.path;

  /// Whether [to] is the same path of another server, and not a secure address left for a plain one
  static bool _isSamePlace(Uri from, Uri to) =>
      (to.isScheme('https') || (to.isScheme('http') && from.isScheme('http'))) && to.path == from.path;

  /// Asks [path] to the server and reads the answer whole. Throws [_Left] when [abort] completes first, and a
  /// [RealtimeStreamException] when the server does not answer.
  Future<_Answer> _ask(
    String path, {
    String method = 'GET',
    Map<String, String> headers = const {},
    required Duration limit,
    Future<void>? abort,
    void Function()? measured,
  }) async {
    final base = _endpoint();
    if (base == null || base.isEmpty) {
      throw const RealtimeStreamException(RealtimeFailure.refused, 'no server is set');
    }
    var left = false;
    final trigger = Completer<void>();
    void stop() {
      if (!trigger.isCompleted) {
        trigger.complete();
      }
    }

    unawaited(
      abort?.whenComplete(() {
        left = true;
        stop();
      }),
    );
    final timer = Timer(limit, stop);
    var reading = false;
    var failed = true;
    try {
      // A redirection is followed here: the DELETE must reach the server too, and an HTTP client follows none
      var follow = false;
      Uri? elsewhere;
      var sendings = 0;
      while (true) {
        final uri = elsewhere ?? _uriOf(base, path);
        final request = http.AbortableRequest(method, uri, abortTrigger: trigger.future)
          ..followRedirects = follow
          ..headers.addAll(headers)
          ..headers['cache-control'] = 'no-store';
        final response = await _client().send(request);
        final location = response.headers['location'];
        if (!follow && const [301, 302, 303, 307, 308].contains(response.statusCode) && location != null) {
          await response.stream.drain<void>();
          final target = uri.resolve(location);
          if (elsewhere == null && _isHttpsUpgrade(uri, target)) {
            _upgraded[base] = target;
          } else if (method == 'GET') {
            // Anywhere else, the client does what it does for the other media of the app
            follow = true;
          } else if (++sendings <= _maxSendings && _isSamePlace(uri, target)) {
            // The client followed the GET that made the session, so the DELETE goes there too
            elsewhere = target;
          } else {
            throw const RealtimeStreamException(RealtimeFailure.unreachable, 'the server sends elsewhere');
          }
          continue;
        }
        if (response case http.BaseResponseWithUrl(:final url) when _isHttpsUpgrade(uri, url)) {
          // A client that followed it by itself
          _upgraded[base] = url;
        }
        timer.cancel();
        final measure = measured != null && response.statusCode == 200;
        if (measure) {
          measured();
          meter.link.start();
          reading = true;
        }
        final body = BytesBuilder(copy: false);
        await for (final chunk in response.stream.timeout(timings.silence)) {
          body.add(chunk);
          // Twice: the pieces, then the whole made of them
          if (body.length * 2 > maxMemory) {
            throw const RealtimeStreamException(RealtimeFailure.malformed, 'an answer too large');
          }
          _makeRoom(body.length * 2);
          if (measure) {
            meter.link.add(chunk.length);
          }
        }
        failed = false;
        return _Answer(response.statusCode, body.takeBytes());
      }
    } on RealtimeStreamException {
      rethrow;
    } on Exception catch (error) {
      if (left) {
        throw const _Left();
      }
      // The words of the HTTP clients quote the address, which may hold a user name and a password
      throw RealtimeStreamException(
        RealtimeFailure.unreachable,
        trigger.isCompleted
            ? 'the server did not answer in time'
            : 'the server cannot be reached: ${error.runtimeType}',
      );
    } finally {
      timer.cancel();
      if (reading) {
        meter.link.end(failed: failed && !left);
      }
      if (failed) {
        // A body given up half way
        stop();
      }
    }
  }
}

/// The player that asked went away, or the request is no longer wanted
class _Left implements Exception {
  const _Left();
}

class _Answer {
  const _Answer(this.status, this.body);

  final int status;
  final Uint8List body;
}

/// A session of the server, for one size
class _Session {
  _Session(this.id, this.variant);

  final String id;
  final int variant;
  late final HlsMedia media;
  Uint8List? init;

  /// Whether its init file and its playlist were compared with those the player has
  bool checked = false;

  /// The DELETE, once it was sent
  Future<void>? ending;

  String path(String name) => '$id/$variant/$name';
  String get playlistPath => path('playlist.m3u8');
}

/// A segment asked by a player
class _Job {
  _Job(this.index) {
    // Nobody may be left to hear of it
    done.future.ignore();
  }

  final int index;
  final done = Completer<Uint8List>();
  int waiters = 0;

  // Either may come second: a listener of the state can close the stream while a segment is handed over

  void finish(Uint8List bytes) {
    if (!done.isCompleted) {
      done.complete(bytes);
    }
  }

  void fail(Object error) {
    if (!done.isCompleted) {
      done.completeError(error);
    }
  }
}
