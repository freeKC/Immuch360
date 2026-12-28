// 360° panoramas, ported from web. Kept in one file on purpose, apart from the rule deciding
// what is a panorama (isPanoramaProvider), shared with the top bar and the edit action. The
// only new dependency is sensors_plus, for the optional gyroscope mode. The raw dual fisheye
// photos of Insta360 cameras are stitched into equirect images before the sphere shows them
// (see dual_fisheye_stitcher.dart). A panorama a computer generated beyond the edges of a photo
// (see generated_panorama.dart) opens on the photo, says so for a few seconds while the photo is
// outlined, and keeps its "360° AI" badge.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/spherical_start.dart';
import 'package:immich_mobile/desktop/video/video_still.dart';
import 'package:immich_mobile/desktop/window/desktop_shortcuts.dart';
import 'package:immich_mobile/desktop/window/desktop_trackpad_pinch.dart';
import 'package:immich_mobile/desktop/window/full_screen.dart';
import 'package:immich_mobile/domain/models/ai_immersive/generated_panorama.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/rate_app.dart';
import 'package:immich_mobile/domain/models/raw/dual_fisheye_calibration.dart';
import 'package:immich_mobile/domain/models/raw/stabilization.dart';
import 'package:immich_mobile/domain/models/sphere_coverage.dart';
import 'package:immich_mobile/domain/models/stereo_layout.dart';
import 'package:immich_mobile/domain/models/unedited_frame.dart';
import 'package:immich_mobile/domain/models/video_audio_track.dart';
import 'package:immich_mobile/domain/models/video_buffering.dart';
import 'package:immich_mobile/domain/services/rate_app.service.dart';
import 'package:immich_mobile/domain/services/raw/dual_fisheye_stitcher.dart';
import 'package:immich_mobile/domain/services/raw/insta360_trailer.dart';
import 'package:immich_mobile/domain/services/raw/raw_360_detection.dart';
import 'package:immich_mobile/domain/services/raw/raw_video_plan.dart';
import 'package:immich_mobile/domain/services/raw/raw_video_stabilization.dart';
import 'package:immich_mobile/domain/services/spherical_probe.dart';
import 'package:immich_mobile/domain/services/video_source_policy.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/loaders/image_request.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/platform/spherical_video_api.g.dart' show SphericalVideoApi;
import 'package:immich_mobile/platform/tv_api.g.dart' show TvDeviceInfo;
import 'package:immich_mobile/platform/video_decoder_api.g.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/video_failure_panel.widget.dart';
import 'package:immich_mobile/presentation/widgets/drone/dji_live_transient.dart';
import 'package:immich_mobile/presentation/widgets/images/image_provider.dart';
import 'package:immich_mobile/presentation/widgets/tv/remote_keys.dart';
import 'package:immich_mobile/presentation/widgets/tv/tv_focus_ring.widget.dart';
import 'package:immich_mobile/providers/asset_viewer/panorama.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/sphere_coverage.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/spherical_probe.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';
import 'package:immich_mobile/providers/asset_viewer/video_source.provider.dart';
import 'package:immich_mobile/providers/infrastructure/asset_viewer/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/device_features.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/storage.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/raw/dual_fisheye.provider.dart';
import 'package:immich_mobile/providers/raw/raw_video.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_file_path.provider.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/utils/image_url_builder.dart';
import 'package:logging/logging.dart';
import 'package:openapi/api.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// 360° videos play in a native player: SphericalVideoActivity on Android, SphericalVideoViewController on iOS; on a
/// computer, in the 360° player route of the app wherever libmpv loaded (desktop/video/spherical_player_route.dart)
final panorama360VideoSupportedProvider = Provider<bool>(
  (_) => !kIsWeb && (Platform.isAndroid || Platform.isIOS || (CurrentPlatform.isDesktop && desktopVideoAvailable)),
);

final _log = Logger('PanoramaViewer');

/// Plays [asset] full screen in the native 360° player, from the file the viewer plays: the copy on the phone when
/// there is one, else the server's original or its transcoded stream, as the settings and the decoders of the phone
/// say (see [chooseVideoSource]); the player switches to the transcoded stream by itself when it cannot play the
/// original, unless the user chose the original whatever happens. A message tells when the choice went against the
/// original, or when the original plays although the phone cannot decode it. Meanwhile the viewer's player is
/// stopped, see [VideoPlayerNotifier.suspendForExternalPlayer].
///
/// The player shows the left eye of a 3D video, over the whole sphere or its front half (VR180), as the file declares
/// (see [SphericalProbeService]) or else as guessed from the video dimensions and name (see [resolveSphereView]),
/// until the user picks another layout or coverage. The coverage the user picked is remembered for the asset, see
/// [SphericalVideoSession].
///
/// On a computer the 360° player starts where the viewer's player was, from its start for a video that ended, and
/// shows the viewer's last frame until its own first frame (see [SphericalStarts] and [DesktopVideoStills]).
///
/// A raw video of a 360° camera (see [rawMediaKindProvider]) goes with the rawProjection JSON of its plan (see
/// [RawVideoResolver]): the tracks to decode, the other file of a split pair, and the calibration or the cube faces
/// the player maps on the sphere itself, one picture over the whole sphere. One that does not open (the other file of
/// its pair missing, a layout the player does not play) says why (see [rawVideoUnsupportedMessage]). One of two
/// streams that the decoders of the phone may not keep up with says so, and opens anyway.
///
/// A raw video whose camera recorded its motion (see [rawKindHasMotionTrack]) plays stabilised where the player can
/// (see [videoStabilizationSupportedProvider]): the player opens at once with the switch of the stabilisation, the
/// table is built in a background isolate meanwhile and reaches the player when ready (see [RawVideoStabilizer]); the
/// playback never waits for it. The setting "Stabilize with the camera's gyroscope" says where the switch starts.
///
/// A server video whose only stream is beyond the decoders of the device (see
/// [VideoSourceService.refusedServerStream]: a 5.7K H.264 export the server left as it is, on a TV) opens no player
/// that would load forever: the user reads why, with the server setting that makes a copy the device plays, and may
/// still try. Not when the user chose the original whatever happens: the notice of that choice tells already.
Future<void> openPanoramaVideo(BuildContext context, WidgetRef ref, BaseAsset asset) async {
  final remoteId = asset.remoteId;
  final localId = asset.localId;
  if (remoteId == null && localId == null) {
    return;
  }
  // Read before the first await: the viewer may be gone by then
  final api = ref.read(sphericalVideoApiProvider);
  final session = ref.read(sphericalVideoSessionProvider);
  final coverageOverrides = ref.read(sphereCoverageOverridesProvider.notifier);
  final probeService = ref.read(sphericalProbeServiceProvider);
  final storage = ref.read(storageRepositoryProvider);
  final player = ref.read(videoPlayerProvider(asset.id).notifier);
  // The 360° player of a computer carries on from where the viewer's player is, unless it reached the end
  // (spherical_start.dart); read here with the rest, before the first await
  final playback = ref.read(videoPlayerProvider(asset.id));
  final startAt = playback.status == VideoPlaybackStatus.completed ? Duration.zero : playback.position;
  final videoSources = ref.read(videoSourceServiceProvider);
  final policy = ref.read(appConfigProvider).viewer.videoSourcePolicy;
  final rawKind = ref.read(rawMediaKindProvider(asset));
  final rawResolver = ref.read(rawVideoResolverProvider);
  final rawInputs = ref.read(rawAssetInputsProvider);
  final stabilizationSupported = ref.read(videoStabilizationSupportedProvider);
  final stabilizationEnabled = ref.read(appConfigProvider).viewer.stabilizeVideos;
  final stabilizationBuilder = ref.read(rawStabilizationBuilderProvider);
  final motion = ref.read(appConfigProvider).viewer.panoramaGyroscope;
  // Immuch360: a video another app handed over plays from its file (Open with)
  final openedFile = viewIntentFileOf(ref);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final t = context.t;
  final closeLabel = context.t.close;
  final errorMessage = context.t.errors.unable_to_play_video;
  final labels = {
    ...sphereViewerLabels(context.t),
    ...audioTrackLabels(context.t, Localizations.localeOf(context)),
    ...videoBufferingLabels(context.t),
    ...videoSourceLabels(context.t),
    ...rawVideoLabels(context.t),
    ...videoStabilizationLabels(context.t),
    ...sphereMotionLabels(context.t),
  };

  // The frame the viewer showed, until it is posted for the 360° player (who disposes it from then on)
  ui.Image? still;
  try {
    // The native player reads file:// URIs too, and ignores the headers for them
    final localFile = openedFile != null
        ? File(openedFile)
        : localId != null
        ? await storage.getFileForAsset(localId)
        : null;
    // A video only on the phone, which the user chose to view as 360°, has no server copy
    if (localFile == null && remoteId == null) {
      _log.warning('No file to play in 360° for ${asset.name}');
      return;
    }
    final probe = await probeService.probe(asset, localFile: localFile);
    // A file on the phone plays as it is: only the server has a transcoded stream to choose
    final source = localFile != null
        ? ChosenVideoSource(url: localFile.uri.toString())
        : await videoSources.serverSource(videoId: remoteId!, policy: policy, probe: probe);
    RawVideoPlan? plan;
    if (rawKind != null && asset.isVideo) {
      try {
        plan = await rawResolver.resolve(
          kind: rawKind,
          input: rawInputs.input(asset, localFile: localFile, source: source, probe: probe),
          findSibling: rawInputs.siblings(asset, localFile: localFile, source: source),
        );
      } on RawVideoUnsupportedException catch (error) {
        _log.info('${asset.name} does not open in 360°: $error');
        messenger?.showSnackBar(SnackBar(content: Text(rawVideoUnsupportedMessage(t, error))));
        return;
      }
    }
    final rawSource = rawViewSourceLine(asset.name, plan, source);
    if (rawSource != null) {
      _log.info(rawSource);
    }
    if (localFile == null && plan == null && policy != VideoSourcePolicy.alwaysOriginal) {
      final refused = await videoSources.refusedServerStream(videoId: remoteId!, probe: probe, source: source);
      if (refused != null) {
        _log.warning('${asset.name} is beyond the decoders of this device, with no smaller stream: ${refused.reason}');
        if (!context.mounted || !await confirmUndecodableVideo(context, probe, refused)) {
          return;
        }
      }
    }
    final view = plan != null
        ? raw360SphereView
        : resolveSphereView(
            fileName: asset.name,
            width: asset.width,
            height: asset.height,
            probe: probe,
            chosenCoverage: coverageOverrides.get(asset),
          );
    session.start(asset: asset, coverage: view.coverage, coverageGuess: view.coverageGuess);
    // On a computer, the frame the viewer shows, taken before its player stops (none on the phones)
    still = await DesktopVideoStills.instance.grab(player);
    // Stopped before the viewer goes to the background: it neither plays nor buffers behind the 360° player.
    // The viewer lifts this when the app resumes, which closing the player brings about on iOS as well: its full
    // screen presentation hides the Flutter view, and the app lifecycle follows.
    await player.suspendForExternalPlayer();
    // A raw video of two tracks plays its original whatever was chosen: a word about the choice would be wrong
    final notice = plan == null || plan.url == source.url ? source.notice : null;
    if (notice != null) {
      messenger?.showSnackBar(SnackBar(content: Text(notice.message(StaticTranslations.instance))));
    }
    if (plan != null) {
      await warnOfTwoRawStreams(plan, videoSources, messenger, t);
    }
    final url = plan?.url ?? source.url;
    SphericalStarts.instance.post(url, startAt);
    SphericalStarts.instance.postStill(url, still);
    still = null;
    await openStabilizedSphericalVideo(
      api: api,
      session: session,
      url: url,
      plan: plan,
      supported: stabilizationSupported,
      enabled: stabilizationEnabled,
      build: stabilizationBuilder,
      motion: motion,
      open: () => api.open(
        url,
        ApiService.getRequestHeaders(),
        asset.name,
        closeLabel,
        errorMessage,
        view.layout,
        labels,
        view.coverage,
        plan != null ? plan.fallbackUrl : source.fallbackUrl,
        plan?.toNativeJson(),
      ),
    );
  } catch (error, stackTrace) {
    _log.severe('Cannot open the 360° video player for ${asset.name}', error, stackTrace);
    // Taken but not posted yet (the suspend or the warning about two raw streams threw), or posted and not taken
    still?.dispose();
    SphericalStarts.instance.dropStill();
    session.cancel();
    // Nothing else would bring the viewer's player back
    await player.resumeAfterExternalPlayer();
  }
}

/// Tells the user that the video [probe] describes is beyond the decoders of the device ([verdict]), and for a server
/// video ([fromServer]) that the server can make a copy it plays. True when the user still wants to try, false on Close
/// or Back (the default, focused).
Future<bool> confirmUndecodableVideo(
  BuildContext context,
  SphericalProbe? probe,
  DecodeVerdict verdict, {
  bool fromServer = true,
}) async {
  final t = context.t;
  final text = describeVideoFailure(
    const VideoPlaybackFailure(VideoFailureKind.error),
    (probe: probe, verdict: verdict, bitRate: null),
    t,
    fromServer: fromServer,
    locale: Localizations.localeOf(context).toLanguageTag(),
  );
  final play = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('undecodable_video_dialog'),
      title: Text(text.title),
      content: Text([?text.cause, if (fromServer) t.video_failed_server_hint].join('\n\n')),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(true), child: Text(t.play)),
        TextButton(autofocus: true, onPressed: () => Navigator.of(context).pop(false), child: Text(t.close)),
      ],
    ),
  );
  return play ?? false;
}

/// Opens the native 360° player at [url] with [open], told about the stabilisation first where the player stabilises
/// ([supported], with the setting [enabled]). The raw video of [plan], whose camera wrote a motion track the app reads
/// in a file read at any position (see [RawVideoStabilizer.applies]), opens with the switch of the stabilisation; its
/// table is built by [build] (in a background isolate) meanwhile and reaches the player when ready, the playback never
/// waiting for it, and closing the player ([session]) stops the build. Any other video is told the setting alone (see
/// [tellStabilizationSetting]): the switch of a CAMM track starts there. The one way both the library
/// ([openPanoramaVideo]) and the shares and folders ([openSphericalVideoUrl]) open the player.
///
/// The player is told first the gyroscope choice [motion] it opens with, the setting the 360° photo viewer shares (see
/// [tellMotionSetting]).
///
/// Returns the delivery of the table, not to be awaited before the video plays; null when no table is built.
Future<Future<StabilizationTable?>?> openStabilizedSphericalVideo({
  required SphericalVideoApi api,
  required SphericalVideoSession session,
  required String url,
  required RawVideoPlan? plan,
  required bool supported,
  required bool enabled,
  required RawStabilizationBuilder build,
  required bool motion,
  required Future<void> Function() open,
}) async {
  await tellMotionSetting(api, enabled: motion);
  final candidate = plan != null && supported
      ? RawVideoStabilizer(api: api, url: url, enabled: enabled, plan: plan, build: build)
      : null;
  final stabilizer = candidate != null && candidate.applies ? candidate : null;
  if (stabilizer != null) {
    // Closing the player stops the build of its table
    session.whenClosed(stabilizer.cancel);
    await stabilizer.announce();
  } else if (supported) {
    await tellStabilizationSetting(api, url, enabled: enabled);
  }
  await open();
  if (stabilizer == null) {
    return null;
  }
  // Not awaited: the video plays meanwhile, the table reaches the player when ready
  final delivery = stabilizer.deliver();
  unawaited(delivery);
  return delivery;
}

/// Plays the video at [url] full screen in the native 360° player, like [openPanoramaVideo] for a video that is no
/// asset: a file of a network share or of a folder of the device, streamed through the local media bridge. [title]
/// names it in the player, [layout] and [coverage] are what the player opens with (see [resolveSphereView]); the user
/// can change them there, and nothing is remembered. [fallbackUrl] is a stream the player switches to when it cannot
/// play [url], null for none. [plan] is the plan of a raw video (its rawProjection JSON goes to the player, see
/// [RawVideoPlan.toNativeJson]), null for an equirectangular one: one whose camera recorded its motion plays
/// stabilised as in the library, when its share reads it at any position (see [openStabilizedSphericalVideo]).
///
/// Meanwhile [player], the page's own player when there is one, is stopped (see
/// [VideoPlayerNotifier.suspendForExternalPlayer]): the page lifts this when the app resumes, which closing the 360°
/// player brings about, and a failure to open gives it back right away. Returns whether the 360° player opened.
///
/// On a computer the 360° player starts at [startAt], where the page's player was (see [SphericalStarts]); null for
/// the beginning. It shows the last frame of the page's player until its own first frame (see [DesktopVideoStills]).
Future<bool> openSphericalVideoUrl(
  BuildContext context,
  WidgetRef ref, {
  required String url,
  Map<String, String> headers = const {},
  required String title,
  required StereoLayout layout,
  required SphereCoverage coverage,
  VideoPlayerNotifier? player,
  String? fallbackUrl,
  RawVideoPlan? plan,
  Duration? startAt,
}) async {
  if (startAt != null) {
    SphericalStarts.instance.post(url, startAt);
  }
  // Read before the first await: the page may be gone by then
  final api = ref.read(sphericalVideoApiProvider);
  final stabilizationSupported = ref.read(videoStabilizationSupportedProvider);
  final stabilizationEnabled = ref.read(appConfigProvider).viewer.stabilizeVideos;
  final stabilizationBuilder = ref.read(rawStabilizationBuilderProvider);
  final motion = ref.read(appConfigProvider).viewer.panoramaGyroscope;
  // The session takes the events of the player; without an asset, it has nothing to remember when it closes, but
  // stops the build of a stabilisation table then
  final session = ref.read(sphericalVideoSessionProvider)..cancel();
  final closeLabel = context.t.close;
  final errorMessage = context.t.errors.unable_to_play_video;
  final labels = {
    ...sphereViewerLabels(context.t),
    ...audioTrackLabels(context.t, Localizations.localeOf(context)),
    ...videoBufferingLabels(context.t),
    ...videoSourceLabels(context.t),
    ...rawVideoLabels(context.t),
    ...videoStabilizationLabels(context.t),
    ...sphereMotionLabels(context.t),
  };

  try {
    // On a computer, the frame the page shows, taken before its player stops (none on the phones)
    SphericalStarts.instance.postStill(url, await DesktopVideoStills.instance.grab(player));
    await player?.suspendForExternalPlayer();
    await openStabilizedSphericalVideo(
      api: api,
      session: session,
      url: url,
      plan: plan,
      supported: stabilizationSupported,
      enabled: stabilizationEnabled,
      build: stabilizationBuilder,
      motion: motion,
      open: () => api.open(
        url,
        headers,
        title,
        closeLabel,
        errorMessage,
        layout,
        labels,
        coverage,
        fallbackUrl,
        plan?.toNativeJson(),
      ),
    );
    return true;
  } catch (error, stackTrace) {
    _log.severe('Cannot open the 360° video player for $title', error, stackTrace);
    SphericalStarts.instance.dropStill();
    session.cancel();
    await player?.resumeAfterExternalPlayer();
    return false;
  }
}

/// Tells the native 360° player the gyroscope choice it opens with, right before it opens: [enabled] true, the motion
/// of the phone turns the view and drags add to it; false, touch alone turns it, the motion ignored. The setting the
/// 360° photo viewer shares (ViewerConfig.panoramaGyroscope), which the button of the player changes in turn (see
/// [SphericalVideoSession.motionChanged]). A failure to tell the player never stops the playback: it opens with the
/// motion off, and the log keeps why.
Future<void> tellMotionSetting(SphericalVideoApi api, {required bool enabled}) async {
  try {
    await api.setMotion(enabled);
  } catch (error) {
    _log.warning('Could not tell the 360° player the gyroscope setting: $error');
  }
}

/// Tells the user, before the player opens, when the phone may not decode the two streams of [plan] at once (two
/// tracks of one file, or the two files of a split pair): the decoder check of [videoSources] asked about two streams
/// of its largest track (see [VideoSourceService.twoStreamVerdict]). The player opens anyway, and falls back by itself
/// when the decoders fail. Nothing for one stream, nor when the check does not answer.
Future<void> warnOfTwoRawStreams(
  RawVideoPlan plan,
  VideoSourceService videoSources,
  ScaffoldMessengerState? messenger,
  Translations t,
) async {
  if (plan.tracks.length < 2) {
    return;
  }
  final track = plan.tracks.reduce(
    (a, b) => (b.width ?? 0) * (b.height ?? 0) > (a.width ?? 0) * (a.height ?? 0) ? b : a,
  );
  final verdict = await videoSources.twoStreamVerdict(
    codec: track.codec,
    codecs: track.codecs,
    width: track.width,
    height: track.height,
    frameRate: track.frameRate,
    bitDepth: track.bitDepth,
  );
  if (verdict?.supported == false) {
    _log.info('Two streams of ${track.width} x ${track.height} may be too much: ${verdict?.reason}');
    messenger?.showSnackBar(
      SnackBar(content: Text(t.raw_video_two_decoders_heavy(size: '${track.width}x${track.height}'))),
    );
  }
}

// Value of a GPano tag, written as an attribute (GPano:Name="1.5", as cameras do) or as an element
// (<GPano:Name>1.5</GPano:Name>, as the server's copy into previews does)
double? _gpanoTag(String xmp, String name) {
  final match = RegExp(
    'GPano:$name'
    r'''(?:\s*=\s*["']|>)\s*([-+]?(?:\d+\.?\d*|\.\d+))''',
  ).firstMatch(xmp);
  return match == null ? null : double.tryParse(match.group(1)!);
}

// The GPano crop: which part of the full sphere the image covers, normalised to [0, 1]
@visibleForTesting
Rect? parseGPanoCrop(String xmp) {
  double? tag(String name) => _gpanoTag(xmp, name);
  final fullWidth = tag('FullPanoWidthPixels');
  final fullHeight = tag('FullPanoHeightPixels');
  final left = tag('CroppedAreaLeftPixels');
  final top = tag('CroppedAreaTopPixels');
  final width = tag('CroppedAreaImageWidthPixels');
  final height = tag('CroppedAreaImageHeightPixels');
  if (fullWidth == null || fullHeight == null || left == null || top == null || width == null || height == null) {
    return null;
  }
  return Rect.fromLTWH(left / fullWidth, top / fullHeight, width / fullWidth, height / fullHeight);
}

/// The view a panorama asks to open on, in degrees. Headings are compass headings: the center of the image points
/// to [poseHeading], 0 when the file does not say. Pitch is positive upwards.
typedef GPanoInitialView = ({double heading, double pitch, double poseHeading});

// Like the web viewer (Photo Sphere Viewer), only when both the heading and the pitch are set
@visibleForTesting
GPanoInitialView? parseGPanoInitialView(String xmp) {
  final heading = _gpanoTag(xmp, 'InitialViewHeadingDegrees');
  final pitch = _gpanoTag(xmp, 'InitialViewPitchDegrees');
  if (heading == null || pitch == null) {
    return null;
  }
  return (heading: heading, pitch: pitch, poseHeading: _gpanoTag(xmp, 'PoseHeadingDegrees') ?? 0);
}

// The GPano projection, as written: "equirectangular" for a 360° panorama, the value the server flags 360° assets
// by in their exif (ProjectionType), "cylindrical" for a flat one
@visibleForTesting
String? parseGPanoProjectionType(String xmp) =>
    RegExp(r'''GPano:ProjectionType(?:\s*=\s*["']|>)\s*([A-Za-z_-]+)''').firstMatch(xmp)?.group(1);

/// What the viewer takes from the GPano XMP of a panorama: [crop] is the part of the full sphere the image
/// covers, normalised to [0, 1], null for a full sphere. See [isPartialSphere] for crops covering the whole sphere.
typedef GPano = ({Rect? crop, GPanoInitialView? initialView});

/// The GPano tags of a file: its [projectionType] as written (see [isEquirectangularGPano]), and what the viewer
/// takes from them (see [GPano])
typedef GPanoTags = ({String? projectionType, Rect? crop, GPanoInitialView? initialView});

/// Whether [tags] declare a 360° panorama: an equirectangular projection, in any case, as the server rules on exif
bool isEquirectangularGPano(GPanoTags tags) => tags.projectionType?.toLowerCase() == 'equirectangular';

// Length of the windows at the head and at the tail of a file where the GPano XMP is looked for
const _gpanoWindow = 131072;

GPanoTags? _parseGPanoTags(String xmp) {
  final projectionType = parseGPanoProjectionType(xmp);
  final crop = parseGPanoCrop(xmp);
  final initialView = parseGPanoInitialView(xmp);
  if (projectionType == null && crop == null && initialView == null) {
    return null;
  }
  return (projectionType: projectionType, crop: crop, initialView: initialView);
}

/// Reads the GPano tags of a file [length] bytes long through [read], from the same windows as [fetchGPano] reads
/// on the server: the head of the file, where JPEG files carry their XMP, else its tail. Null when neither holds
/// GPano tags. Errors of [read] are not caught.
Future<GPanoTags?> readGPanoTags(ByteRangeReader read, int length) async {
  for (final offset in {0, if (length > _gpanoWindow) length - _gpanoWindow}) {
    final tags = _parseGPanoTags(String.fromCharCodes(await read(offset, _gpanoWindow)));
    if (tags != null) {
      return tags;
    }
  }
  return null;
}

/// Reads the GPano tags of a photo on the device, see [readGPanoTags]. Errors are not caught.
Future<GPanoTags?> readGPanoFile(File file) async {
  final handle = await file.open();
  try {
    return await readGPanoTags((offset, length) async {
      await handle.setPosition(offset);
      return handle.read(length);
    }, await handle.length());
  } finally {
    await handle.close();
  }
}

/// The image category (field 129 of the trailer, see [Insta360Trailer.imageCategory]) of a photo an Insta360 camera
/// stitched into an equirect picture itself
const insta360StitchedImageCategory = 6;

/// Whether the photo of [length] bytes that [read] reads, which ends with the trailer of an Insta360 camera (see
/// hasInsta360Trailer), is an equirect picture the camera stitched itself rather than its two fisheye circles: its
/// trailer says so (see [insta360StitchedImageCategory]). For a photo found raw by its trailer only: a .insp is raw
/// whatever. Reads the metadata of the trailer, not its IMU samples. Errors of [read] are not caught.
Future<bool> isInsta360StitchedPhoto(ByteRangeReader read, int length) async =>
    (await readInsta360Trailer(read, length, maxImuLength: 0))?.imageCategory == insta360StitchedImageCategory;

/// Where the viewer looks first for a GPano initial view, as its longitude and latitude in degrees.
///
/// The viewer's longitude is 0 at the center column of the full panorama and grows to the right, and the center
/// of the image points to the pose heading: the longitude is how far clockwise the initial heading is from it.
/// Photo Sphere Viewer, on the web, does the same by turning the sphere by the pose heading.
@visibleForTesting
({double longitude, double latitude}) initialViewDirection(GPanoInitialView view) =>
    (longitude: (view.heading - view.poseHeading + 180) % 360 - 180, latitude: view.pitch.clamp(-90.0, 90.0));

/// Reads the GPano tags from the XMP of a preview image with byte range requests: JPEG previews carry
/// the XMP at the head of the file, WebP previews at the tail. Returns null when there is neither a crop
/// nor an initial view.
Future<GPano?> fetchGPano(http.Client client, Uri url, {Duration timeout = const Duration(seconds: 5)}) async {
  const window = 131072;
  for (final range in const ['bytes=0-${window - 1}', 'bytes=-$window']) {
    final http.Response response;
    try {
      response = await client.get(url, headers: {'range': range}).timeout(timeout);
    } catch (_) {
      return null; // keep the full sphere
    }
    if (response.statusCode != 200 && response.statusCode != 206) {
      return null;
    }
    final xmp = String.fromCharCodes(response.bodyBytes);
    final crop = parseGPanoCrop(xmp);
    final initialView = parseGPanoInitialView(xmp);
    final found = crop != null || initialView != null;
    // A server ignoring the range header, or a file shorter than the window, already sent everything
    if (found || response.statusCode == 200 || response.bodyBytes.length < window) {
      return found ? (crop: crop, initialView: initialView) : null;
    }
  }
  return null;
}

// Slower rotations, in rad/s, are sensor noise: ignoring them keeps the view from drifting
const _gyroNoiseThreshold = 0.005;

/// Turns the view, in degrees, by the rotation the gyroscope measured over [dt] seconds.
///
/// Rates are in rad/s around the device axes, as sensors_plus reports them on Android and iOS alike: x towards
/// the right edge of the screen, y towards its top, z out of it, all taken in portrait, and a positive rate turns
/// counterclockwise as seen from the tip of the axis. [orientation] is how the screen content is rotated.
@visibleForTesting
({double longitude, double latitude}) applyGyroRotation({
  required double longitude,
  required double latitude,
  required double rateX,
  required double rateY,
  required double rateZ,
  required double dt,
  required DeviceOrientation orientation,
}) {
  // Rotation around the axes of the screen as the user sees it
  final (aroundScreenRight, aroundScreenUp) = switch (orientation) {
    DeviceOrientation.portraitUp => (rateX, rateY),
    // Top of the phone on the left
    DeviceOrientation.landscapeLeft => (-rateY, rateX),
    DeviceOrientation.portraitDown => (-rateX, -rateY),
    // Top of the phone on the right
    DeviceOrientation.landscapeRight => (rateY, -rateX),
  };
  double degrees(double rate) => rate.abs() < _gyroNoiseThreshold ? 0 : rate * dt * 180 / math.pi;

  // Turning the phone to the right is clockwise around the screen's up axis: look further right, like dragging
  // to the left. Tilting its top towards the user is counterclockwise around the screen's right axis: the back
  // of the phone points higher, look up. Rolling around z is ignored: the view has no roll.
  return (
    longitude: longitude - degrees(aroundScreenUp),
    latitude: (latitude + degrees(aroundScreenRight)).clamp(-90.0, 90.0),
  );
}

// After a drag, the view keeps turning and slows down with this time constant, in seconds
const _inertiaTimeConstant = 0.3;
// Slower than 0.05° per frame at 60 fps, the rotation stops
const _inertiaStopSpeed = 0.05 * 60;

/// One frame of the rotation that goes on after a drag, over [dt] seconds.
///
/// [velocity] is in degrees per second, of longitude along x and of latitude along y. It decays exponentially,
/// with a time constant of 0.3 s, and the step integrates that decay over the frame, so the view travels the same
/// way whatever the frame rate. Returns null once the rotation is too slow to go on.
@visibleForTesting
({double longitude, double latitude, Offset velocity})? applyInertia({
  required double longitude,
  required double latitude,
  required Offset velocity,
  required double dt,
}) {
  if (velocity.distance < _inertiaStopSpeed) {
    return null;
  }
  final decay = math.exp(-dt / _inertiaTimeConstant);
  final travel = velocity * (_inertiaTimeConstant * (1 - decay));
  final unclamped = latitude + travel.dy;
  final clamped = unclamped.clamp(-90.0, 90.0);
  return (
    longitude: longitude + travel.dx,
    latitude: clamped,
    // At a pole, only the longitude keeps turning
    velocity: Offset(velocity.dx * decay, clamped == unclamped ? velocity.dy * decay : 0),
  );
}

// Field of view, in degrees, when opening the viewer and after zooming out with a double tap
const _defaultFov = 90.0;
const _doubleTapZoomedFov = 45.0;

/// The field of view a double tap animates to: zoomed in, or back to the default once zoomed in.
@visibleForTesting
double doubleTapFov(double fov) => fov > _doubleTapZoomedFov + 1 ? _doubleTapZoomedFov : _defaultFov;

// Zoomed in this far, the viewer loads a sharper texture than the preview
const _highResolutionFov = _doubleTapZoomedFov;

// Largest texture the viewer decodes: 8192 pixels is the most common maximum texture size of phone GPUs, and
// 8192 x 4096 pixels already take 128 MB
const _maxTextureSize = Size(8192, 4096);

/// Largest texture on a TV that Android calls a low RAM device (1 or 2 GB boxes): 32 MB
const lowRamTextureSize = Size(4096, 2048);

/// The texture of the 360° sphere on a device (see [SphereTexture.of]): its largest size, and whether a photo is
/// decoded at that size exactly ([exact]) or one pixel under it
@immutable
class SphereTexture {
  const SphereTexture(this.width, this.height, {required this.exact});

  /// A phone, a headset or a computer: 8192 x 4096 pixels, decoded one pixel under (see [textureDecodeSize])
  static final standard = SphereTexture(_maxTextureSize.width.toInt(), _maxTextureSize.height.toInt(), exact: false);

  /// A TV that Android calls a low RAM device: 4096 x 2048 pixels, decoded at that size exactly, in the same memory as
  /// one pixel under it
  static final lowRamTelevision = SphereTexture(
    lowRamTextureSize.width.toInt(),
    lowRamTextureSize.height.toInt(),
    exact: true,
  );

  /// The texture of [device]: [standard] on a device that is no TV, [lowRamTelevision] on a TV low on memory,
  /// whatever its GL takes. Another TV gets 8192 x 4096 where its GL takes it ([TvDeviceInfo.maxTextureSize]), else
  /// 4096 x 2048 (a GL that takes less, or that was not read). A TV decodes at that size exactly: one pixel under it
  /// resampled a photo of that size, half a pixel off in its middle, which made the default view softer than its
  /// texture.
  factory SphereTexture.of(TvDeviceInfo device) {
    if (!device.isTelevision) {
      return standard;
    }
    if (device.isLowRamDevice) {
      return lowRamTelevision;
    }
    final limit = device.maxTextureSize;
    final width = limit != null && limit >= _maxTextureSize.width
        ? _maxTextureSize.width.toInt()
        : math.min(lowRamTextureSize.width.toInt(), limit ?? lowRamTextureSize.width.toInt());
    return SphereTexture(width, width ~/ 2, exact: true);
  }

  final int width;
  final int height;
  final bool exact;

  /// The bounds a photo is fitted in, whole pixels: the texture itself where [exact], else one pixel under it
  int get maxDecodeWidth => exact ? width : width - 1;
  int get maxDecodeHeight => exact ? height : height - 1;

  @override
  bool operator ==(Object other) =>
      other is SphereTexture && other.width == width && other.height == height && other.exact == exact;

  @override
  int get hashCode => Object.hash(width, height, exact);

  @override
  String toString() => 'SphereTexture($width x $height${exact ? ', exact' : ''})';
}

/// Asset key of the shader that draws the sphere on the computers, as pubspec.yaml lists it
const panoramaSphereShaderAsset = 'shaders/panorama_sphere.frag';

/// Loads the shader of the sphere on the computers (see [_SpherePainter]); the tests may give another
final panoramaSphereProgramProvider = Provider<Future<ui.FragmentProgram> Function()>(
  (ref) =>
      () => ui.FragmentProgram.fromAsset(panoramaSphereShaderAsset),
);

/// The uniforms of shaders/panorama_sphere.frag, in its order, for a view of [size] looking at [longitude] and
/// [latitude] with the vertical field of view [fov] (degrees) on an image of [image] pixels, whose [textureRect] part
/// textures the [crop] part of the sphere. Four points of each pixel are read where the image is shrunk on screen, more
/// than 1.25 texels per pixel at the centre of the view.
@visibleForTesting
List<double> panoramaSphereUniforms({
  required Size size,
  required Size image,
  required Rect crop,
  required Rect textureRect,
  required double longitude,
  required double latitude,
  required double fov,
}) {
  final focalLength = size.height / 2 / math.tan(fov * math.pi / 360);
  final texelsPerPixel =
      math.max(
        image.width * textureRect.width / crop.width / (2 * math.pi),
        image.height * textureRect.height / crop.height / math.pi,
      ) /
      focalLength;
  return [
    size.width,
    size.height,
    longitude * math.pi / 180,
    latitude * math.pi / 180,
    focalLength,
    if (texelsPerPixel > 1.25) 1 else 0,
    crop.left,
    crop.top,
    crop.width,
    crop.height,
    textureRect.left,
    textureRect.top,
    textureRect.width,
    textureRect.height,
    0.5 / image.width,
    0.5 / image.height,
  ];
}

/// How much a zoom key or button of a remote control zooms in or out
const _remoteZoomFactor = 1.25;

/// How long the hint for the arrows of a remote stays on screen
const _lookHintDuration = Duration(seconds: 4);

/// Where a panorama viewer looks, for the tests of its keys
@visibleForTesting
abstract interface class PanoramaViewProbe {
  ({double longitude, double latitude, double fov}) get view;
}

/// The decode size to ask for, for an image of [aspectRatio] (width / height) to fit in the [texture] of the device,
/// 8192 x 4096 pixels by default.
///
/// The decoders (native on Android and iOS, and the Dart fallback) scale an image down to the smallest size that
/// covers the size asked for, never up. A side of 1 is always covered, so asking for a width and a height of 1 caps
/// the width, and the other way round. One pixel under the cap absorbs the rounding of the scaled sides. Where the
/// texture is [SphereTexture.exact], a photo whose capped side ([fullWidth], [fullHeight], when known) is no larger
/// than the texture asks for the whole texture, so that it decodes at its own size: one pixel under it would resample
/// the whole photo, half a pixel off in its middle.
///
/// The aspect ratio comes from the preview or the thumbnail, which may be off by a rounding: around 2:1, the width
/// is capped, so the long side stays under the GPU limit and the height at most goes 1% over 4096.
@visibleForTesting
Size textureDecodeSize(double aspectRatio, {SphereTexture? texture, int? fullWidth, int? fullHeight}) {
  final sphere = texture ?? SphereTexture.standard;
  int side(int cap, int? full) => sphere.exact && full != null && full <= cap ? cap : cap - 1;
  return aspectRatio >= sphere.width / sphere.height * 0.99
      ? Size(side(sphere.width, fullWidth).toDouble(), 1)
      : Size(1, side(sphere.height, fullHeight).toDouble());
}

/// URL of the sharp image of the photo [remoteId] on the server that the viewers load, not edited: panoramas cannot be
/// edited, and the calibration of a raw photo places the lenses in the frame as the camera wrote it.
///
/// For most photos, the full size image of the server: the original when browsers read its format, else its full size
/// conversion, or the preview when that conversion is off, as it is by default. A raw dual fisheye photo
/// ([isRawDualFisheye]) loads its original instead: .insp is no format browsers read, so a 72 MP photo would come as
/// its 2880 x 1440 preview, while the original is a plain JPEG followed by the trailer of the camera, which the
/// decoders stop before.
String sharpPanoramaUrl(String remoteId, {required bool isRawDualFisheye}) => isRawDualFisheye
    ? getOriginalUrlForRemoteId(remoteId, edited: false)
    : getThumbnailUrlForRemoteId(remoteId, type: AssetMediaSize.fullsize, edited: false);

// 360° badge on grid thumbnails, same as web:
// https://github.com/immich-app/immich/blob/main/web/src/lib/components/assets/thumbnail/Thumbnail.svelte
/// The 360° badge of a thumbnail: a 360° photo (isPanoramaProvider) everywhere; on the computers a 360° video too, by
/// the rule the viewer opens it in 360° with (isEquirectangularProvider: the server's exif, the file read by the 360°
/// scan of a library without a server, or the user's choice), since Windows, Linux and macOS play it on the sphere
/// (desktop parity lot F1). The phones keep the web's rule, a badge for photos only.
class PanoramaBadge extends ConsumerWidget {
  final BaseAsset asset;

  const PanoramaBadge({super.key, required this.asset});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shown =
        ref.watch(isPanoramaProvider(asset)) ||
        (CurrentPlatform.isDesktop && asset.isVideo && ref.watch(isEquirectangularProvider(asset)));
    if (!shown) {
      return const SizedBox.shrink();
    }
    return const Padding(
      padding: EdgeInsets.only(right: 10.0, top: 6.0),
      child: Icon(
        Icons.threesixty_rounded,
        color: Colors.white,
        size: 16,
        shadows: [Shadow(blurRadius: 5.0, color: Color.fromRGBO(0, 0, 0, 0.6), offset: Offset.zero)],
      ),
    );
  }
}

/// Image the panorama viewer shows for an asset, at most [size] on screen: the thumbnail, then the preview, then the
/// original when the provider gets there. Never edited: a sphere is not turned, cropped or mirrored, and an edit made
/// on the server while the photo was viewed flat (the one-key rotation, the editor) must not reach it. Tests replace
/// it.
final panoramaImageProvider = Provider<ImageProvider Function(BaseAsset asset, Size size)>(
  (_) =>
      (asset, size) => getFullImageProvider(asset, size: size, edited: false),
);

/// Client of the request for the GPano tags of a panorama: the app's shared client, with its native SSL setup. Tests
/// replace it.
final panoramaGPanoClientProvider = Provider<http.Client>((_) => NetworkRepository.client);

/// Reads the original of the photo [remoteId] on the server by ranges, for the head that holds our packet of a panorama
/// generated beyond the edges of a photo (the server copies only the GPano tags into the preview); null without a
/// server or its client. The app's shared client, with the headers of the session. Tests replace it.
final panoramaOriginalReaderProvider = Provider<ByteRangeReader? Function(String remoteId)>(
  (_) => (remoteId) {
    try {
      return httpRangeReader(
        NetworkRepository.client,
        Uri.parse(getOriginalUrlForRemoteId(remoteId, edited: false)),
        headers: ApiService.getRequestHeaders(),
      );
    } catch (error) {
      _log.fine('No server to read the head of the original $remoteId: $error');
      return null;
    }
  },
);

/// A photo the panorama viewer shows that is no asset: a file of a network share, for example. [image] is the photo,
/// [name] its file name (see [resolveSphereView]), [length] its size in bytes when known, and [read] reads its bytes
/// for its GPano tags (see [readGPanoTags]), null when they cannot be read.
typedef PanoramaSource = ({ImageProvider image, String name, int? length, ByteRangeReader? read});

/// Full-screen viewer for equirectangular (360°) photos: drag or flick to look around, pinch or double tap
/// to zoom, or turn on the gyroscope and move the phone. VR180 photos cover the front half of the sphere only; the
/// coverage control switches between that and the whole sphere.
///
/// A raw dual fisheye photo of an Insta360 camera (.insp, or a photo that ends with the trailer of the camera) is
/// stitched into an equirect image with the calibration of its file before the sphere shows it, each image the
/// provider yields in turn; a label tells where the calibration came from. It is one picture over the whole sphere:
/// no 3D or coverage control then.
@RoutePage()
class PanoramaViewerPage extends ConsumerStatefulWidget {
  /// The asset shown, null for a [source]
  final BaseAsset? asset;

  /// The photo shown when it is no asset, null for an [asset]. The coverage the user picks for it is not remembered.
  final PanoramaSource? source;

  const PanoramaViewerPage({super.key, required BaseAsset this.asset}) : source = null;

  const PanoramaViewerPage.source({super.key, required PanoramaSource this.source}) : asset = null;

  @override
  ConsumerState<PanoramaViewerPage> createState() => _PanoramaViewerPageState();
}

class _PanoramaViewerPageState extends ConsumerState<PanoramaViewerPage>
    with WidgetsBindingObserver, TickerProviderStateMixin
    implements PanoramaViewProbe {
  ImageStream? _imageStream;
  late final ImageStreamListener _imageListener = ImageStreamListener(_onImage, onError: _onImageError);
  ImageInfo? _imageInfo;
  Object? _imageError;
  bool _loadStarted = false;
  // Sharper texture for zoomed in views, requested once
  bool _highResolutionRequested = false;
  RemoteImageRequest? _highResolutionRequest;
  // Part of the full sphere the image covers, normalised to [0, 1], as its GPano tags say: null without them
  Rect? _gpanoCrop;
  // Painting waits for the GPano tags, so the first frame already shows the initial view
  bool _gpanoLoaded = false;
  // Layout of a 3D panorama picked with the 3D button, null until then: see _view
  StereoLayout? _chosenStereoLayout;
  // Coverage picked with the coverage button for a photo that is no asset, null until then. That of an asset is
  // remembered for it, see sphereCoverageOverrideProvider.
  SphereCoverage? _chosenSourceCoverage;
  // Size of the image decoded last: the image of a raw photo is let go once stitched
  Size? _frameSize;
  // Our packet of a panorama a computer generated beyond the edges of a photo, or of the 3D version of a 360° photo,
  // read with the GPano tags (see _loadGPano): null for any other photo
  GeneratedPanoramaInfo? _generated;
  // The outline of its photo, when it was generated and its packet places the photo
  List<List<SpherePoint>>? _photoOutline;
  // The bytes the GPano read took from the start of the file of a photo on the device or of a source, where our
  // packet is: no read more for it
  Uint8List? _fileHead;

  // Whether the photo is a raw dual fisheye one, whose images are stitched before the sphere shows them, with its
  // calibration (see _startRaw). Null until known: a photo that is no asset is found raw by reading its file, and
  // painting waits for that.
  bool? _isRaw;
  Future<DualFisheyeCalibration>? _calibration;
  // Where the calibration came from, for the label, once known
  DualFisheyeSource? _calibrationSource;
  // The equirect image stitched last, and the stitches started and shown, counted, so that a slower stitch of an
  // earlier image never replaces a later one
  ui.Image? _stitched;
  int _stitchesStarted = 0;
  int _stitchShown = 0;

  // View direction and vertical field of view, in degrees
  double _longitude = 0;
  double _latitude = 0;
  double _fov = _defaultFov;
  double _fovAtScaleStart = _defaultFov;

  // Rotation that goes on after a drag, in degrees per second of longitude (x) and latitude (y)
  late final Ticker _inertia = createTicker(_onInertiaTick);
  Offset _inertiaVelocity = Offset.zero;
  Duration _lastInertiaTick = Duration.zero;
  // Fingers on the screen, and whether they pinched since the first one touched it: no inertia after a pinch
  int _pointers = 0;
  bool _pinched = false;
  // A pinch of a computer's touchpad: it zooms, and the pan Windows sends with it does not turn the view
  final _trackpadPinch = TrackpadPinchLatch();

  // Double tap zoom
  late final AnimationController _zoom = AnimationController(vsync: this, duration: const Duration(milliseconds: 250))
    ..addListener(() {
      setState(() => _fov = _zoomAnimation.value);
      _loadHighResolutionIfZoomedIn();
    });
  Animation<double> _zoomAnimation = const AlwaysStoppedAnimation(_defaultFov);
  // Where the zoom going on ends
  double? _zoomTarget;

  // The arrows of a remote control (or a keyboard, a game pad) turn the view while they are held, with when each went
  // down, in the time of _keyTurn: see _onKeyTurnTick
  late final Ticker _keyTurn = createTicker(_onKeyTurnTick);
  final Map<LogicalKeyboardKey, Duration> _heldArrows = {};
  Duration _keyTurnNow = Duration.zero;

  // The sphere takes the keys; the app bar is not inside it, so the arrows move between its buttons once one has the
  // focus. Zoom in is where OK goes in the remote control layout.
  final _sphereFocus = FocusNode(debugLabel: 'Panorama sphere');
  final _appBarFocus = FocusNode(debugLabel: 'Panorama app bar', canRequestFocus: false, skipTraversal: true);
  final _actionsFocus = FocusNode(debugLabel: 'Panorama actions', canRequestFocus: false, skipTraversal: true);
  final _zoomInFocus = FocusNode(debugLabel: 'Panorama zoom in');

  // "Arrows to look around..." in the remote control layout, for a few seconds once the sphere shows
  bool _lookHintStarted = false;
  bool _lookHintVisible = false;
  Timer? _lookHintTimer;

  @override
  ({double longitude, double latitude, double fov}) get view => (longitude: _longitude, latitude: _latitude, fov: _fov);

  // Gyroscope mode: the view follows the phone, drags still add on top. It opens as the user left it in a 360° viewer
  // of the phone, photo or video (see panoramaGyroscopeChoiceProvider), once the button is offered
  bool _gyroEnabled = false;
  bool _storedGyroApplied = false;
  StreamSubscription<GyroscopeEvent>? _gyroSubscription;
  StreamSubscription<AccelerometerEvent>? _accelerometerSubscription;
  DateTime? _lastGyroTimestamp;
  Orientation _orientation = Orientation.portrait;
  // MediaQuery only tells landscape: gravity tells on which side the top of the phone is
  DeviceOrientation _landscapeSide = DeviceOrientation.landscapeLeft;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    RateAppSignals.viewingOpened(RateAppViewing.panorama);
    // Back on a TV depends on where the focus is
    _appBarFocus.addListener(_onAppBarFocus);
    if (CurrentPlatform.isDesktop) {
      unawaited(_loadSphereProgram());
    }
  }

  // The shader of the sphere on a computer, once loaded: the mesh draws it meanwhile, and if it cannot be loaded
  ui.FragmentProgram? _sphereProgram;

  Future<void> _loadSphereProgram() async {
    try {
      final program = await ref.read(panoramaSphereProgramProvider)();
      if (mounted) {
        setState(() => _sphereProgram = program);
      }
    } catch (error, stackTrace) {
      _log.warning('The shader of the sphere did not load, the mesh draws it', error, stackTrace);
    }
  }

  void _onAppBarFocus() {
    if (mounted) {
      setState(() {});
    }
  }

  /// Down from a button of the app bar goes back to the sphere, like Back
  KeyEventResult _onAppBarKey(FocusNode node, KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.ignored;
    }
    if (isRemotePress(event)) {
      _sphereFocus.requestFocus();
    }
    return KeyEventResult.handled;
  }

  /// A TV that Android calls a low RAM device: no texture above 4096 x 2048 pixels, no sharper image on zoom
  bool get _lowRam {
    final device = ref.read(tvDeviceProvider);
    return device.isTelevision && device.isLowRamDevice;
  }

  /// The texture of the sphere on this device (see [SphereTexture.of])
  SphereTexture get _sphereTexture => SphereTexture.of(ref.read(tvDeviceProvider));

  /// A TV that is not low on memory: the sharp image of a photo of the server at once, without zooming in. The
  /// preview is no sharper than a third of its texture on the screen of a TV, which shows the whole default view.
  bool get _sharpAtOnce {
    final device = ref.read(tvDeviceProvider);
    return device.isTelevision && !device.isLowRamDevice;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _orientation = MediaQuery.orientationOf(context);
    if (!_loadStarted) {
      _loadStarted = true;
      final asset = widget.asset;
      final image = asset != null
          ? ref.read(panoramaImageProvider)(asset, MediaQuery.sizeOf(context))
          : widget.source!.image;
      _imageStream = image.resolve(ImageConfiguration.empty)..addListener(_imageListener);
      _startRaw();
      // A raw photo has no GPano tags: a stitch looks ahead at the horizon
      if (_isRaw ?? false) {
        _gpanoLoaded = true;
      } else {
        _loadGPano().whenComplete(() {
          if (mounted) {
            setState(() => _gpanoLoaded = true);
          }
        }).ignore();
      }
    }
  }

  // Whether the photo is raw dual fisheye: an asset as its name or the scan of the device says (see
  // rawMediaKindProvider), a photo that is no asset as its name or the end of its file says (see hasInsta360Trailer),
  // unless that trailer says the camera stitched it (see isInsta360StitchedPhoto)
  void _startRaw() {
    final asset = widget.asset;
    final calibrations = ref.read(dualFisheyeCalibrationServiceProvider);
    if (asset != null) {
      final isRaw = asset.isImage && ref.read(rawMediaKindProvider(asset)) == RawMediaKind.insta360Photo;
      _setRaw(isRaw ? calibrations.forAsset(asset) : null);
      return;
    }
    final source = widget.source!;
    // Read anew at each opening: the name and the size do not tell two files of two shares apart
    Future<DualFisheyeCalibration> calibration() => calibrations.forReader(
      'source:${source.name}:${source.length}:${identityHashCode(source.image)}',
      read: source.read,
      fileSize: source.length,
      isPhoto: true,
    );
    final read = source.read;
    final length = source.length;
    if (isRawPhotoName(source.name) || read == null || length == null) {
      _setRaw(isRawPhotoName(source.name) ? calibration() : null);
      return;
    }
    unawaited(_readSourceTrailer(read, length, calibration));
  }

  Future<void> _readSourceTrailer(
    ByteRangeReader read,
    int length,
    Future<DualFisheyeCalibration> Function() calibration,
  ) async {
    var isRaw = false;
    try {
      isRaw = await hasInsta360Trailer(read, length).timeout(const Duration(seconds: 5));
      // Found raw by its trailer only: the camera may have stitched it, the trailer staying. A read that fails leaves
      // it raw, as before the category was read.
      if (isRaw && await isInsta360StitchedPhoto(read, length).timeout(const Duration(seconds: 5))) {
        _log.info('$_name was stitched by the camera: shown as an equirect photo');
        isRaw = false;
      }
    } catch (error) {
      _log.info('Could not read the end of $_name: $error');
    }
    if (mounted) {
      setState(() => _setRaw(isRaw ? calibration() : null));
    }
  }

  void _setRaw(Future<DualFisheyeCalibration>? calibration) {
    _isRaw = calibration != null;
    _calibration = calibration;
    if (calibration != null) {
      unawaited(_stitchFrame());
    }
  }

  // Stitches the image decoded last into the equirect image the sphere shows, once the calibration is known. A
  // stitch that fails before any was shown shows the error.
  Future<void> _stitchFrame() async {
    final calibration = _calibration;
    final frame = _imageInfo?.image;
    if (calibration == null || frame == null) {
      return;
    }
    final stitch = ++_stitchesStarted;
    final source = frame.clone();
    try {
      final resolved = await calibration;
      if (!mounted) {
        return;
      }
      if (_calibrationSource != resolved.source) {
        setState(() => _calibrationSource = resolved.source);
      }
      final stitched = await stitchDualFisheye(source, resolved);
      if (!mounted || stitch <= _stitchShown) {
        stitched.dispose();
        return;
      }
      setState(() {
        _stitched?.dispose();
        _stitched = stitched;
        _stitchShown = stitch;
        // Not needed once stitched, unless a later image is on its way: a 8192 pixel wide image takes 128 MB
        if (stitch == _stitchesStarted) {
          _imageInfo?.dispose();
          _imageInfo = null;
        }
      });
    } catch (error, stackTrace) {
      _log.warning('Could not stitch $_name', error, stackTrace);
      if (mounted && _stitched == null && stitch == _stitchesStarted) {
        setState(() => _imageError = error);
      }
    } finally {
      source.dispose();
    }
  }

  /// The file name of the photo
  String get _name => widget.asset?.name ?? widget.source!.name;

  // Partial spheres and initial views: the server copies the GPano tags into the preview's XMP (same source as web);
  // a photo only on the device has them in its file, and so does a photo that is no asset. The unedited preview, as
  // the sphere shows (see panoramaImageProvider).
  //
  // Our packet of a panorama generated beyond the edges of a photo comes from the head the GPano read went through
  // for a file, and from the head of the original for a photo on the server, read meanwhile (the preview has only the
  // GPano tags). Such a panorama writes no initial view: it opens on the photo itself.
  Future<void> _loadGPano() async {
    final source = widget.source;
    final remoteId = widget.asset?.remoteId;
    final localId = widget.asset?.localId;
    final serverPacket = source == null && remoteId != null ? _readServerPacket(remoteId) : null;
    final gpano = source != null
        ? await _readSourceGPano(source)
        : remoteId != null
        ? await fetchGPano(
            ref.read(panoramaGPanoClientProvider),
            Uri.parse(getThumbnailUrlForRemoteId(remoteId, type: AssetMediaSize.preview, edited: false)),
          )
        : localId != null
        ? await _readLocalGPano(localId)
        : null;
    final head = _fileHead;
    _fileHead = null;
    final generated = serverPacket != null
        ? await serverPacket
        : head == null
        ? null
        : generatedPanoramaOfHead(head);
    if ((gpano == null && generated == null) || !mounted) {
      return;
    }
    setState(() {
      final crop = gpano?.crop;
      if (crop != null) {
        _gpanoCrop = crop;
        // Without an initial view, start looking at the center of the captured area
        _longitude = 360 * (crop.left + crop.width / 2 - 0.5);
        _latitude = 90 - 180 * (crop.top + crop.height / 2);
      }
      final initialView = gpano?.initialView;
      if (initialView != null) {
        final direction = initialViewDirection(initialView);
        _longitude = direction.longitude;
        _latitude = direction.latitude;
      }
      _generated = generated;
      final region = generated?.region;
      _photoOutline = region != null && generated!.isGenerated ? photoRegionOutline(region) : null;
      if (region != null && initialView == null) {
        _log.info('$_name was generated beyond the edges of a photo: opening on the photo ($region)');
        _longitude = region.yaw;
        _latitude = region.pitch.clamp(-90.0, 90.0);
      }
    });
  }

  // Our packet at the head of the original of [remoteId] on the server; null when there is none or it cannot be read
  // within a few seconds, the photo then shown as any other
  Future<GeneratedPanoramaInfo?> _readServerPacket(String remoteId) async {
    final read = ref.read(panoramaOriginalReaderProvider)(remoteId);
    if (read == null) {
      return null;
    }
    try {
      return generatedPanoramaOfHead(await read(0, generatedPanoramaHeadLength).timeout(const Duration(seconds: 5)));
    } catch (error) {
      _log.info('Could not read the head of the original of $_name: $error');
      return null;
    }
  }

  // [read], keeping what it reads from the start of the file in _fileHead
  ByteRangeReader _keepingHead(ByteRangeReader read) => (offset, length) async {
    final bytes = await read(offset, length);
    if (offset == 0) {
      _fileHead = bytes;
    }
    return bytes;
  };

  // The GPano tags of the file on the device, from the same windows as on the server. Painting waits for them, so a
  // file that does not come within a few seconds (one still in the cloud, on iOS) keeps the full sphere.
  Future<GPano?> _readLocalGPano(String localId) async {
    final storage = ref.read(storageRepositoryProvider);
    try {
      final file = await storage.getFileForAsset(localId).timeout(const Duration(seconds: 5));
      final tags = file == null ? null : await _readFileGPano(file).timeout(const Duration(seconds: 5));
      if (tags == null || (tags.crop == null && tags.initialView == null)) {
        return null;
      }
      return (crop: tags.crop, initialView: tags.initialView);
    } catch (error) {
      _log.info('Could not read the GPano tags of $_name: $error');
      return null; // keep the full sphere
    }
  }

  // The GPano tags of a file on the device, as readGPanoFile reads them, its head kept for our packet
  Future<GPanoTags?> _readFileGPano(File file) async {
    final handle = await file.open();
    try {
      return await readGPanoTags(
        _keepingHead((offset, length) async {
          await handle.setPosition(offset);
          return handle.read(length);
        }),
        await handle.length(),
      );
    } finally {
      await handle.close();
    }
  }

  // The GPano tags of a photo that is no asset, from the same windows of its file. Painting waits for them, so a file
  // that cannot be read within a few seconds keeps the full sphere.
  Future<GPano?> _readSourceGPano(PanoramaSource source) async {
    final read = source.read;
    if (read == null) {
      return null;
    }
    try {
      final tags = await readGPanoTags(_keepingHead(read), source.length ?? 0).timeout(const Duration(seconds: 5));
      if (tags == null || (tags.crop == null && tags.initialView == null)) {
        return null;
      }
      return (crop: tags.crop, initialView: tags.initialView);
    } catch (error) {
      _log.info('Could not read the GPano tags of $_name: $error');
      return null; // keep the full sphere
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    RateAppSignals.viewingClosed(RateAppViewing.panorama);
    _inertia.dispose();
    _keyTurn.dispose();
    _lookHintTimer?.cancel();
    _appBarFocus.removeListener(_onAppBarFocus);
    _sphereFocus.dispose();
    _appBarFocus.dispose();
    _actionsFocus.dispose();
    _zoomInFocus.dispose();
    _zoom.dispose();
    _stopSensors();
    if (_gyroEnabled) {
      unawaited(WakelockPlus.disable());
    }
    _highResolutionRequest?.cancel();
    _imageStream?.removeListener(_imageListener);
    _imageInfo?.dispose();
    _stitched?.dispose();
    super.dispose();
  }

  /// How the eyes of a 3D panorama are laid out, and how much of the sphere it covers (see [resolveSphereView]). A
  /// phone shows the left eye only. The layout the user picked, and the coverage the user picked for the asset
  /// ([chosenCoverage]), else guesses from the unedited frame of the asset ([frame], see [uneditedFrameOf]), or from
  /// the image while that is unknown, its name and its GPano crop. Never from the size the server gave the asset after
  /// an edit: a turn swaps it, which would read a VR180 photo as top and bottom. Partial panoramas are mono. A raw
  /// photo once stitched is one picture over the whole sphere.
  SphereView _view(SphereCoverage? chosenCoverage, AssetFrame? frame) {
    if (_isRaw ?? false) {
      return raw360SphereView;
    }
    final image = _imageInfo?.image;
    // The image is the unedited one too (see panoramaImageProvider)
    final (width, height) = frame != null && isKnownFrame(frame)
        ? (frame.width, frame.height)
        : (image?.width, image?.height);
    return resolveSphereView(
      fileName: _name,
      width: width,
      height: height,
      gpanoCrop: _gpanoCrop,
      chosenLayout: _chosenStereoLayout,
      chosenCoverage: chosenCoverage,
    );
  }

  // The guess can be wrong both ways: a square panorama that is not 3D, or a 3D one of another size
  void _showNextStereoLayout(StereoLayout current) {
    final layout = current.next;
    setState(() => _chosenStereoLayout = layout);
    _showChoice(layout.label(context.t));
  }

  // The guess can be wrong both ways too: a VR180 file that nothing marks, or a 360° one whose name looks like VR180.
  // The choice is remembered for the asset; for a photo that is no asset, only while the viewer is open.
  void _showNextCoverage(SphereView view) {
    final coverage = view.coverage.next;
    // Back to the front, from behind the half sphere
    if (coverage == SphereCoverage.half && ((_longitude + 180) % 360 - 180).abs() > 90) {
      setState(() => _longitude = 0);
    }
    final asset = widget.asset;
    if (asset == null) {
      setState(() => _chosenSourceCoverage = coverage);
    } else {
      unawaited(
        ref
            .read(sphereCoverageOverridesProvider.notifier)
            .remember(asset, coverage, opened: view.coverage, guess: view.coverageGuess),
      );
    }
    _showChoice(coverage.label(context.t));
  }

  void _showChoice(String label) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(label), duration: const Duration(seconds: 2)));
  }

  // Called for every image the provider yields (thumbnail, preview, original), and for the sharp one loaded once
  // zoomed in, or at once on a TV that is not low on memory
  void _onImage(ImageInfo imageInfo, bool _) {
    _imageInfo?.dispose();
    setState(() {
      _imageInfo = imageInfo;
      _frameSize = Size(imageInfo.image.width.toDouble(), imageInfo.image.height.toDouble());
      _imageError = null;
    });
    if (_isRaw ?? false) {
      unawaited(_stitchFrame());
    }
    // On a TV, for the logs of a soft sphere: the picture of the texture and what the device allows
    if (ref.read(tvDeviceProvider).isTelevision) {
      _log.info('Sphere picture ${imageInfo.image.width} x ${imageInfo.image.height}, $_sphereTexture');
    }
    if (_sharpAtOnce) {
      _loadHighResolutionIfZoomedIn();
    }
  }

  void _onImageError(Object error, StackTrace? _) {
    if (_imageInfo == null && _stitched == null && mounted) {
      setState(() => _imageError = error);
    }
  }

  // The preview is blurry once zoomed in: load the sharp image of the server (see sharpPanoramaUrl), the original of a
  // raw photo, which is then stitched like the preview. Straight from the server, with the headers of the session,
  // outside the image cache, where a texture this large would push out the thumbnails of the timeline. On a TV that is
  // not low on memory at once, at the size of its texture (see SphereTexture.of).
  void _loadHighResolutionIfZoomedIn() {
    final remoteId = widget.asset?.remoteId;
    final frame = _frameSize;
    final wanted = _fov <= _highResolutionFov || _sharpAtOnce;
    if (_highResolutionRequested || !wanted || remoteId == null || frame == null || _lowRam) {
      return;
    }
    _highResolutionRequested = true;
    final asset = widget.asset;
    final request = _highResolutionRequest = RemoteImageRequest(
      uri: sharpPanoramaUrl(remoteId, isRawDualFisheye: _isRaw ?? false),
      decodeSize: textureDecodeSize(
        frame.width / frame.height,
        texture: _sphereTexture,
        fullWidth: asset?.width,
        fullHeight: asset?.height,
      ),
    );
    unawaited(_loadHighResolution(request));
  }

  Future<void> _loadHighResolution(RemoteImageRequest request) async {
    final ImageInfo? imageInfo;
    try {
      imageInfo = await request.load(PaintingBinding.instance.instantiateImageCodecWithSize);
    } catch (_) {
      return; // keep the preview
    } finally {
      _highResolutionRequest = null;
    }
    if (imageInfo == null) {
      return;
    }
    if (!mounted) {
      imageInfo.dispose();
      return;
    }
    // The server may send the preview again, and the provider may have loaded the original meanwhile
    final current = _frameSize;
    if (current != null && imageInfo.image.width <= current.width) {
      imageInfo.dispose();
      return;
    }
    // Whatever the provider still had to load would only replace it
    _imageStream?.removeListener(_imageListener);
    _imageStream = null;
    _onImage(imageInfo, false);
  }

  // Sensors stay off while the app is in the background
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_gyroEnabled) {
      return;
    }
    if (state == AppLifecycleState.paused) {
      _stopSensors();
    } else if (state == AppLifecycleState.resumed && _gyroSubscription == null) {
      _startSensors();
    }
  }

  /// Turns the gyroscope mode on or off; [remember] stores it as the choice of the 360° viewers (the button), which the
  /// 360° video player opens with too
  void _setGyroEnabled(bool enabled, {bool remember = false}) {
    if (remember) {
      unawaited(
        ref.read(panoramaGyroscopeChoiceProvider).remember(enabled).catchError((Object error) {
          _log.warning('Could not store the gyroscope choice: $error');
        }),
      );
    }
    if (enabled == _gyroEnabled) {
      return;
    }
    setState(() => _gyroEnabled = enabled);
    if (enabled) {
      _inertia.stop();
      _startSensors();
      // Nobody touches the screen while looking around with the phone
      unawaited(WakelockPlus.enable());
    } else {
      _stopSensors();
      unawaited(WakelockPlus.disable());
    }
  }

  void _startSensors() {
    _lastGyroTimestamp = null;
    _gyroSubscription = gyroscopeEventStream(
      samplingPeriod: SensorInterval.gameInterval,
    ).listen(_onGyroscope, onError: (Object _) => _onGyroscopeError(), cancelOnError: true);
    // Without it, landscape keeps the default side
    _accelerometerSubscription = accelerometerEventStream().listen(
      _onAccelerometer,
      onError: (Object _) {},
      cancelOnError: true,
    );
  }

  void _stopSensors() {
    unawaited(_gyroSubscription?.cancel());
    _gyroSubscription = null;
    unawaited(_accelerometerSubscription?.cancel());
    _accelerometerSubscription = null;
  }

  void _onGyroscope(GyroscopeEvent event) {
    final previous = _lastGyroTimestamp;
    _lastGyroTimestamp = event.timestamp;
    final elapsed = previous == null ? 0.0 : event.timestamp.difference(previous).inMicroseconds / 1e6;
    // First event or unusable timestamps: assume the requested sampling rate
    final dt = elapsed > 0 && elapsed <= 0.2 ? elapsed : 1 / 50;
    final view = applyGyroRotation(
      longitude: _longitude,
      latitude: _latitude,
      rateX: event.x,
      rateY: event.y,
      rateZ: event.z,
      dt: dt,
      orientation: _orientation == Orientation.portrait ? DeviceOrientation.portraitUp : _landscapeSide,
    );
    if (view.longitude != _longitude || view.latitude != _latitude) {
      setState(() {
        _longitude = view.longitude;
        _latitude = view.latitude;
      });
    }
  }

  // At rest the accelerometer points up. Mostly along x, the phone is on its side, with its top on the left when
  // x points up. Held nearly flat, the screen keeps its rotation, and so does this.
  void _onAccelerometer(AccelerometerEvent event) {
    if (event.x.abs() > event.y.abs() && event.x.abs() > 4) {
      _landscapeSide = event.x > 0 ? DeviceOrientation.landscapeLeft : DeviceOrientation.landscapeRight;
    }
  }

  void _onGyroscopeError() {
    if (!mounted) {
      return;
    }
    _setGyroEnabled(false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.t.panorama_no_gyroscope)));
  }

  // Any touch stops the view where it is
  void _onPointerDown(PointerDownEvent _) {
    if (_pointers++ == 0) {
      _pinched = false;
    }
    _trackpadPinch.reset();
    _inertia.stop();
    _zoom.stop();
  }

  void _onPointerUp(PointerEvent _) => _pointers = math.max(0, _pointers - 1);

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount > 1) {
      _pinched = true;
    }
    setState(() {
      _fov = (_fovAtScaleStart / details.scale).clamp(15.0, 115.0);
      if (_trackpadPinch.pinching) {
        return;
      }
      // Rotate by the angle the dragged distance covers on screen, so the image follows the finger
      final degreesPerPixel = _fov / context.size!.height;
      _longitude -= details.focalPointDelta.dx * degreesPerPixel;
      _latitude = (_latitude + details.focalPointDelta.dy * degreesPerPixel).clamp(-90.0, 90.0);
    });
    _loadHighResolutionIfZoomedIn();
  }

  // A drag released while the finger still moves keeps turning the view, like a flick. The gyroscope already
  // moves it, and after lifting one finger of a pinch the other one is still on the screen.
  void _onScaleEnd(ScaleEndDetails details) {
    // Nor on a computer that asks for fewer animations (desktop_shortcuts.dart)
    if (details.pointerCount > 0 || _pinched || _gyroEnabled || desktopReducedMotion(context)) {
      return;
    }
    final degreesPerPixel = _fov / context.size!.height;
    final velocity = details.velocity.pixelsPerSecond;
    // Same signs as the drag in _onScaleUpdate
    _inertiaVelocity = Offset(-velocity.dx * degreesPerPixel, velocity.dy * degreesPerPixel);
    _lastInertiaTick = Duration.zero;
    _inertia.stop();
    unawaited(_inertia.start());
  }

  void _onInertiaTick(Duration elapsed) {
    final dt = (elapsed - _lastInertiaTick).inMicroseconds / 1e6;
    _lastInertiaTick = elapsed;
    // The first tick comes at 0: nothing to integrate yet
    if (dt <= 0) {
      return;
    }
    final view = applyInertia(longitude: _longitude, latitude: _latitude, velocity: _inertiaVelocity, dt: dt);
    if (view == null) {
      _inertia.stop();
      return;
    }
    _inertiaVelocity = view.velocity;
    setState(() {
      _longitude = view.longitude;
      _latitude = view.latitude;
    });
  }

  void _onDoubleTap() => _zoomTo(doubleTapFov(_fov));

  void _onPointerSignal(PointerSignalEvent event) {
    // A pinch sent as a scale (a browser's, an embedder's)
    if (event is PointerScaleEvent && event.scale > 0) {
      GestureBinding.instance.pointerSignalResolver.register(event, (_) => _zoomBy(1 / event.scale));
      return;
    }
    final factor = wheelZoomFactor(event);
    if (factor != null) {
      // Claimed, so that a scrollable around the viewer does not scroll with the same notch
      GestureBinding.instance.pointerSignalResolver.register(event, (_) => _zoomBy(factor));
    }
  }

  void _zoomTo(double fov) {
    _zoomTarget = fov;
    _zoomAnimation = Tween(begin: _fov, end: fov).chain(CurveTween(curve: Curves.easeOutCubic)).animate(_zoom);
    unawaited(_zoom.forward(from: 0));
  }

  /// A zoom key or button: [factor] below 1 zooms in. From where the view is going, so that keys pressed quickly add up.
  void _zoomBy(double factor) {
    final from = _zoom.isAnimating ? _zoomTarget ?? _fov : _fov;
    _zoom.stop();
    _zoomTo((from * factor).clamp(15.0, 115.0));
  }

  /// The keys of a remote control, a keyboard or a game pad while the sphere has the focus: the arrows turn the view
  /// as long as they are held (their repeats are not needed), zoom keys zoom, OK goes to the app bar
  KeyEventResult _onSphereKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (_arrowDirections.containsKey(key)) {
      if (event is KeyDownEvent) {
        _startKeyTurn(key);
      } else if (event is KeyUpEvent) {
        _stopKeyTurn(key);
      }
      return KeyEventResult.handled;
    }
    // By key, and on a computer by the character typed, + and - of any keyboard layout (remote_keys.dart)
    final zoomIn = isRemoteZoomIn(event);
    if (zoomIn || isRemoteZoomOut(event)) {
      if (isRemotePress(event)) {
        _zoomBy(zoomIn ? 1 / _remoteZoomFactor : _remoteZoomFactor);
      }
      return KeyEventResult.handled;
    }
    if (remoteOkKeys.contains(key)) {
      if (isRemotePress(event)) {
        _focusAppBar();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Zoom in in the remote control layout, never Close: a second OK must not leave the viewer by surprise. Else the
  /// first action, if any.
  void _focusAppBar() {
    final target = _zoomInFocus.context != null ? _zoomInFocus : _actionsFocus.traversalDescendants.firstOrNull;
    target?.requestFocus();
  }

  static final _arrowDirections = {
    LogicalKeyboardKey.arrowLeft: const Offset(-1, 0),
    LogicalKeyboardKey.arrowRight: const Offset(1, 0),
    LogicalKeyboardKey.arrowUp: const Offset(0, 1),
    LogicalKeyboardKey.arrowDown: const Offset(0, -1),
  };

  void _startKeyTurn(LogicalKeyboardKey key) {
    // A key, like a touch, stops the view where it is
    _inertia.stop();
    if (_heldArrows.containsKey(key)) {
      return;
    }
    if (!_keyTurn.isActive) {
      _keyTurnNow = Duration.zero;
      unawaited(_keyTurn.start());
    }
    _heldArrows[key] = _keyTurnNow;
  }

  void _stopKeyTurn(LogicalKeyboardKey key) {
    if (!_heldArrows.containsKey(key)) {
      return;
    }
    // The speed the arrows had: once the last one is up, the view eases to a stop like after a flick (a short press
    // nudges it by a few degrees that way)
    final velocity = _keyTurnVelocity(_keyTurnNow);
    _heldArrows.remove(key);
    if (_heldArrows.isNotEmpty) {
      return;
    }
    _keyTurn.stop();
    if (desktopReducedMotion(context)) {
      return;
    }
    _inertiaVelocity = velocity;
    _lastInertiaTick = Duration.zero;
    _inertia.stop();
    unawaited(_inertia.start());
  }

  /// Degrees per second of longitude (x, right is positive) and latitude (y, up is positive) the held arrows turn at
  /// [now]: faster the longer each is held, slower when zoomed in (see remoteTurnSpeed)
  Offset _keyTurnVelocity(Duration now) {
    var velocity = Offset.zero;
    for (final MapEntry(key: key, value: since) in _heldArrows.entries) {
      final speed = remoteTurnSpeed((now - since).inMicroseconds / 1e6, _fov);
      final direction = _arrowDirections[key]!;
      velocity += Offset(direction.dx * speed, direction.dy * speed * remotePitchFactor);
    }
    return velocity;
  }

  void _onKeyTurnTick(Duration elapsed) {
    final dt = (elapsed - _keyTurnNow).inMicroseconds / 1e6;
    _keyTurnNow = elapsed;
    if (dt <= 0) {
      return;
    }
    final velocity = _keyTurnVelocity(elapsed);
    setState(() {
      _longitude += velocity.dx * dt;
      _latitude = (_latitude + velocity.dy * dt).clamp(-90.0, 90.0);
    });
  }

  /// Shows the hint for the arrows once, in the remote control layout, when the sphere first shows
  void _startLookHint() {
    if (_lookHintStarted) {
      return;
    }
    _lookHintStarted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      setState(() => _lookHintVisible = true);
      _lookHintTimer = Timer(_lookHintDuration, () {
        if (mounted) {
          setState(() => _lookHintVisible = false);
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final isRaw = _isRaw ?? false;
    final image = isRaw ? _stitched : _imageInfo?.image;
    final showsSphere = image != null && _gpanoLoaded && _isRaw != null;
    final calibrationSource = _calibrationSource;
    // On a Meta Quest the panel is fixed in space: following the head makes no sense there
    final isHorizonOs = ref.watch(isHorizonOsProvider).valueOrNull ?? false;
    final asset = widget.asset;
    // The exif holds the size of the file, which an asset edited on the server no longer has
    final frame = asset == null
        ? null
        : uneditedFrameOf(asset, hasEditedFrame(asset) ? ref.watch(assetExifProvider(asset)).valueOrNull : null);
    final view = _view(asset != null ? ref.watch(sphereCoverageOverrideProvider(asset)) : _chosenSourceCoverage, frame);
    final stereoLayout = view.layout;
    final gpanoCrop = isRaw ? null : _gpanoCrop;
    // A partial panorama covers what its GPano crop says, whatever the coverage
    final hasGPanoCrop = gpanoCrop != null && isPartialSphere(gpanoCrop);
    // The remote control layout: zoom buttons, no gyroscope (a TV has none), a hint for the arrows
    final tvMode = ref.watch(tvModeProvider);
    // No gyroscope on a computer either
    final hasGyroscope = ref.watch(deviceFeaturesProvider.select((features) => features.gyroscope));
    if (tvMode && showsSphere) {
      _startLookHint();
    }
    final gyroscopeOffered = showsSphere && !isHorizonOs && !tvMode && hasGyroscope;
    // Once the kind of device is known: a Meta Quest never turns the view with the headset here
    if (gyroscopeOffered && !_storedGyroApplied && ref.read(isHorizonOsProvider).hasValue) {
      // Once: the choice the user made last in a 360° viewer, photo or video
      _storedGyroApplied = true;
      if (ref.read(panoramaGyroscopeChoiceProvider).enabled) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _setGyroEnabled(true);
          }
        });
      }
    }
    // A panorama of ours: its badge stays, its sentence and the outline of its photo come and go once the sphere shows
    final generated = isRaw ? null : _generated;
    final generatedNotice = generated == null
        ? null
        : generated.isGenerated
        ? context.t.ai_immersive_panorama_honesty
        : context.t.ai_immersive_relief_estimated;
    final photoOutline = isRaw ? null : _photoOutline;
    // The sphere covers the screen, under the app bar too: from a button, Left would land on it rather than on Close.
    // Out of the directional moves while the app bar has the focus (set here, not while the focus changes); Down and
    // Back go back to it.
    _sphereFocus.skipTraversal = _appBarFocus.hasFocus;

    final appBar = AppBar(
      backgroundColor: Colors.transparent,
      foregroundColor: Colors.white,
      // Closes the viewer itself: through Navigator.maybePop, the PopScope below would take it for the Back key of
      // a remote on the app bar, and only give the focus back to the sphere
      leading: CloseButton(onPressed: tvMode ? () => Navigator.of(context).pop() : null),
      actions: [
        Focus(
          focusNode: _actionsFocus,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showsSphere && generated != null && generatedNotice != null)
                _GeneratedBadge(
                  text: generated.isGenerated ? context.t.ai_immersive_badge_360 : context.t.ai_immersive_badge,
                  honesty: generatedNotice,
                ),
              if (showsSphere && tvMode) ...[
                IconButton(
                  key: const Key('panorama_zoom_out'),
                  icon: const Icon(Icons.zoom_out_rounded),
                  tooltip: context.t.tv_zoom_out,
                  onPressed: () => _zoomBy(_remoteZoomFactor),
                ),
                IconButton(
                  key: const Key('panorama_zoom_in'),
                  focusNode: _zoomInFocus,
                  icon: const Icon(Icons.zoom_in_rounded),
                  tooltip: context.t.tv_zoom_in,
                  onPressed: () => _zoomBy(1 / _remoteZoomFactor),
                ),
              ],
              if (showsSphere && !hasGPanoCrop && !isRaw)
                IconButton(
                  isSelected: view.coverage == SphereCoverage.half,
                  icon: Text(
                    view.coverage.shortLabel,
                    style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  tooltip: context.t.panorama_coverage,
                  onPressed: () => _showNextCoverage(view),
                ),
              if (showsSphere && !isRaw)
                IconButton(
                  isSelected: stereoLayout != StereoLayout.mono,
                  icon: const Icon(Icons.view_in_ar_outlined),
                  selectedIcon: const Icon(Icons.view_in_ar),
                  tooltip: stereoLayout.label(context.t),
                  onPressed: () => _showNextStereoLayout(stereoLayout),
                ),
              if (gyroscopeOffered)
                IconButton(
                  isSelected: _gyroEnabled,
                  icon: const Icon(Icons.explore_outlined),
                  selectedIcon: const Icon(Icons.explore),
                  tooltip: context.t.panorama_gyroscope,
                  onPressed: () => _setGyroEnabled(!_gyroEnabled, remember: true),
                ),
              // Immuch360 Desktop: the window in full screen (lib/desktop/window/full_screen.dart)
              if (CurrentPlatform.isDesktop) const DesktopFullScreenButton(),
            ],
          ),
        ),
      ],
    );

    final page = Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: PreferredSize(
        preferredSize: appBar.preferredSize,
        child: Focus(focusNode: _appBarFocus, onKeyEvent: _onAppBarKey, child: appBar),
      ),
      // The sphere takes the keys (it covers the screen: no focus ring around it)
      body: NoFocusRing(
        child: Focus(
          focusNode: _sphereFocus,
          autofocus: true,
          onKeyEvent: _onSphereKey,
          child: !showsSphere
              ? Center(
                  child: _imageError != null
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(context.t.error_loading_image, style: const TextStyle(color: Colors.white70)),
                        )
                      : const CircularProgressIndicator(color: Colors.white70),
                )
              : Listener(
                  onPointerDown: _onPointerDown,
                  onPointerUp: _onPointerUp,
                  onPointerCancel: _onPointerUp,
                  // The mouse wheel zooms on a computer (lib/desktop/window/desktop_shortcuts.dart)
                  onPointerSignal: CurrentPlatform.isDesktop ? _onPointerSignal : null,
                  // A pinch of a computer's touchpad (desktop_trackpad_pinch.dart); a phone or a tablet keeps its own
                  onPointerPanZoomStart: CurrentPlatform.isDesktop ? _trackpadPinch.begin : null,
                  onPointerPanZoomUpdate: CurrentPlatform.isDesktop ? _trackpadPinch.update : null,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onScaleStart: (_) => _fovAtScaleStart = _fov,
                    onScaleUpdate: _onScaleUpdate,
                    onScaleEnd: _onScaleEnd,
                    onDoubleTap: _onDoubleTap,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        CustomPaint(
                          painter: _SpherePainter(
                            program: _sphereProgram,
                            image: image,
                            crop: sphereCrop(view.coverage, gpanoCrop: gpanoCrop),
                            textureRect: stereoLayout.leftEyeRect,
                            longitude: _longitude,
                            latitude: _latitude,
                            fov: _fov,
                          ),
                          size: Size.infinite,
                        ),
                        if (photoOutline != null)
                          // The photo itself, outlined while the sentence passes
                          Positioned.fill(
                            child: IgnorePointer(
                              child: DjiTransient(
                                key: const Key('panorama_photo_region'),
                                kind: generated,
                                child: _PhotoRegionOutline(
                                  outline: photoOutline,
                                  caption: context.t.ai_immersive_photo_region,
                                  longitude: _longitude,
                                  latitude: _latitude,
                                  fov: _fov,
                                ),
                              ),
                            ),
                          ),
                        if ((isRaw && calibrationSource != null) || _lookHintVisible || generatedNotice != null)
                          Positioned(
                            left: 16,
                            right: 16,
                            bottom: 16,
                            child: SafeArea(
                              top: false,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 8,
                                children: [
                                  if (generatedNotice != null)
                                    DjiTransient(
                                      key: const Key('panorama_generated_notice'),
                                      kind: generated,
                                      child: _HintPill(text: generatedNotice),
                                    ),
                                  if (_lookHintVisible) _HintPill(text: context.t.tv_look_hint),
                                  if (isRaw && calibrationSource != null) _RawStitchLabel(source: calibrationSource),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );

    return PopScope(
      // In the remote control layout, Back from the app bar goes back to the sphere first
      canPop: !tvMode || !_appBarFocus.hasFocus,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _sphereFocus.requestFocus();
        }
      },
      child: page,
    );
  }
}

/// A short line over the sphere, in the style of the label of a raw photo
class _HintPill extends StatelessWidget {
  const _HintPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Center(
        child: DecoratedBox(
          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tells that the app stitched a raw photo itself, and where the calibration of its lenses came from: the seams of
/// nominal values may show
class _RawStitchLabel extends StatelessWidget {
  const _RawStitchLabel({required this.source});

  final DualFisheyeSource source;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Center(
        child: DecoratedBox(
          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Text(
              context.t.raw_360_stitched_by_app(source: dualFisheyeSourceLabel(context.t, source)),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
        ),
      ),
    );
  }
}

/// Where the point of the sphere at [point] shows on a view of [size] looking at [longitude] and [latitude] with the
/// vertical field of view [fov], all in degrees, as the sphere of the panorama viewer projects its vertices; null for a
/// point further than about 80° from the view
@visibleForTesting
Offset? projectSpherePoint(
  SpherePoint point, {
  required double longitude,
  required double latitude,
  required double fov,
  required Size size,
}) {
  final cosPitch = math.cos(latitude * math.pi / 180);
  final sinPitch = math.sin(latitude * math.pi / 180);
  final elevation = point.latitude * math.pi / 180;
  final azimuth = (point.longitude - longitude) * math.pi / 180;
  final x = math.cos(elevation) * math.sin(azimuth);
  final y = math.sin(elevation) * cosPitch - math.cos(elevation) * math.cos(azimuth) * sinPitch;
  final depth = math.sin(elevation) * sinPitch + math.cos(elevation) * math.cos(azimuth) * cosPitch;
  if (depth < _SpherePainter._minDepth) {
    return null;
  }
  final focalLength = size.height / 2 / math.tan(fov * math.pi / 360);
  final center = size.center(Offset.zero);
  return Offset(center.dx + focalLength * x / depth, center.dy - focalLength * y / depth);
}

/// The outline of the photo itself on a panorama generated beyond its edges, as the sphere shows it from the view
/// ([_PhotoRegionPainter]), with [caption] ("The original photo") above the middle of its top edge while it is in view
class _PhotoRegionOutline extends StatelessWidget {
  const _PhotoRegionOutline({
    required this.outline,
    required this.caption,
    required this.longitude,
    required this.latitude,
    required this.fov,
  });

  final List<List<SpherePoint>> outline;
  final String caption;
  final double longitude;
  final double latitude;
  final double fov;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final top = outline.first;
        final at = projectSpherePoint(
          top[top.length ~/ 2],
          longitude: longitude,
          latitude: latitude,
          fov: fov,
          size: size,
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              painter: _PhotoRegionPainter(outline: outline, longitude: longitude, latitude: latitude, fov: fov),
              size: Size.infinite,
            ),
            if (at != null && size.contains(at))
              Positioned(
                left: at.dx,
                top: at.dy,
                child: FractionalTranslation(
                  translation: const Offset(-0.5, -1.3),
                  child: Text(
                    caption,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      shadows: [Shadow(blurRadius: 4.0, color: Color.fromRGBO(0, 0, 0, 0.8))],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The badge of a panorama a computer generated beyond the edges of a photo ("360° AI"), or of the 3D version of a 360°
/// photo ("3D AI"), with its honesty sentence as tooltip: it stays while the panorama shows
class _GeneratedBadge extends StatelessWidget {
  const _GeneratedBadge({required this.text, required this.honesty});

  final String text;
  final String honesty;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: honesty,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          text,
          key: const Key('panorama_generated_badge'),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w700,
            shadows: [Shadow(blurRadius: 5.0, color: Color.fromRGBO(0, 0, 0, 0.6))],
          ),
        ),
      ),
    );
  }
}

/// Paints the outline of the photo itself on a panorama generated beyond its edges ([outline], see
/// photoRegionOutline), as the sphere of [_SpherePainter] shows it from the same view: a dark line under a light one,
/// so that it shows on a bright sky as on a dark wall. A stretch further than about 80° from the view is not drawn.
class _PhotoRegionPainter extends CustomPainter {
  const _PhotoRegionPainter({
    required this.outline,
    required this.longitude,
    required this.latitude,
    required this.fov,
  });

  final List<List<SpherePoint>> outline;
  final double longitude;
  final double latitude;
  final double fov;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    for (final arc in outline) {
      var drawing = false;
      for (final point in arc) {
        final offset = projectSpherePoint(point, longitude: longitude, latitude: latitude, fov: fov, size: size);
        if (offset == null) {
          drawing = false;
          continue;
        }
        if (drawing) {
          path.lineTo(offset.dx, offset.dy);
        } else {
          path.moveTo(offset.dx, offset.dy);
          drawing = true;
        }
      }
    }
    canvas
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = Colors.black54,
      )
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.white,
      );
  }

  @override
  bool shouldRepaint(_PhotoRegionPainter oldDelegate) =>
      oldDelegate.outline != outline ||
      oldDelegate.longitude != longitude ||
      oldDelegate.latitude != latitude ||
      oldDelegate.fov != fov;
}

/// The painter of the sphere of the viewer, for the tests
@visibleForTesting
CustomPainter panoramaSpherePainter({
  required ui.FragmentProgram? program,
  required ui.Image image,
  required Rect crop,
  required Rect textureRect,
  required double longitude,
  required double latitude,
  required double fov,
}) => _SpherePainter(
  program: program,
  image: image,
  crop: crop,
  textureRect: textureRect,
  longitude: longitude,
  latitude: latitude,
  fov: fov,
);

/// Paints a sphere textured with an equirectangular image, as seen from its centre. Only the [textureRect] part of
/// the image textures it, the left eye of a 3D panorama, and only the [crop] part of the sphere: the rest, the back
/// of a VR180 photo for example, stays the black of the background.
///
/// With [program] (the computers), each pixel is drawn by shaders/panorama_sphere.frag from the direction it looks
/// at. Without it (the phones and the TVs, on a GPU), with a mesh and drawVertices: under software OpenGL (Mesa
/// llvmpipe) the texture coordinates of the mesh lost their precision, square blocks of a few texels on an 8191 px
/// wide panorama.
class _SpherePainter extends CustomPainter {
  static const _rows = 32;
  static const _columns = 64;
  static const _vertexCount = (_rows + 1) * (_columns + 1);

  // Vertices further than ~80° from the view direction are off screen
  static const _minDepth = 0.15;

  final ui.FragmentProgram? program;
  final ui.Image image;
  final Rect crop;
  // Part of the image the sphere shows, normalised to [0, 1]
  final Rect textureRect;
  final double longitude;
  final double latitude;
  final double fov;

  const _SpherePainter({
    required this.program,
    required this.image,
    required this.crop,
    required this.textureRect,
    required this.longitude,
    required this.latitude,
    required this.fov,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final program = this.program;
    if (program != null) {
      final uniforms = panoramaSphereUniforms(
        size: size,
        image: Size(image.width.toDouble(), image.height.toDouble()),
        crop: crop,
        textureRect: textureRect,
        longitude: longitude,
        latitude: latitude,
        fov: fov,
      );
      final shader = program.fragmentShader();
      for (var i = 0; i < uniforms.length; i++) {
        shader.setFloat(i, uniforms[i]);
      }
      shader.setImageSampler(0, image, filterQuality: FilterQuality.low);
      canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
      shader.dispose();
      return;
    }

    final yaw = longitude * math.pi / 180;
    final cosPitch = math.cos(latitude * math.pi / 180);
    final sinPitch = math.sin(latitude * math.pi / 180);
    final focalLength = size.height / 2 / math.tan(fov * math.pi / 360);
    final center = size.center(Offset.zero);

    // Project the vertices of a sphere mesh onto the canvas
    final positions = Float32List(_vertexCount * 2);
    final textureCoordinates = Float32List(_vertexCount * 2);
    final depths = Float32List(_vertexCount);
    for (var i = 0; i < _vertexCount; i++) {
      final row = i ~/ (_columns + 1);
      final column = i % (_columns + 1);
      final elevation = math.pi / 2 - math.pi * (crop.top + crop.height * row / _rows);
      final azimuth = 2 * math.pi * (crop.left + crop.width * column / _columns - 0.5) - yaw;
      final x = math.cos(elevation) * math.sin(azimuth);
      final y = math.sin(elevation) * cosPitch - math.cos(elevation) * math.cos(azimuth) * sinPitch;
      final depth = math.sin(elevation) * sinPitch + math.cos(elevation) * math.cos(azimuth) * cosPitch;

      depths[i] = depth;
      positions[i * 2] = center.dx + focalLength * x / depth;
      positions[i * 2 + 1] = center.dy - focalLength * y / depth;
      textureCoordinates[i * 2] = image.width * (textureRect.left + textureRect.width * column / _columns);
      textureCoordinates[i * 2 + 1] = image.height * (textureRect.top + textureRect.height * row / _rows);
    }

    // Keep only the triangles in front of the viewer
    final indices = Uint16List(_rows * _columns * 6);
    var indexCount = 0;
    for (var row = 0; row < _rows; row++) {
      for (var column = 0; column < _columns; column++) {
        final topLeft = row * (_columns + 1) + column;
        final corners = [topLeft, topLeft + 1, topLeft + _columns + 1, topLeft + _columns + 2];
        if (corners.any((corner) => depths[corner] < _minDepth)) {
          continue;
        }
        indices.setAll(indexCount, [corners[0], corners[1], corners[2], corners[1], corners[3], corners[2]]);
        indexCount += 6;
      }
    }

    final paint = Paint()
      ..shader = ImageShader(
        image,
        TileMode.clamp,
        TileMode.clamp,
        Matrix4.identity().storage,
        filterQuality: FilterQuality.medium,
      );
    canvas.drawVertices(
      ui.Vertices.raw(
        ui.VertexMode.triangles,
        positions,
        textureCoordinates: textureCoordinates,
        indices: Uint16List.sublistView(indices, 0, indexCount),
      ),
      BlendMode.srcOver,
      paint,
    );
  }

  @override
  bool shouldRepaint(_SpherePainter oldDelegate) => true;
}

/// The line of the log that tells which file the 360° view of [name] reads, when its raw [plan] reads another one
/// than [source], the stream VideoSourceService chose for the players of one stream (and logged just before): a
/// recording of two tracks is stitched from its original whatever the policy, as the server transcodes one track
/// only. Without it the log read as if the 360° view played the transcoded stream (issue 28). Null when the view reads
/// [source] itself.
@visibleForTesting
String? rawViewSourceLine(String name, RawVideoPlan? plan, ChosenVideoSource source) {
  if (plan == null || plan.url == source.url) {
    return null;
  }
  final camera = plan.camera;
  return '$name: the 360° view reads the original of this raw recording '
      '(${camera == null ? '' : '$camera, '}${plan.layout.name}) and stitches it on the device; '
      'the ${source.kind.name} stream chosen above is not used';
}
