// The live conversion of a video (ImmichRealtimeStream) against real Immich servers, judged by the server itself: the
// starts of ffmpeg in its log, the folders of its sessions on its disk, and what ffmpeg reads from the app's bridge.
// The requests go through the HTTP stack of the computers, with the session of a real sign in.
//
// Run only on a machine with test servers in docker (the build host ai1; the workflow immuch360-immich-live.yml):
// IMMUCH_LIVE_IMMICH lists the env files of the servers, separated by commas, as for immich_server_live_test.dart.
// Without it every test is skipped. The function is turned on for the test and its setting put back after. More keys
// of an env file, all optional:
//   IMMUCH_LIVE_CONTAINER  the container of the server (immich_server)
//   IMMUCH_LIVE_CLIP       the video to convert, already on the server (clip_probe.mp4)
//   IMMUCH_LIVE_TYPED      the address as a user types it: capitals, http that a proxy sends to https
//   IMMUCH_LIVE_GATE       the value of the header X-Gate a proxy asks for
//   IMMUCH_LIVE_CA         the PEM file of the certificate to trust
//   IMMUCH_LIVE_SLOW_CPUS  the processors left to the server by the slow server test, which is skipped without it
//   IMMUCH_LIVE_ABANDON    any value: leave a session without its DELETE and wait for the server to end it, 7 minutes

@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:immich_mobile/desktop/network/desktop_http_stack.dart';
import 'package:immich_mobile/desktop/network/trusted_certificates.dart';
import 'package:immich_mobile/domain/services/media_bridge.service.dart';
import 'package:immich_mobile/domain/services/realtime/hls_master.dart';
import 'package:immich_mobile/domain/services/realtime/realtime_sessions.dart';
import 'package:immich_mobile/infrastructure/network/immich_realtime_stream.dart';
import 'package:immich_mobile/models/server_info/server_features.model.dart';
import 'package:immich_mobile/repositories/secure_storage.repository.dart';
import 'package:immich_mobile/services/server_info.service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openapi/api.dart';

import '../service.mocks.dart';
import 'repository.mock.dart';

Map<String, String> _readEnv(String path) => {
  for (final line in File(path).readAsLinesSync())
    if (line.contains('=') && !line.trimLeft().startsWith('#'))
      line.substring(0, line.indexOf('=')).trim(): line.substring(line.indexOf('=') + 1).trim(),
};

/// The client of the app, with the requests it was given
class _Counted extends http.BaseClient {
  _Counted(this._inner);

  final http.Client _inner;
  final sent = <({String method, String name, int status, Duration took})>[];

  int count(String name) => sent.where((request) => request.name == name).length;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final watch = Stopwatch()..start();
    final response = await _inner.send(request);
    sent.add((
      method: request.method,
      name: request.method == 'DELETE' ? 'DELETE' : request.url.pathSegments.last,
      status: response.statusCode,
      took: watch.elapsed,
    ));
    return response;
  }
}

/// 720p in H.264, or the largest H.264 of a smaller video
HlsVariant? _choose(HlsMaster master) =>
    master.variantOf(5) ?? master.variants.where((size) => size.codecs.first.startsWith('avc1')).lastOrNull;

/// The time of the first picture or sound of a fragment: baseMediaDecodeTime of each tfdt box
List<int> _startsOf(Uint8List segment) {
  final starts = <int>[];
  final data = ByteData.sublistView(segment);
  for (var at = 4; at + 16 <= segment.length; at++) {
    if (segment[at] == 0x74 && segment[at + 1] == 0x66 && segment[at + 2] == 0x64 && segment[at + 3] == 0x74) {
      starts.add(segment[at + 4] == 1 ? data.getUint64(at + 8) : data.getUint32(at + 8));
    }
  }
  return starts;
}

void main() {
  final files = (Platform.environment['IMMUCH_LIVE_IMMICH'] ?? '').split(',').where((f) => f.trim().isNotEmpty);
  if (files.isEmpty) {
    test('Immich servers', () {}, skip: 'set IMMUCH_LIVE_IMMICH to the env files of the test servers');
    return;
  }

  for (final file in files) {
    final env = _readEnv(file.trim());
    final base = env['IMMUCH_COMPAT_URL_WSL']!;
    final typed = env['IMMUCH_LIVE_TYPED'] ?? base;
    final container = env['IMMUCH_LIVE_CONTAINER'] ?? 'immich_server';

    Future<String> docker(List<String> arguments) async {
      final run = await Process.run('docker', arguments);
      expect(run.exitCode, 0, reason: 'docker ${arguments.first}: ${run.stderr}');
      return '${run.stdout}${arguments.first == 'logs' ? run.stderr : ''}';
    }

    Future<int> ffmpegStarts() async => 'Starting HLS transcode'.allMatches(await docker(['logs', container])).length;

    /// The folders of sessions on the disk of the server, and the files in them
    Future<(int, int)> onDisk() async {
      const count =
          'cd /data/encoded-video && find . -mindepth 4 -type d -name "*-*-*-*-*" | wc -l && '
          'find . -name "*.m4s*" -o -name "init.mp4*" | wc -l';
      final found = await docker(['exec', container, 'sh', '-c', count]);
      final counts = const LineSplitter().convert(found.trim()).map(int.parse).toList();
      return (counts[0], counts[1]);
    }

    Future<void> nothingLeft() async {
      var left = await onDisk();
      for (var i = 0; i < 20 && left != (0, 0); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        left = await onDisk();
      }
      expect(left, (0, 0), reason: 'folders of sessions and segments left on the server');
    }

    group('Immich at $typed', () {
      late DesktopHttpStack stack;
      late _Counted client;
      late RealtimeSessions sessions;
      late LocalMediaBridge bridge;
      late String assetId;
      late String configPath;
      late Map<String, dynamic> config;
      late ServerInfoService info;
      final secrets = Directory.systemTemp.createTempSync('immuch360_rt_live_');
      final streams = <ImmichRealtimeStream>[];

      // The tests of flutter_test answer 400 to dart:io's own clients
      HttpOverrides.global = null;

      Future<http.Response> api(String method, String path, [Object? body]) async {
        final request = http.Request(method, Uri.parse('$base/api$path'));
        if (body != null) {
          request
            ..headers['content-type'] = 'application/json'
            ..body = jsonEncode(body);
        }
        return http.Response.fromStream(await stack.client.send(request));
      }

      Future<void> enable(bool enabled) async {
        final changed = jsonDecode(jsonEncode(config)) as Map<String, dynamic>;
        ((changed['ffmpeg'] as Map)['realtime'] as Map)['enabled'] = enabled;
        expect((await api('PUT', configPath, changed)).statusCode, 200);
      }

      setUpAll(() async {
        FlutterSecureStorage.setMockInitialValues({});
        final trusted = TrustedCertificates(folder: () async => Directory('${secrets.path}/trusted'));
        final authority = env['IMMUCH_LIVE_CA'];
        if (authority != null) {
          await trusted.load();
          await trusted.add(File(authority).readAsBytesSync());
        }
        stack = DesktopHttpStack(
          secrets: const SecureStorageRepository(FlutterSecureStorage()),
          trustedCertificates: trusted,
          userAgent: () async => 'immich-unknown/3.4.11',
        );
        await stack.init();
        final custom = {'X-Gate': ?env['IMMUCH_LIVE_GATE']};
        await stack.setRequestHeaders(custom, [base, typed], null);
        final login = await api('POST', '/auth/login', {
          'email': env['IMMUCH_COMPAT_EMAIL'],
          'password': env['IMMUCH_COMPAT_PASSWORD'],
        });
        expect(login.statusCode, 201);

        final found = await api('POST', '/search/metadata', {
          'originalFileName': env['IMMUCH_LIVE_CLIP'] ?? 'clip_probe.mp4',
        });
        assetId = (((jsonDecode(found.body) as Map)['assets'] as Map)['items'] as List).single['id'] as String;
        // The settings of the server: their address changed in Immich 4
        configPath = '/admin/config';
        var read = await api('GET', configPath);
        if (read.statusCode == 404) {
          read = await api('GET', configPath = '/system-config');
        }
        config = jsonDecode(read.body) as Map<String, dynamic>;
        await enable(true);

        final generated = MockApiService();
        final apiClient = ApiClient(basePath: '$typed/api')..client = stack.client;
        when(() => generated.serverInfoApi).thenReturn(ServerApi(apiClient));
        when(() => generated.configPublicApi).thenReturn(ConfigPublicApi(apiClient));
        info = ServerInfoService(generated, MockBackupRepository());
        bridge = LocalMediaBridge();
        await bridge.start();
      });

      setUp(() {
        client = _Counted(stack.client);
        sessions = RealtimeSessions();
      });

      tearDown(() async {
        for (final stream in streams) {
          await stream.stop();
        }
        streams.clear();
      });

      tearDownAll(() async {
        expect((await api('PUT', configPath, config)).statusCode, 200);
        await bridge.stop();
        secrets.deleteSync(recursive: true);
      });

      ImmichRealtimeStream makeStream({RealtimeTimings timings = const RealtimeTimings()}) {
        final stream = ImmichRealtimeStream(
          assetId: assetId,
          endpoint: () => '$typed/api',
          client: () => client,
          sessions: sessions,
          choose: _choose,
          timings: timings,
        );
        streams.add(stream);
        return stream;
      }

      Future<Uint8List> segment(ImmichRealtimeStream stream, int index) async =>
          (await stream.fetch('$index.m4s'))!.bytes!;

      test('off, then on: what the app reads of the server, and what the stream is told', () async {
        await enable(false);
        expect((await info.getServerFeatures())!.realtimeTranscoding, RealtimeTranscoding.off);
        await expectLater(
          makeStream().open(),
          throwsA(isA<RealtimeStreamException>().having((e) => e.failure, 'failure', RealtimeFailure.off)),
        );
        await enable(true);
        expect((await info.getServerFeatures())!.realtimeTranscoding, RealtimeTranscoding.on);
      });

      test('opened in the middle and played to its end: one ffmpeg, nothing left after', () async {
        final before = await ffmpegStarts();
        final stream = makeStream();
        final watch = Stopwatch()..start();
        await stream.open(at: const Duration(seconds: 5));
        final ready = watch.elapsed;
        final count = stream.duration!.inMicroseconds / Duration.microsecondsPerSecond / 2;
        for (var index = 3; index < count.ceil() && index < 30; index++) {
          expect(await segment(stream, index), isNotEmpty);
        }
        expect(await ffmpegStarts() - before, 1);
        final (folders, held) = await onDisk();
        expect(folders, 1);
        expect(held, greaterThan(3));
        final wait = stream.meter.serverWait;
        await stream.stop();
        // ignore: avoid_print
        print(
          '$typed: ready in ${ready.inMilliseconds} ms, last wait ${wait?.inMilliseconds} ms, '
          'link ${stream.meter.link.rate()} bytes/s, $held files during; '
          '${[for (final r in client.sent.take(6)) '${r.name} ${r.status}']}',
        );
        expect(client.count('DELETE'), 1);
        await nothingLeft();
      });

      test('the session ended by the server: one more for three requests, whose init file is the same', () async {
        final stream = makeStream();
        await stream.open();
        final init = (await stream.fetch('init.mp4'))!.bytes!;
        final start = [await segment(stream, 0), await segment(stream, 1)];
        final first = await segment(stream, 2);
        final before = await ffmpegStarts();
        // As the server does after five minutes without a request
        final session = await docker([
          ...['exec', container, 'sh', '-c'],
          'cd /data/encoded-video && basename \$(find . -mindepth 4 -type d -name "*-*-*-*-*" | head -1)',
        ]);
        expect((await api('DELETE', '/assets/$assetId/video/stream/${session.trim()}')).statusCode, 204);
        await nothingLeft();
        client.sent.clear();
        final again = await Future.wait([segment(stream, 4), segment(stream, 3), segment(stream, 5)]);
        expect(again, everyElement(isNotEmpty));
        expect(client.count('main.m3u8'), lessThanOrEqualTo(2), reason: 'one, and one redirection');
        expect(await ffmpegStarts() - before, 1);
        expect((await stream.fetch('init.mp4'))!.bytes, init);

        // Three segments of the first session and three of the second under one init file, as the player has them
        final joined = File('${secrets.path}/joined.mp4')
          ..writeAsBytesSync([
            ...init,
            ...start.expand((bytes) => bytes),
            ...first,
            ...again[1],
            ...again[0],
            ...again[2],
          ]);
        if ((await Process.run('which', ['ffmpeg'])).exitCode == 0) {
          final decoded = await Process.run('ffmpeg', [
            ...['-v', 'error', '-threads', '2', '-i', joined.path, '-map', '0:v', '-fps_mode', 'passthrough'],
            ...['-f', 'framemd5', '-'],
          ]);
          final frames = const LineSplitter().convert('${decoded.stdout}').where((line) => !line.startsWith('#'));
          // ignore: avoid_print
          print('$typed: ${frames.length} pictures decoded across two sessions, errors: "${decoded.stderr}"');
          expect(decoded.stderr, isEmpty);
          expect(frames, hasLength(6 * 60), reason: '30 pictures a second, 6 segments of 2 s');
        }

        // The same segment converted by another session, which starts at it
        final other = makeStream();
        await other.open(at: const Duration(seconds: 4));
        final second = await segment(other, 2);
        final otherInit = (await other.fetch('init.mp4'))!.bytes!;
        // ignore: avoid_print
        print(
          '$typed: init files ${sha256.convert(init)} and ${sha256.convert(otherInit)}, ${init.length} bytes; '
          'segment 2 starts at ${_startsOf(first)} and ${_startsOf(second)}, ${first.length} and ${second.length} bytes',
        );
        expect(otherInit, init);
        expect(_startsOf(second).first, _startsOf(first).first, reason: 'the picture');
        await other.stop();
        await nothingLeft();
      });

      test('jumps, the app in the background, pages opened in a hurry', () async {
        final stream = makeStream();
        await stream.open();
        await stream.open(at: const Duration(seconds: 10));
        await stream.open(at: const Duration(seconds: 2));
        await sessions.appPaused();
        await nothingLeft();
        final waiting = segment(stream, 4);
        sessions.appResumed();
        expect(await waiting, isNotEmpty);
        for (var page = 0; page < 6; page++) {
          final next = makeStream();
          unawaited(next.open().then<void>((_) {}, onError: (Object _) {}));
          await Future<void>.delayed(Duration(milliseconds: 40 * page));
        }
        await streams.last.stop();
        await nothingLeft();
      });

      test('a video opened while the app is in the background: nothing runs, and both videos play after', () async {
        final first = makeStream();
        await first.open();
        await first.suspend();
        await sessions.appPaused();
        await nothingLeft();
        final before = await ffmpegStarts();
        client.sent.clear();
        final second = makeStream();
        final opening = second.open(at: const Duration(seconds: 4));
        await Future<void>.delayed(const Duration(seconds: 4));
        expect(client.sent, isEmpty);
        expect(await ffmpegStarts(), before);
        expect(await onDisk(), (0, 0));
        sessions.appResumed();
        await opening;
        expect(await ffmpegStarts() - before, 1);
        await second.suspend();
        final watch = Stopwatch()..start();
        await first.open(at: const Duration(seconds: 6)).timeout(const Duration(seconds: 30));
        // ignore: avoid_print
        print('$typed: nothing ran in the background; back on the first video in ${watch.elapsedMilliseconds} ms');
        expect(await ffmpegStarts() - before, 2);
        expect((await onDisk()).$1, 1);

        // Left and opened again at once
        unawaited(first.suspend());
        await first.open(at: const Duration(seconds: 2));
        expect((await onDisk()).$1, 1);
        await first.stop();
        await nothingLeft();
      });

      test('ffmpeg reads the whole video from the bridge, as any HLS player', () async {
        final ffprobe = await Process.run('which', ['ffprobe']);
        if (ffprobe.exitCode != 0) {
          markTestSkipped('no ffprobe here');
          return;
        }
        final stream = makeStream();
        bridge.registerGenerated('live', stream);
        final url = '${bridge.urlFor('live', stream.playlist)}';
        final read = await Process.run('ffprobe', [
          ...[
            '-v',
            'error',
            '-count_packets',
            '-show_entries',
            'stream=codec_name,width,height,nb_read_packets,start_time',
          ],
          ...['-show_entries', 'format=format_name,duration', '-of', 'compact', url],
        ]);
        // ignore: avoid_print
        print('$typed: ffprobe of the bridge: ${'${read.stdout}'.trim().replaceAll('\n', ' ; ')} ${read.stderr}');
        expect(read.exitCode, 0);
        expect('${read.stderr}', isEmpty);
        expect('${read.stdout}', allOf(contains('codec_name=h264'), contains('hls')));
        bridge.unregisterGenerated('live');
        await stream.stop();
        await nothingLeft();
      });

      test(
        'a server too slow for its 15 s: 404, and still one session and one ffmpeg',
        () async {
          final before = await ffmpegStarts();
          final stream = makeStream();
          final watch = Stopwatch()..start();
          final opening = stream.open(at: const Duration(seconds: 6));
          // Once ffmpeg runs, so that the sign in and the database are not what is slow
          while (await ffmpegStarts() == before) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          await docker(['update', '--cpus', env['IMMUCH_LIVE_SLOW_CPUS']!, container]);
          try {
            await opening;
          } finally {
            await docker(['update', '--cpus', '3', container]);
          }
          // ignore: avoid_print
          print(
            '$typed slowed: ready in ${watch.elapsed.inSeconds} s; '
            '${[for (final r in client.sent) '${r.name} ${r.status} ${r.took.inMilliseconds} ms']}',
          );
          expect(client.sent.where((r) => r.name == 'seg_3.m4s' && r.status == 404), isNotEmpty);
          expect(client.sent.where((r) => r.name == 'main.m3u8' && r.status == 200), hasLength(1));
          expect(await ffmpegStarts() - before, 1);
          expect(client.count('DELETE'), 0);
          await stream.stop();
          await nothingLeft();
        },
        skip: env.containsKey('IMMUCH_LIVE_SLOW_CPUS') ? null : 'no IMMUCH_LIVE_SLOW_CPUS',
        timeout: const Timeout(Duration(minutes: 4)),
      );

      test(
        'a session left without its DELETE: the server ends it, and the stream goes on with another',
        () async {
          final stream = makeStream();
          await stream.open();
          final (folders, _) = await onDisk();
          expect(folders, 1);
          final watch = Stopwatch()..start();
          while (await onDisk() != (0, 0) && watch.elapsed < const Duration(minutes: 8)) {
            await Future<void>.delayed(const Duration(seconds: 5));
          }
          // ignore: avoid_print
          print('$typed: the session left alone was ended after ${watch.elapsed.inSeconds} s');
          expect(await onDisk(), (0, 0));
          client.sent.clear();
          final before = await ffmpegStarts();
          expect(await segment(stream, 5), isNotEmpty);
          expect(client.sent.where((r) => r.name == 'main.m3u8' && r.status == 200), hasLength(1));
          expect(await ffmpegStarts() - before, 1);
          await stream.stop();
          await nothingLeft();
        },
        skip: env.containsKey('IMMUCH_LIVE_ABANDON') ? null : 'no IMMUCH_LIVE_ABANDON',
        timeout: const Timeout(Duration(minutes: 10)),
      );
    });
  }
}
