// The openers of the native viewers for a media that is no asset, a file of a network share played through the media
// bridge: openSphericalVideoUrl, openSpatialVideoUrl and openImmersiveUrl.

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/desktop/video/spherical_start.dart';
import 'package:immich_mobile/desktop/video/video_still.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/config/viewer_config.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/models/spatial_media.dart';
import 'package:immich_mobile/domain/models/sphere_coverage.dart';
import 'package:immich_mobile/domain/models/video_audio_track.dart';
import 'package:immich_mobile/domain/models/video_buffering.dart';
import 'package:immich_mobile/domain/services/network_file_system.dart';
import 'package:immich_mobile/domain/services/network_media.service.dart';
import 'package:immich_mobile/domain/services/raw/dual_fisheye_math.dart';
import 'package:immich_mobile/domain/services/raw/gopro_eac.dart';
import 'package:immich_mobile/domain/services/raw/raw_360_detection.dart';
import 'package:immich_mobile/domain/services/raw/raw_video_plan.dart';
import 'package:immich_mobile/domain/services/raw/raw_video_stabilization.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/platform/immersive_api.g.dart';
import 'package:immich_mobile/platform/spatial_video_api.g.dart';
import 'package:immich_mobile/platform/spherical_video_api.g.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/immersive_viewer.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/panorama_viewer.widget.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/spatial_viewer.dart';
import 'package:immich_mobile/providers/asset_viewer/spatial_video.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/sphere_coverage.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';
import 'package:immich_mobile/providers/asset_viewer/video_source.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/store.provider.dart';
import 'package:immich_mobile/providers/raw/raw_video.provider.dart';

import '../../../fixtures/raw/insta360_motion_slices.dart';
import '../../../fixtures/raw/stabilization_slices.dart';
import '../../../fixtures/raw/stabilization_videos.dart';
import '../../../widget_tester_extensions.dart';

class _SphericalVideoApi extends SphericalVideoApi {
  final List<Map<String, Object?>> opened = [];

  /// The gyroscope choices the player was told, with how many videos it had opened by then
  final List<(bool, int)> motions = [];

  @override
  Future<void> setMotion(bool enabled) async => motions.add((enabled, opened.length));

  /// What the player was told, in order with the openings: "stabilization", the URL, the setting, whether a track
  /// comes and whether no table came; or "open" and the URL
  final List<String> calls = [];

  @override
  Future<void> setStabilization(
    String url,
    bool enabled,
    bool hasTrack,
    Int64List? presentationTimesUs,
    Float64List? corrections,
    String? summary,
  ) async {
    calls.add('stabilization $url $enabled $hasTrack ${presentationTimesUs == null && corrections == null}');
    if (presentationTimesUs != null) {
      tableFrames.add(presentationTimesUs.length);
      summaries.add(summary);
    }
  }

  /// The number of frames of each table handed to the player, and its summary
  final List<int> tableFrames = [];
  final List<String?> summaries = [];

  /// The rawProjection JSON each video opened with, null for an equirectangular one
  final List<String?> rawProjections = [];

  /// The stream given with each video opened to fall back to, null for none
  final List<String?> fallbackUrls = [];
  Exception? failure;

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
    final failure = this.failure;
    if (failure != null) {
      throw failure;
    }
    fallbackUrls.add(fallbackUrl);
    rawProjections.add(rawProjection);
    calls.add('open $url');
    opened.add({
      'url': url,
      'headers': headers,
      'title': title,
      'close': closeLabel,
      'layout': stereoLayout,
      'labels': stereoLabels,
      'coverage': coverage,
    });
  }
}

class _SpatialVideoApi extends SpatialVideoApi {
  final List<SpatialOpenRequest> opened = [];
  Exception? failure;

  @override
  Future<SpatialCapabilities> capabilities() async =>
      SpatialCapabilities(supported: true, frontCamera: true, cameraPermissionGranted: true);

  @override
  Future<void> open(SpatialOpenRequest request) async {
    final failure = this.failure;
    if (failure != null) {
      throw failure;
    }
    opened.add(request);
  }
}

class _ImmersiveApi extends ImmersiveApi {
  final List<Map<String, Object?>> opened = [];

  /// Where each media opened was asked to start, in milliseconds
  final List<int> startPositions = [];

  /// The opening ids the viewer was given, failed openings included
  final List<int> openingIds = [];

  /// The stream given with each media opened to fall back to, null for none
  final List<String?> fallbackUrls = [];

  /// The Reverse thumbstick turn setting given with each media opened
  final List<bool> reverseThumbstickTurns = [];

  /// The Gaussian splats setting given with each media opened
  final List<bool> gaussianSplats = [];
  Exception? failure;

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
    openingIds.add(openingId);
    final failure = this.failure;
    if (failure != null) {
      throw failure;
    }
    opened.add({'url': url, 'isVideo': isVideo, 'title': title, 'layout': stereoLayout, 'coverage': coverage});
    startPositions.add(startPositionMs);
    fallbackUrls.add(fallbackUrl);
    reverseThumbstickTurns.add(reverseThumbstickTurn);
    this.gaussianSplats.add(gaussianSplats);
  }
}

class _RecordingVideoPlayer extends VideoPlayerNotifier {
  final calls = <String>[];

  @override
  Future<void> suspendForExternalPlayer() async => calls.add('suspend');

  @override
  Future<void> resumeAfterExternalPlayer() async => calls.add('resume');

  @override
  Future<void> resumeAfterExternalPlayerAt(Duration position, {required bool play}) async =>
      calls.add('resume at ${position.inMilliseconds} ${play ? 'playing' : 'paused'}');
}

const _url = 'http://127.0.0.1:41234/token/nas/clips/trip.mp4';

const _shareSource = NetworkSource(
  id: 'nas',
  type: NetworkSourceType.smb,
  name: 'Home NAS',
  host: 'nas',
  share: 'media',
);

/// A share of files in memory, read at any position as SMB, WebDAV and the folders of the device are. [sizeKnown] false
/// stands for a DLNA or Plex server that does not tell the size of a file: the media bridge streams it without ranges.
/// While [gate] is set, every read waits for it.
class _Share implements NetworkFileSystem {
  _Share(this.files, {this.sizeKnown = true});

  final Map<String, Uint8List> files;
  final bool sizeKnown;
  final reads = <(String, int, int)>[];
  Completer<void>? gate;

  @override
  NetworkSource get source => _shareSource;

  NetworkEntry entry(String path) =>
      NetworkEntry(sourceId: 'nas', path: path, isDirectory: false, size: sizeKnown ? files[path]!.length : null);

  @override
  Future<List<NetworkEntry>> list(String path) async => [for (final file in files.keys) entry(file)];

  @override
  Future<NetworkEntry> stat(String path) async => entry(path);

  @override
  Future<Uint8List> readRange(String path, int offset, int length) async {
    reads.add((path, offset, length));
    await gate?.future;
    final bytes = files[path]!;
    if (offset >= bytes.length) {
      return Uint8List(0);
    }
    return Uint8List.sublistView(bytes, offset, math.min(bytes.length, offset + length));
  }

  @override
  Future<void> close() async {}
}

/// A share over HTTP whose server answered a range request with the whole file (see NetworkRangeReads)
class _WholeFileShare extends _Share implements NetworkRangeReads {
  _WholeFileShare(super.files);

  @override
  bool? supportsRanges = false;
}

/// A device that sends its files from their start only (see NetworkSequentialReads)
class _FromStartShare extends _Share implements NetworkSequentialReads {
  _FromStartShare(super.files);

  @override
  bool get readsFromStartOnly => true;
}

/// The input of [path] on [share], as the page of a share video makes it: read straight from the share, at any
/// position as long as the share says so
RawVideoInput _shareInput(_Share share, String path) {
  final entry = share.entry(path);
  return RawVideoInput(
    name: path.substring(path.lastIndexOf('/') + 1),
    key: 'share:$path',
    url: 'http://127.0.0.1:41234/token/nas$path',
    open: () async => (size: entry.size, read: networkFileReader(share, path), close: () async {}),
    readsAnywhere: () => readsAnywhere(share, entry),
  );
}

/// The plan of a raw video of [kind] read from [input]: an Insta360 X3 of both lenses side by side, a GoPro of two EAC
/// tracks of faces of [goProFace] pixels (1344 on the MAX, 1920 on the MAX 2), a DJI Osmo 360 of two lens tracks
RawVideoPlan _sharePlan(RawMediaKind kind, RawVideoInput input, {int goProFace = goProMeasuredFace}) => RawVideoPlan(
  kind: kind,
  layout: kind == RawMediaKind.insta360Video ? RawVideoLayout.sideBySide : RawVideoLayout.twoTracks,
  tracks: switch (kind) {
    RawMediaKind.goProVideo => [
      for (final track in [0, 1])
        RawVideoTrack(file: 0, videoTrack: track, width: goProFace * 3 + 64, height: goProFace, frameRate: 29.97),
    ],
    RawMediaKind.djiVideo => [
      for (final track in [0, 1]) RawVideoTrack(file: 0, videoTrack: track, width: 3840, height: 3840, frameRate: 25),
    ],
    _ => [const RawVideoTrack(file: 0, videoTrack: 0, width: 5760, height: 2880, frameRate: 29.97)],
  },
  calibration: kind == RawMediaKind.insta360Video
      ? nominalX3(2880).copyWith(downBody: const [0.99, 0.12, -0.09])
      : null,
  eac: kind == RawMediaKind.goProVideo
      ? GoProEacGeometry(trackWidth: goProFace * 3 + 64, trackHeight: goProFace)
      : null,
  url: input.url,
  trackOrderSource: 'single',
  motionTrackInput: input,
);

void main() {
  late Drift db;
  late StoreService store;
  late _SphericalVideoApi sphericalApi;
  late _SpatialVideoApi spatialApi;
  late _ImmersiveApi immersiveApi;
  late _RecordingVideoPlayer player;
  late WidgetRef ref;
  late BuildContext context;

  setUp(() async {
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    store = await StoreService.create(storeRepository: StoreRepository(db), listenUpdates: false);
    sphericalApi = _SphericalVideoApi();
    spatialApi = _SpatialVideoApi();
    immersiveApi = _ImmersiveApi();
    player = _RecordingVideoPlayer();
  });

  tearDown(() async {
    await store.dispose();
    await db.close();
  });

  Future<void> pump(WidgetTester tester, {AppConfig config = const AppConfig(), bool stabilization = false}) async {
    await tester.pumpConsumerWidget(
      Scaffold(
        body: Consumer(
          builder: (buildContext, widgetRef, _) {
            ref = widgetRef;
            context = buildContext;
            return const SizedBox();
          },
        ),
      ),
      overrides: [
        storeServiceProvider.overrideWithValue(store),
        sphericalVideoApiProvider.overrideWithValue(sphericalApi),
        spatialVideoApiProvider.overrideWithValue(spatialApi),
        immersiveApiProvider.overrideWithValue(immersiveApi),
        appConfigProvider.overrideWithValue(config),
        videoStabilizationSupportedProvider.overrideWithValue(stabilization),
        // Built in place: the widget tests run no isolate
        rawStabilizationBuilderProvider.overrideWithValue(buildRawStabilization),
      ],
    );
  }

  /// Lets the build of a table run to its end, its reads done in this isolate
  Future<void> settleTable(WidgetTester tester, int calls) async {
    for (var i = 0; i < 50 && sphericalApi.calls.length < calls; i++) {
      await tester.pump();
    }
  }

  Future<void> closeSpatialPlayer(WidgetTester tester, int positionMs, {required bool playing}) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'dev.flutter.pigeon.immich_mobile.SpatialVideoEvents.closed',
      SpatialVideoEvents.pigeonChannelCodec.encodeMessage(<Object?>[
        positionMs,
        playing,
        SpatialStereoLayout.auto,
        SpatialProjection.flat,
      ]),
      (_) {},
    );
    await tester.pump();
  }

  group('openSphericalVideoUrl', () {
    testWidgets('tells the player the stabilisation setting before it opens, where the player stabilises', (
      tester,
    ) async {
      await pump(tester, config: const AppConfig(viewer: ViewerConfig(stabilizeVideos: false)), stabilization: true);

      await openSphericalVideoUrl(
        context,
        ref,
        url: _url,
        title: 'trip.mp4',
        layout: StereoLayout.mono,
        coverage: SphereCoverage.full,
      );

      // Off, and no table of its own: a CAMM track of the file stays off in the player
      expect(sphericalApi.calls, ['stabilization $_url false false true', 'open $_url']);
    });

    for (final gyroscope in [true, false]) {
      testWidgets('tells the player the gyroscope choice $gyroscope of the 360° viewers before it opens (issue 20)', (
        tester,
      ) async {
        await pump(
          tester,
          config: AppConfig(viewer: ViewerConfig(panoramaGyroscope: gyroscope)),
        );

        await openSphericalVideoUrl(
          context,
          ref,
          url: _url,
          title: 'trip.mp4',
          layout: StereoLayout.mono,
          coverage: SphereCoverage.full,
        );

        // Told once, before the player opened
        expect(sphericalApi.motions, [(gyroscope, 0)]);
        expect(sphericalApi.opened, hasLength(1));
      });
    }

    testWidgets('tells the player nothing of the stabilisation where it does not stabilise', (tester) async {
      await pump(tester);

      await openSphericalVideoUrl(
        context,
        ref,
        url: _url,
        title: 'trip.mp4',
        layout: StereoLayout.mono,
        coverage: SphereCoverage.full,
      );

      expect(sphericalApi.calls, ['open $_url']);
    });

    testWidgets('opens the URL in the native 360° player with the layout and the coverage given', (tester) async {
      await pump(tester);

      final opened = await openSphericalVideoUrl(
        context,
        ref,
        url: _url,
        headers: const {'x-test': '1'},
        title: 'trip.mp4',
        layout: StereoLayout.leftRight,
        coverage: SphereCoverage.half,
        player: player,
      );

      expect(opened, isTrue);
      expect(sphericalApi.opened.single, {
        'url': _url,
        'headers': {'x-test': '1'},
        'title': 'trip.mp4',
        'close': 'Close',
        'layout': StereoLayout.leftRight,
        // The labels of the audio track control, of the buffering indicator, of a switch to the stream to fall back
        // to, of a raw video too heavy for the decoders, of the stabilisation switch and of the gyroscope button too,
        // with the language of the app to name the track languages in
        'labels': {
          ...sphereViewerLabels(context.t),
          ...audioTrackLabels(context.t, const Locale('en')),
          ...videoBufferingLabels(context.t),
          ...videoSourceLabels(context.t),
          ...rawVideoLabels(context.t),
          ...videoStabilizationLabels(context.t),
          ...sphereMotionLabels(context.t),
        },
        'coverage': SphereCoverage.half,
      });
      expect(
        (sphericalApi.opened.single['labels']! as Map<String, String>)['sourceSwitched'],
        'Playing the transcoded stream: the original ({codec} {width} x {height}) exceeds what this device decodes',
        reason: 'the player fills in the track it could not decode',
      );
      // The messages of the fallbacks of a raw video, which the Android player reads: a file of a share is one too
      expect(
        sphericalApi.opened.single['labels'],
        allOf(
          containsPair(
            'rawOneLensDecoder',
            'This device cannot decode the two lenses of this video at once ({codec} {width}x{height}, twice). It '
                'shows one lens: half of the sphere stays black.',
          ),
          containsPair(
            'rawOneLensFile',
            'The file of the other lens cannot be read. One lens shows: half of the sphere stays black.',
          ),
          containsPair(
            'rawUnstitched',
            'The 360° stitching failed on this device. The video shows as the camera recorded it.',
          ),
        ),
      );
      expect(player.calls, ['suspend'], reason: 'the page lifts this when the app resumes');
      expect(sphericalApi.fallbackUrls, [null], reason: 'a file of a share has nothing to fall back to');
    });

    // The black second of the Windows session of 1 Dec 2026: the frame the page shows is taken while its player still
    // draws it, then handed to the 360° player of the URL opened
    testWidgets("takes the page's frame before its player stops, and posts it for the URL it opens", (tester) async {
      await pump(tester);
      final image = (await tester.runAsync(() => createTestImage(width: 16, height: 9, cache: false)))!;
      Future<ui.Image?> grab() async {
        player.calls.add('grab');
        return image;
      }

      DesktopVideoStills.instance.lend(player, grab);
      addTearDown(() => DesktopVideoStills.instance.takeBack(player, grab));

      final opened = await openSphericalVideoUrl(
        context,
        ref,
        url: _url,
        title: 'trip.mp4',
        layout: StereoLayout.mono,
        coverage: SphereCoverage.full,
        player: player,
      );

      expect(opened, isTrue);
      expect(player.calls, ['grab', 'suspend'], reason: 'a stopped player may show nothing');
      // The open of a computer takes it there (desktop_spherical_start_test); the fake player here leaves it
      expect(SphericalStarts.instance.takeStill(_url), same(image));
      image.dispose();
    });

    testWidgets('gives the native 360° player the stream to fall back to', (tester) async {
      await pump(tester);

      await openSphericalVideoUrl(
        context,
        ref,
        url: _url,
        title: 'trip.mp4',
        layout: StereoLayout.mono,
        coverage: SphereCoverage.full,
        fallbackUrl: '$_url.transcoded',
      );

      expect(sphericalApi.fallbackUrls, ['$_url.transcoded']);
    });

    testWidgets('gives the player back when the 360° player does not open', (tester) async {
      await pump(tester);
      sphericalApi.failure = PlatformException(code: 'error');

      final opened = await openSphericalVideoUrl(
        context,
        ref,
        url: _url,
        title: 'trip.mp4',
        layout: StereoLayout.mono,
        coverage: SphereCoverage.full,
        player: player,
      );

      expect(opened, isFalse);
      expect(player.calls, ['suspend', 'resume']);
    });
  });

  group('the stabilisation of a raw video of a share or a folder', () {
    final x4 = insta360SliceVideo(insta360X4MotionSlice, indexed: true);
    final goPro = goProSpreadVideo();
    final dji = djiSliceVideo();

    /// Opens [plan] as the 360° player of a share does, through the helper both paths share, and lets the table come
    Future<void> openPlan(WidgetTester tester, RawVideoPlan plan, {bool enabled = true}) async {
      final delivery = await openStabilizedSphericalVideo(
        api: sphericalApi,
        session: ref.read(sphericalVideoSessionProvider),
        url: plan.url,
        plan: plan,
        supported: true,
        enabled: enabled,
        build: buildRawStabilization,
        motion: false,
        open: () async => sphericalApi.calls.add('open ${plan.url}'),
      );
      await delivery;
    }

    testWidgets('an Insta360 file of a share opens at once with its switch, then gets the table of its gyroscope', (
      tester,
    ) async {
      await pump(tester, stabilization: true);
      final share = _Share({'/rides/VID_00_027.insv': x4});
      final plan = _sharePlan(RawMediaKind.insta360Video, _shareInput(share, '/rides/VID_00_027.insv'));

      final opened = await openSphericalVideoUrl(
        context,
        ref,
        url: plan.url,
        title: 'VID_00_027.insv',
        layout: StereoLayout.mono,
        coverage: SphereCoverage.full,
        player: player,
        plan: plan,
      );
      await settleTable(tester, 3);

      expect(opened, isTrue);
      final url = plan.url;
      // The switch shows as the player opens, the table follows: the playback never waits for it
      expect(sphericalApi.calls, [
        'stabilization $url true true true',
        'open $url',
        'stabilization $url true true false',
      ]);
      expect(sphericalApi.tableFrames.single, insta360X4StabilizationSlice.camera.length);
      expect(sphericalApi.summaries.single, contains('frames'));
      expect(sphericalApi.rawProjections.single, plan.toNativeJson(), reason: 'the plan of the raw video goes along');
      expect(share.reads, isNotEmpty, reason: 'the motion track is read from the share by ranges');
      expect(player.calls, ['suspend']);
    });

    testWidgets('a GoPro MAX file and a DJI Osmo 360 file of a share get theirs too', (tester) async {
      await pump(tester, stabilization: true);
      final share = _Share({'/GS010013.360': goPro, '/CAM_20250903.OSV': dji});

      await openPlan(tester, _sharePlan(RawMediaKind.goProVideo, _shareInput(share, '/GS010013.360')));
      await openPlan(tester, _sharePlan(RawMediaKind.djiVideo, _shareInput(share, '/CAM_20250903.OSV')));

      final goProUrl = _shareInput(share, '/GS010013.360').url;
      final djiUrl = _shareInput(share, '/CAM_20250903.OSV').url;
      expect(sphericalApi.calls, [
        'stabilization $goProUrl true true true',
        'open $goProUrl',
        'stabilization $goProUrl true true false',
        'stabilization $djiUrl true true true',
        'open $djiUrl',
        'stabilization $djiUrl true true false',
      ]);
      expect(sphericalApi.tableFrames, [24, 5]);
      expect(sphericalApi.summaries[0], contains('GoPro CORI'));
      expect(sphericalApi.summaries[1], contains('DJI attitude'));
    });

    testWidgets('the setting off still sends the table, which the switch of the player can turn on', (tester) async {
      await pump(tester, stabilization: true);
      final share = _Share({'/CAM_20250903.OSV': dji});
      final plan = _sharePlan(RawMediaKind.djiVideo, _shareInput(share, '/CAM_20250903.OSV'));

      await openPlan(tester, plan, enabled: false);

      expect(sphericalApi.calls, [
        'stabilization ${plan.url} false true true',
        'open ${plan.url}',
        'stabilization ${plan.url} false true false',
      ]);
    });

    testWidgets('a stream without ranges gets no table, its switch hidden, and is not read', (tester) async {
      await pump(tester, stabilization: true);
      // A DLNA or Plex server that does not tell the size, a server that answers a range with the whole file, a device
      // that sends its files from their start only
      final shares = [
        _Share({'/a.insv': x4}, sizeKnown: false),
        _WholeFileShare({'/a.insv': x4}),
        _FromStartShare({'/a.insv': x4}),
      ];

      for (final share in shares) {
        sphericalApi.calls.clear();
        final plan = _sharePlan(RawMediaKind.insta360Video, _shareInput(share, '/a.insv'));
        await openPlan(tester, plan);

        expect(sphericalApi.calls, ['stabilization ${plan.url} true false true', 'open ${plan.url}'], reason: '$share');
        expect(share.reads, isEmpty, reason: 'no read that would take the whole file');
      }
      expect(sphericalApi.tableFrames, isEmpty);
    });

    test('a server that honours ranges, or has not told yet, reads anywhere', () {
      final share = _WholeFileShare({'/a.insv': x4})..supportsRanges = true;
      expect(readsAnywhere(share, share.entry('/a.insv')), isTrue);
      share.supportsRanges = null;
      expect(readsAnywhere(share, share.entry('/a.insv')), isTrue);
      expect(readsAnywhere(null, share.entry('/a.insv')), isTrue, reason: 'the share not open yet: its size tells');
      expect(
        readsAnywhere(share, const NetworkEntry(sourceId: 'nas', path: '/a.insv', isDirectory: false, size: 0)),
        isFalse,
      );
    });

    testWidgets('a GoPro MAX 2 file gets its table too', (tester) async {
      await pump(tester, stabilization: true);
      final share = _Share({'/GS010014.360': goPro});
      final plan = _sharePlan(RawMediaKind.goProVideo, _shareInput(share, '/GS010014.360'), goProFace: 1920);

      await openPlan(tester, plan);

      expect(sphericalApi.calls, [
        'stabilization ${plan.url} true true true',
        'open ${plan.url}',
        'stabilization ${plan.url} true true false',
      ]);
      expect(sphericalApi.summaries.single, contains('GoPro CORI'));
    });

    testWidgets('a GoPro whose faces are neither the MAX nor the MAX 2 ones gets no table', (tester) async {
      await pump(tester, stabilization: true);
      final share = _Share({'/GS010015.360': goPro});
      final plan = _sharePlan(RawMediaKind.goProVideo, _shareInput(share, '/GS010015.360'), goProFace: 1440);

      await openPlan(tester, plan);

      expect(sphericalApi.calls, ['stabilization ${plan.url} true false true', 'open ${plan.url}']);
      expect(share.reads, isEmpty);
    });

    testWidgets('closing the player stops the build of the table: nothing more reaches the player', (tester) async {
      await pump(tester, stabilization: true);
      final share = _Share({'/a.insv': x4})..gate = Completer<void>();
      final plan = _sharePlan(RawMediaKind.insta360Video, _shareInput(share, '/a.insv'));

      await openSphericalVideoUrl(
        context,
        ref,
        url: plan.url,
        title: 'a.insv',
        layout: StereoLayout.mono,
        coverage: SphereCoverage.full,
        plan: plan,
      );
      // The player closes while the first read waits on the share
      ref.read(sphericalVideoSessionProvider).closed(StereoLayout.mono, SphereCoverage.full);
      share.gate!.complete();
      await settleTable(tester, 3);

      expect(sphericalApi.calls, ['stabilization ${plan.url} true true true', 'open ${plan.url}']);
      expect(share.reads, hasLength(1), reason: 'the read after the close fails, which ends the build');
    });

    testWidgets('where the player does not stabilise, a raw video of a share is opened as it was', (tester) async {
      await pump(tester);
      final share = _Share({'/a.insv': x4});
      final plan = _sharePlan(RawMediaKind.insta360Video, _shareInput(share, '/a.insv'));

      await openSphericalVideoUrl(
        context,
        ref,
        url: plan.url,
        title: 'a.insv',
        layout: StereoLayout.mono,
        coverage: SphereCoverage.full,
        plan: plan,
      );
      await tester.pump();

      expect(sphericalApi.calls, ['open ${plan.url}']);
      expect(share.reads, isEmpty);
    });
  });

  group('openSpatialVideoUrl', () {
    testWidgets('opens the URL where the page was, with a layout guessed from the frame and the name', (tester) async {
      await pump(tester);

      final opened = await openSpatialVideoUrl(
        context,
        ref,
        url: _url,
        title: 'trip.mp4',
        width: 3840,
        height: 1080,
        startPosition: const Duration(seconds: 12),
        autoplay: true,
        player: player,
      );

      expect(opened, isTrue);
      final request = spatialApi.opened.single;
      expect(request.url, _url);
      expect(request.title, 'trip.mp4');
      expect(request.layout, SpatialStereoLayout.sideBySide);
      expect(request.projection, SpatialProjection.flat);
      expect(request.startPositionMs, 12000);
      expect(request.autoplay, isTrue);
      // The labels of the audio track control and of the buffering indicator too, with the language of the app to
      // name the track languages in
      expect(request.labels, {
        ...spatialLabels(context.t),
        ...audioTrackLabels(context.t, const Locale('en')),
        ...videoBufferingLabels(context.t),
      });
      expect(request.labels['buffering'], 'Buffering {percent}%', reason: 'the player fills in the percentage');
      expect(request.labels['audioTrackNumber'], 'Track {track}', reason: 'the player fills in the number');
      expect(request.labels['audioTrackChannels'], '{channels} channels', reason: 'the player fills in the count');
      expect(request.fallbackUrl, isNull, reason: 'a file of a share has nothing to fall back to');
      expect(player.calls, ['suspend']);
    });

    testWidgets('opens a 360° video through a viewport over the coverage given, with the layout it declares', (
      tester,
    ) async {
      await pump(tester);

      await openSpatialVideoUrl(
        context,
        ref,
        url: _url,
        title: 'trip_sbs.mp4',
        coverage: SphereCoverage.half,
        declaredStereo: true,
        player: player,
      );

      final request = spatialApi.opened.single;
      expect(request.projection, SpatialProjection.equirectangular180);
      expect(request.layout, SpatialStereoLayout.auto, reason: 'the player reads what the file declares');
    });

    testWidgets('takes the video back where the Spatial player closed, then hands its events back to the session', (
      tester,
    ) async {
      await pump(tester);
      await openSpatialVideoUrl(context, ref, url: _url, title: 'trip.mp4', player: player);

      await closeSpatialPlayer(tester, 42000, playing: true);
      expect(player.calls, ['suspend', 'resume at 42000 playing']);

      // The next closing is for the session of the asset viewer, not for this page
      final session = ref.read(spatialVideoSessionProvider);
      expect(session.isOpen, isFalse);
      await closeSpatialPlayer(tester, 1000, playing: false);
      expect(player.calls, ['suspend', 'resume at 42000 playing']);
    });

    testWidgets('gives the player back where and as it was when the Spatial player does not open', (tester) async {
      await pump(tester);
      spatialApi.failure = PlatformException(code: 'error');

      final opened = await openSpatialVideoUrl(
        context,
        ref,
        url: _url,
        title: 'trip.mp4',
        startPosition: const Duration(seconds: 5),
        autoplay: true,
        player: player,
      );
      await tester.pump();

      expect(opened, isFalse);
      expect(player.calls, ['suspend', 'resume at 5000 playing']);
      expect(find.text('Could not open the Spatial 2.5D player'), findsOneWidget);

      // The events went back to the session
      await closeSpatialPlayer(tester, 1000, playing: false);
      expect(player.calls, ['suspend', 'resume at 5000 playing']);
    });
  });

  group('openImmersiveUrl', () {
    testWidgets('opens the URL in the immersive viewer, the page player stopped meanwhile', (tester) async {
      await pump(tester);

      await openImmersiveUrl(
        ref,
        request: const ImmersiveRequest(
          url: _url,
          isVideo: true,
          title: 'trip.mp4',
          view: (layout: StereoLayout.topBottom, coverage: SphereCoverage.half, coverageGuess: SphereCoverage.full),
        ),
        stereoLabels: const {},
        player: player,
      );

      expect(immersiveApi.opened.single, {
        'url': _url,
        'isVideo': true,
        'title': 'trip.mp4',
        'layout': ImmersiveStereoLayout.topBottom,
        'coverage': ImmersiveSphereCoverage.half,
      });
      expect(immersiveApi.fallbackUrls, [null], reason: 'a file of a share has nothing to fall back to');
      expect(immersiveApi.reverseThumbstickTurns, [false], reason: 'the thumbstick turns the usual way by default');
      expect(immersiveApi.gaussianSplats, [true], reason: 'Gaussian splats is on by default: the module starts');
      expect(player.calls, ['suspend']);
      // The session follows this opening: the viewer sends its id back with its events
      expect(ref.read(immersiveSessionProvider).isCurrent(immersiveApi.openingIds.single), isTrue);
    });

    testWidgets('hands the viewer the Reverse thumbstick turn setting', (tester) async {
      await pump(tester, config: const AppConfig(viewer: ViewerConfig(reverseThumbstickTurn: true)));

      await openImmersiveUrl(
        ref,
        request: const ImmersiveRequest(
          url: _url,
          isVideo: false,
          title: 'trip.jpg',
          view: (layout: StereoLayout.mono, coverage: SphereCoverage.full, coverageGuess: SphereCoverage.full),
        ),
        stereoLabels: const {},
      );

      expect(immersiveApi.reverseThumbstickTurns, [true]);
    });

    testWidgets('tells the viewer not to start the splat module when Gaussian splats is off', (tester) async {
      // The setting off hides the splats in the app, and the module of the headset does not run either (lot S5)
      await pump(tester, config: const AppConfig(viewer: ViewerConfig(gaussianSplats: false)));

      await openImmersiveUrl(
        ref,
        request: const ImmersiveRequest(
          url: _url,
          isVideo: false,
          title: 'trip.jpg',
          view: (layout: StereoLayout.mono, coverage: SphereCoverage.full, coverageGuess: SphereCoverage.full),
        ),
        stereoLabels: const {},
      );

      expect(immersiveApi.gaussianSplats, [false]);
    });

    testWidgets('opens each time as a new opening, the session following the last one only', (tester) async {
      await pump(tester);
      const request = ImmersiveRequest(
        url: _url,
        isVideo: false,
        title: 'trip.jpg',
        view: (layout: StereoLayout.mono, coverage: SphereCoverage.full, coverageGuess: SphereCoverage.full),
      );

      await openImmersiveUrl(ref, request: request, stereoLabels: const {});
      await openImmersiveUrl(ref, request: request, stereoLabels: const {});

      final [first, second] = immersiveApi.openingIds;
      expect(second, isNot(first));
      final session = ref.read(immersiveSessionProvider);
      expect(session.isCurrent(first), isFalse);
      expect(session.isCurrent(second), isTrue);
    });

    testWidgets('gives the player back and tells when the immersive viewer does not open', (tester) async {
      await pump(tester);
      immersiveApi.failure = PlatformException(code: 'error');

      await expectLater(
        openImmersiveUrl(
          ref,
          request: const ImmersiveRequest(
            url: _url,
            isVideo: true,
            title: 'trip.mp4',
            view: (layout: StereoLayout.mono, coverage: SphereCoverage.full, coverageGuess: SphereCoverage.full),
          ),
          stereoLabels: const {},
          player: player,
        ),
        throwsA(isA<PlatformException>()),
      );
      expect(player.calls, ['suspend', 'resume']);
      // Nothing will close: the session no longer follows that opening
      final session = ref.read(immersiveSessionProvider);
      expect(session.isCurrent(immersiveApi.openingIds.single), isFalse);
      expect(session.isOpen, isFalse);
    });
  });
}
