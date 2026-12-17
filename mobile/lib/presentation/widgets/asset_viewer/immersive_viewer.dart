// Meta Quest (Horizon OS): 360 photos and videos open in a native immersive activity with head
// tracking (ImmersiveViewerActivity, Meta Spatial SDK). Phones keep the in-app panorama viewer.
//
// The viewer goes to the previous and next 360° media of the timeline or of the share folder it was opened from: it
// asks Flutter (see ImmersiveSession), which finds the media and shows it in place (ImmersiveApi.showAdjacent), with
// what the opener read from the providers when the viewer opened, the widget that opened it being possibly gone by
// then.
//
// The raw files of 360° cameras go to it ready to show (see RawImmersiveMedia): an Insta360 photo stitched into an
// equirect PNG in the cache, a video with the rawProjection JSON of its plan (see RawVideoResolver), which the viewer
// maps on the sphere.
//
// An Apple spatial photo goes to it with the stereoPair JSON of its two eyes (see HeicStereoPair.toImmersiveJson): the
// viewer decodes both and shows them on a flat quad in front of the user (see ImmersiveAssetResolver.resolveStereoPhoto).
// A flat photo holding two eyes side by side goes to the same quad with the sbsPhoto JSON (see SbsPhotoRequest), and a
// flat photo whose relief the headset estimates with the depthRelief JSON: see StereoPhotoRequest. A photo that carries
// a 3D scene goes there too, with the volumetricScene JSON its packet makes once the gate of the headset let it through
// (see sceneGateOf): the viewer shows its preview flat on the quad, then the scene in its place.
//
// A flat 3D media told by its file name (_SBS, _HSBS, _LR, _TB, _OU, Half-SBS and the others, see Flat3dRequest) goes
// with the flat3d JSON: a photo of two eyes one above the other to the quad, a video to the flat video screen of the
// viewer rather than to the sphere (see openFlatVideoViewer), opened on its own. An ordinary photo or video opened with
// View on a big screen goes with the bigScreen JSON (see BigScreenRequest): the photo to the quad as one picture, the
// video to the flat video screen, each on its own too (see openBigScreenPhoto and openBigScreenVideo).
//
// A panorama a computer generated beyond the edges of a photo goes to the sphere as any 360° photo: the viewer reads
// our packet at the head of its file itself, for every photo it shows on a sphere, previous and next included, since
// they come without labels (ImmersiveApi.showAdjacent). Every opening hands it the translated texts it says then (see
// generatedPanoramaViewerLabels).

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/domain/models/ai_immersive/generated_panorama.dart';
import 'package:immich_mobile/domain/models/ai_immersive/stereo_pair_requests.dart';
import 'package:immich_mobile/domain/models/apple_spatial.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/big_screen.dart';
import 'package:immich_mobile/domain/models/exif.model.dart';
import 'package:immich_mobile/domain/models/flat_stereo.dart';
import 'package:immich_mobile/domain/models/headset_slideshow_look.dart';
import 'package:immich_mobile/domain/models/immersive_playback_labels.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/models/raw/dual_fisheye_calibration.dart';
import 'package:immich_mobile/domain/models/spatial_media.dart';
import 'package:immich_mobile/domain/models/sphere_coverage.dart';
import 'package:immich_mobile/domain/models/stereo_layout.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/models/unedited_frame.dart';
import 'package:immich_mobile/domain/models/watch_key.dart';
import 'package:immich_mobile/domain/services/immersive_navigation.service.dart';
import 'package:immich_mobile/domain/services/immersive_watch.dart';
import 'package:immich_mobile/domain/services/network_media.service.dart';
import 'package:immich_mobile/domain/services/raw/dual_fisheye_stitcher.dart';
import 'package:immich_mobile/domain/services/raw/raw_360_detection.dart';
import 'package:immich_mobile/domain/services/raw/raw_video_plan.dart';
import 'package:immich_mobile/domain/services/spherical_probe.dart';
import 'package:immich_mobile/domain/services/tiff_photos.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/domain/services/video_source_policy.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/extensions/duration_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/loaders/image_request.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/storage.repository.dart';
import 'package:immich_mobile/platform/immersive_api.g.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/asset_viewer.page.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/immersive_stabilization.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/immersive_tiff.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/panorama_viewer.widget.dart';
import 'package:immich_mobile/presentation/widgets/images/file_tiff_image.dart';
import 'package:immich_mobile/presentation/widgets/images/guarded_image.dart';
import 'package:immich_mobile/providers/asset_viewer/local_panorama.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/panorama.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/sphere_coverage.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/spherical_probe.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';
import 'package:immich_mobile/providers/asset_viewer/video_source.provider.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/storage.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/network/network_connections.provider.dart';
import 'package:immich_mobile/providers/raw/dual_fisheye.provider.dart';
import 'package:immich_mobile/providers/raw/raw_video.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_file_path.provider.dart';
import 'package:immich_mobile/providers/watch_progress.provider.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/utils/image_url_builder.dart';
import 'package:logging/logging.dart';
import 'package:openapi/api.dart';

final _log = Logger('ImmersiveViewer');

/// Client of the request for the GPano tags of a photo that looks 3D: the app's shared client, with its native SSL
/// setup. Tests replace it.
final immersiveGPanoClientProvider = Provider<http.Client>((_) => NetworkRepository.client);

/// URL on the server loaded by the immersive viewer, or null for an asset that is not on the server.
/// Photos: the original (the viewer shows the preview first and keeps it if the original fails), unedited, and so is
/// the preview the viewer derives from it: a sphere is not turned, cropped or mirrored, whatever was edited on the
/// server while the photo was viewed flat (the one-key rotation, the editor).
/// A photo the headset does not decode (a TIFF, see photoDecodePath): the largest JPEG the server makes of it, unedited
/// too, as the flat viewer shows it (see [serverPhotoUrl]).
/// Videos: the original, the server transcode defaulting to 720p H.264, too blurry for 360°; the resolver plays the
/// transcoded stream instead when the user chose it (see [ImmersiveAssetResolver.resolve]). The viewer falls back to
/// the transcoded stream by itself when the headset cannot decode the original, or when the original cannot stream or
/// play, unless the user chose the original whatever happens.
String? immersiveMediaUrl(BaseAsset asset) {
  final remoteId = asset.remoteId;
  if (remoteId == null) {
    return null;
  }
  if (!asset.isVideo) {
    return serverPhotoUrl(asset, remoteId, edited: false);
  }
  return '${Store.get(StoreKey.serverEndpoint)}/assets/${_immersiveVideoId(asset, remoteId)}/original';
}

/// The file of the photo [asset] on the server ([remoteId]) that the immersive viewer reads: its original, or for a
/// photo the headset does not decode (a TIFF on Android, see photoDecodePath) the largest JPEG the server makes of it,
/// its full size conversion or its preview while that conversion is off, which the headset decodes
String serverPhotoUrl(BaseAsset asset, String remoteId, {required bool edited}) =>
    photoDecodePath(asset.name, fromServer: true) == PhotoDecodePath.serverPreview
    ? getThumbnailUrlForRemoteId(remoteId, type: AssetMediaSize.fullsize, edited: edited)
    : getOriginalUrlForRemoteId(remoteId, edited: edited);

// The video of an asset on the server: the motion part of a live photo has an id of its own
String _immersiveVideoId(BaseAsset asset, String remoteId) =>
    (asset is RemoteAsset ? asset.livePhotoVideoId : null) ?? remoteId;

/// A media as the immersive viewer opens it: where it reads it ([url], with [headers]), whether it is a video, its
/// [title], and how it shows it at first ([view], see [resolveSphereView]), whose guessed coverage tells a correction
/// of the user from a return to the guess once the viewer closes.
///
/// [fallbackUrl] is the server's transcoded stream of a video, which the viewer plays instead of [url] when the
/// headset cannot decode the original or the original fails; null when there is none, and when the headset cannot
/// decode it either. [sourceNotice] is what to tell the user about the file chosen, null for nothing, and
/// [sourceRefusal] why nothing the server has decodes on the headset, said at once instead of playing (see
/// [chooseVideoSource]). [rawProjection] is the rawProjection
/// JSON of a raw video (see [RawVideoPlan.toNativeJson]), null for an equirectangular media and for a raw photo, which
/// comes stitched. [stereoPair] is the JSON of the two eyes of an Apple spatial photo, which the viewer shows on a flat
/// quad in front of the user rather than on a sphere; null for any other media. [rawPlan] is the plan of a raw video,
/// whose motion track gives the table of its stabilisation (see ImmersiveStabilization); null for any other media.
class ImmersiveRequest {
  const ImmersiveRequest({
    required this.url,
    this.headers = const {},
    required this.isVideo,
    required this.title,
    required this.view,
    this.fallbackUrl,
    this.sourceNotice,
    this.sourceRefusal,
    this.rawProjection,
    this.stereoPair,
    this.rawPlan,
  });

  final String url;
  final Map<String, String> headers;
  final bool isVideo;
  final String title;
  final SphereView view;
  final String? fallbackUrl;
  final VideoSourceNotice? sourceNotice;
  final VideoSourceRefusal? sourceRefusal;
  final String? rawProjection;
  final String? stereoPair;
  final RawVideoPlan? rawPlan;

  /// Whether the viewer may be showing this media at [url]: the URL it was given, or the stream it switched to
  bool isShownAt(String url) => this.url == url || fallbackUrl == url;

  @override
  String toString() =>
      'ImmersiveRequest(url: $url, fallbackUrl: $fallbackUrl, isVideo: $isVideo, title: $title, view: $view, '
      'raw: ${rawProjection != null}, stereo pair: ${stereoPair != null}, notice: $sourceNotice, '
      'refusal: $sourceRefusal)';
}

/// Opens [request] in the immersive viewer through [api], a video from [startPosition], with the controls labelled
/// with [stereoLabels] (see [sphereViewerLabels]), as the opening [openingId] (see [ImmersiveSession.start]), which
/// the viewer sends back with its events. [reverseThumbstickTurn] is the "Reverse thumbstick turn" setting,
/// [sharpFlatScreens] the "Sharper flat screens" one and [gaussianSplats] the "Gaussian splats" one (off, the viewer
/// does not start the splat module of the headset), which the viewer keeps for previous and next. This starts the
/// viewer: a media found for previous or next is shown with [showImmersiveRequest] instead.
///
/// The texts of a panorama generated beyond the edges of a photo go along whatever the media (see
/// [immersiveOpeningLabels]): the viewer finds such a panorama by itself, here or later with previous and next.
///
/// [kiosk] is the JSON of the kiosk mode (see KioskOptions.toJson), null for any other opening.
///
/// [watchMinDurationMs] is the threshold of "Remember where I stopped" (see ImmersiveWatch), -1 off and for the kiosk:
/// a film plays once and the viewer reports where it is. [startNotice] is said once the video plays ("Resumed at
/// 42:10"), null for nothing.
///
/// [stabilization] tells the viewer about the stabilisation of a raw video first (see ImmersiveStabilization); null
/// for none.
///
/// [slideshowSeconds] is how long each photo of the slideshow of a flat screen stays (SlideshowConfig.duration), 0 for
/// the viewer's 5 s, and [headsetLook] the background and the transition of the photos of a flat screen (issue 19).
Future<void> openImmersiveRequest(
  ImmersiveApi api,
  ImmersiveRequest request, {
  required Map<String, String> stereoLabels,
  required int openingId,
  Duration startPosition = Duration.zero,
  bool reverseThumbstickTurn = false,
  bool sharpFlatScreens = true,
  bool gaussianSplats = true,
  String? kiosk,
  int watchMinDurationMs = -1,
  String? startNotice,
  ImmersiveStabilization? stabilization,
  int slideshowSeconds = 0,
  HeadsetSlideshowLook headsetLook = const HeadsetSlideshowLook(),
}) {
  Future<void> open() => _openImmersiveRequest(
    api,
    request,
    stereoLabels: stereoLabels,
    openingId: openingId,
    startPosition: startPosition,
    reverseThumbstickTurn: reverseThumbstickTurn,
    sharpFlatScreens: sharpFlatScreens,
    gaussianSplats: gaussianSplats,
    kiosk: kiosk,
    watchMinDurationMs: watchMinDurationMs,
    startNotice: startNotice,
    slideshowSeconds: slideshowSeconds,
    headsetLook: headsetLook,
  );
  return stabilization == null ? open() : stabilization.around(request, open);
}

Future<void> _openImmersiveRequest(
  ImmersiveApi api,
  ImmersiveRequest request, {
  required Map<String, String> stereoLabels,
  required int openingId,
  required Duration startPosition,
  required bool reverseThumbstickTurn,
  required bool sharpFlatScreens,
  required bool gaussianSplats,
  required String? kiosk,
  required int watchMinDurationMs,
  required String? startNotice,
  required int slideshowSeconds,
  required HeadsetSlideshowLook headsetLook,
}) => api.open(
  request.url,
  request.headers,
  request.isVideo,
  request.title,
  request.view.layout.toImmersive(),
  immersiveOpeningLabels(stereoLabels),
  request.view.coverage.toImmersive(),
  math.max(0, startPosition.inMilliseconds),
  openingId,
  request.fallbackUrl,
  request.rawProjection,
  request.stereoPair,
  reverseThumbstickTurn,
  sharpFlatScreens,
  kiosk: kiosk,
  sourceNotice: request.sourceNotice?.message(StaticTranslations.instance),
  sourceRefusal: request.sourceRefusal?.message(StaticTranslations.instance),
  gaussianSplats: gaussianSplats,
  watchMinDurationMs: watchMinDurationMs,
  startNotice: startNotice,
  slideshowSeconds: slideshowSeconds,
  slideshowBackground: headsetLook.background.name,
  slideshowTransition: headsetLook.transition.name,
);

/// The watch progress of the films of the immersive viewer, read from the providers (see ImmersiveWatch): before the
/// first await of an opener
ImmersiveWatch readImmersiveWatch(WidgetRef ref) => ImmersiveWatch(
  store: ref.read(watchProgressProvider.notifier),
  rule: ref.read(watchRuleProvider),
  noticeText: (position) => StaticTranslations.instance.video_resumed_at(position: position.format()),
);

/// The labels an opening of the immersive viewer goes with: [stereoLabels], the translated texts of a panorama
/// generated beyond the edges of a photo, its sentence ("Generated by AI beyond the photo's edges") and its flags, and
/// those of the video playback (a video made to play again where it stopped, a video without picture, the units of
/// its bit rate), in the language of the app (see generatedPanoramaViewerLabels and immersivePlaybackLabels). A key
/// of [stereoLabels] wins.
Map<String, String> immersiveOpeningLabels(Map<String, String> stereoLabels) => {
  ...generatedPanoramaViewerLabels(StaticTranslations.instance),
  ...immersivePlaybackLabels(StaticTranslations.instance),
  ...videoStabilizationLabels(StaticTranslations.instance),
  ...stereoLabels,
};

/// Shows [request] in place of the media of the immersive viewer that asked for another one with [requestId] (see
/// [ImmersiveAdjacentRequest.show]), through [api]. True when the viewer shows it; never starts the viewer. A video
/// starts at [startPosition], where a film was left, with [startNotice] said once it plays. [stabilization] tells the
/// viewer about the stabilisation of a raw video first (see ImmersiveStabilization); null for none.
Future<bool> showImmersiveRequest(
  ImmersiveApi api,
  int requestId,
  ImmersiveRequest request, {
  Duration startPosition = Duration.zero,
  String? startNotice,
  ImmersiveStabilization? stabilization,
}) {
  Future<bool> show() =>
      _showImmersiveRequest(api, requestId, request, startPosition: startPosition, startNotice: startNotice);
  return stabilization == null ? show() : stabilization.around(request, show, shown: (shown) => shown);
}

Future<bool> _showImmersiveRequest(
  ImmersiveApi api,
  int requestId,
  ImmersiveRequest request, {
  required Duration startPosition,
  required String? startNotice,
}) => api.showAdjacent(
  requestId,
  request.url,
  request.isVideo,
  request.title,
  request.view.layout.toImmersive(),
  request.view.coverage.toImmersive(),
  request.fallbackUrl,
  request.rawProjection,
  request.stereoPair,
  sourceNotice: request.sourceNotice?.message(StaticTranslations.instance),
  sourceRefusal: request.sourceRefusal?.message(StaticTranslations.instance),
  startPositionMs: math.max(0, startPosition.inMilliseconds),
  startNotice: startNotice,
);

// Decoded width of a raw photo before it is stitched: one pixel under the largest texture, as for the panorama viewer
const _rawPhotoDecodeWidth = dualFisheyeMaxOutputWidth - 1;

/// The image of a photo on the device for the stitcher: [file] decoded at most [maxWidth] pixels wide, by the engine
/// for its own formats (a .insp is a JPEG), by the native decoder of Android for the others (see decodeEncodedFile)
Future<ui.Image> decodeImageFile(File file, {int maxWidth = _rawPhotoDecodeWidth}) async {
  final codec = await decodeEncodedFile(
    file.path,
    maxWidth: maxWidth,
    maxHeight: 0,
    source: 'rawStitchFile',
    getTargetSize: (width, height) => width > maxWidth
        ? ui.TargetImageSize(width: maxWidth, height: math.max(1, (height * maxWidth / width).round()))
        : ui.TargetImageSize(width: width, height: height),
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

/// The first image [provider] yields, for the stitcher (the caller disposes it)
Future<ui.Image> loadProvidedImage(ImageProvider provider) {
  final completer = Completer<ui.Image>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      stream.removeListener(listener);
      if (!completer.isCompleted) {
        completer.complete(info.image.clone());
      }
      info.dispose();
    },
    onError: (error, stackTrace) {
      stream.removeListener(listener);
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    },
  );
  stream.addListener(listener);
  return completer.future;
}

/// The photo of [asset] for the stitcher: [localFile] when there is one, else the original on the server (see
/// [sharpPanoramaUrl]: its full size image is the preview on a default server) through the image loader of the app,
/// which sends the headers of the session; at most 8191 pixels wide either way
Future<ui.Image> loadRawAssetImage(BaseAsset asset, File? localFile) async {
  if (localFile != null) {
    return decodeImageFile(localFile);
  }
  final remoteId = asset.remoteId;
  if (remoteId == null) {
    throw StateError('No file to stitch for ${asset.name}');
  }
  final request = RemoteImageRequest(
    uri: sharpPanoramaUrl(remoteId, isRawDualFisheye: true),
    // A height of 1 is always covered: the width is capped (see textureDecodeSize)
    decodeSize: ui.Size(_rawPhotoDecodeWidth.toDouble(), 1),
  );
  final info = await request.load(PaintingBinding.instance.instantiateImageCodecWithSize);
  if (info == null) {
    throw StateError('The original of ${asset.name} did not load');
  }
  final image = info.image.clone();
  info.dispose();
  return image;
}

/// The raw media of 360° cameras for the immersive viewer, which opens photos from files and URLs, and maps a raw video
/// on the sphere itself from its rawProjection JSON: which assets are raw ([kindOf], see rawMediaKindProvider), the
/// calibrations of the Insta360 photos, the plans of the videos ([resolver], with the inputs of the assets
/// [assetInputs]), and the equirect PNG a raw photo is stitched into in the cache ([files], see [stitchedPhotoFile]).
class RawImmersiveMedia {
  RawImmersiveMedia({
    required this.calibrations,
    required this.kindOf,
    required this.resolver,
    this.assetInputs,
    StitchedPhotoFiles? files,
    this.loadAssetImage = loadRawAssetImage,
    this.loadImage = loadProvidedImage,
    this.stitchPhoto = stitchedPhotoFile,
    this.stabilization,
  }) : files = files ?? StitchedPhotoFiles.temporary();

  /// Reads the services from the providers, and what the scan of the device found raw as it is now. Call it before the
  /// first await of an opener: the widget may be gone after. The files of a share need no asset inputs ([forAssets]
  /// false), nor the database they read.
  factory RawImmersiveMedia.read(WidgetRef ref, {bool forAssets = true}) {
    final records = ref.read(localPanoramaAssetsProvider);
    return RawImmersiveMedia(
      calibrations: ref.read(dualFisheyeCalibrationServiceProvider),
      kindOf: (asset) => rawMediaKindOfAsset(asset, isFoundRaw: (localId) => records[localId]?.raw360 ?? false),
      resolver: ref.read(rawVideoResolverProvider),
      assetInputs: forAssets ? ref.read(rawAssetInputsProvider) : null,
      stabilization: ImmersiveStabilization.read(ref),
    );
  }

  final DualFisheyeCalibrationService calibrations;

  /// What kind of raw file an asset is, null for any other
  final RawMediaKind? Function(BaseAsset asset) kindOf;

  /// Settles how a raw video opens
  final RawVideoResolver resolver;

  /// The raw videos of the library as the resolver reads them; null where only files of shares open
  final RawAssetInputs? assetInputs;

  /// Where the stitched photos go
  final StitchedPhotoFiles files;

  /// Tells the viewer about the stabilisation of the raw videos it shows (issue 14, lot d3); null for none
  final ImmersiveStabilization? stabilization;

  /// The photo of an asset to stitch, from its file on the device when given (see [loadRawAssetImage])
  final Future<ui.Image> Function(BaseAsset asset, File? localFile) loadAssetImage;

  /// The first image of a provider (see [loadProvidedImage])
  final Future<ui.Image> Function(ImageProvider image) loadImage;

  /// Stitches a photo into [files] unless it is there already (see [stitchedPhotoFile])
  final Future<File> Function(
    StitchedPhotoFiles files,
    String key,
    DualFisheyeCalibration calibration,
    Future<ui.Image> Function() load,
  )
  stitchPhoto;

  /// The file:// URL of the equirect picture of the raw photo named by [key], stitched with [calibration] from the
  /// image [load] gives, unless it was already
  Future<String> photoUrl(String key, DualFisheyeCalibration calibration, Future<ui.Image> Function() load) async =>
      (await stitchPhoto(files, key, calibration, load)).uri.toString();

  /// What the viewer opens for [asset], a raw photo: its stitched picture, from [localFile] when given, else from the
  /// original on the server
  Future<ImmersiveRequest> assetPhoto(BaseAsset asset, {File? localFile}) async {
    final calibration = await calibrations.forAsset(asset, localFile: localFile);
    final key = '${spatialLayoutKey(asset)}:${asset.updatedAt.millisecondsSinceEpoch}:${calibration.source.name}';
    final url = await photoUrl(key, calibration, () => loadAssetImage(asset, localFile));
    return ImmersiveRequest(url: url, isVideo: false, title: asset.name, view: raw360SphereView);
  }

  /// What the viewer opens for [entry], a raw photo or video of a share that [read] reads and the media bridge serves
  /// at [url]: the stitched picture of a photo, or the video with the rawProjection JSON of its plan, from what its
  /// file declares ([probe], read again when it lists no track) and, for a file of a split pair, the other file
  /// [siblings] finds. Throws a [RawVideoUnsupportedException] for a video that does not open.
  Future<ImmersiveRequest> sharedMedia(
    NetworkEntry entry,
    Uri url, {
    required ByteRangeReader read,
    SphericalProbe? probe,
    RawSiblingFinder? siblings,
  }) async {
    final key = rawShareKey(entry);
    if (entry.isVideo) {
      final kind = rawMediaKindOfName(entry.name, isVideo: true);
      if (kind == null) {
        throw RawVideoUnsupportedException(entry.name, RawUnsupportedReason.unknownLayout, detail: 'not a raw name');
      }
      final plan = await resolver.resolve(
        kind: kind,
        input: RawVideoInput(
          name: entry.name,
          key: key,
          url: url.toString(),
          open: () async => (size: entry.size, read: read, close: () async {}),
          probe: probe,
        ),
        findSibling: siblings ?? (_) async => null,
      );
      return ImmersiveRequest(
        url: plan.url,
        isVideo: true,
        title: entry.name,
        view: raw360SphereView,
        fallbackUrl: plan.fallbackUrl,
        rawProjection: plan.toNativeJson(),
        rawPlan: plan,
      );
    }
    final calibration = await calibrations.forReader(key, read: read, fileSize: entry.size, isPhoto: true);
    final image = GuardedNetworkImage(
      url.toString(),
      source: 'rawStitch',
      maxWidth: _rawPhotoDecodeWidth,
      maxHeight: _rawPhotoDecodeWidth ~/ 2,
    );
    final photo = await photoUrl('$key:${calibration.source.name}', calibration, () => loadImage(image));
    return ImmersiveRequest(url: photo, isVideo: false, title: entry.name, view: raw360SphereView);
  }
}

/// Turns assets into what the immersive viewer opens (see [resolve]) and opens them, with the services an opener
/// reads from the providers before the viewer opens (see [ImmersiveAssetResolver.read]): the viewer shows more assets
/// of the same timeline later, when the widget that opened it may be gone.
class ImmersiveAssetResolver {
  const ImmersiveAssetResolver({
    required this.api,
    required this.stereoLabels,
    required this.coverageOverrides,
    required this._storage,
    required this._probeService,
    required this._gpanoClient,
    required this._videoSources,
    this.videoSourcePolicy = VideoSourcePolicy.preferOriginalWithinDecoder,
    this.reverseThumbstickTurn = false,
    this.sharpFlatScreens = true,
    this.gaussianSplats = true,
    this.slideshowSeconds = 0,
    this.headsetLook = const HeadsetSlideshowLook(),
    this.raw,
    this.exifOf,
    this.forcedSource,
    this.tiffJpegs,
    this.onTiffDecoding,
    this.watch,
  });

  /// Reads the services from the providers. Call it before the first await of an opener: the widget may be gone after.
  factory ImmersiveAssetResolver.read(
    WidgetRef ref, {
    required Map<String, String> stereoLabels,
    void Function(Future<void> done)? onTiffDecoding,
  }) {
    final assets = ref.read(assetServiceProvider);
    return ImmersiveAssetResolver(
      api: ref.read(immersiveApiProvider),
      stereoLabels: stereoLabels,
      coverageOverrides: ref.read(sphereCoverageOverridesProvider.notifier),
      storage: ref.read(storageRepositoryProvider),
      probeService: ref.read(sphericalProbeServiceProvider),
      gpanoClient: ref.read(immersiveGPanoClientProvider),
      videoSources: ref.read(videoSourceServiceProvider),
      videoSourcePolicy: ref.read(appConfigProvider).viewer.immersiveVideoSourcePolicy,
      reverseThumbstickTurn: ref.read(appConfigProvider).viewer.reverseThumbstickTurn,
      sharpFlatScreens: ref.read(appConfigProvider).viewer.sharpFlatScreens,
      gaussianSplats: ref.read(appConfigProvider).viewer.gaussianSplats,
      slideshowSeconds: ref.read(appConfigProvider).slideshow.duration,
      headsetLook: ref.read(appConfigProvider).viewer.headsetLook,
      raw: RawImmersiveMedia.read(ref),
      exifOf: (asset) => assets.watchExif(asset).first,
      forcedSource: ref.read(videoSourceOverridesProvider.notifier).of,
      tiffJpegs: ref.read(tiffJpegCacheProvider),
      onTiffDecoding: onTiffDecoding,
      watch: readImmersiveWatch(ref),
    );
  }

  final ImmersiveApi api;

  /// The JPEGs of the TIFF photos of the headset, which the viewer reads instead of their files (see
  /// [TiffJpegCache]); null for those of the temporary folder
  final TiffJpegCache? tiffJpegs;

  /// Told while the JPEG of a TIFF of the headset is made, with what completes then (see [TiffJpegCache.jpegOf]): the
  /// line "Decoding the TIFF on this device" of the opener; null for none
  final void Function(Future<void> done)? onTiffDecoding;

  /// The URL of the JPEG of the TIFF [file] of [asset] when this device decodes no TIFF, null for any other photo
  Future<String?> _tiffJpegUrl(BaseAsset asset, File file) async {
    if (asset.isVideo || photoDecodePath(asset.name, fromServer: false) != PhotoDecodePath.dartTiff) {
      return null;
    }
    // A TIFF that did not decode in this session, in the viewer or its tile, is not read again
    final localId = asset.localId;
    final undecodable = localId != null
        ? LocalTiffImageRequest.undecodableKey(localId)
        : FileTiffImage.undecodableKey(file.path);
    final failure = UndecodablePhotos.instance.failureOf(undecodable);
    if (failure != null) {
      throw failure;
    }
    final jpegs = tiffJpegs ?? TiffJpegCache.temporary();
    final key = 'local:${localId ?? file.path}:${asset.checksum ?? await file.length()}';
    // When the JPEG is to be made: a file larger than the device reads is refused before it is read
    Future<Uint8List> read() async {
      checkTiffFileLength(await file.length());
      return file.readAsBytes();
    }

    try {
      return (await jpegs.jpegOf(key, read, onDecoding: onTiffDecoding)).uri.toString();
    } on TiffDecodeException catch (error) {
      UndecodablePhotos.instance.remember(undecodable, error);
      rethrow;
    }
  }

  /// Where the films resume and where the viewer's progress goes (see ImmersiveWatch); null to keep nothing
  final ImmersiveWatch? watch;

  /// The exif of an asset as the database holds it, for the size of its file once the server edited it (see
  /// [uneditedFrameOf]); null to guess an edited asset from its name and its GPano crop only
  final Future<ExifInfo?> Function(BaseAsset asset)? exifOf;

  /// The raw dual fisheye media, stitched or with their calibration; null to take them as any other media
  final RawImmersiveMedia? raw;

  /// The file the user forced for a server video in its details ("Play the original", "Play the server's copy"), by
  /// video id, null when none; null for none at all
  final VideoSourceKind? Function(String videoId)? forcedSource;

  /// Labels of the controls of the viewer, see [sphereViewerLabels]
  final Map<String, String> stereoLabels;

  /// The coverages the user picked, which win over the guess, and where the one picked in the viewer goes
  final SphereCoverageOverrides coverageOverrides;

  /// Which file of a server video plays, as the settings said when the viewer opened
  final VideoSourcePolicy videoSourcePolicy;

  /// Whether the right thumbstick of the viewer turns the other way, as the settings said when the viewer opened
  final bool reverseThumbstickTurn;

  /// Whether the flat screens of the viewer are drawn on the compositor with its filters (Sharper flat screens, on by
  /// default), as the settings said when the viewer opened
  final bool sharpFlatScreens;

  /// Whether the viewer starts the splat module of the headset (Gaussian splats, on by default), as the settings said
  /// when the viewer opened
  final bool gaussianSplats;

  /// How long each photo of the slideshow of a flat screen stays, in seconds, as the settings said when the viewer
  /// opened (Settings, Slideshow); 0 for the viewer's 5 s
  final int slideshowSeconds;

  /// The background and the transition of the photos of a flat screen (issue 19), as the settings said when the viewer
  /// opened
  final HeadsetSlideshowLook headsetLook;

  final StorageRepository _storage;
  final SphericalProbeService _probeService;
  final http.Client _gpanoClient;
  final VideoSourceService _videoSources;

  /// What the viewer opens for [asset]. A video plays from the copy on the device when there is one, like in the
  /// in-app player, else from the server, decodability first (see [VideoSourceService.serverSource]): the original or
  /// the server's transcoded stream, whichever the headset decodes, then as [videoSourcePolicy] says, or the file the
  /// user forced for this video in its details ([forcedSource]). The transcoded stream goes along as the fallback,
  /// which the viewer switches to by itself when its decoder check at the first frames refuses the original or the
  /// original cannot stream, only when the headset decodes it: an original that cannot stream is otherwise downloaded
  /// by the viewer. The notice of the choice and the refusal of a video nothing decodes are said in the headset. A photo opens from its original on the server, and an asset only on
  /// the device (no server, or not uploaded) from its file there, photo or video alike. [localPath] is the file of a
  /// media opened with "Open with" that is not in the library, which opens from there. Throws when there is no file
  /// to open.
  ///
  /// The headset shows each eye its own half of a 3D media, over the whole sphere or its front half (VR180): the
  /// coverage the user picked for the asset, else the layout and the coverage the file declares for a video (see
  /// [SphericalProbeService]), else guesses from the asset dimensions and name (see [resolveSphereView]), until the
  /// user picks others with the controls of the viewer. Like the phone viewer, a partial panorama stays mono whatever
  /// its aspect ratio, and covers what its GPano crop says: for a photo that looks 3D, the GPano crop the server copies
  /// into the preview's XMP tells, or for a photo only on the device the one in its file. The guess stands when that
  /// read fails.
  ///
  /// A raw dual fisheye photo opens stitched into a picture of the cache (see [RawImmersiveMedia.assetPhoto]), from
  /// its copy on the device when there is one, and a raw video with the rawProjection JSON of its plan (see
  /// [RawVideoResolver]), from the same file as any other video, but from the original on the server for two tracks of
  /// one file (the server transcodes one of them only); both are one picture over the whole sphere. A raw video that
  /// does not open throws a [RawVideoUnsupportedException].
  Future<ImmersiveRequest> resolve(BaseAsset asset, {String? localPath}) async {
    final raw = this.raw;
    final rawKind = raw?.kindOf(asset);
    if (raw != null && rawKind != null && !asset.isVideo) {
      return raw.assetPhoto(asset, localFile: await _rawPhotoFile(asset, localPath));
    }
    final remoteUrl = immersiveMediaUrl(asset);
    // A photo on the server opens from its original there
    final localId = asset.isVideo || remoteUrl == null ? asset.localId : null;
    // The viewer shows the unedited file: the guesses read its size, never the one the server gave the asset after an
    // edit, which a turn swaps
    final frame = uneditedFrameOf(asset, hasEditedFrame(asset) ? await _exifOf(asset) : null);
    SphereView view({Rect? gpanoCrop, SphericalProbe? probe}) => resolveSphereView(
      fileName: asset.name,
      width: frame.width,
      height: frame.height,
      gpanoCrop: gpanoCrop,
      probe: probe,
      chosenCoverage: coverageOverrides.get(asset),
    );
    // Only a photo that looks 3D needs its GPano crop
    final needsGPanoCrop = !asset.isVideo && view().layout != StereoLayout.mono;

    var localFile = localPath == null ? null : File(localPath);
    if (localFile == null && localId != null) {
      try {
        localFile = await _storage.getFileForAsset(localId);
      } catch (error) {
        _log.warning('Copy on the device of ${asset.name} unreadable: $error');
      }
    }
    // The immersive viewer reads file:// URIs too; a TIFF of the headset as a JPEG of it
    final url =
        (localFile == null ? null : await _tiffJpegUrl(asset, localFile)) ?? localFile?.uri.toString() ?? remoteUrl;
    if (url == null) {
      throw StateError('No file to open for ${asset.name}');
    }

    Rect? gpanoCrop;
    final remoteId = asset.remoteId;
    if (needsGPanoCrop && remoteUrl != null && remoteId != null) {
      final gpano = await fetchGPano(
        _gpanoClient,
        Uri.parse(getThumbnailUrlForRemoteId(remoteId, type: AssetMediaSize.preview, edited: false)),
      );
      gpanoCrop = gpano?.crop;
    } else if (needsGPanoCrop && localFile != null) {
      try {
        final tags = await readGPanoFile(localFile).timeout(const Duration(seconds: 5));
        gpanoCrop = tags?.crop;
      } catch (error) {
        _log.info('Could not read the GPano tags of ${asset.name}: $error');
      }
    }
    if (gpanoCrop != null && isPartialSphere(gpanoCrop)) {
      _log.fine('${asset.name} is a partial panorama, shown mono');
    }

    final probe = asset.isVideo ? await _probeService.probe(asset, localFile: localFile) : null;
    // A file on the headset plays as it is: only the server has a transcoded stream to choose
    var source = ChosenVideoSource(url: url);
    if (asset.isVideo && localFile == null && remoteId != null) {
      final videoId = _immersiveVideoId(asset, remoteId);
      // The words on the choice go to the headset: a message of the app would stay hidden behind the viewer, and a
      // media the viewer moves to from there would come without one. No fallback when the server has no transcoded
      // stream (its playback stream is then the original itself), nor one the headset cannot decode
      source = await _videoSources.serverSource(
        videoId: videoId,
        policy: videoSourcePolicy,
        probe: probe,
        probeOriginal: () async => probe,
        forced: forcedSource?.call(videoId),
        wantsFallback: true,
        width: frame.width,
        height: frame.height,
      );
    }

    final assetInputs = raw?.assetInputs;
    if (raw != null && assetInputs != null && rawKind != null && asset.isVideo) {
      final plan = await raw.resolver.resolve(
        kind: rawKind,
        input: assetInputs.input(asset, localFile: localFile, source: source, probe: probe),
        findSibling: assetInputs.siblings(asset, localFile: localFile, source: source),
      );
      return ImmersiveRequest(
        url: plan.url,
        headers: ApiService.getRequestHeaders(),
        isVideo: true,
        title: asset.name,
        view: raw360SphereView,
        fallbackUrl: plan.fallbackUrl,
        // A raw video of two tracks plays its original whatever was chosen: a word about the choice would be wrong
        sourceNotice: plan.url == source.url ? source.notice ?? source.copyBeyondDecoders : null,
        sourceRefusal: plan.url == source.url ? source.refusal : null,
        rawProjection: plan.toNativeJson(),
        rawPlan: plan,
      );
    }

    return ImmersiveRequest(
      url: source.url,
      headers: ApiService.getRequestHeaders(),
      isVideo: asset.isVideo,
      title: asset.name,
      view: view(gpanoCrop: gpanoCrop, probe: probe),
      fallbackUrl: source.fallbackUrl,
      sourceNotice: source.notice ?? source.copyBeyondDecoders,
      sourceRefusal: source.refusal,
    );
  }

  Future<ExifInfo?> _exifOf(BaseAsset asset) async {
    final exifOf = this.exifOf;
    if (exifOf == null) {
      return null;
    }
    try {
      return await exifOf(asset).timeout(const Duration(seconds: 2));
    } catch (error) {
      _log.info('No exif for the size of ${asset.name}: $error');
      return null;
    }
  }

  /// What the viewer opens for [asset], a photo of the stereo quad that [stereo] describes (an Apple spatial photo, a
  /// side by side photo, a photo for an AI relief, an ordinary photo on the big screen): its copy on the device when
  /// there is one, which saves downloading the original, else the original on the server with the headers of the
  /// session, and the stereoPair JSON, from which the viewer decodes both eyes and shows them on a flat quad. The
  /// sphere view is a plain mono one: the viewer shows no sphere for it. Throws when there is no file to open.
  Future<ImmersiveRequest> resolveStereoPhoto(BaseAsset asset, StereoPhotoRequest stereo) async {
    File? localFile;
    final remoteId = asset.remoteId;
    // A TIFF on Android: the headset decodes the JPEG of the server, not the file on the device
    final serverJpeg =
        remoteId != null && photoDecodePath(asset.name, fromServer: true) == PhotoDecodePath.serverPreview;
    final localId = serverJpeg ? null : asset.localId;
    if (localId != null) {
      try {
        localFile = await _storage.getFileForAsset(localId);
      } catch (error) {
        _log.warning('Copy on the device of ${asset.name} unreadable: $error');
      }
    }
    // The original as it was read for the pair, never an edit the server made of it: the offset of pitm is the one of
    // that file, an edited picture holds one view only, and the eyes of a side by side photo lie where the file put
    // them
    // An ordinary photo on the big screen shows as the asset viewer shows it, edited
    final edited = stereo is BigScreenStereoPhotoRequest;
    final url =
        (localFile == null ? null : await _tiffJpegUrl(asset, localFile)) ??
        localFile?.uri.toString() ??
        (remoteId == null ? null : serverPhotoUrl(asset, remoteId, edited: edited));
    if (url == null) {
      throw StateError('No file to open for ${asset.name}');
    }
    return ImmersiveRequest(
      url: url,
      headers: localFile == null ? ApiService.getRequestHeaders() : const {},
      isVideo: false,
      title: asset.name,
      view: stereoPhotoSphereView,
      stereoPair: stereo.toImmersiveJson(),
    );
  }

  /// What the viewer opens for [asset], a flat 3D video packed as [format]: the file [resolve] picks for the sphere
  /// (the copy on the headset, else the original on the server with its transcoded stream to fall back to, or the
  /// stream the settings chose), with the flat3d JSON, which puts it on the flat video screen of the viewer instead.
  /// [localPath] is the file of a media opened with "Open with". Throws when there is no file to open.
  Future<ImmersiveRequest> resolveFlatVideo(BaseAsset asset, FlatStereoFormat format, {String? localPath}) =>
      resolveFlatScreenVideo(asset, Flat3dRequest.ofName(format, asset.name).toJsonString(), localPath: localPath);

  /// What the viewer opens for [asset], a video of its flat video screen that [stereoPair] describes (the flat3d JSON
  /// of a flat 3D video, the bigScreen JSON of an ordinary one on the big screen): the file [resolve] picks for the
  /// sphere, with that JSON. [localPath] is the file of a media opened with "Open with". Throws when there is no file
  /// to open.
  Future<ImmersiveRequest> resolveFlatScreenVideo(BaseAsset asset, String stereoPair, {String? localPath}) async {
    final sphere = await resolve(asset, localPath: localPath);
    return ImmersiveRequest(
      url: sphere.url,
      headers: sphere.headers,
      isVideo: true,
      title: sphere.title,
      view: stereoPhotoSphereView,
      fallbackUrl: sphere.fallbackUrl,
      sourceNotice: sphere.sourceNotice,
      sourceRefusal: sphere.sourceRefusal,
      stereoPair: stereoPair,
    );
  }

  // The file of a raw photo to stitch: the one of "Open with", else the copy on the device, which saves downloading
  // the original; null to stitch the original on the server. Throws when there is neither.
  Future<File?> _rawPhotoFile(BaseAsset asset, String? localPath) async {
    if (localPath != null) {
      return File(localPath);
    }
    final localId = asset.localId;
    File? file;
    if (localId != null) {
      try {
        file = await _storage.getFileForAsset(localId);
      } catch (error) {
        _log.warning('Copy on the device of ${asset.name} unreadable: $error');
      }
    }
    if (file == null && asset.remoteId == null) {
      throw StateError('No file to open for ${asset.name}');
    }
    return file;
  }

  /// Opens [request] in the viewer as the opening [openingId], see [openImmersiveRequest]: a video from
  /// [startPosition], with [startNotice] once it plays
  Future<void> open(
    ImmersiveRequest request, {
    required int openingId,
    Duration startPosition = Duration.zero,
    String? startNotice,
  }) => openImmersiveRequest(
    api,
    request,
    stereoLabels: stereoLabels,
    openingId: openingId,
    startPosition: startPosition,
    reverseThumbstickTurn: reverseThumbstickTurn,
    sharpFlatScreens: sharpFlatScreens,
    gaussianSplats: gaussianSplats,
    watchMinDurationMs: watch?.minDurationMs ?? -1,
    startNotice: startNotice,
    stabilization: raw?.stabilization,
    slideshowSeconds: slideshowSeconds,
    headsetLook: headsetLook,
  );
}

/// Stops the in-app video player, then opens the asset in the immersive viewer (see [ImmersiveAssetResolver.resolve]),
/// a video from where the in-app player was when it stopped. A media opened with "Open with" that is not in the
/// library opens from its temporary copy. Throws when there is no file to open or the viewer does not open, the
/// in-app player then given back where and as it was.
///
/// The viewer then goes to the previous and next 360° assets of the timeline on its own (see
/// [TimelineImmersiveNavigator]); once it closes, the asset viewer shows the asset it showed last, and the in-app
/// player of a video takes it back where the viewer left it.
///
/// [onSourceNotice] is given what to tell the user about the file of a video, when there is something to tell: the
/// original plays although the headset cannot decode it, as the user asked. A switch to the transcoded stream is the
/// viewer's own, which tells it in the headset.
Future<void> openImmersiveViewer(
  WidgetRef ref,
  BaseAsset asset, {
  required Map<String, String> stereoLabels,
  void Function(VideoSourceNotice notice)? onSourceNotice,
  void Function(Future<void> done)? onTiffDecoding,
}) async {
  // Read before the first await: the viewer may be gone by then
  final resolver = ImmersiveAssetResolver.read(ref, stereoLabels: stereoLabels, onTiffDecoding: onTiffDecoding);
  final session = ref.read(immersiveSessionProvider);
  final timeline = ref.read(timelineServiceProvider);
  // The asset viewer of this route, which follows the immersive viewer once it closes
  final jump = ref.read(assetViewerJumpProvider);
  final player = asset.isVideo ? ref.read(videoPlayerProvider(asset.id).notifier) : null;
  // Opened with "Open with" and not in the library: its temporary copy (see AssetPage)
  final viewIntentPath = timeline.origin == TimelineOrigin.deepLink ? ref.read(viewIntentFilePathProvider) : null;
  final forced = ref.read(forcedPanoramaAssetsProvider);
  final localIds = ref.read(localPanoramaIdsProvider);
  final remoteAssets = ref.read(driftProvider).remoteAssetRepository;
  final index = timeline.getIndex(asset.heroTag) ?? jump.currentIndex;
  // The viewer carries on from where the in-app player is, unless it reached the end: read right before the player
  // stops, the video playing on until then
  final playback = asset.isVideo ? ref.read(videoPlayerProvider(asset.id)) : null;
  final inAppPosition = playback == null || playback.status == VideoPlaybackStatus.completed
      ? Duration.zero
      : playback.position;
  // A film the in-app player did not play yet starts where it was left, and says so (see ImmersiveWatch)
  final start = resolver.watch?.startFrom(
    inAppPosition,
    key: asset.isVideo ? WatchKey.ofAsset(asset) : null,
    duration: asset.durationMs == null ? null : asset.duration,
  );
  final startPosition = start?.position ?? inAppPosition;

  // Stopped before the slow steps (the copy on the device, the GPano tags, the probe of a video) rather than once the
  // viewer opens: the video would play on meanwhile, past where the viewer starts. Nothing plays or buffers behind the
  // immersive view, and the viewer lifts this when the app resumes.
  await player?.suspendForExternalPlayer();
  int? openingId;
  try {
    final request = await resolver.resolve(asset, localPath: viewIntentPath);
    final notice = request.sourceNotice;
    if (notice != null) {
      onSourceNotice?.call(notice);
    }
    final navigator = TimelineImmersiveNavigator(
      resolver: resolver,
      timeline: timeline,
      asset: asset,
      request: request,
      index: index,
      forced: forced,
      localIds: localIds,
      equirectangularRemoteIds: remoteAssets.equirectangularRemoteIds,
      jump: jump,
      player: player,
    );
    openingId = session.start(navigator);
    await resolver.open(request, openingId: openingId, startPosition: startPosition, startNotice: start?.notice);
  } catch (_) {
    if (openingId != null) {
      session.cancel(openingId);
    }
    // Nothing else would bring the viewer's player back. Stopped before the slow steps, the video goes on where and as
    // it was rather than from its start.
    if (player != null && playback != null) {
      final wasPlaying =
          playback.status == VideoPlaybackStatus.playing || playback.status == VideoPlaybackStatus.buffering;
      await player.resumeAfterExternalPlayerAt(playback.position, play: wasPlaying);
    }
    rethrow;
  }
}

/// What the stereo quad of the immersive viewer of the Meta Quest is asked to show (StereoPhotoKind on its side), as
/// the stereoPair JSON of ImmersiveApi.open: an Apple spatial photo ([HeicStereoPhotoRequest]), a flat photo holding
/// two eyes side by side ([SbsStereoPhotoRequest]), a flat photo whose right eye the headset makes from its
/// estimated depth ([DepthReliefStereoPhotoRequest]), or a photo that carries a 3D scene
/// ([VolumetricSceneStereoPhotoRequest]). A kind the viewer does not know shows the photo flat.
sealed class StereoPhotoRequest {
  const StereoPhotoRequest();

  const factory StereoPhotoRequest.heic(HeicStereoPair pair) = HeicStereoPhotoRequest;

  const factory StereoPhotoRequest.sbs(SbsPhotoRequest request) = SbsStereoPhotoRequest;

  const factory StereoPhotoRequest.relief(DepthReliefRequest request) = DepthReliefStereoPhotoRequest;

  const factory StereoPhotoRequest.scene(VolumetricSceneRequest request) = VolumetricSceneStereoPhotoRequest;

  const factory StereoPhotoRequest.flat3d(Flat3dRequest request) = Flat3dStereoPhotoRequest;

  const factory StereoPhotoRequest.bigScreen() = BigScreenStereoPhotoRequest;

  const factory StereoPhotoRequest.splat(GaussianSplatRequest request) = GaussianSplatStereoPhotoRequest;

  /// The stereoPair JSON of ImmersiveApi.open
  String toImmersiveJson();
}

/// A Gaussian splat file of another tool (lot S5): no quad, the viewer hands it to the splat module of the Meta Spatial
/// SDK on a Quest 3 or 3S, after reading its head again and reducing it to the count of the request
final class GaussianSplatStereoPhotoRequest extends StereoPhotoRequest {
  const GaussianSplatStereoPhotoRequest(this.request);

  final GaussianSplatRequest request;

  @override
  String toImmersiveJson() => request.toJsonString();
}

/// An Apple spatial photo, its two eyes in two items of its HEIF file
final class HeicStereoPhotoRequest extends StereoPhotoRequest {
  const HeicStereoPhotoRequest(this.pair);

  final HeicStereoPair pair;

  @override
  String toImmersiveJson() => pair.toImmersiveJson();
}

/// A flat photo holding two eyes side by side, ours or another tool's
final class SbsStereoPhotoRequest extends StereoPhotoRequest {
  const SbsStereoPhotoRequest(this.request);

  final SbsPhotoRequest request;

  @override
  String toImmersiveJson() => request.toJsonString();
}

/// A flat photo whose relief the headset estimates
final class DepthReliefStereoPhotoRequest extends StereoPhotoRequest {
  const DepthReliefStereoPhotoRequest(this.request);

  final DepthReliefRequest request;

  @override
  String toImmersiveJson() => request.toJsonString();
}

/// A flat 3D photo told by its file name, its two eyes one above the other (see stackedPhotoFormatOf)
final class Flat3dStereoPhotoRequest extends StereoPhotoRequest {
  const Flat3dStereoPhotoRequest(this.request);

  final Flat3dRequest request;

  @override
  String toImmersiveJson() => request.toJsonString();
}

/// An ordinary photo opened with View on a big screen: one picture, whole, on the quad (see BigScreenRequest)
final class BigScreenStereoPhotoRequest extends StereoPhotoRequest {
  const BigScreenStereoPhotoRequest();

  @override
  String toImmersiveJson() => const BigScreenRequest().toJsonString();
}

/// A photo that carries a 3D scene, as the packet at the head of its file asks for it (SceneXmp.request): the viewer
/// reads the packet again, which wins over this JSON, then the scene at the end of the file
final class VolumetricSceneStereoPhotoRequest extends StereoPhotoRequest {
  const VolumetricSceneStereoPhotoRequest(this.request);

  final VolumetricSceneRequest request;

  @override
  String toImmersiveJson() => request.toJsonString();
}

/// The sphere view of a photo of the stereo quad: the viewer shows it on a flat quad, the layout and the coverage tell
/// it nothing
const SphereView stereoPhotoSphereView = (
  layout: StereoLayout.mono,
  coverage: SphereCoverage.full,
  coverageGuess: SphereCoverage.full,
);

/// Makes the navigator of a photo of the stereo quad once the viewer is about to open it with [request] (see
/// [openStereoPhotoViewer]), reading nothing more from the providers: what it needs was read before the first await
typedef StereoPhotoNavigatorBuilder =
    ImmersiveNavigator Function(ImmersiveAssetResolver resolver, ImmersiveRequest request);

/// Opens [asset] in the immersive viewer in stereo photo mode, as [stereo] describes it (an Apple spatial photo, a
/// side by side photo, a photo for an AI relief, an ordinary photo on the big screen, see
/// [ImmersiveAssetResolver.resolveStereoPhoto]), the controls labelled with [stereoLabels]. With [navigator], previous
/// and next lead from there to the other photos of the timeline (FlatScreenImmersiveNavigator, issue 19); without
/// one, the viewer answers that there is none. Throws when there is no file to open or the viewer does not open.
Future<void> openStereoPhotoViewer(
  WidgetRef ref,
  BaseAsset asset,
  StereoPhotoRequest stereo, {
  required Map<String, String> stereoLabels,
  StereoPhotoNavigatorBuilder? navigator,
}) async {
  // Read before the first await: the viewer may be gone by then
  final resolver = ImmersiveAssetResolver.read(ref, stereoLabels: stereoLabels);
  final session = ref.read(immersiveSessionProvider);
  final request = await resolver.resolveStereoPhoto(asset, stereo);
  final openingId = session.start(navigator?.call(resolver, request));
  try {
    await resolver.open(request, openingId: openingId);
  } catch (_) {
    session.cancel(openingId);
    rethrow;
  }
}

/// Stops the in-app video player, then opens [asset], a flat 3D video packed as [format], on the flat video screen of
/// the immersive viewer (see [ImmersiveAssetResolver.resolveFlatVideo]), from where the in-app player was when it
/// stopped, the controls labelled with [stereoLabels] (see stereoPhotoViewerLabels). It plays on its own there, with no
/// previous or next; once the viewer closes, the in-app player takes it back where the viewer left it (see
/// [SingleVideoImmersiveNavigator]). [onSourceNotice] is given what to tell the user about the file chosen, as for
/// [openImmersiveViewer]. Throws when there is no file to open or the viewer does not open, the in-app player then
/// given back where and as it was.
Future<void> openFlatVideoViewer(
  WidgetRef ref,
  BaseAsset asset,
  FlatStereoFormat format, {
  required Map<String, String> stereoLabels,
  void Function(VideoSourceNotice notice)? onSourceNotice,
}) => _openFlatScreenVideo(
  ref,
  asset,
  Flat3dRequest.ofName(format, asset.name).toJsonString(),
  stereoLabels: stereoLabels,
  onSourceNotice: onSourceNotice,
);

/// Opens [asset], an ordinary photo, whole on the big screen of the immersive viewer of a Meta Quest (see
/// BigScreenRequest), as the asset viewer shows it: its copy on the device, else its original on the server, edited
/// (see [ImmersiveAssetResolver.resolveStereoPhoto]), the controls labelled with [stereoLabels] (see
/// stereoPhotoViewerLabels); previous and next with [navigator], as for [openStereoPhotoViewer]. Throws when there is
/// no file to open or the viewer does not open.
Future<void> openBigScreenPhoto(
  WidgetRef ref,
  BaseAsset asset, {
  required Map<String, String> stereoLabels,
  StereoPhotoNavigatorBuilder? navigator,
}) => openStereoPhotoViewer(
  ref,
  asset,
  const StereoPhotoRequest.bigScreen(),
  stereoLabels: stereoLabels,
  navigator: navigator,
);

/// Stops the in-app video player, then opens [asset], an ordinary video, whole on the big screen of the immersive
/// viewer of a Meta Quest (see BigScreenRequest), from where the in-app player was when it stopped, as for
/// [openFlatVideoViewer]: it plays on its own there, and once the viewer closes the in-app player takes it back where
/// the viewer left it.
Future<void> openBigScreenVideo(
  WidgetRef ref,
  BaseAsset asset, {
  required Map<String, String> stereoLabels,
  void Function(VideoSourceNotice notice)? onSourceNotice,
}) => _openFlatScreenVideo(
  ref,
  asset,
  const BigScreenRequest().toJsonString(),
  stereoLabels: stereoLabels,
  onSourceNotice: onSourceNotice,
);

/// [openFlatVideoViewer] and [openBigScreenVideo]: [asset] on the flat video screen with [stereoPair]
Future<void> _openFlatScreenVideo(
  WidgetRef ref,
  BaseAsset asset,
  String stereoPair, {
  required Map<String, String> stereoLabels,
  void Function(VideoSourceNotice notice)? onSourceNotice,
}) async {
  // Read before the first await: the viewer may be gone by then
  final resolver = ImmersiveAssetResolver.read(ref, stereoLabels: stereoLabels);
  final session = ref.read(immersiveSessionProvider);
  final timeline = ref.read(timelineServiceProvider);
  final player = ref.read(videoPlayerProvider(asset.id).notifier);
  // Opened with "Open with" and not in the library: its temporary copy (see AssetPage)
  final viewIntentPath = timeline.origin == TimelineOrigin.deepLink ? ref.read(viewIntentFilePathProvider) : null;
  // The viewer carries on from where the in-app player is, unless it reached the end; a film the in-app player did not
  // play yet starts where it was left
  final playback = ref.read(videoPlayerProvider(asset.id));
  final startPosition = playback.status == VideoPlaybackStatus.completed ? Duration.zero : playback.position;
  final watchKey = WatchKey.ofAsset(asset);
  final start = resolver.watch?.startFrom(
    startPosition,
    key: watchKey,
    duration: asset.durationMs == null ? null : asset.duration,
  );

  // Stopped before the slow steps (the copy on the device, the probe of the video), as for the sphere
  await player.suspendForExternalPlayer();
  int? openingId;
  try {
    final request = await resolver.resolveFlatScreenVideo(asset, stereoPair, localPath: viewIntentPath);
    final notice = request.sourceNotice;
    if (notice != null) {
      onSourceNotice?.call(notice);
    }
    openingId = session.start(
      SingleVideoImmersiveNavigator(request: request, player: player, watch: resolver.watch, watchKey: watchKey),
    );
    await resolver.open(
      request,
      openingId: openingId,
      startPosition: start?.position ?? startPosition,
      startNotice: start?.notice,
    );
  } catch (_) {
    if (openingId != null) {
      session.cancel(openingId);
    }
    final wasPlaying =
        playback.status == VideoPlaybackStatus.playing || playback.status == VideoPlaybackStatus.buffering;
    await player.resumeAfterExternalPlayerAt(playback.position, play: wasPlaying);
    rethrow;
  }
}

/// The navigator of a video the immersive viewer plays on its own (a flat 3D video, see [openFlatVideoViewer]): no
/// previous or next, which the viewer does not ask for anyway, and once it closes on [request], [player], the page's
/// own player of that video, takes it back where the viewer left it, paused, as after the sphere.
class SingleVideoImmersiveNavigator implements ImmersiveNavigator {
  SingleVideoImmersiveNavigator({required this.request, this.player, this.watch, this.watchKey});

  /// What the viewer opened
  final ImmersiveRequest request;

  /// The page's own player of the video, null when there is none to give it back to
  final VideoPlayerNotifier? player;

  /// Where the progress of the film goes, under [watchKey] (see ImmersiveWatch); null to keep nothing
  final ImmersiveWatch? watch;
  final WatchKey? watchKey;

  @override
  Future<bool> showAdjacent(ImmersiveAdjacentRequest adjacent) async => false;

  @override
  void onProgress(String url, int positionMs, int durationMs) {
    if (request.isShownAt(url)) {
      watch?.record(watchKey, positionMs, durationMs);
    }
  }

  @override
  void onClosed(String url, ImmersiveStereoLayout stereoLayout, ImmersiveSphereCoverage coverage, int positionMs) {
    final player = this.player;
    if (!request.isShownAt(url) || player == null || !player.mounted) {
      _log.info('The immersive viewer closed on a media this navigator did not show');
      return;
    }
    // Paused: the user is back in the app, and the video waits for them where they left it
    unawaited(player.resumeAfterExternalPlayerAt(Duration(milliseconds: math.max(0, positionMs)), play: false));
  }
}

/// Opens [request] in the immersive viewer, like [openImmersiveViewer] for a media that is no asset: a file of a
/// network share, streamed through the local media bridge for example. Its layout and coverage are what the viewer
/// opens with (see [resolveSphereView]), and [stereoLabels] label its controls (see [sphereViewerLabels]); the user can
/// change them there, and nothing is remembered. A video starts at [startPosition].
///
/// [navigator] goes to the previous and next media, and takes the closing of the viewer (see
/// [FolderImmersiveNavigator]); without one, the viewer has no previous or next.
///
/// Meanwhile [player], the page's own player for a video, is stopped (see
/// [VideoPlayerNotifier.suspendForExternalPlayer]): the page lifts this when the app resumes. A failure to open gives
/// it back right away, and is rethrown.
Future<void> openImmersiveUrl(
  WidgetRef ref, {
  required ImmersiveRequest request,
  required Map<String, String> stereoLabels,
  Duration startPosition = Duration.zero,
  String? startNotice,
  VideoPlayerNotifier? player,
  ImmersiveNavigator? navigator,
}) async {
  // Read before the first await: the page may be gone by then
  final api = ref.read(immersiveApiProvider);
  final session = ref.read(immersiveSessionProvider);
  final watchMinDurationMs = ref.read(watchRuleProvider).minDurationMs;
  final reverseThumbstickTurn = ref.read(appConfigProvider).viewer.reverseThumbstickTurn;
  final sharpFlatScreens = ref.read(appConfigProvider).viewer.sharpFlatScreens;
  final gaussianSplats = ref.read(appConfigProvider).viewer.gaussianSplats;
  final headsetLook = ref.read(appConfigProvider).viewer.headsetLook;
  // The photos of a share on the flat screen play their slideshow at the app's pace, as those of the library
  final slideshowSeconds = ref.read(appConfigProvider).slideshow.duration;
  final stabilization = ImmersiveStabilization.read(ref);
  await player?.suspendForExternalPlayer();
  final openingId = session.start(navigator);
  try {
    await openImmersiveRequest(
      api,
      request,
      stereoLabels: stereoLabels,
      openingId: openingId,
      startPosition: startPosition,
      reverseThumbstickTurn: reverseThumbstickTurn,
      sharpFlatScreens: sharpFlatScreens,
      gaussianSplats: gaussianSplats,
      watchMinDurationMs: watchMinDurationMs,
      startNotice: startNotice,
      stabilization: stabilization,
      slideshowSeconds: slideshowSeconds,
      headsetLook: headsetLook,
    );
  } catch (_) {
    session.cancel(openingId);
    await player?.resumeAfterExternalPlayer();
    rethrow;
  }
}

/// Where a navigator of the immersive viewer stands in the timeline of the asset viewer it was opened from (see
/// [TimelineImmersiveNavigator] and FlatScreenImmersiveNavigator): it finds an asset again, loads the assets a search
/// goes through, and brings the asset viewer ([jump]) to the asset the viewer showed last once it closes.
///
/// The search reads the very timeline of the asset viewer, whose buffer the pages of the asset viewer are built from:
/// that buffer is loaded around the page on screen again after each search, and once the viewer closes (see
/// [AssetViewerJump]).
class TimelineCursor {
  TimelineCursor(this.timeline, {this.jump});

  // Assets on each side of its last known index loaded to find an asset again, which a sync may have moved by a few
  static const _locateMargin = 16;

  final TimelineService timeline;
  final AssetViewerJump? jump;

  /// The index of [asset] in the timeline now, last found at [known]: the timeline may have moved since, after a
  /// sync. Found by what it is, around its last known index; that index when it is no longer found there, null when
  /// it never was.
  Future<int?> locate(BaseAsset asset, int? known) async {
    final total = timeline.totalAssets;
    var start = 0;
    var count = 0;
    if (known != null && total > 0) {
      // The timeline holds a part of its assets at a time, which getIndex looks in: that part goes around the index
      start = math.max(0, math.min(known, total - 1) - _locateMargin);
      count = math.min(2 * _locateMargin + 1, total - start);
      try {
        await timeline.loadAssets(start, count);
      } catch (error) {
        _log.fine('Could not load the timeline around $known: $error');
        count = 0;
      }
    }
    final tagged = timeline.getIndex(asset.heroTag);
    if (tagged != null) {
      return tagged;
    }
    // The hero tag changes once the copy on the device of an asset is known, or once it is uploaded
    for (var index = start; index < start + count; index++) {
      if (timeline.getAssetSafe(index)?.refersToSameAsset(asset) ?? false) {
        return index;
      }
    }
    return known;
  }

  /// The assets from [start] on, [count] of them at most, for [findAdjacentImmersive]
  Future<List<BaseAsset?>> lookup(int start, int count) async {
    try {
      return await timeline.loadAssets(start, count);
    } catch (error) {
      // The timeline changed under the search, after a sync or a deletion: what is left of the range, one by one
      _log.fine('Could not load the assets $start to ${start + count - 1} at once: $error');
      return [for (var index = start; index < start + count; index++) await timeline.getAssetAsync(index)];
    }
  }

  /// The asset viewer shows [asset], last found at [known], where it is in the timeline now. It stays where it is when
  /// [asset] is not found there or cannot be shown, with the timeline loaded around its page again all the same (see
  /// [AssetViewerJump.jumpTo]): the searches and [locate] left the buffer of the timeline elsewhere, where the page
  /// on screen would find no asset to show.
  Future<void> follow(BaseAsset asset, int? known) async {
    final jump = this.jump;
    if (jump == null) {
      return;
    }
    int? index;
    try {
      index = await locate(asset, known);
    } catch (error, stackTrace) {
      _log.warning('Could not find ${asset.name} in its timeline again', error, stackTrace);
    }
    if (index == null) {
      return recenter();
    }
    try {
      await jump.jumpTo(index);
    } catch (error, stackTrace) {
      _log.warning('Could not show ${asset.name} in the asset viewer', error, stackTrace);
      await recenter();
    }
  }

  /// The buffer of the timeline around the page of the asset viewer again
  Future<void> recenter() async {
    try {
      await jump?.recenter();
    } catch (error, stackTrace) {
      _log.warning('Could not load the timeline around the asset viewer again', error, stackTrace);
    }
  }
}

/// An asset the immersive viewer shows: what it opened it with, its index in the timeline when last found there (null
/// when unknown), and the coverage the viewer shows it with as far as this app knows, the one it opened with until a
/// correction of the user is remembered
typedef _ShownAsset = ({BaseAsset asset, ImmersiveRequest request, int? index, SphereCoverage coverage});

/// Previous and next among the assets of a timeline, for the immersive viewer opened from the asset viewer (see
/// [openImmersiveViewer]). It skips the assets the viewer would not show as 360° (see [isImmersiveCandidate]): any
/// asset of the 360° timeline; elsewhere those the user chose to view as 360°, those whose file on the device declares
/// it ([forced] and [localIds], as they were when the viewer opened), and those the server flags (looked up with
/// [equirectangularRemoteIds], a chunk at a time).
///
/// The coverage the user picked in the viewer for an asset is remembered (see [SphereCoverageOverrides.remember]) when
/// the viewer moves on from it and when it closes on it. Once it closes, the asset viewer ([jump]) shows the asset it
/// showed last, and when that is the asset it opened on, a video, [player], the in-app player of that video, takes it
/// back where the viewer left it. Assets are told apart by what they are, the timeline moving under the viewer as
/// the app syncs.
///
/// The search reads the very timeline of the asset viewer, whose buffer the pages of the asset viewer are built from:
/// that buffer is loaded around the page on screen again after each search, and once the viewer closes (see
/// [AssetViewerJump]). A timeline of its own for the search would leave that buffer alone, but TimelineService keeps
/// its query to itself, and a second one would watch the buckets of the timeline in the database and load its first
/// assets for nothing.
class TimelineImmersiveNavigator implements ImmersiveNavigator {
  TimelineImmersiveNavigator({
    required this._resolver,
    required TimelineService timeline,
    required BaseAsset asset,
    required ImmersiveRequest request,
    required int? index,
    required this._forced,
    required this._localIds,
    required this._equirectangularRemoteIds,
    AssetViewerJump? jump,
    this._player,
  }) : _cursor = TimelineCursor(timeline, jump: jump),
       _start = (asset: asset, request: request, index: index, coverage: request.view.coverage),
       _current = (asset: asset, request: request, index: index, coverage: request.view.coverage);

  final ImmersiveAssetResolver _resolver;
  final TimelineCursor _cursor;
  final Set<String> _forced;
  final Set<String> _localIds;
  final Future<Set<String>> Function(Iterable<String> remoteIds) _equirectangularRemoteIds;
  final VideoPlayerNotifier? _player;

  TimelineService get _timeline => _cursor.timeline;
  final _ShownAsset _start;
  _ShownAsset _current;
  // The asset shown before the current one, see [_shownAt]
  _ShownAsset? _previous;
  // The raw videos found not to open while this viewer is open (the other file of a pair missing, a layout this device
  // does not play), by asset key: the searches skip them without resolving them again
  final _unplayable = <String>{};

  /// The asset the viewer shows, as far as this navigator knows
  BaseAsset get currentAsset => _current.asset;

  bool get _all360 => _timeline.origin == TimelineOrigin.panorama360;

  @override
  Future<bool> showAdjacent(ImmersiveAdjacentRequest request) async {
    // The coverage the user picked for the asset shown is kept before moving on: the viewer only reports what it shows
    // when it closes, on another asset by then. It counts as what the asset shows with from now on, so that taking it
    // back to the guess later forgets it.
    final coverage = sphereCoverageOfImmersive(request.coverage);
    final shown = _current;
    unawaited(_remember(shown, coverage));
    _current = (asset: shown.asset, request: shown.request, index: shown.index, coverage: coverage);
    try {
      return await _showAdjacent(request);
    } finally {
      // Found or not, the search left the buffer of the timeline where it looked
      unawaited(_cursor.recenter());
    }
  }

  Future<bool> _showAdjacent(ImmersiveAdjacentRequest request) async {
    final shownIndex = await _cursor.locate(_current.asset, _current.index);
    if (shownIndex == null) {
      _log.info('${_current.asset.name} is not found in its timeline: no previous or next');
      return false;
    }
    var from = shownIndex;
    var budget = immersiveTimelineSearchLimit;
    while (budget > 0 && !request.isCancelled) {
      final found = await findAdjacentImmersive<BaseAsset>(
        index: from,
        step: request.step,
        length: _timeline.totalAssets,
        lookup: _cursor.lookup,
        isCapable: _areCapable,
        limit: budget,
        isCancelled: () => request.isCancelled,
      );
      if (found == null) {
        return false;
      }
      budget -= (found.index - from).abs();
      from = found.index;
      final ImmersiveRequest resolved;
      try {
        resolved = await _resolver.resolve(found.item);
      } on RawVideoUnsupportedException catch (error) {
        // No message in the headset: the search goes on in the same direction, and leaves it out from now on
        _log.info('Skipping ${found.item.name} in the immersive viewer: $error');
        _unplayable.add(spatialLayoutKey(found.item));
        continue;
      } catch (error) {
        // An asset without a file to open, a copy on the device gone for example: the next one may do
        _log.warning('Skipping ${found.item.name} in the immersive viewer: $error');
        continue;
      }
      // A film starts where it was left (see ImmersiveWatch)
      final watch = _resolver.watch;
      final item = found.item;
      final start = item.isVideo
          ? watch?.startOf(WatchKey.ofAsset(item), duration: item.durationMs == null ? null : item.duration)
          : null;
      final shown = await request.show(
        (requestId) => showImmersiveRequest(
          _resolver.api,
          requestId,
          resolved,
          startPosition: start ?? Duration.zero,
          startNotice: start == null ? null : watch?.noticeOf(start),
          stabilization: _resolver.raw?.stabilization,
        ),
      );
      if (shown) {
        // Only once the viewer said it shows it: what it reports on closing goes to the asset it shows
        _previous = _current;
        _current = (asset: found.item, request: resolved, index: found.index, coverage: resolved.view.coverage);
      }
      return shown;
    }
    return false;
  }

  Future<List<bool>> _areCapable(List<BaseAsset> assets) async {
    // A raw file is shown stitched, unless it was found not to open
    bool isCapable(BaseAsset asset, [Set<String> equirectangularIds = const {}]) =>
        !_unplayable.contains(spatialLayoutKey(asset)) &&
        (isImmersiveCandidate(
              asset,
              all360: _all360,
              forced: _forced,
              localIds: _localIds,
              equirectangularIds: equirectangularIds,
            ) ||
            _resolver.raw?.kindOf(asset) != null);

    // Only the assets that nothing at hand tells are asked to the database, all at once
    final remoteIds = {
      for (final asset in assets)
        if ((asset.isImage || asset.isVideo) && !isCapable(asset)) ?asset.remoteId,
    };
    var flagged = const <String>{};
    if (remoteIds.isNotEmpty) {
      try {
        flagged = await _equirectangularRemoteIds(remoteIds);
      } catch (error, stackTrace) {
        _log.warning('Could not tell which assets the server flags as 360°', error, stackTrace);
      }
    }
    return [for (final asset in assets) isCapable(asset, flagged)];
  }

  @override
  void onProgress(String url, int positionMs, int durationMs) {
    final shown = _shownAt(url);
    if (shown != null && shown.asset.isVideo) {
      _resolver.watch?.record(WatchKey.ofAsset(shown.asset), positionMs, durationMs);
    }
  }

  @override
  void onClosed(String url, ImmersiveStereoLayout stereoLayout, ImmersiveSphereCoverage coverage, int positionMs) {
    final shown = _shownAt(url);
    if (shown == null) {
      // Nothing is attributed to an asset the viewer may not have shown
      _log.info('The immersive viewer closed on a media this navigator did not show');
      unawaited(_cursor.recenter());
      return;
    }
    // Like the native 360° player, the layout is not remembered: the guess comes again, or what the file declares
    unawaited(_remember(shown, sphereCoverageOfImmersive(coverage)));
    final player = _player;
    if (shown.asset.refersToSameAsset(_start.asset) && shown.asset.isVideo && player != null && player.mounted) {
      // Paused: the user is back in the app, and the video waits for them where they left it
      unawaited(player.resumeAfterExternalPlayerAt(Duration(milliseconds: math.max(0, positionMs)), play: false));
    }
    unawaited(_cursor.follow(shown.asset, shown.index));
  }

  /// The asset shown at [url]: the current one, else the one before it or the one the viewer opened on, which it may
  /// report when it closed as Flutter moved on; null for none of them. A video the viewer switched to its transcoded
  /// stream is reported at that stream.
  _ShownAsset? _shownAt(String url) {
    for (final shown in [_current, ?_previous, _start]) {
      if (shown.request.isShownAt(url)) {
        return shown;
      }
    }
    return null;
  }

  Future<void> _remember(_ShownAsset shown, SphereCoverage coverage) async {
    try {
      await _resolver.coverageOverrides.remember(
        shown.asset,
        coverage,
        opened: shown.coverage,
        guess: shown.request.view.coverageGuess,
      );
    } catch (error, stackTrace) {
      _log.warning('Could not remember the coverage $coverage', error, stackTrace);
    }
  }
}

/// A photo or a video of a share folder, and the media bridge URL the immersive viewer reads it from
typedef ImmersiveFolderItem = ({NetworkEntry entry, Uri url});

/// Previous and next among the photos and videos of a share folder, [items] in the order the browser lists them, for
/// the immersive viewer opened with [request] on the one at [index], from a network page (see [openImmersiveUrl]).
///
/// It skips the files that declare no 360° projection (see [NetworkMediaService.detect]), except the one it opened on:
/// the user chose to view that one as 360° whatever it declares, and it shows again as it opened, with what the page
/// guessed from its frame size. What a file declares is read once: the files the browser or an earlier search read
/// answer from memory, the others are read through the media bridge with [client], one by one, for [fileTimeout] at
/// most each.
///
/// Nothing the user picks in the viewer is remembered, as on the pages. When the viewer closes on the video it opened
/// on, [player], the page's player, takes it back where the viewer left it.
///
/// A raw file found on the way is shown stitched or with the rawProjection JSON of its plan (see
/// [RawImmersiveMedia.sharedMedia]), read through the media bridge, the other file of a split pair looked for in the
/// folder ([connections] lists it when the items do not hold it); without [raw], such files are skipped, and so are
/// the raw videos that would not open (see [rawVideoLikelyPlayable]) or that did not open once.
class FolderImmersiveNavigator implements ImmersiveNavigator {
  FolderImmersiveNavigator({
    required this._api,
    required this._service,
    required this._client,
    required List<ImmersiveFolderItem> items,
    required int index,
    required ImmersiveRequest request,
    this._player,
    this.fileTimeout = immersiveFolderFileTimeout,
    this._raw,
    this._connections,
    this._tiffJpegs,
    this._watch,
  }) : _items = List.unmodifiable(items),
       _start = index,
       _startRequest = request,
       _index = index;

  /// Reads the services from the providers. Call it before the first await of an opener: the page may be gone after.
  factory FolderImmersiveNavigator.read(
    WidgetRef ref, {
    required List<ImmersiveFolderItem> items,
    required int index,
    required ImmersiveRequest request,
    VideoPlayerNotifier? player,
  }) => FolderImmersiveNavigator(
    api: ref.read(immersiveApiProvider),
    service: ref.read(networkMediaServiceProvider),
    client: ref.read(networkBridgeClientProvider),
    items: items,
    index: index,
    request: request,
    player: player,
    raw: RawImmersiveMedia.read(ref, forAssets: false),
    connections: ref.read(networkConnectionsProvider),
    tiffJpegs: ref.read(tiffJpegCacheProvider),
    watch: readImmersiveWatch(ref),
  );

  /// Longest wait for what a file declares, see [immersiveFolderFileTimeout]
  final Duration fileTimeout;

  final ImmersiveApi _api;
  final NetworkMediaService _service;
  final http.Client _client;
  final List<ImmersiveFolderItem> _items;
  final int _start;
  final ImmersiveRequest _startRequest;
  final VideoPlayerNotifier? _player;
  final RawImmersiveMedia? _raw;
  final NetworkConnections? _connections;
  final ImmersiveWatch? _watch;

  /// Where the JPEGs of the TIFFs of the folder are made, on a device whose viewer decodes no TIFF (see
  /// shareTiffJpegUrl); null to open them as they are
  final TiffJpegCache? _tiffJpegs;
  int _index;
  // The file shown before the current one, see [_indexAt]
  int? _previous;
  // The URLs the viewer was given for the files it showed, which for a raw photo is its stitched picture
  final _shownUrls = <int, String>{};
  // The raw videos found not to open while this viewer is open, by index: [rawVideoLikelyPlayable] lets through some
  // that the resolver refuses (tracks it does not read as two lenses), which the searches then skip without resolving
  // them again
  final _unplayable = <int>{};

  /// The file the viewer shows, as far as this navigator knows
  NetworkEntry get currentEntry => _items[_index].entry;

  @override
  Future<bool> showAdjacent(ImmersiveAdjacentRequest request) async {
    // What the files declare, kept from the search for the one it finds
    final infos = <int, NetworkMediaInfo>{};
    var from = _index;
    var budget = immersiveFolderSearchLimit;
    while (budget > 0 && !request.isCancelled) {
      final found = await findAdjacentImmersiveInFolder<int>(
        items: [for (var index = 0; index < _items.length; index++) index],
        index: from,
        step: request.step,
        isCapable: (index) async {
          if (index == _start) {
            return true;
          }
          if (_unplayable.contains(index)) {
            return false;
          }
          final info = await _detect(_items[index], request);
          if (info != null) {
            infos[index] = info;
          }
          return info != null && info.is360 && _mayShow(_items[index].entry, info);
        },
        limit: budget,
        isCancelled: () => request.isCancelled,
      );
      if (found == null) {
        return false;
      }
      budget -= (found.index - from).abs();
      from = found.index;
      final ImmersiveRequest shownRequest;
      try {
        shownRequest = found.index == _start
            ? _startRequest
            : await _requestFor(_items[found.index], infos[found.index] ?? const NetworkMediaInfo());
      } on RawVideoUnsupportedException catch (error) {
        // No message in the headset: the search goes on in the same direction, and leaves it out from now on
        _log.info('Skipping ${_items[found.index].entry.name} in the immersive viewer: $error');
        _unplayable.add(found.index);
        continue;
      } on TiffDecodeException catch (error) {
        // A TIFF this device cannot decode: passed over as a raw video that would not open
        _log.info('Skipping the TIFF ${_items[found.index].entry.name} in the immersive viewer: $error');
        _unplayable.add(found.index);
        continue;
      } catch (error, stackTrace) {
        _log.warning('Could not prepare ${_items[found.index].entry.name} for the immersive viewer', error, stackTrace);
        return false;
      }
      // A film starts where it was left (see ImmersiveWatch)
      final entry = _items[found.index].entry;
      final start = entry.isVideo ? _watch?.startOf(WatchKey.ofEntry(entry), duration: _durationOf(entry)) : null;
      final shown = await request.show(
        (requestId) => showImmersiveRequest(
          _api,
          requestId,
          shownRequest,
          startPosition: start ?? Duration.zero,
          startNotice: start == null ? null : _watch?.noticeOf(start),
          stabilization: _raw?.stabilization,
        ),
      );
      if (shown) {
        // Only once the viewer said it shows it: what it reports on closing goes to the file it shows
        _previous = _index;
        _index = found.index;
        _shownUrls[found.index] = shownRequest.url;
      }
      return shown;
    }
    return false;
  }

  // Whether the viewer may show [entry], which declares [info] and is 360°: any file but a raw one this navigator cannot
  // stitch, or a raw video that would not open (the other file of its pair is not in the folder, two streams the
  // players do not play)
  bool _mayShow(NetworkEntry entry, NetworkMediaInfo info) {
    final kind = info.rawKind;
    final raw = _raw;
    if (kind == null) {
      return true;
    }
    return raw != null &&
        rawVideoLikelyPlayable(
          kind: kind,
          name: entry.name,
          probe: info.probe,
          folderNames: _folderNames,
          support: raw.resolver.support,
        );
  }

  // The names of the files of the folder, lower case, for the other files of split pairs
  late final Set<String> _folderNames = {for (final item in _items) item.entry.name.toLowerCase()};

  // What the viewer opens for [item], which declares [info]: a raw file stitched or with its rawProjection JSON
  Future<ImmersiveRequest> _requestFor(ImmersiveFolderItem item, NetworkMediaInfo info) async {
    final raw = _raw;
    if (raw == null || info.rawKind == null) {
      // A TIFF of the folder, on a viewer that decodes none, from a JPEG of it made in the cache, as the first photo
      final jpegs = _tiffJpegs;
      final jpeg = jpegs == null || item.entry.isVideo
          ? null
          : await shareTiffJpegUrl(jpegs, _client, url: item.url, entry: item.entry);
      final request = folderImmersiveRequest(item, info);
      return jpeg == null
          ? request
          : ImmersiveRequest(url: jpeg, isVideo: false, title: request.title, view: request.view);
    }
    return raw.sharedMedia(
      item.entry,
      item.url,
      read: httpRangeReader(_client, item.url),
      probe: info.probe,
      siblings: shareSiblingFinder(
        entry: item.entry,
        folder: _items,
        connections: _connections,
        bridgeClient: _client,
        media: _service,
      ),
    );
  }

  /// What [item] declares, null when that is unknown
  Future<NetworkMediaInfo?> _detect(ImmersiveFolderItem item, ImmersiveAdjacentRequest request) async {
    // Read already, by the browser or an earlier search: what was found stands without reading the file again, a quick
    // read of a video that found nothing included (the head of its moov box tells for nearly every file, see
    // NetworkMediaService.quickMoovLength), so that the files known flat cost nothing
    final known = _service.cached(item.entry);
    if (known != null || request.isCancelled) {
      return known;
    }
    try {
      // Through the media bridge, like the pages read their file
      return await _service
          .detect(item.entry, httpRangeReader(_client, item.url), thorough: true, isWanted: () => !request.isCancelled)
          .timeout(fileTimeout);
    } on TimeoutException {
      // Skipped: the read goes on, and what it finds is kept for the next search
      _log.info('${item.entry.name} took too long to read, skipped');
      return null;
    }
  }

  /// The duration a media server tells for [entry], null when it tells none
  static Duration? _durationOf(NetworkEntry entry) {
    final durationMs = entry.durationMs;
    return durationMs == null ? null : Duration(milliseconds: durationMs);
  }

  @override
  void onProgress(String url, int positionMs, int durationMs) {
    final index = _indexAt(url);
    final entry = index == null ? null : _items[index].entry;
    if (entry != null && entry.isVideo) {
      _watch?.record(WatchKey.ofEntry(entry), positionMs, durationMs);
    }
  }

  @override
  void onClosed(String url, ImmersiveStereoLayout stereoLayout, ImmersiveSphereCoverage coverage, int positionMs) {
    final index = _indexAt(url);
    if (index == null) {
      _log.info('The immersive viewer closed on a media this navigator did not show');
      return;
    }
    final player = _player;
    if (index == _start && _items[index].entry.isVideo && player != null && player.mounted) {
      // Paused: the user is back in the app, and the video waits for them where they left it
      unawaited(player.resumeAfterExternalPlayerAt(Duration(milliseconds: math.max(0, positionMs)), play: false));
    }
  }

  /// The index of the file shown at [url]: the current one, else the one before it or the one the viewer opened on,
  /// which it may report when it closed as Flutter moved on; null for none of them
  int? _indexAt(String url) {
    for (final index in [_index, ?_previous, _start]) {
      if (_urlOf(index) == url) {
        return index;
      }
    }
    return null;
  }

  // The URL the viewer was given for the file at [index]
  String _urlOf(int index) => index == _start ? _startRequest.url : _shownUrls[index] ?? _items[index].url.toString();
}

/// What the immersive viewer opens for [item], a file of a share whose file declares [info]: its layout and coverage
/// from what it declares and its name (see [NetworkMediaInfo.sphereView]), its frame size being unknown until a
/// player reads it
ImmersiveRequest folderImmersiveRequest(ImmersiveFolderItem item, NetworkMediaInfo info) => ImmersiveRequest(
  url: item.url.toString(),
  isVideo: item.entry.isVideo,
  title: item.entry.name,
  view: info.sphereView(item.entry.name),
);
