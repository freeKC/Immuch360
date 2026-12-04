// The video page against a tiny HTTP server standing in for the media bridge: what the video declares comes from it,
// with real range requests. The native players are fakes that record what they are asked to open.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/desktop/video/spherical_start.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/config/viewer_config.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/models/watch_key.dart';
import 'package:immich_mobile/domain/models/watch_progress.dart';
import 'package:immich_mobile/domain/services/network_file_system.dart';
import 'package:immich_mobile/domain/services/network_media.service.dart';
import 'package:immich_mobile/domain/services/raw/raw_video_plan.dart';
import 'package:immich_mobile/domain/services/raw/raw_video_stabilization.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/platform/immersive_api.g.dart';
import 'package:immich_mobile/platform/spatial_video_api.g.dart';
import 'package:immich_mobile/platform/spherical_video_api.g.dart';
import 'package:immich_mobile/presentation/pages/network/network_browser.page.dart';
import 'package:immich_mobile/presentation/pages/network/network_video.page.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/panorama_viewer.widget.dart';
import 'package:immich_mobile/presentation/widgets/network/network_video_controls.widget.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/store.provider.dart';
import 'package:immich_mobile/providers/raw/raw_video.provider.dart';
import 'package:immich_mobile/providers/watch_progress.provider.dart';
import 'package:logging/logging.dart';
import 'package:native_video_player/native_video_player.dart';

import '../../../domain/services/spherical_probe_fixtures.dart';
import '../../../fixtures/raw/insta360.stub.dart';
import '../../../fixtures/raw/insta360_motion_slices.dart';
import '../../../fixtures/watch_progress.fake.dart';
import 'network_viewer_fakes.dart';

class _RecordingSphericalVideoApi extends SphericalVideoApi {
  final List<Map<String, Object?>> opened = [];

  /// The calibration each video was opened with, null for an equirectangular one
  final List<String?> rawProjections = [];

  /// What the player was told of the stabilisation, in order: whether a track comes, then the number of frames of the
  /// table when one came ("track", "no track", "table of N frames")
  final List<String> stabilization = [];

  /// The gyroscope choices the player was told before opening (issue 20)
  final List<bool> motions = [];

  @override
  Future<void> setMotion(bool enabled) async => motions.add(enabled);

  @override
  Future<void> setStabilization(
    String url,
    bool enabled,
    bool hasTrack,
    Int64List? presentationTimesUs,
    Float64List? corrections,
    String? summary,
  ) async {
    stabilization.add(
      presentationTimesUs != null ? 'table of ${presentationTimesUs.length} frames' : (hasTrack ? 'track' : 'no track'),
    );
  }

  @override
  Future<void> open(
    String url,
    Map<String, String> headers,
    String title,
    String? closeLabel,
    String? errorMessage,
    StereoLayout stereoLayout,
    Map<String, String> stereoLabels,
    SphereCoverage coverage,
    String? fallbackUrl,
    String? rawProjection,
  ) async {
    opened.add({'url': url, 'title': title, 'layout': stereoLayout, 'coverage': coverage});
    rawProjections.add(rawProjection);
  }
}

class _RecordingSpatialVideoApi extends SpatialVideoApi {
  _RecordingSpatialVideoApi({this.supported = true});

  final bool supported;
  final List<SpatialOpenRequest> opened = [];

  @override
  Future<SpatialCapabilities> capabilities() async =>
      SpatialCapabilities(supported: supported, frontCamera: supported, cameraPermissionGranted: supported);

  @override
  Future<void> open(SpatialOpenRequest request) async => opened.add(request);
}

class _RecordingImmersiveApi extends ImmersiveApi {
  final List<Map<String, Object?>> opened = [];

  /// Where each media opened was asked to start, in milliseconds
  final List<int> startPositions = [];

  /// The opening ids the viewer was given, which it sends back with its events
  final List<int> openingIds = [];

  /// The stereoPair JSON of each media opened, null for none
  final List<String?> stereoPairs = [];

  @override
  Future<bool> isHorizonOs() async => true;

  @override
  Future<void> open(
    String url,
    Map<String, String> headers,
    bool isVideo,
    String title,
    ImmersiveStereoLayout stereoLayout,
    Map<String, String> stereoLabels,
    ImmersiveSphereCoverage coverage,
    int startPositionMs,
    int openingId,
    String? fallbackUrl,
    String? rawProjection,
    String? stereoPair,
    bool reverseThumbstickTurn,
    bool sharpFlatScreens, {
    String? kiosk,
    String? sourceNotice,
    String? sourceRefusal,
    bool gaussianSplats = true,
    int watchMinDurationMs = -1,
    String? startNotice,
    int slideshowSeconds = 0,
    String slideshowBackground = 'blurred',
    String slideshowTransition = 'crossFade',
  }) async {
    opened.add({'url': url, 'isVideo': isVideo, 'title': title, 'layout': stereoLayout, 'coverage': coverage});
    startPositions.add(startPositionMs);
    openingIds.add(openingId);
    stereoPairs.add(stereoPair);
  }

  /// What the viewer was asked to show in place, for previous and next
  final List<Map<String, Object?>> shown = [];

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
    shown.add({'url': url, 'isVideo': isVideo, 'title': title, 'layout': stereoLayout, 'coverage': coverage});
    return true;
  }
}

/// Records what the page asks of its player, which has no native player behind it here
class _RecordingVideoPlayer extends VideoPlayerNotifier {
  _RecordingVideoPlayer(this.calls, {VideoPlayerState? initial}) {
    if (initial != null) {
      state = initial;
    }
  }

  final List<String> calls;

  @override
  Future<void> suspendForExternalPlayer() async => calls.add('suspend');

  @override
  Future<void> resumeAfterExternalPlayer() async => calls.add('resume');

  @override
  Future<void> resumeAfterExternalPlayerAt(Duration position, {required bool play}) async =>
      calls.add('resume at ${position.inMilliseconds} ${play ? 'playing' : 'paused'}');
}

const _source = NetworkSource(id: 'nas', type: NetworkSourceType.smb, name: 'Home NAS', host: 'nas', share: 'media');

/// A share over HTTP whose server answered a range request with the whole file (see NetworkRangeReads)
class _WholeFileMemoryShare extends MemoryShare implements NetworkRangeReads {
  _WholeFileMemoryShare(super.source, {super.files});

  @override
  bool? get supportsRanges => false;
}

/// A share whose server keeps where its user stopped (a Jellyfin server): the reports it got
class _ReportingShare extends MemoryShare implements NetworkPlaybackReports {
  _ReportingShare(super.source, {super.files});

  final reports = <String>[];

  @override
  Future<void> playbackStarted(String path, Duration position, {bool converted = false}) async =>
      reports.add('start $path');

  @override
  Future<void> playbackProgress(String path, Duration position, {bool paused = false}) async =>
      reports.add('progress${paused ? ' paused' : ''}');

  @override
  Future<void> playbackStopped(String path, Duration position) async => reports.add('stopped ${position.inMinutes}');
}

void main() {
  late Drift db;
  late StoreService store;
  late MemoryShare share;
  late TestMediaServer server;
  late _RecordingSphericalVideoApi sphericalApi;
  late _RecordingSpatialVideoApi spatialApi;
  late _RecordingImmersiveApi immersiveApi;
  late List<String> playerCalls;
  HttpOverrides? previousOverrides;

  final mono360 = mp4File(
    mp4Moov([
      mp4VideoTrack([mp4Sv3dEquirectangular()]),
      mp4AudioTrack(),
    ]),
    moovAtEnd: true,
  );
  final stereo360 = mp4File(
    mp4Moov([
      mp4VideoTrack([mp4St3d(1), mp4Sv3dEquirectangular()]),
    ]),
  );
  final flat = mp4File(mp4Moov([mp4VideoTrack(const []), mp4AudioTrack()]));
  // Raw X3 videos: both lenses side by side, with the trailer of the camera; one lens, a file of a split recording
  final rawSideBySide = insta360File([
    insta360Record(1, x3Metadata(), format: 1),
  ], body: mp4File(mp4Moov([mp4VideoTrack(const [], width: 5760, height: 2880)])));
  final rawOneLens = mp4File(mp4Moov([mp4VideoTrack(const [], width: 2880, height: 2880)]));
  // The first lens file of a split pair: the trailer of the camera is on it only
  final rawFirstLens = insta360File([insta360Record(1, x3Metadata(), format: 1)], body: rawOneLens);
  // An X3 ride with its motion: the frames and the gyroscope of the real X3 slice in the trailer, beside the calibration
  final rawRide = insta360File([
    insta360Record(4, insta360X3MotionSlice.frames),
    insta360Record(3, insta360X3MotionSlice.imu),
    insta360Record(1, [...x3Metadata(), ...pbVarintField(24, insta360X3MotionSlice.firstFrameTimestamp)], format: 1),
  ], body: mp4File(mp4Moov([mp4VideoTrack(const [], width: 5760, height: 2880)])));

  setUpAll(() async {
    // Real HTTP to the test server: the widget tests answer every request with an error otherwise
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    share = MemoryShare(_source);
    server = await TestMediaServer.start(share);
  });

  tearDownAll(() async {
    await server.close();
    HttpOverrides.global = previousOverrides;
  });

  setUp(() async {
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    store = await StoreService.create(storeRepository: StoreRepository(db), listenUpdates: false);
    await store.put(StoreKey.networkSources, NetworkSource.encodeList(const [_source]));
    share = MemoryShare(
      _source,
      files: {
        '/trip360.mp4': mono360,
        '/stereo360.mp4': stereo360,
        '/movie_sbs.mp4': flat,
        '/holiday.mp4': flat,
        '/VID_20240908_00_002.insv': rawSideBySide,
        '/VID_20240908_10_003.insv': rawOneLens,
        '/VID_20240908_00_004.insv': rawFirstLens,
        '/VID_20240908_10_004.insv': rawOneLens,
        '/VID_20240414_00_027.insv': rawRide,
      },
    );
    // The folder of the files, where the other file of a split pair is looked for
    share.folders['/'] = [for (final path in share.files.keys) share.file(path)];
    server.share = share;
    server.requests.clear();
    // The native video view: created, with nothing behind it
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
      return switch (call.method) {
        'create' => 0,
        'resize' => {'width': (call.arguments as Map)['width'], 'height': (call.arguments as Map)['height']},
        _ => null,
      };
    });
    // The page player keeps the screen on while it plays, and lets it go when it is disposed
    messenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
    );
    sphericalApi = _RecordingSphericalVideoApi();
    spatialApi = _RecordingSpatialVideoApi();
    immersiveApi = _RecordingImmersiveApi();
    playerCalls = [];
  });

  tearDown(() async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    messenger.setMockMessageHandler('dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle', null);
    await store.dispose();
    await db.close();
  });

  Future<void> pumpVideoPage(
    WidgetTester tester,
    String path, {
    bool isHorizonOs = false,
    bool spatial25d = true,
    bool flat3dByName = true,
    _RecordingSpatialVideoApi? spatial,
    NetworkFolderMedia? folder,
    VideoPlayerState? playerState,
    bool twoStreams = true,
    bool recordPlayer = true,
    bool stabilization = false,
    List<Override> extra = const [],
  }) async {
    await pumpNetworkRouter(
      tester,
      home: NetworkVideoPage(sourceId: _source.id, path: path, folder: folder),
      settle: false,
      overrides: [
        storeServiceProvider.overrideWithValue(store),
        overrideConnections((ref) => FakeConnections(ref, share, baseUrl: server.baseUrl)),
        appConfigProvider.overrideWithValue(
          AppConfig(
            viewer: ViewerConfig(spatial25d: spatial25d, flat3dByName: flat3dByName),
          ),
        ),
        isHorizonOsProvider.overrideWith((ref) async => isHorizonOs),
        panorama360VideoSupportedProvider.overrideWithValue(true),
        sphericalVideoApiProvider.overrideWithValue(sphericalApi),
        spatialVideoApiProvider.overrideWithValue(spatial ?? spatialApi),
        immersiveApiProvider.overrideWithValue(immersiveApi),
        if (recordPlayer)
          videoPlayerProvider(
            'network:nas:$path',
          ).overrideWith((ref) => _RecordingVideoPlayer(playerCalls, initial: playerState)),
        ...extra,
        // A fresh cache per test
        networkMediaServiceProvider.overrideWith((ref) => NetworkMediaService()),
        // The players of the phones and the headset play two streams; the test runs on neither
        rawVideoPlaybackSupportProvider.overrideWithValue(RawVideoPlaybackSupport(twoStreams: twoStreams)),
        videoStabilizationSupportedProvider.overrideWithValue(stabilization),
        // Built in place: the widget tests run no isolate
        rawStabilizationBuilderProvider.overrideWithValue(buildRawStabilization),
      ],
    );
  }

  /// Waits until what the video declares was read through the server
  Future<void> pumpUntilDetected(WidgetTester tester) async {
    // What the file declares is read once the native player is ready, or a second after the load without one, as here
    bool pending() {
      final pages = find.byType(NetworkVideoPage).evaluate();
      return pages.isNotEmpty &&
          (pages.single as StatefulElement).state is NetworkVideoPageState &&
          ((pages.single as StatefulElement).state as NetworkVideoPageState).detectPending;
    }

    await pumpRealIo(tester, pending);
    await tester.pump(NetworkVideoPageState.detectWithoutPlayer);
    await pumpRealIo(tester, () => server.requests.any((request) => request.range != null));
    // The probe reads a few ranges, then the page follows
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
  }

  /// The loading spinner turns as long as no native player is ready, which never comes here: no pumpAndSettle
  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> openMenuItem(WidgetTester tester, String label) async {
    await openMenu(tester);
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('plays the video from the media bridge, with play and seek controls', (tester) async {
    await pumpVideoPage(tester, '/holiday.mp4');
    await pumpUntilDetected(tester);

    final page = tester.state<NetworkVideoPageState>(find.byType(NetworkVideoPage));
    final source = await page.videoSource;
    expect(source?.type, VideoSourceType.network);
    expect(source?.path, server.urlOf('/holiday.mp4').toString());
    expect(find.text('holiday.mp4'), findsOneWidget);
    expect(find.byType(NetworkVideoControls), findsOneWidget);
    expect(find.byTooltip('Play'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('Buffering…'), findsOneWidget, reason: 'no native player gets ready here');

    await endRealIo(tester);
  });

  testWidgets('a film a media server titles shows its title in the bar rather than its file name', (tester) async {
    share.titles['/holiday.mp4'] = 'A Holiday Film';
    await pumpVideoPage(tester, '/holiday.mp4');
    await pumpUntilDetected(tester);

    expect(find.text('A Holiday Film'), findsOneWidget);
    expect(find.text('holiday.mp4'), findsNothing);

    await endRealIo(tester);
  });

  testWidgets('a file the player does not recognize as a video: a sentence, and what the bridge sent in the logs', (
    tester,
  ) async {
    // The native views made, by id
    final views = <int>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (call) async {
        if (call.method == 'create') {
          views.add((call.arguments as Map)['id'] as int);
          return 0;
        }
        if (call.method == 'resize') {
          return {'width': (call.arguments as Map)['width'], 'height': (call.arguments as Map)['height']};
        }
        return null;
      },
    );
    // The tests run with the logs off
    final logs = <String>[];
    final level = Logger.root.level;
    Logger.root.level = Level.INFO;
    final subscription = Logger.root.onRecord.listen((record) => logs.add(record.message));
    addTearDown(() async {
      Logger.root.level = level;
      await subscription.cancel();
    });
    await pumpVideoPage(tester, '/holiday.mp4');
    await pumpUntilDetected(tester);
    expect(views, isNotEmpty);

    // What Media3 says when no extractor reads the bytes it got
    const media3 =
        'None of the available extractors (f, b, b, d, h, l, a, B, d, G, d, a, c, d, b, a, a, a, a, b, a) could read '
        'the stream.{contentIsMalformed=false, dataType=1} sniff failures: [NoDeclaredBrand, NoDeclaredBrand]';
    await tester.runAsync(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        'me.albemala.native_video_player.api.${views.last}',
        const StandardMethodCodec().encodeMethodCall(const MethodCall('onError', media3)),
        (_) {},
      ),
    );
    await pumpRealIo(tester, () => logs.any((line) => line.contains('first bytes sent')));

    expect(find.textContaining('does not recognize it as a video'), findsOneWidget);
    expect(find.textContaining('extractors'), findsNothing);
    final head = flat.sublist(0, 16).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(' ');
    expect(
      logs,
      contains(
        'The player does not recognize holiday.mp4 as a video: smb share, listed as video/mp4, ${flat.length} bytes, '
        'first bytes sent: $head',
      ),
    );

    await endRealIo(tester);
  });

  test('the report of a file the player does not recognize tells an empty answer and an unreadable one', () {
    const entry = NetworkEntry(sourceId: 'nas', path: '/film.mkv', isDirectory: false, size: 0);
    expect(
      unrecognizedVideoReport(name: 'film.mkv', shareType: NetworkSourceType.dlna, entry: entry, head: Uint8List(0)),
      'The player does not recognize film.mkv as a video: dlna share, listed as video/x-matroska, 0 bytes, '
      'first bytes sent: none',
    );
    expect(
      unrecognizedVideoReport(name: 'film.mkv', shareType: NetworkSourceType.webdav, entry: entry, head: null),
      endsWith('first bytes sent: not readable'),
    );
    expect(isUnrecognizedVideoError('Source error: HTTP 404'), isFalse);
  });

  testWidgets('opens a video that declares 360° in the native 360° player, from the media bridge', (tester) async {
    await pumpVideoPage(tester, '/trip360.mp4');
    await pumpUntilDetected(tester);

    expect(find.byTooltip('360°'), findsOneWidget);
    expect(find.byTooltip('Spatial 2.5D'), findsNothing, reason: 'a mono 360° video');

    await tester.tap(find.byTooltip('360°'));
    await tester.pump();
    await tester.pump();

    expect(sphericalApi.opened, [
      {
        'url': server.urlOf('/trip360.mp4').toString(),
        'title': 'trip360.mp4',
        'layout': StereoLayout.mono,
        'coverage': SphereCoverage.full,
      },
    ]);
    // The gyroscope off, the default of the 360° viewers, told before the player opened (issue 20)
    expect(sphericalApi.motions, [false]);
    expect(playerCalls, ['suspend'], reason: 'the page player stops meanwhile');

    await endRealIo(tester);
  });

  // Queue of desktop build 39: the 360° player of a computer started the video again from 0:00. A share's video
  // carries on from where its page plays it, as the library's viewer does, from the start once it ended
  for (final (status, expected) in [
    (VideoPlaybackStatus.playing, 12000),
    (VideoPlaybackStatus.paused, 12000),
    (VideoPlaybackStatus.completed, 0),
  ]) {
    testWidgets('a video of a share ${status.name} carries on in the 360° player from where the page was', (
      tester,
    ) async {
      SphericalStarts.instance.take('');
      await pumpVideoPage(
        tester,
        '/trip360.mp4',
        playerState: VideoPlayerState(
          position: const Duration(seconds: 12),
          duration: const Duration(minutes: 1),
          status: status,
        ),
      );
      await pumpUntilDetected(tester);

      await tester.tap(find.byTooltip('360°'));
      await tester.pump();
      await tester.pump();

      expect(sphericalApi.opened, hasLength(1));
      final url = server.urlOf('/trip360.mp4').toString();
      expect(SphericalStarts.instance.take(url)?.inMilliseconds, expected);

      await endRealIo(tester);
    });
  }

  testWidgets('opens a raw Insta360 video in the native 360° player with the calibration of its trailer', (
    tester,
  ) async {
    await pumpVideoPage(tester, '/VID_20240908_00_002.insv');
    await pumpUntilDetected(tester);

    expect(find.byTooltip('Spatial 2.5D'), findsNothing, reason: 'two lenses side by side are no 3D layout');
    await tester.tap(find.byTooltip('360°'));
    for (var i = 0; i < 10 && sphericalApi.opened.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }

    expect(sphericalApi.opened.single['layout'], StereoLayout.mono);
    expect(sphericalApi.opened.single['coverage'], SphereCoverage.full);
    final json = jsonDecode(sphericalApi.rawProjections.single!) as Map;
    expect((json['version'], json['layout']), (2, 'sideBySide'));
    expect((json['frameWidth'], json['frameHeight']), (5760, 2880));
    expect(((json['lenses'] as List).first as Map)['fx'], closeTo(4627.54, 1e-6), reason: 'read from the share');

    await endRealIo(tester);
  });

  /// Taps the 360° button, and waits for the plan of a raw video, which reads the share, then for its outcome
  Future<void> tapRaw360(WidgetTester tester, bool Function() done) async {
    await tester.tap(find.byTooltip('360°'));
    for (var i = 0; i < 50 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
  }

  testWidgets('opens a file of a split pair with the other file of its folder, from the media bridge', (tester) async {
    await pumpVideoPage(tester, '/VID_20240908_10_004.insv');
    await pumpUntilDetected(tester);

    await tapRaw360(tester, () => sphericalApi.opened.isNotEmpty);

    expect(sphericalApi.opened.single['url'], server.urlOf('/VID_20240908_10_004.insv').toString());
    final json = jsonDecode(sphericalApi.rawProjections.single!) as Map;
    expect((json['version'], json['layout'], json['trackOrderSource']), (2, 'twoFiles', 'fileName'));
    expect(json['secondUrl'], server.urlOf('/VID_20240908_00_004.insv').toString());
    expect((json['frameWidth'], json['frameHeight']), (5760, 2880));
    expect(json['trackOrder'], [1, 0]);
    expect(json['calibrationSource'], 'file', reason: 'the trailer of the first lens file');
    expect(playerCalls, ['suspend']);

    await endRealIo(tester);
  });

  group('the stabilisation of a raw video of the share', () {
    Future<void> openRide(WidgetTester tester) async {
      await pumpVideoPage(tester, '/VID_20240414_00_027.insv', stabilization: true);
      await pumpUntilDetected(tester);
      await tapRaw360(tester, () => sphericalApi.opened.isNotEmpty);
      // The table is built once the player opened
      for (var i = 0; i < 50 && sphericalApi.stabilization.length < 2; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
    }

    testWidgets('opens at once with the switch, then hands the table of the gyroscope read from the share', (
      tester,
    ) async {
      await openRide(tester);

      expect(sphericalApi.opened.single['url'], server.urlOf('/VID_20240414_00_027.insv').toString());
      expect(sphericalApi.stabilization, hasLength(2));
      expect(sphericalApi.stabilization.first, 'track');
      expect(sphericalApi.stabilization.last, matches(RegExp(r'^table of [1-9]\d* frames$')));
      expect(playerCalls, ['suspend']);

      await endRealIo(tester);
    });

    testWidgets('a share that answers ranges with the whole file gives no table, and the switch never shows', (
      tester,
    ) async {
      share = _WholeFileMemoryShare(_source, files: share.files)..folders['/'] = share.folders['/']!;
      server.share = share;
      await openRide(tester);

      expect(sphericalApi.opened, hasLength(1), reason: 'the video plays all the same');
      expect(sphericalApi.stabilization, ['no track']);

      await endRealIo(tester);
    });
  });

  testWidgets('says which file of a split pair is missing next to it', (tester) async {
    await pumpVideoPage(tester, '/VID_20240908_10_003.insv');
    await pumpUntilDetected(tester);

    final message = find.text(
      'This recording is split in two files, one per lens, and VID_20240908_00_003.insv was not found next to it. '
      'Keep both files together (same folder, or both on the server), or export the video from the camera app.',
    );
    await tapRaw360(tester, () => message.evaluate().isNotEmpty);

    expect(message, findsOneWidget);
    expect(sphericalApi.opened, isEmpty);
    expect(playerCalls, isEmpty);

    await endRealIo(tester);
  });

  testWidgets('says that the app cannot stitch two streams where the player does not play them', (tester) async {
    await pumpVideoPage(tester, '/VID_20240908_10_004.insv', twoStreams: false);
    await pumpUntilDetected(tester);

    final message = find.text(
      'The app cannot stitch this raw video yet. Export it from the camera app to watch it in 360°.',
    );
    await tapRaw360(tester, () => message.evaluate().isNotEmpty);

    expect(message, findsOneWidget);
    expect(sphericalApi.opened, isEmpty);

    await endRealIo(tester);
  });

  testWidgets('opens a stereoscopic 360° video with its layout, in 360° or in the Spatial 2.5D player', (tester) async {
    await pumpVideoPage(tester, '/stereo360.mp4');
    await pumpUntilDetected(tester);

    await tester.tap(find.byTooltip('360°'));
    await tester.pump();
    await tester.pump();
    expect(sphericalApi.opened.single['layout'], StereoLayout.topBottom);

    await tester.tap(find.byTooltip('Spatial 2.5D'));
    await tester.pump();
    await tester.pump();

    final request = spatialApi.opened.single;
    expect(request.url, server.urlOf('/stereo360.mp4').toString());
    expect(request.title, 'stereo360.mp4');
    expect(request.projection, SpatialProjection.equirectangular);
    expect(request.layout, SpatialStereoLayout.auto, reason: 'the file declares its layout, which the player reads');
    expect(request.startPositionMs, 0);
    expect(request.autoplay, isFalse);

    await endRealIo(tester);
  });

  testWidgets('a flat video named side by side opens in the Spatial 2.5D player, and takes the video back after', (
    tester,
  ) async {
    await pumpVideoPage(tester, '/movie_sbs.mp4');
    await pumpUntilDetected(tester);

    expect(find.byTooltip('360°'), findsNothing);
    await tester.tap(find.byTooltip('Spatial 2.5D'));
    await tester.pump();
    await tester.pump();

    final request = spatialApi.opened.single;
    expect(request.projection, SpatialProjection.flat);
    expect(request.layout, SpatialStereoLayout.sideBySide);
    expect(playerCalls, ['suspend']);

    // The native player closes: it calls the Flutter API it was given
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'dev.flutter.pigeon.immich_mobile.SpatialVideoEvents.closed',
      SpatialVideoEvents.pigeonChannelCodec.encodeMessage(<Object?>[
        42000,
        true,
        SpatialStereoLayout.sideBySide,
        SpatialProjection.flat,
      ]),
      (_) {},
    );
    await tester.pump();

    expect(playerCalls, ['suspend', 'resume at 42000 playing']);

    await endRealIo(tester);
  });

  testWidgets('offers any video as 360° and in the Spatial 2.5D player from the menu', (tester) async {
    await pumpVideoPage(tester, '/holiday.mp4');
    await pumpUntilDetected(tester);

    expect(find.byTooltip('360°'), findsNothing);
    expect(find.byTooltip('Spatial 2.5D'), findsNothing);

    await openMenuItem(tester, 'View as 360°');
    expect(sphericalApi.opened.single['coverage'], SphereCoverage.full);

    await openMenuItem(tester, 'Spatial 2.5D');
    expect(spatialApi.opened.single.layout, SpatialStereoLayout.auto);

    await endRealIo(tester);
  });

  testWidgets('without the Spatial 2.5D setting, offers no Spatial player', (tester) async {
    await pumpVideoPage(tester, '/movie_sbs.mp4', spatial25d: false);
    await pumpUntilDetected(tester);

    expect(find.byTooltip('Spatial 2.5D'), findsNothing);
    await openMenu(tester);
    expect(find.text('Spatial 2.5D'), findsNothing);
    expect(find.text('View as 360°'), findsOneWidget);

    await endRealIo(tester);
  });

  testWidgets('tells when the Spatial 2.5D player does not run here, and keeps playing', (tester) async {
    await pumpVideoPage(tester, '/movie_sbs.mp4', spatial: _RecordingSpatialVideoApi(supported: false));
    await pumpUntilDetected(tester);

    await tester.tap(find.byTooltip('Spatial 2.5D'));
    await tester.pump();
    await tester.pump();

    expect(find.text('Spatial 2.5D is not available on this device'), findsOneWidget);
    expect(playerCalls, isEmpty);

    await endRealIo(tester);
  });

  testWidgets('on a Meta Quest, opens a 360° video in the immersive viewer, and offers no Spatial player', (
    tester,
  ) async {
    await pumpVideoPage(tester, '/stereo360.mp4', isHorizonOs: true);
    await pumpUntilDetected(tester);

    expect(find.byTooltip('Spatial 2.5D'), findsNothing);
    await tester.tap(find.byTooltip('360°'));
    await tester.pump();
    await tester.pump();

    expect(sphericalApi.opened, isEmpty);
    expect(immersiveApi.opened, [
      {
        'url': server.urlOf('/stereo360.mp4').toString(),
        'isVideo': true,
        'title': 'stereo360.mp4',
        'layout': ImmersiveStereoLayout.topBottom,
        'coverage': ImmersiveSphereCoverage.full,
      },
    ]);
    expect(playerCalls, ['suspend']);

    await endRealIo(tester);
  });

  testWidgets('on a Meta Quest, the immersive viewer carries on from the page player, goes through the 360° videos of '
      'the folder, and gives the video back where it stopped', (tester) async {
    final entries = [
      for (final path in ['/holiday.mp4', '/trip360.mp4', '/movie_sbs.mp4', '/stereo360.mp4']) share.file(path),
    ];
    final folder = NetworkFolderMedia(
      entries: entries,
      urls: {for (final entry in entries) entry.path: server.urlOf(entry.path)},
      index: 1,
    );
    await pumpVideoPage(
      tester,
      '/trip360.mp4',
      isHorizonOs: true,
      folder: folder,
      playerState: const VideoPlayerState(
        position: Duration(seconds: 12),
        duration: Duration(minutes: 1),
        status: VideoPlaybackStatus.playing,
      ),
    );
    await pumpUntilDetected(tester);
    await tester.tap(find.byTooltip('360°'));
    await tester.pump();
    await tester.pump();

    expect(immersiveApi.opened.single['url'], server.urlOf('/trip360.mp4').toString());
    expect(immersiveApi.startPositions, [12000]);

    // The headset asks for the next media, then the previous one
    final session = ProviderScope.containerOf(
      tester.element(find.byType(NetworkVideoPage)),
    ).read(immersiveSessionProvider);
    final openingId = immersiveApi.openingIds.single;
    var requestId = 0;
    Future<bool?> request(int step) async {
      bool? shown;
      unawaited(
        session
            .requestAdjacent(openingId, ++requestId, step, ImmersiveStereoLayout.mono, ImmersiveSphereCoverage.full)
            .then((result) => shown = result),
      );
      await pumpRealIo(tester, () => shown != null);
      return shown;
    }

    expect(await request(1), isTrue);
    expect(immersiveApi.shown.last['url'], server.urlOf('/stereo360.mp4').toString(), reason: 'a flat video between');
    expect(immersiveApi.shown.last['layout'], ImmersiveStereoLayout.topBottom);
    expect(await request(1), isFalse);
    expect(await request(-1), isTrue);
    expect(immersiveApi.shown.last['url'], server.urlOf('/trip360.mp4').toString());
    expect(immersiveApi.opened, hasLength(1), reason: 'navigation never starts the viewer');

    // A closing of another opening, a viewer gone long ago, leaves the page player alone
    session.closed(
      openingId - 1,
      server.urlOf('/trip360.mp4').toString(),
      ImmersiveStereoLayout.mono,
      ImmersiveSphereCoverage.full,
      5000,
    );
    expect(playerCalls, ['suspend']);

    session.closed(
      openingId,
      server.urlOf('/trip360.mp4').toString(),
      ImmersiveStereoLayout.mono,
      ImmersiveSphereCoverage.full,
      30000,
    );
    expect(playerCalls, ['suspend', 'resume at 30000 paused']);

    await endRealIo(tester);
  });

  group('flat 3D videos told by their file name, on a Meta Quest', () {
    final view3dButton = find.byKey(const Key('apple_spatial_view_3d'));

    testWidgets('"View in 3D" opens one on the flat video screen, alone, and gives the video back where it stopped', (
      tester,
    ) async {
      await pumpVideoPage(
        tester,
        '/movie_sbs.mp4',
        isHorizonOs: true,
        playerState: const VideoPlayerState(
          position: Duration(seconds: 12),
          duration: Duration(minutes: 1),
          status: VideoPlaybackStatus.playing,
        ),
      );
      await pumpUntilDetected(tester);

      expect(view3dButton, findsOneWidget);
      expect(find.byTooltip('View in 3D'), findsOneWidget);
      expect(find.byTooltip('360°'), findsNothing, reason: 'no 360° video');
      await tester.tap(view3dButton);
      await tester.pump();
      await tester.pump();

      expect(immersiveApi.opened.single['url'], server.urlOf('/movie_sbs.mp4').toString());
      expect(immersiveApi.opened.single['isVideo'], isTrue);
      // The frame size comes from the native player, which does not run here: the eyes as the name says
      expect(jsonDecode(immersiveApi.stereoPairs.single!), {'kind': 'flat3d', 'version': 1, 'format': 'sbs'});
      expect(immersiveApi.startPositions, [12000]);
      expect(playerCalls, ['suspend']);

      // Previous and next find nothing from it
      final session = ProviderScope.containerOf(
        tester.element(find.byType(NetworkVideoPage)),
      ).read(immersiveSessionProvider);
      final openingId = immersiveApi.openingIds.single;
      expect(
        await session.requestAdjacent(openingId, 1, 1, ImmersiveStereoLayout.mono, ImmersiveSphereCoverage.full),
        isFalse,
      );

      session.closed(
        openingId,
        server.urlOf('/movie_sbs.mp4').toString(),
        ImmersiveStereoLayout.mono,
        ImmersiveSphereCoverage.full,
        30000,
      );
      expect(playerCalls, ['suspend', 'resume at 30000 paused']);

      await endRealIo(tester);
    });

    testWidgets('a video named top and bottom gets it too', (tester) async {
      share.files['/clip_OU.mp4'] = share.files['/movie_sbs.mp4']!;
      await pumpVideoPage(tester, '/clip_OU.mp4', isHorizonOs: true);
      await pumpUntilDetected(tester);

      await tester.tap(view3dButton);
      await tester.pump();
      await tester.pump();

      expect(jsonDecode(immersiveApi.stereoPairs.single!), {'kind': 'flat3d', 'version': 1, 'format': 'tb'});

      await endRealIo(tester);
    });

    testWidgets('none with the experimental switch off', (tester) async {
      await pumpVideoPage(tester, '/movie_sbs.mp4', isHorizonOs: true, flat3dByName: false);
      await pumpUntilDetected(tester);

      expect(view3dButton, findsNothing);

      await endRealIo(tester);
    });

    testWidgets('none on a phone, which keeps its Spatial 2.5D player', (tester) async {
      await pumpVideoPage(tester, '/movie_sbs.mp4');
      await pumpUntilDetected(tester);

      expect(view3dButton, findsNothing);
      expect(find.byTooltip('Spatial 2.5D'), findsOneWidget);

      await endRealIo(tester);
    });

    testWidgets('none for a video named for 360°, which keeps the sphere', (tester) async {
      share.files['/trip_360_SBS.mp4'] = share.files['/movie_sbs.mp4']!;
      await pumpVideoPage(tester, '/trip_360_SBS.mp4', isHorizonOs: true);
      await pumpUntilDetected(tester);

      expect(view3dButton, findsNothing);

      await endRealIo(tester);
    });
  });

  testWidgets('tells why the video could not be opened, and tries again', (tester) async {
    share.error = const NetworkFileSystemException('nas does not answer');
    await pumpVideoPage(tester, '/holiday.mp4');
    await pumpRealIo(tester, () => find.textContaining('Could not open this file').evaluate().isNotEmpty);

    expect(find.text('Could not open this file: nas does not answer'), findsOneWidget);
    final page = tester.state<NetworkVideoPageState>(find.byType(NetworkVideoPage));
    expect(await page.videoSource, isNull);

    share.error = null;
    await tester.tap(find.text('Retry'));
    await pumpUntilDetected(tester);

    expect(find.textContaining('Could not open this file'), findsNothing);
    expect((await page.videoSource)?.path, server.urlOf('/holiday.mp4').toString());

    await endRealIo(tester);
  });

  group('the watch progress of a film of a share', () {
    const minute = 60000;
    const film = Duration(minutes: 100);
    late MemoryWatchRows database;
    late FakeNativePlayer native;
    // The key the page keeps the film under: its share and its path
    const key = WatchKey('share:nas:/holiday.mp4');

    setUp(() {
      // No platform view is ever made, so that no native controller of the plugin takes the page: the fake of the test
      // does (see pumpFilm)
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (call) => call.method == 'create' ? Completer<Object?>().future : Future<Object?>.value(),
      );
    });

    WatchProgress row(int minutes, {bool watched = false}) => WatchProgress(
      key: key.key,
      position: Duration(minutes: minutes),
      duration: film,
      watched: watched,
      updatedAt: DateTime.utc(2026, 10, 31, 9),
    );

    /// The page of the film with [rows], its native player attached once the video is had
    Future<void> pumpFilm(WidgetTester tester, List<WatchProgress> rows) async {
      database = MemoryWatchRows(rows);
      native = FakeNativePlayer(durationMs: film.inMilliseconds);
      await pumpVideoPage(
        tester,
        '/holiday.mp4',
        recordPlayer: false,
        extra: [watchProgressRepositoryProvider.overrideWithValue(database)],
      );
      await pumpUntilDetected(tester);
      final page = tester.state<NetworkVideoPageState>(find.byType(NetworkVideoPage));
      await page.videoSource;
      page.attachController(native);
      await pumpRealIo(tester, () => native.calls.contains('load'));
    }

    testWidgets('a media server that keeps the place hears the start, a pause and the stop; a share does not', (
      tester,
    ) async {
      final reporting = _ReportingShare(_source, files: share.files);
      share = reporting;
      await pumpFilm(tester, [row(42)]);
      native.ready();
      await tester.pump();
      await tester.pump();
      native.moveTo(43 * minute);
      await tester.pump();
      expect(reporting.reports, ['start /holiday.mp4']);
      await native.pause();
      await tester.pump();
      await tester.pump();
      expect(reporting.reports.last, 'progress paused');
      await endRealIo(tester);
      expect(reporting.reports.last, 'stopped 43');
    });

    testWidgets('resumes where it was left once ready, plays on, and says so for a few seconds', (tester) async {
      await pumpFilm(tester, [row(42)]);
      // A share that tells no duration: Looping holds until the player tells it. The film loads at its place
      expect(native.calls, ['load at ${42 * minute}', 'loop true']);

      native.ready();
      await tester.pump();
      await tester.pump();
      expect(native.calls.sublist(2), [
        'loop false',
        'play',
      ], reason: 'a film plays once whatever Looping says, from where it was left, with no seek');

      native.moveTo(42 * minute + 400);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Resumed at 42:00'), findsOneWidget);

      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Resumed at 42:00'), findsNothing);

      await endRealIo(tester);
    });

    group('its link (31 October 2026)', () {
      const deadLink = NativeVideoLink(waiting: true, sinceProgressMs: 30000, network: true);

      testWidgets('a share that stops sending is said where Buffering is, and goes once the share answers', (
        tester,
      ) async {
        await pumpFilm(tester, []);
        native.ready();
        await tester.pump();
        await tester.pump();
        native.moveTo(60000);
        await tester.pump();
        // Media3 waits for media as the share falls silent
        native.onLinkChanged.value = const NativeVideoLink(waiting: true, sinceProgressMs: 500, network: true);
        await tester.pump();
        native.onLinkChanged.value = deadLink;
        await tester.pump();

        expect(find.text('The share stopped sending this video'), findsOneWidget);
        expect(find.text('It plays on as soon as the share answers'), findsOneWidget);
        expect(
          find.textContaining('Could not open this file'),
          findsNothing,
          reason: 'no error: it plays on by itself',
        );

        // S2 of 31 October: the film played on under a sticky error until Retry. Here the bytes come back and it moves
        native.onLinkChanged.value = const NativeVideoLink(waiting: true, sinceProgressMs: 100, network: true);
        await tester.pump();
        native.moveTo(61000);
        await tester.pump();
        expect(find.text('The share stopped sending this video'), findsNothing);
        expect(find.byKey(const Key('network_video_buffering')), findsNothing);
        expect(native.calls.where((call) => call.startsWith('load')), hasLength(1), reason: 'nothing loaded again');

        await endRealIo(tester);
      });

      // Review of 14 November 2026: on a phone the controls stayed for ever over a film that stalls every few
      // seconds (each change of status started the 5 s again, and a phone kept them while it waits), their time bar
      // rebuilt on the main thread that also runs the media bridge
      testWidgets('on a phone the controls hide over a film that plays 3 s and waits 3 s in turn', (tester) async {
        await pumpFilm(tester, []);
        native.ready();
        await tester.pump();
        await tester.pump();
        expect(find.byType(NetworkVideoControls), findsOneWidget);

        var at = 0;
        final statuses = <VideoPlaybackStatus>{};
        for (var cycle = 0; cycle < 4; cycle++) {
          for (var i = 0; i < 30; i++) {
            at += 100;
            native.moveTo(at);
            await tester.pump(const Duration(milliseconds: 100));
          }
          statuses.add(
            ProviderScope.containerOf(
              tester.element(find.byType(NetworkVideoPage)),
            ).read(videoPlayerProvider('network:nas:/holiday.mp4')).status,
          );
          // The share stalls: the position stands still for 3 s
          for (var i = 0; i < 30; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          statuses.add(
            ProviderScope.containerOf(
              tester.element(find.byType(NetworkVideoPage)),
            ).read(videoPlayerProvider('network:nas:/holiday.mp4')).status,
          );
        }

        expect(statuses, {VideoPlaybackStatus.playing, VideoPlaybackStatus.buffering}, reason: 'it played and waited');
        expect(find.byType(NetworkVideoControls), findsNothing, reason: 'the controls hid');

        await endRealIo(tester);
      });

      testWidgets('a slow share is never an error, and the buffering says what it brings', (tester) async {
        var now = DateTime(2026, 10, 31, 18);
        final clock = VideoPlayerNotifier.clock;
        VideoPlayerNotifier.clock = () => now;
        addTearDown(() => VideoPlayerNotifier.clock = clock);
        await pumpFilm(tester, []);
        // A film of 3 Mbit/s over a share at 1.2 Mbit/s, for a minute, before its first frame
        for (var i = 0; i < 120; i++) {
          now = now.add(const Duration(milliseconds: 500));
          native.onLinkChanged.value = NativeVideoLink(
            waiting: true,
            bytesPerSecond: 150000,
            neededBytesPerSecond: 375000,
            sinceProgressMs: 200 + i % 2,
            aheadMs: 3000,
            targetMs: 15000,
            loading: true,
            network: true,
          );
          await tester.pump(const Duration(milliseconds: 500));
        }

        expect(find.textContaining('Could not open this file'), findsNothing);
        expect(find.textContaining('Loading: 1.2 Mbit/s of the 3 Mbit/s this video needs'), findsOneWidget);
        expect(
          find.text('The share sends this video at 1.2 Mbit/s, it needs 3 Mbit/s: it will pause now and then'),
          findsOneWidget,
        );

        await endRealIo(tester);
      });

      testWidgets('an error the player put in the words of the app is said in ours, never as its token', (
        tester,
      ) async {
        await pumpFilm(tester, []);
        // S1 of 31 October showed "Could not open this file: immuch360-playback-error:stalled::0:0"
        native.onError.value = 'immuch360-playback-error:stalled::0:0';
        await tester.pump();
        expect(find.textContaining('immuch360-playback-error'), findsNothing);
        expect(find.text('Could not open this file: The share stopped sending this video'), findsOneWidget);

        native.onError.value = 'immuch360-playback-error:noFrame:video/avc:5760:2880';
        await tester.pump();
        expect(
          find.text(
            'Could not open this file: This video does not play: the decoder of this device gives no picture for it '
            '(H.264 5760 x 2880)',
          ),
          findsOneWidget,
        );

        await endRealIo(tester);
      });
    });

    testWidgets('saves where the film is as the page goes', (tester) async {
      await pumpFilm(tester, []);
      native.ready();
      await tester.pump();
      await tester.pump();
      native.moveTo(50 * minute);
      await tester.pump();

      await endRealIo(tester);

      expect(database.saved[key.key]?.position, const Duration(minutes: 50));
    });

    testWidgets('the menu plays a watched film from the start and marks it not watched', (tester) async {
      await pumpFilm(tester, [row(20, watched: true)]);
      native.ready();
      await tester.pump();
      await tester.pump();

      await openMenu(tester);
      expect(find.text('Play from the start'), findsOneWidget);
      expect(find.text('Mark as not watched'), findsOneWidget);
      await tester.tap(find.text('Play from the start'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(native.calls, contains('seek 0'));
      await tester.pump();
      expect(database.saved[key.key]?.watched, isTrue, reason: 'the check stays');
      expect(database.saved[key.key]?.position, Duration.zero);

      await openMenuItem(tester, 'Mark as not watched');
      await tester.pump();
      expect(database.saved[key.key], isNull);

      await endRealIo(tester);
    });

    VideoPlayerNotifier playerOf(WidgetTester tester) => ProviderScope.containerOf(
      tester.element(find.byType(NetworkVideoPage)),
    ).read(videoPlayerProvider('network:nas:/holiday.mp4').notifier);

    testWidgets('Back right after an external player handed the film back keeps where it left it', (tester) async {
      await pumpFilm(tester, [row(42)]);
      native.ready();
      await tester.pump();
      await tester.pump();
      native.moveTo(45 * minute);
      await tester.pump();

      // The immersive viewer plays it to 50:00; the page's player loads it again, at its start until it is ready
      final player = playerOf(tester);
      await player.suspendForExternalPlayer();
      await tester.pump();
      await player.resumeAfterExternalPlayerAt(const Duration(minutes: 50), play: false);
      await tester.pump();
      expect(player.state.position, Duration.zero);

      await endRealIo(tester);

      expect(database.saved[key.key]?.position, const Duration(minutes: 50));
    });

    testWidgets('a save of the film while it plays rebuilds nothing of the page', (tester) async {
      await pumpFilm(tester, [row(42)]);
      native.ready();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final page = tester.element(find.byType(NetworkVideoPage));
      expect(page.dirty, isFalse);

      // What the recorder does every 5 s: the same entries in the menu, another row
      ProviderScope.containerOf(
        page,
      ).read(watchProgressProvider.notifier).record(key, position: const Duration(minutes: 43), duration: film);

      expect(page.dirty, isFalse);
      await endRealIo(tester);
    });

    testWidgets('no such entries for a video without a row', (tester) async {
      await pumpFilm(tester, []);

      await openMenu(tester);
      expect(find.text('Play from the start'), findsNothing);
      expect(find.text('Mark as not watched'), findsNothing);

      await endRealIo(tester);
    });
  });
}
