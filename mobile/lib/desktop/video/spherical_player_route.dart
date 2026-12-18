// The 360° video player of the computers (design 2.6): what SphericalActivity is on Android and
// SphericalVideoViewController on iOS, as a route of the app's window. DesktopSphericalVideoApi.open pushes it and
// returns at once, as the native open starts an activity.
//
// The page plays through the same pooled player and controller adapter as the flat player (a 360° video is one
// player of the pool, reused rather than made again: an 8K player decoding without copy keeps about 1.3 GB of GPU
// memory after its disposal, DP1 section 3.4), and draws through renderer C (media_kit_video/sphere.dart), turned on
// before each open of the file so that the first frame is already the view. The view moves by uniforms of the
// plugin's pass only, at most once per Flutter frame however fast the mouse moves (DP1: nothing of mpv changes while
// the view moves, so no 30 a second cap is needed); a paused video is redrawn by the plugin alone.
//
// What draws, in order (render/sphere_renderer.dart): renderer C at its GPU's start tier, then at the tier the probe
// kept for this kind of video once its first frame tells what it is, a tier down when the probe measures that it does
// not keep up, then the flat frame with a message. Renderer B is not in the chain yet. A video whose decoding, not its
// drawing, falls short (the processor decodes it, or the plugin waits for its frames) plays the server's transcoded
// stream instead when there is one, with the phones' message, and nothing is kept for the renderer.
//
// What the page does that the phones' players do too: the 3D cycle and the 180 and 360 switch, the audio track, the
// buffering with its percentage, the switch to the server's transcoded stream when the original fails, and for a raw
// file of two streams (two tracks, or the two files of a pair) both lenses decoded by two players without a copy, or
// stacked in one mpv core, when this computer keeps up, else the phones' fallback chain with their messages
// (raw_two_streams.dart, raw_two_stream_switch.dart, raw_partner_player.dart).
// On close: the layout and coverage shown last go to the session through PlayerEventsHub, and
// externalPlayerClosedProvider lets the viewer behind take its video back.
//
// Nothing of a source reaches libmpv but a path of this computer or a media bridge URL: the headers of open() are
// dropped, the server's videos go through the bridge (desktop_video_sources.dart).

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/desktop/video/decoder_measure.dart';
import 'package:immich_mobile/desktop/video/desktop_enhance_menu.dart';
import 'package:immich_mobile/desktop/video/desktop_player.dart';
import 'package:immich_mobile/desktop/video/desktop_stabilization.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/desktop_video_view.dart';
import 'package:immich_mobile/desktop/video/external_player_closed.provider.dart';
import 'package:immich_mobile/desktop/video/flat_eye_view.dart';
import 'package:immich_mobile/desktop/video/gpu_decoders.dart';
import 'package:immich_mobile/desktop/video/media_kit_controller_adapter.dart';
import 'package:immich_mobile/desktop/video/player_pool.dart';
import 'package:immich_mobile/desktop/video/projection_params.dart';
import 'package:immich_mobile/desktop/video/raw_partner_player.dart';
import 'package:immich_mobile/desktop/video/raw_two_stream_switch.dart';
import 'package:immich_mobile/desktop/video/raw_two_streams.dart';
import 'package:immich_mobile/desktop/video/render/sphere_renderer.dart';
import 'package:immich_mobile/desktop/video/spherical_controls.dart';
import 'package:immich_mobile/desktop/video/xr/headset_view.dart';
import 'package:immich_mobile/desktop/video/xr/headset_view_service.dart';
import 'package:immich_mobile/desktop/window/desktop_shortcuts.dart';
import 'package:immich_mobile/desktop/window/desktop_trackpad_pinch.dart';
import 'package:immich_mobile/desktop/window/video_double_click.dart';
import 'package:immich_mobile/domain/models/sphere_coverage.dart';
import 'package:immich_mobile/domain/models/stereo_layout.dart';
import 'package:immich_mobile/domain/services/player_events_hub.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/widgets/tv/remote_keys.dart';
import 'package:immich_mobile/presentation/widgets/tv/tv_focus_ring.widget.dart';
import 'package:logging/logging.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:media_kit_video/sphere.dart';
import 'package:media_kit_video/xr.dart';
import 'package:native_video_player/native_video_player.dart';
import 'package:package_info_plus/package_info_plus.dart';

final _log = Logger('SphericalPlayer');

/// What SphericalVideoApi.open gives the player, the headers left out (see the top of this file)
@immutable
class SphericalPlayerArgs {
  const SphericalPlayerArgs({
    required this.url,
    required this.title,
    this.layout = StereoLayout.mono,
    this.coverage = SphereCoverage.full,
    this.fallbackUrl,
    this.rawProjection,
    this.errorMessage,
    this.startAt,
    this.still,
  });

  /// A file:// URI of this computer, a path, a media bridge URL or a URL of the Immich server
  final String url;
  final String title;
  final StereoLayout layout;
  final SphereCoverage coverage;

  /// The server's transcoded stream, played when the original fails; null when there is none
  final String? fallbackUrl;

  /// The rawProjection JSON of a raw camera file (RawVideoPlan.toNativeJson), null for an equirectangular video
  final String? rawProjection;

  /// The translated "unable to play" text the caller gave, null for the app's own
  final String? errorMessage;

  /// Where the video starts: where the viewer's player was when the user switched to the 360° view (spherical_start.dart),
  /// null for its beginning
  final Duration? startAt;

  /// The last frame the viewer showed (video_still.dart), shown until the first frame of this player; the page disposes
  /// it. Null when the viewer had none to give.
  final ui.Image? still;
}

/// The source of the controller for [url]: a file of this computer for file:// URIs and paths, else a network URL
VideoSource sphericalVideoSource(String url) {
  final uri = Uri.tryParse(url);
  if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
    return VideoSource(path: url, type: VideoSourceType.network, headers: const {});
  }
  return VideoSource(path: url, type: VideoSourceType.file, headers: const {});
}

/// The parts the tests replace: the pool and the resolver as for the flat player, renderer C for a player, mpv's
/// properties and commands, its frame rate, the version of the app the probe's result is kept for, and for raw files
/// of two streams the switch and whether a file can be read
@immutable
class SphericalPlayerDependencies {
  const SphericalPlayerDependencies({
    this.pool,
    this.resolve,
    this.pluginFor,
    this.setMpv,
    this.mpvCommand,
    this.readMpv,
    this.framesPerSecond,
    this.appVersion,
    this.pluginSupported,
    this.stitchSupported,
    this.gpuSettingsWindows,
    this.memoryMB,
    this.hwdecCurrent,
    this.twoStreams,
    this.readable,
    this.firstFrameTimeout,
    this.now,
    this.stabilization,
  });

  final PlayerPool? pool;
  final DesktopVideoSourceResolver? resolve;

  /// Renderer C for a player, null when the player has no texture
  final PluginRenderer? Function(PlaybackEngine engine)? pluginFor;

  /// Sets an mpv property of the player (vid, hwdec, lavfi-complex, external-files)
  final Future<void> Function(PlaybackEngine engine, String name, String value)? setMpv;
  final Future<void> Function(PlaybackEngine engine, List<String> command)? mpvCommand;
  final Future<String> Function(PlaybackEngine engine, String name)? readMpv;
  final Future<double?> Function(PlaybackEngine engine)? framesPerSecond;
  final Future<String> Function()? appVersion;
  final bool? pluginSupported;

  /// Whether renderer C stitches raw files here (PluginRenderer.stitchSupported: Windows, Linux, and macOS since
  /// media_kit_360's patch 22)
  final bool? stitchSupported;

  /// Whether the words of a slow graphics card name the setting of Windows that picks the card for an app
  /// (CurrentPlatform.isWindows otherwise)
  final bool? gpuSettingsWindows;
  final int? Function()? memoryMB;

  /// mpv's hwdec-current, for the troubleshooting page
  final Future<String?> Function(PlaybackEngine engine)? hwdecCurrent;

  /// The switch of a raw file of two streams (raw_two_stream_switch.dart)
  final TwoStreamSwitch Function()? twoStreams;

  /// Whether a file can be read: the LRV copy next to a raw file, the other file of a pair (rawUrlReadable)
  final Future<bool> Function(String url)? readable;

  /// How long two stacked streams may take to show their first frame before the next step of the chain is taken
  final Duration? firstFrameTimeout;

  /// The clock of the measure of two stacked streams
  final DateTime Function()? now;

  /// Where the stabilisation of the video waits for the player (DesktopStabilizationInbox.instance otherwise)
  final DesktopStabilizationInbox? stabilization;
}

class DesktopSphericalPlayerPage extends ConsumerStatefulWidget {
  const DesktopSphericalPlayerPage({
    super.key,
    required this.args,
    this.dependencies = const SphericalPlayerDependencies(),
  });

  final SphericalPlayerArgs args;
  final SphericalPlayerDependencies dependencies;

  /// The route DesktopSphericalVideoApi pushes
  static Route<void> route(SphericalPlayerArgs args) => PageRouteBuilder<void>(
    settings: const RouteSettings(name: routeName),
    pageBuilder: (context, _, _) => DesktopSphericalPlayerPage(args: args),
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
  );

  static const routeName = 'DesktopSphericalPlayer';

  @override
  ConsumerState<DesktopSphericalPlayerPage> createState() => DesktopSphericalPlayerPageState();
}

@visibleForTesting
class DesktopSphericalPlayerPageState extends ConsumerState<DesktopSphericalPlayerPage> with TickerProviderStateMixin {
  late final MediaKitVideoPlayerController _controller;
  late final ExternalPlayerClosed _closedSignal;
  final _visibility = SphericalControlsVisibility();
  final _rootFocus = FocusNode(debugLabel: '360 video');
  late final RendererProbe _probe;

  late ProjectionParams _params;

  /// What the headset view shows of this page (xr/headset_view.dart): its playback and subtitle line, and a signal
  /// when the player or the 3D layout changes
  late final HeadsetControllerPlayback _headsetPlayback;
  late final HeadsetTarget _headsetTarget;
  late final HeadsetViewService _headsetService;
  final _headsetChanged = HeadsetSignal();
  bool _headsetRegistered = false;
  ViewAngles _view = const ViewAngles();

  /// What draws now, null until the first open decided it
  SphereRendering? _rendering;
  PluginRenderer? _renderer;
  PlaybackEngine? _rendererEngine;
  SphereRendererSettings _settings = const SphereRendererSettings();

  /// Whether renderer C took the sphere once on this page: only then may a fall to the flat view offer it again
  /// ([_canRetrySphere]); a refusal at the open is the computer's, and would only come again
  bool _sphereAttached = false;

  /// Why the probe went down a tier, kept with the tier it then keeps
  String? _stepDownReason;
  String? _appVersion;

  /// The start tier of the GPU, from the first attach under Automatic; null under a forced tier
  PluginTier? _startTier;

  /// The kind of video playing (sphereVideoClass), known once its first frame shows
  String? _videoClass;

  /// When the view last moved (a drag, its inertia, the wheel, a held key): the probe watches the memory then
  DateTime? _movedAt;

  /// What tells the user why the view is flat, or that one lens shows: under the controls
  String? _notice;

  /// The stabilisation of a raw video with its camera's motion (desktop_stabilization.dart): the switch, the messages
  /// of Flutter about this video, and the notice that fades after a few seconds
  final _stabilization = StabilizationSwitch();
  StreamSubscription<DesktopStabilizationMessage>? _stabilizationMessages;
  String? _stabilizationNotice;
  bool _stabilizationNoticeShown = false;
  Timer? _stabilizationNoticeTimer;

  /// How long the notice of the stabilisation stays before it fades
  static const stabilizationNoticeTime = Duration(seconds: 3);

  /// The players whose mpv options a raw file changed (vid, hwdec, lavfi-complex, external-files): given back to the
  /// pool as it gave them
  final _rawOptionsSet = Expando<bool>('raw options');

  /// A raw file of two streams, or with an LRV copy: its streams, its fallback chain and the step playing now
  RawStreams? _raw;
  RawPlaybackChain? _chain;
  RawStep? _step;
  late final TwoStreamSwitch _switch = (_deps.twoStreams ?? TwoStreamSwitch.new)();
  TwoStreamSampler? _sampler;
  Timer? _firstFrameTimer;

  /// The other file of a stacked pair, as the player reads it (a path, or a bridge URL)
  String? _externalResolved;
  bool _stepping = false;

  /// The second player of a raw file played by two players (RawMode.paired)
  RawPartnerPlayer? _partner;

  /// The step being loaded failed while [_goTo] still waited for its load: taken up once the load returned
  bool _failedWhileStepping = false;

  /// The physical size of the output, the window's
  Size? _outputSize;

  bool _usingFallback = false;
  bool _ready = false;
  bool _closed = false;

  /// The viewer's last frame (SphericalPlayerArgs.still), over the player until its first frame: never the black of a
  /// player that opens. Gone [stillAfterFirstFrame] after the first frame and at the close, hidden by an error.
  ui.Image? _still;
  Timer? _stillTimer;

  /// How long the viewer's last frame stays once this player said its first frame is there: the frame mpv drew still
  /// has to reach the window (renderer C's pass, then the next frame of Flutter)
  static const stillAfterFirstFrame = Duration(milliseconds: 150);

  /// From the open of the page: the times of the fine lines from the open to the first frame
  final _openWatch = Stopwatch()..start();

  /// Whether the pool gave this page a player already (its first open is said once)
  bool _playerSeen = false;
  String? _error;
  int? _bufferingPercent;
  StreamSubscription<double>? _bufferingSubscription;
  VideoController? _bufferingSource;
  bool _muted = false;

  // The view moves on after a drag, as on the 360° photo viewer, and the arrows turn it while held
  late final Ticker _inertia = createTicker(_onInertiaTick);
  Offset _inertiaVelocity = Offset.zero;

  /// A pinch of the touchpad zooms as the wheel does; the pan Windows sends with it neither turns the view nor leaves
  /// it turning
  final _trackpadPinch = TrackpadPinchLatch();
  Duration _lastInertiaTick = Duration.zero;
  late final Ticker _keyTurn = createTicker(_onKeyTurnTick);
  final _heldArrows = <LogicalKeyboardKey, Duration>{};
  Duration _keyTurnNow = Duration.zero;

  /// The view now, for the tests
  @visibleForTesting
  ViewAngles get view => _view;

  @visibleForTesting
  SphereRendering? get rendering => _rendering;

  @visibleForTesting
  ProjectionParams get params => _params;

  @visibleForTesting
  MediaKitVideoPlayerController get controller => _controller;

  /// The step of a raw file's chain playing now, for the tests
  @visibleForTesting
  RawStep? get rawStep => _step;

  /// The stabilisation switch, for the tests
  @visibleForTesting
  StabilizationSwitch get stabilization => _stabilization;

  /// The viewer's last frame shown over the player, for the tests
  @visibleForTesting
  ui.Image? get still => _still;

  SphericalPlayerDependencies get _deps => widget.dependencies;

  /// Whether renderer C exists here (PluginRenderer.supported: Windows, Linux, and macOS since media_kit_360's patch
  /// 20, which draws its 360° view in Metal)
  bool get _pluginHere => _deps.pluginSupported ?? PluginRenderer.supported;

  /// Whether renderer C draws this video here: every 360°, 3D 360° and VR180 video where it exists, a raw file where it
  /// stitches too (Windows, Linux, and macOS since media_kit_360's patch 22; a computer whose plugin does not stitch
  /// plays a raw file as the camera recorded it)
  bool get _pluginForThis =>
      _pluginHere && (!_params.isRaw || (_deps.stitchSupported ?? PluginRenderer.stitchSupported));

  /// The words of a slow graphics card: Windows' name the setting that picks the card for an app
  bool get _gpuSettingsWindows => _deps.gpuSettingsWindows ?? CurrentPlatform.isWindows;

  DateTime _now() => (_deps.now ?? DateTime.now)();

  /// How long after its last move the view counts as moving for the probe: it reads the memory once a second
  static const _movingFor = Duration(milliseconds: 1500);

  @override
  void initState() {
    super.initState();
    // Read now: the page reports its closing from dispose too, where the providers are no longer read
    _closedSignal = ref.read(externalPlayerClosedProvider.notifier);
    _params = ProjectionParams(layout: widget.args.layout, coverage: widget.args.coverage);
    try {
      _params = ProjectionParams.fromOpen(
        layout: widget.args.layout,
        coverage: widget.args.coverage,
        rawProjection: widget.args.rawProjection,
      );
    } on FormatException catch (error) {
      // The phones' players refuse such a JSON too; the frame then shows flat, as recorded
      _log.warning('rawProjection not usable, the video plays flat: $error');
      _rendering = const SphereRendering.flat(FlatReason.refused);
    }
    _probe = RendererProbe(
      stats: () async => _renderer?.stats(),
      targetFramesPerSecond: () async {
        final engine = _rendererEngine;
        return engine == null ? null : (_deps.framesPerSecond ?? _mpvFramesPerSecond)(engine);
      },
      memoryMB: _deps.memoryMB ?? () => ProcessInfo.currentRss ~/ (1 << 20),
      measuring: () =>
          _ready && _controller.onPlaybackStatusChanged.value == PlaybackStatus.playing && !_controller.buffering.value,
      moving: () {
        final moved = _movedAt;
        return moved != null && _now().difference(moved) < _movingFor;
      },
    );
    _controller = MediaKitVideoPlayerController(
      pool: _deps.pool ?? desktopPlayerPool,
      resolve: _deps.resolve ?? desktopAppVideoResolver(ref),
      label: '360 video',
      prepare: _prepare,
      unprepare: _unprepare,
      onScreen: _onScreen,
      decodingOf: _deps.resolve == null ? desktopAppVideoDecoding(ref) : null,
      release: _deps.resolve == null ? desktopAppVideoRelease(ref) : null,
    );
    _controller.onPlaybackReady.addListener(_onReady);
    _controller.onPlaybackStatusChanged.addListener(_onStatus);
    _controller.onPlaybackPositionChanged.addListener(_onTick);
    _controller.onError.addListener(_onError);
    _controller.buffering.addListener(_onBuffering);
    _controller.videoController.addListener(_onBuffering);
    _controller.onPlaybackEnded.addListener(_onStatus);
    _still = widget.args.still;
    final startAt = widget.args.startAt;
    _log.fine(
      'The 360° view opens${startAt == null ? '' : ' at ${startAt.inMilliseconds} ms'}, '
      '${_still == null ? 'no flat frame to show meanwhile' : 'the flat frame shown until its first frame'}',
    );
    _headsetPlayback = HeadsetControllerPlayback(_controller);
    _headsetTarget = _makeHeadsetTarget();
    _headsetService = ref.read(headsetViewServiceProvider);
    _headsetService.register(_headsetTarget);
    _headsetRegistered = true;
    // What Flutter said of the stabilisation before the open, then what it says once the table is built
    final inbox = _stabilizationInbox;
    final url = widget.args.url;
    final latest = inbox.latestFor(url);
    if (latest != null) {
      _onStabilizationMessage(latest);
    }
    _stabilizationMessages = inbox.messages.where((message) => message.url == url).listen(_onStabilizationMessage);
    unawaited(_start());
  }

  DesktopStabilizationInbox get _stabilizationInbox => _deps.stabilization ?? DesktopStabilizationInbox.instance;

  /// What Flutter said of the stabilisation of this video: the setting, then whether the file has a track and its
  /// table (the Android player's rules, StabilizationSwitch)
  void _onStabilizationMessage(DesktopStabilizationMessage message) {
    _stabilization.onSetting(message.enabled);
    final notice = _stabilization.onTrack(hasTrack: message.hasTrack, table: message.table);
    if (message.table != null) {
      _log.info('Stabilisation table of ${message.table!.length} frames: ${message.summary}');
    }
    _showStabilizationNotice(notice);
    unawaited(_applyStabilization());
  }

  /// The view is the stitched sphere of a raw video drawn by renderer C: the only one a table turns
  bool get _stitchedByRenderer {
    final rendering = _rendering;
    return _params.isRaw && rendering != null && !rendering.isFlat && _step?.mode != RawMode.unstitched;
  }

  /// Gives renderer C the table and the switch: the table once, the switch when it flips. The first time frames are
  /// corrected in this player, the notice says so.
  Future<void> _applyStabilization() async {
    _stabilization.stitched = _stitchedByRenderer;
    if (mounted) {
      setState(() {});
    }
    final renderer = _renderer;
    final table = _stabilization.table;
    if (renderer == null || !renderer.attached || (table == null && renderer.stabilization == null)) {
      return;
    }
    final active = _stabilization.active;
    final ok = await renderer.setStabilization(table, enabled: active);
    if (ok && active && mounted && identical(renderer, _renderer)) {
      _showStabilizationNotice(_stabilization.onStabilized());
    }
  }

  /// The user pressed the button: the switch flips, the setting of the app follows (as on Android), a paused frame
  /// is drawn again with or without its correction (the plugin does it)
  void _toggleStabilization() {
    final notice = _stabilization.toggle();
    _log.info('Stabilisation turned ${_stabilization.enabled ? 'on' : 'off'} by the user');
    PlayerEventsHub.spherical?.stabilizationChanged(_stabilization.enabled);
    _showStabilizationNotice(notice);
    unawaited(_applyStabilization());
  }

  void _showStabilizationNotice(StabilizationNotice? notice) {
    if (notice == null || !mounted) {
      return;
    }
    final t = context.t;
    _stabilizationNoticeTimer?.cancel();
    setState(() {
      _stabilizationNotice = switch (notice) {
        StabilizationNotice.stabilized => t.video_stabilization_on,
        StabilizationNotice.noTrack => t.video_stabilization_no_track,
      };
      _stabilizationNoticeShown = true;
    });
    _stabilizationNoticeTimer = Timer(stabilizationNoticeTime, () {
      if (mounted) {
        setState(() => _stabilizationNoticeShown = false);
      }
    });
  }

  Future<void> _start() async {
    try {
      _settings = await SphereRendererStore.load();
      _appVersion = await (_deps.appVersion ?? _packageVersion)();
    } catch (error) {
      _log.warning('360° renderer settings not read: $error');
    }
    if (!mounted) {
      return;
    }
    await _controller.setVolume(1);
    var url = widget.args.url;
    final step = await _firstRawStep();
    if (!mounted) {
      return;
    }
    if (step != null) {
      _step = step;
      url = step.url;
      _log.info('Raw file: $step');
    }
    await _controller.loadVideoSource(sphericalVideoSource(url), startAt: widget.args.startAt);
  }

  /// The first step of a raw file of two streams (see raw_two_streams.dart), null for any other video
  Future<RawStep?> _firstRawStep() async {
    final RawStreams? raw;
    try {
      raw = (_rendering?.isFlat ?? false) ? null : _params.rawStreams;
    } on FormatException catch (error) {
      _log.warning('rawProjection tracks not usable: $error');
      return null;
    }
    if (raw == null || !raw.twoStreams) {
      return null;
    }
    _raw = raw;
    final chain = _chain = RawPlaybackChain(raw: raw, url: widget.args.url, fallbackUrl: widget.args.fallbackUrl);
    // Looked for while the original opens: a share may take a moment to answer, and only a failure needs it
    unawaited(
      findLowResolutionCopy(widget.args.url, readable: _deps.readable ?? rawUrlReadable).then(
        (found) => chain.lowResolutionUrl = found,
        onError: (Object error) => _log.info('No LRV copy looked for: $error'),
      ),
    );
    TwoStreamChoice choice;
    try {
      choice = await _switch.choose(raw);
    } catch (error) {
      choice = (hwdec: TwoStreamPaths.software, reason: 'the switch failed ($error), software tried');
    }
    return chain.initial(choice);
  }

  static Future<String> _packageVersion() async {
    final info = await PackageInfo.fromPlatform();
    return '${info.version}+${info.buildNumber}';
  }

  static Future<double?> _mpvFramesPerSecond(PlaybackEngine engine) async {
    final native = engine.videoController?.player.platform;
    if (native is! NativePlayer) {
      return null;
    }
    for (final name in const ['container-fps', 'estimated-vf-fps']) {
      final value = double.tryParse(await native.getProperty(name));
      if (value != null && value > 0) {
        return value;
      }
    }
    return null;
  }

  static Future<String?> _mpvHwdec(PlaybackEngine engine) async {
    final native = engine.videoController?.player.platform;
    return native is NativePlayer ? native.getProperty('hwdec-current') : null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The window before the first layout: the output is right from the first frame (DP1, the double resize of 2a)
    _outputSize ??= _physicalSize(MediaQuery.sizeOf(context));
  }

  Size _physicalSize(Size logical) {
    final ratio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
    return Size((logical.width * ratio).roundToDouble(), (logical.height * ratio).roundToDouble());
  }

  /// Before each open of the file in a player: renderer C on, or the flat frame (see the top of this file)
  Future<void> _prepare(PlaybackEngine engine) async {
    if (!mounted) {
      // An open that was on its way when the page closed: nothing of this page goes on the player
      return;
    }
    if (!_playerSeen) {
      _playerSeen = true;
      _log.fine('A player for the 360° view ${_openWatch.elapsedMilliseconds} ms after the open');
    }
    final step = _step;
    if (step != null) {
      await _prepareRawStep(engine, step);
      if (!mounted || _step?.mode == RawMode.unstitched) {
        return;
      }
    }
    final rendering = _rendering;
    if (rendering != null && rendering.isFlat) {
      return;
    }
    final first = firstRendering(_settings, pluginSupported: _pluginForThis);
    if (first != null && first.isFlat) {
      _showFlat(first.flatReason!);
      return;
    }
    if (!identical(engine, _rendererEngine)) {
      _renderer = (_deps.pluginFor ?? _pluginForEngine)(engine);
      _rendererEngine = engine;
      // The headset view takes the new player
      _headsetChanged.fire();
    }
    final renderer = _renderer;
    if (renderer == null) {
      _showFlat(FlatReason.unsupported);
      return;
    }
    final PluginProjection projection;
    try {
      projection = _params.toPlugin(frame: _step?.frame);
    } on FormatException catch (error) {
      _log.warning('The raw file cannot be stitched here, it plays flat: $error');
      _showFlat(FlatReason.refused);
      return;
    }
    final attached = await renderer.attach(
      projection: projection,
      outputSize: _outputSize ?? const Size(1280, 720),
      tier: first?.tier ?? rendering?.tier,
      view: _view.toPlugin(),
    );
    if (!mounted) {
      // The page closed during the attach, after the adapter's unprepare: renderer C off again, so that the pool does
      // not keep the player with the projection on
      await _unprepare(engine);
      return;
    }
    if (!attached.ok) {
      _log.info('Renderer C refused: ${attached.reason}');
      _showFlat(FlatReason.refused);
      return;
    }
    _log.fine('Renderer C attached at ${attached.tier?.name} ${_openWatch.elapsedMilliseconds} ms after the open');
    if (first == null && rendering == null) {
      // Automatic, first open: the GPU's start tier until the first frame tells what kind of video this is, then the
      // tier the probe kept for that kind (_tierForThisVideo)
      _startTier = attached.tier;
    }
    _sphereAttached = true;
    _setRendering(SphereRendering.plugin(attached.tier!));
    // The table of the video, kept by the page, goes to this renderer (a new player of the chain has a new one)
    unawaited(_applyStabilization());
    final rawStep = _step;
    if (rawStep != null && (rawStep.mode == RawMode.stacked || rawStep.mode == RawMode.paired)) {
      if (rawStep.mode == RawMode.paired) {
        // The second player, once this one draws through renderer C: it opens while this one opens
        unawaited(_startPartner(engine, rawStep, attached.tier!));
      }
      // Two streams are measured first: a computer that does not decode them in time would take the renderer's tier
      // down for every 360° video (the renderer probe starts once the two streams keep up)
      _watchStack(engine, rawStep);
    } else {
      _startProbe();
    }
  }

  /// The second player of [step], which plays stream 1 for renderer C of [engine]'s player at [tier]
  Future<void> _startPartner(PlaybackEngine engine, RawStep step, PluginTier tier) async {
    final raw = _raw;
    final second = step.externalUrl;
    await _releasePartner();
    if (raw == null || second == null) {
      await _onPairFailure(step, 'no second stream');
      return;
    }
    if (!mounted || !identical(_step, step)) {
      return;
    }
    final partner = _partner = RawPartnerPlayer(
      pool: _deps.pool ?? desktopPlayerPool,
      setMpv: _setMpv,
      pluginFor: _deps.pluginFor ?? _pluginForEngine,
      onScreen: _onScreen,
    );
    partner.failure.addListener(_onPartnerFailure);
    // The headset would get this player's lens only: not offered while a second player draws the other one
    _headsetChanged.fire();
    String? reason;
    try {
      // The other stream's file goes through the same resolver as the file: a server URL becomes the bridge's
      final resource = await (_deps.resolve ?? desktopAppVideoResolver(ref))(sphericalVideoSource(second));
      if (!mounted || !identical(_step, step) || !identical(_partner, partner)) {
        return;
      }
      reason = await partner.start(
        primary: engine,
        resource: resource,
        videoTrack: raw.videoTrackAlone(1),
        start: Duration(milliseconds: _controller.onPlaybackPositionChanged.value),
        tier: tier,
      );
    } catch (error) {
      reason = 'the second stream cannot be played here: ${redactPlayerText('$error')}';
    }
    if (!mounted || !identical(_step, step) || !identical(_partner, partner)) {
      return;
    }
    if (reason == null) {
      final renderer = _renderer;
      if (renderer == null || !identical(engine, _rendererEngine) || !await renderer.setPartner(partner.renderer)) {
        reason = 'renderer C refused the pair';
      }
    }
    if (reason != null) {
      await _onPairFailure(step, reason);
      return;
    }
    _log.info('Two players: stream 1 plays in the second player');
  }

  void _onPartnerFailure() {
    final step = _step;
    final reason = _partner?.failure.value;
    if (step != null && step.mode == RawMode.paired && reason != null) {
      unawaited(_onPairFailure(step, reason));
    }
  }

  /// Two players that could not play [step]: a stack when the switch has one, else one lens (afterSlowStack)
  Future<void> _onPairFailure(RawStep step, String reason) async {
    // A closing page starts nothing: the stack would load the file again on a player going back to the pool
    if (!mounted || _closed || !identical(_step, step) || _stepping) {
      return;
    }
    _log.info('Two players failed: $reason');
    _switch.failed.add(TwoStreamPaths.paired);
    final raw = _raw;
    final chain = _chain;
    if (raw == null || chain == null) {
      return;
    }
    TwoStreamChoice choice;
    try {
      choice = await _switch.choose(raw);
    } catch (error) {
      choice = (hwdec: null, reason: 'the switch failed: $error');
    }
    final next = chain.afterSlowStack(step, choice);
    if (next != null && mounted && identical(_step, step)) {
      await _goTo(next);
    }
  }

  /// Gives the second player back to the pool, the pairing ended; without [waitForPool], the pool's turn that parks it
  /// is not awaited (see [_unprepare])
  Future<void> _releasePartner({bool waitForPool = true}) async {
    final partner = _partner;
    if (partner == null) {
      return;
    }
    _partner = null;
    partner.failure.removeListener(_onPartnerFailure);
    // One player draws the whole frame again (a stack, one lens or another file): the headset view may take it
    _headsetChanged.fire();
    final renderer = _renderer;
    if (renderer != null && renderer.attached) {
      await renderer.setPartner(null);
    }
    await partner.release(waitForPool: waitForPool);
  }

  Future<void> _setMpv(PlaybackEngine engine, String name, String value) async {
    final set = _deps.setMpv;
    if (set != null) {
      return set(engine, name, value);
    }
    final native = engine.videoController?.player.platform;
    if (native is NativePlayer) {
      await native.setProperty(name, value);
    }
  }

  Future<void> _mpvCommand(PlaybackEngine engine, List<String> command) async {
    final run = _deps.mpvCommand;
    if (run != null) {
      return run(engine, command);
    }
    final native = engine.videoController?.player.platform;
    if (native is NativePlayer) {
      await native.command(command);
    }
  }

  Future<String> _readMpv(PlaybackEngine engine, String name) async {
    final read = _deps.readMpv;
    if (read != null) {
      return read(engine, name);
    }
    final native = engine.videoController?.player.platform;
    return native is NativePlayer ? native.getProperty(name) : '';
  }

  /// mpv as [step] of a raw file of two streams wants it, before its file opens: both streams stacked by lavfi-complex
  /// (the other file of a pair as an external track) through the step's decoding path, or one stream alone, or the
  /// frame as the camera recorded it; and the step's notice. A failure here is the step's failure.
  Future<void> _prepareRawStep(PlaybackEngine engine, RawStep step) async {
    final raw = _raw;
    _stopStackWatch();
    // A second player serves a paired step only; that step starts its own once renderer C draws (_startPartner)
    await _releasePartner();
    _rawOptionsSet[engine] = true;
    // The page closed while this step was being prepared: the adapter's unprepare may have run before some of these
    // options were set, so they are undone once more, and the pool does not keep the player with a stack, another
    // file or another decoding path
    Future<bool> abandoned() async {
      if (mounted) {
        return false;
      }
      _rawOptionsSet[engine] = true;
      await _unprepare(engine);
      return true;
    }

    try {
      var hwdec = DesktopPlayerOptions.hwdec;
      var graph = '';
      var vid = 'auto';
      String? external;
      switch (step.mode) {
        case RawMode.stacked:
          final path = step.hwdec ?? await _switch.startPath();
          if (await abandoned()) {
            return;
          }
          if (step.hwdec == null) {
            _step = step.withHwdec(path);
          }
          hwdec = path;
          graph = raw!.hstackGraph;
          final second = step.externalUrl;
          if (second != null) {
            // The other file of a pair goes through the same resolver as the file: a server URL becomes the bridge's
            try {
              external = await (_deps.resolve ?? desktopAppVideoResolver(ref))(sphericalVideoSource(second));
            } catch (error) {
              // Not a file this computer plays: the file opened plays its own lens, as when the other cannot be read
              _log.info('The other file of the pair cannot be played here: ${redactPlayerText('$error')}');
              final next = _chain?.afterFailure(step, externalReadable: false);
              if (next != null && next.url == step.url) {
                _step = next;
                await _prepareRawStep(engine, next);
                return;
              }
            }
          }
        case RawMode.oneLens:
          vid = '${raw!.videoTrackAlone(step.streams.single)}';
        case RawMode.paired:
          // Stream 0 here, with the sound, decoded without a copy where the GPU can; stream 1 in the second player
          vid = '${raw!.videoTrackAlone(0)}';
        case RawMode.stitched || RawMode.unstitched:
          break;
      }
      _externalResolved = external;
      // The graph and the external file of a previous step go before anything else: mpv applies them to the next file
      await _setMpv(engine, 'lavfi-complex', '');
      await _setMpv(engine, 'external-files', '');
      await _setMpv(engine, 'hwdec', hwdec);
      await _setMpv(engine, 'vid', vid);
      if (external != null) {
        // One entry, appended as it is: a list option would split a URL at its colons on Linux and macOS
        await _mpvCommand(engine, ['change-list', 'external-files', 'append', external]);
      }
      if (graph.isNotEmpty) {
        await _setMpv(engine, 'lavfi-complex', graph);
      }
    } catch (error) {
      _log.warning('mpv refused the options of $step: ${redactPlayerText('$error')}');
    }
    if (await abandoned() || !mounted) {
      return;
    }
    final t = context.t;
    final track = step.mode == RawMode.oneLens ? raw!.tracks[step.streams.single] : null;
    _setNotice(switch (step.notice) {
      RawNotice.oneLensDecoder => t.raw_video_one_lens_decoder(
        codec: track?.codec ?? '?',
        width: '${track?.width ?? '?'}',
        height: '${track?.height ?? '?'}',
      ),
      RawNotice.oneLensFile => t.raw_video_one_lens_file,
      RawNotice.lowResolutionCopy => t.raw_video_low_resolution_copy,
      // No stitch failed where renderer C does not stitch (a plugin without the stitches): raw files are not stitched
      // there
      RawNotice.unstitched => _pluginForThis ? t.raw_video_unstitched : t.desktop_video_360_flat_system,
      // The server's transcoded pair, stacked like the originals: the word every 360° video gets for it
      null when step.fromFallback => t.desktop_video_360_transcoded,
      null => null,
    });
    if (step.mode == RawMode.unstitched) {
      // The frame as the camera recorded it: no stitch, renderer C off
      _probe.stop();
      if (identical(engine, _rendererEngine)) {
        await _renderer?.detach();
      }
      _setRendering(const SphereRendering.flat(FlatReason.refused));
    } else if (step.mode == RawMode.stacked || step.mode == RawMode.paired) {
      _firstFrameTimer = Timer(_deps.firstFrameTimeout ?? const Duration(seconds: 15), _onStackSilent);
    }
  }

  /// Measures the stacked playback of [engine] (raw_two_stream_switch.dart)
  void _watchStack(PlaybackEngine engine, RawStep step) {
    final raw = _raw;
    final hwdec = step.hwdec;
    if (raw == null || hwdec == null) {
      return;
    }
    final track = raw.largest;
    unawaited(() async {
      final question = await _switch.question(raw);
      if (!mounted || !identical(_step, step)) {
        return;
      }
      _sampler?.dispose();
      _sampler = TwoStreamSampler(
        engine,
        (name) => _readTwoStreams(engine, step, name),
        gpu: question.gpu,
        codec: question.codec ?? track.codec ?? '',
        width: track.width ?? 0,
        height: track.height ?? 0,
        hwdec: hwdec,
        onMeasure: (measure) => unawaited(_onStackMeasure(step, measure)),
        now: _deps.now,
      );
    }());
  }

  /// mpv's [name] for the measure of [step]: for two players, the frames dropped by both
  Future<String> _readTwoStreams(PlaybackEngine engine, RawStep step, String name) async {
    final value = await _readMpv(engine, name);
    final partner = _partner?.engine;
    if (step.mode != RawMode.paired || partner == null || !_dropCounters.contains(name)) {
      return value;
    }
    final other = await _readMpv(partner, name);
    return '${(int.tryParse(value.trim()) ?? 0) + (int.tryParse(other.trim()) ?? 0)}';
  }

  static const _dropCounters = {'frame-drop-count', 'decoder-frame-drop-count'};

  void _stopStackWatch() {
    _sampler?.dispose();
    _sampler = null;
    _firstFrameTimer?.cancel();
    _firstFrameTimer = null;
  }

  Future<void> _onStackMeasure(RawStep step, DecodeMeasure measure) async {
    if (step.mode == RawMode.paired) {
      // How the plugin paired the frames since the two players started (the renderer probe reads the counts from
      // here on). A second player that drew nothing would leave half of the sphere black without a word.
      final pair = PairCounts.of(await _renderer?.stats());
      _log.info('Two players over the measure: ${pair ?? 'no frame of the second player drawn'}');
      if (!mounted || !identical(_step, step)) {
        return;
      }
      if (pair == null || pair.partnerFrames == 0) {
        await _onPairFailure(step, 'the second player drew no frame');
        return;
      }
    }
    await _switch.record(measure);
    if (!mounted || !identical(_step, step)) {
      return;
    }
    if (measure.smooth) {
      _startProbe();
      return;
    }
    final next = _chain?.afterSlowStack(step, await _switch.choose(_raw!, frameRate: measure.frameRate));
    if (next != null && mounted && identical(_step, step)) {
      await _goTo(next);
    }
  }

  /// Two stacked streams showed no frame in time (a graph mpv could not build, a libmpv without hstack): the step
  /// failed
  void _onStackSilent() {
    _firstFrameTimer = null;
    final mode = _step?.mode;
    if (!mounted || _ready || _controller.buffering.value || (mode != RawMode.stacked && mode != RawMode.paired)) {
      return;
    }
    _log.info('Two streams showed no frame in time');
    unawaited(_onRawFailure());
  }

  /// The step playing failed: the next step of the chain, else the error
  Future<void> _onRawFailure() async {
    final step = _step;
    final chain = _chain;
    if (step == null || chain == null) {
      return;
    }
    if (step.mode == RawMode.paired && !_stepping) {
      // A stack when the switch has one, else one lens
      await _onPairFailure(step, 'the page player failed');
      return;
    }
    if (_stepping) {
      // The load of the next step failed before it returned (its source refused, mpv refused it): taken up by _goTo
      // once the load is over, rather than lost
      _failedWhileStepping = true;
      return;
    }
    var externalReadable = true;
    final external = _externalResolved;
    if (step.mode == RawMode.stacked && external != null) {
      externalReadable = await (_deps.readable ?? rawUrlReadable)(external);
    }
    final next = chain.afterFailure(step, externalReadable: externalReadable);
    if (!mounted || !identical(_step, step)) {
      return;
    }
    if (next == null) {
      setState(() => _error = widget.args.errorMessage ?? context.t.errors.unable_to_play_video);
      return;
    }
    await _goTo(next);
  }

  /// Plays [next] from where the video is now, in the same player (RawPlanner's rule on the phones: a new plan is a
  /// new open from the current position)
  Future<void> _goTo(RawStep next) async {
    _log.info('Raw file: $next');
    _stopStackWatch();
    _stepping = true;
    _failedWhileStepping = false;
    try {
      final position = Duration(milliseconds: _controller.onPlaybackPositionChanged.value);
      _step = next;
      _ready = false;
      _error = null;
      await _controller.loadVideoSource(sphericalVideoSource(next.url), startAt: position);
    } finally {
      _stepping = false;
    }
    if (_failedWhileStepping && mounted && identical(_step, next)) {
      _failedWhileStepping = false;
      await _onRawFailure();
    }
  }

  /// What the headset view shows of this page: the player drawn through renderer C, around the head with each eye's
  /// part of a 3D frame, or its frame on a flat screen; the window's yaw ahead. Play or pause and seek go through
  /// this page's own controls. A raw file drawn by two players is not offered (plan 7): the headset would get the
  /// first player's lens only.
  HeadsetTarget _makeHeadsetTarget() => HeadsetTarget(
    source: () => HeadsetSourceKind.player360,
    video: () => _params.isRaw
        ? HeadsetVideoKind.raw360
        : _params.coverage == SphereCoverage.half
        ? HeadsetVideoKind.video180
        : HeadsetVideoKind.video360,
    title: () => widget.args.title,
    choices: const [HeadsetChoice.around, HeadsetChoice.screen2d],
    preselected: () => HeadsetChoice.around,
    layoutOf: (choice) => (
      mode: choice == HeadsetChoice.around ? XrHeadsetMode.sphere : XrHeadsetMode.screen,
      stereo: switch (_params.layout) {
        StereoLayout.mono => XrStereo.mono,
        StereoLayout.leftRight => XrStereo.leftRight,
        StereoLayout.topBottom => XrStereo.topBottom,
      },
      squeeze: XrEyeSqueeze.full,
    ),
    handle: () async => _rendererEngine?.videoController?.player.handle,
    playPause: () => unawaited(_playPause()),
    seekBy: (delta) => unawaited(_skip(delta)),
    pause: () => unawaited(_controller.pause()),
    playback: _headsetPlayback.playback,
    frameRate: _headsetPlayback.frameRate,
    subtitle: _headsetPlayback.subtitle,
    yaw: () => _view.yaw,
    hideSubtitles: (hidden) {
      final native = _rendererEngine?.videoController?.player.platform;
      return headsetHideSubtitles(hidden, native: native is NativePlayer ? native : null, state: _headsetChanged);
    },
    videoChanged: _headsetChanged,
    notAvailable: () => _partner != null ? 'a raw file drawn by two players' : null,
  );

  void _unregisterHeadset() {
    if (_headsetRegistered) {
      _headsetRegistered = false;
      _headsetService.unregister(_headsetTarget);
    }
  }

  static PluginRenderer? _pluginForEngine(PlaybackEngine engine) {
    final videoController = engine.videoController;
    return videoController == null
        ? null
        : PluginRenderer.forController(
            videoController,
            maxOutputHeight: DesktopPlayerOptions.maxRenderHeight,
            adapter: DesktopGpuDecoders.pluginAdapter,
          );
  }

  /// Before the player leaves this page: renderer C off, mpv's choice of video track back. The second player of a pair
  /// goes back to the pool without waiting for the pool's turn: this runs inside one when the pool hands this page's
  /// player to another page (PlayerPool._takeFrom) or replaces it after a lost picture (PlayerPool._discard), and the
  /// turn that parks the second player is queued behind it; waiting for it would hold that turn, and every later one,
  /// for ever (lot 13b; the release before a job on the graphics card leaves a page on screen alone)
  Future<void> _unprepare(PlaybackEngine engine) async {
    _probe.stop();
    await _releasePartner(waitForPool: false);
    if (identical(engine, _rendererEngine)) {
      await _renderer?.detach();
      _renderer = null;
      _rendererEngine = null;
    }
    if (_rawOptionsSet[engine] ?? false) {
      _rawOptionsSet[engine] = false;
      _stopStackWatch();
      await _setMpv(engine, 'lavfi-complex', '');
      await _setMpv(engine, 'external-files', '');
      await _setMpv(engine, 'hwdec', DesktopPlayerOptions.hwdec);
      await _setMpv(engine, 'vid', 'auto');
    }
  }

  void _setRendering(SphereRendering? rendering) {
    _rendering = rendering;
    if (mounted) {
      setState(() {});
    }
  }

  void _setNotice(String? notice) {
    if (mounted) {
      setState(() => _notice = notice);
    } else {
      _notice = notice;
    }
  }

  void _showFlat(FlatReason reason) {
    _log.fine(
      'The 360° view shows the flat frame (${reason.name}) ${_openWatch.elapsedMilliseconds} ms after the open, '
      '${_ready ? 'its first frame shown' : 'before its first frame'}; ${enhanceGroupActivity()}',
    );
    _probe.stop();
    _setRendering(SphereRendering.flat(reason));
    // A flat view has no stitched sphere to turn: the button goes
    unawaited(_applyStabilization());
    if (!mounted) {
      return;
    }
    final t = context.t;
    switch (reason) {
      case FlatReason.chosen:
        break;
      case FlatReason.tooSlow:
        _setNotice(_gpuSettingsWindows ? t.desktop_video_360_needs_gpu : t.desktop_video_360_needs_gpu_plain);
      case FlatReason.unsupported when _params.isRaw && !_pluginForThis:
        // A computer whose renderer C draws the 360° view but does not stitch raw camera files (desktop parity lot
        // S1; none since media_kit_360's patch 22, which stitches on macOS too): they show as the camera recorded them;
        // nothing failed on this computer, and its other 360° videos and photos still show in 360°. A plugin that
        // refuses (software rendering, no OpenGL ES 3.0 on Linux, a stitch Metal cannot make) gives the words of the
        // cases below
        _setNotice(t.desktop_video_360_flat_system);
      case FlatReason.unsupported || FlatReason.refused:
        // A raw file shows its lenses as the camera recorded them: the phones' words for it; a 3D video one eye
        _setNotice(
          _params.isRaw
              ? t.raw_video_unstitched
              : (_flatEyeCrop != null ? t.desktop_video_3d_flat_one_eye : t.desktop_video_360_flat),
        );
    }
  }

  /// The view fell to the flat frame where renderer C draws (refused, or not keeping up at the lowest tier), for a video
  /// played by one player: the user may ask for the sphere again (issue 26: once flat, nothing brought it back until
  /// the video was opened again). A raw file of two streams goes down its own chain instead; a sphere refused at the
  /// open was never drawn here, and is not offered.
  bool get _canRetrySphere {
    final reason = _rendering?.flatReason;
    return (reason == FlatReason.tooSlow || reason == FlatReason.refused) &&
        _sphereAttached &&
        _pluginForThis &&
        _rendererEngine != null &&
        _step == null;
  }

  /// The sphere again, as at the open: renderer C attached at the start tier of the GPU, then measured by the probe,
  /// which may take it flat again
  Future<void> _retrySphere() async {
    final engine = _rendererEngine;
    if (engine == null || !_canRetrySphere) {
      return;
    }
    _log.info('The 360° view asked again by the user after ${_rendering?.flatReason?.name}');
    _setNotice(null);
    _setRendering(null);
    await _prepare(engine);
  }

  void _startProbe() {
    final tier = _rendering?.tier;
    if (tier == null || _renderer == null) {
      return;
    }
    _probe.start(lowestTier: tier.lower == null, onResult: _onProbe);
  }

  Future<void> _onProbe(ProbeVerdict verdict, ProbeSample sample) async {
    final current = _rendering;
    final renderer = _renderer;
    final engine = _rendererEngine;
    if (current == null || current.isFlat || renderer == null || !mounted) {
      return;
    }
    _log.info('Renderer probe at ${current.tier!.name}: $sample, ${verdict.name}');
    String? hwdec;
    try {
      hwdec = engine == null ? null : await (_deps.hwdecCurrent ?? _mpvHwdec)(engine);
    } catch (_) {
      // For the troubleshooting page and the decoding question only
    }
    if (!mounted || !identical(renderer, _renderer)) {
      return;
    }
    final memory = (sample.memoryGrowthMB ?? 0) > RendererProbeLimits.memoryGrowthMB;
    if (verdict != ProbeVerdict.refused &&
        !memory &&
        decodeLimited(sample, hwdec: hwdec) &&
        await _playTranscodedInstead(engine, sample, hwdec)) {
      // The decoder's limit, not the renderer's: nothing is kept for the renderer
      return;
    }
    final automatic = _settings.choice == SphereRendererChoice.automatic;
    // Kept for this page at once, written to the disk in the background: the view does not wait for the disk
    Future<void> remember(PluginTier? tier, String? reason) async {
      final gpu = renderer.glRenderer;
      if (!automatic || gpu == null) {
        return;
      }
      final videoClass = _videoClass ?? (engine == null ? null : await _videoClassOf(engine));
      if (videoClass == null) {
        // A video of no known size: nothing to tell the next videos
        return;
      }
      final remembered = RememberedRendering(
        appVersion: _appVersion ?? '',
        glRenderer: gpu,
        tier: tier,
        videoClass: videoClass,
        reason: reason,
        framesPerSecond: double.parse(sample.framesPerSecond.toStringAsFixed(1)),
        targetFramesPerSecond: sample.targetFramesPerSecond,
        hwdec: hwdec,
        run: sphereRendererRun,
      );
      _settings = _settings.remembering(remembered);
      unawaited(SphereRendererStore.remember(remembered));
    }

    switch (verdict) {
      case ProbeVerdict.keep:
        // A tier kept after a step down keeps the reason of that step for the troubleshooting page
        await remember(current.tier, _stepDownReason);
        if (slowAtLowestTier(sample, lowestTier: current.tier!.lower == null) && mounted) {
          _setNotice(
            _gpuSettingsWindows ? context.t.desktop_video_360_slow_gpu : context.t.desktop_video_360_slow_gpu_plain,
          );
        }
      case ProbeVerdict.refused:
        _log.warning('Renderer C draws nothing at ${current.tier!.name}: ${sample.error ?? 'no error given'}');
        final lower = current.tier!.lower;
        // An intermediate texture the driver refused (too large for its memory) may fit a tier down; a pass it does
        // not compile fits nowhere
        if ((sample.error ?? '').contains('FBO') &&
            lower != null &&
            _settings.choice.forcedTier == null &&
            await renderer.setTier(lower)) {
          _stepDownReason = '${current.tier!.name}: intermediate texture refused';
          _setRendering(SphereRendering.plugin(lower));
          await remember(lower, _stepDownReason);
          _startProbe();
          return;
        }
        await renderer.detach();
        _showFlat(FlatReason.refused);
      case ProbeVerdict.stepDown || ProbeVerdict.fail:
        final next = verdict == ProbeVerdict.fail
            ? const SphereRendering.flat(FlatReason.tooSlow)
            : stepDown(current, _settings.choice);
        if (next == current) {
          // A forced tier: the user asked for it
          return;
        }
        final reason = memory
            ? 'memory +${sample.memoryGrowthMB} MiB'
            : '${sample.framesPerSecond.toStringAsFixed(1)} of ${sample.targetFramesPerSecond} fps';
        if (next.isFlat) {
          await renderer.detach();
          _showFlat(FlatReason.tooSlow);
          // Kept for the troubleshooting page and as where the next video of this kind starts: never as flat, so
          // that it is measured again (sphere_renderer.dart)
          await remember(null, reason);
          return;
        }
        // The plugin allows one tier change a second, and the probe measured for 5 s at least; refused, the same
        // tier is measured again
        if (await renderer.setTier(next.tier!)) {
          _stepDownReason = '${current.tier!.name}: $reason';
          _setRendering(next);
          await remember(next.tier, _stepDownReason);
        }
        _startProbe();
    }
  }

  /// The decoder does not keep up with the original: the server's transcoded stream from where the video is, as the
  /// phones' players do when the original exceeds their decoders (design 2.8 point 2, DP1 section 5), with their
  /// message. False when there is none, when it plays already, or for a raw file of two streams, whose chain has
  /// its own transcoded step.
  Future<bool> _playTranscodedInstead(PlaybackEngine? engine, ProbeSample sample, String? hwdec) async {
    final fallback = widget.args.fallbackUrl;
    if (fallback == null || _usingFallback || _step != null) {
      return false;
    }
    _usingFallback = true;
    var codec = '?';
    try {
      final name = engine == null ? '' : (await _readMpv(engine, 'current-tracks/video/codec')).trim();
      final mime = mimeOfMpvCodec(name);
      codec = mime != null ? videoCodecLabel(mime) : (name.isEmpty ? '?' : name.toUpperCase());
    } catch (_) {
      // Only for the message
    }
    if (!mounted) {
      return true;
    }
    _log.info('The decoding of the original does not keep up ($sample, hwdec ${hwdec ?? '?'}): transcoded stream');
    final info = _controller.videoInfo;
    _probe.stop();
    _ready = false;
    _setNotice(
      context.t.video_source_switched(codec: codec, width: '${info?.width ?? '?'}', height: '${info?.height ?? '?'}'),
    );
    final position = Duration(milliseconds: _controller.onPlaybackPositionChanged.value);
    unawaited(_controller.loadVideoSource(sphericalVideoSource(fallback), startAt: position));
    return true;
  }

  /// The kind of video [engine] plays (sphereVideoClass), null when its size is not known yet
  Future<String?> _videoClassOf(PlaybackEngine engine) async {
    final info = _controller.videoInfo;
    String? codec;
    double? rate;
    String? hwdec;
    try {
      codec = await _readMpv(engine, 'current-tracks/video/codec');
      rate = await (_deps.framesPerSecond ?? _mpvFramesPerSecond)(engine);
      _headsetPlayback.frameRate.value = rate ?? 0;
      hwdec = await (_deps.hwdecCurrent ?? _mpvHwdec)(engine);
    } catch (error) {
      _log.fine('The kind of video was not read whole: $error');
    }
    final videoClass = sphereVideoClass(
      codec: codec,
      width: info?.width,
      height: info?.height,
      framesPerSecond: rate,
      hwdec: hwdec,
    );
    // Two players draw twice the frames of one: a kind of video of its own for the tiers kept
    return videoClass != null && _step?.mode == RawMode.paired ? '$videoClass, two players' : videoClass;
  }

  /// Once the first frame tells what kind of video plays: under Automatic, the tier the probe kept for that kind on
  /// this GPU (sphere_renderer.dart), the probe measuring again from there
  Future<void> _tierForThisVideo() async {
    final renderer = _renderer;
    final engine = _rendererEngine;
    final current = _rendering;
    _videoClass = null;
    if (renderer == null || engine == null || current == null || current.isFlat || !renderer.attached) {
      return;
    }
    final videoClass = await _videoClassOf(engine);
    if (!mounted || !identical(renderer, _renderer) || _rendering != current) {
      return;
    }
    _videoClass = videoClass;
    final start = _startTier;
    if (start == null) {
      // A forced tier stays as it is
      return;
    }
    final glRenderer = renderer.glRenderer;
    final appVersion = _appVersion ?? '';
    final wanted = tierForVideo(
      _settings,
      startTier: start,
      glRenderer: glRenderer,
      appVersion: appVersion,
      videoClass: videoClass,
      run: sphereRendererRun,
    );
    if (wanted == current.tier || !await renderer.setTier(wanted)) {
      return;
    }
    if (!mounted || !identical(renderer, _renderer)) {
      return;
    }
    _log.info('Renderer C at ${wanted.name} for $videoClass, as measured before on this GPU');
    _stepDownReason = _settings
        .rememberedFor(appVersion: appVersion, glRenderer: glRenderer, videoClass: videoClass)
        ?.reason;
    _setRendering(SphereRendering.plugin(wanted));
    // Measured again at the new tier; two stacked streams start the probe once they keep up (_onStackMeasure)
    if (_probe.running) {
      _startProbe();
    }
  }

  void _onReady() {
    if (_ready) {
      return;
    }
    _ready = true;
    _firstFrameTimer?.cancel();
    _firstFrameTimer = null;
    final rendering = _rendering;
    _log.fine(
      'The first frame of the 360° view ${_openWatch.elapsedMilliseconds} ms after the open, '
      '${rendering == null ? 'renderer C not answered' : (rendering.isFlat ? 'flat (${rendering.flatReason?.name})' : 'renderer C at ${rendering.tier?.name}')}',
    );
    if (_still != null && _stillTimer == null) {
      _stillTimer = Timer(stillAfterFirstFrame, () => _dropStill('its first frame'));
    }
    // The 360° players of the phones start playing at once
    unawaited(_controller.play());
    unawaited(_tierForThisVideo());
    if (mounted) {
      setState(() {});
    }
  }

  /// The viewer's last frame gives way to this player's frames
  void _dropStill(String why) {
    _stillTimer?.cancel();
    final still = _still;
    if (still == null) {
      return;
    }
    _still = null;
    _log.fine('The flat frame gave way to the 360° view ${_openWatch.elapsedMilliseconds} ms after the open ($why)');
    if (mounted) {
      setState(() {});
    }
    // After the frame that no longer draws it
    WidgetsBinding.instance.addPostFrameCallback((_) => still.dispose());
  }

  void _onStatus() {
    _visibility.playing = _controller.onPlaybackStatusChanged.value == PlaybackStatus.playing;
    if (mounted) {
      setState(() {});
    }
  }

  void _onTick() {
    if (mounted && _visibility.visible) {
      setState(() {});
    }
  }

  void _onError() {
    final error = _controller.onError.value;
    if (error == null || !mounted) {
      return;
    }
    final step = _step;
    if (step != null && (step.mode != RawMode.stitched || step.lowResolution)) {
      // A raw file of two streams: its own chain, the phones' order
      unawaited(_onRawFailure());
      return;
    }
    final fallback = widget.args.fallbackUrl;
    if (fallback != null && !_usingFallback) {
      // As the phones' players: the server's transcoded stream when the original cannot be played here
      _usingFallback = true;
      _ready = false;
      _setNotice(context.t.desktop_video_360_transcoded);
      unawaited(_controller.loadVideoSource(sphericalVideoSource(fallback)));
      return;
    }
    setState(() => _error = widget.args.errorMessage ?? context.t.errors.unable_to_play_video);
  }

  void _onBuffering() {
    final source = _controller.videoController.value;
    if (!identical(source, _bufferingSource)) {
      unawaited(_bufferingSubscription?.cancel());
      _bufferingSource = source;
      _bufferingSubscription = source?.player.stream.bufferingPercentage.listen((percent) {
        if (_controller.buffering.value && mounted) {
          setState(() => _bufferingPercent = percent.clamp(0, 100).round());
        }
      });
    }
    final buffering = _controller.buffering.value;
    if (mounted) {
      setState(() => _bufferingPercent = buffering ? (_bufferingPercent ?? 0) : null);
    }
  }

  void _setView(ViewAngles view, {required bool moving}) {
    _view = view;
    if (moving) {
      _movedAt = _now();
    }
    _renderer?.setView(view.toPlugin(), moving: moving);
  }

  void _setParams(ProjectionParams params) {
    if (params == _params) {
      return;
    }
    setState(() => _params = params);
    // The headset view takes the new layout
    _headsetChanged.fire();
    final renderer = _renderer;
    if (renderer != null && renderer.attached) {
      // Uniforms of the pass only: the 3D layout and the coverage change nothing of mpv
      unawaited(renderer.setProjection(params.toPlugin()));
    }
  }

  void _onLayout() => _setParams(_params.copyWith(layout: _params.layout.next));

  void _onCoverage() => _setParams(_params.copyWith(coverage: _params.coverage.next));

  Future<void> _playPause() async {
    if (_controller.onPlaybackStatusChanged.value == PlaybackStatus.playing) {
      await _controller.pause();
    } else {
      await _controller.play();
    }
  }

  Future<void> _skip(Duration step) async {
    final position = Duration(milliseconds: _controller.onPlaybackPositionChanged.value) + step;
    await _controller.seekTo(position.inMilliseconds);
  }

  Future<void> _toggleMute() async {
    _muted = !_muted;
    await _controller.setVolume(_muted ? 0 : 1);
    if (mounted) {
      setState(() {});
    }
  }

  void _close() => unawaited(Navigator.of(context).maybePop());

  /// Whether this page is on screen: until it closes, the pool leaves its players to it, paused or not, when a job on
  /// the graphics card lets go of the others (PlayerPool.releaseForGraphicsJob). Taking the second player of a pair
  /// would end the pair for the rest of the viewing, and a 360° video paused here would go blank.
  bool _onScreen() => mounted && !_closed;

  /// The route closed: the session hears the layout and coverage shown last, and the viewer behind takes its video
  /// back
  void _reportClosed() {
    if (_closed) {
      return;
    }
    _closed = true;
    // The headset view goes to the page behind, or waits for a video
    _unregisterHeadset();
    // The second player of two back to the pool now: the page that opened this one takes a player back as soon as it
    // hears of the close, and would otherwise take this one's partner, a failure this page no longer answers
    unawaited(_releasePartner());
    PlayerEventsHub.spherical?.closed(_params.layout, _params.coverage);
    // After the frame: a provider does not change while the widget tree is being finalised
    final signal = _closedSignal;
    unawaited(Future.microtask(signal.raise));
  }

  // Drag: the picture follows the pointer; the controls hide while it moves
  void _onPanStart(DragStartDetails details) {
    _inertia.stop();
    _visibility.dragStarted();
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_trackpadPinch.pinching) {
      return;
    }
    final height = context.size?.height ?? 0;
    _setView(_view.dragged(details.delta, height), moving: true);
  }

  void _onPanEnd(DragEndDetails details) {
    _visibility.dragEnded();
    final height = context.size?.height ?? 0;
    if (height <= 0 || desktopReducedMotion(context) || _trackpadPinch.pinching) {
      _setView(_view, moving: false);
      return;
    }
    final degreesPerPixel = _view.fov / height;
    final velocity = details.velocity.pixelsPerSecond;
    _startInertia(Offset(-velocity.dx * degreesPerPixel, velocity.dy * degreesPerPixel));
  }

  void _startInertia(Offset velocity) {
    _inertiaVelocity = velocity;
    _lastInertiaTick = Duration.zero;
    _inertia.stop();
    unawaited(_inertia.start());
  }

  void _onInertiaTick(Duration elapsed) {
    final dt = (elapsed - _lastInertiaTick).inMicroseconds / 1e6;
    _lastInertiaTick = elapsed;
    if (dt <= 0) {
      return;
    }
    final step = sphereInertiaStep(_view, _inertiaVelocity, dt);
    if (step == null) {
      _inertia.stop();
      // At rest: the sharper filter
      _setView(_view, moving: false);
      return;
    }
    _inertiaVelocity = step.velocity;
    _setView(step.view, moving: true);
  }

  void _onPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    final factor = _trackpadPinch.update(event);
    if ((factor - 1).abs() > 1e-9) {
      _inertia.stop();
      _setView(_view.zoomed(1 / factor), moving: true);
    }
  }

  void _onPointerSignal(PointerSignalEvent event) {
    // A pinch sent as a scale (a browser's, an embedder's)
    if (event is PointerScaleEvent && event.scale > 0) {
      GestureBinding.instance.pointerSignalResolver.register(event, (_) {
        _inertia.stop();
        _setView(_view.zoomed(1 / event.scale), moving: true);
      });
      return;
    }
    final factor = wheelZoomFactor(event);
    if (factor != null) {
      // Claimed, so that nothing around the player scrolls with the same notch
      GestureBinding.instance.pointerSignalResolver.register(event, (_) {
        _inertia.stop();
        _setView(_view.zoomed(factor), moving: true);
      });
    }
  }

  static const _zoomFactor = 1.25;

  static final _arrowDirections = {
    LogicalKeyboardKey.arrowLeft: const Offset(-1, 0),
    LogicalKeyboardKey.arrowRight: const Offset(1, 0),
    LogicalKeyboardKey.arrowUp: const Offset(0, 1),
    LogicalKeyboardKey.arrowDown: const Offset(0, -1),
  };

  /// The keys of design 4.2 for a 360° video; F, F11, Escape and the mouse's back button are the window's
  /// (DesktopShell), since the full screen button makes this page a viewer
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (showsControls(event)) {
      _visibility.activity();
    }
    final key = event.logicalKey;
    // A control that has the focus keeps its own keys: Space and Enter press it, the arrows move the time bar
    final onView = node.hasPrimaryFocus;
    if (_arrowDirections.containsKey(key) && (onView || event is KeyUpEvent)) {
      if (event is KeyDownEvent) {
        _startKeyTurn(key);
      } else if (event is KeyUpEvent) {
        _stopKeyTurn(key);
      }
      return KeyEventResult.handled;
    }
    final zoomIn = isRemoteZoomIn(event);
    if (zoomIn || isRemoteZoomOut(event)) {
      if (isRemotePress(event)) {
        _setView(_view.zoomed(zoomIn ? 1 / _zoomFactor : _zoomFactor), moving: false);
      }
      return KeyEventResult.handled;
    }
    if (!isRemotePress(event)) {
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.space && onView) {
      unawaited(_playPause());
      return KeyEventResult.handled;
    }
    if (remotePlayPauseKeys.contains(key)) {
      final playing = _controller.onPlaybackStatusChanged.value == PlaybackStatus.playing;
      if (remotePlayPauseWantsPlay(key, isPlaying: playing) != playing) {
        unawaited(_playPause());
      }
      return KeyEventResult.handled;
    }
    if (onView && remoteOkKeys.contains(key)) {
      // The rule of the remote's OK: to the controls, which show
      node.nextFocus();
      return KeyEventResult.handled;
    }
    if (remoteSeekForwardKeys.contains(key)) {
      unawaited(_skip(remoteSeekStep));
      return KeyEventResult.handled;
    }
    if (remoteSeekBackwardKeys.contains(key)) {
      unawaited(_skip(-remoteSeekStep));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      unawaited(_controller.seekTo(0));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      final duration = _controller.videoInfo?.duration ?? 0;
      unawaited(_controller.seekTo(duration > 1000 ? duration - 1000 : 0));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM && !isTypingText()) {
      unawaited(_toggleMute());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _startKeyTurn(LogicalKeyboardKey key) {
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
    final velocity = _keyTurnVelocity(_keyTurnNow);
    _heldArrows.remove(key);
    if (_heldArrows.isNotEmpty) {
      return;
    }
    _keyTurn.stop();
    if (desktopReducedMotion(context)) {
      _setView(_view, moving: false);
      return;
    }
    _startInertia(velocity);
  }

  Offset _keyTurnVelocity(Duration now) {
    var velocity = Offset.zero;
    for (final MapEntry(key: key, value: since) in _heldArrows.entries) {
      final speed = remoteTurnSpeed((now - since).inMicroseconds / 1e6, _view.fov);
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
    _setView(_view.turned(velocity * dt), moving: true);
  }

  @override
  void dispose() {
    _reportClosed();
    _stabilizationNoticeTimer?.cancel();
    _stillTimer?.cancel();
    _still?.dispose();
    _still = null;
    unawaited(_stabilizationMessages?.cancel());
    _stabilizationInbox.forget(widget.args.url);
    _probe.stop();
    _stopStackWatch();
    _inertia.dispose();
    _keyTurn.dispose();
    unawaited(_bufferingSubscription?.cancel());
    _controller.onPlaybackReady.removeListener(_onReady);
    _controller.onPlaybackStatusChanged.removeListener(_onStatus);
    _controller.onPlaybackPositionChanged.removeListener(_onTick);
    _controller.onError.removeListener(_onError);
    _controller.buffering.removeListener(_onBuffering);
    _controller.videoController.removeListener(_onBuffering);
    _controller.onPlaybackEnded.removeListener(_onStatus);
    // The second player of two back to the pool, also when the page never got a player of its own
    unawaited(_releasePartner());
    _unregisterHeadset();
    _headsetPlayback.dispose();
    _headsetChanged.dispose();
    // Renderer C off and the player back to the pool, in this order (the adapter's unprepare)
    _controller.dispose();
    _visibility.dispose();
    _rootFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final duration = Duration(milliseconds: _controller.videoInfo?.duration ?? 0);
    final notice = _notice;
    final stabilizationNotice = _stabilizationNotice;
    final error = _error;
    final still = _still;
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _reportClosed();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: TvFocusRing(
          child: Focus(
            focusNode: _rootFocus,
            autofocus: true,
            onKeyEvent: _onKey,
            child: ListenableBuilder(
              listenable: _visibility,
              builder: (context, child) => MouseRegion(
                cursor: _visibility.cursorHidden ? SystemMouseCursors.none : MouseCursor.defer,
                onHover: (_) => _visibility.activity(),
                child: child,
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  LayoutBuilder(
                    builder: (context, constraints) {
                      _onLayoutSize(constraints.biggest);
                      return Listener(
                        onPointerSignal: _onPointerSignal,
                        onPointerDown: (_) => _trackpadPinch.reset(),
                        onPointerPanZoomStart: _trackpadPinch.begin,
                        onPointerPanZoomUpdate: _onPanZoomUpdate,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanStart: _onPanStart,
                          onPanUpdate: _onPanUpdate,
                          onPanEnd: _onPanEnd,
                          onTap: _visibility.toggle,
                          // Full screen, as a double click on any video of the app (video_double_click.dart)
                          onDoubleTap: () => toggleDesktopVideoFullScreen(context, ref),
                          child: _video(),
                        ),
                      );
                    },
                  ),
                  if (still != null && error == null)
                    // Over the player, under the controls: what the viewer showed until this player's first frame
                    IgnorePointer(
                      child: ColoredBox(
                        color: Colors.black,
                        child: RawImage(
                          key: const Key('spherical_still'),
                          image: still,
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.medium,
                        ),
                      ),
                    ),
                  if (error != null)
                    Center(
                      child: Text(error, style: const TextStyle(color: Colors.white, fontSize: 16)),
                    ),
                  SphericalControls(
                    visibility: _visibility,
                    model: SphericalControlsModel(
                      title: widget.args.title,
                      controller: _controller,
                      playing: _controller.onPlaybackStatusChanged.value == PlaybackStatus.playing,
                      position: Duration(milliseconds: _controller.onPlaybackPositionChanged.value),
                      duration: duration,
                      bufferingPercent: _bufferingPercent,
                      muted: _muted,
                      layout: _params.layout,
                      coverage: _params.coverage,
                      raw: _params.isRaw,
                      onClose: _close,
                      onPlayPause: () => unawaited(_playPause()),
                      onSeek: (position) => unawaited(_controller.seekTo(position.inMilliseconds)),
                      onSkip: (step) => unawaited(_skip(step)),
                      onMute: () => unawaited(_toggleMute()),
                      onLayout: _onLayout,
                      onCoverage: _onCoverage,
                      stabilization: _stabilization.buttonVisible ? _stabilization.enabled : null,
                      onStabilization: _toggleStabilization,
                      onRetry360: _canRetrySphere ? () => unawaited(_retrySphere()) : null,
                    ),
                  ),
                  if (stabilizationNotice != null)
                    Positioned(
                      left: 16,
                      right: 16,
                      top: 72,
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: _stabilizationNoticeShown ? 1 : 0,
                          duration: const Duration(milliseconds: 400),
                          child: Semantics(
                            liveRegion: true,
                            child: Center(
                              child: DecoratedBox(
                                key: const Key('spherical_stabilization_notice'),
                                decoration: BoxDecoration(
                                  color: Colors.black87,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                  child: Text(stabilizationNotice, style: const TextStyle(color: Colors.white)),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (notice != null)
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 72,
                      child: Semantics(
                        liveRegion: true,
                        child: Center(
                          child: DecoratedBox(
                            key: const Key('spherical_notice'),
                            decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(8)),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(notice, style: const TextStyle(color: Colors.white)),
                                  ),
                                  IconButton(
                                    tooltip: t.close,
                                    onPressed: () => _setNotice(null),
                                    icon: const Icon(Icons.close, color: Colors.white, size: 18),
                                  ),
                                ],
                              ),
                            ),
                          ),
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
  }

  void _onLayoutSize(Size logical) {
    if (!logical.isFinite || logical.isEmpty) {
      return;
    }
    final size = _physicalSize(logical);
    if (size == _outputSize) {
      return;
    }
    _outputSize = size;
    // After the layout: the plugin merges the sizes of a window dragged by its border
    _renderer?.setOutputSize(size);
  }

  Widget _video() {
    if (!desktopVideoAvailable && _deps.pool == null) {
      return const SizedBox.expand();
    }
    return ValueListenableBuilder<VideoController?>(
      valueListenable: _controller.videoController,
      builder: (context, videoController, _) {
        if (videoController == null) {
          return const SizedBox.expand();
        }
        Widget video(BoxFit fit) => Video(
          key: ObjectKey(videoController),
          controller: videoController,
          controls: NoVideoControls,
          // The view fills the window: its texture has the window's shape (renderer C), or the frame letterboxed
          // when flat
          fit: fit,
          fill: Colors.black,
          filterQuality: FilterQuality.medium,
          wakelock: true,
          pauseUponEnteringBackgroundMode: false,
          resumeUponEnteringForegroundMode: false,
        );
        if (!_showsFlat) {
          return video(sphereVideoFit(_rendering));
        }
        // A 3D video shown flat: the eye the sphere would show (flat_eye_view.dart)
        final crop = _flatEyeCrop;
        return crop == null
            ? video(BoxFit.contain)
            : FlatEyeView(frame: videoController.rect, crop: crop, video: video);
      },
    );
  }

  /// Whether the video shows flat: decided, or, before renderer C answered, where it does not draw this video (a raw
  /// file on macOS). Where it does, before it answered, the frame stays letterboxed as before release 51
  /// ([sphereVideoFit])
  bool get _showsFlat => _rendering?.isFlat ?? !_pluginForThis;

  /// The eye of a 3D video shown flat, null for a video of one picture and the lenses of a raw file
  FlatEyeCrop? get _flatEyeCrop => _params.isRaw ? null : flatEyeCrop(_params.layout, _params.eye);
}

/// The fit of the video of the sphere where renderer C exists (Windows, Linux, macOS): the window's shape once it
/// draws, the frame letterboxed while it has not answered yet and once it fell back to flat, so that no frame is ever
/// stretched to the window
@visibleForTesting
BoxFit sphereVideoFit(SphereRendering? rendering) => (rendering?.isFlat ?? true) ? BoxFit.contain : BoxFit.fill;
