// The one stream an Immich server converts for this app at a time. Each open stream keeps an ffmpeg busy on the
// server and its segments on the server's disk until the app ends it (or five minutes without a request), so a second
// one never starts before the first was ended: the stream that opens takes the place ([RealtimeSessions.take]), the
// one that had it ends its session and stays silent until its viewer asks for it again. The app in the background
// ends the session too; the same stream goes on when the app comes back. Pure Dart.

import 'dart:async';

/// Why a stream holds its requests, without a session on the server
enum RealtimeHold {
  /// Its viewer said so: the page was swiped away, another player opened over it, the video is cast
  viewer,

  /// Another stream of the app opened
  otherStream,

  /// The app went to the background
  background,
}

/// A stream that may have a session on the server
abstract interface class RealtimeSessionHolder {
  /// Ends the session, one being opened included, and keeps the requests of the player waiting until [letGo];
  /// completes once the server was told
  Future<void> hold(RealtimeHold why);

  /// The reason [why] is over: once none is left, the next request opens a session again. Opens nothing itself.
  void letGo(RealtimeHold why);
}

class RealtimeSessions {
  RealtimeSessions({this.patience = const Duration(seconds: 2)});

  /// How long a stream that opens waits for the end of the one before it: a server that does not answer does not
  /// keep the next video waiting
  final Duration patience;

  RealtimeSessionHolder? _holder;
  Future<void> _ending = Future.value();

  /// The app is in the background: a stream that opens now is held until the app is back
  bool _paused = false;

  /// The stream whose session is open or being opened, null when there is none
  RealtimeSessionHolder? get holder => _holder;

  /// [stream] is about to open a session: the one of another stream ends first, and what [stream] had itself on the
  /// server, over once [after] completes. In the background the stream takes the place and is held at once.
  Future<void> take(RealtimeSessionHolder stream, {Future<void>? after}) async {
    final previous = _holder;
    if (!identical(previous, stream)) {
      _holder = stream;
      if (previous != null) {
        _endFirst(previous.hold(RealtimeHold.otherStream));
        if (_paused) {
          // Only the stream that has the place hears that the app is back. This one waits for its viewer alone.
          previous.letGo(RealtimeHold.background);
        }
      }
    }
    if (_paused) {
      unawaited(stream.hold(RealtimeHold.background));
    }
    await Future.wait([_ending, ?after]).timeout(patience, onTimeout: () => const []);
  }

  void _endFirst(Future<void> end) {
    final before = _ending;
    _ending = Future.wait([before, end]).then<void>((_) {}, onError: (Object _) {});
  }

  /// [stream] is closed for good
  void release(RealtimeSessionHolder stream) {
    if (identical(_holder, stream)) {
      _holder = null;
    }
  }

  /// Ends the session, if any: before a sign out, while the server still knows the user
  Future<void> end() => _holder?.hold(RealtimeHold.viewer) ?? Future.value();

  /// The app left the screen. Only a phone, a tablet, a TV or a headset says so: a computer never pauses its apps.
  Future<void> appPaused() {
    _paused = true;
    return _holder?.hold(RealtimeHold.background) ?? Future.value();
  }

  /// The app is back. A stream another one replaced meanwhile stays silent: that reason is its own.
  void appResumed() {
    _paused = false;
    _holder?.letGo(RealtimeHold.background);
  }
}
