import 'dart:async';
import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/desktop/ai/creator/conversion_job.dart' show ConversionKind;
import 'package:immich_mobile/desktop/ai/enhance/enhance_dialog.dart';
import 'package:immich_mobile/desktop/ai/library/share_versions_button.dart';
import 'package:immich_mobile/desktop/ai/ui/conversion_dialog.dart' show aiFeaturesEnabledProvider;
import 'package:immich_mobile/desktop/ai/ui/share_conversion.dart';
import 'package:immich_mobile/desktop/clipboard/clipboard_copy.dart';
import 'package:immich_mobile/desktop/clipboard/viewer_copy.dart';
import 'package:immich_mobile/desktop/spatial/spatial_conversion.dart';
import 'package:immich_mobile/desktop/spatial/spatial_photo_button.dart';
import 'package:immich_mobile/desktop/window/desktop_photo_zoom.dart';
import 'package:immich_mobile/desktop/window/desktop_shortcuts.dart';
import 'package:immich_mobile/desktop/window/full_screen.dart';
import 'package:immich_mobile/desktop/window/hover_chevrons.dart';
import 'package:immich_mobile/desktop/window/middle_ellipsis_text.dart';
import 'package:immich_mobile/domain/models/ai_immersive/generated_panorama.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_format.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_viewer_labels.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_xmp.dart';
import 'package:immich_mobile/domain/models/ai_immersive/relief_strength.dart';
import 'package:immich_mobile/domain/models/ai_immersive/stereo_pair_requests.dart';
import 'package:immich_mobile/domain/models/flat_stereo.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/models/sphere_coverage.dart';
import 'package:immich_mobile/domain/models/stereo_layout.dart';
import 'package:immich_mobile/domain/models/view_rotation.dart';
import 'package:immich_mobile/domain/services/ai_immersive/quest_relief.dart';
import 'package:immich_mobile/domain/services/ai_immersive/share_versions.dart';
import 'package:immich_mobile/domain/services/network_file_system.dart';
import 'package:immich_mobile/domain/services/network_media.service.dart';
import 'package:immich_mobile/domain/services/raw/raw_360_detection.dart';
import 'package:immich_mobile/domain/services/spherical_probe.dart';
import 'package:immich_mobile/domain/services/tiff_photos.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/network/play_on_screen/relay_file_system.dart';
import 'package:immich_mobile/platform/tv_api.g.dart' show TvDeviceInfo;
import 'package:immich_mobile/presentation/pages/network/network_browser.page.dart';
import 'package:immich_mobile/presentation/pages/network/share_flat_screen_navigator.dart';
import 'package:immich_mobile/presentation/widgets/ai_immersive/relief_button.dart';
import 'package:immich_mobile/presentation/widgets/ai_immersive/scene_button.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/immersive_open_error.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/immersive_tiff.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/immersive_viewer.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/panorama_viewer.widget.dart';
import 'package:immich_mobile/presentation/widgets/images/guarded_image.dart';
import 'package:immich_mobile/presentation/widgets/images/tiff_views.dart';
import 'package:immich_mobile/presentation/widgets/network/network_linear_dng_image.dart';
import 'package:immich_mobile/presentation/widgets/network/network_status.widget.dart';
import 'package:immich_mobile/presentation/widgets/network/network_tiff_image.dart';
import 'package:immich_mobile/presentation/widgets/network/network_upload.widget.dart';
import 'package:immich_mobile/presentation/widgets/play_on_screen/play_on.sheet.dart';
import 'package:immich_mobile/presentation/widgets/play_on_screen/play_on_button.widget.dart';
import 'package:immich_mobile/presentation/widgets/tv/remote_back_button.dart';
import 'package:immich_mobile/presentation/widgets/tv/remote_keys.dart';
import 'package:immich_mobile/presentation/widgets/tv/tv_photo_zoom.dart';
import 'package:immich_mobile/providers/ai_immersive/relief_gate.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/spherical_probe.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/view_rotation.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/local_session.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/network/network_connections.provider.dart';
import 'package:immich_mobile/providers/network/network_sources.provider.dart';
import 'package:immich_mobile/providers/network/network_upload.provider.dart';
import 'package:immich_mobile/providers/play_on_screen/phone_play.provider.dart';
import 'package:logging/logging.dart';

final _log = Logger('NetworkPhotoPage');

/// Largest side the flat view decodes a photo at: a large panorama would not fit in memory at its full size
const _maxFlatSize = 4096;

/// The image of a photo of a share for the flat view, through the media bridge at [url]. A TIFF on a device without
/// TIFF decoder, by its name or the type its share gives ([mimeType]), is decoded in Dart (see NetworkTiffImage), unless
/// its file ([size] bytes) is larger than the device reads. On Android a HEIF, AVIF or raw file is decoded by the
/// native decoder at the same size, never by the fallback decoder of the engine (see GuardedNetworkImage).
///
/// Immuch360 Desktop: a DNG goes through NetworkLinearDngImage, which reads a LinearRaw DNG by ranges at that size, and
/// takes this path for the others.
ImageProvider networkPhotoImage(Uri url, {String? mimeType, int? size, int maxSide = _maxFlatSize}) {
  if (isDartTiffUrl(url, mimeType: mimeType)) {
    return NetworkTiffImage(url, maxSide: math.min(maxSide, TiffBudget.current.maxViewerSide), size: size);
  }
  final image = GuardedNetworkImage(
    url.toString(),
    source: 'sharePage',
    maxWidth: maxSide,
    maxHeight: maxSide,
    undecodableKey: undecodableShareKey(url),
  );
  return NetworkLinearDngImage.handles(url) ? NetworkLinearDngImage(url, maxSide: maxSide, fallback: image) : image;
}

/// Immuch360 Desktop: the largest side a photo zoomed in on a computer is decoded at, as the files of the library
/// (local_image_request.dart): its pixels one to one, up to the largest texture
const desktopZoomedFlatSize = 16384;

/// The image of a photo of a share for the 360° viewer, through the media bridge at [url]: within the texture of the
/// sphere on [device] (see SphereTexture.of; a device that is no TV when null): one pixel under 8192 x 4096, the
/// largest texture most phones take (see textureDecodeSize), or under 4096 x 2048 on a TV that Android calls a low
/// RAM device (32 MB instead of 128). A TIFF on a device without TIFF decoder is decoded in Dart, its long side at most
/// the width of that texture and what the device decodes (see TiffBudget).
ImageProvider networkPanoramaImage(Uri url, {TvDeviceInfo? device, String? mimeType, int? size}) {
  final texture = device == null ? SphereTexture.standard : SphereTexture.of(device);
  final width = texture.maxDecodeWidth;
  final height = texture.maxDecodeHeight;
  if (isDartTiffUrl(url, mimeType: mimeType)) {
    return NetworkTiffImage(url, maxSide: math.min(width, TiffBudget.current.maxViewerSide), size: size);
  }
  final image = GuardedNetworkImage(
    url.toString(),
    source: 'share360',
    maxWidth: width,
    maxHeight: height,
    undecodableKey: undecodableShareKey(url),
  );
  // Immuch360 Desktop: a LinearRaw DNG by ranges, at most the width of the texture (see NetworkLinearDngImage)
  return NetworkLinearDngImage.handles(url) ? NetworkLinearDngImage(url, maxSide: width, fallback: image) : image;
}

/// A photo of a share and its media bridge URL
typedef _Photo = ({NetworkEntry entry, Uri url});

/// A photo of a network share, shown straight from it through the media bridge: pinch or double tap to zoom; on a TV
/// the zoom and channel keys of the remote, or Zoom in and Zoom out beside Rotate, as in the library's viewer. A photo
/// whose file declares a 360° projection gets a 360° button, and any photo can be viewed as 360° from the menu: in
/// the panorama viewer, or in the immersive viewer on a Meta Quest, which goes from there to the previous and next
/// 360° photos and videos of [folder]. The menu also sends the photo to the Immich server, when there is one.
///
/// A raw dual fisheye photo of an Insta360 camera (.insp, or a photo ending with the trailer of the camera) is 360°:
/// the panorama viewer stitches it, and for the immersive viewer it is stitched into a picture of the cache first, with
/// the calibration read from the share.
///
/// On a Meta Quest, an Apple spatial photo (a HEIF file holding a stereo pair, see [NetworkMediaInfo.stereoPair]) gets
/// a "View in 3D" button, which shows both eyes in the immersive viewer. So does a flat photo holding two eyes side by
/// side (see [NetworkMediaInfo.stereoPhoto]): the 3D photos a computer makes, those of other tools. An ordinary photo
/// whose folder holds a 3D version of it (see findShareVersions) gets "View the 3D version", which opens that version
/// the same way, without any AI on the headset. An ordinary photo also gets "AI relief" (see AiReliefButton), which
/// opens it on the same quad with a relief the headset estimates, greyed with its reason where the headset cannot.
/// A photo that carries a 3D scene (see [NetworkMediaInfo.scene]) gets "Explore the 3D scene", and an original whose
/// folder holds one of its scenes "View the 3D scene" (see AiSceneButton), each greyed with its reason where the gate
/// of the headset refuses the scene. An original whose folder holds a 360° panorama a computer generated beyond its
/// edges gets "View the 360° version", which opens the newest one (its 3D version, top and bottom, when it is newer)
/// on the sphere of the immersive viewer; the viewer reads the packet of the panorama itself and says so.
@RoutePage()
class NetworkPhotoPage extends ConsumerStatefulWidget {
  const NetworkPhotoPage({super.key, required this.sourceId, required this.path, this.folder});

  final String sourceId;

  /// Absolute inside the share, "/" separated, starting with "/"
  final String path;

  /// The photos and videos of the folder the photo was opened from, null when it was opened on its own
  final NetworkFolderMedia? folder;

  @override
  ConsumerState<NetworkPhotoPage> createState() => _NetworkPhotoPageState();
}

class _NetworkPhotoPageState extends ConsumerState<NetworkPhotoPage> {
  late Future<_Photo> _photo = _load();

  /// What the file declares, null until read
  NetworkMediaInfo? _info;

  /// The photo once found on the share, for the keys
  _Photo? _current;

  /// Reads the file straight from the share, for the calibration of a raw photo; null until the share is open
  ByteRangeReader? _shareReader;

  /// The versions of the photo in its folder (3D photos, 3D scenes, panoramas), the newest first: looked for on a Meta
  /// Quest once the photo is known to be an ordinary one, null until then
  List<ShareVersion>? _versions;

  // The size of the photo, once the flat view decoded it (scaled down, but with its aspect ratio): the 3D layout of
  // the immersive viewer is guessed from it
  ImageStream? _imageStream;
  late final _imageListener = ImageStreamListener(_onImage, onError: (_, _) {});
  Size? _imageSize;

  final _transformation = TransformationController();
  Offset? _doubleTapPosition;

  /// The viewer of the photo, whose size the zoom of a TV goes around the middle of
  final _viewerKey = GlobalKey(debugLabel: 'Network photo viewer');

  /// Zoom in and Zoom out of the app bar of a TV, where OK from the photo never lands: a second OK would zoom
  final _zoomInFocus = FocusNode(debugLabel: 'Network photo zoom in');
  final _zoomOutFocus = FocusNode(debugLabel: 'Network photo zoom out');

  /// Whether the photo shows zoomed in, kept for Back on a TV (see [_onTransformation])
  bool _zoomed = false;

  /// "Zoomed in: the arrows move the photo" shows once per page
  bool _zoomHintShown = false;

  /// The folders (their list of files, which the previous and next pages share) where that hint was shown: once while
  /// the arrows go through the photos of a folder, each photo being a page of its own, as the library's viewer says it
  /// once per opening
  static final _zoomHintShownIn = Expando<bool>('Network photo zoom hint');

  /// The quarter turns the photo shows with, set by [build]: the fitted size of a turned photo for the zoom of a TV
  int _turnsShown = 0;

  /// Immuch360 Desktop: the zoom of the mouse, the wheel, the trackpad and the keyboard (desktop_photo_zoom.dart)
  final _desktopZoom = CurrentPlatform.isDesktop ? DesktopZoomController() : null;

  /// Immuch360 Desktop: once zoomed in, the photo decoded again up to [desktopZoomedFlatSize] over the one decoded for
  /// the screen, which would only grow blurred
  bool _zoomedOnce = false;

  /// The page itself, which takes the keys of a remote while no button has the focus
  final _rootFocus = FocusNode(debugLabel: 'Network photo');

  /// Around the app bar: where OK goes, and what Back leaves first on a TV
  final _appBarFocus = FocusNode(debugLabel: 'Network photo app bar', canRequestFocus: false, skipTraversal: true);
  final _actionsFocus = FocusNode(debugLabel: 'Network photo actions', canRequestFocus: false, skipTraversal: true);

  /// Around the view of an error that has a Retry button: where Down and OK go, since the page itself, which keeps the
  /// focus, has nothing else to do with them then
  final _errorFocus = FocusNode(debugLabel: 'Network photo error', canRequestFocus: false, skipTraversal: true);

  @override
  void initState() {
    super.initState();
    // Back on a TV depends on where the focus is
    _appBarFocus.addListener(_onAppBarFocus);
    _desktopZoom?.addListener(_onDesktopZoom);
    _transformation.addListener(_onTransformation);
  }

  /// On a TV, Back shows a zoomed photo whole before it leaves the page: its PopScope follows the zoom, whatever
  /// changed it (the keys, the buttons, the turn of the photo)
  void _onTransformation() {
    final zoomed = tvViewZoomed(_transformation);
    if (zoomed == _zoomed) {
      return;
    }
    _zoomed = zoomed;
    if (mounted && ref.read(tvModeProvider)) {
      setState(() {});
    }
  }

  /// Whether the remote of a TV zooms the photo: the remote control layout, a photo found on the share; never on a
  /// computer, which has its own zoom
  bool get _tvZoom => _desktopZoom == null && _current != null && ref.read(tvModeProvider);

  /// The size of the viewer of the photo, null before its layout
  Size? get _viewportSize {
    final size = _viewerKey.currentContext?.size;
    return size == null || size.isEmpty ? null : size;
  }

  /// A zoom key of a remote, or Zoom in and Zoom out of the app bar of a TV: the photo zooms in or out by one step
  /// around the middle of the screen. The first zoom in of the page, or of the folder it goes through, says how to move
  /// the photo and how to see it whole.
  void _zoomBy({required bool zoomIn}) {
    final viewport = _viewportSize;
    if (viewport == null ||
        !tvViewZoomBy(_transformation, viewport: viewport, content: _fittedIn(viewport), zoomIn: zoomIn)) {
      return;
    }
    final folder = widget.folder?.entries;
    if (zoomIn && !_zoomHintShown && (folder == null || _zoomHintShownIn[folder] != true)) {
      _zoomHintShown = true;
      if (folder != null) {
        _zoomHintShownIn[folder] = true;
      }
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(context.t.tv_photo_zoom_hint), duration: const Duration(seconds: 4)));
    }
  }

  /// One press of an arrow on a photo zoomed in by the remote: what comes into view towards [direction]
  void _panBy(Offset direction) {
    final viewport = _viewportSize;
    if (viewport != null) {
      tvViewPan(_transformation, direction, viewport: viewport, content: _fittedIn(viewport));
    }
  }

  /// The photo as fitted whole in [viewport], turned as shown; null while its size is not known
  Size? _fittedIn(Size viewport) {
    final pixels = _pixelsOf(_turnsShown);
    return pixels == null || pixels.isEmpty ? null : applyBoxFit(BoxFit.contain, pixels, viewport).destination;
  }

  /// What comes into view at each press of an arrow on a photo zoomed in by the remote (see tv_photo_zoom.dart)
  static final _panDirections = {
    LogicalKeyboardKey.arrowLeft: const Offset(-1, 0),
    LogicalKeyboardKey.arrowRight: const Offset(1, 0),
    LogicalKeyboardKey.arrowUp: const Offset(0, -1),
    LogicalKeyboardKey.arrowDown: const Offset(0, 1),
  };

  void _onDesktopZoom() {
    final zoom = _desktopZoom;
    if (zoom != null && !_zoomedOnce && desktopZoomed(zoom) && mounted) {
      setState(() => _zoomedOnce = true);
    }
  }

  void _onAppBarFocus() {
    if (mounted) {
      setState(() {});
    }
  }

  /// Down from a button of the app bar goes back to the photo, or to Retry in place of a photo that could not be read
  KeyEventResult _onAppBarKey(FocusNode node, KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.ignored;
    }
    if (isRemotePress(event)) {
      (_errorFocus.traversalDescendants.firstOrNull ?? _rootFocus).requestFocus();
    }
    return KeyEventResult.handled;
  }

  /// The keys of a remote control, a keyboard or a game pad while the photo itself has the focus: left and right go to
  /// the previous or next file of the folder, OK and Up to the app bar (360°, the menu); in place of a photo that could
  /// not be read, Down and OK go to Retry. Next and previous keys work from anywhere on the page. On a TV the zoom keys
  /// (channel up and down on most remotes) zoom the photo from anywhere on the page, and the arrows move a photo zoomed
  /// in rather than go to another file or to the app bar.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final press = isRemotePress(event);
    if (remoteNextItemKeys.contains(key) || remotePreviousItemKeys.contains(key)) {
      if (press) {
        _openNeighbour(remoteNextItemKeys.contains(key) ? 1 : -1);
      }
      return KeyEventResult.handled;
    }
    // The one-key rotation, from anywhere on the page: the yellow and blue keys of a remote, R and Shift R
    final rotation = isRemoteRotateClockwise(event)
        ? 1
        : isRemoteRotateCounterClockwise(event)
        ? -1
        : 0;
    final photo = _current;
    if (rotation != 0 && photo != null && _canRotate) {
      if (press) {
        _rotate(photo, rotation);
      }
      return KeyEventResult.handled;
    }
    // A TV: the zoom keys of the remote zoom the photo in or out, held as pressed
    final tvZoom = _tvZoom;
    final zoomIn = !tvZoom
        ? null
        : isRemoteZoomIn(event)
        ? true
        : isRemoteZoomOut(event)
        ? false
        : null;
    if (zoomIn != null) {
      if (event is! KeyUpEvent) {
        _zoomBy(zoomIn: zoomIn);
      }
      return KeyEventResult.handled;
    }
    // Immuch360 Desktop: + and - zoom, 0 fits, 1 shows the pixels one to one; zoomed in, the arrows of the page itself
    // move the photo and Escape shows it whole before it leaves the page (desktop_photo_zoom.dart)
    final zoom = _desktopZoom;
    final zoomKey = zoom == null || photo == null ? null : desktopZoomKeyOf(event);
    if (zoom != null && zoomKey != null && (node.hasPrimaryFocus || !isDesktopZoomArrow(zoomKey))) {
      if (desktopZoomApplyKey(zoom, zoomKey, animate: !desktopReducedMotion(context))) {
        return KeyEventResult.handled;
      }
    }
    if (!node.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    // A TV, a photo zoomed in: the arrows move it, held as pressed, rather than go to another file or to the app bar
    final pan = _panDirections[key];
    if (pan != null && tvZoom && tvViewZoomed(_transformation)) {
      if (event is! KeyUpEvent) {
        _panBy(pan);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
      if (press) {
        _openNeighbour(key == LogicalKeyboardKey.arrowRight ? 1 : -1);
      }
      return KeyEventResult.handled;
    }
    final retry = _errorFocus.traversalDescendants.firstOrNull;
    if (retry != null && (remoteOkKeys.contains(key) || key == LogicalKeyboardKey.arrowDown)) {
      if (press) {
        retry.requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (remoteOkKeys.contains(key) || key == LogicalKeyboardKey.arrowUp) {
      if (press) {
        // Never Zoom in nor Zoom out of a TV: a second OK would zoom
        final action = _actionsFocus.traversalDescendants
            .where((node) => node != _zoomInFocus && node != _zoomOutFocus)
            .firstOrNull;
        (action ?? _appBarFocus.traversalDescendants.firstOrNull)?.requestFocus();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Whether the page offers "View in 3D" for a photo whose name says it holds two eyes one above the other: on a Meta
  /// Quest with "3D by file name (experimental)" on, set by [build]. Anywhere else such a photo is an ordinary one.
  bool _flat3dByName = false;

  /// Whether the photo turns with the one-key rotation: once its file was read, when it is neither 360° nor a stereo
  /// pair nor two eyes side by side nor two eyes one above the other by its name where the page offers them in 3D (see
  /// [_stackedFormat]) nor the raw file of a 360° camera nor the preview of a 3D scene. Those keep their views, which
  /// turn the camera rather than the picture, or hold their eyes or their scene where they are.
  bool get _canRotate {
    final info = _info;
    // An item a phone sends from its relay: nothing of it is kept here, its turns neither
    return info != null &&
        !isPlayRelaySource(widget.sourceId) &&
        !info.is360 &&
        info.stereoPair == null &&
        info.stereoPhoto == null &&
        info.scene == null &&
        info.rawKind == null &&
        !isRawPhotoName(_name) &&
        _stackedFormat == null;
  }

  /// How the photo packs its eyes when its name says they are one above the other (see stackedPhotoFormatOf), on a
  /// Meta Quest with the switch on ([_flat3dByName]), once its file was read and found neither 360° nor holding a
  /// stereo pair, two eyes side by side or a 3D scene; null otherwise
  FlatStereoFormat? get _stackedFormat {
    final info = _info;
    if (!_flat3dByName ||
        info == null ||
        info.is360 ||
        info.stereoPair != null ||
        info.stereoPhoto != null ||
        info.scene != null) {
      return null;
    }
    return stackedPhotoFormatOf(_name);
  }

  /// The quarter turns kept on this device for [photo], 0 for a photo that does not turn
  int _turnsOf(_Photo photo) {
    if (!_canRotate) {
      return 0;
    }
    final entry = photo.entry;
    return ref.watch(
      viewRotationsProvider.select(
        (entries) => viewRotationShareTurnsOf(
          entries,
          widget.sourceId,
          widget.path,
          size: entry.size,
          modifiedMs: entry.modified?.millisecondsSinceEpoch,
        ),
      ),
    );
  }

  /// Turns [photo] by [delta] quarter turns clockwise, kept on this device for its file, and shows it whole again; on a
  /// TV a photo zoomed by the remote keeps its zoom, centred, as in the library's viewer
  void _rotate(_Photo photo, int delta) {
    final entry = photo.entry;
    unawaited(
      ref
          .read(viewRotationsProvider.notifier)
          .rotateShare(
            widget.sourceId,
            widget.path,
            delta,
            size: entry.size,
            modifiedMs: entry.modified?.millisecondsSinceEpoch,
          ),
    );
    final viewport = _viewportSize;
    if (_tvZoom && viewport != null) {
      tvViewCentre(_transformation, viewport: viewport);
    } else {
      _transformation.value = Matrix4.identity();
    }
    _desktopZoom?.reset();
  }

  /// The previous or next photo or video of the folder, in place of this page: a TV user does not go back to the grid
  /// between files. Nothing without a folder.
  void _openNeighbour(int step) {
    final route = networkFolderNeighbourRoute(widget.sourceId, widget.folder, widget.path, step);
    if (route != null) {
      unawaited(context.replaceRoute(route));
    }
  }

  String get _name => widget.path.split('/').last;

  Future<_Photo> _load() async {
    // Read before the first await: the page may be gone by then
    final connections = ref.read(networkConnectionsProvider);
    final service = ref.read(networkMediaServiceProvider);
    final client = ref.read(networkBridgeClientProvider);
    final isHorizonOs = ref.read(isHorizonOsProvider.future);
    final fileSystem = await connections.fileSystem(widget.sourceId);
    final entry = await fileSystem.stat(widget.path);
    final url = await connections.mediaUrl(widget.sourceId, widget.path);
    _shareReader = networkFileReader(fileSystem, widget.path);
    unawaited(_detect(service, entry, httpRangeReader(client, url), fileSystem, isHorizonOs));
    return _current = (entry: entry, url: url);
  }

  // Through the media bridge, with range requests, like the players read the file. Then, on a Meta Quest, the 3D
  // versions of an ordinary photo, straight from the share.
  Future<void> _detect(
    NetworkMediaService service,
    NetworkEntry entry,
    ByteRangeReader read,
    NetworkFileSystem fileSystem,
    Future<bool> isHorizonOs,
  ) async {
    final info = await service.detect(entry, read, thorough: true);
    if (info != null && mounted) {
      setState(() => _info = info);
    }
    final ordinary =
        info != null &&
        !info.is360 &&
        info.stereoPair == null &&
        info.stereoPhoto == null &&
        info.scene == null &&
        info.rawKind == null;
    if (ordinary && entry.isImage && await isHorizonOs.catchError((_) => false)) {
      await _findVersions(entry, fileSystem);
    }
  }

  /// Looks for the versions of [entry] among the files of its folder: those of the folder the page was opened
  /// from, else the listing of the folder
  Future<void> _findVersions(NetworkEntry entry, NetworkFileSystem fileSystem) async {
    try {
      final neighbours = widget.folder?.entries ?? await fileSystem.list(shareFolderOf(entry.path));
      final versions = await findShareVersions(
        entry,
        neighbours,
        readerOf: (neighbour) => networkFileReader(fileSystem, neighbour.path),
      );
      if (versions.isNotEmpty && mounted) {
        setState(() => _versions = versions);
      }
    } catch (error) {
      _log.info('Could not look for the versions of ${entry.name}: $error');
    }
  }

  void _retry() {
    // Retry leaves with the error: the page takes the keys again
    if (_errorFocus.hasFocus) {
      _rootFocus.requestFocus();
    }
    setState(() {
      _current = null;
      _versions = null;
      _photo = _load();
    });
  }

  void _listenToImage(ImageProvider image) {
    if (_imageStream != null) {
      return;
    }
    _imageStream = image.resolve(ImageConfiguration.empty)..addListener(_imageListener);
  }

  void _onImage(ImageInfo info, bool _) {
    final size = Size(info.image.width.toDouble(), info.image.height.toDouble());
    info.dispose();
    if (!mounted || size == _imageSize) {
      return;
    }
    // A photo already in the image cache answers at once, while the page builds (see _listenToImage): the page builds
    // again after this frame, never during it
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted && size != _imageSize) {
          setState(() => _imageSize = size);
        }
      });
      return;
    }
    setState(() => _imageSize = size);
  }

  @override
  void dispose() {
    _imageStream?.removeListener(_imageListener);
    _transformation.removeListener(_onTransformation);
    _transformation.dispose();
    _desktopZoom?.dispose();
    _appBarFocus.removeListener(_onAppBarFocus);
    _rootFocus.dispose();
    _zoomInFocus.dispose();
    _zoomOutFocus.dispose();
    _appBarFocus.dispose();
    _actionsFocus.dispose();
    _errorFocus.dispose();
    super.dispose();
  }

  void _onDoubleTap() {
    final position = _doubleTapPosition;
    if (_transformation.value.getMaxScaleOnAxis() > 1.01 || position == null) {
      _transformation.value = Matrix4.identity();
      return;
    }
    const scale = 2.5;
    // Zooms in on where the user tapped
    _transformation.value = Matrix4.identity()
      ..translateByDouble(-position.dx * (scale - 1), -position.dy * (scale - 1), 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  Future<void> _open360(_Photo photo) async {
    final client = ref.read(networkBridgeClientProvider);
    final isHorizonOs = await ref.read(isHorizonOsProvider.future);
    if (!mounted) {
      return;
    }
    final view = (_info ?? const NetworkMediaInfo()).sphereView(
      photo.entry.name,
      width: _imageSize?.width.round(),
      height: _imageSize?.height.round(),
    );
    if (isHorizonOs) {
      return _openImmersive(photo, view);
    }
    final device = ref.read(tvDeviceProvider);
    final PanoramaSource source = (
      image: networkPanoramaImage(
        photo.url,
        device: device,
        mimeType: photo.entry.mimeType,
        size: photo.entry.size,
      ),
      name: photo.entry.name,
      length: photo.entry.size,
      read: httpRangeReader(client, photo.url),
    );
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => PanoramaViewerPage.source(source: source)));
  }

  /// Shows both eyes of the photo of the share at [path] in the immersive viewer, as [stereo] describes them (an
  /// Apple spatial photo, two eyes side by side, a relief the headset estimates, a 3D scene), or the photo whole on the
  /// big screen: read through the media bridge at [url], or at the URL of [path] when none is given, like any photo of
  /// a share. The photo of this page on the flat screen goes through the other photos of its folder with previous,
  /// next and the slideshow (issue 19, see [_flatScreenNavigatorReader]); a version, a scene or a splat shows alone,
  /// and the viewer says so itself.
  Future<void> _openStereo(String path, StereoPhotoRequest stereo, {Uri? url}) async {
    // Read before the first await: the page may be gone by then
    final messenger = ScaffoldMessenger.maybeOf(context);
    final t = context.t;
    final tiffMessage = t.tiff_cannot_decode;
    final stereoLabels = stereoPhotoViewerLabels(context.t);
    final connections = ref.read(networkConnectionsProvider);
    final tiffJpeg = _tiffJpegReader(messenger);
    final navigatorOf = _flatScreenNavigatorReader(path, stereo);
    final name = path.split('/').last;
    try {
      final shared = url ?? await connections.mediaUrl(widget.sourceId, path);
      final request = ImmersiveRequest(
        url: await tiffJpeg(shared) ?? shared.toString(),
        isVideo: false,
        title: name,
        view: stereoPhotoSphereView,
        stereoPair: stereo.toImmersiveJson(),
      );
      await openImmersiveUrl(
        ref,
        request: request,
        stereoLabels: stereoLabels,
        navigator: navigatorOf?.call(request, shared),
      );
    } on TiffDecodeException catch (error) {
      _log.warning('Could not decode the TIFF $name: $error');
      messenger?.showSnackBar(SnackBar(content: Text(tiffMessage)));
    } catch (error) {
      _log.warning('Could not open $name in 3D: $error');
      messenger?.showSnackBar(SnackBar(content: Text(immersiveOpenFailedMessage(t, error))));
    }
  }

  /// Previous and next among the photos of the folder for the photo of this page at [path] opened on the flat screen as
  /// [stereo] (issue 19): each photo comes as the buttons of its page would open it, a relief for a relief opening (see
  /// shareFlatScreenRequestOf), and the slideshow of the viewer goes through them. Null for another file (a version of
  /// the photo), a 3D scene or a splat, and before the file of the photo was read. Reads the providers now, before the
  /// first await of the opener; the settings of a relief are read again at each photo.
  ImmersiveNavigator Function(ImmersiveRequest request, Uri url)? _flatScreenNavigatorReader(
    String path,
    StereoPhotoRequest stereo,
  ) {
    final entry = _current?.entry;
    if (entry == null ||
        path != widget.path ||
        stereo is VolumetricSceneStereoPhotoRequest ||
        stereo is GaussianSplatStereoPhotoRequest) {
      return null;
    }
    final api = ref.read(immersiveApiProvider);
    final service = ref.read(networkMediaServiceProvider);
    final client = ref.read(networkBridgeClientProvider);
    final jpegs = ref.read(tiffJpegCacheProvider);
    final read = ProviderScope.containerOf(context, listen: false).read;
    final sourceId = widget.sourceId;
    final folder = widget.folder;
    final flat3dByName = _flat3dByName;
    var settings = ref.read(appConfigProvider).aiImmersive;
    var rotations = ref.read(viewRotationsProvider);
    final opening = stereo is DepthReliefStereoPhotoRequest ? stereo.request : null;
    DepthReliefRequest relief(NetworkEntry photo) {
      try {
        // Read at each photo: a strength chosen in the viewer applies to the next one
        settings = read(appConfigProvider).aiImmersive;
        rotations = read(viewRotationsProvider);
      } catch (error) {
        // The page is gone: what was read last stands
      }
      return shareReliefRequestOf(
        opening!,
        sourceId: sourceId,
        entry: photo,
        quarterTurns: viewRotationShareTurnsOf(
          rotations,
          sourceId,
          photo.path,
          size: photo.size,
          modifiedMs: photo.modified?.millisecondsSinceEpoch,
        ),
        strength: settings.questStrength,
        mode: settings.questMode,
      );
    }

    return (request, url) {
      final around = folder?.around(entry, url) ?? (items: [(entry: entry, url: url)], index: 0);
      return ShareFlatScreenNavigator(
        api: api,
        service: service,
        client: client,
        items: around.items,
        index: around.index,
        request: request,
        requestOf: (photo, info) =>
            shareFlatScreenRequestOf(photo, info, flat3dByName: flat3dByName, relief: opening == null ? null : relief),
        tiffJpegs: jpegs,
      );
    };
  }

  /// For the immersive viewer of a device that decodes no TIFF (a Meta Quest), whose decoders refuse TIFF: the URL of
  /// a JPEG in the cache of the TIFF of the media bridge at its URL (see shareTiffJpegUrl), made from the whole file
  /// the first time, while the line "Decoding the TIFF on this device" stays; null for any other photo. Read before the
  /// first await.
  Future<String?> Function(Uri url) _tiffJpegReader(ScaffoldMessengerState? messenger) {
    final jpegs = ref.read(tiffJpegCacheProvider);
    final client = ref.read(networkBridgeClientProvider);
    final decoding = context.t.tiff_decoding;
    final entry = _current?.entry;
    return (url) => shareTiffJpegUrl(
      jpegs,
      client,
      url: url,
      entry: entry,
      onDecoding: (done) => showTiffDecodingLine(messenger, decoding, done),
    );
  }

  /// Opens [version], a 360° panorama a computer generated beyond the edges of this photo, on the sphere of the
  /// immersive viewer: mono, or top and bottom for its 3D version, over the whole sphere; previous and next go from it
  /// through the folder, as from any 360° photo of it
  Future<void> _openPanoramaVersion(ShareVersion version) async {
    // Read before the first await: the page may be gone by then
    final messenger = ScaffoldMessenger.maybeOf(context);
    final t = context.t;
    final stereoLabels = sphereViewerLabels(context.t);
    final connections = ref.read(networkConnectionsProvider);
    final entry = version.entry;
    try {
      final url = widget.folder?.urls[entry.path] ?? await connections.mediaUrl(widget.sourceId, entry.path);
      final SphereView view = (
        layout: version.kind == ImmersiveKind.stereoPanorama360 ? StereoLayout.topBottom : StereoLayout.mono,
        coverage: SphereCoverage.full,
        coverageGuess: SphereCoverage.full,
      );
      final request = ImmersiveRequest(url: url.toString(), isVideo: false, title: entry.name, view: view);
      if (!mounted) {
        return;
      }
      final around = widget.folder?.around(entry, url) ?? (items: [(entry: entry, url: url)], index: 0);
      final navigator = FolderImmersiveNavigator.read(ref, items: around.items, index: around.index, request: request);
      await openImmersiveUrl(ref, request: request, stereoLabels: stereoLabels, navigator: navigator);
    } catch (error) {
      _log.warning('Could not open the 360° version ${entry.name}: $error');
      messenger?.showSnackBar(SnackBar(content: Text(immersiveOpenFailedMessage(t, error))));
    }
  }

  Future<void> _openImmersive(_Photo photo, SphereView view) async {
    // Read before the first await: the page may be gone by then
    final messenger = ScaffoldMessenger.maybeOf(context);
    final t = context.t;
    final tiffMessage = t.tiff_cannot_decode;
    final stereoLabels = sphereViewerLabels(context.t);
    final isRaw = _info?.rawKind == RawMediaKind.insta360Photo || isRawPhotoName(photo.entry.name);
    final raw = isRaw ? RawImmersiveMedia.read(ref, forAssets: false) : null;
    final read = _shareReader ?? httpRangeReader(ref.read(networkBridgeClientProvider), photo.url);
    final tiffJpeg = _tiffJpegReader(messenger);
    try {
      // The viewer opens a raw photo stitched, from a picture of the cache, and a TIFF from a JPEG of the cache
      final request = raw != null
          ? await raw.sharedMedia(photo.entry, photo.url, read: read)
          : ImmersiveRequest(
              url: await tiffJpeg(photo.url) ?? photo.url.toString(),
              isVideo: false,
              title: photo.entry.name,
              view: view,
            );
      if (!mounted) {
        return;
      }
      final around = widget.folder?.around(photo.entry, photo.url) ?? (items: [photo], index: 0);
      // Given the request too: the photo shows again as it opens now, whatever its file declares
      final navigator = FolderImmersiveNavigator.read(ref, items: around.items, index: around.index, request: request);
      await openImmersiveUrl(ref, request: request, stereoLabels: stereoLabels, navigator: navigator);
    } on TiffDecodeException catch (error) {
      _log.warning('Could not decode the TIFF ${photo.entry.name}: $error');
      messenger?.showSnackBar(SnackBar(content: Text(tiffMessage)));
    } catch (error) {
      _log.warning('Could not open the immersive viewer: $error');
      messenger?.showSnackBar(SnackBar(content: Text(immersiveOpenFailedMessage(t, error))));
    }
  }

  /// The photo at [path] as "Play on..." sends it: the share's identity and the path, never its password; null for
  /// a source a screen cannot reach by itself (a folder of this device)
  PlayOnRequest? _playOnRequest(String path) {
    final source = ref.read(networkSourceProvider(widget.sourceId));
    if (source == null) {
      return null;
    }
    final name = path.split('/').where((segment) => segment.isNotEmpty).lastOrNull;
    return PlayOnRequest.ofShareFile(source: source, path: path, photo: true, title: name);
  }

  Future<void> _playOn(String path) async {
    final request = _playOnRequest(path);
    if (request != null) {
      await showPlayOnSheet(context, request);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Asked early, so that the 360° button knows where to open the photo right away
    final isHorizonOs = ref.watch(isHorizonOsProvider).valueOrNull ?? false;
    // A TV is a viewer: nothing is sent from it
    final tvMode = ref.watch(tvModeProvider);
    // An item a phone sends from its relay (release 53) is shown, never kept on this device
    final relayed = isPlayRelaySource(widget.sourceId);
    final canUpload = !tvMode && !relayed && ref.watch(hasServerProvider);
    final isUploading = ref.watch(networkUploadProvider.select((upload) => upload.isRunning));
    // The page covers the screen, under the app bar too: from the menu, Left would land on it rather than on the Back
    // button. Out of the directional moves while the app bar has the focus (set here, not while the focus changes);
    // Down and Back go back to it.
    _rootFocus.skipTraversal = _appBarFocus.hasFocus;
    // The flat 3D media told by their file name, experimental and on by default (Settings, Advanced), on a Meta Quest
    // only: read before the rotation, which leaves such a photo alone there
    _flat3dByName = isHorizonOs && ref.watch(appConfigProvider.select((config) => config.viewer.flat3dByName));
    // Watched here, in the build of this page: the photo is known once the file was read, which rebuilds the page
    final current = _current;
    final turns = current == null ? 0 : _turnsOf(current);
    _turnsShown = turns;
    // A TV: Zoom in and Zoom out beside Rotate, for the remotes without zoom keys (never on a computer, which has its
    // own zoom)
    final tvZoomButtons = tvMode && _desktopZoom == null;
    // Immuch360 Desktop: "Make 3D (AI)" in the menu, as for a photo of the library
    // (lib/desktop/ai/ui/share_conversion.dart)
    final makeImmersive = CurrentPlatform.isDesktop && current != null && !tvMode && !relayed
        ? watchShareMakeImmersive(
            ref,
            context.t,
            current.entry,
            _info,
            width: _info?.frameWidth ?? _imageSize?.width.round(),
            height: _info?.frameHeight ?? _imageSize?.height.round(),
          )
        : null;
    // Immuch360 Desktop: "Spatial 2.5D" for a photo of two eyes once its file was read, as in the viewer of a library
    // photo (lib/desktop/spatial/spatial_photo_button.dart)
    final spatialPhoto = CurrentPlatform.isDesktop && current != null && !tvMode
        ? spatialPhotoOfShare(ref, _name, _info, decoded: _imageSize)
        : null;
    // Immuch360 Desktop: "Enhance (AI)" in the menu, for any photo of the share while the AI features are on: the
    // dialog says what it takes (lib/desktop/ai/enhance/enhance_dialog.dart); never for an item a phone sends from its
    // relay, which is shown only
    final enhance =
        CurrentPlatform.isDesktop &&
        current != null &&
        !tvMode &&
        !relayed &&
        current.entry.isImage &&
        ref.watch(aiFeaturesEnabledProvider);
    // And for a plain photo, or a 360° photo of one eye, whose 3D version this computer makes with AI: made first,
    // then opened (lib/desktop/spatial/spatial_conversion.dart); never for an item a phone sends from its relay, as
    // above
    final spatialConvert = CurrentPlatform.isDesktop && current != null && !tvMode && !relayed && spatialPhoto == null
        ? spatialConversionKindOfShare(
            ref,
            current.entry,
            _info,
            width: _info?.frameWidth ?? _imageSize?.width.round(),
            height: _info?.frameHeight ?? _imageSize?.height.round(),
          )
        : null;
    // "AI relief" on a Meta Quest, for an ordinary photo once its file was read: the photos that turn are those
    final reliefGate = isHorizonOs && current != null && _canRotate && !relayed
        ? ref.watch(reliefGateProvider)
        : ReliefGate.hidden;
    // The view a relief first shows in, read with the gate: a page without the button reads no setting
    final reliefMode = reliefGate.visible
        ? ref.watch(appConfigProvider.select((config) => config.aiImmersive.questMode))
        : ReliefViewMode.stereo;
    final reliefStrength = reliefGate.visible
        ? ref.watch(appConfigProvider.select((config) => config.aiImmersive.questStrength))
        : ReliefStrength.normal;
    final page = FutureBuilder<_Photo>(
      future: _photo,
      builder: (context, snapshot) {
        final photo = snapshot.data;
        final is360 = _info?.is360 ?? false;
        final stereoPair = isHorizonOs ? _info?.stereoPair : null;
        // Two eyes side by side: "View in 3D", greyed with its reason for a file of a newer format
        final stereoPhoto = isHorizonOs && stereoPair == null ? _info?.stereoPhoto : null;
        final sbsRequest = stereoPhoto?.request;
        // Two eyes one above the other by the file name (_TB, _OU, _HTB...): "View in 3D" too
        final stackedFormat = _stackedFormat;
        // The newest 3D photo a computer saved next to this photo; the other kinds have their own entries
        final version = isHorizonOs ? _versions?.where((found) => found.photo != null).firstOrNull : null;
        final versionRequest = version?.photo?.request;
        // A photo that carries a 3D scene, and the newest scene a computer saved next to an original
        final scene = isHorizonOs ? _info?.scene : null;
        final sceneVersion = isHorizonOs
            ? _versions
                  ?.where((found) => found.kind == ImmersiveKind.volumetricScene && found.xmp is SceneXmp)
                  .firstOrNull
            : null;
        // The newest panorama a computer generated beyond the edges of this photo, or its 3D version
        final panoramaVersion = isHorizonOs
            ? _versions?.where((found) => GeneratedPanoramaInfo.of(found.xmp)?.isGenerated ?? false).firstOrNull
            : null;
        final appBar = AppBar(
          backgroundColor: Colors.black38,
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: false,
          // On a TV, Back on the app bar only returns to the photo: the Back button leaves the page itself
          leading: tvMode ? remoteBackButton(context) : null,
          // A long name is cut in its middle on a computer, so that its end and its extension show
          title: CurrentPlatform.isDesktop
              ? MiddleEllipsisText(_name, key: const Key('network_photo_title'))
              : Text(_name, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            Focus(
              focusNode: _actionsFocus,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // First, so that OK from the photo lands on it on a TV, and each OK turns the photo again
                  if (photo != null && _canRotate)
                    GestureDetector(
                      onLongPress: () => _rotate(photo, -1),
                      child: IconButton(
                        key: const Key('network_photo_rotate'),
                        icon: const Icon(Icons.rotate_90_degrees_cw_rounded),
                        tooltip: context.t.editor_rotate_right,
                        onPressed: () => _rotate(photo, 1),
                      ),
                    ),
                  // A TV: one Right from Rotate, as in the library's viewer, then Zoom out
                  if (photo != null && tvZoomButtons) ...[
                    IconButton(
                      key: const Key('network_photo_zoom_in'),
                      focusNode: _zoomInFocus,
                      icon: const Icon(Icons.zoom_in_rounded),
                      tooltip: context.t.tv_zoom_in,
                      onPressed: () => _zoomBy(zoomIn: true),
                    ),
                    IconButton(
                      key: const Key('network_photo_zoom_out'),
                      focusNode: _zoomOutFocus,
                      icon: const Icon(Icons.zoom_out_rounded),
                      tooltip: context.t.tv_zoom_out,
                      onPressed: () => _zoomBy(zoomIn: false),
                    ),
                  ],
                  // Immuch360: "Play on..." of a photo of a share, from a phone or a tablet (release 52)
                  if (photo != null && canPlayOnScreens(ref) && _playOnRequest(photo.entry.path) != null)
                    IconButton(
                      key: const Key('network_photo_play_on'),
                      icon: const Icon(Icons.cast_rounded),
                      tooltip: context.t.play_on_title,
                      onPressed: () => unawaited(_playOn(photo.entry.path)),
                    ),
                  if (photo != null && stereoPair != null)
                    IconButton(
                      key: const Key('apple_spatial_view_3d'),
                      icon: const Icon(Icons.view_in_ar_rounded),
                      tooltip: context.t.apple_spatial_view_3d,
                      onPressed: () =>
                          unawaited(_openStereo(photo.entry.path, StereoPhotoRequest.heic(stereoPair), url: photo.url)),
                    ),
                  if (photo != null && stereoPhoto != null)
                    IconButton(
                      key: const Key('apple_spatial_view_3d'),
                      icon: const Icon(Icons.view_in_ar_rounded),
                      tooltip: sbsRequest != null
                          ? context.t.apple_spatial_view_3d
                          : context.t.ai_immersive_newer_version,
                      onPressed: sbsRequest == null
                          ? null
                          : () => unawaited(
                              _openStereo(photo.entry.path, StereoPhotoRequest.sbs(sbsRequest), url: photo.url),
                            ),
                    ),
                  if (photo != null && stackedFormat != null)
                    IconButton(
                      key: const Key('apple_spatial_view_3d'),
                      icon: const Icon(Icons.view_in_ar_rounded),
                      tooltip: context.t.apple_spatial_view_3d,
                      onPressed: () => unawaited(
                        _openStereo(
                          photo.entry.path,
                          StereoPhotoRequest.flat3d(Flat3dRequest(stackedFormat)),
                          url: photo.url,
                        ),
                      ),
                    ),
                  if (photo != null && version != null)
                    IconButton(
                      key: const Key('ai_immersive_view_3d_version'),
                      icon: const Icon(Icons.view_in_ar_outlined),
                      tooltip: versionRequest != null
                          ? context.t.ai_immersive_view_3d_version
                          : context.t.ai_immersive_newer_version,
                      onPressed: versionRequest == null
                          ? null
                          : () => unawaited(
                              _openStereo(
                                version.entry.path,
                                StereoPhotoRequest.sbs(versionRequest),
                                url: widget.folder?.urls[version.entry.path],
                              ),
                            ),
                    ),
                  if (photo != null && scene != null)
                    AiSceneButton(
                      xmp: scene,
                      fileSize: photo.entry.size,
                      open: (stereo) => _openStereo(photo.entry.path, stereo, url: photo.url),
                    ),
                  if (photo != null && sceneVersion != null)
                    AiSceneButton(
                      xmp: sceneVersion.xmp as SceneXmp,
                      fromOriginal: true,
                      fileSize: sceneVersion.entry.size,
                      open: (stereo) => _openStereo(
                        sceneVersion.entry.path,
                        stereo,
                        url: widget.folder?.urls[sceneVersion.entry.path],
                      ),
                    ),
                  if (photo != null && panoramaVersion != null)
                    IconButton(
                      key: const Key('ai_immersive_view_360_version'),
                      icon: const Icon(Icons.panorama_photosphere_outlined),
                      tooltip: context.t.ai_immersive_view_360_version,
                      onPressed: () => unawaited(_openPanoramaVersion(panoramaVersion)),
                    ),
                  // "View on a big screen" on a Meta Quest, for an ordinary photo once its file was read: whole on a
                  // large flat screen that the grips move and resize, then the other photos of the folder with
                  // previous, next and the slideshow (issue 19)
                  if (photo != null && isHorizonOs && _canRotate && !relayed)
                    IconButton(
                      key: const Key('network_photo_big_screen'),
                      icon: const Icon(Icons.fit_screen_rounded),
                      tooltip: context.t.immersive_view_big_screen,
                      onPressed: () => unawaited(
                        _openStereo(photo.entry.path, const StereoPhotoRequest.bigScreen(), url: photo.url),
                      ),
                    ),
                  if (photo != null && reliefGate.visible)
                    AiReliefButton(
                      gate: reliefGate,
                      mode: reliefMode,
                      strength: reliefStrength,
                      target: ReliefTarget(
                        identity: () async => reliefIdentityOfShareFile(
                          sourceId: widget.sourceId,
                          path: widget.path,
                          size: photo.entry.size,
                          modified: photo.entry.modified,
                        ),
                        quarterTurns: () async => turns,
                        open: (stereo) => _openStereo(photo.entry.path, stereo, url: photo.url),
                      ),
                    ),
                  if (photo != null && is360)
                    IconButton(
                      icon: const Icon(Icons.threesixty_rounded),
                      tooltip: '360°',
                      onPressed: () => unawaited(_open360(photo)),
                    ),
                  if (photo != null && spatialPhoto != null)
                    SpatialPhotoIconButton(
                      // The picture the page shows, from the image cache: the frame whole, at most 4096 pixels
                      onOpen: () => ref.read(spatialSharePhotoOpenerProvider)(
                        context,
                        networkPhotoImage(photo.url, mimeType: photo.entry.mimeType, size: photo.entry.size),
                        photo.entry.name,
                        spatialPhoto,
                      ),
                    ),
                  if (photo != null && spatialConvert != null)
                    SpatialConvertPhotoButton(
                      key: ValueKey('spatial-convert:${photo.entry.path}'),
                      sphere: spatialConvert == ConversionKind.stereoPanoramaFromPanorama,
                      run: () => runShareSpatialConversion(
                        this.context,
                        ref,
                        photo.entry,
                        neighbours: widget.folder?.entries,
                        imageOf: (url, file) => networkPhotoImage(url, mimeType: file.mimeType, size: file.size),
                        kind: spatialConvert,
                      ),
                    ),
                  // Immuch360 Desktop: the versions of the photo on its share, and its original for a version
                  // (lib/desktop/ai/library/share_versions_button.dart)
                  if (CurrentPlatform.isDesktop && photo != null && !relayed)
                    DesktopShareVersionsButton(
                      key: ValueKey('versions:${photo.entry.path}'),
                      entry: photo.entry,
                      neighbours: widget.folder?.entries,
                    ),
                  // Immuch360 Desktop: the window in full screen (lib/desktop/window/full_screen.dart)
                  if (CurrentPlatform.isDesktop) const DesktopFullScreenButton(),
                  if (photo != null && (!is360 || canUpload || makeImmersive != null || enhance))
                    PopupMenuButton<void>(
                      tooltip: context.t.more,
                      itemBuilder: (context) => [
                        if (!is360)
                          PopupMenuItem<void>(
                            onTap: () => unawaited(_open360(photo)),
                            child: ListTile(
                              leading: const Icon(Icons.threesixty_rounded),
                              title: Text(context.t.view_as_360),
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        if (canUpload)
                          PopupMenuItem<void>(
                            // One upload from the shares at a time
                            enabled: !isUploading,
                            onTap: () =>
                                unawaited(uploadNetworkEntries(this.context, ref, widget.sourceId, [photo.entry])),
                            child: ListTile(
                              leading: const Icon(Icons.backup_outlined),
                              title: Text(context.t.network_upload_action),
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        if (makeImmersive != null)
                          desktopShareMakeImmersiveMenuItem(
                            context,
                            makeImmersive,
                            onOpen: () =>
                                unawaited(ref.read(shareConversionOpenerProvider)(this.context, [photo.entry])),
                          ),
                        if (enhance)
                          desktopShareEnhanceMenuItem(
                            context,
                            onOpen: () => unawaited(ref.read(shareEnhanceOpenerProvider)(this.context, [photo.entry])),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        );
        return Scaffold(
          backgroundColor: Colors.black,
          extendBodyBehindAppBar: true,
          appBar: PreferredSize(
            preferredSize: appBar.preferredSize,
            child: Focus(focusNode: _appBarFocus, onKeyEvent: _onAppBarKey, child: appBar),
          ),
          body: photo != null
              // Immuch360 Desktop: previous and next for the mouse (lib/desktop/window/hover_chevrons.dart)
              ? CurrentPlatform.isDesktop
                    ? withDesktopPageChevrons(
                        // Copy and Copy name of a right click, Control C (lib/desktop/clipboard)
                        withDesktopViewerCopy(
                          copy: (context) => copyEntriesToClipboard(context, ref, [photo.entry]),
                          name: () => photo.entry.name,
                          child: _buildPhoto(photo, turns),
                        ),
                        canNavigate: (step) =>
                            networkFolderNeighbourRoute(widget.sourceId, widget.folder, widget.path, step) != null,
                        onNavigate: _openNeighbour,
                      )
                    : _buildPhoto(photo, turns)
              : snapshot.connectionState != ConnectionState.done
              ? const NetworkLoadingView(color: Colors.white70)
              : Focus(
                  focusNode: _errorFocus,
                  child: NetworkErrorView(
                    error: snapshot.error ?? 'unknown error',
                    onRetry: _retry,
                    color: Colors.white70,
                  ),
                ),
        );
      },
    );

    return PopScope(
      // On a TV, Back from the app bar goes back to the photo first, then a photo zoomed in shows whole
      canPop: !tvMode || (!_appBarFocus.hasFocus && !_zoomed),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (!_appBarFocus.hasFocus && tvViewZoomed(_transformation)) {
            tvViewZoomReset(_transformation);
          }
          _rootFocus.requestFocus();
        }
      },
      child: Focus(focusNode: _rootFocus, autofocus: true, onKeyEvent: _onKey, child: page),
    );
  }

  Widget _buildPhoto(_Photo photo, int turns) {
    final image = networkPhotoImage(photo.url, mimeType: photo.entry.mimeType, size: photo.entry.size);
    _listenToImage(image);
    final zoom = _desktopZoom;
    if (zoom != null) {
      return _buildDesktopPhoto(photo, image, turns, zoom);
    }
    return GestureDetector(
      onDoubleTapDown: (details) => _doubleTapPosition = details.localPosition,
      onDoubleTap: _onDoubleTap,
      child: InteractiveViewer(
        key: _viewerKey,
        transformationController: _transformation,
        maxScale: 8,
        child: SizedBox.expand(
          // Turned as a layout (the one-key rotation): the screen's box goes to the image with its sides swapped for
          // an odd number of turns, so that the turned photo fits it whole; no decode, no copy
          child: RotatedBox(
            quarterTurns: turns,
            child: Image(
              image: image,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              // A TIFF decoded on the device says so while its file comes and decodes
              loadingBuilder: (context, child, progress) => progress == null
                  ? child
                  : image is NetworkTiffImage
                  ? TiffDecodingView(progress: progress, color: Colors.white70)
                  : const NetworkLoadingView(color: Colors.white70),
              errorBuilder: (context, error, _) => NetworkErrorView(error: error, color: Colors.white70),
            ),
          ),
        ),
      ),
    );
  }

  /// The pixels of the photo, turned as shown: those its file declares, else those decoded
  Size? _pixelsOf(int turns) {
    final width = _info?.frameWidth;
    final height = _info?.frameHeight;
    final pixels = width != null && height != null && width > 0 && height > 0
        ? Size(width.toDouble(), height.toDouble())
        : _imageSize;
    if (pixels == null) {
      return null;
    }
    // The decoded picture gives the shape, the file the size: its EXIF orientation may have swapped its sides
    final decoded = _imageSize;
    final shaped = decoded != null && (decoded.width > decoded.height) != (pixels.width > pixels.height)
        ? Size(pixels.height, pixels.width)
        : pixels;
    return turns.isOdd ? Size(shaped.height, shaped.width) : shaped;
  }

  /// Immuch360 Desktop: the photo under the zoom of a computer; once zoomed in, the same photo decoded at up to
  /// [desktopZoomedFlatSize] lies over it, from its first frame, and nothing changes if it does not come
  Widget _buildDesktopPhoto(_Photo photo, ImageProvider image, int turns, DesktopZoomController zoom) {
    final decoded = _imageSize;
    final larger =
        _zoomedOnce && decoded != null && decoded.longestSide >= _maxFlatSize - 1 && image is! NetworkTiffImage;
    return DesktopZoomView(
      controller: zoom,
      pixelSize: _pixelsOf(turns),
      child: RotatedBox(
        quarterTurns: turns,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image(
              image: image,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              loadingBuilder: (context, child, progress) => progress == null
                  ? child
                  : image is NetworkTiffImage
                  ? TiffDecodingView(progress: progress, color: Colors.white70)
                  : const NetworkLoadingView(color: Colors.white70),
              errorBuilder: (context, error, _) => NetworkErrorView(error: error, color: Colors.white70),
            ),
            if (larger)
              Image(
                key: const Key('network_photo_zoomed'),
                image: networkPhotoImage(
                  photo.url,
                  mimeType: photo.entry.mimeType,
                  size: photo.entry.size,
                  maxSide: desktopZoomedFlatSize,
                ),
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                frameBuilder: (context, child, frame, _) => frame == null ? const SizedBox.shrink() : child,
                errorBuilder: (context, error, _) => const SizedBox.shrink(),
              ),
          ],
        ),
      ),
    );
  }
}
