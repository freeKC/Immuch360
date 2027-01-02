// Whether the server converts videos while they play, in three states: an old server and a read that failed are
// unknown, never off. Read from the public configuration on a server that has it (3.2 and later).

import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:immich_mobile/models/server_info/server_features.model.dart';
import 'package:immich_mobile/providers/server_info.provider.dart';
import 'package:immich_mobile/services/server_info.service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openapi/api.dart';

import '../infrastructure/repository.mock.dart';
import '../service.mocks.dart';

void main() {
  late Map<String, http.Response Function()> answers;
  late List<String> asked;
  late ServerInfoService service;

  setUp(() {
    asked = [];
    final client = ApiClient(basePath: 'http://server/api')
      ..client = MockClient((request) async {
        asked.add(request.url.path);
        return answers[request.url.path]?.call() ?? http.Response('{"message":"Not Found"}', 404);
      });
    final api = MockApiService();
    when(() => api.serverInfoApi).thenReturn(ServerApi(client));
    when(() => api.configPublicApi).thenReturn(ConfigPublicApi(client));
    service = ServerInfoService(api, MockBackupRepository());
  });

  http.Response json(Object body) =>
      http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});

  /// The answer of a 3.4.3 server, [realtime] left out on an older one
  Map<String, Object> features({bool? realtime}) => {
    for (final name in [
      ...['smartSearch', 'facialRecognition', 'duplicateDetection', 'map', 'reverseGeocoding', 'importFaces'],
      ...['sidecar', 'search', 'trash', 'oauth', 'oauthAutoLaunch', 'passwordLogin', 'configFile', 'email', 'ocr'],
      'backups',
    ])
      name: true,
    'realtimeTranscoding': ?realtime,
  };

  http.Response config(bool enabled) => json({
    'ffmpeg': {
      'realtime': {'enabled': enabled},
    },
  });

  for (final enabled in [true, false]) {
    final said = enabled ? RealtimeTranscoding.on : RealtimeTranscoding.off;
    test('a 3.2 server or later, $said', () async {
      answers = {
        '/api/public/config': () => config(enabled),
        '/api/server/features': () => json(features(realtime: !enabled)),
      };
      final read = await service.getServerFeatures();
      expect(read!.realtimeTranscoding, said, reason: 'the endpoint that replaces the other one');
      expect(read.trash, isTrue);
    });

    test('a 3.0 server, $said', () async {
      answers = {'/api/server/features': () => json(features(realtime: enabled))};
      expect((await service.getServerFeatures())!.realtimeTranscoding, said);
    });
  }

  test('a server that does not know the function is unknown, not off', () async {
    answers = {'/api/server/features': () => json(features())};
    final read = await service.getServerFeatures();
    expect(read!.realtimeTranscoding, RealtimeTranscoding.unknown);
    expect(read.passwordLogin, isTrue);
  });

  test('a read that failed is unknown: an error, the sign in page of a proxy, another shape, no network', () async {
    for (final answer in <http.Response Function()>[
      () => http.Response('{}', 500),
      () => http.Response('<html>Sign in</html>', 200),
      () => json({'ffmpeg': <String, Object>{}}),
      () => json(['x']),
      () => throw http.ClientException('no network'),
    ]) {
      answers = {'/api/public/config': answer, '/api/server/features': () => json(features(realtime: true))};
      expect(await service.getRealtimeTranscoding(), RealtimeTranscoding.unknown);
    }
  });

  test('3 s at most', () {
    fakeAsync((time) {
      final api = MockApiService();
      final client = ApiClient(basePath: 'http://server/api')
        ..client = MockClient((_) => Completer<http.Response>().future);
      when(() => api.configPublicApi).thenReturn(ConfigPublicApi(client));
      RealtimeTranscoding? read;
      unawaited(ServerInfoService(api, MockBackupRepository()).getRealtimeTranscoding().then((value) => read = value));
      time.elapse(const Duration(milliseconds: 2900));
      expect(read, isNull);
      time.elapse(const Duration(milliseconds: 200));
      expect(read, RealtimeTranscoding.unknown);
    });
  });

  group('the state of the app', () {
    late ProviderContainer container;
    RealtimeTranscoding known() => container.read(serverInfoProvider).serverFeatures.realtimeTranscoding;

    setUp(() {
      container = ProviderContainer(overrides: [serverInfoServiceProvider.overrideWithValue(service)]);
    });
    tearDown(() => container.dispose());

    test('unknown before the first answer, then what the server said, unknown again once it does not answer', () async {
      expect(known(), RealtimeTranscoding.unknown);
      answers = {
        '/api/public/config': () => config(true),
        '/api/server/features': () => json(features(realtime: true)),
      };
      await container.read(serverInfoProvider.notifier).getServerFeatures();
      expect(known(), RealtimeTranscoding.on);
      answers = {};
      await container.read(serverInfoProvider.notifier).getServerFeatures();
      expect(known(), RealtimeTranscoding.unknown);
      expect(container.read(serverInfoProvider).serverFeatures.smartSearch, isTrue, reason: 'the rest as before');
    });

    test('a fresh read when it matters', () async {
      answers = {'/api/public/config': () => config(false)};
      final notifier = container.read(serverInfoProvider.notifier);
      expect(await notifier.refreshRealtimeTranscoding(), RealtimeTranscoding.off);
      answers = {'/api/public/config': () => config(true)};
      expect(await notifier.refreshRealtimeTranscoding(), RealtimeTranscoding.on);
      expect(known(), RealtimeTranscoding.on);
      expect(asked, everyElement('/api/public/config'));
    });
  });
}
