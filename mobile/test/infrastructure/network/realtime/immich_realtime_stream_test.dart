// The stream an Immich server converts while the video plays, against a server that behaves as the real ones
// (fake_immich_realtime.dart) over real connections: one session and one ffmpeg per opening, a 404 settled by the
// playlist of the session, the DELETE always sent, and nothing of the server in what the player sees.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:immich_mobile/domain/services/media_bridge.service.dart';
import 'package:immich_mobile/domain/services/network_file_system.dart';
import 'package:immich_mobile/domain/services/realtime/hls_master.dart';
import 'package:immich_mobile/domain/services/realtime/realtime_sessions.dart';
import 'package:immich_mobile/infrastructure/network/immich_realtime_stream.dart';

import 'fake_immich_realtime.dart';

const _quick = RealtimeTimings(
  main: Duration(seconds: 3),
  lateMain: Duration(seconds: 5),
  playlist: Duration(seconds: 2),
  segment: Duration(seconds: 2),
  silence: Duration(seconds: 2),
  again: Duration(milliseconds: 20),
);

Matcher _fails(RealtimeFailure failure) =>
    throwsA(isA<RealtimeStreamException>().having((error) => error.failure, 'failure', failure));

/// 720p in H.264, as the tests need one size
HlsVariant? _size5(HlsMaster master) => master.variantOf(5);

void main() {
  late FakeImmichRealtime server;
  late AppClient client;
  late RealtimeSessions sessions;
  final streams = <ImmichRealtimeStream>[];

  ImmichRealtimeStream makeStream({
    RealtimeTimings timings = _quick,
    int maxMemory = ImmichRealtimeStream.defaultMaxMemory,
    RealtimeVariantChoice choose = _size5,
    String? endpoint,
  }) {
    final stream = ImmichRealtimeStream(
      assetId: FakeImmichRealtime.assetId,
      endpoint: () => endpoint ?? server.endpoint,
      client: () => client,
      sessions: sessions,
      choose: choose,
      timings: timings,
      maxMemory: maxMemory,
    );
    streams.add(stream);
    return stream;
  }

  setUp(() async {
    server = await FakeImmichRealtime.start();
    client = AppClient(IOClient(HttpClient()));
    sessions = RealtimeSessions();
  });

  tearDown(() async {
    for (final stream in streams) {
      await stream.stop();
    }
    streams.clear();
    client.close();
    await server.close();
  });

  Future<String> text(Future<GeneratedFile?> file) async => utf8.decode((await file)!.bytes!);
  Future<String> segment(ImmichRealtimeStream stream, int index, {Future<void>? abort}) async =>
      (await text(stream.fetch('$index.m4s', abort: abort))).substring(0, 'seg $index '.length);

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(done(), isTrue, reason: 'within 2 s');
  }

  group('opening', () {
    test('at 50 min: the segment of the position first, then the init file with its number, one ffmpeg', () async {
      final stream = makeStream();
      await stream.open(at: const Duration(minutes: 50));
      expect(server.asked, ['GET main.m3u8', 'GET playlist.m3u8', 'GET seg_1500.m4s', 'GET init.mp4']);
      expect(server.headers.last['x-immich-hls-msn'], '1500');
      expect(server.sessions.single.starts, [1500]);
      expect(stream.state.value, const RealtimeStreamState(RealtimePhase.ready));
      expect(stream.variant!.index, 5);
      expect(stream.duration, const Duration(hours: 1));

      // All of it is in memory: the player that loads it now waits for nothing
      expect(await text(stream.fetch('init.mp4')), 'INIT');
      expect(await segment(stream, 1500), 'seg 1500 ');
      expect(server.asked, hasLength(4));
      expect(await segment(stream, 1501), 'seg 1501 ');
      expect(server.starts, 1);
    });

    test('every request says no-store, and no address holds a key', () async {
      final stream = makeStream();
      await stream.open();
      await segment(stream, 1);
      await stream.stop();
      expect(server.asked.last, 'DELETE');
      expect(server.headers.map((headers) => headers['cache-control']).toSet(), {'no-store'});
      for (final url in client.urls) {
        expect(url.hasQuery, isFalse);
        expect('$url', isNot(contains(FakeImmichRealtime.token)));
      }
    });

    test('by the player alone: the init file asked first does not start the video at 0', () async {
      final stream = makeStream();
      final playlist = await text(stream.fetch(stream.playlist));
      expect(playlist, contains('#EXT-X-MAP:URI="init.mp4"'));
      expect(playlist, contains('\n1799.m4s\n'));
      expect(server.starts, 0);
      final pending = stream.fetch('init.mp4');
      expect(await text(pending), 'INIT');
      expect(server.sessions.single.starts, [0]);

      final other = makeStream();
      unawaited(other.open(at: const Duration(seconds: 100)));
      await text(other.fetch(other.playlist));
      expect(await text(other.fetch('init.mp4')), 'INIT');
      expect(server.sessions.last.starts, [50]);
    });

    test('a jump while it opens: the last position only, both calls complete', () async {
      server.mainDelay = const Duration(milliseconds: 60);
      final stream = makeStream();
      final first = stream.open(at: const Duration(seconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final second = stream.open(at: const Duration(seconds: 60));
      await Future.wait([first, second]);
      expect(server.sessions.single.starts, [30]);

      // And once the first segment was asked already
      server.conversion = null;
      final third = stream.open(at: const Duration(seconds: 200));
      await until(() => server.sessions.single.starts.length == 2);
      server.conversion = const Duration(milliseconds: 5);
      await Future.wait([third, stream.open(at: const Duration(seconds: 400))]);
      expect(server.sessions.single.starts, [30, 100, 200]);
    });

    test('making streams for the neighbour pages asks nothing to the server', () async {
      final bridge = LocalMediaBridge();
      await bridge.start();
      addTearDown(bridge.stop);
      for (var page = 0; page < 20; page++) {
        bridge.registerGenerated('page$page', makeStream());
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.asked, isEmpty);
      expect(client.urls, isEmpty);
    });
  });

  group('what the server answers', () {
    test('the function is off, or the server older than it', () async {
      server.enabled = false;
      final stream = makeStream();
      await expectLater(stream.open(), _fails(RealtimeFailure.off));
      expect(stream.state.value.failure, RealtimeFailure.off);
      await expectLater(
        makeStream(endpoint: 'http://localhost:${server.port}/old/api').open(),
        _fails(RealtimeFailure.off),
      );
    });

    test('the video is not read yet, an error, no session of the user', () async {
      server.failures['main.m3u8'] = 404;
      await expectLater(makeStream().open(), _fails(RealtimeFailure.notReady));
      server.failures['main.m3u8'] = 502;
      await expectLater(makeStream().open(), _fails(RealtimeFailure.unreachable));
      client = AppClient(IOClient(HttpClient()), token: null);
      await expectLater(makeStream().open(), _fails(RealtimeFailure.refused));
      expect(server.sessions, isEmpty);
    });

    test('nothing listens', () async {
      await expectLater(
        makeStream(endpoint: 'http://user:secret@127.0.0.1:1/api').open(),
        throwsA(
          isA<RealtimeStreamException>()
              .having((error) => error.failure, 'failure', RealtimeFailure.unreachable)
              .having((error) => '$error', 'its words', isNot(contains('secret'))),
        ),
      );
    });

    test('no size suits, or a playlist that is not one: the session made is ended', () async {
      await expectLater(makeStream(choose: (_) => null).open(), _fails(RealtimeFailure.noVariant));
      await until(() => server.deleted.length == 1);
      server.mainBody = '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nodd\nSESSION/5/playlist.m3u8\n';
      await expectLater(makeStream().open(), _fails(RealtimeFailure.malformed));
      await until(() => server.deleted.length == 2);
      server
        ..mainBody = null
        ..mediaBody = '#EXTM3U\n#EXTINF:2.0,\n';
      await expectLater(makeStream().open(), _fails(RealtimeFailure.malformed));
      await until(() => server.deleted.length == 3);
      expect(server.alive, isEmpty);
    });

    test('a choice of size that fails: no size suits, and the session made is ended', () async {
      final stream = makeStream(choose: (_) => throw StateError('a bug'));
      await expectLater(stream.open(), _fails(RealtimeFailure.noVariant));
      expect(stream.state.value.failure, RealtimeFailure.noVariant);
      await until(() => server.deleted.length == 1);
      expect(server.alive, isEmpty);
    });

    test('a proxy that wants its header, and a server typed with capitals', () async {
      server.requiredHeader = ('x-gate', 'pass');
      await expectLater(makeStream().open(), _fails(RealtimeFailure.refused));
      client = AppClient(IOClient(HttpClient()), custom: const {'X-Gate': 'pass'});
      final stream = makeStream(endpoint: 'HTTP://LOCALHOST:${server.port}/api/');
      await stream.open();
      await stream.stop();
      expect(server.refused, 1);
      expect(server.deleted, hasLength(1));
    });
  });

  group('a 404', () {
    test('of a server too slow: the same session is asked again, nothing is started again', () async {
      server
        ..conversion = null
        ..segmentWait = const Duration(milliseconds: 150);
      final stream = makeStream();
      final opening = stream.open(at: const Duration(seconds: 100));
      await until(() => server.asked.where((asked) => asked == 'GET seg_50.m4s').length == 2);
      server
        ..conversion = const Duration(milliseconds: 5)
        ..wake();
      await opening;
      expect(server.sessions, hasLength(1));
      expect(server.sessions.single.starts, [50]);
      expect(server.deleted, isEmpty);
      expect(server.asked, [
        'GET main.m3u8',
        'GET playlist.m3u8',
        'GET seg_50.m4s',
        'GET playlist.m3u8',
        'GET seg_50.m4s',
        'GET init.mp4',
      ]);
      expect(server.headers.where((headers) => headers.containsKey('x-immich-hls-position')), isEmpty);
      expect(stream.meter.serverWait, greaterThan(const Duration(milliseconds: 140)));
    });

    test('three times with a session that lives: too slow, and still one session', () async {
      server
        ..conversion = null
        ..segmentWait = const Duration(milliseconds: 40);
      final stream = makeStream();
      await expectLater(stream.open(), _fails(RealtimeFailure.tooSlow));
      expect(stream.state.value.failure, RealtimeFailure.tooSlow);
      expect(server.asked.where((asked) => asked == 'GET seg_0.m4s'), hasLength(3));
      expect((server.sessions.length, server.starts), (1, 1));

      // The player asks again, and the server has caught up
      server
        ..conversion = const Duration(milliseconds: 5)
        ..wake();
      expect(await segment(stream, 0), 'seg 0 ');
      expect(stream.state.value.phase, RealtimePhase.ready);
      expect(server.sessions, hasLength(1));
    });

    test('of a session that is gone: one session more for the three requests that wait', () async {
      final stream = makeStream();
      await stream.open();
      server
        ..forget(server.sessions.single)
        ..mainDelay = const Duration(milliseconds: 50);
      final all = await Future.wait([segment(stream, 102), segment(stream, 100), segment(stream, 101)]);
      expect(all, ['seg 102 ', 'seg 100 ', 'seg 101 ']);
      expect(server.sessions, hasLength(2));
      expect(server.sessions.last.starts, [100], reason: 'from the earliest of the three, once');
      await until(() => server.deleted.isNotEmpty);
      expect(server.deleted, [server.sessions.first.id]);
      expect(stream.state.value.phase, RealtimePhase.ready);
    });

    test('of the playlist of a session just made: ended once, and another one is opened', () async {
      server.failures['playlist.m3u8'] = 404;
      final stream = makeStream();
      await stream.open();
      await stream.stop();
      expect(server.sessions, hasLength(2));
      expect(server.deleted, [for (final session in server.sessions) session.id]);
    });

    test('of sessions that go one after the other: two more, then it stops', () async {
      final stream = makeStream();
      await stream.open();
      server
        ..conversion = null
        ..segmentWait = const Duration(seconds: 2);
      final asked = stream.fetch('500.m4s');
      unawaited(asked.then<void>((_) {}, onError: (Object _) {}));
      for (var lost = 1; lost <= 3; lost++) {
        await until(() => server.sessions.length == lost && server.sessions.last.starts.lastOrNull == 500);
        server.forget(server.sessions.last);
      }
      await expectLater(asked, _fails(RealtimeFailure.sessionLost));
      await expectLater(stream.fetch('500.m4s'), _fails(RealtimeFailure.sessionLost));
      expect(server.sessions, hasLength(3), reason: 'the retries of the player open nothing');
      await until(() => server.deleted.length == 3);

      server.conversion = const Duration(milliseconds: 5);
      await stream.open(at: const Duration(seconds: 1000));
      expect(server.sessions, hasLength(4));
    });

    test('a segment that took 16 s, with the 15 s of a real server', () async {
      server
        ..conversion = const Duration(seconds: 16)
        ..segmentWait = const Duration(seconds: 15);
      final stream = makeStream(timings: const RealtimeTimings());
      await stream.open(at: const Duration(seconds: 10));
      expect((server.sessions.length, server.starts), (1, 1));
      expect(server.asked.where((asked) => asked == 'GET seg_5.m4s'), hasLength(2));
    }, timeout: const Timeout(Duration(seconds: 60)));
  });

  group('the player', () {
    test('gives up and asks again: it finds the request it had made', () async {
      final stream = makeStream();
      await stream.open();
      server.conversion = null;
      final gone = Completer<void>();
      final given = stream.fetch('300.m4s', abort: gone.future);
      await until(() => server.asked.last == 'GET seg_300.m4s');
      gone.complete();
      expect(await given, isNull);
      final again = segment(stream, 300);
      server
        ..conversion = const Duration(milliseconds: 5)
        ..wake();
      expect(await again, 'seg 300 ');
      expect(server.asked.where((asked) => asked == 'GET seg_300.m4s'), hasLength(1));
      expect(server.sessions.single.starts, [0, 300]);
    });

    test('jumps elsewhere: what it left stops, and is never asked again', () async {
      final stream = makeStream();
      await stream.open();
      server
        ..conversion = null
        ..segmentWait = const Duration(seconds: 2);
      final gone = Completer<void>();
      final left = stream.fetch('300.m4s', abort: gone.future);
      await until(() => server.asked.last == 'GET seg_300.m4s');
      // The new place is asked before the bridge sees the old connection close
      server.conversion = const Duration(milliseconds: 5);
      final jumped = segment(stream, 900);
      gone.complete();
      expect(await jumped, 'seg 900 ');
      expect(await left, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.asked.where((asked) => asked == 'GET seg_300.m4s'), hasLength(1));
      expect(server.sessions.single.starts, [0, 300, 900]);
    });

    test('two connections far apart: the last one first, without waiting for the other', () async {
      final stream = makeStream();
      await stream.open();
      server
        ..conversion = null
        ..segmentWait = const Duration(seconds: 2);
      final first = segment(stream, 300);
      await until(() => server.asked.last == 'GET seg_300.m4s');
      server.conversion = const Duration(milliseconds: 5);
      final watch = Stopwatch()..start();
      expect(await segment(stream, 900), 'seg 900 ');
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
      expect(await first, 'seg 300 ', reason: 'its connection is still there');
      expect(server.sessions, hasLength(1));
    });

    test('sees the names of the bridge only, over real connections', () async {
      final bridge = LocalMediaBridge();
      await bridge.start();
      addTearDown(bridge.stop);
      final stream = makeStream();
      bridge.registerGenerated('random', stream);
      final player = HttpClient();
      addTearDown(player.close);
      Future<(int, String, HttpHeaders)> get(Uri url) async {
        final response = await (await player.getUrl(url)).close();
        final body = await response.fold(<int>[], (all, chunk) => all..addAll(chunk));
        return (response.statusCode, utf8.decode(body), response.headers);
      }

      final url = bridge.urlFor('random', stream.playlist);
      expect(url.path, endsWith('.m3u8'), reason: 'Media3 tells HLS by the name');
      final (status, playlist, headers) = await get(url);
      expect(status, 200);
      expect(headers.value('cache-control'), 'no-store');
      for (final secret in [FakeImmichRealtime.assetId, FakeImmichRealtime.token, 'seg_', '${server.port}', '://']) {
        expect(playlist, isNot(contains(secret)));
      }
      expect((await get(url.resolve('init.mp4'))).$2, 'INIT');
      expect((await get(url.resolve('700.m4s'))).$2, startsWith('seg 700 '));
      expect((await get(url.resolve('1800.m4s'))).$1, 404);
      expect((await get(url.resolve('main.m3u8'))).$1, 404);
      await stream.stop();
      expect((await get(url)).$1, 404);
    });

    test('32 MB at most, what was used the longest ago forgotten', () async {
      server
        ..segments = 10
        ..segmentBytes = 1000;
      final stream = makeStream(maxMemory: 3500);
      await stream.open();
      for (var index = 1; index < 6; index++) {
        await segment(stream, index);
        expect(stream.heldBytes, lessThanOrEqualTo(3500));
      }
      final before = server.asked.length;
      await segment(stream, 5);
      expect(server.asked, hasLength(before));
      await segment(stream, 0);
      expect(server.asked, hasLength(before + 1));
      expect(server.starts, 1, reason: 'the server still has it');
    });

    test('the link is measured on the segments, the wait for the server apart', () async {
      server
        ..segmentBytes = 300000
        ..linkDelay = const Duration(milliseconds: 100)
        ..conversion = const Duration(milliseconds: 400);
      final stream = makeStream();
      await stream.open();
      expect(stream.meter.link.receivedBytes, 300000);
      expect(stream.meter.serverWait, greaterThanOrEqualTo(const Duration(milliseconds: 390)));
      // 300000 bytes in a little over 100 ms; 600000 a second at most if the 400 ms of the server were counted
      expect(stream.meter.link.rate(), inInclusiveRange(1000000, 3000000));
    });
  });

  group('the end', () {
    test('one DELETE, nothing more is served', () async {
      final stream = makeStream();
      await stream.open();
      await Future.wait([stream.stop(), stream.stop()]);
      expect(server.deleted, [server.sessions.single.id]);
      expect(await stream.fetch('0.m4s'), isNull);
      expect(await stream.fetch(stream.playlist), isNull);
      expect(stream.heldBytes, 0);
      await expectLater(stream.open(), _fails(RealtimeFailure.stopped));
      expect(server.sessions, hasLength(1));
      expect(sessions.holder, isNull);
    });

    test('the page closes while the session opens: the late session is ended', () async {
      server.mainDelay = const Duration(milliseconds: 100);
      final stream = makeStream();
      final opening = stream.open();
      unawaited(opening.then<void>((_) {}, onError: (Object _) {}));
      await until(() => server.sessions.isNotEmpty);
      await stream.stop();
      expect(server.deleted, [server.sessions.single.id]);
      await expectLater(opening, _fails(RealtimeFailure.stopped));
      expect(server.asked, ['GET main.m3u8', 'DELETE']);
    });

    test('the page closes while the server converts', () async {
      server.conversion = null;
      final stream = makeStream();
      final opening = stream.open();
      unawaited(opening.then<void>((_) {}, onError: (Object _) {}));
      await until(() => server.starts == 1);
      await stream.stop();
      await expectLater(opening, _fails(RealtimeFailure.stopped));
      expect(server.alive, isEmpty);
      expect(server.deleted, hasLength(1));
    });

    test('a session that comes after the wait for it is ended', () async {
      server.mainDelay = const Duration(milliseconds: 300);
      final stream = makeStream(
        timings: const RealtimeTimings(main: Duration(milliseconds: 100), lateMain: Duration(seconds: 2)),
      );
      await expectLater(stream.open(), _fails(RealtimeFailure.unreachable));
      await until(() => server.deleted.isNotEmpty);
      expect(server.alive, isEmpty);
    });

    test('a DELETE that does not arrive is sent once more', () async {
      final stream = makeStream();
      await stream.open();
      final working = client;
      client = AppClient(_Broken());
      final stopped = stream.stop();
      client = working;
      await stopped;
      expect(server.deleted, hasLength(1));
    });

    test('a DELETE a proxy answers by an error is sent once more', () async {
      final stream = makeStream();
      await stream.open();
      server.failures[server.sessions.single.id] = 502;
      await stream.stop();
      expect(server.alive, isEmpty);
      expect(server.asked.where((asked) => asked == 'DELETE'), hasLength(2));
    });

    test('a listener that closes the stream once it is ready', () async {
      final stream = makeStream();
      final uncaught = <Object>[];
      await runZonedGuarded(() async {
        stream.state.addListener(() {
          if (stream.state.value.phase == RealtimePhase.ready) {
            unawaited(stream.stop());
          }
        });
        await expectLater(stream.open(), _fails(RealtimeFailure.stopped));
        await stream.stop();
      }, (error, _) => uncaught.add(error));
      expect(uncaught, isEmpty);
      expect(server.alive, isEmpty);
      expect(server.deleted, hasLength(1));
    });

    test('a listener that closes the stream while it opens: nothing is asked, no other stream is ended', () async {
      final playing = makeStream();
      await playing.open();
      final stream = makeStream();
      stream.state.addListener(() {
        if (stream.state.value.phase == RealtimePhase.opening) {
          unawaited(stream.stop());
        }
      });
      await expectLater(stream.open(), _fails(RealtimeFailure.stopped));
      expect(server.sessions, hasLength(1));
      expect(sessions.holder, same(playing));
    });

    test('a listener that leaves the stream as it is let go: it stays held', () async {
      final stream = makeStream();
      await stream.open();
      await stream.suspend();
      var left = false;
      stream.state.addListener(() {
        if (stream.state.value.phase == RealtimePhase.idle && !left) {
          left = true;
          unawaited(stream.suspend());
        }
      });
      stream.resume();
      expect(left, isTrue);
      final gone = Completer<void>();
      final asked = stream.fetch('7.m4s', abort: gone.future);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.sessions, hasLength(1));
      gone.complete();
      expect(await asked, isNull);
    });
  });

  group('one at a time', () {
    test('the app in the background: the session ends, the player waits, and goes on when the app is back', () async {
      final stream = makeStream();
      await stream.open(at: const Duration(seconds: 100));
      await sessions.appPaused();
      expect(server.alive, isEmpty);
      expect(stream.state.value.phase, RealtimePhase.held);
      final next = segment(stream, 51);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.sessions, hasLength(1));
      sessions.appResumed();
      expect(await next, 'seg 51 ');
      expect(
        [for (final session in server.sessions) session.starts],
        [
          [50],
          [51],
        ],
      );
      expect(server.deleted, hasLength(1));
    });

    test('the app in the background while the session opens', () async {
      server.mainDelay = const Duration(milliseconds: 60);
      final stream = makeStream();
      final opening = stream.open(at: const Duration(seconds: 20));
      await until(() => server.sessions.isNotEmpty);
      await sessions.appPaused();
      expect(server.deleted, [server.sessions.single.id]);
      sessions.appResumed();
      await opening;
      expect(server.sessions.last.starts, [10]);
      expect(server.mostAlive, 1);
    });

    test('opened while the app is in the background: nothing on the server until the app is back', () async {
      await sessions.appPaused();
      final stream = makeStream();
      final opening = stream.open(at: const Duration(seconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.sessions, isEmpty);
      expect(stream.state.value.phase, RealtimePhase.held);
      sessions.appResumed();
      await opening;
      expect(server.sessions.single.starts, [10]);
      expect(stream.state.value.phase, RealtimePhase.ready);
    });

    test('another stream opens in the background: the first still opens once its viewer is back on it', () async {
      final first = makeStream();
      final second = makeStream();
      await first.open();
      await first.suspend();
      await sessions.appPaused();
      final opening = second.open();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.alive, isEmpty);
      sessions.appResumed();
      await opening;
      await second.suspend();
      await first.open(at: const Duration(seconds: 20)).timeout(const Duration(seconds: 2));
      expect(first.state.value.phase, RealtimePhase.ready);
      expect(server.mostAlive, 1);
    });

    test('the same without leaving the first one: its player is answered after resume', () async {
      final first = makeStream();
      final second = makeStream();
      await first.open();
      await sessions.appPaused();
      unawaited(second.open().then<void>((_) {}, onError: (Object _) {}));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.alive, isEmpty);
      sessions.appResumed();
      await until(() => second.state.value.phase == RealtimePhase.ready);
      first.resume();
      expect(await segment(first, 5).timeout(const Duration(seconds: 2)), 'seg 5 ');
      expect(server.mostAlive, 1);
    });

    test('left and opened again at once: the new session waits for the DELETE of the old one', () async {
      server.deleteDelay = const Duration(milliseconds: 200);
      final stream = makeStream();
      await stream.open();
      unawaited(stream.suspend());
      await stream.open(at: const Duration(seconds: 100));
      expect(server.sessions, hasLength(2));
      expect(server.mostAlive, 1);

      // And while it opens
      server.mainDelay = const Duration(milliseconds: 100);
      unawaited(stream.suspend());
      unawaited(stream.open(at: const Duration(seconds: 200)).then<void>((_) {}, onError: (Object _) {}));
      await until(() => server.sessions.length == 3);
      unawaited(stream.suspend());
      await stream.open(at: const Duration(seconds: 300));
      expect(server.sessions.last.starts, [150]);
      expect(server.mostAlive, 1);
    });

    test('another stream takes the place, and the first stays silent until its viewer is back', () async {
      final first = makeStream();
      final second = makeStream();
      await first.open();
      await second.open();
      expect(server.deleted, [server.sessions.first.id]);
      final waiting = segment(first, 400);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.sessions, hasLength(2), reason: 'a player left behind takes nothing back');
      first.resume();
      expect(await waiting, 'seg 400 ');
      expect(second.state.value.phase, RealtimePhase.held);
      expect(server.mostAlive, 1);
      expect(server.alive, hasLength(1));
    });

    test('a viewer that left does not come back with the app', () async {
      final stream = makeStream();
      await stream.open();
      await stream.suspend();
      await sessions.appPaused();
      sessions.appResumed();
      final waiting = stream.fetch('7.m4s');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.sessions, hasLength(1));
      await stream.stop();
      expect(await waiting, isNull);
    });

    test('held, and the player left meanwhile: coming back opens nothing by itself', () async {
      final stream = makeStream();
      await stream.open();
      await stream.suspend();
      final gone = Completer<void>();
      final left = [stream.fetch('40.m4s', abort: gone.future), stream.fetch('41.m4s', abort: gone.future)];
      final other = makeStream();
      await other.suspend();
      final playlist = other.fetch(other.playlist, abort: gone.future);
      gone.complete();
      expect(await Future.wait([...left, playlist]), [null, null, null]);
      stream.resume();
      other.resume();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.sessions, hasLength(1));
      expect(await segment(stream, 40), 'seg 40 ');
      expect(server.sessions, hasLength(2));
    });

    test('20 pages opened in a hurry: never two sessions alive, none left', () async {
      server.mainDelay = const Duration(milliseconds: 10);
      for (var page = 0; page < 20; page++) {
        final stream = makeStream();
        unawaited(stream.open().then<void>((_) {}, onError: (Object _) {}));
        await Future<void>.delayed(Duration(milliseconds: page % 3 * 15));
      }
      await until(() => streams.last.state.value.phase == RealtimePhase.ready);
      expect(server.mostAlive, 1);
      await streams.last.stop();
      expect(server.alive, isEmpty);
      expect(server.deleted.toSet(), hasLength(server.sessions.length));
      expect(server.deleted, hasLength(server.sessions.length));
    });
  });

  group('a server whose settings changed between two sessions', () {
    test('another init file: the player is told to load again, at the position', () async {
      final stream = makeStream();
      await stream.open();
      server
        ..init = 'OTHER'
        ..forget(server.sessions.single);
      await expectLater(stream.fetch('600.m4s'), _fails(RealtimeFailure.changed));
      expect(stream.state.value, const RealtimeStreamState(RealtimePhase.reload, position: Duration(seconds: 1200)));
      await expectLater(stream.fetch('601.m4s'), _fails(RealtimeFailure.changed), reason: 'the old player');
      await stream.open(at: const Duration(seconds: 1200));
      expect(await text(stream.fetch('init.mp4')), 'OTHER');
      expect(await segment(stream, 600), 'seg 600 ');
      expect(server.sessions, hasLength(2));
      expect(server.sessions.last.starts, [600]);
    });

    test('other durations, seen by the playlist loaded again', () async {
      final stream = makeStream();
      await stream.open();
      server
        ..segments = 100
        ..forget(server.sessions.single);
      await expectLater(stream.fetch('60.m4s'), _fails(RealtimeFailure.changed));
      expect(await text(stream.fetch(stream.playlist)), isNot(contains('\n100.m4s')));
      expect(await segment(stream, 60), 'seg 60 ');
    });

    test('the size is no longer offered: another one is chosen', () async {
      final stream = makeStream(choose: (master) => master.variantOf(5) ?? master.variants.last);
      await stream.open();
      server
        ..variants = const [1, 2]
        ..init = '480p'
        ..forget(server.sessions.single);
      await expectLater(stream.fetch('60.m4s'), _fails(RealtimeFailure.changed));
      expect(stream.variant!.index, 2);
    });
  });

  group('a server typed with http that sends to https', () {
    test('every request follows, the DELETE too', () async {
      final folder = await Directory.systemTemp.createTemp('immuch360_rt_');
      addTearDown(() => folder.delete(recursive: true));
      final made = await _certificate(folder);
      if (!made) {
        markTestSkipped('openssl is not available to make the test certificate');
        return;
      }
      await server.close();
      server = await FakeImmichRealtime.start(
        secure: SecurityContext()
          ..useCertificateChain('${folder.path}/cert.pem')
          ..usePrivateKey('${folder.path}/key.pem'),
      );
      final trust = SecurityContext()..setTrustedCertificates('${folder.path}/cert.pem');
      client = AppClient(IOClient(HttpClient(context: trust)));
      final stream = makeStream();
      await stream.open(at: const Duration(seconds: 30));
      await stream.stop();
      expect(server.asked, ['GET main.m3u8', 'GET playlist.m3u8', 'GET seg_15.m4s', 'GET init.mp4', 'DELETE']);
      expect(server.alive, isEmpty);
      expect(server.redirected, 1, reason: 'then the secure address at once');
    });
  });

  test('a server that sends to another name: the DELETE goes there too', () async {
    final door = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => door.close(force: true));
    final sent = <String>[];
    door.listen((request) async {
      sent.add(request.method);
      await request.drain<void>();
      request.response
        ..statusCode = HttpStatus.found
        ..headers.set('location', 'http://localhost:${server.port}${request.uri}');
      await request.response.close();
    });
    final app = client;
    client = _Following(app);
    addTearDown(app.close);
    final stream = makeStream(endpoint: 'http://127.0.0.1:${door.port}/api');
    await stream.open();
    await stream.stop();
    expect(sent.last, 'DELETE');
    expect(server.deleted, [server.sessions.single.id]);
    expect(server.alive, isEmpty);
  });
}

Future<bool> _certificate(Directory folder) async {
  try {
    final made = await Process.run('openssl', [
      ...['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2', '-subj', '/CN=localhost'],
      ...['-addext', 'subjectAltName=DNS:localhost'],
      ...['-keyout', '${folder.path}/key.pem', '-out', '${folder.path}/cert.pem'],
    ]);
    return made.exitCode == 0;
  } on ProcessException {
    return false;
  }
}

class _Broken extends IOClient {
  @override
  Future<IOStreamedResponse> send(request) => Future.error(const SocketException('no network'));
}

/// A client that follows the redirections of a GET with the cookies of each server, as the one of Android does
class _Following extends AppClient {
  _Following(super.inner);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.followRedirects) {
      return super.send(request);
    }
    var uri = request.url;
    while (true) {
      final next = http.Request(request.method, uri)
        ..followRedirects = false
        ..headers.addAll(request.headers);
      final response = await super.send(next);
      final location = response.headers['location'];
      if (location == null) {
        return response;
      }
      await response.stream.drain<void>();
      uri = uri.resolve(location);
    }
  }
}
