// An Immich server that converts a video while it plays, as the real ones behave (read in hls.service.ts,
// transcoding.service.ts and utils/file.ts at 3.0.0, 3.4.3 and 4.0.1, and measured on running 3.4.3 and 4.0.1):
// - relative addresses in the playlists, 401 without the session of the user, 400 when the function is off;
// - the main playlist makes a session; a DELETE ends it, and everything of it is then 404;
// - one ffmpeg per session, which converts from the segment asked onwards, and starts again when the segment asked is
//   before its start or more than one after the one it works on;
// - a segment not ready is waited for [segmentWait] (15 s on a real server), then the answer is 404;
// - the playlist of a session answers as long as the session lives, and starts nothing without a position.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class FakeSession {
  FakeSession(this.id, this.init);

  final String id;
  final String init;
  bool alive = true;

  /// The segment each start of ffmpeg began with
  final starts = <int>[];
  final ready = <int>{};
  final waiting = <int, List<Completer<bool>>>{};
  int? start;
  int? lastRequested;
  int? working;
  Timer? timer;
}

class FakeImmichRealtime {
  FakeImmichRealtime._(this._server, this._secure);

  final HttpServer _server;
  final HttpServer? _secure;

  static const assetId = '5f1c2d3e-0a1b-4c2d-8e3f-112233445566';
  static const token = 'TOKEN';

  /// A plain server, or with [secure] one that sends every request to https on another port, as a reverse proxy does
  static Future<FakeImmichRealtime> start({SecurityContext? secure}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final tls = secure == null ? null : await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, secure);
    final fake = FakeImmichRealtime._(server, tls);
    if (tls == null) {
      server.listen((request) => unawaited(fake._serve(request)));
    } else {
      server.listen((request) => unawaited(fake._redirect(request, tls.port)));
      tls.listen((request) => unawaited(fake._serve(request)));
    }
    return fake;
  }

  int get port => _server.port;

  /// The address as the user typed it, with a capital letter
  String get endpoint => 'http://LocalHost:$port/api';

  bool enabled = true;
  (String, String)? requiredHeader;
  Duration mainDelay = Duration.zero;

  /// How long a session still lives once its DELETE arrived
  Duration deleteDelay = Duration.zero;
  Duration segmentWait = const Duration(milliseconds: 400);

  /// How long ffmpeg takes for one segment, null when it never finishes one
  Duration? conversion = const Duration(milliseconds: 5);
  int segments = 1800;
  double segmentSeconds = 2;
  int segmentBytes = 1000;

  /// How long the link takes to bring the second half of a segment
  Duration linkDelay = Duration.zero;

  /// What the next sessions write in their init file
  String init = 'INIT';
  List<int> variants = const [1, 2, 4, 5, 7, 8];
  String? mainBody;
  String? mediaBody;

  /// Answers this status to the next requests whose path ends so, once each
  final Map<String, int> failures = {};

  /// Every request with the session of the user: "GET seg_5.m4s", "GET main.m3u8", "DELETE"
  final asked = <String>[];
  final headers = <Map<String, String>>[];
  final sessions = <FakeSession>[];

  /// The sessions ended by a DELETE, in order
  final deleted = <String>[];
  int mostAlive = 0;
  int refused = 0;
  int redirected = 0;

  Iterable<FakeSession> get alive => sessions.where((session) => session.alive);
  int get starts => sessions.fold(0, (sum, session) => sum + session.starts.length);

  /// What the server does after five minutes without a request, or an administrator by hand
  void forget(FakeSession session) {
    session.alive = false;
    session.timer?.cancel();
    for (final waiting in session.waiting.values.expand((waiting) => waiting)) {
      waiting.complete(false);
    }
    session.waiting.clear();
  }

  static Uint8List segmentOf(FakeSession session, int index, int size) {
    final bytes = Uint8List(size);
    final name = utf8.encode('seg $index ');
    bytes.setRange(0, min(size, name.length), name);
    return bytes;
  }

  Future<void> close() async {
    for (final session in alive.toList()) {
      forget(session);
    }
    await _server.close(force: true);
    await _secure?.close(force: true);
  }

  Future<void> _redirect(HttpRequest request, int port) async {
    redirected++;
    await request.drain<void>();
    request.response
      ..statusCode = HttpStatus.movedPermanently
      ..headers.set('location', 'https://localhost:$port${request.uri}');
    await request.response.close();
  }

  Future<void> _serve(HttpRequest request) async {
    try {
      await _answer(request);
    } on IOException {
      // The client went away
    }
  }

  Future<void> _send(HttpRequest request, int status, List<int> body, [String type = 'application/json']) async {
    request.response
      ..statusCode = status
      ..headers.set('content-type', type)
      ..contentLength = body.length
      ..add(body);
    await request.response.close();
  }

  Future<void> _error(HttpRequest request, int status, String message) =>
      _send(request, status, utf8.encode(jsonEncode({'message': message, 'statusCode': status})));

  Future<void> _answer(HttpRequest request) async {
    await request.drain<void>();
    final gate = requiredHeader;
    if (gate != null && request.headers.value(gate.$1) != gate.$2) {
      refused++;
      return _send(request, 403, utf8.encode('<html>forbidden</html>'), 'text/html');
    }
    if (!(request.headers.value('cookie') ?? '').contains('immich_access_token=$token')) {
      refused++;
      return _error(request, 401, 'Authentication required');
    }
    final path = request.uri.pathSegments;
    const root = ['api', 'assets', assetId, 'video', 'stream'];
    if (path.length < 6 || path.take(5).join('/') != root.join('/') || request.uri.hasQuery) {
      return _error(request, 404, 'Cannot ${request.method} ${request.uri.path}');
    }
    final name = path.last;
    asked.add(request.method == 'DELETE' ? 'DELETE' : 'GET $name');
    headers.add({
      for (final header in ['cache-control', 'x-immich-hls-msn', 'x-immich-hls-position'])
        header: ?request.headers.value(header),
    });
    final failure = failures.remove(name);
    if (failure != null) {
      return _error(request, failure, 'asked by the test');
    }
    if (name == 'main.m3u8') {
      return _main(request);
    }
    final session = sessions.where((session) => session.id == path[5]).firstOrNull;
    if (request.method == 'DELETE') {
      await Future<void>.delayed(deleteDelay);
      deleted.add(path[5]);
      if (session != null && session.alive) {
        forget(session);
      }
      request.response.statusCode = HttpStatus.noContent;
      return request.response.close();
    }
    if (session == null || !session.alive) {
      return _error(request, 404, 'Not Found');
    }
    if (name == 'playlist.m3u8') {
      return _send(request, 200, utf8.encode(mediaBody ?? _media()), 'application/vnd.apple.mpegurl');
    }
    final int index;
    if (name == 'init.mp4') {
      index = int.tryParse(request.headers.value('x-immich-hls-msn') ?? '') ?? (session.lastRequested ?? -1) + 1;
    } else {
      index = session.lastRequested = int.parse(RegExp(r'^seg_(\d+)\.m4s$').firstMatch(name)!.group(1)!);
    }
    final there = name == 'init.mp4' ? session.ready.isNotEmpty : session.ready.contains(index);
    if (!there && !await _convert(session, index)) {
      return _error(request, 404, 'Not Found');
    }
    final body = name == 'init.mp4' ? utf8.encode(session.init) : segmentOf(session, index, segmentBytes);
    request.response.headers.set('cache-control', 'private, max-age=86400, no-transform');
    if (linkDelay > Duration.zero && name != 'init.mp4') {
      request.response
        ..contentLength = body.length
        ..add(body.sublist(0, body.length ~/ 2));
      await request.response.flush();
      await Future<void>.delayed(linkDelay);
      request.response.add(body.sublist(body.length ~/ 2));
      return request.response.close();
    }
    return _send(request, 200, body, 'video/mp4');
  }

  Future<void> _main(HttpRequest request) async {
    if (!enabled) {
      return _error(request, 400, 'Real-time transcoding is not enabled');
    }
    final id = '00000000-0000-4000-8000-${'${sessions.length + 1}'.padLeft(12, '0')}';
    final session = FakeSession(id, init);
    // Made before the answer goes out, as on the server
    sessions.add(session);
    mostAlive = max(mostAlive, alive.length);
    await Future<void>.delayed(mainDelay);
    return _send(
      request,
      200,
      utf8.encode(mainBody?.replaceAll('SESSION', id) ?? _mainPlaylist(id)),
      'application/vnd.apple.mpegurl',
    );
  }

  static const _sizes = {
    1: (1620000, '480x852', 'hvc1.1.6.L90.B0'),
    2: (3375000, '480x852', 'avc1.64001f'),
    4: (3375000, '720x1280', 'hvc1.1.6.L93.B0'),
    5: (6750000, '720x1280', 'avc1.64001f'),
    7: (6075000, '1080x1920', 'hvc1.1.6.L120.B0'),
    8: (10800000, '1080x1920', 'avc1.640028'),
  };

  static String _sizeLine((int, String, String) size) =>
      '#EXT-X-STREAM-INF:BANDWIDTH=${size.$1},RESOLUTION=${size.$2},CODECS="${size.$3},mp4a.40.2",VIDEO-RANGE=SDR,'
      'FRAME-RATE=30.000';

  String _mainPlaylist(String id) => [
    '#EXTM3U',
    '#EXT-X-VERSION:7',
    '#EXT-X-INDEPENDENT-SEGMENTS',
    for (final index in variants) ...[_sizeLine(_sizes[index]!), '$id/$index/playlist.m3u8'],
    '',
  ].join('\n');

  String _media() => [
    '#EXTM3U',
    '#EXT-X-VERSION:7',
    '#EXT-X-INDEPENDENT-SEGMENTS',
    '#EXT-X-TARGETDURATION:2',
    '#EXT-X-MEDIA-SEQUENCE:0',
    '#EXT-X-PLAYLIST-TYPE:VOD',
    '#EXT-X-MAP:URI="init.mp4"',
    for (var index = 0; index < segments; index++) ...[
      '#EXTINF:${segmentSeconds.toStringAsFixed(6)},',
      'seg_$index.m4s',
    ],
    '#EXT-X-ENDLIST',
    '',
  ].join('\n');

  /// Whether the segment [index] came within [segmentWait]
  Future<bool> _convert(FakeSession session, int index) {
    final start = session.start;
    final working = session.working;
    if (start == null || index < start || working == null || index > working + 1) {
      // ffmpeg starts, or starts again from there
      session
        ..timer?.cancel()
        ..starts.add(index)
        ..start = index
        ..working = index;
      _nextSegment(session);
    }
    final waiting = Completer<bool>();
    session.waiting.putIfAbsent(index, () => []).add(waiting);
    final timer = Timer(segmentWait, () {
      if (!waiting.isCompleted) {
        session.waiting[index]?.remove(waiting);
        waiting.complete(false);
      }
    });
    return waiting.future.whenComplete(timer.cancel);
  }

  void _nextSegment(FakeSession session) {
    final conversion = this.conversion;
    if (conversion == null) {
      return;
    }
    session.timer = Timer(conversion, () {
      final index = session.working!;
      session.ready.add(index);
      for (final waiting in session.waiting.remove(index) ?? const <Completer<bool>>[]) {
        waiting.complete(true);
      }
      session.working = index + 1;
      if (index + 1 < segments && index - session.start! < 40) {
        _nextSegment(session);
      }
    });
  }

  /// ffmpeg works again after [conversion] was null
  void wake() {
    for (final session in alive) {
      if (session.working != null) {
        _nextSegment(session);
      }
    }
  }
}

/// The HTTP client of the app as the stream sees it: it adds the cookie of the session and the custom headers of the
/// settings to every request, and nothing of them is in an address
class AppClient extends http.BaseClient {
  AppClient(this._inner, {this.token = FakeImmichRealtime.token, this.custom = const {}});

  final http.Client _inner;
  final String? token;
  final Map<String, String> custom;
  final urls = <Uri>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    urls.add(request.url);
    request.headers.addAll(custom);
    if (token != null) {
      request.headers['cookie'] = 'immich_access_token=$token';
    }
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
