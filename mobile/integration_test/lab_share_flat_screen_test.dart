// Lab test of a folder of a share on the big screen of the Meta Quest (GitHub issue 19), on an emulator of the CI,
// never on a device of the owner. The viewer itself needs Horizon OS and does not run on the emulator: the navigator
// of "View on a big screen" on a photo of a share is made as the photo page makes it (ShareFlatScreenNavigator, the
// rule of shareFlatScreenRequestOf), with a recording ImmersiveApi in place of the headset for what it shows; the
// folder is served by a share inside the app (plain HTTP on the loopback, with Range, as the media bridge serves a
// share), and the reads of the heads of the files, the HTTP client and the decoding of the photos are Android's own.
// Then a folder converted to AI relief in one go: the real ImmersiveApi.makeReliefMap of the app, through Pigeon to
// the Kotlin of the phone flavour, whose headset side answers that this version makes no relief, which stops the batch
// with that reason.
//
//   share-flat-next      next from the first photo: the video and the 360° photo passed over, the last photo on
//                        the big screen, then none after it
//   share-flat-previous  previous: back to the first photo, then none before it; the video never read
//   share-relief-batch   the batch through the platform channel: stopped at 0 of 2 with notInThisVersion, the model
//                        of the batch ended through the channel too
//
// By hand: flutter test integration_test/lab_share_flat_screen_test.dart -d emulator-5554 --flavor phone

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:immich_mobile/domain/models/ai_immersive/stereo_pair_requests.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/services/ai_immersive/relief_batch.dart';
import 'package:immich_mobile/domain/services/network_media.service.dart';
import 'package:immich_mobile/platform/immersive_api.g.dart';
import 'package:immich_mobile/presentation/pages/network/share_flat_screen_navigator.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/immersive_viewer.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:integration_test/integration_test.dart';

import 'test_utils/lab_server.dart';

const _sourceId = 'lab-share';
const _gpano = '<rdf:Description GPano:ProjectionType="equirectangular"/>';

/// A folder of a share served from memory on the loopback, with Range, as the media bridge serves one
class _LabShare {
  _LabShare._(this._server, this.files) {
    _server.listen((request) => unawaited(_answer(request)));
  }

  static Future<_LabShare> start(Map<String, Uint8List> files) async =>
      _LabShare._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), files);

  final HttpServer _server;
  final Map<String, Uint8List> files;
  final read = <String>[];

  Uri urlOf(String name) => Uri.parse('http://127.0.0.1:${_server.port}/token/$_sourceId/Trip/$name');

  Future<void> close() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    final name = request.uri.pathSegments.last;
    final bytes = files[name];
    read.add(name);
    if (bytes == null) {
      response.statusCode = HttpStatus.notFound;
      return response.close();
    }
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    var start = 0;
    var end = bytes.length;
    final range = request.headers.value(HttpHeaders.rangeHeader);
    final match = range == null ? null : RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
    if (match != null) {
      start = math.min(int.parse(match.group(1)!), bytes.length);
      final last = match.group(2)!;
      end = math.min(last.isEmpty ? bytes.length : int.parse(last) + 1, bytes.length);
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-${end - 1}/${bytes.length}');
    }
    response.contentLength = end - start;
    response.add(Uint8List.sublistView(bytes, start, end));
    try {
      await response.close();
    } catch (_) {
      // The client went away
    }
  }
}

/// The headset of the test: every photo asked for is shown
class _RecordingImmersiveApi extends ImmersiveApi {
  final shown = <({String url, String? stereoPair})>[];

  @override
  Future<bool> showAdjacent(
    int requestId,
    String url,
    bool isVideo,
    String title,
    ImmersiveStereoLayout stereoLayout,
    ImmersiveSphereCoverage coverage,
    String? fallbackUrl,
    String? rawProjection,
    String? stereoPair, {
    String? sourceNotice,
    String? sourceRefusal,
    int startPositionMs = 0,
    String? startNotice,
  }) async {
    labLog('Share flat screen: the headset shows $url');
    shown.add((url: url, stereoPair: stereoPair));
    return true;
  }
}

Future<Uint8List> _png(int width, int height) async {
  final image = await createTestImage(width: width, height: height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('the photos of a folder of a share on the big screen, and the folder converted in one go', (
    tester,
  ) async {
    final png = await _png(96, 64);
    final files = {
      'a.png': png,
      'clip.mp4': Uint8List(4096),
      'pano.png': Uint8List.fromList([...png, ...ascii.encode(_gpano)]),
      'b.png': png,
    };
    final share = await _LabShare.start(files);
    final client = http.Client();
    final modified = DateTime.utc(2026, 12, 1, 12);
    NetworkEntry entryOf(String name) => NetworkEntry(
      sourceId: _sourceId,
      path: '/Trip/$name',
      isDirectory: false,
      size: files[name]!.length,
      modified: modified,
    );
    final items = [
      for (final name in ['a.png', 'clip.mp4', 'pano.png', 'b.png']) (entry: entryOf(name), url: share.urlOf(name)),
    ];
    final api = _RecordingImmersiveApi();
    final session = ImmersiveSession();
    var requestId = 0;
    late int openingId;
    Future<bool> request(int step) =>
        session.requestAdjacent(openingId, ++requestId, step, ImmersiveStereoLayout.mono, ImmersiveSphereCoverage.full);
    String lastShown() => Uri.parse(api.shown.last.url).pathSegments.last;
    String? kindOf(String? json) => json == null ? null : (jsonDecode(json) as Map)['kind'] as String?;

    try {
      final start = ImmersiveRequest(
        url: share.urlOf('a.png').toString(),
        isVideo: false,
        title: 'a.png',
        view: stereoPhotoSphereView,
        stereoPair: const StereoPhotoRequest.bigScreen().toImmersiveJson(),
      );
      openingId = session.start(
        ShareFlatScreenNavigator(
          api: api,
          service: NetworkMediaService(),
          client: client,
          items: items,
          index: 0,
          request: start,
          requestOf: (entry, info) => shareFlatScreenRequestOf(entry, info),
        ),
      );

      await labScenario('share-flat-next', () async {
        expect(await request(1), isTrue, reason: 'a photo after a.png');
        expect(lastShown(), 'b.png', reason: 'the video and the 360° photo passed over');
        expect(kindOf(api.shown.last.stereoPair), 'bigScreen');
        expect(await request(1), isFalse, reason: 'nothing after the last photo');
      });

      await labScenario('share-flat-previous', () async {
        expect(await request(-1), isTrue);
        expect(lastShown(), 'a.png');
        expect(await request(-1), isFalse, reason: 'nothing before the first photo');
        expect(share.read, isNot(contains('clip.mp4')), reason: 'the video never read');
        expect(share.read, contains('pano.png'), reason: 'the head of the 360° photo read on the device');
      });

      await labScenario('share-relief-batch', () async {
        final platform = ImmersiveApi();
        final batch = ReliefBatch<String>(
          items: ['a.png', 'b.png'],
          nameOf: (name) => name,
          prepare: (name) async => ReliefBatchPhoto(
            url: share.urlOf(name).toString(),
            request: DepthReliefRequest(
              model: '/data/local/tmp/no-model.tflite',
              modelSize: 4096,
              modelId: 'depth-anything-v2-small@651415f1',
              cacheKey: 'c' * 64,
            ),
          ),
          makeMap: platform.makeReliefMap,
          endMaps: platform.endReliefMaps,
          viewerOpen: () => false,
        );
        final end = await batch.run();
        labLog('Share relief batch on the emulator: $end');
        expect(end.state, ReliefBatchState.stopped);
        expect(end.stopReason, ReliefMapOutcome.notInThisVersion, reason: 'the phone flavour makes no relief');
        expect(end.done, 0);
        await platform.endReliefMaps();
      });
    } finally {
      client.close();
      await share.close();
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
