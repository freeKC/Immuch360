import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/desktop/clipboard/clipboard_copy.dart';
import 'package:immich_mobile/desktop/clipboard/viewer_copy.dart';
import 'package:immich_mobile/desktop/window/desktop_photo_zoom.dart';
import 'package:immich_mobile/desktop/window/desktop_shortcuts.dart';
import 'package:immich_mobile/desktop/window/hover_chevrons.dart';
import 'package:immich_mobile/domain/models/album/album.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/events.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/domain/utils/event_stream.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/extensions/scroll_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/actions/delete.action.dart';
import 'package:immich_mobile/presentation/widgets/action_buttons/download_status_floating_button.widget.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/asset_page.widget.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/asset_preloader.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/asset_stack.provider.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/rotate_button.widget.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/tv_zoom_button.widget.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/viewer_bottom_app_bar.widget.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/viewer_top_app_bar.widget.dart';
import 'package:immich_mobile/presentation/widgets/play_on_screen/screen_play_sphere_opener.dart';
import 'package:immich_mobile/presentation/widgets/splat/splat_photo_button.dart';
import 'package:immich_mobile/presentation/widgets/tv/remote_keys.dart';
import 'package:immich_mobile/presentation/widgets/tv/remote_seek_series.dart';
import 'package:immich_mobile/presentation/widgets/tv/tv_photo_zoom.dart';
import 'package:immich_mobile/presentation/widgets/watch_progress/resume_notice.widget.dart';
import 'package:immich_mobile/providers/asset_viewer/asset_viewer.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';
import 'package:immich_mobile/providers/asset_viewer/view_rotation.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/viewer_pointer.provider.dart';
import 'package:immich_mobile/providers/cast.provider.dart';
import 'package:immich_mobile/providers/infrastructure/current_album.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/routes.provider.dart';
import 'package:immich_mobile/providers/splat/splat_photo.provider.dart';
import 'package:immich_mobile/utils/system_ui.utils.dart';
import 'package:immich_mobile/widgets/photo_view/photo_view.dart';

/// Moves the asset viewer on screen to another asset of its timeline, for what follows the timeline away from the
/// viewer: the immersive viewer of the Meta Quest goes through it on its own (see TimelineImmersiveNavigator), and the
/// asset viewer shows the asset it closed on. Each asset viewer route has its own (see [AssetViewerPage]), read when
/// the immersive viewer opens: a viewer stacked over another one later does not take its place.
///
/// The immersive viewer searches the very timeline of the asset viewer, whose buffer the pages are built from (see
/// TimelineService.getAssetSafe): a search leaves that buffer where it looked, possibly far from the page on screen.
/// Both moves load the timeline around their page first, see [jumpTo] and [recenter].
class AssetViewerJump {
  _AssetViewerState? _viewer;

  /// The index in the timeline of the asset on screen, null when no viewer is there
  int? get currentIndex => _viewer?._currentPage;

  /// Shows the asset at [index] of the timeline, as a tap on the side of the viewer does, once the timeline is loaded
  /// around it. When it cannot go there (the timeline no longer has that index), and for the asset already on screen,
  /// the viewer stays where it is and loads the timeline around its page again, as [recenter] does. Nothing once the
  /// viewer is gone.
  Future<void> jumpTo(int index) async => _viewer?._jumpToLoaded(index);

  /// Loads the timeline around the asset on screen again, and what the viewer preloads around it, after something
  /// else read the timeline elsewhere
  Future<void> recenter() async => _viewer?._recenter();

  void _attach(_AssetViewerState viewer) => _viewer = viewer;

  void _detach(_AssetViewerState viewer) {
    if (identical(_viewer, viewer)) {
      _viewer = null;
    }
  }
}

/// The [AssetViewerJump] of the asset viewer on screen, overridden in each asset viewer route
final assetViewerJumpProvider = Provider<AssetViewerJump>((_) => AssetViewerJump());

@RoutePage()
class AssetViewerPage extends StatelessWidget {
  final int initialIndex;
  final TimelineService timelineService;
  final int? heroOffset;
  final RemoteAlbum? currentAlbum;

  const AssetViewerPage({
    super.key,
    required this.initialIndex,
    required this.timelineService,
    this.heroOffset,
    this.currentAlbum,
  });

  @override
  Widget build(BuildContext context) {
    // This is necessary to ensure that the timeline service is available
    // since the Timeline and AssetViewer are on different routes / Widget subtrees.
    return ProviderScope(
      overrides: [
        timelineServiceProvider.overrideWithValue(timelineService),
        currentRemoteAlbumScopedProvider.overrideWithValue(currentAlbum),
        assetViewerJumpProvider.overrideWith((_) => AssetViewerJump()),
      ],
      child: AssetViewer(initialIndex: initialIndex, heroOffset: heroOffset),
    );
  }
}

class AssetViewer extends ConsumerStatefulWidget {
  final int initialIndex;
  final int? heroOffset;

  const AssetViewer({super.key, required this.initialIndex, this.heroOffset});

  @override
  ConsumerState createState() => _AssetViewerState();

  /// Sets the asset and thumbnail size before opening the viewer.
  static void setAsset(WidgetRef ref, BaseAsset asset, {Size? thumbnailSize}) {
    ref.read(assetViewerProvider.notifier).reset();

    // Hide controls by default for videos
    if (asset.isVideo) {
      ref.read(assetViewerProvider.notifier).setControls(false);
    }

    ref.read(assetViewerProvider.notifier).setAsset(asset, thumbnailSize: thumbnailSize);
  }
}

class _AssetViewerState extends ConsumerState<AssetViewer> {
  static const _viewerOverlayStyle = SystemUiOverlayStyle(
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarIconBrightness: Brightness.light,
  );

  late final _heroOffset = widget.heroOffset ?? TabsRouterScope.of(context)?.controller.activeIndex ?? 0;
  late final _pageController = PageController(initialPage: widget.initialIndex);
  late final _preloader = AssetPreloader(timelineService: ref.read(timelineServiceProvider), mounted: () => mounted);

  late int _currentPage = widget.initialIndex;
  late int _totalAssets = ref.read(timelineServiceProvider).totalAssets;

  StreamSubscription? _reloadSubscription;
  KeepAliveLink? _stackChildrenKeepAlive;
  // Read once: the provider is scoped to this route, and dispose may no longer read it
  late final _jump = ref.read(assetViewerJumpProvider);

  /// The viewer itself, which takes the keys of a remote control while no button has the focus
  final _rootFocus = FocusNode(debugLabel: 'Asset viewer');

  /// Around the top bar, its buttons on the right, and the bottom bar: where Up and Down go
  final _topBarFocus = FocusNode(debugLabel: 'Asset viewer top bar', canRequestFocus: false, skipTraversal: true);
  final _topActionsFocus = FocusNode(debugLabel: 'Asset viewer actions', canRequestFocus: false, skipTraversal: true);
  final _bottomBarFocus = FocusNode(debugLabel: 'Asset viewer bottom bar', canRequestFocus: false, skipTraversal: true);

  /// Immuch360 Desktop: where the mouse last moved over the viewer, and where it was when the bars hid. A move of more
  /// than [_mouseJitter] from there brings them back: the hand that clicked to hide them still moves a little.
  Offset? _mouseAt;
  Offset? _mouseWhenHidden;
  static const _mouseJitter = 8.0;

  /// Immuch360 Desktop: the bars of a photo hide [videoControlsHideAfter] after the last move of the mouse, as the
  /// controls of a video do (VideoControls), never while it rests on a bar
  Timer? _photoBarsTimer;

  /// OK held with the remote control layout, on the viewer itself or on a button of its bars: released before it
  /// fires, it was a plain OK; else the details open (see [remoteOkHoldForDetails])
  Timer? _okHold;

  /// Whether the press of [_okHold] went to a button of the bars, which acted as the key went down: its release is
  /// no plain OK of the viewer
  bool _okHoldOnButton = false;

  /// The TV Rotate button when the press of [_okHold] began on it: unlike the other buttons it acts on the release, so
  /// that a held OK opens the details without turning the photo first (see [_onTvOk])
  FocusNode? _okHoldOnRotate;

  /// The details opened under a held OK: the rest of that press, its repeats and its release, goes nowhere rather than
  /// to the row of the details that has the focus now
  bool _dropHeldOk = false;

  /// The controllers of the photos of the pages built, by page: a TV zooms and moves the photo on screen with the keys
  /// of its remote, which has no pinch (see tv_photo_zoom.dart)
  final _photoControllers = <int, PhotoViewControllerBase>{};

  /// Immuch360 Desktop: the zoom of the photo of each page built, by page (lib/desktop/window/desktop_photo_zoom.dart)
  final _desktopZooms = <int, DesktopZoomTarget>{};

  /// "Zoomed in: the arrows move the photo" shows once per opening of the viewer
  bool _zoomHintShown = false;

  /// The sideways thumbstick pushes of a Meta Quest controller, one "page" call per push (see QuestStickPaging.kt):
  /// taken natively, the scrollables of the page would compete for them as pointer scrolls
  static const _stickChannel = MethodChannel('immuch360/quest_stick');

  /// The viewer the pushes go to: the one whose route is on top, a viewer stacked over another one included. The one
  /// under it takes them back once it is on top again, which may come before the one above is disposed.
  static _AssetViewerState? _stickOwner;

  /// Whether the viewer runs on a Meta Quest, once the platform told (see isHorizonOsProvider)
  bool _onQuest = false;

  /// Whether the route of this viewer is the page on top, once its route is known (see [didChangeDependencies])
  bool _onTop = false;

  /// Asks for the pushes on a Meta Quest only, while the route of this viewer is on top and its details are hidden: a
  /// phone, a tablet, a Chromebook or a TV box with an air mouse keeps its scrolls as they were, a page pushed over the
  /// viewer keeps them for its own scrollables, and so does the row of people of the details
  void _updateStickPaging() {
    _setStickPaging(_onQuest && _onTop && !ref.read(assetViewerProvider).showingDetails);
  }

  /// Asks MainActivity for the pushes ([enabled]), or leaves them when this viewer has them
  void _setStickPaging(bool enabled) {
    if (enabled) {
      if (identical(_stickOwner, this)) {
        return;
      }
      _stickOwner = this;
    } else if (identical(_stickOwner, this)) {
      _stickOwner = null;
    } else {
      return;
    }
    _stickChannel.setMethodCallHandler(enabled ? _onStickPage : null);
    // An engine without MainActivity has no such channel: no thumbstick paging there
    _stickChannel.invokeMethod<void>('setPaging', enabled).ignore();
  }

  /// A push to the right goes to the next asset, to the left to the previous one; a zoomed photo stays, and so does a
  /// viewer under another page
  Future<void> _onStickPage(MethodCall call) async {
    if (call.method != 'page' ||
        !mounted ||
        !(ModalRoute.isCurrentOf(context) ?? true) ||
        ref.read(assetViewerProvider).isZoomed) {
      return;
    }
    final step = call.arguments;
    if (step is int && step != 0) {
      _onTapNavigate(step.sign);
    }
  }

  void _onTapNavigate(int direction) {
    final page = _pageController.page?.toInt();
    if (page == null) {
      return;
    }
    _jumpTo(page + direction);
  }

  // Whether the viewer moved to [target]: not when the timeline has no such page, nor before the pages are laid out
  bool _jumpTo(int target) {
    final maxPage = _totalAssets - 1;
    if (target < 0 || target > maxPage || !_pageController.hasClients) {
      return false;
    }
    _pageController.jumpToPage(target);
    unawaited(_onAssetChanged(target));
    return true;
  }

  // See AssetViewerJump.jumpTo: unlike a tap, the target may be far from the buffer of the timeline, and its page would
  // find no asset to show (see AssetPage) if it was built before the buffer got there
  Future<void> _jumpToLoaded(int target) async {
    if (target != _currentPage && await _loadAround(target) && mounted && _jumpTo(target)) {
      return;
    }
    // No move: whatever read the timeline before (a search of the immersive viewer, or the load above) left its buffer
    // away from the page on screen, whose AssetPage would be left on its spinner by the next reload of the timeline.
    // Through the hook rather than this state, which may be gone now: the viewer attached in its place, if any, loads
    // around its own page.
    await _jump.recenter();
  }

  // See AssetViewerJump.recenter
  Future<void> _recenter() async {
    final page = _currentPage;
    if (!await _loadAround(page) || !mounted || page != _currentPage) {
      return;
    }
    // Only what the viewer does on a page change that has to do with the buffer: the asset on screen is the same, and
    // a cast going on is left alone
    _preloader.preload(page, context.sizeData, thumbnailSize: ref.read(assetViewerProvider).thumbnailSize);
    // A reload of the timeline while its buffer was elsewhere left the page on screen without its asset, which it
    // reads again from the buffer on this event only. The event is the one every reload of a timeline sends, cheap
    // for the pages that had theirs.
    EventStream.shared.emit(const TimelineReloadEvent());
  }

  // Loads the timeline around [index], as a page change does; false when it has no such index now
  Future<bool> _loadAround(int index) async {
    if (index < 0 || index >= _totalAssets) {
      return false;
    }
    try {
      await ref.read(timelineServiceProvider).preloadAssets(index);
      return true;
    } catch (_) {
      // The timeline shrank meanwhile: the reload that follows sets the viewer again
      return false;
    }
  }

  @override
  void initState() {
    super.initState();

    final asset = ref.read(assetViewerProvider).currentAsset;
    assert(asset != null, "Current asset should not be null when opening the AssetViewer");
    if (asset != null) {
      _stackChildrenKeepAlive = ref.read(stackChildrenNotifier(asset).notifier).ref.keepAlive();
    }

    _reloadSubscription = EventStream.shared.listen(_onEvent);
    _jump._attach(this);
    // Back on a TV depends on where the focus is
    _topBarFocus.addListener(_onBarsFocus);
    _bottomBarFocus.addListener(_onBarsFocus);
    FocusManager.instance.addEarlyKeyEventHandler(_onEarlyKey);

    WidgetsBinding.instance.addPostFrameCallback(_onAssetInit);

    final assetViewer = ref.read(assetViewerProvider);
    unawaited(_setSystemUIMode(assetViewer.showingControls, assetViewer.showingDetails));

    // The thumbstick paging of a Meta Quest, once the platform told, and out of the way of the details
    ref.listenManual(isHorizonOsProvider, (_, isHorizonOs) {
      _onQuest = isHorizonOs.valueOrNull ?? false;
      _updateStickPaging();
    }, fireImmediately: true);
    ref.listenManual(assetViewerProvider.select((value) => value.showingDetails), (_, _) => _updateStickPaging());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Once the route of the viewer is known, and again each time it comes on top or goes under another page
    _onTop = ModalRoute.isCurrentOf(context) ?? true;
    _updateStickPaging();
  }

  @override
  void dispose() {
    _setStickPaging(false);
    _jump._detach(this);
    _topBarFocus.removeListener(_onBarsFocus);
    _bottomBarFocus.removeListener(_onBarsFocus);
    FocusManager.instance.removeEarlyKeyEventHandler(_onEarlyKey);
    _okHold?.cancel();
    _photoBarsTimer?.cancel();
    _rootFocus.dispose();
    _topBarFocus.dispose();
    _topActionsFocus.dispose();
    _bottomBarFocus.dispose();
    _pageController.dispose();
    _preloader.dispose();
    unawaited(_reloadSubscription?.cancel());
    _stackChildrenKeepAlive?.close();

    unawaited(restoreEdgeToEdge());

    super.dispose();
  }

  // The normal onPageChange callback listens to OnScrollUpdate events, and will
  // round the current page and update whenever that value changes. In practise,
  // this means that the page will change when swiped half way, and may flip
  // whilst dragging.
  //
  // Changing the page at the end of a scroll should be more robust, and allow
  // the page to be dragged more than half way whilst keeping the current video
  // playing, and preventing the video on the next page from becoming ready
  // unnecessarily.
  bool _onScrollEnd(ScrollEndNotification notification) {
    if (notification.depth != 0) {
      return false;
    }

    final page = _pageController.page?.round();
    if (page != null && page != _currentPage) {
      unawaited(_onAssetChanged(page));
    }
    return false;
  }

  void _onAssetInit(Duration timeStamp) {
    _preloader.preload(
      widget.initialIndex,
      context.sizeData,
      thumbnailSize: ref.read(assetViewerProvider).thumbnailSize,
    );
    _handleCasting();
  }

  void _onClosed() {
    final asset = ref.read(timelineServiceProvider).getAssetSafe(_pageController.page?.round() ?? _currentPage);
    if (asset != null) {
      EventStream.shared.emit(ViewerClosedEvent(asset));
    }
  }

  Future<void> _onAssetChanged(int index) async {
    // A TV: the photo zoomed by the remote on the page left is whole again when the viewer comes back to it
    if (index != _currentPage && ref.read(tvModeProvider)) {
      final left = _photoControllers[_currentPage];
      if (left != null && tvPhotoZoomed(left)) {
        tvPhotoZoomReset(left);
      }
    } else if (index != _currentPage && CurrentPlatform.isDesktop) {
      // A computer: the same with its zoom
      final left = _desktopZooms[_currentPage];
      if (left != null) {
        desktopZoomFit(left);
      }
    }
    _currentPage = index;

    final asset = await ref.read(timelineServiceProvider).getAssetAsync(index);
    if (asset == null) {
      return;
    }

    // The viewer is closing; don't flip the current asset now. Flipping it swaps
    // the grid tile hero keys mid pop and animates the close on two tiles (#23779).
    // Nor when the viewer moved on while this asset was read: fast presses of a remote, or quick swipes, had the reply
    // for a page left behind arrive after the one for the page on screen, which then showed the bars of the other.
    if (!mounted || index != _currentPage || !(ModalRoute.of(context)?.isActive ?? true)) {
      return;
    }

    ref.read(assetViewerProvider.notifier).setAsset(asset);
    _preloader.preload(index, context.sizeData, thumbnailSize: ref.read(assetViewerProvider).thumbnailSize);
    _handleCasting();
    _stackChildrenKeepAlive?.close();
    _stackChildrenKeepAlive = ref.read(stackChildrenNotifier(asset).notifier).ref.keepAlive();
  }

  void _handleCasting() {
    if (!ref.read(castProvider).isCasting) {
      return;
    }
    final asset = ref.read(assetViewerProvider).currentAsset;
    if (asset == null) {
      return;
    }

    if (asset is RemoteAsset) {
      context.scaffoldMessenger.hideCurrentSnackBar();
      ref.read(castProvider.notifier).loadMedia(asset, false);
      return;
    }

    context.scaffoldMessenger.clearSnackBars();
    ref.read(castProvider.notifier).stop();
    context.scaffoldMessenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(
          context.t.local_asset_cast_failed,
          style: context.textTheme.bodyLarge?.copyWith(color: context.primaryColor),
        ),
      ),
    );
  }

  void _onEvent(Event event) {
    switch (event) {
      case TimelineReloadEvent():
        _onTimelineReloadEvent();
      default:
    }
  }

  void _onTimelineReloadEvent() {
    final timelineService = ref.read(timelineServiceProvider);
    final totalAssets = timelineService.totalAssets;

    if (totalAssets == 0) {
      unawaited(context.maybePop());
      return;
    }

    final currentAsset = ref.read(assetViewerProvider).currentAsset;
    final assetIndex = currentAsset != null ? timelineService.getIndex(currentAsset.heroTag) : null;
    final index = (assetIndex ?? _currentPage).clamp(0, totalAssets - 1);

    if (index != _currentPage) {
      _pageController.jumpToPage(index);
      unawaited(_onAssetChanged(index));
    } else if (currentAsset is RemoteAsset && currentAsset.stackId != null && assetIndex == null) {
      final timelineAsset = timelineService.getAssetSafe(index);
      if (timelineAsset is! RemoteAsset || currentAsset.stackId != timelineAsset.stackId) {
        unawaited(_onAssetChanged(index));
      }
    } else if (currentAsset != null && assetIndex == null) {
      unawaited(_onAssetChanged(index));
    }

    if (_totalAssets != totalAssets) {
      setState(() {
        _totalAssets = totalAssets;
      });
    }
  }

  void _onBarsFocus() {
    if (mounted) {
      setState(() {});
    }
  }

  bool get _barsHaveFocus => _topBarFocus.hasFocus || _bottomBarFocus.hasFocus;

  /// The player of the video on screen, null for a photo
  AutoDisposeStateNotifierProvider<VideoPlayerNotifier, VideoPlayerState>? get _videoPlayer {
    final asset = ref.read(assetViewerProvider).currentAsset;
    return asset != null && asset.isVideo ? videoPlayerProvider(asset.id) : null;
  }

  /// The quick series of left and right of the video on screen, shared with its controls (see RemoteSeekSeries)
  RemoteSeekSeries? get _seekSeries {
    final asset = ref.read(assetViewerProvider).currentAsset;
    return asset != null && asset.isVideo ? ref.read(remoteSeekSeriesProvider(asset.id)) : null;
  }

  /// The keys of a remote control, a keyboard or a game pad. Next, previous, info (and Menu, see [remoteDetailsKeys])
  /// and the media keys work wherever the focus is in the viewer; the arrows and OK only while the viewer itself has
  /// it, else they belong to the focused button. A photo: left and right go to the previous or next asset, OK shows or
  /// hides the controls. Up and Down show the controls and focus the top or the bottom bar. Fast forward and rewind
  /// seek a video by 10 s.
  ///
  /// A video on a TV: left and right go to the previous or next asset whatever the video does, OK shows the controls
  /// with play and pause focused, and any other key but Back, the volume, info and Menu shows them too (see
  /// [remoteVideoArrows], [remoteKeyShowsVideoControls]); a video alone in its timeline seeks with them instead, 10 s,
  /// then 30 s, then 60 s per press of a quick series (see RemoteSeekSeries) and 10 s per repeat while held. Elsewhere:
  /// OK pauses and plays, left and right seek by 10 s while it plays and go to the previous or next asset once it is
  /// paused or ended.
  ///
  /// On a TV OK acts on its release, and held on the viewer or on a button of the bars it opens the details (see
  /// [_onTvOk]); Up from the top row of the bottom bar goes straight to the top bar, and Down from the top bar
  /// straight to the bottom one.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final press = isRemotePress(event);
    final video = _videoPlayer;
    final tvMode = ref.read(tvModeProvider);
    // OK on the viewer itself, whether it shows the controls is known on its release; or OK on a button of the bars
    final tvOk = tvMode && remoteOkKeys.contains(key) && (node.hasPrimaryFocus || _barsHaveFocus || _okHold != null);
    if (tvMode && video != null && press && remoteKeyShowsVideoControls(key) && !tvOk) {
      _showVideoControls();
    }
    if (remoteDetailsKeys.contains(key)) {
      if (press) {
        _toggleDetails();
      }
      return KeyEventResult.handled;
    }
    final rotation = isRemoteRotateClockwise(event)
        ? 1
        : isRemoteRotateCounterClockwise(event)
        ? -1
        : 0;
    if (rotation != 0 && video == null) {
      return _rotate(rotation, press: press);
    }
    // Immuch360 Desktop: + and - zoom the photo, 0 fits it, 1 shows its pixels one to one; zoomed in, the arrows of
    // the viewer itself move it and Escape shows it whole before it closes the viewer (desktop_photo_zoom.dart)
    final desktopZoom = CurrentPlatform.isDesktop && !tvMode ? _desktopZoomOnScreen : null;
    final zoomKey = desktopZoom == null ? null : desktopZoomKeyOf(event);
    if (desktopZoom != null && zoomKey != null && (node.hasPrimaryFocus || !isDesktopZoomArrow(zoomKey))) {
      if (desktopZoomApplyKey(desktopZoom, zoomKey, animate: !desktopReducedMotion(context))) {
        return KeyEventResult.handled;
      }
    }
    // The zoom keys of a remote (channel up and down on most): the photo on screen zooms in or out, held as pressed
    final zoomIn = isRemoteZoomIn(event)
        ? true
        : isRemoteZoomOut(event)
        ? false
        : null;
    if (tvMode && zoomIn != null && video == null && _zoomablePhoto != null) {
      if (event is! KeyUpEvent) {
        _zoomPhoto(zoomIn: zoomIn);
      }
      return KeyEventResult.handled;
    }
    if (remoteNextItemKeys.contains(key) || remotePreviousItemKeys.contains(key)) {
      if (press) {
        _onTapNavigate(remoteNextItemKeys.contains(key) ? 1 : -1);
      }
      return KeyEventResult.handled;
    }
    if (video != null && remotePlayPauseKeys.contains(key)) {
      if (press) {
        _setPlaying(video, remotePlayPauseWantsPlay(key, isPlaying: _isPlaying(video)));
      }
      return KeyEventResult.handled;
    }
    if (video != null && (remoteSeekForwardKeys.contains(key) || remoteSeekBackwardKeys.contains(key))) {
      if (event is! KeyUpEvent) {
        _seekBy(video, remoteSeekForwardKeys.contains(key) ? remoteSeekStep : -remoteSeekStep);
      }
      return KeyEventResult.handled;
    }
    if (tvOk) {
      return _onTvOk(event, onViewer: node.hasPrimaryFocus);
    }
    if (tvMode && press && key == LogicalKeyboardKey.arrowUp && _upLeavesBottomBar()) {
      // Up from play and pause gave the focus to the viewer itself first, between the bars, with no ring to show it
      final target = _topBarTarget(withBack: true);
      if (target != null) {
        target.requestFocus();
        return KeyEventResult.handled;
      }
    }
    if (tvMode && press && key == LogicalKeyboardKey.arrowDown && _downLeavesTopBar()) {
      // The same the other way: Down from the Back arrow gave the focus to the viewer, and the next OK hid the bars
      final target = _bottomBarTarget(withRotate: true);
      if (target != null) {
        target.requestFocus();
        return KeyEventResult.handled;
      }
    }
    // Delete of a computer: what the delete button of the bottom bar does, with its confirmation, while that button
    // is offered (not in the read only mode or the locked folder) and no text field has the keyboard
    if (key == LogicalKeyboardKey.delete && CurrentPlatform.isDesktop && !tvMode && !isTypingText()) {
      if (ref.read(viewOnlyProvider) || ref.read(inLockedViewProvider)) {
        return KeyEventResult.ignored;
      }
      if (press) {
        unawaited(const DeleteAction(source: .viewer).run(context, ref));
      }
      return KeyEventResult.handled;
    }
    if (!node.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    // A TV, a photo zoomed in: the arrows move it, held as pressed, rather than go to another asset or show the bars
    final pan = _panDirections[key];
    final zoomed = tvMode && video == null ? _zoomedPhoto : null;
    if (pan != null && zoomed != null) {
      if (event is! KeyUpEvent) {
        tvPhotoPan(zoomed, pan);
      }
      return KeyEventResult.handled;
    }
    // Home and End of a computer: the first and the last asset of the timeline; a video keeps them for its start and
    // end. The phones have no such keys (remote_keys.dart).
    if (video == null && (remoteFirstItemKeys.contains(key) || remoteLastItemKeys.contains(key))) {
      final target = remoteFirstItemKeys.contains(key) ? 0 : _totalAssets - 1;
      if (press && target != _currentPage) {
        unawaited(_jumpToLoaded(target));
      }
      return KeyEventResult.handled;
    }
    final playing = video != null && _isPlaying(video);
    if (remoteOkKeys.contains(key)) {
      if (press) {
        _onOk();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
      final step = key == LogicalKeyboardKey.arrowRight ? 1 : -1;
      final arrows = video == null
          ? RemoteVideoArrows.navigate
          : remoteVideoArrows(tvMode: tvMode, playing: playing, hasNeighbours: _totalAssets > 1);
      if (video != null && arrows == RemoteVideoArrows.seek) {
        final series = tvMode ? _seekSeries : null;
        if (series != null && press) {
          // A TV: further at each press of a quick series
          _seekBy(video, series.press(forward: step > 0));
        } else if (event is! KeyUpEvent) {
          // Held, it keeps seeking, 10 s per repeat; the next press starts a new series
          series?.end();
          _seekBy(video, remoteSeekStep * step);
        }
      } else if (press) {
        _onTapNavigate(step);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      if (press) {
        _showControlsAndFocus(key == LogicalKeyboardKey.arrowUp ? _topBarFocus : _bottomBarFocus);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// What comes into view at each press of an arrow on a photo zoomed in (see tv_photo_zoom.dart)
  static final _panDirections = {
    LogicalKeyboardKey.arrowLeft: const Offset(-1, 0),
    LogicalKeyboardKey.arrowRight: const Offset(1, 0),
    LogicalKeyboardKey.arrowUp: const Offset(0, -1),
    LogicalKeyboardKey.arrowDown: const Offset(0, 1),
  };

  /// The controller of the photo on screen, which the remote of a TV zooms: none for a video, nor over the details
  PhotoViewControllerBase? get _zoomablePhoto {
    if (_videoPlayer != null || ref.read(assetViewerProvider).showingDetails) {
      return null;
    }
    return _photoControllers[_currentPage];
  }

  /// Immuch360 Desktop: the zoom of the photo on screen, none for a video, nor over the details
  DesktopZoomTarget? get _desktopZoomOnScreen =>
      _videoPlayer != null || ref.read(assetViewerProvider).showingDetails ? null : _desktopZooms[_currentPage];

  void _onDesktopZoom(int index, DesktopZoomTarget zoom, {required bool attached}) {
    if (attached) {
      _desktopZooms[index] = zoom;
    } else if (identical(_desktopZooms[index], zoom)) {
      _desktopZooms.remove(index);
    }
  }

  /// [_zoomablePhoto] when zoomed in
  PhotoViewControllerBase? get _zoomedPhoto {
    final photo = _zoomablePhoto;
    return photo != null && tvPhotoZoomed(photo) ? photo : null;
  }

  void _onPhotoController(int index, PhotoViewControllerBase controller, {required bool attached}) {
    if (attached) {
      _photoControllers[index] = controller;
    } else if (identical(_photoControllers[index], controller)) {
      _photoControllers.remove(index);
    }
  }

  /// A zoom key of a remote, or the Zoom in button of a TV (see TvPhotoZoomIntent): the photo on screen zooms in or out
  /// by one step. The first zoom in of the viewer says how to move the photo and how to see it whole again.
  void _zoomPhoto({required bool zoomIn}) {
    final photo = _zoomablePhoto;
    if (photo == null || !tvPhotoZoomBy(photo, zoomIn: zoomIn)) {
      return;
    }
    // Back and its PopScope depend on the zoom
    setState(() {});
    if (zoomIn && !_zoomHintShown) {
      _zoomHintShown = true;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(context.t.tv_photo_zoom_hint), duration: const Duration(seconds: 4)));
    }
  }

  /// The one-key rotation of the photo on screen (the yellow and blue keys of a remote, R and Shift R): nothing for a
  /// photo that does not turn, a 360° one among others, whose keys go on as if unread. Presses only: a held key does
  /// not spin the photo.
  KeyEventResult _rotate(int delta, {required bool press}) {
    final asset = ref.read(assetViewerProvider).currentAsset;
    // A splat photo turns in its viewer: said for 4 seconds, the key taken (plan of 3 November 2026, section 4)
    if (asset != null && press && ref.read(splatPhotoProvider(asset)).valueOrNull != null) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(context.t.splat_photo_turn), duration: splatPhotoNoticeDuration));
      return KeyEventResult.handled;
    }
    if (asset == null || ref.read(rotationModeProvider(asset)) == RotationMode.none) {
      return KeyEventResult.ignored;
    }
    if (press) {
      rotateAssetFromWidget(ref, asset, delta);
    }
    return KeyEventResult.handled;
  }

  /// OK on the viewer itself: on a video, show the controls with play and pause focused on a TV, else play or pause;
  /// on a photo, show or hide the controls
  void _onOk() {
    final video = _videoPlayer;
    if (video != null && remoteVideoOkFocusesControls(tvMode: ref.read(tvModeProvider))) {
      // Play and pause, the first button of the bottom bar: a second OK presses it
      _showControlsAndFocus(_bottomBarFocus, withBack: false);
    } else if (video != null) {
      _setPlaying(video, !_isPlaying(video));
    } else if (ref.read(assetViewerProvider).showingControls) {
      ref.read(assetViewerProvider.notifier).setControls(false);
    } else {
      // Never the Back button of the top bar, nor the Rotate button of a TV: a second OK would close the viewer by
      // surprise, or turn the photo, on the server for one of the user
      _showControlsAndFocus(_bottomBarFocus, withBack: false, withRotate: false);
    }
  }

  /// OK with the remote control layout, on the viewer itself ([onViewer]) or on a button of the bars. Most remotes of
  /// Google TV have no info key and the menu of the top bar is hidden there (view only), so OK held
  /// [remoteOkHoldForDetails] opens the details. On the viewer a shorter press is a plain OK on its release (see
  /// [_onOk]); a button is pressed once, as the key goes down, as everywhere else, but Rotate: it turns the photo on
  /// the release of a shorter press only, so that a held OK opens the details without a turn on the server first. The
  /// repeats of a held key change nothing: Flutter's select shortcut takes them too, and play and pause flipped twenty
  /// times a second under a held OK, a failed video reloading every other time, while the details never opened.
  KeyEventResult _onTvOk(KeyEvent event, {required bool onViewer}) {
    switch (event) {
      case KeyDownEvent():
        _okHold?.cancel();
        _okHoldOnButton = !onViewer;
        final focused = FocusManager.instance.primaryFocus;
        _okHoldOnRotate = !onViewer && focused != null && isTvRotateFocus(focused) ? focused : null;
        _okHold = Timer(remoteOkHoldForDetails, _onOkHeld);
        return onViewer || _okHoldOnRotate != null ? KeyEventResult.handled : KeyEventResult.ignored;
      case KeyUpEvent():
        final hold = _okHold;
        final rotate = _okHoldOnRotate;
        _okHold = null;
        _okHoldOnRotate = null;
        if (hold != null && hold.isActive) {
          hold.cancel();
          if (!_okHoldOnButton) {
            _onOk();
          } else if (rotate != null && rotate.hasPrimaryFocus && rotate.context != null) {
            // The press of the button itself, the one a tap makes
            Actions.maybeInvoke(rotate.context!, const ActivateIntent());
          }
        }
        return onViewer || rotate != null ? KeyEventResult.handled : KeyEventResult.ignored;
      case KeyRepeatEvent():
        return KeyEventResult.handled;
    }
    return KeyEventResult.handled;
  }

  /// OK held [remoteOkHoldForDetails] (see [_onTvOk]): the details open, or close when the press began on the viewer
  /// over them. Not when a button of the bars opened a page or a dialog of its own as the key went down.
  void _onOkHeld() {
    _okHold = null;
    _okHoldOnRotate = null;
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    if (_okHoldOnButton && ref.read(assetViewerProvider).showingDetails) {
      return;
    }
    _dropHeldOk = true;
    _toggleDetails();
  }

  /// Before the focus tree: drops what is left of an OK whose hold opened the details (see [_onTvOk]), up to its
  /// release. A new press goes through, in case that release never came.
  KeyEventResult _onEarlyKey(KeyEvent event) {
    if (!_dropHeldOk || !remoteOkKeys.contains(event.logicalKey)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      _dropHeldOk = false;
      return KeyEventResult.ignored;
    }
    if (event is KeyUpEvent) {
      _dropHeldOk = false;
    }
    return KeyEventResult.handled;
  }

  /// Whether Up leaves the bottom bar: its focused button has nothing of the bar above it (the progress bar of a
  /// video is under its buttons)
  bool _upLeavesBottomBar() {
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || !_bottomBarFocus.hasFocus) {
      return false;
    }
    final top = focused.rect.top;
    return !_bottomBarFocus.traversalDescendants.any((node) => node != focused && node.rect.bottom <= top);
  }

  /// Whether Down leaves the top bar: its focused button has nothing of the bar under it
  bool _downLeavesTopBar() {
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || !_topBarFocus.hasFocus) {
      return false;
    }
    final bottom = focused.rect.bottom;
    return !_topBarFocus.traversalDescendants.any((node) => node != focused && node.rect.top >= bottom);
  }

  /// Where the focus goes in the bottom bar: its top button (play for a video), the Rotate button of a TV (or Zoom in on
  /// its right) after any other and only [withRotate]
  FocusNode? _bottomBarTarget({required bool withRotate}) {
    final items = _bottomBarFocus.traversalDescendants;
    return items.where((node) => !isTvRotateFocus(node) && !isTvZoomFocus(node)).firstOrNull ??
        (withRotate ? items.firstOrNull : null);
  }

  /// Where Up takes the focus in the top bar: its buttons on the right (360° first), else its Back button only
  /// [withBack]
  FocusNode? _topBarTarget({required bool withBack}) =>
      _topActionsFocus.traversalDescendants.firstOrNull ??
      (withBack ? _topBarFocus.traversalDescendants.firstOrNull : null);

  bool _isPlaying(AutoDisposeStateNotifierProvider<VideoPlayerNotifier, VideoPlayerState> video) {
    final status = ref.read(video).status;
    return status == VideoPlaybackStatus.playing || status == VideoPlaybackStatus.buffering;
  }

  /// Plays, or pauses and shows the controls. A video at its end plays from the start.
  void _setPlaying(AutoDisposeStateNotifierProvider<VideoPlayerNotifier, VideoPlayerState> video, bool play) {
    final notifier = ref.read(video.notifier);
    if (!play) {
      unawaited(notifier.pause());
      ref.read(assetViewerProvider.notifier).setControls(true);
      return;
    }
    if (ref.read(video).status == VideoPlaybackStatus.completed) {
      unawaited(notifier.restart());
    } else {
      unawaited(notifier.play());
    }
  }

  void _seekBy(AutoDisposeStateNotifierProvider<VideoPlayerNotifier, VideoPlayerState> video, Duration delta) {
    ref.read(video.notifier).seekBy(delta);
    ref.read(assetViewerProvider.notifier).setControls(true);
  }

  /// Shows the controls of the video on screen, not over its details. They hide 5 s after the last key while it plays
  /// (see VideoControls).
  void _showVideoControls() {
    final viewer = ref.read(assetViewerProvider);
    if (!viewer.showingControls && !viewer.showingDetails) {
      ref.read(assetViewerProvider.notifier).setControls(true);
    }
  }

  /// The mouse moved over the viewer of a computer: the hidden bars come back, as in a desktop player, and the
  /// controls of a video and the bars of a photo count 5 s from this move. Not over the details, which keep the bars,
  /// nor over a zoomed photo, which hid them on purpose (AssetPage): a click brings them back there.
  void _onMouseHover(PointerHoverEvent event) {
    _mouseAt = event.position;
    final hiddenAt = _mouseWhenHidden;
    if (hiddenAt != null && (event.position - hiddenAt).distance <= _mouseJitter) {
      return;
    }
    final viewer = ref.read(assetViewerProvider);
    if (!viewer.showingControls && !viewer.showingDetails && !viewer.isZoomed) {
      ref.read(assetViewerProvider.notifier).setControls(true);
    }
    ref.read(viewerPointerProvider.notifier).moved();
  }

  /// Counts the 5 s of the bars of a photo again (see [_onPhotoBarsTimer])
  void _restartPhotoBarsTimer() {
    _photoBarsTimer?.cancel();
    _photoBarsTimer = Timer(videoControlsHideAfter, _onPhotoBarsTimer);
  }

  /// The mouse of a computer rested 5 s: the bars of a photo hide, as the controls of a video do (VideoControls), which
  /// keeps its own timer. Not while the mouse rests on a bar, nor under a menu or a dialog of the viewer, nor over the
  /// details.
  void _onPhotoBarsTimer() {
    if (!mounted) {
      return;
    }
    final viewer = ref.read(assetViewerProvider);
    final asset = viewer.currentAsset;
    if (asset == null || asset.isVideo || !viewer.showingControls || viewer.showingDetails) {
      return;
    }
    if (ref.read(viewerPointerProvider).onBars || !(ModalRoute.isCurrentOf(context) ?? true)) {
      _restartPhotoBarsTimer();
      return;
    }
    ref.read(assetViewerProvider.notifier).setControls(false);
  }

  /// A bar of the viewer of a computer, which tells when the mouse rests on it while it shows: the controls of a video
  /// stay then, so that a click lands on a shown button (VideoControls). Hidden, the bar takes no pointer, and the
  /// mouse counts as off it.
  Widget _desktopBar(Widget bar) => CurrentPlatform.isDesktop
      ? MouseRegion(
          opaque: false,
          hitTestBehavior: HitTestBehavior.deferToChild,
          onEnter: (_) => ref.read(viewerPointerProvider.notifier).setOnBars(true),
          onExit: (_) => ref.read(viewerPointerProvider.notifier).setOnBars(false),
          child: bar,
        )
      : bar;

  void _toggleDetails() {
    final showing = ref.read(assetViewerProvider).showingDetails;
    EventStream.shared.emit(showing ? const ViewerHideDetailsEvent() : const ViewerShowDetailsEvent());
  }

  /// Shows the controls and focuses a button of [bar]: the buttons on the right of the top bar (360° first) or the top
  /// one of the bottom bar (play for a video), else whatever the other bar offers, the Back button of the top bar
  /// only [withBack]. The Rotate button of a TV comes after any other button of the bottom bar, and only [withRotate].
  void _showControlsAndFocus(FocusNode bar, {bool withBack = true, bool withRotate = true}) {
    ref.read(assetViewerProvider.notifier).setControls(true);
    // The bars take the focus once shown, from the next frame. With the controls already shown nothing else asks for
    // that frame: the focus stayed on the photo, without a ring, until whatever drew the next one (OK, a screen
    // reader), so Down seemed to reach Rotate without its ring, and the first Up after a photo opened to focus nothing
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final top = _topBarTarget(withBack: withBack);
      final bottom = _bottomBarTarget(withRotate: withRotate);
      final target = identical(bar, _topBarFocus) ? top ?? bottom : bottom ?? top;
      target?.requestFocus();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Back on a TV: the details close first, then the controls that have the focus hide, then a photo zoomed in by the
  /// remote shows whole again, then the viewer closes
  void _onTvBack() {
    if (ref.read(assetViewerProvider).showingDetails) {
      EventStream.shared.emit(const ViewerHideDetailsEvent());
      return;
    }
    final zoomed = _zoomedPhoto;
    if (!_barsHaveFocus && zoomed != null) {
      tvPhotoZoomReset(zoomed);
      setState(() {});
      return;
    }
    ref.read(assetViewerProvider.notifier).setControls(false);
    _rootFocus.requestFocus();
  }

  Future<void> _setSystemUIMode(bool controls, bool details) {
    final immersive = !controls || (CurrentPlatform.isIOS && details);
    return immersive ? SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky) : restoreEdgeToEdge();
  }

  /// The asset shown, on the clipboard of a computer
  Future<void> _copyToClipboard(BuildContext context) {
    final asset = ref.read(assetViewerProvider).currentAsset;
    return asset == null ? Future.value() : copyAssetsToClipboard(context, ref, [asset]);
  }

  @override
  Widget build(BuildContext context) {
    final showingControls = ref.watch(assetViewerProvider.select((s) => s.showingControls));
    final showingDetails = ref.watch(assetViewerProvider.select((s) => s.showingDetails));
    final isZoomed = ref.watch(assetViewerProvider.select((s) => s.isZoomed));
    final backgroundColor = showingDetails
        ? context.colorScheme.surface
        : Colors.black.withValues(alpha: ref.watch(assetViewerProvider.select((s) => s.backgroundOpacity)));

    // Listen for casting changes and send initial asset to the cast provider
    ref.listen(castProvider.select((value) => value.isCasting), (_, isCasting) {
      if (!isCasting) {
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _handleCasting();
      });
    });

    ref.listen(assetViewerProvider.select((value) => (value.showingControls, value.showingDetails)), (_, state) {
      final (controls, details) = state;
      unawaited(_setSystemUIMode(controls, details));
    });

    // The controls hide while one of their buttons has the focus (the 5 s timer of a video): the viewer takes it back,
    // so that the next key of a remote is not lost
    ref.listen(assetViewerProvider.select((value) => value.showingControls), (_, showing) {
      if (!showing && _barsHaveFocus) {
        _rootFocus.requestFocus();
      }
      _mouseWhenHidden = showing ? null : _mouseAt;
      // Shown on a computer that has a mouse over the viewer (a click, a key), the bars of a photo count their 5 s
      if (showing && _mouseAt != null && CurrentPlatform.isDesktop) {
        _restartPhotoBarsTimer();
      } else if (!showing) {
        _photoBarsTimer?.cancel();
      }
    });

    // The mouse of a computer moved over the viewer, or left its bars
    ref.listen(viewerPointerProvider, (_, _) {
      if (CurrentPlatform.isDesktop) {
        _restartPhotoBarsTimer();
      }
    });

    final tvMode = ref.watch(tvModeProvider);
    const topBar = ViewerTopAppBar();

    final viewer = AnnotatedRegion(
      value: _viewerOverlayStyle,
      child: Scaffold(
        backgroundColor: backgroundColor,
        resizeToAvoidBottomInset: false,
        appBar: PreferredSize(
          preferredSize: topBar.preferredSize,
          child: _desktopBar(
            Focus(
              focusNode: _topBarFocus,
              child: ViewerTopAppBar(trailingFocusNode: _topActionsFocus),
            ),
          ),
        ),
        extendBody: true,
        extendBodyBehindAppBar: true,
        floatingActionButton: IgnorePointer(
          ignoring: !showingControls,
          // Hidden, it must not take the focus either
          child: ExcludeFocus(
            excluding: !showingControls,
            child: AnimatedOpacity(
              opacity: showingControls ? 1.0 : 0.0,
              duration: Durations.short2,
              child: const DownloadStatusFloatingButton(),
            ),
          ),
        ),
        bottomNavigationBar: _desktopBar(Focus(focusNode: _bottomBarFocus, child: const ViewerBottomAppBar())),
        body: Stack(
          children: [
            // A phone's 360° item on a big screen: its 360° view, as the 360° button opens it (Play on, release 53)
            const ScreenPlaySphereOpener(),
            NotificationListener<ScrollEndNotification>(
              onNotification: _onScrollEnd,
              child: PhotoViewGestureDetectorScope(
                axis: Axis.horizontal,
                child: PopScope(
                  onPopInvokedWithResult: (didPop, _) => didPop ? _onClosed() : null,
                  child: PageView.builder(
                    controller: _pageController,
                    physics: isZoomed
                        ? const NeverScrollableScrollPhysics()
                        : CurrentPlatform.isIOS
                        ? const FastScrollPhysics()
                        : const FastClampingScrollPhysics(),
                    itemCount: _totalAssets,
                    itemBuilder: (context, index) => AssetPage(
                      index: index,
                      heroOffset: _heroOffset,
                      onTapNavigate: _onTapNavigate,
                      onPhotoController: (controller, {required attached}) =>
                          _onPhotoController(index, controller, attached: attached),
                      onDesktopZoom: CurrentPlatform.isDesktop
                          ? (zoom, {required attached}) => _onDesktopZoom(index, zoom, attached: attached)
                          : null,
                    ),
                  ),
                ),
              ),
            ),
            // While the server saves a rotation of the photo on screen, controls shown or not
            Positioned(
              top: context.padding.top,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: RotationProgressBar(asset: ref.watch(assetViewerProvider.select((s) => s.currentAsset))),
              ),
            ),
            // Where a film resumed, for a few seconds (see ResumeNotice): over the pages, not inside PhotoView, which
            // scales its child; it takes no touch, the swipes go to the pages under it
            Positioned(
              top: context.padding.top + kToolbarHeight + 12,
              left: 0,
              right: 0,
              child: Center(child: ResumeNotice(notice: ref.watch(resumeNoticeProvider))),
            ),
            // Immuch360 Desktop: previous and next for the mouse, which cannot swipe (desktop/window/hover_chevrons.dart)
            if (CurrentPlatform.isDesktop && !showingDetails)
              DesktopPageChevrons(
                canNavigate: (direction) => _currentPage + direction >= 0 && _currentPage + direction < _totalAssets,
                onNavigate: _onTapNavigate,
              ),
            if (!CurrentPlatform.isIOS)
              IgnorePointer(
                child: AnimatedContainer(
                  duration: Durations.short2,
                  color: Colors.black.withValues(alpha: showingDetails ? 0.6 : 0.0),
                  height: context.padding.top,
                ),
              ),
          ],
        ),
      ),
    );

    return PopScope(
      // On a TV, Back closes the details, then leaves the bars, then shows a zoomed photo whole, before it closes the
      // viewer
      canPop: !tvMode || (!showingDetails && !_barsHaveFocus && _zoomedPhoto == null),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _onTvBack();
        }
      },
      child: Actions(
        // The Zoom in button of the bottom bar of a TV
        actions: {
          TvPhotoZoomIntent: CallbackAction<TvPhotoZoomIntent>(onInvoke: (intent) => _zoomPhoto(zoomIn: intent.zoomIn)),
        },
        child: Focus(
          focusNode: _rootFocus,
          autofocus: true,
          onKeyEvent: _onKey,
          // Immuch360 Desktop: Copy and Copy name of a right click, Control C (lib/desktop/clipboard); not in the trash,
          // as its grid
          child: withDesktopViewerCopy(
            offer: ref.read(timelineServiceProvider).origin != TimelineOrigin.trash,
            copy: _copyToClipboard,
            name: () => ref.read(assetViewerProvider).currentAsset?.name,
            // Immuch360 Desktop: the mouse brings the hidden bars back. Translucent: the photo keeps its clicks.
            child: CurrentPlatform.isDesktop
                ? MouseRegion(
                    opaque: false,
                    hitTestBehavior: HitTestBehavior.translucent,
                    // A region that goes away under the mouse never says it left: the bar of a viewer closed by its
                    // Back button would keep the controls of the next one. A bar under the mouse says so right after.
                    onEnter: (_) => ref.read(viewerPointerProvider.notifier).setOnBars(false),
                    onHover: _onMouseHover,
                    child: viewer,
                  )
                : viewer,
          ),
        ),
      ),
    );
  }
}
