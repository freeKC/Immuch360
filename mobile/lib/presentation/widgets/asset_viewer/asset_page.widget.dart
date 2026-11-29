import 'dart:async';
import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/gestures.dart' show Drag, kTouchSlop;
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/desktop/ai/sbs_view_modes.dart';
import 'package:immich_mobile/desktop/video/av2_gate.dart';
import 'package:immich_mobile/desktop/window/desktop_photo_zoom.dart';
import 'package:immich_mobile/desktop/window/video_double_click.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/events.model.dart';
import 'package:immich_mobile/domain/services/tiff_photos.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/domain/utils/event_stream.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/extensions/scroll_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/asset_details.widget.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/asset_stack.provider.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/asset_stack.widget.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/ocr_overlay.widget.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/video_viewer.widget.dart';
import 'package:immich_mobile/presentation/widgets/images/file_tiff_image.dart';
import 'package:immich_mobile/presentation/widgets/images/image_provider.dart';
import 'package:immich_mobile/presentation/widgets/images/local_image_provider.dart';
import 'package:immich_mobile/presentation/widgets/images/progressive_image.widget.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail.widget.dart';
import 'package:immich_mobile/presentation/widgets/images/tiff_views.dart';
import 'package:immich_mobile/providers/asset_viewer/asset_viewer.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/is_motion_video_playing.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/view_rotation.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/play_on_screen/screen_play_no_loop.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_file_path.provider.dart';
import 'package:immich_mobile/widgets/common/immich_loading_indicator.dart';
import 'package:immich_mobile/widgets/photo_view/photo_view.dart';

enum _DragIntent { none, scroll, dismiss }

/// The pixel size of the original of [asset], turned by [quarterTurns] as the viewer shows it; null when unknown. The
/// desktop zoom shows these pixels one to one at 100 % (lib/desktop/window/desktop_photo_zoom.dart).
Size? desktopOriginalPixelsOf(BaseAsset asset, int quarterTurns) {
  final width = asset.width;
  final height = asset.height;
  if (width == null || height == null || width <= 0 || height <= 0) {
    return null;
  }
  return quarterTurns.isOdd ? Size(height.toDouble(), width.toDouble()) : Size(width.toDouble(), height.toDouble());
}

/// Whether the line "Shown as the server's preview: this device does not decode TIFF" was said in this session (see
/// photoDecodePath): once, whatever the number of TIFFs shown after; the details say it for each
@visibleForTesting
var serverJpegNoticeShown = false;

class AssetPage extends ConsumerStatefulWidget {
  final int index;
  final int heroOffset;
  final void Function(int direction)? onTapNavigate;

  /// The controller of the photo of this page once built ([attached]), and again once the page goes: the viewer zooms
  /// and moves the photo on screen with the keys of a TV remote (see tv_photo_zoom.dart)
  final void Function(PhotoViewControllerBase controller, {required bool attached})? onPhotoController;

  /// Immuch360 Desktop: the zoom of the photo of this page, once the page is built and again once it goes, for the
  /// keys of the viewer (lib/desktop/window/desktop_photo_zoom.dart)
  final void Function(DesktopZoomTarget zoom, {required bool attached})? onDesktopZoom;

  const AssetPage({
    super.key,
    required this.index,
    required this.heroOffset,
    this.onTapNavigate,
    this.onPhotoController,
    this.onDesktopZoom,
  });

  @override
  ConsumerState createState() => _AssetPageState();
}

class _AssetPageState extends ConsumerState<AssetPage> {
  PhotoViewControllerBase? _viewController;
  StreamSubscription? _scaleBoundarySub;
  StreamSubscription? _eventSubscription;

  AssetViewerStateNotifier get _viewer => ref.read(assetViewerProvider.notifier);

  late PhotoViewControllerValue _initialPhotoViewState;

  bool _showingDetails = false;
  bool _isZoomed = false;
  bool _restoreControlsAfterZoom = false;
  // Frozen during dismiss drag + settle to prevent widget tree swap mid-animation.
  bool _wasMotionPlayingAtDismiss = false;
  bool _isDismissAnimating = false;

  final _scrollController = SnapScrollController();
  double _snapOffset = 0.0;
  static const double _maxImagePixelSize = 12.0;

  DragStartDetails? _dragStart;
  _DragIntent _dragIntent = _DragIntent.none;
  Drag? _drag;

  BaseAsset? _asset;

  /// Immuch360 Desktop: the zoom of the mouse, the wheel and the keyboard, on the controller of the photo shown
  /// (lib/desktop/window/desktop_photo_zoom.dart); none on the phones, the TV and the Quest
  final _desktopZoom = CurrentPlatform.isDesktop ? PhotoViewZoomTarget() : null;

  /// The photo, by its hero tag, whose original is loaded since it was zoomed in, "Load original image" off: the
  /// preview alone would only grow blurred
  String? _zoomOriginalOf;

  /// The asset shown, a child of its stack included, as of the last build
  BaseAsset? _shownAsset;

  @override
  void initState() {
    super.initState();
    _eventSubscription = EventStream.shared.listen(_onEvent);
    _asset = ref.read(timelineServiceProvider).getAssetSafe(widget.index);
    final zoom = _desktopZoom;
    if (zoom != null) {
      widget.onDesktopZoom?.call(zoom, attached: true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) {
        return;
      }
      _scrollController.snapPosition.snapOffset = _snapOffset;
      if (_showingDetails && _snapOffset > 0) {
        _scrollController.jumpTo(_snapOffset);
      }
    });
  }

  @override
  void didUpdateWidget(AssetPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      _asset = ref.read(timelineServiceProvider).getAssetSafe(widget.index);
    }
  }

  @override
  void dispose() {
    final controller = _viewController;
    if (controller != null) {
      widget.onPhotoController?.call(controller, attached: false);
    }
    _scrollController.dispose();
    final zoom = _desktopZoom;
    if (zoom != null) {
      widget.onDesktopZoom?.call(zoom, attached: false);
      zoom.dispose();
    }
    unawaited(_scaleBoundarySub?.cancel());
    unawaited(_eventSubscription?.cancel());
    super.dispose();
  }

  void _onEvent(Event event) {
    switch (event) {
      case ViewerShowDetailsEvent():
        _showDetails();
      case ViewerHideDetailsEvent():
        _hideDetails();
      case TimelineReloadEvent():
        final asset = ref.read(timelineServiceProvider).getAssetSafe(widget.index);
        if (asset != _asset) {
          _resetZoom();
          setState(() => _asset = asset);
        }
      default:
    }
  }

  void _resetZoom() {
    _isZoomed = false;
    _viewer.setZoomed(false);
  }

  void _showDetails() {
    if (!_scrollController.hasClients || _snapOffset <= 0) {
      return;
    }
    _viewer.setShowingDetails(true);
    unawaited(_scrollController.animateTo(_snapOffset, duration: Durations.medium2, curve: Curves.easeOutCubic));
  }

  void _hideDetails() {
    if (!_scrollController.hasClients) {
      return;
    }
    _viewer.setShowingDetails(false);
    unawaited(_scrollController.animateTo(0, duration: Durations.medium2, curve: Curves.easeOutCubic));
  }

  bool _willClose(double scrollVelocity) =>
      _scrollController.hasClients &&
      _snapOffset > 0 &&
      _scrollController.position.pixels < _snapOffset &&
      SnapScrollPhysics.target(_scrollController.position, scrollVelocity, _snapOffset) <
          SnapScrollPhysics.minSnapDistance;

  void _syncShowingDetails() {
    final offset = _scrollController.offset;
    if (offset > SnapScrollPhysics.minSnapDistance) {
      _viewer.setShowingDetails(true);
    } else if (offset < SnapScrollPhysics.minSnapDistance - kTouchSlop) {
      _viewer.setShowingDetails(false);
    }
  }

  void _beginDrag(DragStartDetails details) {
    _dragStart = details;

    if (_viewController != null) {
      _initialPhotoViewState = _viewController!.value;
    }

    if (_showingDetails) {
      _dragIntent = _DragIntent.scroll;
      _startProxyDrag();
    }
  }

  void _startProxyDrag() {
    if (_scrollController.hasClients && _dragStart != null) {
      _drag = _scrollController.position.drag(_dragStart!, () => _drag = null);
    }
  }

  void _updateDrag(DragUpdateDetails details) {
    if (_dragStart == null) {
      return;
    }

    if (_dragIntent == _DragIntent.none) {
      _dragIntent = switch ((details.globalPosition - _dragStart!.globalPosition).dy) {
        < 0 => _DragIntent.scroll,
        > 0 => _DragIntent.dismiss,
        _ => _DragIntent.none,
      };
      if (_dragIntent == _DragIntent.dismiss) {
        _wasMotionPlayingAtDismiss = ref.read(isPlayingMotionVideoProvider);
      }
    }

    switch (_dragIntent) {
      case _DragIntent.none:
      case _DragIntent.scroll:
        if (_drag == null) {
          _startProxyDrag();
        }
        _drag?.update(details);

        _syncShowingDetails();
      case _DragIntent.dismiss:
        _handleDragDown(context, details.localPosition - _dragStart!.localPosition);
    }
  }

  void _endDrag(DragEndDetails details) {
    if (_dragStart == null) {
      return;
    }

    final start = _dragStart;
    _dragStart = null;

    final intent = _dragIntent;
    _dragIntent = _DragIntent.none;

    switch (intent) {
      case _DragIntent.none:
      case _DragIntent.scroll:
        final scrollVelocity = -(details.primaryVelocity ?? 0.0);
        _viewer.setShowingDetails(!_willClose(scrollVelocity));

        _drag?.end(details);
        _drag = null;
      case _DragIntent.dismiss:
        const popThreshold = 75.0;
        if (details.localPosition.dy - start!.localPosition.dy > popThreshold) {
          unawaited(context.maybePop());
          return;
        }
        _viewer.setOpacity(1.0);
        _isDismissAnimating = true;
        unawaited(
          _viewController
              ?.animateMultiple(
                position: _initialPhotoViewState.position,
                scale: _viewController?.initialScale ?? _initialPhotoViewState.scale,
                rotation: _initialPhotoViewState.rotation,
              )
              .whenComplete(() {
                if (!mounted) {
                  return;
                }
                setState(() => _isDismissAnimating = false);
              }),
        );
    }
  }

  void _onDragStart(
    BuildContext context,
    DragStartDetails details,
    PhotoViewControllerBase controller,
    PhotoViewScaleStateController scaleStateController,
  ) {
    if (!_showingDetails && _isZoomed) {
      return;
    }
    _beginDrag(details);
  }

  void _onDragUpdate(BuildContext context, DragUpdateDetails details, PhotoViewControllerValue _) =>
      _updateDrag(details);

  void _onDragEnd(BuildContext context, DragEndDetails details, PhotoViewControllerValue _) => _endDrag(details);

  void _onDragCancel() => _endDrag(DragEndDetails(primaryVelocity: 0.0));

  void _handleDragDown(BuildContext context, Offset delta) {
    const dragRatio = 0.2;

    final distance = delta.dy.abs();
    final maxScaleDistance = context.height * 0.5;
    final scaleReduction = (distance / maxScaleDistance).clamp(0.0, dragRatio);
    final initialScale = _viewController?.initialScale ?? _initialPhotoViewState.scale;
    final updatedScale = initialScale != null ? initialScale * (1.0 - scaleReduction) : null;

    final opacity = 1.0 - (scaleReduction / dragRatio);

    _viewController?.updateMultiple(position: _initialPhotoViewState.position + delta, scale: updatedScale);
    _viewer.setOpacity(opacity);
  }

  void _onTapUp(BuildContext context, TapUpDetails details, PhotoViewControllerValue controllerValue) =>
      _onTap(context, details);

  void _onTap(BuildContext context, TapUpDetails details) {
    if (_showingDetails || _dragStart != null) {
      return;
    }

    _restoreControlsAfterZoom = false;

    final tapToNavigate = ref.read(appConfigProvider).viewer.tapToNavigate;
    if (!tapToNavigate) {
      _viewer.toggleControls();
      return;
    }

    final tapX = details.globalPosition.dx;
    final screenWidth = context.width;

    // Navigate if the user taps in the leftmost or rightmost quarter of the screen
    final tappedLeftSide = tapX < screenWidth / 4;
    final tappedRightSide = tapX > screenWidth * (3 / 4);

    if (tappedLeftSide) {
      widget.onTapNavigate?.call(-1);
    } else if (tappedRightSide) {
      widget.onTapNavigate?.call(1);
    } else {
      _viewer.toggleControls();
    }
  }

  void _onLongPress(BuildContext context, LongPressStartDetails details, PhotoViewControllerValue controllerValue) =>
      ref.read(isPlayingMotionVideoProvider.notifier).playing = true;

  void _onScaleStateChanged(PhotoViewScaleState scaleState) {
    _isZoomed = scaleState == PhotoViewScaleState.zoomedIn || scaleState == PhotoViewScaleState.covering;
    _viewer.setZoomed(_isZoomed);
    // Immuch360 Desktop: zoomed in, the original replaces the preview (see getFullImageProvider)
    final shown = _shownAsset;
    if (CurrentPlatform.isDesktop && _isZoomed && shown != null && _zoomOriginalOf != shown.heroTag && mounted) {
      setState(() => _zoomOriginalOf = shown.heroTag);
    }

    if (scaleState != PhotoViewScaleState.initial) {
      if (_dragStart == null) {
        _restoreControlsAfterZoom |= ref.read(assetViewerProvider).showingControls;
        _viewer.setControls(false);
      }
      return;
    }

    if (!_showingDetails && _restoreControlsAfterZoom) {
      _viewer.setControls(true);
    }

    _restoreControlsAfterZoom = false;
  }

  void _listenForScaleBoundaries(PhotoViewControllerBase? controller) {
    unawaited(_scaleBoundarySub?.cancel());
    _scaleBoundarySub = null;
    if (controller == null || controller.scaleBoundaries != null) {
      return;
    }
    _scaleBoundarySub = controller.outputStateStream.listen((_) {
      if (controller.scaleBoundaries != null) {
        unawaited(_scaleBoundarySub?.cancel());
        _scaleBoundarySub = null;
        if (mounted) {
          setState(() {});
        }
      }
    });
  }

  double _getImageHeight(double maxWidth, double maxHeight, BaseAsset? asset, int quarterTurns) {
    final sb = _viewController?.scaleBoundaries;
    if (sb != null) {
      return sb.childSize.height * sb.initialScale;
    }

    if (asset == null || asset.width == null || asset.height == null) {
      return maxHeight;
    }

    // A photo turned by the one-key rotation is as high as it is wide
    final r = quarterTurns.isOdd ? asset.height! / asset.width! : asset.width! / asset.height!;
    return math.min(maxWidth / r, maxHeight);
  }

  /// Tells once in the session, in a line that goes away by itself, that a TIFF ([asset]) shows as the server's JPEG
  void _noticeServerJpeg(BaseAsset asset) {
    if (asset.remoteId == null || serverJpegNoticeShown) {
      return;
    }
    serverJpegNoticeShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.t.tiff_server_preview_notice)));
      }
    });
  }

  void _onPageBuild(PhotoViewControllerBase controller) {
    _viewController = controller;
    _desktopZoom?.attach(controller);
    widget.onPhotoController?.call(controller, attached: true);
    _listenForScaleBoundaries(controller);
  }

  Widget _buildPhotoView({
    required BaseAsset asset,
    required PhotoViewHeroAttributes? heroAttributes,
    required bool isCurrent,
    required bool isPlayingMotionVideo,
    required String? localFilePath,
    required Size? remoteThumbnailSize,
    required int quarterTurns,
  }) {
    final size = context.sizeData;
    final imageProvider = getFullImageProvider(
      asset,
      size: size,
      localFilePath: localFilePath,
      remoteThumbnailSize: remoteThumbnailSize,
      zoomOriginal: CurrentPlatform.isDesktop && _zoomOriginalOf == asset.heroTag && !isPlayingMotionVideo,
    );

    // Immuch360 Desktop: a photo of two eyes side by side, one eye, both, each in turn or in red and cyan, in the mode of
    // the top bar (lib/desktop/ai/sbs_view_modes.dart); a photo turned by the user stays flat
    final sbsPhoto = CurrentPlatform.isDesktop && quarterTurns == 0 && !isPlayingMotionVideo
        ? desktopSbsPhotoOf(ref, asset)
        : null;
    if (sbsPhoto != null) {
      final sbsMode = ref.watch(sbsViewModeProvider);
      return ProgressiveImage(
        provider: imageProvider,
        builder: (context, provider) => PhotoView.customChild(
          // A view of its own per mode: each mode has its own size, which the scale of the view starts from
          key: Key('${asset.heroTag}_${sbsMode.name}'),
          childSize: desktopSbsShownSize(asset, sbsPhoto, sbsMode),
          onDragStart: _onDragStart,
          onDragUpdate: _onDragUpdate,
          onDragEnd: _onDragEnd,
          onDragCancel: _onDragCancel,
          onTapUp: _onTapUp,
          scaleStateChangedCallback: _onScaleStateChanged,
          heroAttributes: heroAttributes,
          filterQuality: FilterQuality.high,
          basePosition: Alignment.center,
          disableScaleGestures: _showingDetails,
          minScale: PhotoViewComputedScale.contained,
          maxScale: _maxImagePixelSize,
          initialScale: PhotoViewComputedScale.contained,
          tightMode: true,
          onPageBuild: _onPageBuild,
          enablePanAlways: true,
          desktopZoom: true,
          child: SbsPhotoView(
            image: provider,
            photo: sbsPhoto,
            mode: sbsMode,
            errorBuilder: (_) => Thumbnail.fromAsset(asset: asset, fit: BoxFit.contain),
          ),
        ),
      );
    }

    if (asset.isImage && !isPlayingMotionVideo) {
      // A TIFF of the device decoded in Dart says so while it decodes, and in its place when it does not decode
      final decodedInDart =
          (imageProvider is LocalFullImageProvider && imageProvider.decodeInDart) || imageProvider is FileTiffImage;
      return ProgressiveImage(
        provider: imageProvider,
        builder: (context, provider) => PhotoView(
          key: Key(asset.heroTag),
          index: widget.index,
          imageProvider: provider,
          quarterTurns: quarterTurns,
          heroAttributes: heroAttributes,
          loadingBuilder: (context, progress, index) => decodedInDart
              ? const TiffDecodingView(color: Colors.white70)
              : const Center(child: ImmichLoadingIndicator()),
          gaplessPlayback: true,
          filterQuality: FilterQuality.high,
          tightMode: true,
          enablePanAlways: true,
          desktopZoom: CurrentPlatform.isDesktop,
          maxScale: _maxImagePixelSize,
          disableScaleGestures: _showingDetails,
          scaleStateChangedCallback: _onScaleStateChanged,
          onPageBuild: _onPageBuild,
          onDragStart: _onDragStart,
          onDragUpdate: _onDragUpdate,
          onDragEnd: _onDragEnd,
          onDragCancel: _onDragCancel,
          onTapUp: _onTapUp,
          onLongPressStart: asset.isMotionPhoto ? _onLongPress : null,
          errorBuilder: (_, error, _) => SizedBox(
            width: size.width,
            height: size.height,
            child: error is TiffDecodeException
                ? const TiffUndecodedView(color: Colors.white70)
                : Thumbnail.fromAsset(asset: asset, fit: BoxFit.contain),
          ),
        ),
      );
    }

    final player = PhotoView.customChild(
      key: Key(asset.heroTag),
      childSize: asset.width != null && asset.height != null
          ? Size(asset.width!.toDouble(), asset.height!.toDouble())
          : null,
      onDragStart: _onDragStart,
      onDragUpdate: _onDragUpdate,
      onDragEnd: _onDragEnd,
      onDragCancel: _onDragCancel,
      onTapUp: _onTapUp,
      scaleStateChangedCallback: _onScaleStateChanged,
      heroAttributes: heroAttributes,
      filterQuality: FilterQuality.high,
      basePosition: Alignment.center,
      disableScaleGestures: _showingDetails,
      minScale: PhotoViewComputedScale.contained,
      maxScale: _maxImagePixelSize,
      initialScale: PhotoViewComputedScale.contained,
      tightMode: true,
      onPageBuild: _onPageBuild,
      enablePanAlways: true,
      // Immuch360 Desktop: a double click on a video goes full screen and never zooms (video_double_click.dart); a
      // motion photo playing stays a photo
      onDoubleTap: _showingDetails ? null : desktopVideoDoubleTapOf(context, ref, isVideo: asset.isVideo),
      child: NativeVideoViewer(
        key: _NativeVideoViewerKey(asset.heroTag),
        asset: asset,
        localFilePath: localFilePath,
        isCurrent: isCurrent,
        image: Image(image: imageProvider, fit: BoxFit.contain, alignment: Alignment.center),
        // A film resumes where it was left (see VideoWatchRecorder)
        watchProgress: true,
        // A video a phone opened on this screen plays once (screen_play_no_loop.provider.dart)
        loopOverride: asset.remoteId != null && ref.watch(screenPlayNoLoopAssetProvider) == asset.remoteId
            ? false
            : null,
      ),
    );
    // Immuch360 Desktop: an AV2 video (.ivf, .obu) plays once its decoder is there, its setting on and its speed told
    // (lib/desktop/video/av2_gate.dart); a phone says it plays on the computers. What shows in the place of the view
    // has the bars and the tap of the viewer.
    return Av2AssetGate.applies(asset)
        ? Av2AssetGate(
            asset: asset,
            isCurrent: isCurrent,
            onTapUp: (details) => _onTap(context, details),
            child: player,
          )
        : player;
  }

  /// Immuch360 Desktop: the wheel, the mouse and the trackpad zoom and pan a still photo (desktop_photo_zoom.dart),
  /// not over its details; a video and a motion photo playing keep what they do. [child] alone elsewhere.
  Widget _withDesktopZoom(
    BaseAsset asset, {
    required int quarterTurns,
    required bool isPlayingMotionVideo,
    required Widget child,
  }) {
    final zoom = _desktopZoom;
    if (zoom == null || !asset.isImage || isPlayingMotionVideo) {
      return child;
    }
    // A photo of two eyes side by side is laid out at the size of its pixels shown (sbsShownSize)
    final sbs = quarterTurns == 0 && desktopSbsPhotoOf(ref, asset) != null;
    zoom.originalPixels = sbs ? null : desktopOriginalPixelsOf(asset, quarterTurns);
    return DesktopPhotoZoom(target: zoom, enabled: !_showingDetails, child: child);
  }

  @override
  Widget build(BuildContext context) {
    final (currentAsset, thumbnailSize) = ref.watch(
      assetViewerProvider.select((s) => (s.currentAsset, s.thumbnailSize)),
    );
    _showingDetails = ref.watch(assetViewerProvider.select((s) => s.showingDetails));
    final stackIndex = ref.watch(assetViewerProvider.select((s) => s.stackIndex));
    final liveMotionPlaying = ref.watch(isPlayingMotionVideoProvider);
    // Preserve the playback status while dismissing to prevent switching views mid-animation.
    final isPlayingMotionVideo = (_dragIntent == _DragIntent.dismiss || _isDismissAnimating)
        ? _wasMotionPlayingAtDismiss
        : liveMotionPlaying;
    final timelineOrigin = ref.watch(timelineServiceProvider).origin;
    final showingOcr = ref.watch(assetViewerProvider.select((s) => s.showingOcr));

    final asset = _asset;
    if (asset == null) {
      return const Center(child: ImmichLoadingIndicator());
    }

    BaseAsset displayAsset = asset;
    final showAssetStack = ref.watch(timelineServiceProvider.select((s) => s.origin != TimelineOrigin.trash));
    final stackChildren = showAssetStack ? ref.watch(stackChildrenNotifier(asset)).valueOrNull : null;
    if (stackChildren != null && stackChildren.isNotEmpty) {
      final safeStackIndex = stackIndex.clamp(0, stackChildren.length - 1);
      displayAsset = stackChildren.elementAt(safeStackIndex);
    }

    _shownAsset = displayAsset;
    final isCurrent = currentAsset != null && currentAsset.refersToSameAsset(displayAsset);
    // A TIFF of the server on Android shows as the JPEG the server made of it: told once in the session, as it shows
    if (isCurrent && photoDecodePathOfAsset(displayAsset) == PhotoDecodePath.serverPreview) {
      _noticeServerJpeg(displayAsset);
    }

    // The one-key rotation (view_rotation.provider.dart): none for anything but a flat photo, whatever is kept for it
    final quarterTurns = ref.watch(displayQuarterTurnsProvider(displayAsset));
    // Immuch360 Desktop: another view mode of a photo of two eyes side by side, or a mode picked for one told by its
    // name, gives a new view, contained, which does not say so itself
    if (CurrentPlatform.isDesktop) {
      ref.listen(sbsViewModeProvider, (_, _) => _resetZoom());
      ref.listen(sbsChosenPhotosProvider, (_, _) => _resetZoom());
    }
    // The details sit under the photo: once turned, its height is known after the next layout
    ref.listen(displayQuarterTurnsProvider(displayAsset), (_, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {});
        }
      });
    });

    final viewportWidth = MediaQuery.widthOf(context);
    final viewportHeight = MediaQuery.heightOf(context);
    final imageHeight = _getImageHeight(viewportWidth, viewportHeight, displayAsset, quarterTurns);

    final detailsOffset = (viewportHeight + imageHeight - kMinInteractiveDimension) / 2;
    final snapTarget = viewportHeight / 3;

    _snapOffset = detailsOffset - snapTarget;

    if (_scrollController.hasClients) {
      _scrollController.snapPosition.snapOffset = _snapOffset;
    }

    final viewIntentFilePath = timelineOrigin == TimelineOrigin.deepLink ? ref.watch(viewIntentFilePathProvider) : null;

    return Stack(
      children: [
        SingleChildScrollView(
          controller: _scrollController,
          physics: const SnapScrollPhysics(),
          child: ColoredBox(
            color: _showingDetails ? Colors.black : Colors.transparent,
            child: Stack(
              children: [
                SizedBox(
                  width: viewportWidth,
                  height: viewportHeight,
                  child: _withDesktopZoom(
                    displayAsset,
                    quarterTurns: quarterTurns,
                    isPlayingMotionVideo: isPlayingMotionVideo,
                    child: _buildPhotoView(
                      asset: displayAsset,
                      heroAttributes: isCurrent
                          ? PhotoViewHeroAttributes(tag: '${asset.heroTag}_${widget.heroOffset}')
                          : null,
                      isCurrent: isCurrent,
                      isPlayingMotionVideo: isPlayingMotionVideo,
                      localFilePath: viewIntentFilePath,
                      remoteThumbnailSize: thumbnailSize,
                      quarterTurns: quarterTurns,
                    ),
                  ),
                ),
                // The text boxes are those of the picture as the server holds it: not drawn over a turned one
                if (showingOcr && quarterTurns == 0 && displayAsset.width != null && displayAsset.height != null)
                  Positioned.fill(
                    child: OcrOverlay(
                      asset: displayAsset,
                      imageSize: Size(displayAsset.width!.toDouble(), displayAsset.height!.toDouble()),
                      viewportSize: Size(viewportWidth, viewportHeight),
                      controller: _viewController,
                    ),
                  ),
                IgnorePointer(
                  ignoring: !_showingDetails,
                  child: Column(
                    children: [
                      SizedBox(height: detailsOffset),
                      GestureDetector(
                        onVerticalDragStart: _beginDrag,
                        onVerticalDragUpdate: _updateDrag,
                        onVerticalDragEnd: _endDrag,
                        onVerticalDragCancel: _onDragCancel,
                        child: AnimatedOpacity(
                          opacity: _showingDetails ? 1.0 : 0.0,
                          duration: Durations.short2,
                          child: _showingDetails
                              ? AssetDetails(asset: displayAsset, minHeight: viewportHeight - snapTarget)
                              : SizedBox(height: viewportHeight - snapTarget),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (stackChildren != null && stackChildren.isNotEmpty)
          Positioned(
            left: 0,
            right: 0,
            bottom: context.padding.bottom,
            child: AssetStackRow(stack: stackChildren),
          ),
      ],
    );
  }
}

// A global key is used for video viewers to prevent them from being
// unnecessarily recreated. They're quite expensive, and maintain internal
// state. This can cause videos to restart multiple times during normal usage,
// like a hero animation.
//
// A plain ValueKey is insufficient, as it does not allow widgets to reparent. A
// GlobalObjectKey is fragile, as it checks if the given objects are identical,
// rather than equal. Hero tags are created with string interpolation, which
// prevents Dart from interning them. As such, hero tags are not identical, even
// if they are equal.
class _NativeVideoViewerKey extends GlobalKey {
  final String value;

  const _NativeVideoViewerKey(this.value) : super.constructor();

  @override
  bool operator ==(Object other) => other is _NativeVideoViewerKey && other.value == value;

  @override
  int get hashCode => value.hashCode;
}
