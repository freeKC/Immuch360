import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:auto_route/auto_route.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/desktop/ai/sbs_view_modes.dart';
import 'package:immich_mobile/desktop/ai/scene_preview/scene_preview.dart'
    show DesktopScenePreviewButton, SceneFile, sceneFileOfAssetProvider;
import 'package:immich_mobile/desktop/video/desktop_enhance_menu.dart';
import 'package:immich_mobile/desktop/video/media_kit_controller_adapter.dart';
import 'package:immich_mobile/desktop/video/spherical_start.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';
import 'package:immich_mobile/desktop/video/video_still.dart';
import 'package:immich_mobile/domain/models/ai_immersive/ai_components_manifest.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_format.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_xmp.dart';
import 'package:immich_mobile/domain/models/ai_immersive/stereo_pair_requests.dart';
import 'package:immich_mobile/domain/models/album/album.model.dart';
import 'package:immich_mobile/domain/models/apple_spatial.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/asset_edit.model.dart';
import 'package:immich_mobile/domain/models/config/ai_immersive_config.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/config/viewer_config.dart';
import 'package:immich_mobile/domain/models/exif.model.dart';
import 'package:immich_mobile/domain/models/flat_stereo.dart';
import 'package:immich_mobile/domain/models/raw/dual_fisheye_calibration.dart';
import 'package:immich_mobile/domain/models/splat/splat_gate.dart';
import 'package:immich_mobile/domain/models/splat/splat_photo_xmp.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/ai_immersive/ai_components_service.dart';
import 'package:immich_mobile/domain/services/ai_immersive/stereo_photo_probe.dart';
import 'package:immich_mobile/domain/services/raw/dual_fisheye_calibration_store.dart';
import 'package:immich_mobile/domain/services/raw/dual_fisheye_math.dart';
import 'package:immich_mobile/domain/services/raw/raw_video_plan.dart';
import 'package:immich_mobile/domain/services/raw/raw_video_stabilization.dart';
import 'package:immich_mobile/domain/services/spherical_probe.dart';
import 'package:immich_mobile/domain/services/splat_photo/splat_photo_probe.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/platform/immersive_api.g.dart';
import 'package:immich_mobile/platform/spatial_video_api.g.dart';
import 'package:immich_mobile/platform/spherical_video_api.g.dart';
import 'package:immich_mobile/platform/video_decoder_api.g.dart';
import 'package:immich_mobile/presentation/widgets/ai_immersive/relief_button.dart';
import 'package:immich_mobile/presentation/widgets/ai_immersive/scene_button.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/immersive_viewer.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/panorama_viewer.widget.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/viewer_top_app_bar.widget.dart';
import 'package:immich_mobile/presentation/widgets/splat/splat_photo_button.dart';
import 'package:immich_mobile/presentation/widgets/splat/splat_photo_launch.dart';
import 'package:immich_mobile/providers/ai_immersive/ai_components.provider.dart';
import 'package:immich_mobile/providers/ai_immersive/flat_stereo.provider.dart';
import 'package:immich_mobile/providers/ai_immersive/relief_gate.provider.dart';
import 'package:immich_mobile/providers/ai_immersive/scene_photo.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/apple_spatial.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/asset_viewer.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/panorama.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/spatial_video.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/sphere_coverage.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/spherical_probe.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';
import 'package:immich_mobile/providers/asset_viewer/video_source.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/view_rotation.provider.dart';
import 'package:immich_mobile/providers/infrastructure/asset_viewer/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/current_album.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/infrastructure/readonly_mode.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/storage.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/light_send/light_send.provider.dart';
import 'package:immich_mobile/providers/raw/dual_fisheye.provider.dart';
import 'package:immich_mobile/providers/raw/raw_video.provider.dart';
import 'package:immich_mobile/providers/routes.provider.dart';
import 'package:immich_mobile/providers/splat/splat_photo.provider.dart';
import 'package:immich_mobile/providers/splat/splat_viewer.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_file_path.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_ui/immich_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openapi/api.dart' show RotateParameters;

import '../../../desktop/ai/scene/glb_reader_test_files.dart' show tinySceneFile;
import '../../../domain/ai_immersive/stereo_photo_fixtures.dart';
import '../../../fixtures/raw/insta360_motion_slices.dart';
import '../../../fixtures/raw/stabilization_videos.dart';
import '../../../infrastructure/repository.mock.dart';
import '../../../unit/factories/remote_asset_factory.dart';
import '../../../unit/presentation/presentation_context.dart';
import '../ai_immersive/quest_relief_fakes.dart';

class _MockTimelineService extends Mock implements TimelineService {}

class _MockSphericalVideoApi extends Mock implements SphericalVideoApi {}

class _MockSpatialVideoApi extends Mock implements SpatialVideoApi {}

class _MockVideoDecoderApi extends Mock implements VideoDecoderApi {}

/// Records the viewer's player calls in the same list as the native player calls, to check their order
class _RecordingVideoPlayer extends VideoPlayerNotifier {
  _RecordingVideoPlayer(this._calls, {VideoPlayerState? initial}) {
    if (initial != null) {
      state = initial;
    }
  }

  final List<String> _calls;

  /// Thrown by [suspendForExternalPlayer] when set
  Error? suspendFailure;

  @override
  Future<void> pause() async => _calls.add('pause');

  @override
  Future<void> suspendForExternalPlayer() async {
    _calls.add('suspend');
    final failure = suspendFailure;
    if (failure != null) {
      throw failure;
    }
  }

  @override
  Future<void> resumeAfterExternalPlayer() async => _calls.add('resume');

  @override
  Future<void> resumeAfterExternalPlayerAt(Duration position, {required bool play}) async =>
      _calls.add('resume at ${position.inMilliseconds} ${play ? 'playing' : 'paused'}');
}

class _MockImmersiveApi extends Mock implements ImmersiveApi {}

class _SeededAssetViewerNotifier extends AssetViewerStateNotifier {
  _SeededAssetViewerNotifier(this._initial);

  final AssetViewerState _initial;

  @override
  AssetViewerState build() {
    super.build();
    return _initial;
  }
}

class _FixedReadonlyModeNotifier extends ReadOnlyModeNotifier {
  _FixedReadonlyModeNotifier(this._enabled);

  final bool _enabled;

  @override
  bool build() => _enabled;
}

class _NoAlbumNotifier extends CurrentAlbumNotifier {
  @override
  RemoteAlbum? build() => null;
}

/// What the files of the videos declare (see [SphericalProbeService]): [result] for every video, nothing by default.
/// Records the probes, with the file on the device they were given.
class _FakeSphericalProbes extends SphericalProbeService {
  _FakeSphericalProbes()
    : super(
        storage: MockStorageRepository(),
        client: () => throw UnimplementedError('no network in these tests'),
        serverEndpoint: () => null,
        headers: () => const {},
      );

  SphericalProbe? result;
  final probed = <(BaseAsset, File?)>[];

  @override
  Future<SphericalProbe?> probe(BaseAsset asset, {File? localFile}) async {
    probed.add((asset, localFile));
    return asset.isVideo ? result : null;
  }
}

/// The nominal calibration of an X3 for every raw file, recording the assets asked for
class _NominalCalibrations extends DualFisheyeCalibrationService {
  _NominalCalibrations()
    : super(
        store: DualFisheyeCalibrationStore(() async => null),
        storage: MockStorageRepository(),
        client: () => throw UnimplementedError('no network in these tests'),
        serverEndpoint: () => null,
        headers: () => const {},
      );

  final asked = <BaseAsset>[];
  final askedInputs = <String>[];

  /// The bytes of every raw file the stabilisation reads, null for no file
  Uint8List? motionFile;

  @override
  Future<DualFisheyeCalibration> forAsset(BaseAsset asset, {File? localFile}) async {
    asked.add(asset);
    return nominalX3(2880);
  }

  @override
  Future<DualFisheyeCalibration> forInput(RawVideoInput input, {int? frameSquare}) async {
    askedInputs.add(input.key);
    return nominalX3(frameSquare ?? 2880);
  }

  @override
  Future<RawFileReader?> openAsset(BaseAsset asset, {File? localFile}) async {
    final file = motionFile;
    return file == null ? null : (size: file.length, read: bytesReader(file), close: () async {});
  }
}

/// The assets the user chose to view as 360°, seeded rather than read from the store. Changes still go to the store.
class _SeededForcedPanoramas extends ForcedPanoramaAssets {
  _SeededForcedPanoramas(this._keys);

  final Set<String> _keys;

  @override
  Set<String> build() => _keys;
}

void main() {
  late PresentationContext context;
  late _MockTimelineService timeline;
  late _MockSphericalVideoApi sphericalVideoApi;
  late _MockSpatialVideoApi spatialVideoApi;
  late MockStorageRepository storage;
  late _FakeSphericalProbes probes;
  late _NominalCalibrations calibrations;
  late MockLocalAssetRepository noSiblingsOnDevice;
  late MockRemoteAssetRepository noSiblingsOnServer;
  late _MockVideoDecoderApi decoderApi;
  late List<String> calls;
  // The gyroscope choices told to the 360° player, and whether it had opened already
  late List<String> motions;
  // Preview requests of the immersive viewer, and the XMP the preview carries: none by default
  late List<Uri> previewRequests;
  String? previewXmp;
  // The size requests asked before a switch to the transcoded stream, and the sizes the server gives: a transcoded
  // stream of its own by default
  late List<http.Request> sizeRequests;
  var originalSize = 1000;
  var transcodedSize = 100;

  setUpAll(() => registerFallbackValue(<String, String>{}));
  late _MockImmersiveApi immersiveApi;
  // The URLs the immersive viewer was opened with, in order, and the opening ids it was given with them
  late List<String> immersiveUrls;
  late List<int> immersiveOpeningIds;

  setUpAll(() {
    registerFallbackValue(<String, String>{});
    registerFallbackValue(StereoLayout.mono);
    registerFallbackValue(ImmersiveStereoLayout.mono);
    registerFallbackValue(SphereCoverage.full);
    registerFallbackValue(ImmersiveSphereCoverage.full);
    registerFallbackValue(
      SpatialOpenRequest(
        url: '',
        headers: const {},
        title: '',
        layout: SpatialStereoLayout.auto,
        projection: SpatialProjection.flat,
        startPositionMs: 0,
        autoplay: false,
        debugOverlay: false,
        labels: const {},
      ),
    );
  });

  const englishCoverageLabels = {
    'coverage': 'Field of view',
    'coverage_full': '360°, full sphere',
    'coverage_half': '180°, half sphere (VR180)',
  };
  // The stereo photo mode of the immersive viewer, for Apple spatial photos
  const englishSpatialLabels = {
    'spatial3d': '3D',
    'spatial2d': '2D (left eye)',
    'spatialNoNavigation': 'Previous and next are not available for spatial photos yet',
    'spatialSecondEyeFailed': 'The second eye could not be decoded: shown in 2D',
  };
  const englishViewerLabels = {
    'stereo': '3D layout',
    'mono': 'Mono (not 3D)',
    'topBottom': '3D, top and bottom',
    'leftRight': '3D, side by side',
    ...englishCoverageLabels,
    ...englishSpatialLabels,
    // The hint of the native 360° video player for the arrows and the zoom keys of a remote control
    'remoteLookHint': 'Arrows to look around, P+ and P- to zoom, OK to pause and show the controls, Back to close',
  };
  // The texts of a panorama generated beyond the edges of a photo, which every opening of the immersive viewer carries:
  // the viewer finds such a panorama by itself, previous and next included (generatedPanoramaViewerLabels)
  const englishGeneratedPanoramaLabels = {
    'generatedNotice': "Generated by AI beyond the photo's edges",
    'photoRegion': 'The original photo',
    'aiReliefEstimated': 'Relief estimated by AI',
    'panoramaFlag_lowRelief': 'Little depth found: the relief may be weak',
    'panoramaFlag_hiddenAreas': 'Large hidden areas were filled in',
    'panoramaFlag_fovGuessed': 'Field of view guessed: shapes may be off',
    'panoramaFlag_seam': 'The seam may be visible',
    'panoramaFlag_mostlyInvented': 'Most of this panorama is invented',
  };
  // The notices of the video playback of the immersive viewer, the units of its details line, the refusal of a video
  // beyond its decoder, the line of an original it downloads and the errors of its player, which every opening carries
  // too, their places left for the viewer (immersivePlaybackLabels)
  const englishPlaybackLabels = {
    'playbackRestarted': 'The video stopped at {position}, it plays again from there',
    'playbackRestartedLater':
        'The video stopped at {position}, it plays again from {resume}, past the part that failed',
    'playbackNoPicture':
        'No picture for 3 seconds while the sound plays ({video}). What the headset saw is in the Logs of the app',
    'playbackNoPictureSwitch': 'No picture for 3 seconds from {video}, trying the server playback stream',
    'playbackMbps': '{value} Mbit/s',
    'playbackKbps': '{value} kbit/s',
    'playbackUndecodable':
        'This device cannot decode this video ({codec} {width} x {height}, above {maxWidth} x {maxHeight}): in '
        'Immich, set the video transcoding to HEVC or lower the resolution',
    'playbackDownloading': 'Downloading the original to play it: {percent} %',
    'errorDecoder': 'This device cannot decode this video ({codec} {width} x {height})',
    'errorNoFrame':
        'This video does not play: the decoder of this device gives no picture for it ({codec} {width} x {height})',
    'errorStalled': 'This video is not loading: the network or the server sends it too slowly',
    // What the link brings while the viewer waits (31 October 2026)
    'loadingRate': 'Loading: {got} of the {need} this video needs',
    'deadServer': 'The server stopped sending this video. It plays on as soon as the server answers',
    'deadShare': 'The share stopped sending this video. It plays on as soon as the share answers',
  };
  // The audio track control of the native video players, with the language of the app to name the track languages in
  const englishAudioTrackLabels = {
    'audioTrack': 'Audio track',
    'audioTrackDefault': 'Default',
    'audioTrackNumber': 'Track {track}',
    'audioTrackMono': 'Mono',
    'audioTrackStereo': 'Stereo',
    'audioTrackChannels': '{channels} channels',
    'audioTrackLocale': 'en',
  };
  // The buffering indicator of the native video players, which fill in the percentage
  const englishBufferingLabels = {'buffering': 'Buffering {percent}%'};
  // The messages of the native video players about the decoders: a switch to the transcoded stream, an original that
  // plays anyway, the errors of a decoder and of a video that does not load, the track they could not decode left for
  // them to fill in
  const englishSourceLabels = {
    'sourceSwitched':
        'Playing the transcoded stream: the original ({codec} {width} x {height}) exceeds what this '
        'device decodes',
    // The same switch after the decoder refused the original while it played (8 November 2026)
    'sourceSwitchedAfterRefusal':
        "Playing the server's copy: the original ({codec} {width} x {height}) was refused by this device's decoder",
    'sourceUndecodable': '{codec} {width} x {height} is beyond the video decoders of this device: it may not play',
    'errorDecoder': 'This device cannot decode this video ({codec} {width} x {height})',
    'errorNoFrame':
        'This video does not play: the decoder of this device gives no picture for it ({codec} {width} x {height})',
    'errorStalled': 'This video is not loading: the network or the server sends it too slowly',
    // What the link brings while the player waits, in the units of the details of a video (31 October 2026)
    'loadingRate': 'Loading: {got} of the {need} this video needs',
    'deadServer': 'The server stopped sending this video. It plays on as soon as the server answers',
    'deadShare': 'The share stopped sending this video. It plays on as soon as the share answers',
    'playbackMbps': '{value} Mbit/s',
    'playbackKbps': '{value} kbit/s',
  };
  // The messages of the native 360° players about raw videos: the decoders may not keep up with the two streams, then
  // what the player shows when it falls back, the codec and the frame size of a lens left for it to fill in
  const englishRawLabels = {
    'rawHeavy':
        'This raw video needs two {width}x{height} video decoders at once: it may not play smoothly on this device.',
    'rawOneLensDecoder':
        'This device cannot decode the two lenses of this video at once ({codec} {width}x{height}, twice). It shows '
        'one lens: half of the sphere stays black.',
    'rawOneLensFile': 'The file of the other lens cannot be read. One lens shows: half of the sphere stays black.',
    'rawUnstitched': 'The 360° stitching failed on this device. The video shows as the camera recorded it.',
    // Why a stitched raw video stops for good on an iPhone (lot IOS-INSV-STALL), each with what to do: a decoder that
    // cannot follow (two streams, or one), a connection slower than the video with both rates, a server that stopped
    // sending with a check of the server as what to do
    'rawDecoderBehind': 'This device cannot decode the two streams of this video in real time.',
    'rawHintDecoder':
        "Export it from the camera's app as a 360° MP4 and add that file to your library: it plays in the 360° view.",
    'rawSlowLink': 'This video needs {need} and the connection delivers {got}.',
    'rawHintSlow': "Try again on a faster connection, or export it from the camera's app as a 360° MP4.",
    'rawSourceGone': 'The server stopped sending this video.',
    'rawDecoderBehindOne': 'This device cannot decode this video in real time.',
    'rawHintServer': 'Check that your server can be reached, then open the video again.',
  };
  // The switch of the stabilisation with the camera's gyroscope, its states and its notices (issue 14)
  const englishStabilizationLabels = {
    'stabilization': "Stabilize with the camera's gyroscope",
    'stabilizationEnabled': 'Enabled',
    'stabilizationDisabled': 'Disabled',
    'stabilizationOn': "Stabilized with the camera's gyroscope",
    'stabilizationNoTrack': 'This video has no gyroscope track',
  };
  const englishVideoPlayerLabels = {
    ...englishViewerLabels,
    ...englishAudioTrackLabels,
    ...englishBufferingLabels,
    ...englishSourceLabels,
    ...englishRawLabels,
    ...englishStabilizationLabels,
    // The gyroscope button, named as the photo viewer's (issue 20)
    'motion': 'Gyroscope',
  };

  setUp(() async {
    context = await PresentationContext.create();
    timeline = _MockTimelineService();
    when(() => timeline.origin).thenReturn(TimelineOrigin.main);
    calls = [];
    motions = [];
    sphericalVideoApi = _MockSphericalVideoApi();
    when(() => sphericalVideoApi.setMotion(any())).thenAnswer(
      (invocation) async =>
          motions.add('${invocation.positionalArguments[0]} ${calls.contains('open') ? 'after' : 'before'} open'),
    );
    when(
      () => sphericalVideoApi.open(any(), any(), any(), any(), any(), any(), any(), any(), any(), any()),
    ).thenAnswer((_) async => calls.add('open'));
    when(() => sphericalVideoApi.setStabilization(any(), any(), any(), any(), any(), any())).thenAnswer((
      invocation,
    ) async {
      final times = invocation.positionalArguments[3] as Int64List?;
      calls.add(
        'stabilization ${invocation.positionalArguments[1] == true ? 'on' : 'off'} '
        '${invocation.positionalArguments[2] == true ? (times == null ? 'pending' : '${times.length} frames') : 'none'}',
      );
    });
    spatialVideoApi = _MockSpatialVideoApi();
    when(
      spatialVideoApi.capabilities,
    ).thenAnswer((_) async => SpatialCapabilities(supported: true, frontCamera: true, cameraPermissionGranted: false));
    when(() => spatialVideoApi.open(any())).thenAnswer((_) async => calls.add('spatial'));
    storage = MockStorageRepository();
    probes = _FakeSphericalProbes();
    calibrations = _NominalCalibrations();
    noSiblingsOnDevice = MockLocalAssetRepository();
    noSiblingsOnServer = MockRemoteAssetRepository();
    when(() => noSiblingsOnDevice.findSiblingByName(any(), any())).thenAnswer((_) async => null);
    when(() => noSiblingsOnServer.findSiblingByName(any(), any())).thenAnswer((_) async => null);
    // The device decodes every video, unless a test says otherwise
    decoderApi = _MockVideoDecoderApi();
    when(
      () => decoderApi.canDecode(any(), any(), any(), any(), any(), any(), any(), instances: any(named: 'instances')),
    ).thenAnswer((_) async => DecodeVerdict(supported: true, hardware: true, maxWidth: 8192, maxHeight: 4320));
    immersiveApi = _MockImmersiveApi();
    immersiveUrls = [];
    immersiveOpeningIds = [];
    Future<void> openImmersive(Invocation invocation) async {
      calls.add('immersive');
      immersiveUrls.add(invocation.positionalArguments[0] as String);
      immersiveOpeningIds.add(invocation.positionalArguments[8] as int);
    }

    when(
      () => immersiveApi.open(
        any(),
        any(),
        any(),
        any(),
        any(),
        any(),
        any(),
        any(),
        any(),
        any(),
        any(),
        any(),
        any(),
        any(),
        kiosk: any(named: 'kiosk'),
        sourceNotice: any(named: 'sourceNotice'),
        sourceRefusal: any(named: 'sourceRefusal'),
        gaussianSplats: any(named: 'gaussianSplats'),
        watchMinDurationMs: any(named: 'watchMinDurationMs'),
        startNotice: any(named: 'startNotice'),
        slideshowSeconds: any(named: 'slideshowSeconds'),
        slideshowBackground: any(named: 'slideshowBackground'),
        slideshowTransition: any(named: 'slideshowTransition'),
      ),
    ).thenAnswer(openImmersive);
    previewRequests = [];
    previewXmp = null;
    sizeRequests = [];
    originalSize = 1000;
    transcodedSize = 100;
  });

  tearDown(() async {
    await StoreService.I.delete(StoreKey.spatialLayoutOverrides);
    await StoreService.I.delete(StoreKey.forcedPanoramaAssets);
    await StoreService.I.delete(StoreKey.sphereCoverageOverrides);
    await StoreService.I.delete(StoreKey.advancedTroubleshooting);
    await context.dispose();
  });

  /// The immersive viewer closes on the media it opened last, with [coverage], a video at [positionMs]: it calls the
  /// Flutter API of the app window, with the opening id it was given, or [openingId]
  Future<void> closeImmersiveViewer(
    WidgetTester tester,
    ImmersiveSphereCoverage coverage, {
    int positionMs = 0,
    int? openingId,
  }) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'dev.flutter.pigeon.immich_mobile.ImmersiveEvents.closed',
      ImmersiveEvents.pigeonChannelCodec.encodeMessage(<Object?>[
        openingId ?? immersiveOpeningIds.last,
        immersiveUrls.last,
        ImmersiveStereoLayout.mono,
        coverage,
        positionMs,
      ]),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  final panoramaButton = find.byTooltip('360°');
  final kebabMenu = find.byIcon(Icons.more_vert_rounded);
  final favoriteButton = find.byType(ImmichIconButton);

  RemoteAsset owned({AssetType type = .image, String? localId, int? width, int? height, String? name}) =>
      RemoteAssetFactory.create(
        ownerId: context.currentUser.id,
        type: type,
        localId: localId,
        width: width,
        height: height,
        name: name,
      );

  /// Pumps the top bar under a real router whose panorama route renders a stub page, so a push can be observed.
  /// [panoramaVideoSupported] tells whether the platform has the native 360° video player. [forcedPanoramas], when
  /// given, are the keys of the assets the user chose to view as 360°, else they come from the store.
  Future<RootStackRouter> pumpTopBar(
    WidgetTester tester,
    BaseAsset asset, {
    ProjectionType? projectionType,
    Set<String>? forcedPanoramas,
    bool readonly = false,
    bool locked = false,
    bool showingDetails = false,
    bool panoramaVideoSupported = false,
    AppConfig? appConfig,
    bool horizonOs = false,
    VideoPlayerState? playerState,
    ExifInfo? exif,
    List<Override> extraOverrides = const [],
  }) async {
    final router = RootStackRouter.build(
      routes: [
        AutoRoute(
          path: '/',
          initial: true,
          page: PageInfo('Viewer', builder: (_) => const Scaffold(appBar: ViewerTopAppBar())),
        ),
        AutoRoute(
          path: '/panorama',
          page: PageInfo(
            PanoramaViewerRoute.name,
            builder: (data) => Text('panorama ${data.argsAs<PanoramaViewerRouteArgs>().asset.id}'),
          ),
        ),
      ],
    );

    // Starts from an empty tree so a second pump in the same test gets a fresh ProviderScope
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: locales.values.toList(),
        path: translationsPath,
        startLocale: locales.values.first,
        fallbackLocale: locales.values.first,
        saveLocale: false,
        useFallbackTranslations: true,
        assetLoader: const CodegenLoader(),
        child: ProviderScope(
          overrides: [
            ...context.overrides,
            timelineServiceProvider.overrideWithValue(timeline),
            assetViewerProvider.overrideWith(
              () => _SeededAssetViewerNotifier(AssetViewerState(currentAsset: asset, showingDetails: showingDetails)),
            ),
            assetExifProvider(
              asset,
            ).overrideWith((ref) => Stream.value(exif ?? ExifInfo(projectionType: projectionType))),
            currentRemoteAlbumProvider.overrideWith(_NoAlbumNotifier.new),
            readonlyModeProvider.overrideWith(() => _FixedReadonlyModeNotifier(readonly)),
            // Listed after the context overrides so it replaces their default of false
            inLockedViewProvider.overrideWithValue(locked),
            panorama360VideoSupportedProvider.overrideWithValue(panoramaVideoSupported),
            sphericalVideoApiProvider.overrideWithValue(sphericalVideoApi),
            storageRepositoryProvider.overrideWithValue(storage),
            sphericalProbeServiceProvider.overrideWithValue(probes),
            dualFisheyeCalibrationServiceProvider.overrideWithValue(calibrations),
            // The players of the phones and the headset play two streams; the test runs on neither. No other file of
            // a split pair on the device nor on the server.
            rawVideoPlaybackSupportProvider.overrideWithValue(const RawVideoPlaybackSupport(twoStreams: true)),
            rawAssetInputsProvider.overrideWith(
              (ref) => RawAssetInputs(
                local: () => noSiblingsOnDevice,
                remote: () => noSiblingsOnServer,
                storage: storage,
                probes: probes,
                calibrations: calibrations,
              ),
            ),
            videoPlayerProvider(asset.id).overrideWith((ref) => _RecordingVideoPlayer(calls, initial: playerState)),
            spatialVideoApiProvider.overrideWithValue(spatialVideoApi),
            videoDecoderApiProvider.overrideWithValue(decoderApi),
            if (appConfig != null) appConfigProvider.overrideWithValue(appConfig),
            isHorizonOsProvider.overrideWith((ref) => horizonOs),
            immersiveApiProvider.overrideWithValue(immersiveApi),
            if (forcedPanoramas != null)
              forcedPanoramaAssetsProvider.overrideWith(() => _SeededForcedPanoramas(forcedPanoramas)),
            immersiveGPanoClientProvider.overrideWithValue(
              MockClient((request) async {
                previewRequests.add(request.url);
                return http.Response.bytes((previewXmp ?? '').codeUnits, 206);
              }),
            ),
            videoSourceClientProvider.overrideWithValue(
              MockClient((request) async {
                sizeRequests.add(request);
                final size = request.url.path.endsWith('/original') ? originalSize : transcodedSize;
                return http.Response('', 200, headers: {'content-length': '$size'});
              }),
            ),
            ...extraOverrides,
          ],
          child: Builder(
            builder: (context) => MaterialApp.router(
              debugShowCheckedModeBanner: false,
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              routerConfig: router.config(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  group('ViewerTopAppBar 360 button', () {
    testWidgets('is shown for an equirectangular image, next to the regular actions', (tester) async {
      await pumpTopBar(tester, owned(), projectionType: .equirectangular);

      expect(panoramaButton, findsOneWidget);
      expect(find.byIcon(Icons.threesixty_rounded), findsOneWidget);
      expect(kebabMenu, findsOneWidget);
      expect(favoriteButton, findsOneWidget);
    });

    testWidgets('is hidden for an image that is not a panorama', (tester) async {
      for (final projectionType in [null, ProjectionType.none, ProjectionType.cubemap]) {
        await pumpTopBar(tester, owned(), projectionType: projectionType);

        expect(panoramaButton, findsNothing, reason: 'projection type $projectionType');
        expect(kebabMenu, findsOneWidget, reason: 'projection type $projectionType');
      }
    });

    testWidgets('is hidden for an equirectangular video where the platform has no 360° video player', (tester) async {
      await pumpTopBar(tester, owned(type: .video), projectionType: .equirectangular);

      expect(panoramaButton, findsNothing);
      expect(kebabMenu, findsOneWidget);
    });

    testWidgets('is shown for an equirectangular video where the platform has a 360° video player', (tester) async {
      await pumpTopBar(tester, owned(type: .video), projectionType: .equirectangular, panoramaVideoSupported: true);

      expect(panoramaButton, findsOneWidget);
      expect(kebabMenu, findsOneWidget);
      expect(favoriteButton, findsOneWidget);
    });

    testWidgets('is hidden for a video that is not a panorama', (tester) async {
      for (final projectionType in [null, ProjectionType.none, ProjectionType.cubemap]) {
        await pumpTopBar(tester, owned(type: .video), projectionType: projectionType, panoramaVideoSupported: true);

        expect(panoramaButton, findsNothing, reason: 'projection type $projectionType');
        expect(kebabMenu, findsOneWidget, reason: 'projection type $projectionType');
      }
    });

    testWidgets('stays available in readonly mode while the other actions are hidden', (tester) async {
      await pumpTopBar(tester, owned(), projectionType: .equirectangular, readonly: true);

      expect(panoramaButton, findsOneWidget);
      expect(kebabMenu, findsNothing);
      expect(favoriteButton, findsNothing);
    });

    testWidgets('leaves no actions in readonly mode for an image that is not a panorama', (tester) async {
      await pumpTopBar(tester, owned(), readonly: true);

      expect(panoramaButton, findsNothing);
      expect(kebabMenu, findsNothing);
      expect(favoriteButton, findsNothing);
    });

    testWidgets('is shown next to the kebab menu in the locked view', (tester) async {
      await pumpTopBar(tester, owned(), projectionType: .equirectangular, locked: true);

      expect(panoramaButton, findsOneWidget);
      expect(kebabMenu, findsOneWidget);
      expect(favoriteButton, findsNothing, reason: 'the locked view only keeps the kebab menu');
      final row = find.ancestor(of: panoramaButton, matching: find.byType(Row)).first;
      expect(find.descendant(of: row, matching: kebabMenu), findsOneWidget);
    });

    testWidgets('is hidden with every other action while the details are showing', (tester) async {
      await pumpTopBar(tester, owned(), projectionType: .equirectangular, showingDetails: true);

      expect(panoramaButton, findsNothing);
      expect(kebabMenu, findsNothing);
      expect(favoriteButton, findsNothing);
      expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget, reason: 'the back button stays');
    });

    testWidgets('opens the panorama viewer for the current asset', (tester) async {
      final asset = owned();
      final router = await pumpTopBar(tester, asset, projectionType: .equirectangular, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(router.current.name, PanoramaViewerRoute.name);
      expect(router.current.argsAs<PanoramaViewerRouteArgs>().asset, asset);
      expect(find.text('panorama ${asset.id}'), findsOneWidget);
      verifyNever(() => sphericalVideoApi.open(any(), any(), any(), any(), any(), any(), any(), any(), any(), any()));
      verifyNever(
        () => immersiveApi.open(
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      );
    });

    testWidgets('stops a video, then plays its transcoded stream in the native 360° player', (tester) async {
      final asset = owned(type: .video);
      final router = await pumpTopBar(tester, asset, projectionType: .equirectangular, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(calls, ['suspend', 'open'], reason: 'the viewer must not play nor buffer behind the 360° player');
      final captured = verify(
        () => sphericalVideoApi.open(
          captureAny(),
          captureAny(),
          captureAny(),
          captureAny(),
          captureAny(),
          captureAny(),
          captureAny(),
          captureAny(),
          any(),
          any(),
        ),
      ).captured;
      expect(captured, [
        '${PresentationContext.serverEndpoint}/assets/${asset.id}/video/playback',
        <String, String>{},
        asset.name,
        'Close',
        'Unable to play video',
        StereoLayout.mono,
        englishVideoPlayerLabels,
        SphereCoverage.full,
      ]);
      expect(router.current.name, isNot(PanoramaViewerRoute.name), reason: 'the photo viewer is for images only');
      verifyNever(() => storage.getFileForAsset(any()));
    });

    // The Windows session of 1 Dec 2026 (queue, desktop build 39): the 360° player of a computer started the video
    // again from 0:00
    testWidgets('carries a video on in the 360° player of a computer from where the viewer plays it', (tester) async {
      for (final (status, expected) in [
        (VideoPlaybackStatus.playing, 12000),
        (VideoPlaybackStatus.paused, 12000),
        (VideoPlaybackStatus.completed, 0),
      ]) {
        calls.clear();
        clearInteractions(sphericalVideoApi);
        final asset = owned(type: .video);
        await pumpTopBar(
          tester,
          asset,
          projectionType: .equirectangular,
          panoramaVideoSupported: true,
          playerState: VideoPlayerState(
            position: const Duration(seconds: 12),
            duration: const Duration(minutes: 1),
            status: status,
          ),
        );
        // The video viewer keeps its player alive meanwhile
        final container = ProviderScope.containerOf(tester.element(find.byType(ViewerTopAppBar)));
        final subscription = container.listen(videoPlayerProvider(asset.id), (_, _) {});

        await tester.tap(panoramaButton);
        await tester.pumpAndSettle();

        expect(calls, ['suspend', 'open']);
        final url = '${PresentationContext.serverEndpoint}/assets/${asset.id}/video/playback';
        expect(SphericalStarts.instance.take(url)?.inMilliseconds, expected, reason: '$status');
        subscription.close();
      }
    });

    // The black second of the Windows session of 1 Dec 2026: the frame the viewer shows is taken while its player still
    // draws it, then handed to the 360° player of the URL opened
    testWidgets("takes the viewer's frame before its player stops, and posts it for the URL it opens", (tester) async {
      final asset = owned(type: .video);
      await pumpTopBar(tester, asset, projectionType: .equirectangular, panoramaVideoSupported: true);
      // The video viewer keeps its player alive meanwhile, and its view on screen lends what it shows to that player
      final container = ProviderScope.containerOf(tester.element(find.byType(ViewerTopAppBar)));
      final subscription = container.listen(videoPlayerProvider(asset.id), (_, _) {});
      final owner = container.read(videoPlayerProvider(asset.id).notifier);
      final image = (await tester.runAsync(() => createTestImage(width: 16, height: 9, cache: false)))!;
      Future<ui.Image?> grab() async {
        calls.add('grab');
        return image;
      }

      DesktopVideoStills.instance.lend(owner, grab);
      addTearDown(() => DesktopVideoStills.instance.takeBack(owner, grab));

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(calls, ['grab', 'suspend', 'open'], reason: 'a stopped player may show nothing');
      // The open of a computer takes it there (desktop_spherical_start_test); the mock player here leaves it
      final url = '${PresentationContext.serverEndpoint}/assets/${asset.id}/video/playback';
      expect(SphericalStarts.instance.takeStill(url), same(image));
      image.dispose();
      subscription.close();
    });

    testWidgets("disposes the viewer's frame it took when the open fails before the frame is posted", (tester) async {
      final asset = owned(type: .video);
      await pumpTopBar(tester, asset, projectionType: .equirectangular, panoramaVideoSupported: true);
      final container = ProviderScope.containerOf(tester.element(find.byType(ViewerTopAppBar)));
      final subscription = container.listen(videoPlayerProvider(asset.id), (_, _) {});
      final owner = container.read(videoPlayerProvider(asset.id).notifier) as _RecordingVideoPlayer;
      owner.suspendFailure = StateError('the player is gone');
      final image = (await tester.runAsync(() => createTestImage(width: 16, height: 9, cache: false)))!;
      Future<ui.Image?> grab() async => image;
      DesktopVideoStills.instance.lend(owner, grab);
      addTearDown(() => DesktopVideoStills.instance.takeBack(owner, grab));

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(calls, ['suspend', 'resume']);
      expect(image.debugDisposed, isTrue, reason: 'left to the finalizer before');
      subscription.close();
    });

    testWidgets('plays the copy on the phone in the native 360° player, like the viewer', (tester) async {
      final asset = owned(type: .video, localId: 'local-1');
      final file = File('/storage/emulated/0/DCIM/Camera/VID_360.mp4');
      when(() => storage.getFileForAsset('local-1')).thenAnswer((_) async => file);
      await pumpTopBar(tester, asset, projectionType: .equirectangular, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      final url = verify(
        () => sphericalVideoApi.open(captureAny(), any(), any(), any(), any(), any(), any(), any(), any(), any()),
      ).captured.single;
      expect(url, file.uri.toString());
      expect(url, startsWith('file:///'));
    });

    testWidgets('streams from the server when the copy on the phone cannot be read', (tester) async {
      final asset = owned(type: .video, localId: 'local-1');
      when(() => storage.getFileForAsset('local-1')).thenAnswer((_) async => null);
      await pumpTopBar(tester, asset, projectionType: .equirectangular, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      final url = verify(
        () => sphericalVideoApi.open(captureAny(), any(), any(), any(), any(), any(), any(), any(), any(), any()),
      ).captured.single;
      expect(url, '${PresentationContext.serverEndpoint}/assets/${asset.id}/video/playback');
    });

    testWidgets('gives the viewer its video back when the native 360° player cannot open', (tester) async {
      when(
        () => sphericalVideoApi.open(any(), any(), any(), any(), any(), any(), any(), any(), any(), any()),
      ).thenThrow(PlatformException(code: 'channel-error'));
      await pumpTopBar(tester, owned(type: .video), projectionType: .equirectangular, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(calls, ['suspend', 'resume']);
    });

    testWidgets('plays the original video in the native 360° player when the settings ask for it', (tester) async {
      final asset = owned(type: .video);
      await pumpTopBar(
        tester,
        asset,
        projectionType: .equirectangular,
        panoramaVideoSupported: true,
        appConfig: const AppConfig(viewer: ViewerConfig(loadOriginalVideo: true)),
      );

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      final url = verify(
        () => sphericalVideoApi.open(captureAny(), any(), any(), any(), any(), any(), any(), any(), any(), any()),
      ).captured.single;
      expect(url, '${PresentationContext.serverEndpoint}/assets/${asset.id}/original');
    });

    testWidgets('tells the native 360° player the 3D layout the video dimensions suggest', (tester) async {
      for (final (width, height, expected) in [
        (5760, 5760, StereoLayout.topBottom),
        (7680, 1920, StereoLayout.leftRight),
        (5760, 2880, StereoLayout.mono),
      ]) {
        clearInteractions(sphericalVideoApi);
        final asset = owned(type: .video, width: width, height: height);
        await pumpTopBar(tester, asset, projectionType: .equirectangular, panoramaVideoSupported: true);

        await tester.tap(panoramaButton);
        await tester.pumpAndSettle();

        final captured = verify(
          () => sphericalVideoApi.open(
            any(),
            any(),
            any(),
            any(),
            any(),
            captureAny(),
            captureAny(),
            captureAny(),
            any(),
            any(),
          ),
        ).captured;
        expect(captured, [expected, englishVideoPlayerLabels, SphereCoverage.full], reason: '$width x $height');
      }
    });

    testWidgets('tells the native 360° player a VR180 video by its name: two eyes side by side, the front half', (
      tester,
    ) async {
      final asset = owned(type: .video, width: 5760, height: 2880, name: 'trip_VR180.mp4');
      await pumpTopBar(tester, asset, projectionType: .equirectangular, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      final captured = verify(
        () =>
            sphericalVideoApi.open(any(), any(), any(), any(), any(), captureAny(), any(), captureAny(), any(), any()),
      ).captured;
      expect(captured, [StereoLayout.leftRight, SphereCoverage.half]);
    });

    testWidgets('tells the native 360° player what the file declares, read from the copy on the phone', (tester) async {
      final asset = owned(type: .video, localId: 'local-1', width: 4096, height: 2048);
      final file = File('/storage/emulated/0/DCIM/Camera/VID_VR.mp4');
      when(() => storage.getFileForAsset('local-1')).thenAnswer((_) async => file);
      probes.result = const SphericalProbe(
        stereo: StereoLayout.topBottom,
        halfSphere: true,
        hasSphericalMetadata: true,
      );
      await pumpTopBar(tester, asset, projectionType: .equirectangular, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      final captured = verify(
        () =>
            sphericalVideoApi.open(any(), any(), any(), any(), any(), captureAny(), any(), captureAny(), any(), any()),
      ).captured;
      expect(captured, [StereoLayout.topBottom, SphereCoverage.half]);
      expect(probes.probed, [(asset, file)]);
    });

    testWidgets('prefers the coverage the user picked for the asset', (tester) async {
      final asset = owned(type: .video, width: 5760, height: 2880, name: 'trip_VR180.mp4');
      await StoreService.I.put(StoreKey.sphereCoverageOverrides, '{"${asset.id}":"full"}');
      await pumpTopBar(tester, asset, projectionType: .equirectangular, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      final captured = verify(
        () =>
            sphericalVideoApi.open(any(), any(), any(), any(), any(), captureAny(), any(), captureAny(), any(), any()),
      ).captured;
      expect(captured, [StereoLayout.mono, SphereCoverage.full]);
    });

    testWidgets('remembers the coverage picked in the native 360° player, and forgets it back on the guess', (
      tester,
    ) async {
      final asset = owned(type: .video, width: 5760, height: 2880);
      Future<void> closePlayer(SphereCoverage coverage) async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'dev.flutter.pigeon.immich_mobile.SphericalVideoEvents.closed',
          SphericalVideoEvents.pigeonChannelCodec.encodeMessage(<Object?>[StereoLayout.leftRight, coverage]),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      await pumpTopBar(tester, asset, projectionType: .equirectangular, panoramaVideoSupported: true);
      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();
      await closePlayer(SphereCoverage.half);

      expect(StoreService.I.tryGet(StoreKey.sphereCoverageOverrides), '{"${asset.id}":"half"}');

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();
      expect(
        verify(
          () => sphericalVideoApi.open(any(), any(), any(), any(), any(), any(), any(), captureAny(), any(), any()),
        ).captured,
        [SphereCoverage.full, SphereCoverage.half],
        reason: 'opens with the coverage picked last time',
      );
      await closePlayer(SphereCoverage.full);

      expect(StoreService.I.tryGet(StoreKey.sphereCoverageOverrides), '{}');
    });
  });

  group('ViewerTopAppBar 360 button for the raw files of Insta360 cameras', () {
    const unsupportedMessage =
        'This recording is split in two files, one per lens, and VID_20240908_133036_00_002.insv was not found next '
        'to it. Keep both files together (same folder, or both on the server), or export the video from the camera '
        'app.';

    testWidgets('is shown for a .insp photo the server flags nothing for, and opens the panorama viewer', (
      tester,
    ) async {
      final asset = owned(name: 'IMG_20240908_133036_00_001.insp', width: 11968, height: 5984);
      final router = await pumpTopBar(tester, asset, projectionType: .none);

      expect(panoramaButton, findsOneWidget);
      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(router.current.name, PanoramaViewerRoute.name);
    });

    testWidgets('plays a side by side .insv in the native 360° player with its calibration, as one picture', (
      tester,
    ) async {
      final asset = owned(type: .video, name: 'VID_20240908_133036_00_002.insv', width: 5760, height: 2880);
      await pumpTopBar(tester, asset, projectionType: .none, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      final captured = verify(
        () => sphericalVideoApi.open(
          any(),
          any(),
          any(),
          any(),
          any(),
          captureAny(),
          any(),
          captureAny(),
          any(),
          captureAny(),
        ),
      ).captured;
      expect(captured[0], StereoLayout.mono);
      expect(captured[1], SphereCoverage.full);
      final json = jsonDecode(captured[2] as String) as Map;
      expect(json['kind'], 'dualFisheye');
      expect((json['version'], json['layout']), (2, 'sideBySide'));
      expect((json['frameWidth'], json['frameHeight']), (5760, 2880));
      expect(calibrations.askedInputs, hasLength(1));
    });

    testWidgets('stabilises a raw video: the switch shows as the player opens, the table follows', (tester) async {
      calibrations.motionFile = insta360SliceVideo(insta360X4MotionSlice, indexed: true);
      final asset = owned(type: .video, name: 'VID_20240908_133036_00_002.insv', width: 5760, height: 2880);
      await pumpTopBar(
        tester,
        asset,
        projectionType: .none,
        panoramaVideoSupported: true,
        extraOverrides: [
          videoStabilizationSupportedProvider.overrideWithValue(true),
          rawStabilizationBuilderProvider.overrideWithValue(buildRawStabilization),
        ],
      );

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      // The player opens at once with the switch, on as the setting says; the table comes after, for the same URL
      expect(calls, ['suspend', 'stabilization on pending', 'open', 'stabilization on 6 frames']);
      final urls = verify(
        () => sphericalVideoApi.setStabilization(captureAny(), any(), any(), any(), any(), any()),
      ).captured;
      final opened = verify(
        () => sphericalVideoApi.open(captureAny(), any(), any(), any(), any(), any(), any(), any(), any(), any()),
      ).captured.single;
      expect(urls, [opened, opened]);
    });

    testWidgets('tells the player of a raw video without a track, the switch off as set', (tester) async {
      final asset = owned(type: .video, name: 'VID_20240908_133036_00_002.insv', width: 5760, height: 2880);
      await pumpTopBar(
        tester,
        asset,
        projectionType: .none,
        panoramaVideoSupported: true,
        appConfig: const AppConfig(viewer: ViewerConfig(stabilizeVideos: false)),
        extraOverrides: [
          videoStabilizationSupportedProvider.overrideWithValue(true),
          rawStabilizationBuilderProvider.overrideWithValue(buildRawStabilization),
        ],
      );

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      // No file to read the track from (the fake opens none): the switch hides again
      expect(calls, ['suspend', 'stabilization off pending', 'open', 'stabilization off none']);
    });

    testWidgets('tells the player the gyroscope choice of the 360° viewers before it opens (issue 20)', (tester) async {
      final asset = owned(type: .video, name: 'VID_20240908_133036_00_002.insv', width: 5760, height: 2880);
      await pumpTopBar(
        tester,
        asset,
        projectionType: .none,
        panoramaVideoSupported: true,
        appConfig: const AppConfig(viewer: ViewerConfig(panoramaGyroscope: true)),
      );

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(motions, ['true before open']);
      expect(calls, ['suspend', 'open']);
    });

    testWidgets('opens the player with the gyroscope off by default, as the photo viewer', (tester) async {
      final asset = owned(type: .video, name: 'VID_20240908_133036_00_002.insv', width: 5760, height: 2880);
      await pumpTopBar(tester, asset, projectionType: .none, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(motions, ['false before open']);
    });

    testWidgets('sends nothing about the stabilisation where the player does not apply it', (tester) async {
      final asset = owned(type: .video, name: 'VID_20240908_133036_00_002.insv', width: 5760, height: 2880);
      await pumpTopBar(tester, asset, projectionType: .none, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(calls, ['suspend', 'open']);
      verifyNever(() => sphericalVideoApi.setStabilization(any(), any(), any(), any(), any(), any()));
    });

    testWidgets('says which file of a split recording is missing, and opens nothing', (tester) async {
      final asset = owned(type: .video, name: 'VID_20240908_133036_10_002.insv', width: 2880, height: 2880);
      await pumpTopBar(tester, asset, projectionType: .none, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(find.text(unsupportedMessage), findsOneWidget);
      expect(calls, isEmpty, reason: 'the viewer keeps playing');
      verifyNever(() => sphericalVideoApi.open(any(), any(), any(), any(), any(), any(), any(), any(), any(), any()));
    });

    testWidgets('says so too when the file declares one lens though the server gave no size', (tester) async {
      probes.result = const SphericalProbe(
        codec: 'hvc1',
        codedWidth: 2880,
        codedHeight: 2880,
        tracks: [ProbedTrack(index: 0, handlerType: 'vide', codec: 'hvc1', codedWidth: 2880, codedHeight: 2880)],
      );
      final asset = owned(type: .video, name: 'VID_20240908_133036_10_002.insv');
      await pumpTopBar(tester, asset, projectionType: .none, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(find.text(unsupportedMessage), findsOneWidget);
      verifyNever(() => sphericalVideoApi.open(any(), any(), any(), any(), any(), any(), any(), any(), any(), any()));
    });

    testWidgets('opens a raw video in the immersive viewer of a Meta Quest with its calibration', (tester) async {
      final asset = owned(type: .video, name: 'VID_20240908_133036_00_002.insv', width: 5760, height: 2880);
      await pumpTopBar(tester, asset, projectionType: .none, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      final captured = verify(
        () => immersiveApi.open(
          any(),
          any(),
          true,
          any(),
          captureAny(),
          any(),
          any(),
          any(),
          any(),
          any(),
          captureAny(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).captured;
      expect(captured[0], ImmersiveStereoLayout.mono);
      expect((jsonDecode(captured[1] as String) as Map)['frameWidth'], 5760);
    });

    testWidgets('says which file of a split recording is missing on a Meta Quest too', (tester) async {
      final asset = owned(type: .video, name: 'VID_20240908_133036_10_002.insv', width: 2880, height: 2880);
      await pumpTopBar(tester, asset, projectionType: .none, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(find.text(unsupportedMessage), findsOneWidget);
      verifyNever(
        () => immersiveApi.open(
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      );
    });
  });

  group('ViewerTopAppBar 360 button on a Meta Quest', () {
    const server = PresentationContext.serverEndpoint;

    testWidgets('is also shown for an equirectangular video', (tester) async {
      await pumpTopBar(tester, owned(type: .video), projectionType: .equirectangular, horizonOs: true);

      expect(panoramaButton, findsOneWidget);
      expect(kebabMenu, findsOneWidget);
    });

    testWidgets('stays hidden for media that are not panoramas', (tester) async {
      for (final type in [AssetType.image, AssetType.video]) {
        await pumpTopBar(tester, owned(type: type), projectionType: .none, horizonOs: true);

        expect(panoramaButton, findsNothing, reason: 'type $type');
      }
    });

    testWidgets('opens a photo in the immersive viewer with its original', (tester) async {
      final asset = owned();
      final router = await pumpTopBar(tester, asset, projectionType: .equirectangular, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      verify(
        () => immersiveApi.open(
          '$server/assets/${asset.id}/original?edited=false',
          any(),
          false,
          asset.name,
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).called(1);
      expect(router.current.name, isNot(PanoramaViewerRoute.name), reason: 'the 2D panorama viewer is not used');
    });

    testWidgets('tells the immersive viewer the 3D layout the dimensions suggest, with the labels', (tester) async {
      for (final (type, width, height, expected) in [
        (AssetType.image, 4096, 4096, ImmersiveStereoLayout.topBottom),
        (AssetType.video, 7680, 1920, ImmersiveStereoLayout.leftRight),
        (AssetType.image, 6080, 3040, ImmersiveStereoLayout.mono),
        (AssetType.video, null, null, ImmersiveStereoLayout.mono),
      ]) {
        clearInteractions(immersiveApi);
        previewRequests.clear();
        final asset = owned(type: type, width: width, height: height);
        await pumpTopBar(tester, asset, projectionType: .equirectangular, horizonOs: true);

        await tester.tap(panoramaButton);
        await tester.pumpAndSettle();

        final captured = verify(
          () => immersiveApi.open(
            any(),
            any(),
            any(),
            any(),
            captureAny(),
            captureAny(),
            captureAny(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            kiosk: any(named: 'kiosk'),
            sourceNotice: any(named: 'sourceNotice'),
            sourceRefusal: any(named: 'sourceRefusal'),
            gaussianSplats: any(named: 'gaussianSplats'),
            watchMinDurationMs: any(named: 'watchMinDurationMs'),
            startNotice: any(named: 'startNotice'),
            slideshowSeconds: any(named: 'slideshowSeconds'),
            slideshowBackground: any(named: 'slideshowBackground'),
            slideshowTransition: any(named: 'slideshowTransition'),
          ),
        ).captured;
        expect(captured, [
          expected,
          {
            ...englishGeneratedPanoramaLabels,
            ...englishPlaybackLabels,
            ...englishStabilizationLabels,
            ...englishViewerLabels,
          },
          ImmersiveSphereCoverage.full,
        ], reason: '$type $width x $height');
        // Only a photo that looks 3D is checked for a partial panorama
        final checked = type == AssetType.image && expected != ImmersiveStereoLayout.mono;
        expect(previewRequests, hasLength(checked ? 1 : 0), reason: '$type $width x $height');
      }
    });

    testWidgets('opens a partial panorama mono, whatever its aspect ratio', (tester) async {
      // A 4:1 band of the sphere, which its dimensions alone would take for a side by side 3D photo
      previewXmp =
          '<rdf:Description GPano:FullPanoWidthPixels="8704" GPano:FullPanoHeightPixels="4352" '
          'GPano:CroppedAreaLeftPixels="0" GPano:CroppedAreaTopPixels="1088" '
          'GPano:CroppedAreaImageWidthPixels="8704" GPano:CroppedAreaImageHeightPixels="2176"/>';
      final asset = owned(width: 8704, height: 2176);
      await pumpTopBar(tester, asset, projectionType: .equirectangular, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      final layout = verify(
        () => immersiveApi.open(
          any(),
          any(),
          any(),
          any(),
          captureAny(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).captured.single;
      expect(layout, ImmersiveStereoLayout.mono);
      expect(previewRequests, [Uri.parse('$server/assets/${asset.id}/thumbnail?size=preview&edited=false')]);
    });

    testWidgets('keeps the 3D layout of a full sphere whose crop tags cover all of it', (tester) async {
      previewXmp =
          '<rdf:Description GPano:FullPanoWidthPixels="4096" GPano:FullPanoHeightPixels="2048" '
          'GPano:CroppedAreaLeftPixels="0" GPano:CroppedAreaTopPixels="0" '
          'GPano:CroppedAreaImageWidthPixels="4096" GPano:CroppedAreaImageHeightPixels="2048"/>';
      await pumpTopBar(tester, owned(width: 4096, height: 4096), projectionType: .equirectangular, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      final layout = verify(
        () => immersiveApi.open(
          any(),
          any(),
          any(),
          any(),
          captureAny(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).captured.single;
      expect(layout, ImmersiveStereoLayout.topBottom);
    });

    testWidgets('tells the immersive viewer the coverage: a VR180 photo by its name, a video by its file', (
      tester,
    ) async {
      const declaredHalf = SphericalProbe(halfSphere: true, hasSphericalMetadata: true);
      for (final (asset, probe, layout, coverage) in [
        (
          owned(width: 5760, height: 2880, name: 'IMG_VR180.jpg'),
          null,
          ImmersiveStereoLayout.leftRight,
          ImmersiveSphereCoverage.half,
        ),
        (
          owned(type: .video, width: 4096, height: 2048),
          declaredHalf,
          ImmersiveStereoLayout.leftRight,
          ImmersiveSphereCoverage.half,
        ),
        (
          owned(type: .video, width: 4096, height: 2048),
          null,
          ImmersiveStereoLayout.mono,
          ImmersiveSphereCoverage.full,
        ),
        // A half sphere crop: the left eye of a Google VR180 photo
        (owned(width: 4096, height: 4096), null, ImmersiveStereoLayout.mono, ImmersiveSphereCoverage.half),
      ]) {
        clearInteractions(immersiveApi);
        probes.result = probe;
        previewXmp = asset.width == asset.height
            ? '<rdf:Description GPano:FullPanoWidthPixels="8192" GPano:FullPanoHeightPixels="4096" '
                  'GPano:CroppedAreaLeftPixels="2048" GPano:CroppedAreaTopPixels="0" '
                  'GPano:CroppedAreaImageWidthPixels="4096" GPano:CroppedAreaImageHeightPixels="4096"/>'
            : null;
        await pumpTopBar(tester, asset, projectionType: .equirectangular, horizonOs: true);

        await tester.tap(panoramaButton);
        await tester.pumpAndSettle();

        final captured = verify(
          () => immersiveApi.open(
            any(),
            any(),
            any(),
            any(),
            captureAny(),
            any(),
            captureAny(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            kiosk: any(named: 'kiosk'),
            sourceNotice: any(named: 'sourceNotice'),
            sourceRefusal: any(named: 'sourceRefusal'),
            gaussianSplats: any(named: 'gaussianSplats'),
            watchMinDurationMs: any(named: 'watchMinDurationMs'),
            startNotice: any(named: 'startNotice'),
            slideshowSeconds: any(named: 'slideshowSeconds'),
            slideshowBackground: any(named: 'slideshowBackground'),
            slideshowTransition: any(named: 'slideshowTransition'),
          ),
        ).captured;
        expect(captured, [layout, coverage], reason: asset.name);
      }
    });

    testWidgets('prefers the coverage the user picked for the asset in the immersive viewer', (tester) async {
      final asset = owned(type: .video, width: 5760, height: 2880, name: 'trip_VR180.mp4');
      await StoreService.I.put(StoreKey.sphereCoverageOverrides, '{"${asset.id}":"full"}');
      await pumpTopBar(tester, asset, projectionType: .equirectangular, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      final captured = verify(
        () => immersiveApi.open(
          any(),
          any(),
          any(),
          any(),
          captureAny(),
          any(),
          captureAny(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).captured;
      expect(captured, [ImmersiveStereoLayout.mono, ImmersiveSphereCoverage.full]);
    });

    testWidgets('stops a video, then opens its original in the immersive viewer whatever the setting', (tester) async {
      for (final loadOriginalVideo in [false, true]) {
        calls.clear();
        clearInteractions(immersiveApi);
        final asset = owned(type: .video);
        await pumpTopBar(
          tester,
          asset,
          projectionType: .equirectangular,
          horizonOs: true,
          appConfig: AppConfig(viewer: ViewerConfig(loadOriginalVideo: loadOriginalVideo)),
        );

        await tester.tap(panoramaButton);
        await tester.pumpAndSettle();

        expect(calls, ['suspend', 'immersive'], reason: 'loadOriginalVideo $loadOriginalVideo');
        verify(
          () => immersiveApi.open(
            '$server/assets/${asset.id}/original',
            any(),
            true,
            asset.name,
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            kiosk: any(named: 'kiosk'),
            sourceNotice: any(named: 'sourceNotice'),
            sourceRefusal: any(named: 'sourceRefusal'),
            gaussianSplats: any(named: 'gaussianSplats'),
            watchMinDurationMs: any(named: 'watchMinDurationMs'),
            startNotice: any(named: 'startNotice'),
            slideshowSeconds: any(named: 'slideshowSeconds'),
            slideshowBackground: any(named: 'slideshowBackground'),
            slideshowTransition: any(named: 'slideshowTransition'),
          ),
        ).called(1);
        verifyNever(() => sphericalVideoApi.open(any(), any(), any(), any(), any(), any(), any(), any(), any(), any()));
      }
    });

    testWidgets('plays the copy on the headset in the immersive viewer, like the viewer', (tester) async {
      final asset = owned(type: .video, localId: 'local-1');
      final file = File('/storage/emulated/0/Oculus/VideoShots/VID_360.mp4');
      when(() => storage.getFileForAsset('local-1')).thenAnswer((_) async => file);
      await pumpTopBar(tester, asset, projectionType: .equirectangular, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      verify(
        () => immersiveApi.open(
          file.uri.toString(),
          any(),
          true,
          asset.name,
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).called(1);
    });

    testWidgets('opens the original when the copy on the headset cannot be read', (tester) async {
      final asset = owned(type: .video, localId: 'local-1');
      when(() => storage.getFileForAsset('local-1')).thenAnswer((_) async => null);
      await pumpTopBar(tester, asset, projectionType: .equirectangular, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      verify(
        () => immersiveApi.open(
          '$server/assets/${asset.id}/original',
          any(),
          true,
          asset.name,
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).called(1);
    });

    testWidgets('carries a video on in the immersive viewer from where the viewer plays it, and takes it back where '
        'the immersive viewer stopped', (tester) async {
      for (final (status, expected) in [
        (VideoPlaybackStatus.playing, 12000),
        (VideoPlaybackStatus.paused, 12000),
        (VideoPlaybackStatus.completed, 0),
      ]) {
        calls.clear();
        clearInteractions(immersiveApi);
        final asset = owned(type: .video);
        await pumpTopBar(
          tester,
          asset,
          projectionType: .equirectangular,
          horizonOs: true,
          playerState: VideoPlayerState(
            position: const Duration(seconds: 12),
            duration: const Duration(minutes: 1),
            status: status,
          ),
        );

        // The video viewer keeps its player alive meanwhile
        final container = ProviderScope.containerOf(tester.element(find.byType(ViewerTopAppBar)));
        final subscription = container.listen(videoPlayerProvider(asset.id), (_, _) {});
        await tester.tap(panoramaButton);
        await tester.pumpAndSettle();

        final startPosition = verify(
          () => immersiveApi.open(
            any(),
            any(),
            true,
            asset.name,
            any(),
            any(),
            any(),
            captureAny(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            kiosk: any(named: 'kiosk'),
            sourceNotice: any(named: 'sourceNotice'),
            sourceRefusal: any(named: 'sourceRefusal'),
            gaussianSplats: any(named: 'gaussianSplats'),
            watchMinDurationMs: any(named: 'watchMinDurationMs'),
            startNotice: any(named: 'startNotice'),
            slideshowSeconds: any(named: 'slideshowSeconds'),
            slideshowBackground: any(named: 'slideshowBackground'),
            slideshowTransition: any(named: 'slideshowTransition'),
          ),
        ).captured.single;
        expect(startPosition, expected, reason: '$status');

        await closeImmersiveViewer(tester, ImmersiveSphereCoverage.full, positionMs: 30000);
        expect(calls, ['suspend', 'immersive', 'resume at 30000 paused'], reason: '$status');
        subscription.close();
      }
    });

    testWidgets('takes the video back only for the immersive viewer it opened last', (tester) async {
      final asset = owned(type: .video);
      await pumpTopBar(
        tester,
        asset,
        projectionType: .equirectangular,
        horizonOs: true,
        playerState: const VideoPlayerState(
          position: Duration(seconds: 12),
          duration: Duration(minutes: 1),
          status: VideoPlaybackStatus.paused,
        ),
      );
      final container = ProviderScope.containerOf(tester.element(find.byType(ViewerTopAppBar)));
      final subscription = container.listen(videoPlayerProvider(asset.id), (_, _) {});
      addTearDown(subscription.close);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();
      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();
      final [first, second] = immersiveOpeningIds;
      expect(second, isNot(first), reason: 'each opening has its own id');

      // The first viewer closes long after the second one replaced it
      await closeImmersiveViewer(tester, ImmersiveSphereCoverage.half, positionMs: 5000, openingId: first);
      expect(calls, ['suspend', 'immersive', 'suspend', 'immersive']);
      expect(container.read(sphereCoverageOverridesProvider.notifier).get(asset), isNull);

      await closeImmersiveViewer(tester, ImmersiveSphereCoverage.full, positionMs: 30000);
      expect(calls, ['suspend', 'immersive', 'suspend', 'immersive', 'resume at 30000 paused']);
    });

    testWidgets('remembers the coverage the user picked in the immersive viewer', (tester) async {
      final asset = owned(width: 6080, height: 3040);
      await pumpTopBar(tester, asset, projectionType: .equirectangular, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();
      await closeImmersiveViewer(tester, ImmersiveSphereCoverage.half);

      final container = ProviderScope.containerOf(tester.element(find.byType(ViewerTopAppBar)));
      expect(container.read(sphereCoverageOverridesProvider.notifier).get(asset), SphereCoverage.half);
      expect(calls, ['immersive'], reason: 'no video to give back');
    });

    testWidgets('gives the viewer its video back where and as it was when the immersive viewer cannot open', (
      tester,
    ) async {
      when(
        () => immersiveApi.open(
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).thenThrow(PlatformException(code: 'channel-error'));
      await pumpTopBar(
        tester,
        owned(type: .video),
        projectionType: .equirectangular,
        horizonOs: true,
        playerState: const VideoPlayerState(
          position: Duration(milliseconds: 83500),
          duration: Duration(minutes: 2),
          status: VideoPlaybackStatus.playing,
        ),
      );

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      // Stopped before the slow steps, the video does not start over
      expect(calls, ['suspend', 'resume at 83500 playing']);
      expect(find.text('Could not open the immersive viewer'), findsOneWidget);
    });
  });

  group('ViewerTopAppBar 360 button on a Meta Quest, for a media only on the headset', () {
    LocalAsset onHeadset({AssetType type = .image, int? width, int? height}) => LocalAsset(
      id: 'local-1',
      name: type == AssetType.video ? 'VID_360.mp4' : 'IMG_360.jpg',
      type: type,
      width: width,
      height: height,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      playbackStyle: type == AssetType.video ? .video : .image,
      isEdited: false,
    );

    testWidgets('is shown for a video too, without the native 360° player of phones', (tester) async {
      final asset = onHeadset(type: .video);
      await pumpTopBar(tester, asset, forcedPanoramas: {asset.id}, horizonOs: true);

      expect(panoramaButton, findsOneWidget);
    });

    testWidgets('opens a photo in the immersive viewer from its file', (tester) async {
      final asset = onHeadset();
      final file = File('/storage/emulated/0/Pictures/IMG 360 #1.jpg');
      when(() => storage.getFileForAsset(asset.id)).thenAnswer((_) async => file);
      final router = await pumpTopBar(tester, asset, forcedPanoramas: {asset.id}, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      verify(
        () => immersiveApi.open(
          file.uri.toString(),
          any(),
          false,
          asset.name,
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).called(1);
      expect(file.uri.toString(), startsWith('file:///'));
      expect(router.current.name, isNot(PanoramaViewerRoute.name), reason: 'the 2D panorama viewer is not used');
      expect(previewRequests, isEmpty, reason: 'nothing to ask the server');
    });

    testWidgets('stops a video, then plays it in the immersive viewer from its file, as the file declares', (
      tester,
    ) async {
      probes.result = const SphericalProbe(halfSphere: true, hasSphericalMetadata: true);
      final asset = onHeadset(type: .video, width: 4096, height: 2048);
      final file = File('/storage/emulated/0/Oculus/VideoShots/VID_360.mp4');
      when(() => storage.getFileForAsset(asset.id)).thenAnswer((_) async => file);
      await pumpTopBar(tester, asset, forcedPanoramas: {asset.id}, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(calls, ['suspend', 'immersive']);
      final captured = verify(
        () => immersiveApi.open(
          file.uri.toString(),
          any(),
          true,
          asset.name,
          captureAny(),
          any(),
          captureAny(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).captured;
      expect(captured, [ImmersiveStereoLayout.leftRight, ImmersiveSphereCoverage.half]);
      expect(probes.probed, [(asset, file)], reason: 'probed from the file it plays');
    });

    testWidgets('reads the GPano crop of a photo that looks 3D from its file, at its head or at its tail', (
      tester,
    ) async {
      final directory = Directory.systemTemp.createTempSync('immersive_viewer_test');
      addTearDown(() => directory.deleteSync(recursive: true));
      // A 4:1 band of the sphere, which its dimensions alone would take for a side by side 3D photo
      const band =
          '<rdf:Description GPano:FullPanoWidthPixels="8704" GPano:FullPanoHeightPixels="4352" '
          'GPano:CroppedAreaLeftPixels="0" GPano:CroppedAreaTopPixels="1088" '
          'GPano:CroppedAreaImageWidthPixels="8704" GPano:CroppedAreaImageHeightPixels="2176"/>';
      // The left eye of a Google VR180 photo, which its dimensions alone would take for a top and bottom 3D photo
      const halfSphere =
          '<rdf:Description GPano:FullPanoWidthPixels="8192" GPano:FullPanoHeightPixels="4096" '
          'GPano:CroppedAreaLeftPixels="2048" GPano:CroppedAreaTopPixels="0" '
          'GPano:CroppedAreaImageWidthPixels="4096" GPano:CroppedAreaImageHeightPixels="4096"/>';
      final padding = List.filled(300000, 0x20);
      for (final (width, height, content, coverage) in [
        // JPEG keeps its XMP at the head of the file
        (8704, 2176, [...band.codeUnits, ...padding], ImmersiveSphereCoverage.full),
        // Past the head window, at the tail
        (4096, 4096, [...padding, ...halfSphere.codeUnits], ImmersiveSphereCoverage.half),
      ]) {
        calls.clear();
        clearInteractions(immersiveApi);
        final asset = onHeadset(width: width, height: height);
        final file = File('${directory.path}/IMG_${width}x$height.jpg')..writeAsBytesSync(content);
        when(() => storage.getFileForAsset(asset.id)).thenAnswer((_) async => file);
        await pumpTopBar(tester, asset, forcedPanoramas: {asset.id}, horizonOs: true);

        // The file is read for real, away from the fake clock of the test, until the viewer opens
        await tester.runAsync(() async {
          await tester.tap(panoramaButton);
          for (var i = 0; i < 200 && calls.isEmpty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pumpAndSettle();

        final captured = verify(
          () => immersiveApi.open(
            file.uri.toString(),
            any(),
            false,
            asset.name,
            captureAny(),
            any(),
            captureAny(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
            kiosk: any(named: 'kiosk'),
            sourceNotice: any(named: 'sourceNotice'),
            sourceRefusal: any(named: 'sourceRefusal'),
            gaussianSplats: any(named: 'gaussianSplats'),
            watchMinDurationMs: any(named: 'watchMinDurationMs'),
            startNotice: any(named: 'startNotice'),
            slideshowSeconds: any(named: 'slideshowSeconds'),
            slideshowBackground: any(named: 'slideshowBackground'),
            slideshowTransition: any(named: 'slideshowTransition'),
          ),
        ).captured;
        expect(captured, [ImmersiveStereoLayout.mono, coverage], reason: '$width x $height');
      }
      expect(previewRequests, isEmpty);
    });

    testWidgets('opens a photo opened with "Open with" from its temporary copy', (tester) async {
      // Not in the library: a transient asset, with a temporary copy (see ViewIntentAssetResolver)
      const path = '/data/user/0/app.alextran.immich/cache/view_intent/IMG 360 #1.jpg';
      final transient = LocalAsset(
        id: '-1234567',
        name: 'IMG 360 #1.jpg',
        type: AssetType.image,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        playbackStyle: .image,
        isEdited: false,
      );
      when(() => timeline.origin).thenReturn(TimelineOrigin.deepLink);
      await pumpTopBar(tester, transient, forcedPanoramas: {transient.id}, horizonOs: true);
      ProviderScope.containerOf(
        tester.element(find.byType(ViewerTopAppBar)),
      ).read(viewIntentFilePathProvider.notifier).setPath(path);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      verify(
        () => immersiveApi.open(
          File(path).uri.toString(),
          any(),
          false,
          transient.name,
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).called(1);
      verifyNever(() => storage.getFileForAsset(any()));
    });

    testWidgets('stops the video before looking for its file, and starts the immersive viewer where it stopped', (
      tester,
    ) async {
      final asset = onHeadset(type: .video);
      final file = Completer<File?>();
      when(() => storage.getFileForAsset(asset.id)).thenAnswer((_) => file.future);
      await pumpTopBar(
        tester,
        asset,
        forcedPanoramas: {asset.id},
        horizonOs: true,
        playerState: const VideoPlayerState(
          position: Duration(seconds: 12),
          duration: Duration(minutes: 1),
          status: VideoPlaybackStatus.playing,
        ),
      );

      await tester.tap(panoramaButton);
      await tester.pump();
      expect(calls, ['suspend'], reason: 'the copy on the headset may take a while to find');

      file.complete(File('/storage/emulated/0/Oculus/VideoShots/VID_360.mp4'));
      await tester.pumpAndSettle();

      expect(calls, ['suspend', 'immersive']);
      final startPosition = verify(
        () => immersiveApi.open(
          any(),
          any(),
          true,
          asset.name,
          any(),
          any(),
          any(),
          captureAny(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).captured.single;
      expect(startPosition, 12000);
    });

    testWidgets('says so and gives the video back where and as it was when its file cannot be read', (tester) async {
      final asset = onHeadset(type: .video);
      when(() => storage.getFileForAsset(asset.id)).thenAnswer((_) async => null);
      await pumpTopBar(tester, asset, forcedPanoramas: {asset.id}, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      // Stopped before the file is looked for, so that the immersive viewer starts where the video was
      expect(calls, ['suspend', 'resume at 0 paused']);
      verifyNever(
        () => immersiveApi.open(
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      );
      expect(find.text('Could not open the immersive viewer'), findsOneWidget);
    });
  });

  group('ViewerTopAppBar 360 button for an asset the user chose to view as 360°', () {
    testWidgets('is shown for a photo whose exif says nothing, and opens the panorama viewer', (tester) async {
      final asset = owned();
      final router = await pumpTopBar(tester, asset, forcedPanoramas: {asset.id});

      expect(panoramaButton, findsOneWidget);
      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(router.current.name, PanoramaViewerRoute.name);
      expect(router.current.argsAs<PanoramaViewerRouteArgs>().asset, asset);
    });

    testWidgets('plays such a video in the native 360° player', (tester) async {
      final asset = owned(type: .video);
      await pumpTopBar(tester, asset, projectionType: .none, forcedPanoramas: {asset.id}, panoramaVideoSupported: true);

      expect(panoramaButton, findsOneWidget);
      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(calls, ['suspend', 'open']);
    });

    testWidgets('opens such a photo in the immersive viewer on a Meta Quest', (tester) async {
      final asset = owned();
      await pumpTopBar(tester, asset, forcedPanoramas: {asset.id}, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      // The right thumbstick turns the usual way unless the user reversed it
      verify(
        () => immersiveApi.open(
          any(),
          any(),
          false,
          asset.name,
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          false,
          // Sharper flat screens, on by default
          true,
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).called(1);
    });

    testWidgets('hands the immersive viewer the Reverse thumbstick turn setting', (tester) async {
      final asset = owned();
      await pumpTopBar(
        tester,
        asset,
        forcedPanoramas: {asset.id},
        horizonOs: true,
        appConfig: const AppConfig(viewer: ViewerConfig(reverseThumbstickTurn: true)),
      );

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      verify(
        () => immersiveApi.open(
          any(),
          any(),
          false,
          asset.name,
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          true,
          // Sharper flat screens, on by default
          true,
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).called(1);
    });

    testWidgets('stays hidden for the other assets', (tester) async {
      await pumpTopBar(tester, owned(), forcedPanoramas: {'another-asset'});

      expect(panoramaButton, findsNothing);
    });
  });

  group('ViewerTopAppBar "View as 360°" action', () {
    final viewAs360 = find.text('View as 360°');
    final stopViewingAs360 = find.text('Stop treating as 360°');

    Future<void> openKebabMenu(WidgetTester tester) async {
      await tester.tap(kebabMenu);
      await tester.pumpAndSettle();
      expect(find.text('Slideshow'), findsOneWidget, reason: 'the menu is open');
    }

    String? stored() => StoreService.I.tryGet(StoreKey.forcedPanoramaAssets);

    testWidgets('is offered for a photo and a video the server does not flag as 360°', (tester) async {
      for (final (type, projectionType) in [
        (AssetType.image, null),
        (AssetType.image, ProjectionType.none),
        (AssetType.video, null),
      ]) {
        await pumpTopBar(tester, owned(type: type), projectionType: projectionType, panoramaVideoSupported: true);
        await openKebabMenu(tester);

        expect(viewAs360, findsOneWidget, reason: '$type $projectionType');
        expect(stopViewingAs360, findsNothing, reason: '$type $projectionType');
      }
    });

    testWidgets('is not offered for what the server flags as 360°, even once chosen', (tester) async {
      for (final type in [AssetType.image, AssetType.video]) {
        final asset = owned(type: type);
        for (final forced in [
          <String>{},
          {asset.id},
        ]) {
          await pumpTopBar(
            tester,
            asset,
            projectionType: .equirectangular,
            forcedPanoramas: forced,
            panoramaVideoSupported: true,
          );
          await openKebabMenu(tester);

          expect(viewAs360, findsNothing, reason: '$type forced $forced');
          expect(stopViewingAs360, findsNothing, reason: '$type forced $forced');
        }
      }
    });

    testWidgets('is not offered for a video where the device has no 360° view', (tester) async {
      await pumpTopBar(tester, owned(type: .video));
      await openKebabMenu(tester);

      expect(viewAs360, findsNothing);
    });

    testWidgets('views a photo as 360° from now on and opens it in the panorama viewer', (tester) async {
      final asset = owned();
      final router = await pumpTopBar(tester, asset);
      expect(panoramaButton, findsNothing);

      await openKebabMenu(tester);
      await tester.tap(viewAs360);
      await tester.pumpAndSettle();

      expect(stored(), '["${asset.id}"]');
      expect(router.current.name, PanoramaViewerRoute.name);
      expect(router.current.argsAs<PanoramaViewerRouteArgs>().asset, asset);

      await router.maybePop();
      await tester.pumpAndSettle();
      expect(panoramaButton, findsOneWidget, reason: 'the 360° button is there from now on');
    });

    testWidgets('views a video as 360° and plays it in the native 360° player', (tester) async {
      final asset = owned(type: .video);
      await pumpTopBar(tester, asset, panoramaVideoSupported: true);

      await openKebabMenu(tester);
      await tester.tap(viewAs360);
      await tester.pumpAndSettle();

      expect(stored(), '["${asset.id}"]');
      expect(calls, ['suspend', 'open']);
      expect(panoramaButton, findsOneWidget);
      expect(viewAs360, findsNothing, reason: 'the menu closes');
    });

    testWidgets('plays a video only on the phone from its file', (tester) async {
      final asset = LocalAsset(
        id: 'local-1',
        name: 'VID_360.mp4',
        type: AssetType.video,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        playbackStyle: AssetPlaybackStyle.video,
        isEdited: false,
      );
      final file = File('/storage/emulated/0/DCIM/Camera/VID_360.mp4');
      when(() => storage.getFileForAsset('local-1')).thenAnswer((_) async => file);
      await pumpTopBar(tester, asset, panoramaVideoSupported: true);

      await openKebabMenu(tester);
      await tester.tap(viewAs360);
      await tester.pumpAndSettle();

      expect(stored(), '["local-1"]');
      final url = verify(
        () => sphericalVideoApi.open(captureAny(), any(), any(), any(), any(), any(), any(), any(), any(), any()),
      ).captured.single;
      expect(url, file.uri.toString());
    });

    testWidgets('opens a photo in the immersive viewer on a Meta Quest', (tester) async {
      final asset = owned();
      final router = await pumpTopBar(tester, asset, horizonOs: true);

      await openKebabMenu(tester);
      await tester.tap(viewAs360);
      await tester.pumpAndSettle();

      expect(stored(), '["${asset.id}"]');
      verify(
        () => immersiveApi.open(
          any(),
          any(),
          false,
          asset.name,
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).called(1);
      expect(router.current.name, isNot(PanoramaViewerRoute.name));
    });

    testWidgets('offers to stop once chosen, which hides the 360° button again', (tester) async {
      final asset = owned();
      final other = owned();
      await pumpTopBar(tester, asset, forcedPanoramas: {other.id, asset.id});
      expect(panoramaButton, findsOneWidget);

      await openKebabMenu(tester);
      expect(viewAs360, findsNothing);
      await tester.tap(stopViewingAs360);
      await tester.pumpAndSettle();

      expect(stored(), '["${other.id}"]');
      expect(panoramaButton, findsNothing);
      await openKebabMenu(tester);
      expect(viewAs360, findsOneWidget);
    });

    testWidgets('is offered in the locked view too', (tester) async {
      await pumpTopBar(tester, owned(), locked: true);
      await openKebabMenu(tester);

      expect(viewAs360, findsOneWidget);
    });
  });

  group('ViewerTopAppBar Spatial 2.5D button', () {
    const server = PresentationContext.serverEndpoint;
    const spatialOn = AppConfig(viewer: ViewerConfig(spatial25d: true));
    final spatialButton = find.byTooltip('Spatial 2.5D');
    const englishSpatialLabels = {
      'spatial': 'Spatial 2.5D',
      'normal': 'Normal',
      'layout': 'Stereo layout',
      'layoutAuto': 'Auto',
      'layoutSideBySide': 'Side by side',
      'layoutTopBottom': 'Top and bottom',
      'layoutSideBySideSwapped': 'Side by side, eyes swapped',
      'layoutTopBottomSwapped': 'Top and bottom, eyes swapped',
      'layoutNone': 'Not stereoscopic',
      'recenter': 'Recenter',
      'trackingLost': 'Face not found, looking for it',
      'cameraDenied': 'Camera access refused: use the slider to move the viewpoint',
      'unavailable': 'Spatial 2.5D is not available on this device',
      'sensitivity': 'Head sensitivity',
      'close': 'Close',
      'error': 'Unable to play video',
      ...englishCoverageLabels,
      ...englishAudioTrackLabels,
      ...englishBufferingLabels,
      ...englishSourceLabels,
    };

    SpatialOpenRequest openedRequest() =>
        verify(() => spatialVideoApi.open(captureAny())).captured.single as SpatialOpenRequest;

    testWidgets('is hidden while the experimental setting is off', (tester) async {
      await pumpTopBar(
        tester,
        owned(type: .video),
        appConfig: const AppConfig(viewer: ViewerConfig(spatial25d: false)),
      );

      expect(spatialButton, findsNothing);
      expect(kebabMenu, findsOneWidget);
    });

    testWidgets('is shown for a video when the setting is on, next to the regular actions', (tester) async {
      await pumpTopBar(tester, owned(type: .video), appConfig: spatialOn);

      expect(spatialButton, findsOneWidget);
      expect(find.byIcon(Icons.threed_rotation_rounded), findsOneWidget);
      expect(kebabMenu, findsOneWidget);
      expect(favoriteButton, findsOneWidget);
      expect(panoramaButton, findsNothing);
    });

    testWidgets('is hidden for a photo', (tester) async {
      for (final projectionType in [null, ProjectionType.equirectangular]) {
        await pumpTopBar(tester, owned(), projectionType: projectionType, appConfig: spatialOn);

        expect(spatialButton, findsNothing, reason: 'projection type $projectionType');
      }
    });

    testWidgets('is hidden on a Meta Quest, which keeps its immersive viewer', (tester) async {
      await pumpTopBar(tester, owned(type: .video), appConfig: spatialOn, horizonOs: true);
      expect(spatialButton, findsNothing);

      await pumpTopBar(
        tester,
        owned(type: .video),
        projectionType: .equirectangular,
        appConfig: spatialOn,
        horizonOs: true,
      );
      expect(spatialButton, findsNothing);
      expect(panoramaButton, findsOneWidget);
    });

    testWidgets('sits next to the 360° button of a 360° video', (tester) async {
      await pumpTopBar(
        tester,
        owned(type: .video),
        projectionType: .equirectangular,
        panoramaVideoSupported: true,
        appConfig: spatialOn,
      );

      expect(spatialButton, findsOneWidget);
      expect(panoramaButton, findsOneWidget);
    });

    testWidgets('stays available in readonly mode and in the locked view', (tester) async {
      await pumpTopBar(tester, owned(type: .video), appConfig: spatialOn, readonly: true);
      expect(spatialButton, findsOneWidget);
      expect(kebabMenu, findsNothing);

      await pumpTopBar(tester, owned(type: .video), appConfig: spatialOn, locked: true);
      expect(spatialButton, findsOneWidget);
      expect(favoriteButton, findsNothing);
    });

    testWidgets('is hidden while the details are showing', (tester) async {
      await pumpTopBar(tester, owned(type: .video), appConfig: spatialOn, showingDetails: true);

      expect(spatialButton, findsNothing);
    });

    testWidgets('stops the video, then opens the player where the viewer was, playing, with the labels', (
      tester,
    ) async {
      final asset = owned(type: .video);
      await pumpTopBar(
        tester,
        asset,
        appConfig: spatialOn,
        playerState: const VideoPlayerState(
          position: Duration(milliseconds: 83500),
          duration: Duration(minutes: 3),
          status: VideoPlaybackStatus.playing,
        ),
      );

      await tester.tap(spatialButton);
      await tester.pumpAndSettle();

      expect(calls, ['suspend', 'spatial'], reason: 'the viewer must not play nor buffer behind the Spatial player');
      final request = openedRequest();
      expect(request.url, '$server/assets/${asset.id}/video/playback');
      expect(request.headers, <String, String>{});
      expect(request.title, asset.name);
      expect(request.layout, SpatialStereoLayout.auto);
      expect(request.projection, SpatialProjection.flat);
      expect(request.startPositionMs, 83500);
      expect(request.autoplay, isTrue);
      expect(request.debugOverlay, isFalse);
      expect(request.labels, englishSpatialLabels);
      verifyNever(() => sphericalVideoApi.open(any(), any(), any(), any(), any(), any(), any(), any(), any(), any()));
    });

    testWidgets('keeps a paused video paused in the player', (tester) async {
      await pumpTopBar(
        tester,
        owned(type: .video),
        appConfig: spatialOn,
        playerState: const VideoPlayerState(
          position: Duration(seconds: 12),
          duration: Duration(minutes: 1),
          status: VideoPlaybackStatus.paused,
        ),
      );

      await tester.tap(spatialButton);
      await tester.pumpAndSettle();

      final request = openedRequest();
      expect(request.startPositionMs, 12000);
      expect(request.autoplay, isFalse);
    });

    testWidgets('shows the diagnostics with the advanced troubleshooting setting', (tester) async {
      await StoreService.I.put(StoreKey.advancedTroubleshooting, true);
      await pumpTopBar(tester, owned(type: .video), appConfig: spatialOn);

      await tester.tap(spatialButton);
      await tester.pumpAndSettle();

      expect(openedRequest().debugOverlay, isTrue);
    });

    testWidgets('plays the original or the copy on the phone, like the viewer', (tester) async {
      final asset = owned(type: .video);
      await pumpTopBar(
        tester,
        asset,
        appConfig: const AppConfig(viewer: ViewerConfig(spatial25d: true, loadOriginalVideo: true)),
      );
      await tester.tap(spatialButton);
      await tester.pumpAndSettle();
      expect(openedRequest().url, '$server/assets/${asset.id}/original');

      final onPhone = owned(type: .video, localId: 'local-1');
      final file = File('/storage/emulated/0/DCIM/Camera/VID_3D.mp4');
      when(() => storage.getFileForAsset('local-1')).thenAnswer((_) async => file);
      await pumpTopBar(tester, onPhone, appConfig: spatialOn);
      await tester.tap(spatialButton);
      await tester.pumpAndSettle();
      expect(openedRequest().url, file.uri.toString());
    });

    testWidgets('guesses the stereo layout from the frame and the file name', (tester) async {
      for (final (width, height, name, projection, expected) in [
        (3840, 1080, 'clip.mp4', null, SpatialStereoLayout.sideBySide),
        (1920, 2160, 'clip.mp4', null, SpatialStereoLayout.topBottom),
        (1920, 1080, 'Movie.Half-OU.mp4', null, SpatialStereoLayout.topBottom),
        (1920, 1080, 'VID_20240101.mp4', null, SpatialStereoLayout.auto),
        (5760, 5760, 'clip.mp4', ProjectionType.equirectangular, SpatialStereoLayout.topBottom),
        (7680, 1920, 'clip.mp4', ProjectionType.equirectangular, SpatialStereoLayout.sideBySide),
      ]) {
        clearInteractions(spatialVideoApi);
        final asset = owned(type: .video, width: width, height: height, name: name);
        await pumpTopBar(tester, asset, projectionType: projection, appConfig: spatialOn);

        await tester.tap(spatialButton);
        await tester.pumpAndSettle();

        final request = openedRequest();
        final reason = '$width x $height $name $projection';
        expect(request.layout, expected, reason: reason);
        expect(
          request.projection,
          projection == ProjectionType.equirectangular ? SpatialProjection.equirectangular : SpatialProjection.flat,
          reason: reason,
        );
      }
    });

    testWidgets('prefers the layout the user picked last time for the asset', (tester) async {
      final asset = owned(type: .video, width: 3840, height: 1080);
      await SpatialLayoutOverrides(StoreService.I).set(asset.id, SpatialStereoLayout.sideBySideSwapped);
      await pumpTopBar(tester, asset, appConfig: spatialOn);

      await tester.tap(spatialButton);
      await tester.pumpAndSettle();

      expect(openedRequest().layout, SpatialStereoLayout.sideBySideSwapped);
    });

    testWidgets('leaves the video alone and says so where the device cannot run the player', (tester) async {
      for (final unsupported in [true, false]) {
        calls.clear();
        if (unsupported) {
          when(spatialVideoApi.capabilities).thenAnswer(
            (_) async => SpatialCapabilities(
              supported: false,
              frontCamera: false,
              cameraPermissionGranted: false,
              reason: 'no front camera',
            ),
          );
        } else {
          when(spatialVideoApi.capabilities).thenThrow(PlatformException(code: 'channel-error'));
        }
        await pumpTopBar(tester, owned(type: .video), appConfig: spatialOn);

        await tester.tap(spatialButton);
        await tester.pumpAndSettle();

        expect(calls, isEmpty, reason: 'unsupported $unsupported: the viewer goes on playing');
        verifyNever(() => spatialVideoApi.open(any()));
        expect(find.text('Spatial 2.5D is not available on this device'), findsOneWidget);
      }
    });

    testWidgets('on Linux, the words of the other computers when libmpv did not load', (tester) async {
      // Linux draws the Spatial passes of 3D videos since media_kit_360 patch 21: only a missing libmpv stops them
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        when(spatialVideoApi.capabilities).thenAnswer(
          (_) async => SpatialCapabilities(
            supported: false,
            frontCamera: false,
            cameraPermissionGranted: false,
            reason: 'no libmpv',
          ),
        );
        await pumpTopBar(tester, owned(type: .video), appConfig: spatialOn);

        await tester.tap(spatialButton);
        await tester.pumpAndSettle();

        expect(calls, isEmpty);
        verifyNever(() => spatialVideoApi.open(any()));
        expect(find.text('Spatial 2.5D is not available on this device'), findsOneWidget);
        expect(find.textContaining('later version'), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('says nothing of Linux on Windows when libmpv did not load', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        when(spatialVideoApi.capabilities).thenAnswer(
          (_) async => SpatialCapabilities(
            supported: false,
            frontCamera: false,
            cameraPermissionGranted: false,
            reason: 'no libmpv',
          ),
        );
        await pumpTopBar(tester, owned(type: .video), appConfig: spatialOn);

        await tester.tap(spatialButton);
        await tester.pumpAndSettle();

        verifyNever(() => spatialVideoApi.open(any()));
        expect(find.text('Spatial 2.5D is not available on this device'), findsOneWidget);
        expect(find.textContaining('On Linux'), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('gives the viewer its video back where and as it was when the player cannot open', (tester) async {
      when(() => spatialVideoApi.open(any())).thenThrow(PlatformException(code: 'channel-error'));
      await pumpTopBar(tester, owned(type: .video), appConfig: spatialOn);

      await tester.tap(spatialButton);
      await tester.pumpAndSettle();

      expect(calls, ['suspend', 'resume at 0 paused']);
      expect(find.text('Could not open the Spatial 2.5D player'), findsOneWidget);

      calls.clear();
      await pumpTopBar(
        tester,
        owned(type: .video),
        appConfig: spatialOn,
        playerState: const VideoPlayerState(
          position: Duration(milliseconds: 83500),
          duration: Duration(minutes: 3),
          status: VideoPlaybackStatus.playing,
        ),
      );

      await tester.tap(spatialButton);
      await tester.pumpAndSettle();

      expect(calls, ['suspend', 'resume at 83500 playing'], reason: 'not back at the start, nor paused');
    });

    testWidgets('leaves the viewer\'s video alone when there is no file to play', (tester) async {
      // Opened with "Open with", but the temporary copy is gone
      final transient = LocalAsset(
        id: '-1234567',
        name: 'clip.mp4',
        type: AssetType.video,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        playbackStyle: .video,
        isEdited: false,
      );
      when(() => storage.getFileForAsset(transient.id)).thenAnswer((_) async => null);
      await pumpTopBar(tester, transient, appConfig: spatialOn);

      await tester.tap(spatialButton);
      await tester.pumpAndSettle();

      expect(calls, isEmpty, reason: 'nothing stopped it, so nothing resumes it');
      verifyNever(() => spatialVideoApi.open(any()));
      expect(find.text('Could not open the Spatial 2.5D player'), findsOneWidget);
    });

    testWidgets('plays a video opened with "Open with" from the file the viewer plays', (tester) async {
      // Not in the library: a transient asset, played from a temporary copy (see ViewIntentAssetResolver)
      const path = '/data/user/0/app.alextran.immich/cache/view_intent/clip 3D #1.sbs.mp4';
      final transient = LocalAsset(
        id: '-1234567',
        name: 'clip 3D #1.sbs.mp4',
        type: AssetType.video,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        playbackStyle: .video,
        isEdited: false,
      );
      when(() => timeline.origin).thenReturn(TimelineOrigin.deepLink);
      await pumpTopBar(tester, transient, appConfig: spatialOn);
      ProviderScope.containerOf(
        tester.element(find.byType(ViewerTopAppBar)),
      ).read(viewIntentFilePathProvider.notifier).setPath(path);

      await tester.tap(spatialButton);
      await tester.pumpAndSettle();

      expect(calls, ['suspend', 'spatial']);
      final request = openedRequest();
      expect(request.url, File(path).uri.toString());
      expect(request.title, transient.name);
      expect(request.layout, SpatialStereoLayout.sideBySide);
      verifyNever(() => storage.getFileForAsset(any()));
      expect(find.text('Could not open the Spatial 2.5D player'), findsNothing);
    });

    testWidgets('takes the video back where the player closed, and remembers the layout picked there', (tester) async {
      final asset = owned(type: .video);
      await pumpTopBar(tester, asset, appConfig: spatialOn);
      // The video viewer keeps its player alive meanwhile
      final container = ProviderScope.containerOf(tester.element(find.byType(ViewerTopAppBar)));
      final subscription = container.listen(videoPlayerProvider(asset.id), (_, _) {});
      addTearDown(subscription.close);
      await tester.tap(spatialButton);
      await tester.pumpAndSettle();

      // The native player closes: it calls the Flutter API it was given
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'dev.flutter.pigeon.immich_mobile.SpatialVideoEvents.closed',
        SpatialVideoEvents.pigeonChannelCodec.encodeMessage(<Object?>[
          42000,
          true,
          SpatialStereoLayout.topBottom,
          SpatialProjection.flat,
        ]),
        (_) {},
      );
      await tester.pumpAndSettle();

      expect(calls, ['suspend', 'spatial', 'resume at 42000 playing']);
      expect(SpatialLayoutOverrides(StoreService.I).get(asset.id), SpatialStereoLayout.topBottom);
    });

    testWidgets('remembers Auto picked over a wrong guess, and opens with it next time', (tester) async {
      // Guessed side by side from its frame
      final asset = owned(type: .video, width: 3840, height: 1080);
      await pumpTopBar(tester, asset, appConfig: spatialOn);
      final container = ProviderScope.containerOf(tester.element(find.byType(ViewerTopAppBar)));
      final subscription = container.listen(videoPlayerProvider(asset.id), (_, _) {});
      addTearDown(subscription.close);
      await tester.tap(spatialButton);
      await tester.pumpAndSettle();
      expect(openedRequest().layout, SpatialStereoLayout.sideBySide);

      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'dev.flutter.pigeon.immich_mobile.SpatialVideoEvents.closed',
        SpatialVideoEvents.pigeonChannelCodec.encodeMessage(<Object?>[
          0,
          false,
          SpatialStereoLayout.auto,
          SpatialProjection.flat,
        ]),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(SpatialLayoutOverrides(StoreService.I).get(asset.id), SpatialStereoLayout.auto);

      await tester.tap(spatialButton);
      await tester.pumpAndSettle();
      expect(openedRequest().layout, SpatialStereoLayout.auto);
    });

    testWidgets('opens a VR180 video over the front half, and remembers the coverage picked in the player', (
      tester,
    ) async {
      final asset = owned(type: .video, width: 5760, height: 2880, name: 'trip_vr180.mp4');
      await pumpTopBar(tester, asset, projectionType: .equirectangular, appConfig: spatialOn);
      final container = ProviderScope.containerOf(tester.element(find.byType(ViewerTopAppBar)));
      final subscription = container.listen(videoPlayerProvider(asset.id), (_, _) {});
      addTearDown(subscription.close);

      await tester.tap(spatialButton);
      await tester.pumpAndSettle();
      final request = openedRequest();
      expect(request.projection, SpatialProjection.equirectangular180);
      expect(request.layout, SpatialStereoLayout.sideBySide);

      // The user tells the player that the video covers the whole sphere
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'dev.flutter.pigeon.immich_mobile.SpatialVideoEvents.closed',
        SpatialVideoEvents.pigeonChannelCodec.encodeMessage(<Object?>[
          0,
          false,
          SpatialStereoLayout.sideBySide,
          SpatialProjection.equirectangular,
        ]),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(StoreService.I.tryGet(StoreKey.sphereCoverageOverrides), '{"${asset.id}":"full"}');
      expect(SpatialLayoutOverrides(StoreService.I).get(asset.id), isNull, reason: 'the layout did not change');

      await tester.tap(spatialButton);
      await tester.pumpAndSettle();
      expect(openedRequest().projection, SpatialProjection.equirectangular);
    });

    testWidgets('reads what a 360° video declares, and nothing of a flat one', (tester) async {
      probes.result = const SphericalProbe(halfSphere: true, hasSphericalMetadata: true);
      await pumpTopBar(tester, owned(type: .video, width: 5760, height: 2880), appConfig: spatialOn);

      await tester.tap(spatialButton);
      await tester.pumpAndSettle();
      expect(openedRequest().projection, SpatialProjection.flat);
      expect(probes.probed, isEmpty);

      final asset = owned(type: .video, width: 5760, height: 2880);
      await pumpTopBar(tester, asset, projectionType: .equirectangular, appConfig: spatialOn);
      await tester.tap(spatialButton);
      await tester.pumpAndSettle();
      final request = openedRequest();
      expect(request.projection, SpatialProjection.equirectangular180);
      expect(request.layout, SpatialStereoLayout.sideBySide);
      expect(probes.probed.single.$1, asset);
    });
  });

  group('ViewerTopAppBar for a photo only on the device, in a session without a server', () {
    LocalAsset onDevice() => LocalAsset(
      id: 'local-1',
      name: 'IMG_0001.jpg',
      type: AssetType.image,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      playbackStyle: .image,
      isEdited: false,
    );

    setUp(() async {
      // Nobody is signed in, and the session is the one the login page starts without a server
      when(context.service.user.tryGetMyUser).thenReturn(null);
      await StoreService.I.put(StoreKey.localSession, true);
    });

    tearDown(() => StoreService.I.delete(StoreKey.localSession));

    testWidgets('shows no favorite and no upload, and keeps the menu, with nobody signed in', (tester) async {
      await pumpTopBar(tester, onDevice());

      expect(tester.takeException(), isNull);
      expect(favoriteButton, findsNothing);
      await tester.tap(kebabMenu);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Slideshow'), findsOneWidget);
      expect(find.text('View as 360°'), findsOneWidget);
      for (final label in ['Upload', 'Archive', 'Move to locked folder']) {
        expect(find.text(label), findsNothing, reason: label);
      }
    });

    testWidgets('opens a photo chosen as 360° in the panorama viewer', (tester) async {
      final asset = onDevice();
      final router = await pumpTopBar(tester, asset, forcedPanoramas: {asset.id});

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(router.current.name, PanoramaViewerRoute.name);
      expect(router.current.argsAs<PanoramaViewerRouteArgs>().asset, asset);
    });
  });

  group('ViewerTopAppBar video source', () {
    const server = PresentationContext.serverEndpoint;
    // An 8K HEVC 360° video, beyond the decoders of a Meta Quest 3
    const probe8k = SphericalProbe(
      hasSphericalMetadata: true,
      codec: 'hvc1',
      codecs: 'hvc1.1.6.L183',
      codedWidth: 7680,
      codedHeight: 3840,
      frameRate: 30,
    );
    // The frame size without grouping separators, as the native players write it
    const switchedMessage = "Playing the server's copy: the original (HEVC 7680 x 3840) is above this device's decoder";
    const forcedMessage = 'Playing the original although it exceeds what this device decodes (HEVC 7680 x 3840)';
    final spatialButton = find.byTooltip('Spatial 2.5D');

    void cannotDecode() =>
        when(
          () =>
              decoderApi.canDecode(any(), any(), any(), any(), any(), any(), any(), instances: any(named: 'instances')),
        ).thenAnswer(
          (_) async => DecodeVerdict(supported: false, hardware: true, maxWidth: 4096, maxHeight: 4096, reason: 'test'),
        );

    /// The URL and the stream to fall back to that the immersive viewer was opened with
    (String, String?) immersiveOpened() {
      final captured = verify(
        () => immersiveApi.open(
          captureAny(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          captureAny(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).captured;
      return (captured[0] as String, captured[1] as String?);
    }

    /// The URL and the stream to fall back to that the native 360° player was opened with
    (String, String?) sphericalOpened() {
      final captured = verify(
        () =>
            sphericalVideoApi.open(captureAny(), any(), any(), any(), any(), any(), any(), any(), captureAny(), any()),
      ).captured;
      return (captured[0] as String, captured[1] as String?);
    }

    testWidgets('opens the original in the immersive viewer, with the transcoded stream to fall back to', (
      tester,
    ) async {
      final asset = owned(type: .video);
      probes.result = probe8k;
      await pumpTopBar(tester, asset, projectionType: .equirectangular, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(immersiveOpened(), ('$server/assets/${asset.id}/original', '$server/assets/${asset.id}/video/playback'));
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('opens the server copy in the immersive viewer when the headset cannot decode the original, saying so '
        'in the headset', (tester) async {
      final asset = owned(type: .video);
      probes.result = probe8k;
      cannotDecode();
      await pumpTopBar(tester, asset, projectionType: .equirectangular, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      // Decodability first, before the viewer opens: the copy, whose probe tells nothing here, may play, the original
      // does not; the words go to the headset, where a message of the app would stay hidden
      final captured = verify(
        () => immersiveApi.open(
          captureAny(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          captureAny(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: captureAny(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).captured;
      expect(captured, ['$server/assets/${asset.id}/video/playback', null, switchedMessage]);
      // The sizes are asked, to know that the server has a copy of its own
      expect(sizeRequests, isNotEmpty);
    });

    testWidgets('opens the original in the immersive viewer when the user asks for it, and says it may not play', (
      tester,
    ) async {
      final asset = owned(type: .video);
      probes.result = probe8k;
      cannotDecode();
      await pumpTopBar(
        tester,
        asset,
        projectionType: .equirectangular,
        horizonOs: true,
        appConfig: const AppConfig(viewer: ViewerConfig(videoSource: .alwaysOriginal)),
      );

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(immersiveOpened(), ('$server/assets/${asset.id}/original', null));
      expect(find.text(forcedMessage), findsOneWidget);
    });

    testWidgets('opens the transcoded stream in the immersive viewer when the user picks it, without any check', (
      tester,
    ) async {
      final asset = owned(type: .video);
      probes.result = probe8k;
      await pumpTopBar(
        tester,
        asset,
        projectionType: .equirectangular,
        horizonOs: true,
        appConfig: const AppConfig(viewer: ViewerConfig(videoSource: .alwaysTranscoded)),
      );

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(immersiveOpened(), ('$server/assets/${asset.id}/video/playback', null));
      verifyNever(
        () => decoderApi.canDecode(any(), any(), any(), any(), any(), any(), any(), instances: any(named: 'instances')),
      );
    });

    testWidgets('keeps the original in the immersive viewer when the decoder check fails', (tester) async {
      final asset = owned(type: .video);
      probes.result = probe8k;
      when(
        () => decoderApi.canDecode(any(), any(), any(), any(), any(), any(), any(), instances: any(named: 'instances')),
      ).thenThrow(PlatformException(code: 'channel-error'));
      await pumpTopBar(tester, asset, projectionType: .equirectangular, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(immersiveOpened(), ('$server/assets/${asset.id}/original', '$server/assets/${asset.id}/video/playback'));
    });

    testWidgets('gives the immersive viewer nothing to fall back to for the copy on the headset', (tester) async {
      final asset = owned(type: .video, localId: 'local-1');
      final file = File('/storage/emulated/0/Oculus/VideoShots/VID_360.mp4');
      when(() => storage.getFileForAsset('local-1')).thenAnswer((_) async => file);
      probes.result = probe8k;
      cannotDecode();
      await pumpTopBar(tester, asset, projectionType: .equirectangular, horizonOs: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(immersiveOpened(), (file.uri.toString(), null));
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('gives the native 360° player the transcoded stream to fall back to when the phone chooses', (
      tester,
    ) async {
      final asset = owned(type: .video);
      probes.result = probe8k;
      await pumpTopBar(
        tester,
        asset,
        projectionType: .equirectangular,
        panoramaVideoSupported: true,
        appConfig: const AppConfig(viewer: ViewerConfig(loadOriginalVideo: true)),
      );

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(sphericalOpened(), ('$server/assets/${asset.id}/original', '$server/assets/${asset.id}/video/playback'));
    });

    testWidgets('plays the transcoded stream in the native 360° player when the phone cannot decode the original', (
      tester,
    ) async {
      final asset = owned(type: .video);
      probes.result = probe8k;
      cannotDecode();
      await pumpTopBar(
        tester,
        asset,
        projectionType: .equirectangular,
        panoramaVideoSupported: true,
        appConfig: const AppConfig(viewer: ViewerConfig(videoSource: .preferOriginalWithinDecoder)),
      );

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(sphericalOpened(), ('$server/assets/${asset.id}/video/playback', null));
      expect(find.text(switchedMessage), findsOneWidget);
      expect(
        [for (final request in sizeRequests) (request.method, request.url.toString())],
        unorderedEquals([
          ('HEAD', '$server/assets/${asset.id}/original'),
          ('HEAD', '$server/assets/${asset.id}/video/playback'),
        ]),
        reason: 'the server may have transcoded nothing',
      );
    });

    testWidgets('keeps the original in the native 360° player when the server transcoded nothing, and says it may not '
        'play', (tester) async {
      final asset = owned(type: .video);
      probes.result = probe8k;
      cannotDecode();
      transcodedSize = originalSize;
      await pumpTopBar(
        tester,
        asset,
        projectionType: .equirectangular,
        panoramaVideoSupported: true,
        appConfig: const AppConfig(viewer: ViewerConfig(videoSource: .preferOriginalWithinDecoder)),
      );

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      // Nothing the device decodes: the user reads why before any player opens, and may still try
      expect(find.byKey(const Key('undecodable_video_dialog')), findsOneWidget);
      verifyNever(() => sphericalVideoApi.open(any(), any(), any(), any(), any(), any(), any(), any(), any(), any()));
      await tester.tap(find.widgetWithText(TextButton, 'Play'));
      await tester.pumpAndSettle();

      expect(sphericalOpened(), ('$server/assets/${asset.id}/original', null));
      expect(find.text(switchedMessage), findsNothing);
      // The word of the dialog stands: no other one once the user asked to try
      expect(find.text(forcedMessage), findsNothing);
    });

    testWidgets('opens no native 360° player when the user closes the word that the device cannot decode the video', (
      tester,
    ) async {
      final asset = owned(type: .video);
      probes.result = probe8k;
      cannotDecode();
      transcodedSize = originalSize;
      await pumpTopBar(tester, asset, projectionType: .equirectangular, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('undecodable_video_dialog')), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('undecodable_video_dialog')), findsNothing);
      verifyNever(() => sphericalVideoApi.open(any(), any(), any(), any(), any(), any(), any(), any(), any(), any()));
    });

    testWidgets('gives the native 360° player nothing to fall back to when it plays the transcoded stream', (
      tester,
    ) async {
      final asset = owned(type: .video);
      await pumpTopBar(tester, asset, projectionType: .equirectangular, panoramaVideoSupported: true);

      await tester.tap(panoramaButton);
      await tester.pumpAndSettle();

      expect(sphericalOpened(), ('$server/assets/${asset.id}/video/playback', null));
    });

    testWidgets('gives the Spatial player the transcoded stream to fall back to, after checking a flat video', (
      tester,
    ) async {
      final asset = owned(type: .video);
      probes.result = const SphericalProbe(codec: 'avc1', codedWidth: 3840, codedHeight: 1080, frameRate: 30);
      await pumpTopBar(
        tester,
        asset,
        appConfig: const AppConfig(viewer: ViewerConfig(spatial25d: true, videoSource: .preferOriginalWithinDecoder)),
      );

      await tester.tap(spatialButton);
      await tester.pumpAndSettle();

      final request = verify(() => spatialVideoApi.open(captureAny())).captured.single as SpatialOpenRequest;
      expect(request.url, '$server/assets/${asset.id}/original');
      expect(request.fallbackUrl, '$server/assets/${asset.id}/video/playback');
      expect(request.projection, SpatialProjection.flat, reason: 'what the file declares of a sphere is not read');
      expect(probes.probed.single.$1, asset);
      verify(() => decoderApi.canDecode('avc1', null, 3840, 1080, 30, 0, 0)).called(1);
    });

    testWidgets('plays the transcoded stream in the Spatial player when the phone cannot decode the original', (
      tester,
    ) async {
      final asset = owned(type: .video);
      probes.result = probe8k;
      cannotDecode();
      await pumpTopBar(
        tester,
        asset,
        appConfig: const AppConfig(viewer: ViewerConfig(spatial25d: true, loadOriginalVideo: true)),
      );

      await tester.tap(spatialButton);
      await tester.pumpAndSettle();

      final request = verify(() => spatialVideoApi.open(captureAny())).captured.single as SpatialOpenRequest;
      expect(request.url, '$server/assets/${asset.id}/video/playback');
      expect(request.fallbackUrl, isNull);
      expect(find.text(switchedMessage), findsOneWidget);
    });
  });

  group('ViewerTopAppBar "View in 3D" button for Apple spatial photos', () {
    const server = PresentationContext.serverEndpoint;
    const pair = HeicStereoPair(
      primaryItemId: 37,
      leftItemId: 37,
      rightItemId: 74,
      pitmIdOffset: 129,
      pitmIdBytes: 2,
      width: 3072,
      height: 3072,
      disparityAdjustment: -1000,
      horizontalFovDegrees: 59.98,
    );
    final view3dButton = find.byKey(const Key('apple_spatial_view_3d'));

    // What the file of [asset] says, without reading it
    Override spatial(BaseAsset asset, AppleSpatialInfo? info) =>
        appleSpatialInfoProvider(asset).overrideWith((ref) async => info);

    testWidgets('opens a spatial photo in 3D in the immersive viewer of a Meta Quest', (tester) async {
      final asset = owned(name: 'IMG_0001.HEIC');
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        extraOverrides: [spatial(asset, const AppleSpatialInfo.photo(pair))],
      );

      expect(view3dButton, findsOneWidget);
      expect(find.byTooltip('View in 3D'), findsOneWidget);
      expect(find.byIcon(Icons.view_in_ar_rounded), findsOneWidget);

      await tester.tap(view3dButton);
      await tester.pumpAndSettle();

      final captured = verify(
        () => immersiveApi.open(
          captureAny(),
          any(),
          captureAny(),
          any(),
          any(),
          captureAny(),
          any(),
          any(),
          any(),
          any(),
          any(),
          captureAny(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).captured;
      // The original the pair was read from, not an edit of it
      expect(captured[0], '$server/assets/${asset.id}/original?edited=false');
      expect(captured[1], isFalse, reason: 'a photo');
      expect((captured[2] as Map<String, String>)['spatial3d'], '3D');
      expect(jsonDecode(captured[3] as String), pair.toImmersiveMap());
    });

    testWidgets('is not shown on a phone, which shows the left eye as for any photo', (tester) async {
      final asset = owned(name: 'IMG_0001.HEIC');
      await pumpTopBar(tester, asset, extraOverrides: [spatial(asset, const AppleSpatialInfo.photo(pair))]);

      expect(view3dButton, findsNothing);
    });

    testWidgets('is not shown for a HEIF photo that holds no pair', (tester) async {
      final asset = owned(name: 'IMG_0002.HEIC');
      await pumpTopBar(tester, asset, horizonOs: true, extraOverrides: [spatial(asset, null)]);

      expect(view3dButton, findsNothing);
    });
  });

  group('ViewerTopAppBar "View in 3D" button for side by side photos', () {
    const server = PresentationContext.serverEndpoint;
    final view3dButton = find.byKey(const Key('apple_spatial_view_3d'));
    final ours = FlatStereoPhoto(eyes: StereoEyes.full, xmp: ourXmp());
    var reads = 0;

    setUp(() => reads = 0);

    // What the head of [asset] says, without reading it; counts the reads
    Override flat(BaseAsset asset, FlatStereoPhoto? photo) => flatStereoProvider(asset).overrideWith((ref) async {
      reads++;
      return photo;
    });

    List<dynamic> openedWith() => verify(
      () => immersiveApi.open(
        captureAny(),
        any(),
        captureAny(),
        any(),
        any(),
        captureAny(),
        any(),
        any(),
        any(),
        any(),
        any(),
        captureAny(),
        any(),
        any(),
        kiosk: any(named: 'kiosk'),
        sourceNotice: any(named: 'sourceNotice'),
        sourceRefusal: any(named: 'sourceRefusal'),
        gaussianSplats: any(named: 'gaussianSplats'),
        watchMinDurationMs: any(named: 'watchMinDurationMs'),
        startNotice: any(named: 'startNotice'),
        slideshowSeconds: any(named: 'slideshowSeconds'),
        slideshowBackground: any(named: 'slideshowBackground'),
        slideshowTransition: any(named: 'slideshowTransition'),
      ),
    ).captured;

    testWidgets('opens one of ours on the stereo quad of a Meta Quest, saying how it was made', (tester) async {
      final asset = owned(name: 'salon_3D_LRF_Full_SBS.jpg', width: 8000, height: 3000);
      await pumpTopBar(tester, asset, horizonOs: true, extraOverrides: [flat(asset, ours)]);

      expect(view3dButton, findsOneWidget);
      expect(find.byTooltip('View in 3D'), findsOneWidget);

      await tester.tap(view3dButton);
      await tester.pumpAndSettle();

      final captured = openedWith();
      // The original, where the file has its eyes, never an edit of it
      expect(captured[0], '$server/assets/${asset.id}/original?edited=false');
      expect(captured[1], isFalse, reason: 'a photo');
      final labels = captured[2] as Map<String, String>;
      expect(labels['ai2dOriginal'], '2D (original)');
      expect(labels['aiReliefEstimated'], 'Relief estimated by AI');
      expect(labels['aiNoNavigation'], 'Previous and next are not available for 3D photos yet');
      expect(jsonDecode(captured[3] as String), {
        'kind': 'sbsPhoto',
        'version': 1,
        'layout': 'leftRight',
        'eyes': 'full',
        'origin': 'estimatedDepth',
        'leftEye': 'original',
      });
    });

    testWidgets('opens the file of another tool without a word about how it was made', (tester) async {
      final asset = owned(name: 'trip_RLF_cross.png', width: 3840, height: 1080);
      const theirs = FlatStereoPhoto(eyes: StereoEyes.full, eyeOrder: EyeOrder.rightLeft);
      await pumpTopBar(tester, asset, horizonOs: true, extraOverrides: [flat(asset, theirs)]);

      await tester.tap(view3dButton);
      await tester.pumpAndSettle();

      expect(jsonDecode(openedWith()[3] as String), {
        'kind': 'sbsPhoto',
        'version': 1,
        'layout': 'rightLeft',
        'eyes': 'full',
        'origin': 'unknown',
        'leftEye': 'unknown',
      });
    });

    testWidgets('greys the button of a file of a newer format, with the reason', (tester) async {
      final asset = owned(name: 'salon_3D_LRF_Full_SBS.jpg', width: 8000, height: 3000);
      final newer = FlatStereoPhoto(
        eyes: StereoEyes.full,
        xmp: ourXmp(formatVersion: immersiveFormatVersion + 1),
      );
      await pumpTopBar(tester, asset, horizonOs: true, extraOverrides: [flat(asset, newer)]);

      expect(view3dButton, findsOneWidget);
      expect(tester.widget<IconButton>(view3dButton).onPressed, isNull);
      expect(find.byTooltip('Made by a newer version of Immuch360: shown flat'), findsOneWidget);
    });

    testWidgets('is not shown for an ordinary photo', (tester) async {
      final asset = owned(name: 'salon.jpg', width: 4000, height: 3000);
      await pumpTopBar(tester, asset, horizonOs: true, extraOverrides: [flat(asset, null)]);

      expect(view3dButton, findsNothing);
    });

    testWidgets('is not shown on a phone, which reads nothing for it', (tester) async {
      final asset = owned(name: 'salon_3D_LRF_Full_SBS.jpg', width: 8000, height: 3000);
      await pumpTopBar(tester, asset, extraOverrides: [flat(asset, ours)]);

      expect(view3dButton, findsNothing);
      expect(reads, 0);
    });

    testWidgets('on a computer, the menu of the view modes takes its place; never on a phone', (tester) async {
      final asset = owned(name: 'salon_3D_LRF_Full_SBS.jpg', width: 8000, height: 3000);
      final modes = find.byKey(const Key('desktop_sbs_view_mode'));
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await pumpTopBar(tester, asset, extraOverrides: [flat(asset, ours)]);

        expect(find.byType(DesktopSbsViewButton), findsOneWidget);
        expect(modes, findsOneWidget);
        expect(view3dButton, findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }

      await pumpTopBar(tester, asset, extraOverrides: [flat(asset, ours)]);
      expect(find.byType(DesktopSbsViewButton), findsNothing);
      expect(modes, findsNothing);
    });

    testWidgets('on a computer, "Preview in 3D" for a photo that carries a scene; on a phone nothing, nothing read', (
      tester,
    ) async {
      final asset = owned(name: 'salon_scene3D.jpg', width: 2048, height: 1366);
      final xmp = ImmersiveXmp.findIn(tinySceneFile())! as SceneXmp;
      var sceneReads = 0;
      final scene = sceneFileOfAssetProvider(asset).overrideWith((ref) async {
        sceneReads++;
        return SceneFile(path: '/photos/salon_scene3D.jpg', xmp: xmp);
      });
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await pumpTopBar(tester, asset, extraOverrides: [flat(asset, null), scene]);
        await tester.pump();

        expect(find.byType(DesktopScenePreviewButton), findsOneWidget);
        expect(find.byKey(const Key('desktop_scene_preview')), findsOneWidget);
        expect(find.byType(DesktopSbsViewButton), findsOneWidget, reason: 'beside the button of the view modes');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }

      sceneReads = 0;
      await pumpTopBar(tester, asset, extraOverrides: [flat(asset, null), scene]);
      expect(find.byType(DesktopScenePreviewButton), findsNothing);
      expect(sceneReads, 0);
    });
  });
  group('ViewerTopAppBar "AI relief" button on a Meta Quest', () {
    const server = PresentationContext.serverEndpoint;
    final reliefButton = find.byKey(aiReliefButtonKey);
    final contract =
        jsonDecode(File('test/fixtures/ai_immersive/stereo_pair_contract_v1.json').readAsStringSync())
            as Map<String, dynamic>;
    final serverPhoto = ((contract['depthRelief'] as List)[0] as Map<String, dynamic>)['request'];
    final serverPhotoIn25d = ((contract['depthRelief'] as List)[2] as Map<String, dynamic>)['request'];
    late InstalledModelService components;

    setUp(() {
      components = InstalledModelService()
        ..setStatus(depthModelTfliteComponent, const AiComponentStatus(AiComponentState.installed));
    });

    /// A photo of the server whose checksum is the one of the stereoPair contract
    RemoteAsset salon({String name = 'salon.jpg', bool isEdited = false}) => owned(
      name: name,
      width: 4000,
      height: 3000,
    ).copyWith(checksum: 'X8tYgvibyzHDDN2yXGU/ft1XxeM=', isEdited: isEdited);

    /// The headset: [flavor], [device] seeing [memoryMiB], the depth model installed, [asset] read as a flat photo, or
    /// still being read until [reading] ends
    List<Override> headset(
      BaseAsset asset, {
      String? flavor = 'quest',
      String device = 'eureka',
      int memoryMiB = 7600,
      FlatStereoPhoto? flat,
      Future<FlatStereoPhoto?>? reading,
    }) => [
      appFlavorProvider.overrideWithValue(flavor),
      reliefDeviceFactsProvider.overrideWith((ref) async => ReliefDeviceFacts(device: device, memoryMiB: memoryMiB)),
      aiComponentsServiceProvider.overrideWithValue(components),
      flatStereoProvider(asset).overrideWith((ref) => reading ?? Future.value(flat)),
    ];

    List<dynamic> openedWith() => verify(
      () => immersiveApi.open(
        captureAny(),
        any(),
        captureAny(),
        any(),
        any(),
        captureAny(),
        any(),
        any(),
        any(),
        any(),
        any(),
        captureAny(),
        any(),
        any(),
        kiosk: any(named: 'kiosk'),
        sourceNotice: any(named: 'sourceNotice'),
        sourceRefusal: any(named: 'sourceRefusal'),
        gaussianSplats: any(named: 'gaussianSplats'),
        watchMinDurationMs: any(named: 'watchMinDurationMs'),
        startNotice: any(named: 'startNotice'),
        slideshowSeconds: any(named: 'slideshowSeconds'),
        slideshowBackground: any(named: 'slideshowBackground'),
        slideshowTransition: any(named: 'slideshowTransition'),
      ),
    ).captured;

    testWidgets('asks the immersive viewer for the relief of the original, the JSON of the contract', (tester) async {
      final asset = salon();
      await pumpTopBar(tester, asset, horizonOs: true, extraOverrides: headset(asset));

      expect(reliefButton, findsOneWidget);
      expect(find.byTooltip('AI relief'), findsOneWidget);

      await tester.tap(reliefButton);
      await tester.pumpAndSettle();

      final captured = openedWith();
      // The original the headset estimates the relief of, never an edit of it
      expect(captured[0], '$server/assets/${asset.id}/original?edited=false');
      expect(captured[1], isFalse, reason: 'a photo');
      final labels = captured[2] as Map<String, String>;
      expect(labels['ai2dOriginal'], '2D (original)');
      expect(labels['aiReliefEstimated'], 'Relief estimated by AI');
      expect(jsonDecode(captured[3] as String), serverPhoto);
    });

    testWidgets('asks for 2.5D first when the advanced settings say so, the JSON of the contract', (tester) async {
      final asset = salon();
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        appConfig: const AppConfig(aiImmersive: AiImmersiveConfig(questMode: ReliefViewMode.mesh25d)),
        extraOverrides: headset(asset),
      );

      await tester.tap(reliefButton);
      await tester.pumpAndSettle();

      expect(jsonDecode(openedWith()[3] as String), serverPhotoIn25d);
    });

    testWidgets('keys the relief with the turns the user sees: the rotation saved on the server and the one drawn', (
      tester,
    ) async {
      final asset = salon(isEdited: true);
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        extraOverrides: [
          ...headset(asset),
          displayQuarterTurnsProvider(asset).overrideWith((ref) => 1),
          viewRotationServerProvider.overrideWithValue(
            ViewRotationServer(
              edits: (_) async => [RotateEdit(RotateParameters(angle: 90))],
              hasUnknownEdits: (_) async => false,
              apply: (_, _) async => null,
            ),
          ),
        ],
      );

      await tester.tap(reliefButton);
      await tester.pumpAndSettle();

      final relief = jsonDecode(openedWith()[3] as String) as Map<String, dynamic>;
      expect(relief['quarterTurns'], 2);
      expect(
        relief['cacheKey'],
        reliefCacheKey(
          identity: 'sha1:X8tYgvibyzHDDN2yXGU/ft1XxeM=',
          modelId: 'depth-anything-v2-small@651415f1',
          quarterTurns: 2,
        ),
      );
    });

    testWidgets('greys it with its reason in the APK of the phone flavour', (tester) async {
      final asset = salon();
      await pumpTopBar(tester, asset, horizonOs: true, extraOverrides: headset(asset, flavor: 'phone'));

      expect(reliefButton, findsOneWidget);
      expect(tester.widget<IconButton>(reliefButton).onPressed, isNull);
      expect(find.byTooltip('Not in this version of the app'), findsOneWidget);
    });

    testWidgets('greys it on a device that sees 4.5 GiB, and on a Quest 2 until the untested switch is on', (
      tester,
    ) async {
      final asset = salon();
      await pumpTopBar(tester, asset, horizonOs: true, extraOverrides: headset(asset, memoryMiB: 4608));
      expect(find.byTooltip('Not enough memory'), findsOneWidget);

      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        extraOverrides: headset(asset, device: 'hollywood', memoryMiB: 5600),
      );
      expect(find.byTooltip('Not tested on this headset yet'), findsOneWidget);
      expect(tester.widget<IconButton>(reliefButton).onPressed, isNull);

      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        appConfig: const AppConfig(aiImmersive: AiImmersiveConfig(olderHeadsets: true)),
        extraOverrides: headset(asset, device: 'hollywood', memoryMiB: 5600),
      );
      expect(find.byTooltip('AI relief'), findsOneWidget);
      expect(tester.widget<IconButton>(reliefButton).onPressed, isNotNull);
    });

    testWidgets('shows no AI button at all with the AI features off', (tester) async {
      final asset = salon();
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        appConfig: const AppConfig(aiImmersive: AiImmersiveConfig(enabled: false)),
        extraOverrides: headset(asset),
      );

      expect(reliefButton, findsNothing);
    });

    testWidgets('is not shown on a phone', (tester) async {
      final asset = salon();
      await pumpTopBar(tester, asset, extraOverrides: headset(asset));

      expect(reliefButton, findsNothing);
    });

    testWidgets('is not shown for a 360° photo, which keeps its 360° button', (tester) async {
      final asset = salon(name: 'pano.jpg');
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        projectionType: ProjectionType.equirectangular,
        extraOverrides: headset(asset),
      );

      expect(panoramaButton, findsOneWidget);
      expect(reliefButton, findsNothing);
    });

    // The rule for a 2:1 photo (release 46): its shape alone never makes it 360°, only its metadata does (see
    // isEquirectangularProvider). FreeKC's Quest 3 gave an 8192 x 4096 photo without such metadata a relief on the
    // flat quad on 30 October 2026, which is that rule.
    RemoteAsset wide() =>
        owned(name: 'wide.jpg', width: 8192, height: 4096).copyWith(checksum: 'X8tYgvibyzHDDN2yXGU/ft1XxeM=');

    testWidgets('is offered for a 2:1 photo whose metadata says nothing of 360°', (tester) async {
      final asset = wide();
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        exif: const ExifInfo(width: 8192, height: 4096, make: 'Canon', model: 'Canon EOS R6'),
        extraOverrides: headset(asset),
      );

      expect(panoramaButton, findsNothing);
      expect(reliefButton, findsOneWidget);
      expect(tester.widget<IconButton>(reliefButton).onPressed, isNotNull);
    });

    testWidgets('is not shown for a 2:1 photo whose metadata says 360°: an equirectangular projection', (tester) async {
      final asset = wide();
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        exif: const ExifInfo(width: 8192, height: 4096, projectionType: ProjectionType.equirectangular),
        extraOverrides: headset(asset),
      );

      expect(panoramaButton, findsOneWidget);
      expect(reliefButton, findsNothing);
    });

    testWidgets('is not shown for a 2:1 photo of a 360° camera that wrote no projection', (tester) async {
      final asset = wide();
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        exif: const ExifInfo(width: 8192, height: 4096, make: 'GoPro', model: 'GoPro Max'),
        extraOverrides: headset(asset),
      );

      expect(panoramaButton, findsOneWidget);
      expect(reliefButton, findsNothing);
    });

    testWidgets('is not shown for a photo of two eyes side by side, which has "View in 3D"', (tester) async {
      final asset = salon(name: 'salon_3D_LRF_Full_SBS.jpg');
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        extraOverrides: headset(
          asset,
          flat: FlatStereoPhoto(eyes: StereoEyes.full, xmp: ourXmp()),
        ),
      );

      expect(find.byKey(const Key('apple_spatial_view_3d')), findsOneWidget);
      expect(reliefButton, findsNothing);
    });

    testWidgets('gives way to "View in 3D" for a photo named top and bottom, and is back with the switch off', (
      tester,
    ) async {
      final asset = salon(name: 'salon_TB.jpg');
      await pumpTopBar(tester, asset, horizonOs: true, extraOverrides: headset(asset));
      expect(reliefButton, findsNothing, reason: 'switch on: the photo has "View in 3D"');
      expect(find.byKey(const Key('apple_spatial_view_3d')), findsOneWidget);

      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        appConfig: const AppConfig(viewer: ViewerConfig(flat3dByName: false)),
        extraOverrides: headset(asset),
      );
      expect(reliefButton, findsOneWidget, reason: 'switch off: an ordinary photo, as before');
      expect(find.byKey(const Key('apple_spatial_view_3d')), findsNothing);
    });

    testWidgets('is not shown for a video', (tester) async {
      final asset = owned(type: AssetType.video, name: 'clip.mp4', width: 1920, height: 1080);
      await pumpTopBar(tester, asset, horizonOs: true, extraOverrides: headset(asset));

      expect(reliefButton, findsNothing);
    });

    testWidgets('is not shown for a HEIF photo while its spatial pair is looked for, nor for one in the trash', (
      tester,
    ) async {
      // The one-key rotation tells a flat photo: none for a photo that may hold two eyes, or in the trash
      final heif = salon(name: 'IMG_0001.HEIC');
      await pumpTopBar(
        tester,
        heif,
        horizonOs: true,
        extraOverrides: [
          ...headset(heif),
          appleSpatialInfoProvider(heif).overrideWith((ref) => Completer<AppleSpatialInfo?>().future),
        ],
      );
      expect(reliefButton, findsNothing);

      final trashed = salon().copyWith(deletedAt: DateTime.utc(2026, 10, 27));
      await pumpTopBar(tester, trashed, horizonOs: true, extraOverrides: headset(trashed));
      expect(reliefButton, findsNothing);
    });

    testWidgets('is not shown while the photo is still read for two eyes side by side', (tester) async {
      // A candidate of the server: its head is read through the network before the headset knows it is flat
      final asset = salon(name: 'salon_3D_LRF_Full_SBS.jpg');
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        extraOverrides: headset(asset, reading: Completer<FlatStereoPhoto?>().future),
      );

      expect(reliefButton, findsNothing);
      expect(find.byKey(const Key('apple_spatial_view_3d')), findsNothing);
    });
  });

  group('ViewerTopAppBar "Explore the 3D scene" button on a Meta Quest', () {
    const server = PresentationContext.serverEndpoint;
    final exploreButton = find.byKey(exploreSceneButtonKey);
    final reliefButton = find.byKey(aiReliefButtonKey);
    final contract =
        jsonDecode(File('test/fixtures/ai_immersive/stereo_pair_contract_v1.json').readAsStringSync())
            as Map<String, dynamic>;
    final designRequest = ((contract['volumetricScene'] as List).first as Map<String, dynamic>)['request'];
    final sample =
        ImmersiveXmp.parse(File('test/fixtures/ai_immersive/xmp_v1_scene_sample.xmp').readAsStringSync())! as SceneXmp;
    late InstalledModelService components;

    setUp(() {
      components = InstalledModelService()
        ..setStatus(depthModelTfliteComponent, const AiComponentStatus(AiComponentState.installed));
    });

    /// A Quest 3 where the relief would be offered, [asset] read as carrying [scene], or still read until [reading]
    List<Override> headset(BaseAsset asset, {SceneXmp? scene, Future<SceneXmp?>? reading}) => [
      appFlavorProvider.overrideWithValue('quest'),
      reliefDeviceFactsProvider.overrideWith((ref) async => const ReliefDeviceFacts(device: 'eureka', memoryMiB: 7600)),
      aiComponentsServiceProvider.overrideWithValue(components),
      flatStereoProvider(asset).overrideWith((ref) async => null),
      scenePhotoProvider(asset).overrideWith((ref) => reading ?? Future.value(scene)),
    ];

    testWidgets('opens the original that carries the scene, with the request of its packet', (tester) async {
      final asset = owned(name: 'salon_scene3D.jpg', width: 2048, height: 1536);
      await pumpTopBar(tester, asset, horizonOs: true, extraOverrides: headset(asset, scene: sample));

      expect(find.byTooltip('Explore the 3D scene'), findsOneWidget);
      expect(reliefButton, findsNothing, reason: 'the preview of a scene is no photo to relieve');

      await tester.tap(exploreButton);
      await tester.pumpAndSettle();

      final captured = verify(
        () => immersiveApi.open(
          captureAny(),
          any(),
          any(),
          any(),
          any(),
          captureAny(),
          any(),
          any(),
          any(),
          any(),
          any(),
          captureAny(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).captured;
      expect(captured[0], '$server/assets/${asset.id}/original?edited=false');
      final labels = captured[1] as Map<String, String>;
      expect(labels['sceneReset'], 'Reset');
      expect(labels['sceneHonesty'], 'Reconstructed from one photo, explore within its limits');
      expect(jsonDecode(captured[2] as String), designRequest);
    });

    testWidgets('a photo named like a scene shows no relief while its head is read, nor once found ordinary', (
      tester,
    ) async {
      final asset = owned(name: 'holiday_scene3D.jpg', width: 4000, height: 3000);
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        extraOverrides: headset(asset, reading: Completer<SceneXmp?>().future),
      );
      expect(exploreButton, findsNothing);
      expect(reliefButton, findsNothing);

      await pumpTopBar(tester, asset, horizonOs: true, extraOverrides: headset(asset));
      expect(exploreButton, findsNothing);
      expect(reliefButton, findsOneWidget, reason: 'an ordinary photo after all');
    });

    testWidgets('is not shown on a phone', (tester) async {
      final asset = owned(name: 'salon_scene3D.jpg', width: 2048, height: 1536);
      await pumpTopBar(tester, asset, extraOverrides: headset(asset, scene: sample));

      expect(exploreButton, findsNothing);
    });
  });

  group('ViewerTopAppBar "View in 3D" for the flat 3D media told by their file name, on a Meta Quest', () {
    const server = PresentationContext.serverEndpoint;
    final view3dButton = find.byKey(const Key('apple_spatial_view_3d'));

    List<dynamic> openedWith() => verify(
      () => immersiveApi.open(
        captureAny(),
        any(),
        captureAny(),
        any(),
        any(),
        captureAny(),
        any(),
        captureAny(),
        any(),
        any(),
        any(),
        captureAny(),
        any(),
        any(),
        kiosk: any(named: 'kiosk'),
        sourceNotice: any(named: 'sourceNotice'),
        sourceRefusal: any(named: 'sourceRefusal'),
        gaussianSplats: any(named: 'gaussianSplats'),
        watchMinDurationMs: any(named: 'watchMinDurationMs'),
        startNotice: any(named: 'startNotice'),
        slideshowSeconds: any(named: 'slideshowSeconds'),
        slideshowBackground: any(named: 'slideshowBackground'),
        slideshowTransition: any(named: 'slideshowTransition'),
      ),
    ).captured;

    // What the head of a photo says, without reading it: nothing side by side
    Override flat(BaseAsset asset) => flatStereoProvider(asset).overrideWith((ref) async => null);

    testWidgets('opens a video named side by side on the flat video screen, squeezed eyes told by its frame', (
      tester,
    ) async {
      for (final (width, format) in [(1920, FlatStereoFormat.halfSbs), (3840, FlatStereoFormat.sbs)]) {
        calls.clear();
        clearInteractions(immersiveApi);
        final asset = owned(type: .video, name: 'Movie.3D_SBS.mp4', width: width, height: 1080);
        await pumpTopBar(tester, asset, horizonOs: true);

        expect(view3dButton, findsOneWidget);
        expect(find.byTooltip('View in 3D'), findsOneWidget);
        await tester.tap(view3dButton);
        await tester.pumpAndSettle();

        final captured = openedWith();
        expect(captured[0], '$server/assets/${asset.id}/original', reason: 'the original, as for the sphere');
        expect(captured[1], isTrue, reason: 'a video');
        final labels = captured[2] as Map<String, String>;
        expect(labels['flat3dNotice'], '3D told by the file name');
        expect(labels['flat3dNoNavigation'], 'A 3D video plays on its own: B or Y goes back to the app');
        expect(labels['spatial3d'], '3D');
        expect(labels['spatial2d'], '2D (left eye)');
        expect(jsonDecode(captured[4] as String), {'kind': 'flat3d', 'version': 1, 'format': format.wire});
        expect(calls, ['suspend', 'immersive'], reason: 'width $width');
      }
    });

    testWidgets('opens a video named top and bottom, and takes it back where the viewer stopped, paused', (
      tester,
    ) async {
      final asset = owned(type: .video, name: 'Movie.Half-OU.mkv', width: 1920, height: 1080);
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        playerState: const VideoPlayerState(
          position: Duration(seconds: 12),
          duration: Duration(minutes: 1),
          status: VideoPlaybackStatus.playing,
        ),
      );
      // The video viewer keeps its player alive meanwhile
      final container = ProviderScope.containerOf(tester.element(find.byType(ViewerTopAppBar)));
      final subscription = container.listen(videoPlayerProvider(asset.id), (_, _) {});
      addTearDown(subscription.close);

      await tester.tap(view3dButton);
      await tester.pumpAndSettle();

      final captured = openedWith();
      expect(captured[3], 12000, reason: 'carries on from where the viewer played it');
      expect(jsonDecode(captured[4] as String), {'kind': 'flat3d', 'version': 1, 'format': 'halfTb'});

      await closeImmersiveViewer(tester, ImmersiveSphereCoverage.full, positionMs: 30000);
      expect(calls, ['suspend', 'immersive', 'resume at 30000 paused']);
    });

    testWidgets('opens a photo named top and bottom on the stereo quad', (tester) async {
      final asset = owned(name: 'street_HTB.jpg', width: 1920, height: 1080);
      await pumpTopBar(tester, asset, horizonOs: true, extraOverrides: [flat(asset)]);

      await tester.tap(view3dButton);
      await tester.pumpAndSettle();

      final captured = openedWith();
      expect(captured[0], '$server/assets/${asset.id}/original?edited=false');
      expect(captured[1], isFalse, reason: 'a photo');
      expect(jsonDecode(captured[4] as String), {'kind': 'flat3d', 'version': 1, 'format': 'halfTb'});
      expect((captured[2] as Map<String, String>)['flat3dNotice'], '3D told by the file name');
    });

    testWidgets('leaves the photos named side by side to the stereo photo probe', (tester) async {
      final asset = owned(name: 'beach-da2-SBS.png', width: 3840, height: 1080);
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        extraOverrides: [
          flatStereoProvider(asset).overrideWith((ref) async => const FlatStereoPhoto(eyes: StereoEyes.full)),
        ],
      );

      await tester.tap(view3dButton);
      await tester.pumpAndSettle();

      expect((jsonDecode(openedWith()[4] as String) as Map<String, dynamic>)['kind'], 'sbsPhoto');
    });

    testWidgets('is not shown with the experimental switch off', (tester) async {
      final video = owned(type: .video, name: 'Movie_SBS.mp4', width: 3840, height: 1080);
      await pumpTopBar(
        tester,
        video,
        horizonOs: true,
        appConfig: const AppConfig(viewer: ViewerConfig(flat3dByName: false)),
      );
      expect(view3dButton, findsNothing);

      final photo = owned(name: 'street_TB.jpg', width: 4000, height: 6000);
      await pumpTopBar(
        tester,
        photo,
        horizonOs: true,
        appConfig: const AppConfig(viewer: ViewerConfig(flat3dByName: false)),
        extraOverrides: [flat(photo)],
      );
      expect(view3dButton, findsNothing);
    });

    testWidgets('is not shown for a 360° video, an ordinary one, nor on a phone', (tester) async {
      final sphere = owned(type: .video, name: 'trip_SBS.mp4', width: 7680, height: 1920);
      await pumpTopBar(tester, sphere, projectionType: .equirectangular, horizonOs: true);
      expect(view3dButton, findsNothing);
      expect(panoramaButton, findsOneWidget, reason: 'it keeps its 360° button');

      final ordinary = owned(type: .video, name: 'clip.mp4', width: 1920, height: 1080);
      await pumpTopBar(tester, ordinary, horizonOs: true);
      expect(view3dButton, findsNothing);

      final onPhone = owned(type: .video, name: 'Movie_SBS.mp4', width: 3840, height: 1080);
      await pumpTopBar(tester, onPhone);
      expect(view3dButton, findsNothing);
    });

    testWidgets('gives the viewer its video back where and as it was when the immersive viewer cannot open', (
      tester,
    ) async {
      when(
        () => immersiveApi.open(
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          any(),
          kiosk: any(named: 'kiosk'),
          sourceNotice: any(named: 'sourceNotice'),
          sourceRefusal: any(named: 'sourceRefusal'),
          gaussianSplats: any(named: 'gaussianSplats'),
          watchMinDurationMs: any(named: 'watchMinDurationMs'),
          startNotice: any(named: 'startNotice'),
          slideshowSeconds: any(named: 'slideshowSeconds'),
          slideshowBackground: any(named: 'slideshowBackground'),
          slideshowTransition: any(named: 'slideshowTransition'),
        ),
      ).thenThrow(PlatformException(code: 'no-activity'));
      final asset = owned(type: .video, name: 'Movie_SBS.mp4', width: 3840, height: 1080);
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        playerState: const VideoPlayerState(
          position: Duration(seconds: 12),
          duration: Duration(minutes: 1),
          status: VideoPlaybackStatus.playing,
        ),
      );

      await tester.tap(view3dButton);
      await tester.pumpAndSettle();

      expect(calls, ['suspend', 'resume at 12000 playing']);
      expect(find.text('Could not open the immersive viewer'), findsOneWidget);
    });
  });

  group('ViewerTopAppBar "View on a big screen" on a Meta Quest', () {
    const server = PresentationContext.serverEndpoint;
    final bigScreenButton = find.byKey(const Key('immersive_big_screen'));
    final view3dButton = find.byKey(const Key('apple_spatial_view_3d'));
    // The AI relief, which may show beside it for a flat photo, has tests of its own
    const noRelief = AppConfig(aiImmersive: AiImmersiveConfig(enabled: false));

    /// What open was given: the url, whether a video, the labels, the start, the stereoPair JSON and Sharper flat
    /// screens
    List<dynamic> openedWith() => verify(
      () => immersiveApi.open(
        captureAny(),
        any(),
        captureAny(),
        any(),
        any(),
        captureAny(),
        any(),
        captureAny(),
        any(),
        any(),
        any(),
        captureAny(),
        any(),
        captureAny(),
        kiosk: any(named: 'kiosk'),
        sourceNotice: any(named: 'sourceNotice'),
        sourceRefusal: any(named: 'sourceRefusal'),
        gaussianSplats: any(named: 'gaussianSplats'),
        watchMinDurationMs: any(named: 'watchMinDurationMs'),
        startNotice: any(named: 'startNotice'),
        slideshowSeconds: any(named: 'slideshowSeconds'),
        slideshowBackground: any(named: 'slideshowBackground'),
        slideshowTransition: any(named: 'slideshowTransition'),
      ),
    ).captured;

    // What the head of a photo says, without reading it: nothing side by side
    Override flat(BaseAsset asset) => flatStereoProvider(asset).overrideWith((ref) async => null);

    testWidgets('opens an ordinary photo whole on the big screen, edited as the asset viewer shows it', (tester) async {
      final asset = owned(name: 'garden.jpg', width: 4000, height: 3000);
      await pumpTopBar(tester, asset, horizonOs: true, appConfig: noRelief, extraOverrides: [flat(asset)]);

      expect(bigScreenButton, findsOneWidget);
      expect(find.byTooltip('View on a big screen'), findsOneWidget);
      expect(view3dButton, findsNothing);
      await tester.tap(bigScreenButton);
      await tester.pumpAndSettle();

      final captured = openedWith();
      expect(captured[0], '$server/assets/${asset.id}/original?edited=true');
      expect(captured[1], isFalse, reason: 'a photo');
      final labels = captured[2] as Map<String, String>;
      expect(
        labels['bigScreenNoNavigation'],
        'On the big screen, a photo or video shows on its own: B or Y goes back to the app',
      );
      expect(labels['sharpScreensNotice'], 'Sharper flat screen');
      expect(jsonDecode(captured[4] as String), {'kind': 'bigScreen', 'version': 1});
      expect(captured[5], isTrue, reason: 'Sharper flat screens is on by default');
      expect(calls, ['immersive']);
    });

    testWidgets('opens an ordinary video on the flat video screen, and takes it back where the viewer stopped', (
      tester,
    ) async {
      final asset = owned(type: .video, name: 'clip.mp4', width: 1080, height: 1920);
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        playerState: const VideoPlayerState(
          position: Duration(seconds: 12),
          duration: Duration(minutes: 1),
          status: VideoPlaybackStatus.playing,
        ),
      );
      // The video viewer keeps its player alive meanwhile
      final container = ProviderScope.containerOf(tester.element(find.byType(ViewerTopAppBar)));
      final subscription = container.listen(videoPlayerProvider(asset.id), (_, _) {});
      addTearDown(subscription.close);

      await tester.tap(bigScreenButton);
      await tester.pumpAndSettle();

      final captured = openedWith();
      expect(captured[0], '$server/assets/${asset.id}/original', reason: 'the original, as for the sphere');
      expect(captured[1], isTrue, reason: 'a video');
      expect(captured[3], 12000, reason: 'carries on from where the viewer played it');
      expect(jsonDecode(captured[4] as String), {'kind': 'bigScreen', 'version': 1});

      await closeImmersiveViewer(tester, ImmersiveSphereCoverage.full, positionMs: 30000);
      expect(calls, ['suspend', 'immersive', 'resume at 30000 paused']);
    });

    testWidgets('tells the viewer when Sharper flat screens is off', (tester) async {
      final asset = owned(name: 'garden.jpg', width: 4000, height: 3000);
      await pumpTopBar(
        tester,
        asset,
        horizonOs: true,
        appConfig: const AppConfig(
          aiImmersive: AiImmersiveConfig(enabled: false),
          viewer: ViewerConfig(sharpFlatScreens: false),
        ),
        extraOverrides: [flat(asset)],
      );

      await tester.tap(bigScreenButton);
      await tester.pumpAndSettle();

      expect(openedWith()[5], isFalse);
    });

    testWidgets('is not shown for a 360° media, a media told 3D by its name, nor on a phone', (tester) async {
      final sphere = owned(type: .video, name: 'trip.mp4', width: 7680, height: 3840);
      await pumpTopBar(tester, sphere, projectionType: .equirectangular, horizonOs: true);
      expect(bigScreenButton, findsNothing);
      expect(panoramaButton, findsOneWidget, reason: 'it keeps its 360° button');

      final film = owned(type: .video, name: 'Movie_SBS.mp4', width: 3840, height: 1080);
      await pumpTopBar(tester, film, horizonOs: true);
      expect(bigScreenButton, findsNothing);
      expect(view3dButton, findsOneWidget, reason: 'it opens in 3D on the same screen');

      final stacked = owned(name: 'street_TB.jpg', width: 4000, height: 6000);
      await pumpTopBar(tester, stacked, horizonOs: true, appConfig: noRelief, extraOverrides: [flat(stacked)]);
      expect(bigScreenButton, findsNothing);

      final onPhone = owned(type: .video, name: 'clip.mp4', width: 1920, height: 1080);
      await pumpTopBar(tester, onPhone);
      expect(bigScreenButton, findsNothing);
    });

    testWidgets('is shown for a photo named top and bottom once 3D by file name is off', (tester) async {
      final stacked = owned(name: 'street_TB.jpg', width: 4000, height: 6000);
      await pumpTopBar(
        tester,
        stacked,
        horizonOs: true,
        appConfig: const AppConfig(
          aiImmersive: AiImmersiveConfig(enabled: false),
          viewer: ViewerConfig(flat3dByName: false),
        ),
        extraOverrides: [flat(stacked)],
      );

      expect(bigScreenButton, findsOneWidget);
      expect(view3dButton, findsNothing);
    });
  });

  group('ViewerTopAppBar "Explore the splat scene" on a splat photo (plan of 3 November 2026)', () {
    final exploreButton = find.byKey(exploreSplatPhotoButtonKey);
    final sum = '0' * 64;
    SplatPhotoXmp packet({int gaussians = 150000, int length = 3612448, int formatVersion = 1}) => SplatPhotoXmp(
      formatVersion: formatVersion,
      splatVersion: 2,
      splatGaussians: gaussians,
      splatShDegree: 3,
      splatLength: length,
      splatSha256: sum,
      splatName: 'salon_splat.spz',
    );
    late List<(BaseAsset, SplatPhotoXmp, GaussianSplatRequest)> opened;

    setUp(() => opened = []);

    /// A phone (or [device]) on which [asset] carries [xmp], or is still read until [reading]
    List<Override> splat(
      BaseAsset asset, {
      SplatPhotoXmp? xmp,
      Future<SplatPhotoXmp?>? reading,
      SplatDeviceClass? device = SplatDeviceClass.phone,
    }) => [
      splatDeviceClassProvider.overrideWithValue(device),
      splatPhotoProvider(asset).overrideWith((ref) => reading ?? Future.value(xmp)),
      splatPhotoOpenerProvider.overrideWithValue((context, ref, asset, xmp, request) async {
        opened.add((asset, xmp, request));
      }),
    ];

    testWidgets('opens the scene with the request the gate of the phone gives from the packet', (tester) async {
      final asset = owned(name: 'salon_splat.jpg', width: 1600, height: 1067);
      await pumpTopBar(tester, asset, extraOverrides: splat(asset, xmp: packet()));

      expect(find.byTooltip('Explore the splat scene'), findsOneWidget);
      await tester.tap(exploreButton);
      await tester.pumpAndSettle();

      expect(opened, hasLength(1));
      final request = opened.single.$3;
      expect(request.name, 'salon_splat.spz');
      expect(request.fileBytes, 3612448);
      expect(request.gaussians, 150000);
      expect(request.maxGaussians, splatPhoneGaussians);
    });

    testWidgets('a scene above what the device reduces is greyed with the reason, and nothing is fetched', (
      tester,
    ) async {
      final asset = owned(name: 'salon_splat.jpg', width: 1600, height: 1067);
      await pumpTopBar(tester, asset, extraOverrides: splat(asset, xmp: packet(gaussians: 5000000)));

      expect(find.byTooltip('Too large for this device (5,000,000 gaussians)'), findsOneWidget);
      expect(tester.widget<IconButton>(exploreButton).onPressed, isNull);
      await tester.tap(exploreButton, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(opened, isEmpty, reason: 'no tail request for a refused scene');
    });

    testWidgets('a copy smaller than its scene lost it, a packet of a newer version is greyed', (tester) async {
      final asset = owned(name: 'salon_splat.jpg', width: 1600, height: 1067);
      await pumpTopBar(
        tester,
        asset,
        exif: const ExifInfo(fileSize: 129918),
        extraOverrides: splat(asset, xmp: packet()),
      );
      expect(find.byTooltip('This copy lost its splat scene: another program saved the photo again'), findsOneWidget);
      expect(tester.widget<IconButton>(exploreButton).onPressed, isNull);

      await pumpTopBar(tester, asset, extraOverrides: splat(asset, xmp: packet(formatVersion: 2)));
      expect(find.byTooltip('This splat photo was made by a newer version of Immuch360'), findsOneWidget);
      expect(tester.widget<IconButton>(exploreButton).onPressed, isNull);
    });

    testWidgets('a splat photo named like a panorama stays a scene: no 360° viewer, no rotation', (tester) async {
      final asset = owned(name: 'PANO_360_salon_splat.jpg', width: 2000, height: 1000);
      await pumpTopBar(
        tester,
        asset,
        projectionType: .equirectangular,
        extraOverrides: splat(asset, reading: Completer<SplatPhotoXmp?>().future),
      );
      expect(panoramaButton, findsNothing, reason: 'nothing while its head is read');
      expect(exploreButton, findsNothing);

      await pumpTopBar(
        tester,
        asset,
        projectionType: .equirectangular,
        extraOverrides: splat(asset, xmp: packet()),
      );
      expect(panoramaButton, findsNothing);
      expect(exploreButton, findsOneWidget);
      final container = ProviderScope.containerOf(tester.element(find.byType(ViewerTopAppBar)));
      expect(container.read(rotationModeProvider(asset)), RotationMode.none);

      // Once read as an ordinary photo, the 360° viewer comes back
      await pumpTopBar(tester, asset, projectionType: .equirectangular, extraOverrides: splat(asset));
      expect(panoramaButton, findsOneWidget);
      expect(exploreButton, findsNothing);
    });

    testWidgets('a TV or iOS gets no button, but the line saying where to explore it, for 4 seconds', (tester) async {
      final asset = owned(name: 'salon_splat.jpg', width: 1600, height: 1067);
      await pumpTopBar(tester, asset, extraOverrides: splat(asset, xmp: packet(), device: null));
      await tester.pump();

      expect(exploreButton, findsNothing);
      const line = 'Splat scene: explore it on a computer, an Android phone or tablet, or a Meta Quest 3 or 3S';
      expect(find.text(line), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text(line), findsNothing);
    });

    testWidgets('with Gaussian splats off, nothing is read nor offered', (tester) async {
      final asset = owned(name: 'salon_splat.jpg', width: 1600, height: 1067);
      await pumpTopBar(
        tester,
        asset,
        appConfig: const AppConfig(viewer: ViewerConfig(gaussianSplats: false)),
        extraOverrides: [
          splatDeviceClassProvider.overrideWithValue(SplatDeviceClass.phone),
          splatPhotoServiceProvider.overrideWithValue(
            SplatPhotoService(
              localFile: (_) async => throw StateError('no read with the splats off'),
              serverReader: (_) => throw StateError('no read with the splats off'),
            ),
          ),
        ],
      );
      expect(exploreButton, findsNothing);
    });
  });

  group('ViewerTopAppBar Enhance group of a video on a computer (lot 2 of the video enhancement)', () {
    final group = find.byKey(const Key('video_enhance_group'));
    final ownButton = find.byKey(const Key('video_enhance_button'));

    setUp(() {
      VideoPictureStore.folder = () async => throw const FileSystemException('no folder in this test');
      VideoPictureStore.forget();
      MediaKitVideoPlayerController.pictureGpu = () async => PictureGpu.dedicated;
    });

    tearDown(VideoPictureStore.forget);

    /// [body] on [platform], the override given back before the test ends, as the framework asks
    Future<void> on(TargetPlatform platform, Future<void> Function() body) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        await body();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    }

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(kebabMenu);
      await tester.pumpAndSettle();
    }

    testWidgets("a video's menu holds the group, its switch turned without closing the menu", (tester) async {
      await on(TargetPlatform.windows, () async {
        await pumpTopBar(tester, owned(type: .video, width: 854, height: 480));
        expect(group, findsNothing, reason: 'in the menu, not in the bar');
        await openMenu(tester);
        expect(group, findsOneWidget);
        expect(find.text('Enhance'), findsOneWidget);
        final sharper = find.byKey(const Key('video_enhance_sharper'));
        expect(tester.widget<SwitchListTile>(sharper).value, isTrue, reason: 'on by default with a card of its own');
        await tester.tap(sharper);
        await tester.pumpAndSettle();
        expect(VideoPictureStore.settings.value.sharper, isFalse);
        expect(group, findsOneWidget, reason: 'the menu stays open');
        expect(tester.widget<SwitchListTile>(sharper).value, isFalse);
        expect(find.byKey(const Key('video_enhance_driver')), findsOneWidget);
      });
    });

    testWidgets('no group for a photo, on a phone, a tablet, a TV layout, or the Quest', (tester) async {
      await on(TargetPlatform.windows, () async {
        await pumpTopBar(tester, owned(width: 4000, height: 3000));
        await openMenu(tester);
        expect(group, findsNothing, reason: 'a photo');
        expect(desktopEnhanceMenuChildren(isVideo: true, tv: true), isEmpty, reason: 'the remote control layout');
        expect(desktopEnhancePopupEntries<void>(isVideo: true, tv: true), isEmpty);
        expect(desktopEnhanceButton(tv: true), isNull);
        expect(desktopEnhanceMenuChildren(isVideo: true, tv: false), hasLength(2));
      });
      for (final (platform, quest) in [
        (TargetPlatform.android, false),
        (TargetPlatform.android, true),
        (TargetPlatform.iOS, false),
      ]) {
        await on(platform, () async {
          await pumpTopBar(tester, owned(type: .video, width: 854, height: 480), horizonOs: quest);
          await openMenu(tester);
          expect(group, findsNothing, reason: '$platform, Quest $quest');
          expect(ownButton, findsNothing, reason: '$platform, Quest $quest');
          expect(desktopEnhanceMenuChildren(isVideo: true, tv: false), isEmpty);
          expect(desktopEnhancePopupEntries<void>(isVideo: true, tv: false), isEmpty);
          expect(desktopEnhanceButton(tv: false), isNull);
        });
      }
    });

    testWidgets('the read only mode of a computer, which has no menu: a button of its own for a video', (tester) async {
      await on(TargetPlatform.windows, () async {
        await pumpTopBar(tester, owned(type: .video, width: 854, height: 480), readonly: true);
        expect(kebabMenu, findsNothing);
        expect(ownButton, findsOneWidget);
        await tester.tap(ownButton);
        await tester.pumpAndSettle();
        expect(group, findsOneWidget);
        await pumpTopBar(tester, owned(width: 4000, height: 3000), readonly: true);
        expect(ownButton, findsNothing, reason: 'a photo');
      });
    });
  });

  group('ViewerTopAppBar "Send by light" on a TV (lot VQ-TV-SEND)', () {
    final lightButton = find.byKey(const Key('tv_send_by_light'));

    Future<void> pumpTv(WidgetTester tester, BaseAsset asset, {required bool tv, required bool offered}) => pumpTopBar(
      tester,
      asset,
      extraOverrides: [tvModeProvider.overrideWith((ref) => tv), lightSendOfferedProvider.overrideWithValue(offered)],
    );

    testWidgets('a photo and a video: the button with the others of the bar, where the remote goes up to', (
      tester,
    ) async {
      for (final type in [AssetType.image, AssetType.video]) {
        await pumpTv(tester, owned(type: type), tv: true, offered: true);
        expect(lightButton, findsOneWidget, reason: '$type');
        expect(find.byTooltip('Send by light'), findsOneWidget);
        expect(find.descendant(of: lightButton, matching: find.byIcon(Icons.flare_rounded)), findsOneWidget);
        expect(kebabMenu, findsNothing, reason: 'a TV has no menu in the viewer');
      }
    });

    testWidgets('not where the build does not carry it, nor in the layout of a phone, which has it in its menu', (
      tester,
    ) async {
      await pumpTv(tester, owned(), tv: true, offered: false);
      expect(lightButton, findsNothing, reason: 'not offered');
      await pumpTv(tester, owned(), tv: false, offered: true);
      expect(lightButton, findsNothing, reason: 'the menu of a phone holds it');
      expect(kebabMenu, findsOneWidget);
    });

    testWidgets('hidden with the other buttons while the details show', (tester) async {
      await pumpTopBar(
        tester,
        owned(),
        showingDetails: true,
        extraOverrides: [tvModeProvider.overrideWith((ref) => true), lightSendOfferedProvider.overrideWithValue(true)],
      );
      expect(lightButton, findsNothing);
    });
  });
}
