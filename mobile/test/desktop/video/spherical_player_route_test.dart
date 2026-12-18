// The 360° player of the computers as a route (spherical_player_route.dart, design 2.6), on a pooled fake player and
// renderer C over a fake plugin: the view is on before the file opens, so the first frame is already the view; a drag
// turns the view through the plugin only; the 3D button changes the projection; closing gives the plugin up before
// the player goes back to the pool, tells the session the layout and coverage shown last (PlayerEventsHub) and the
// viewer behind that it can take its video back (externalPlayerClosedProvider); a failure of the original plays the
// transcoded stream; a refused plugin plays flat with the message; a pair of raw files plays both lenses stacked by
// lavfi-complex when the switch says this computer keeps up, else the phones' fallback chain with their messages.
// The renderer probe on the page: what it kept applies to the same kind of video once its first frame shows and never
// as flat, a decoding that falls short plays the transcoded stream instead, a renderer that draws nothing goes flat
// (or a tier down for its intermediate texture); a step of the chain that fails while it loads is not lost; a page
// closed while a raw file is prepared leaves nothing of it on the pooled player; a pair paused on screen keeps both its
// players when a job on the graphics card lets go of the others (issue #13); a hand over of this page's player and a
// lost picture of it end the pair without waiting for the turn of the pool they run in (lot 13b). A raw video
// stabilised with its camera's motion (issue 14, lot d2): its table goes to renderer C once, the button of the player
// turns it off and on and the setting follows, a notice fades after a few seconds, and nothing shows where the view
// is not the stitched sphere.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/desktop/video/decoder_measure.dart';
import 'package:immich_mobile/desktop/video/desktop_player.dart';
import 'package:immich_mobile/desktop/video/desktop_stabilization.dart';
import 'package:immich_mobile/desktop/video/external_player_closed.provider.dart';
import 'package:immich_mobile/desktop/video/media_kit_controller_adapter.dart';
import 'package:immich_mobile/desktop/video/raw_two_stream_switch.dart';
import 'package:immich_mobile/desktop/video/raw_two_streams.dart';
import 'package:immich_mobile/desktop/video/render/sphere_renderer.dart';
import 'package:immich_mobile/desktop/video/spherical_controls.dart';
import 'package:immich_mobile/desktop/video/spherical_player_route.dart';
import 'package:immich_mobile/desktop/video/xr/headset_view_service.dart';
import 'package:immich_mobile/desktop/window/desktop_shell.dart';
import 'package:immich_mobile/desktop/window/full_screen.dart';
import 'package:immich_mobile/domain/models/sphere_coverage.dart';
import 'package:immich_mobile/domain/models/stereo_layout.dart';
import 'package:immich_mobile/domain/services/player_events_hub.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/platform/spherical_video_api.g.dart' show SphericalVideoEvents;
import 'package:immuch_desktop_video/immuch_desktop_video.dart';
import 'package:logging/logging.dart';
import 'package:media_kit_video/sphere.dart';

import '../window/full_screen_fakes.dart';
import '../window/trackpad_pinch_sequences.dart';
import 'fake_playback_engine.dart';

const _intel = 'ANGLE (Intel, Intel(R) UHD Graphics (0x0000A788) Direct3D11 vs_5_0 ps_5_0, D3D11)';
const _nvidia = 'ANGLE (NVIDIA, NVIDIA GeForce RTX 4060 Laptop GPU (0x000028E0) Direct3D11 vs_5_0 ps_5_0, D3D11)';

/// What the plugin counted over one second of the probe
ProjectionStats _second({int frames = 30, double drawMs = 8, int failed = 0, String? error}) => ProjectionStats(
  enabled: true,
  frames: frames,
  redraws: 0,
  failed: failed,
  frameMs: List.filled(frames, drawMs),
  redrawMs: const [],
  lockedMs: const [],
  frameWidth: 1920,
  frameHeight: 1080,
  error: error,
);

// An X3 pair (example C of raw_video_plan_test.dart, its lenses shortened to what the stitch reads)
const _pair =
    '{"version":2,"kind":"dualFisheye","layout":"twoFiles","camera":"Insta360 X3","frameWidth":5760,'
    '"frameHeight":2880,"tracks":[{"file":0,"videoTrack":0,"trackId":1,"width":2880,"height":2880,"codec":"hvc1",'
    '"codecs":"hvc1.1.6.L153","bitDepth":8},{"file":1,"videoTrack":0,"trackId":1,"width":2880,"height":2880,'
    '"codec":"hvc1","codecs":"hvc1.1.6.L153","bitDepth":8}],"secondUrl":null,"secondFallbackUrl":null,'
    '"trackOrder":[1,0],"trackOrderSource":"fileName","calibrationSource":"file","gravitySource":"imu",'
    '"model":"mei","canvasSquare":5952.0,"maxTheta":100.0,"blendStart":85.0,"blendEnd":95.0,"lenses":['
    '{"texture":1,"region":[0.0,0.0,1.0,1.0],"cx":2967.48,"cy":2999.85,"fx":4627.54,"fy":4627.46,"xi":1.94817,'
    '"k1":0.388,"k2":1.295,"k3":-3.968,"k4":0.0,"k5":0.0,"p1":0.0,"p2":0.0,'
    '"viewToLens":[-1.0,0.0,0.0,0.0,1.0,0.0,0.0,0.0,-1.0]},'
    '{"texture":0,"region":[0.0,0.0,1.0,1.0],"cx":8933.2,"cy":2998.62,"fx":4615.53,"fy":4615.53,"xi":1.94817,'
    '"k1":0.393,"k2":1.256,"k3":-3.907,"k4":0.0,"k5":0.0,"p1":0.0,"p2":0.0,'
    '"viewToLens":[1.0,0.0,0.0,0.0,1.0,0.0,0.0,0.0,1.0]}]}';

// One X3 file, both lenses side by side in one stream (example A of raw_video_plan_test.dart, shortened)
const _sideBySide =
    '{"version":2,"kind":"dualFisheye","layout":"sideBySide","camera":"Insta360 X3","frameWidth":5760,'
    '"frameHeight":2880,"tracks":[{"file":0,"videoTrack":0,"trackId":1,"width":5760,"height":2880,"codec":"hvc1",'
    '"codecs":"hvc1.1.6.L153","bitDepth":8}],"secondUrl":null,"secondFallbackUrl":null,"trackOrder":null,'
    '"trackOrderSource":"single","calibrationSource":"file","gravitySource":"imu","model":"mei","canvasSquare":5952.0,'
    '"maxTheta":100.0,"blendStart":85.0,"blendEnd":95.0,"lenses":['
    '{"texture":0,"region":[0.0,0.0,0.5,1.0],"cx":2967.48,"cy":2999.85,"fx":4627.54,"fy":4627.46,"xi":1.94817,'
    '"k1":0.388,"k2":1.295,"k3":-3.968,"k4":0.0,"k5":0.0,"p1":0.0,"p2":0.0,'
    '"viewToLens":[-1.0,0.0,0.0,0.0,1.0,0.0,0.0,0.0,-1.0]},'
    '{"texture":0,"region":[0.5,0.0,0.5,1.0],"cx":8933.2,"cy":2998.62,"fx":4615.53,"fy":4615.53,"xi":1.94817,'
    '"k1":0.393,"k2":1.256,"k3":-3.907,"k4":0.0,"k5":0.0,"p1":0.0,"p2":0.0,'
    '"viewToLens":[1.0,0.0,0.0,0.0,1.0,0.0,0.0,0.0,1.0]}]}';

class _Channel implements PluginChannel {
  _Channel(this.players, {this.refuse, this.glRenderer = _intel});

  final FakePlayers players;
  final String? refuse;
  final String glRenderer;

  /// What the plugin counted since the previous call, null for nothing
  ProjectionStats? Function()? counts;
  final calls = <String>[];
  final setups = <ProjectionSetup>[];
  final views = <(PluginView, bool)>[];

  /// What the player had been asked when the plugin was turned on
  List<String>? playerCallsAtEnable;

  @override
  Future<ProjectionResult> enable(int handle, ProjectionSetup setup) async {
    calls.add('enable');
    setups.add(setup);
    playerCallsAtEnable ??= [...players.made.first.calls];
    if (refuse != null) {
      return ProjectionResult(ok: false, reason: refuse, clientVersion: 2, glRenderer: glRenderer);
    }
    return ProjectionResult(
      ok: true,
      clientVersion: 3,
      glRenderer: glRenderer,
      outputWidth: setup.outputWidth,
      outputHeight: setup.outputHeight,
    );
  }

  @override
  Future<ProjectionResult> disable(int handle) async {
    calls.add('disable with ${players.made.first.calls.where((call) => call == 'stop').length} stops');
    return const ProjectionResult(ok: true);
  }

  @override
  Future<bool> setView(int handle, PluginView view, {required bool sharp}) async {
    views.add((view, sharp));
    return true;
  }

  @override
  Future<ProjectionStats?> stats(int handle, {bool probe = false}) async => counts?.call();

  /// The pairs of two players asked, and why the plugin refuses them (null: it accepts)
  final partners = <(int, int?)>[];
  String? refusePartner;

  @override
  Future<ProjectionResult> setPartner(int handle, int? partner) async {
    partners.add((handle, partner));
    final refused = refusePartner;
    return refused == null ? const ProjectionResult(ok: true) : ProjectionResult(ok: false, reason: refused);
  }

  /// The stabilisation calls: the switch, whether the table was replaced, the table
  final stabilizations = <(bool, bool, PluginStabilization?)>[];

  @override
  Future<StabilizationResult> setStabilization(
    int handle, {
    required bool enabled,
    required bool replaceTable,
    PluginStabilization? table,
  }) async {
    stabilizations.add((enabled, replaceTable, table));
    return const StabilizationResult(ok: true);
  }
}

class _Session implements SphericalVideoEvents {
  final closings = <(StereoLayout, SphereCoverage)>[];

  /// The switch of the stabilisation as the user turned it in the player
  final stabilizations = <bool>[];

  @override
  void closed(StereoLayout stereoLayout, SphereCoverage coverage) => closings.add((stereoLayout, coverage));

  @override
  void stabilizationChanged(bool enabled) => stabilizations.add(enabled);

  // A computer has no gyroscope: its player never sends this
  @override
  void motionChanged(bool enabled) => fail('the 360° player of a computer has no gyroscope button');
}

void main() {
  late Directory folder;
  late FakePlayers players;
  late _Channel channel;
  late _Session session;
  late ProviderContainer container;
  late List<String> mpv;
  late Map<String, String> mpvValues;
  late DateTime clock;
  late bool externalReadable;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('spherical_player_route_test');
    SphereRendererStore.forget();
    SphereRendererStore.folder = () async => folder;
    session = _Session();
    PlayerEventsHub.setUpSpherical(session);
    container = ProviderContainer();
    mpv = [];
    mpvValues = {};
    clock = DateTime(2026, 10, 10, 12);
    externalReadable = true;
  });

  tearDown(() {
    PlayerEventsHub.setUpSpherical(null);
    container.dispose();
    SphereRendererStore.forget();
    folder.deleteSync(recursive: true);
  });

  SphericalPlayerDependencies dependencies({
    String? refuse,
    bool silent = false,
    bool integrated = true,
    String glRenderer = _intel,
    String? hwdec,
    DesktopVideoSourceResolver? resolve,
    bool pairing = false,
    String? refusePartner,
    bool pluginSupported = true,
    bool? stitchSupported = true,
    bool gpuSettingsWindows = false,
    DesktopStabilizationInbox? stabilization,
  }) {
    // Made in the test's own zone: the pool's futures then complete as the test pumps
    players = FakePlayers(onCreate: (engine) => engine.autoLoad = silent ? null : const Duration(seconds: 60));
    // The measures stay in memory: a folder that cannot be had, so that no file of the app is touched
    Future<Directory> noFolder() => Future.error(const FileSystemException('no folder in the tests'));
    final adapter = GpuAdapter.fromJson({
      'name': integrated ? 'Intel(R) UHD Graphics' : 'NVIDIA GeForce RTX 4060 Laptop GPU',
      'vendorId': integrated ? 0x8086 : 0x10de,
      'integrated': integrated,
    });
    channel = _Channel(players, refuse: refuse, glRenderer: glRenderer)..refusePartner = refusePartner;
    return SphericalPlayerDependencies(
      pool: players.pool,
      resolve: resolve ?? (source) async => source.path,
      pluginFor: (engine) => PluginRenderer(
        handle: () async => 42,
        setMpvProperty: (name, value) async => mpv.add('$name=$value'),
        channel: channel,
      ),
      setMpv: (engine, name, value) async => mpv.add('$name=$value'),
      mpvCommand: (engine, command) async => mpv.add(command.join(' ')),
      readMpv: (engine, name) async => mpvValues[name] ?? '',
      twoStreams: () => TwoStreamSwitch(
        store: TwoStreamMeasureStore(folder: noFolder),
        decoderMeasures: DecoderMeasureStore(folder: noFolder),
        adapter: () async => adapter,
        pairing: pairing,
      ),
      readable: (url) async => !url.contains('LRV_') && externalReadable,
      firstFrameTimeout: const Duration(seconds: 3),
      now: () => clock,
      framesPerSecond: (_) async => 30,
      appVersion: () async => 'test',
      pluginSupported: pluginSupported,
      stitchSupported: stitchSupported,
      gpuSettingsWindows: gpuSettingsWindows,
      memoryMB: () => 100,
      hwdecCurrent: (_) async => hwdec,
      stabilization: stabilization ?? DesktopStabilizationInbox(),
    );
  }

  /// A page with a button that opens the player, as DesktopSphericalVideoApi pushes it
  Future<void> pumpLauncher(
    WidgetTester tester,
    SphericalPlayerArgs args, {
    String? refuse,
    bool silent = false,
    bool integrated = true,
    String glRenderer = _intel,
    String? hwdec,
    DesktopVideoSourceResolver? resolve,
    bool pairing = false,
    String? refusePartner,
    bool pluginSupported = true,
    bool? stitchSupported = true,
    bool gpuSettingsWindows = false,
    DesktopStabilizationInbox? stabilization,
    bool inShell = false,
  }) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final deps = dependencies(
      refuse: refuse,
      silent: silent,
      integrated: integrated,
      glRenderer: glRenderer,
      hwdec: hwdec,
      resolve: resolve,
      pairing: pairing,
      refusePartner: refusePartner,
      pluginSupported: pluginSupported,
      stitchSupported: stitchSupported,
      gpuSettingsWindows: gpuSettingsWindows,
      stabilization: stabilization,
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: EasyLocalization(
          supportedLocales: locales.values.toList(),
          path: translationsPath,
          startLocale: locales.values.first,
          fallbackLocale: locales.values.first,
          saveLocale: false,
          useFallbackTranslations: true,
          assetLoader: const CodegenLoader(),
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => unawaited(
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) {
                            final page = DesktopSphericalPlayerPage(args: args, dependencies: deps);
                            // The keys of the window, as the app has them over every page
                            return inShell ? DesktopShell(child: page) : page;
                          },
                        ),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  DesktopSphericalPlayerPageState page(WidgetTester tester) =>
      tester.state<DesktopSphericalPlayerPageState>(find.byType(DesktopSphericalPlayerPage));

  Future<void> close(WidgetTester tester) async {
    // The mouse moves first: the controls hide 3 s after the last move while the video plays
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(800, 450));
    await mouse.moveTo(const Offset(810, 455));
    await tester.pump();
    await mouse.removePointer();
    await tester.pump();
    await tester.tap(find.byKey(const Key('spherical_close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
  }

  test('Windows: the frame letterboxed until renderer C answers, the window\'s shape once it draws', () {
    expect(sphereVideoFit(null), BoxFit.contain, reason: 'before the attach, as before release 51');
    expect(sphereVideoFit(const SphereRendering.plugin(PluginTier.w2880)), BoxFit.fill);
    expect(sphereVideoFit(const SphereRendering.flat(FlatReason.refused)), BoxFit.contain);
  });

  testWidgets('the view is on before the file opens, and the video plays at once', (tester) async {
    await pumpLauncher(tester, const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'));
    final engine = players.made.single;
    expect(channel.playerCallsAtEnable, isNot(contains(startsWith('open'))));
    expect(engine.calls, contains('open /videos/sphere.mp4 at 0'));
    expect(engine.calls.last, 'play');
    expect(mpv, ['keepaspect=no']);
    final setup = channel.setups.last;
    expect(setup.kind, ProjectionKind.equirect);
    expect((setup.outputWidth, setup.outputHeight), (1600, 900), reason: 'the window, in physical pixels');
    expect(setup.maxFrameWidth, 2880, reason: 'an integrated GPU starts at 2880');
    expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.w2880));
    expect(find.text('sphere.mp4'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the video starts where the viewer was when the user switched to the 360° view', (tester) async {
    await pumpLauncher(
      tester,
      const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4', startAt: Duration(seconds: 7)),
    );
    final engine = players.made.single;
    expect(engine.calls, contains('open /videos/sphere.mp4 at 7000'));
    expect(engine.calls.last, 'play');
    await close(tester);
  });

  // The Windows session of 1 Dec 2026 (release-57/video-viewer.md item 2): about a second of black while this player
  // opened the file. The viewer's last frame shows meanwhile, under the controls, until the first frame of this player
  // reached the window; then it gives way and is disposed.
  testWidgets("the viewer's last frame shows until the first frame of the 360° view, then gives way", (tester) async {
    final still = (await tester.runAsync(() => createTestImage(width: 160, height: 90, cache: false)))!;
    await pumpLauncher(
      tester,
      SphericalPlayerArgs(
        url: '/videos/sphere.mp4',
        title: 'sphere.mp4',
        startAt: const Duration(seconds: 7),
        still: still,
      ),
      silent: true,
    );
    final shown = find.byKey(const Key('spherical_still'));
    expect(shown, findsOneWidget);
    expect(tester.widget<RawImage>(shown).image, same(still));
    expect(tester.widget<RawImage>(shown).fit, BoxFit.contain, reason: 'as the viewer showed it');
    await tester.pump(const Duration(seconds: 2));
    expect(shown, findsOneWidget, reason: 'no frame of this player yet: never the black of a player that opens');

    players.made.single.load(const Duration(seconds: 60));
    await tester.pump();
    expect(shown, findsOneWidget, reason: 'the frame mpv drew still has to reach the window');
    // 150 ms after the first frame, not before (renderer C's frame on its way to the window)
    await tester.pump(const Duration(milliseconds: 149));
    expect(shown, findsOneWidget, reason: 'held 150 ms after the first frame');
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(shown, findsNothing);
    expect(page(tester).still, isNull);
    expect(still.debugDisposed, isTrue);
    await close(tester);
  });

  testWidgets('without a frame of the viewer the page is as before, and a failure hides the frame it showed', (
    tester,
  ) async {
    await pumpLauncher(tester, const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'));
    expect(find.byKey(const Key('spherical_still')), findsNothing);
    await close(tester);

    final still = (await tester.runAsync(() => createTestImage(width: 160, height: 90, cache: false)))!;
    await pumpLauncher(
      tester,
      SphericalPlayerArgs(url: '/videos/broken.mp4', title: 'broken.mp4', still: still),
      silent: true,
    );
    expect(find.byKey(const Key('spherical_still')), findsOneWidget);
    players.made.single.emit(PlayerEventKind.failed, 'no decoder');
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('spherical_still')), findsNothing, reason: 'the error shows over black');
    expect(find.text('Unable to play video'), findsOneWidget);
    await close(tester);
    expect(still.debugDisposed, isTrue, reason: 'disposed with the page');
  });

  testWidgets('the times from the open to the first frame, in the log at the fine level', (tester) async {
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    addTearDown(() => Logger.root.level = level);
    final lines = <String>[];
    final subscription = Logger.root.onRecord
        .where((record) => record.loggerName == 'SphericalPlayer' && record.level == Level.FINE)
        .listen((record) => lines.add(record.message));
    addTearDown(subscription.cancel);
    final still = (await tester.runAsync(() => createTestImage(width: 160, height: 90, cache: false)))!;
    await pumpLauncher(
      tester,
      SphericalPlayerArgs(
        url: '/videos/sphere.mp4',
        title: 'sphere.mp4',
        startAt: const Duration(seconds: 7),
        still: still,
      ),
      silent: true,
    );
    players.made.single.load(const Duration(seconds: 60));
    await tester.pump();
    await tester.pump(DesktopSphericalPlayerPageState.stillAfterFirstFrame);
    await tester.pump();
    expect(lines, [
      'The 360° view opens at 7000 ms, the flat frame shown until its first frame',
      matches(RegExp(r'^A player for the 360° view \d+ ms after the open$')),
      matches(RegExp(r'^Renderer C attached at w2880 \d+ ms after the open$')),
      matches(RegExp(r'^The first frame of the 360° view \d+ ms after the open, renderer C at w2880$')),
      matches(RegExp(r'^The flat frame gave way to the 360° view \d+ ms after the open \(its first frame\)$')),
    ]);
    await close(tester);
  });

  // Tester of issue 26: the 360° view seemed impossible to turn off. Its cross says where it goes, and Escape does it,
  // as on the Spatial photo page
  testWidgets('the cross says it goes back to the flat view, and Escape does the same', (tester) async {
    final window = FakeFullScreenWindow();
    container.dispose();
    container = ProviderContainer(overrides: [desktopWindowProvider.overrideWithValue(window)]);
    await pumpLauncher(
      tester,
      const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'),
      inShell: true,
    );
    expect(find.byTooltip('Back to the flat view (Esc)'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(DesktopSphericalPlayerPage), findsNothing);
    expect(session.closings, isNotEmpty, reason: 'the viewer behind takes its video back');
  });

  testWidgets('a drag turns the view through the plugin, never through mpv', (tester) async {
    await pumpLauncher(tester, const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'));
    channel.views.clear();
    final mpvBefore = [...mpv];
    final enablesBefore = channel.setups.length;
    await tester.dragFrom(const Offset(800, 450), const Offset(-200, 100));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final view = page(tester).view;
    // 90 degrees over 900 pixels: a drag of 200 to the left turns 20 degrees to the right, 100 down looks 10 up
    expect(view.yaw, greaterThan(15));
    expect(view.pitch, greaterThan(7));
    expect(channel.views, isNotEmpty);
    expect(channel.views.any((sent) => !sent.$2), isTrue, reason: 'bilinear while it moves');
    // Inertia, then the sharper filter at rest
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    expect(channel.views.last.$2, isTrue);
    expect(mpv, mpvBefore, reason: 'no mpv property changes while the view moves');
    expect(channel.setups.length, enablesBefore, reason: 'nor the setup of the plugin');
    await close(tester);
  });

  // A double click on the 360° video, on a computer (video_double_click.dart, 29 November 2026): full screen, again off;
  // a drag still turns the view and asks nothing; a tap still shows or hides the controls, once
  testWidgets('a double click goes full screen and back; a drag turns the view and asks nothing', (tester) async {
    final window = FakeFullScreenWindow();
    container.dispose();
    container = ProviderContainer(overrides: [desktopWindowProvider.overrideWithValue(window)]);
    await pumpLauncher(tester, const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'));
    final visibility = tester.widget<SphericalControls>(find.byType(SphericalControls)).visibility;

    await tester.dragFrom(const Offset(800, 450), const Offset(-200, 100), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(page(tester).view.yaw, greaterThan(15));
    expect(window.calls, isEmpty, reason: 'a drag is no double click');

    await doubleClickAt(tester, const Offset(800, 450));
    await tester.pump(kDoubleTapTimeout);
    expect(window.calls, [true]);
    await doubleClickAt(tester, const Offset(800, 450));
    await tester.pump(kDoubleTapTimeout);
    expect(window.calls, [true, false]);
    await removeTestMouse(tester);

    final shown = visibility.visible;
    await tester.tapAt(const Offset(800, 450), kind: PointerDeviceKind.touch);
    await tester.pump();
    expect(visibility.visible, shown, reason: 'a second tap may still come');
    await tester.pump(kDoubleTapTimeout);
    expect(visibility.visible, !shown, reason: 'one tap, one change');
    expect(window.calls, [true, false]);
    await close(tester);
  });

  testWidgets('a pinch of the touchpad zooms; the pan Windows sends with it turns nothing and leaves no inertia', (
    tester,
  ) async {
    await pumpLauncher(tester, const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'));
    final before = page(tester).view;
    const at = Offset(1100, 600);
    await sendPanZoom(tester, at, windowsPinch(2, at));
    await tester.pumpAndSettle();
    final after = page(tester).view;
    expect(after.fov, closeTo(before.fov / 2, 0.01));
    // The first reports, before the scale says it is a pinch, turn it by their 2 px of pan at most
    expect(after.yaw, closeTo(before.yaw, 0.5), reason: 'no turn, no inertia');
    expect(after.pitch, closeTo(before.pitch, 0.5));
    // Two fingers that scroll still turn it; a scale signal zooms
    await sendPanZoom(tester, at, scroll(const Offset(-200, 0)));
    await tester.pumpAndSettle();
    expect(page(tester).view.yaw, greaterThan(after.yaw));
    tester.binding.handlePointerEvent(const PointerScaleEvent(position: at, scale: 1.5));
    await tester.pump();
    expect(page(tester).view.fov, closeTo(before.fov / 3, 0.01));
    await close(tester);
  });

  testWidgets('the 3D button cycles the layout through the plugin; closing reports it and gives the player back', (
    tester,
  ) async {
    final closings = <int>[];
    container.listen(externalPlayerClosedProvider, (_, next) => closings.add(next));
    await pumpLauncher(tester, const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'));
    await tester.tap(find.byKey(const Key('spherical_layout')));
    await tester.pump();
    expect(channel.setups.last.eye, [0, 0, 1, 0.5], reason: 'top and bottom: the left eye on top');
    await tester.tap(find.byKey(const Key('spherical_coverage')));
    await tester.pump();
    expect(channel.setups.last.crop, [0.25, 0, 0.5, 1]);

    await close(tester);
    expect(session.closings, [(StereoLayout.topBottom, SphereCoverage.half)]);
    expect(closings, [1]);
    expect(channel.calls.where((call) => call.startsWith('disable')), [
      'disable with 0 stops',
    ], reason: 'the plugin is given up before the pool stops the player');
    expect(players.made.single.calls, contains('stop'));
    expect(mpv.last, 'keepaspect=yes');
    expect(players.pool.idleCount(PlayerKind.playback), 1);
  });

  testWidgets('the original fails: the transcoded stream plays, with a word about it', (tester) async {
    await pumpLauncher(
      tester,
      const SphericalPlayerArgs(url: '/videos/original.mp4', title: 'x.mp4', fallbackUrl: '/videos/transcoded.mp4'),
    );
    final engine = players.made.single;
    engine.emit(PlayerEventKind.failed, 'libmpv: loading failed');
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(engine.calls, contains('open /videos/transcoded.mp4 at 0'));
    expect(find.text("The original could not be played: playing the server's transcoded stream."), findsOneWidget);
    await close(tester);
  });

  testWidgets('a context without OpenGL ES 3.0: the frame flat, with the message', (tester) async {
    await pumpLauncher(
      tester,
      const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'),
      refuse: 'OpenGL ES 2.0 context: renderer C needs ES 3.0',
    );
    expect(page(tester).rendering, const SphereRendering.flat(FlatReason.refused));
    expect(find.text('This computer cannot show the 360° view of this video: it plays flat.'), findsOneWidget);
    expect(players.made.single.calls, contains('open /videos/sphere.mp4 at 0'));
    expect(mpv, ['keepaspect=no', 'keepaspect=yes'], reason: 'mpv keeps the shape of the flat frame');
    await close(tester);
  });

  testWidgets('a raw file renderer C refuses on Windows keeps the phones\' words for an unstitched frame', (
    tester,
  ) async {
    final pair = _pair.replaceFirst('"secondUrl":null', '"secondUrl":"/videos/VID_20240908_193126_10_004.insv"');
    await pumpLauncher(
      tester,
      SphericalPlayerArgs(url: '/videos/VID_20240908_193126_00_004.insv', title: 'x3.insv', rawProjection: pair),
      refuse: 'OpenGL ES 2.0 context: renderer C needs ES 3.0',
    );
    expect(page(tester).rendering, const SphereRendering.flat(FlatReason.refused));
    expect(
      find.text('The 360° stitching failed on this device. The video shows as the camera recorded it.'),
      findsOneWidget,
    );
    expect(find.textContaining('raw 360° camera videos play as the camera recorded them'), findsNothing);
    await close(tester);
  });

  // A renderer C that draws the 360° view but does not stitch raw camera files (macOS with media_kit_360 patch 20, desktop
  // parity lot S1; patch 22 stitches there too): a raw file shows as the camera recorded it, with words that say it is
  // not on this computer yet, never that something failed. The Mac runner's device draws the rest
  group('renderer C without the stitches (macOS before patch 22)', () {
    const rawMessage =
        'On this computer, raw 360° camera videos play as the camera recorded them for now. 360° videos and photos '
        'show in 360°.';
    const computerMessage = 'This computer cannot show the 360° view of this video: it plays flat.';
    const stitchMessage = 'The 360° stitching failed on this device. The video shows as the camera recorded it.';
    const paravirtual = 'Metal (Apple Paravirtual device)';

    testWidgets('a 360° video is drawn by the plugin, the Mac runner\'s device above the lowest tier', (tester) async {
      await pumpLauncher(
        tester,
        const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'),
        stitchSupported: false,
        glRenderer: paravirtual,
      );
      expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.w4096));
      final setup = channel.setups.last;
      expect(setup.kind, ProjectionKind.equirect);
      expect(setup.eye, [0.0, 0.0, 1.0, 1.0]);
      expect(setup.crop, [0.0, 0.0, 1.0, 1.0]);
      expect(find.text(rawMessage), findsNothing);
      expect(find.text(computerMessage), findsNothing);
      await close(tester);
    });

    testWidgets('a VR180 video shows its left eye on the front half of the sphere', (tester) async {
      await pumpLauncher(
        tester,
        const SphericalPlayerArgs(
          url: '/videos/vr180.mp4',
          title: 'vr180.mp4',
          layout: StereoLayout.leftRight,
          coverage: SphereCoverage.half,
        ),
        stitchSupported: false,
        glRenderer: paravirtual,
      );
      expect(page(tester).rendering!.isFlat, isFalse);
      final setup = channel.setups.last;
      expect(setup.kind, ProjectionKind.equirect);
      expect(setup.eye, [0.0, 0.0, 0.5, 1.0]);
      expect(setup.crop, [0.25, 0.0, 0.5, 1.0]);
      await close(tester);
    });

    testWidgets('a top and bottom 3D 360° video shows its top eye on the whole sphere', (tester) async {
      await pumpLauncher(
        tester,
        const SphericalPlayerArgs(url: '/videos/tb.mp4', title: 'tb.mp4', layout: StereoLayout.topBottom),
        stitchSupported: false,
        glRenderer: paravirtual,
      );
      expect(page(tester).rendering!.isFlat, isFalse);
      final setup = channel.setups.last;
      expect(setup.eye, [0.0, 0.0, 1.0, 0.5]);
      expect(setup.crop, [0.0, 0.0, 1.0, 1.0]);
      await close(tester);
    });

    testWidgets('a raw file of two lenses shows them as recorded, and says raw videos stay so here for now', (
      tester,
    ) async {
      final pair = _pair.replaceFirst('"secondUrl":null', '"secondUrl":"/videos/VID_20240908_193126_10_004.insv"');
      const first = '/videos/VID_20240908_193126_00_004.insv';
      await pumpLauncher(
        tester,
        SphericalPlayerArgs(url: first, title: 'x3.insv', rawProjection: pair),
        stitchSupported: false,
        glRenderer: paravirtual,
      );
      expect(page(tester).rendering, const SphereRendering.flat(FlatReason.unsupported));
      expect(find.text(rawMessage), findsOneWidget);
      expect(find.text(stitchMessage), findsNothing, reason: 'no stitch failed: there is none on this system yet');
      expect(players.made, hasLength(1), reason: 'no second player without the stitches');
      expect(players.made.single.calls, contains('open $first at 0'));
      expect(channel.setups, isEmpty, reason: 'no stitch asked of the plugin');
      expect(find.byKey(const Key('spherical_retry_360')), findsNothing, reason: 'no sphere to show again');
      await close(tester);
    });
  });

  // macOS since media_kit_360 patch 22 (desktop parity lot S2): renderer C stitches raw camera files there too, in Metal,
  // and its players are not paired (PluginRenderer.pairingSupported is Windows only): a raw file of two streams is
  // stacked in one player and stitched, as on Linux, and the words of a system without the stitches never show
  group('renderer C with the stitches, without pairing (macOS)', () {
    const rawMessage =
        'On this computer, raw 360° camera videos play as the camera recorded them for now. 360° videos and photos '
        'show in 360°.';
    const paravirtual = 'Metal (Apple Paravirtual device)';

    testWidgets("the stitch gate is the plugin's: wherever renderer C exists it stitches, macOS included", (
      tester,
    ) async {
      // Without the test's own answer: what media_kit_360 says of this system (Windows, Linux and macOS since patch 22;
      // the Linux and Windows runs pass with any pin, the macOS run only with patch 22)
      expect(PluginRenderer.stitchSupported, Platform.isWindows || Platform.isLinux || Platform.isMacOS);
      // and the stabilisation of raw files too (Windows, Linux, and macOS since patch 23)
      expect(PluginRenderer.stabilizationSupported, Platform.isWindows || Platform.isLinux || Platform.isMacOS);
      final pair = _pair.replaceFirst('"secondUrl":null', '"secondUrl":"/videos/VID_20240908_193126_10_004.insv"');
      await pumpLauncher(
        tester,
        SphericalPlayerArgs(url: '/videos/VID_20240908_193126_00_004.insv', title: 'x3.insv', rawProjection: pair),
        stitchSupported: null,
        glRenderer: paravirtual,
      );
      expect(page(tester).rendering!.isFlat, isFalse);
      expect(channel.setups.last.kind, ProjectionKind.fisheyePair);
      expect(find.text(rawMessage), findsNothing);
      await close(tester);
    });

    testWidgets('a split pair: both streams stacked in one player by hstack, stitched by the Metal renderer', (
      tester,
    ) async {
      final pair = _pair.replaceFirst('"secondUrl":null', '"secondUrl":"/videos/VID_20240908_193126_10_004.insv"');
      const first = '/videos/VID_20240908_193126_00_004.insv';
      await pumpLauncher(
        tester,
        SphericalPlayerArgs(url: first, title: 'x3.insv', rawProjection: pair),
        glRenderer: paravirtual,
      );
      expect(page(tester).rawStep?.mode, RawMode.stacked);
      expect(players.made, hasLength(1), reason: 'one player: no pairing on macOS');
      expect(mpv, contains('lavfi-complex=[vid1] [vid2] hstack [vo]'));
      expect(mpv, contains('change-list external-files append /videos/VID_20240908_193126_10_004.insv'));
      final setup = channel.setups.last;
      expect(setup.kind, ProjectionKind.fisheyePair);
      expect(setup.partnerStream, isFalse);
      // Each lens in its half of the stacked frame (which half follows the file's lens order)
      expect([setup.uniforms['uRegion0']![0], setup.uniforms['uRegion1']![0]]..sort(), [0.0, 0.5]);
      expect(setup.uniforms['uRegion0']!.sublist(2), [0.5, 1.0]);
      expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.w4096));
      expect(find.text(rawMessage), findsNothing);
      await close(tester);
    });
  });

  // A system where renderer C does not exist at all (none of the computers since media_kit_360 patch 20): the video
  // plays flat at once, and the plugin is never asked for a projection
  group('without renderer C', () {
    const computerMessage = 'This computer cannot show the 360° view of this video: it plays flat.';
    // A 3D video shown flat shows one eye (flat_eye_view.dart, parity lot L02), and says so
    const oneEyeMessage = 'This computer cannot show the 360° view of this 3D video: it plays flat, one eye only.';

    testWidgets('a 360° video plays flat at once, with the computer\'s words', (tester) async {
      await pumpLauncher(
        tester,
        const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'),
        pluginSupported: false,
      );
      expect(page(tester).rendering, const SphereRendering.flat(FlatReason.unsupported));
      expect(find.text(computerMessage), findsOneWidget);
      final engine = players.made.single;
      expect(engine.calls, contains('open /videos/sphere.mp4 at 0'));
      expect(engine.calls.last, 'play');
      expect(channel.setups, isEmpty, reason: 'no projection asked of the plugin');
      expect(mpv, isNot(contains('keepaspect=no')), reason: 'the flat frame keeps its shape');
      await close(tester);
      expect(session.closings, [(StereoLayout.mono, SphereCoverage.full)]);
    });

    testWidgets('a VR180 3D video plays flat, one eye, with the message', (tester) async {
      await pumpLauncher(
        tester,
        const SphericalPlayerArgs(
          url: '/videos/vr180.mp4',
          title: 'vr180.mp4',
          layout: StereoLayout.leftRight,
          coverage: SphereCoverage.half,
        ),
        pluginSupported: false,
      );
      expect(page(tester).rendering, const SphereRendering.flat(FlatReason.unsupported));
      expect(find.text(oneEyeMessage), findsOneWidget);
      expect(players.made.single.calls, contains('open /videos/vr180.mp4 at 0'));
      expect(channel.setups, isEmpty);
      await close(tester);
    });
  });

  // Linux: renderer C exists (PluginRenderer.supported), so the message of a system without the 360° view of videos
  // never shows; a plugin that refuses (the software path of media_kit_360's Linux output) gives the words of a
  // computer that cannot draw it
  group('with renderer C (Linux)', () {
    const flatMessage =
        'On this computer, raw 360° camera videos play as the camera recorded them for now. 360° videos and photos '
        'show in 360°.';
    const computerMessage = 'This computer cannot show the 360° view of this video: it plays flat.';
    const stitchMessage = 'The 360° stitching failed on this device. The video shows as the camera recorded it.';

    testWidgets('a 360° video is drawn by the plugin, without the message', (tester) async {
      await pumpLauncher(tester, const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'));
      expect(page(tester).rendering!.isFlat, isFalse);
      expect(channel.setups, isNotEmpty, reason: 'the projection is asked of the plugin');
      expect(find.text(flatMessage), findsNothing);
      await close(tester);
    });

    testWidgets('software rendering: the plugin refuses, the computer\'s words, not the system\'s', (tester) async {
      await pumpLauncher(
        tester,
        const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'),
        refuse: 'software rendering',
      );
      expect(page(tester).rendering, const SphereRendering.flat(FlatReason.refused));
      expect(find.text(computerMessage), findsOneWidget);
      expect(find.text(flatMessage), findsNothing);
      await close(tester);
    });

    testWidgets('a raw file the plugin refuses keeps the phones\' words, not the system\'s', (tester) async {
      final pair = _pair.replaceFirst('"secondUrl":null', '"secondUrl":"/videos/VID_20240908_193126_10_004.insv"');
      await pumpLauncher(
        tester,
        SphericalPlayerArgs(url: '/videos/VID_20240908_193126_00_004.insv', title: 'x3.insv', rawProjection: pair),
        refuse: 'software rendering',
      );
      expect(page(tester).rendering, const SphereRendering.flat(FlatReason.refused));
      expect(find.text(stitchMessage), findsOneWidget);
      expect(find.text(flatMessage), findsNothing);
      await close(tester);
    });
  });

  // The X3 pair with its second file next to it
  final pair = _pair.replaceFirst('"secondUrl":null', '"secondUrl":"/videos/VID_20240908_193126_10_004.insv"');
  const first = '/videos/VID_20240908_193126_00_004.insv';

  /// The mpv options of a raw file before its open, in the order the page sets them
  List<String> rawOptions({required String hwdec, String vid = 'auto', String? external, String graph = ''}) => [
    'lavfi-complex=',
    'external-files=',
    'hwdec=$hwdec',
    'vid=$vid',
    if (external != null) 'change-list external-files append $external',
    if (graph.isNotEmpty) 'lavfi-complex=$graph',
  ];

  /// mpv's counters over the 5 s the switch measures, [dropped] frames lost
  Future<void> measureStack(WidgetTester tester, FakePlaybackEngine engine, {required int dropped}) async {
    mpvValues['frame-drop-count'] = '0';
    mpvValues['container-fps'] = '29.97';
    await tester.pump(const Duration(milliseconds: 1100));
    mpvValues['frame-drop-count'] = '$dropped';
    clock = clock.add(const Duration(seconds: 5));
    engine.position.value += const Duration(seconds: 5);
    await tester.pump(const Duration(seconds: 5));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('an X3 pair on an integrated GPU: both files stacked, decoded in software, the regions in the frame', (
    tester,
  ) async {
    await pumpLauncher(tester, SphericalPlayerArgs(url: first, title: 'x3.insv', rawProjection: pair));
    final engine = players.made.single;
    expect(engine.calls, contains('open $first at 0'));
    expect(mpv.take(7), [
      ...rawOptions(
        hwdec: 'no',
        external: '/videos/VID_20240908_193126_10_004.insv',
        graph: '[vid1] [vid2] hstack [vo]',
      ),
      'keepaspect=no',
    ]);
    expect(page(tester).rawStep?.mode, RawMode.stacked);
    final setup = channel.setups.last;
    expect(setup.kind, ProjectionKind.fisheyePair);
    expect(setup.tracks, 1, reason: 'one stacked frame');
    expect(setup.streamsEnabled, [1, 1]);
    expect(find.byKey(const Key('spherical_notice')), findsNothing);
    expect(find.byKey(const Key('spherical_layout')), findsNothing, reason: 'no 3D cycle for a raw file');
    // Smooth: the stack stays, and the renderer probe takes over
    await measureStack(tester, engine, dropped: 0);
    expect(page(tester).rawStep?.hwdec, 'no');
    expect(engine.calls.where((call) => call.startsWith('open')), hasLength(1));
    await close(tester);
    expect(mpv.sublist(mpv.length - 4), ['lavfi-complex=', 'external-files=', 'hwdec=auto-safe', 'vid=auto']);
    expect(session.closings, [(StereoLayout.mono, SphereCoverage.full)]);
  });

  testWidgets('a dedicated GPU stacks through its copy back', (tester) async {
    await pumpLauncher(
      tester,
      SphericalPlayerArgs(url: first, title: 'x3.insv', rawProjection: pair),
      integrated: false,
    );
    expect(mpv, contains('hwdec=${TwoStreamPaths.copyBack}'));
    await close(tester);
  });

  testWidgets('a stack measured too slow: the other decoding path from where it was, then one lens with the message', (
    tester,
  ) async {
    await pumpLauncher(tester, SphericalPlayerArgs(url: first, title: 'x3.insv', rawProjection: pair));
    final engine = players.made.single;
    await measureStack(tester, engine, dropped: 60);
    expect(page(tester).rawStep?.hwdec, TwoStreamPaths.copyBack);
    expect(engine.calls, contains('open $first at 5000'), reason: 'from where the video was');
    expect(mpv, contains('hwdec=${TwoStreamPaths.copyBack}'));
    expect(find.byKey(const Key('spherical_notice')), findsNothing);

    mpv.clear();
    await measureStack(tester, engine, dropped: 60);
    final step = page(tester).rawStep!;
    expect((step.mode, '${step.streams}', step.notice), (RawMode.oneLens, '[0]', RawNotice.oneLensDecoder));
    expect(engine.calls, contains('open $first at 10000'));
    expect(mpv.take(4), rawOptions(hwdec: 'auto-safe', vid: '1'));
    expect(channel.setups.last.streamsEnabled, [1, 0]);
    expect(find.textContaining('hvc1 2880x2880'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the stack fails and the other file cannot be read: the file opened plays its lens alone', (
    tester,
  ) async {
    await pumpLauncher(tester, SphericalPlayerArgs(url: first, title: 'x3.insv', rawProjection: pair));
    final engine = players.made.single;
    externalReadable = false;
    engine.emit(PlayerEventKind.failed, 'libmpv: loading failed');
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final step = page(tester).rawStep!;
    expect((step.mode, '${step.streams}', step.notice), (RawMode.oneLens, '[0]', RawNotice.oneLensFile));
    expect(
      find.text('The file of the other lens cannot be read. One lens shows: half of the sphere stays black.'),
      findsOneWidget,
    );
    await close(tester);
  });

  testWidgets('a stack that shows no frame in time (a libmpv without hstack): one lens', (tester) async {
    await pumpLauncher(tester, SphericalPlayerArgs(url: first, title: 'x3.insv', rawProjection: pair), silent: true);
    await tester.pump(const Duration(seconds: 4));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(page(tester).rawStep?.mode, RawMode.oneLens);
    await close(tester);
  });

  testWidgets('two streams above what stacks smoothly (an X4): one lens from the start, the phones\' message', (
    tester,
  ) async {
    final x4 = pair
        .replaceFirst('"layout":"twoFiles"', '"layout":"twoTracks"')
        .replaceAll('"width":2880,"height":2880', '"width":3840,"height":3840')
        .replaceFirst('{"file":1,"videoTrack":0', '{"file":0,"videoTrack":1');
    await pumpLauncher(tester, SphericalPlayerArgs(url: '/videos/x4.insv', title: 'x4.insv', rawProjection: x4));
    expect(page(tester).rawStep?.mode, RawMode.oneLens);
    // Lens 1 faces the front and lives in the first track
    expect(mpv.take(4), rawOptions(hwdec: 'auto-safe', vid: '1'));
    expect(players.made.single.calls, contains('open /videos/x4.insv at 0'));
    expect(find.textContaining('hvc1 3840x3840'), findsOneWidget);
    await close(tester);
    expect(mpv.last, 'vid=auto');
  });

  group('two players, one stream each (an Osmo 360 file on Windows)', () {
    // Two 3840 x 3840 HEVC tracks, above what stacks smoothly
    final osmo = pair
        .replaceFirst('"layout":"twoFiles"', '"layout":"twoTracks"')
        .replaceAll('"width":2880,"height":2880', '"width":3840,"height":3840')
        .replaceFirst('{"file":1,"videoTrack":0', '{"file":0,"videoTrack":1')
        .replaceFirst('"secondUrl":"/videos/VID_20240908_193126_10_004.insv"', '"secondUrl":null');
    const file = '/videos/osmo.osv';
    const args = SphericalPlayerArgs(url: file, title: 'osmo.osv');

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    // What the plugin counted of two players over the measure
    ProjectionStats pairedSecond() => const ProjectionStats(
      enabled: true,
      frames: 125,
      redraws: 0,
      failed: 0,
      frameMs: [],
      redrawMs: [],
      lockedMs: [],
      frameWidth: 3840,
      frameHeight: 3840,
      pairedFrames: 124,
      aloneFrames: 1,
      partnerFrames: 125,
      partnerOffsetMs: 3.5,
      partnerSpeed: 1.0035,
    );

    testWidgets('stream 0 with the sound here, stream 1 in a second player, both drawn by renderer C', (tester) async {
      await pumpLauncher(tester, SphericalPlayerArgs(url: file, title: args.title, rawProjection: osmo), pairing: true);
      await settle(tester);
      final step = page(tester).rawStep!;
      expect((step.mode, step.url, step.externalUrl, step.hwdec), (RawMode.paired, file, file, TwoStreamPaths.paired));
      expect(players.made, hasLength(2));
      final [first, second] = players.made;
      expect(first.calls, contains('open $file at 0'));
      expect(second.calls, contains('open $file at 0'));
      // This player: stream 0, decoded without a copy where the GPU can; the second one: stream 1, no sound
      expect(mpv.take(4), rawOptions(hwdec: 'auto-safe', vid: '1'));
      expect(mpv, containsAllInOrder(['hwdec=auto-safe', 'vid=2', 'aid=no', 'sid=no', 'speed=1']));
      final firstSetup = channel.setups.firstWhere((setup) => setup.partnerStream);
      expect((firstSetup.tracks, firstSetup.maxFrameWidth), (1, 1440), reason: 'each stream half of the 2880 tier');
      expect(channel.setups.where((setup) => setup.secondary), isNotEmpty);
      expect(channel.partners, hasLength(1));
      expect(find.byKey(const Key('spherical_notice')), findsNothing);
      // The headset would get this player's lens only: the page is not offered to it while the pair draws
      final headset = container.read(headsetViewServiceProvider).target!;
      expect(headset.notAvailable?.call(), 'a raw file drawn by two players');

      // The second player plays with this one and goes where it goes
      expect(second.calls, contains('play'));
      await page(tester).controller.seekTo(4000);
      await settle(tester);
      expect(second.calls, contains('seek 4000'));

      // Measured smooth: two players stay, both players' drops counted
      channel.counts = pairedSecond;
      await measureStack(tester, first, dropped: 0);
      expect(page(tester).rawStep?.mode, RawMode.paired);

      await close(tester);
      expect(second.calls, contains('stop'));
      expect(mpv, containsAllInOrder(['vid=auto', 'aid=auto', 'sid=auto', 'speed=1']));
      expect(channel.partners.last.$2, isNull, reason: 'the pair ended before the player went back');
    });

    testWidgets('a pair the plugin refuses: one lens, the second player given back', (tester) async {
      await pumpLauncher(
        tester,
        SphericalPlayerArgs(url: file, title: args.title, rawProjection: osmo),
        pairing: true,
        refusePartner: 'the two players do not share their textures',
      );
      await settle(tester);
      final step = page(tester).rawStep!;
      expect((step.mode, step.notice), (RawMode.oneLens, RawNotice.oneLensDecoder));
      expect(players.made[1].calls, contains('stop'));
      expect(find.textContaining('hvc1 3840x3840'), findsOneWidget);
      await close(tester);
    });

    testWidgets('the second stream fails while it plays: one lens, the second player given back', (tester) async {
      await pumpLauncher(tester, SphericalPlayerArgs(url: file, title: args.title, rawProjection: osmo), pairing: true);
      await settle(tester);
      expect(page(tester).rawStep?.mode, RawMode.paired);
      final headset = container.read(headsetViewServiceProvider).target!;
      expect(headset.notAvailable?.call(), isNotNull);
      players.made[1].emit(PlayerEventKind.failed, 'libmpv: decoding failed');
      await settle(tester);
      expect(page(tester).rawStep?.mode, RawMode.oneLens);
      expect(players.made[1].calls, contains('stop'));
      expect(headset.notAvailable?.call(), isNull, reason: 'one player draws what the window shows');
      await close(tester);
    });

    testWidgets('the pool gives the second player to another page: it leaves as it came, and one lens plays here', (
      tester,
    ) async {
      await pumpLauncher(tester, SphericalPlayerArgs(url: file, title: args.title, rawProjection: osmo), pairing: true);
      await settle(tester);
      expect(page(tester).rawStep?.mode, RawMode.paired);
      final second = players.made[1];
      // This page's player was used last, so the pool takes the second one for the other page
      await page(tester).controller.seekTo(2000);
      await settle(tester);
      mpv.clear();
      final other = players.pool.lease(PlayerKind.playback, label: 'viewer');
      PlaybackEngine? taken;
      unawaited(other.acquire().then((engine) => taken = engine));
      await settle(tester);
      expect(taken, same(second));
      // Every stream, the sound and the speed back, which the pool does not reset, before the other page has it
      expect(mpv, containsAllInOrder(['vid=auto', 'aid=auto', 'sid=auto', 'speed=1']));
      expect(channel.partners.last.$2, isNull, reason: 'the pair ended');
      final step = page(tester).rawStep!;
      expect((step.mode, step.notice), (RawMode.oneLens, RawNotice.oneLensDecoder));
      unawaited(other.release());
      await settle(tester);
      await close(tester);
    });

    testWidgets('paused on screen when a panorama starts: the pool leaves both players here, the pair goes on (issue '
        '#13)', (tester) async {
      await pumpLauncher(tester, SphericalPlayerArgs(url: file, title: args.title, rawProjection: osmo), pairing: true);
      await settle(tester);
      expect(page(tester).rawStep?.mode, RawMode.paired);
      final [first, second] = players.made;
      await page(tester).controller.pause();
      await settle(tester);
      expect(first.playing.value || second.playing.value, isFalse);

      // A batch of panoramas runs behind the 360° page: the app lets go of the players that do not play
      int? released;
      unawaited(players.pool.releaseForGraphicsJob().then((count) => released = count));
      await settle(tester);
      await settle(tester);

      expect(channel.partners.last.$2, isNotNull, reason: 'the pair still drawn');
      expect(second.calls, isNot(contains('stop')));
      expect(first.disposed || second.disposed, isFalse);
      expect(page(tester).rawStep?.mode, RawMode.paired);
      // Taking this page's player, the pool waited for its owner, which gives the second player back to the pool: a
      // turn behind the release itself, which then never ended and held every page's player
      expect(released, 0);
      expect(find.byKey(const Key('spherical_notice')), findsNothing);
      await page(tester).controller.play();
      await settle(tester);
      expect(second.playing.value, isTrue, reason: 'it plays again with this one');
      await close(tester);
    });

    testWidgets('the pool hands the player of this page to another page while it pairs: the second player goes back '
        'without waiting for the turn of the pool, and the pool goes on (lot 13b)', (tester) async {
      await pumpLauncher(tester, SphericalPlayerArgs(url: file, title: args.title, rawProjection: osmo), pairing: true);
      await settle(tester);
      expect(page(tester).rawStep?.mode, RawMode.paired);
      final [first, second] = players.made;
      // Paused here, the second player still busy (a frame of its own on its way): the player of this page is the one
      // that does not play, which the pool hands over first
      await page(tester).controller.pause();
      await settle(tester);
      second.playing.value = true;

      // The other page gets it (PlayerPool._takeFrom), the owner told inside the turn, and the owner's unprepare ends
      // the pair
      final other = players.pool.lease(PlayerKind.playback, label: 'viewer');
      PlaybackEngine? taken;
      unawaited(other.acquire().then((engine) => taken = engine));
      await settle(tester);
      await settle(tester);

      expect(taken, same(first), reason: 'the hand over ended: it did not wait for the turn of the second player');
      expect(channel.partners.last.$2, isNull, reason: 'the pair ended');
      expect(second.calls, contains('stop'));
      expect(mpv, containsAllInOrder(['vid=auto', 'aid=auto', 'sid=auto', 'speed=1']));
      // The turn queued behind the hand over parked the second player, and the turns after it go on
      expect(players.pool.idleCount(PlayerKind.playback), 1);
      final third = players.pool.lease(PlayerKind.playback, label: 'network video');
      PlaybackEngine? next;
      unawaited(third.acquire().then((engine) => next = engine));
      await settle(tester);
      expect(next, isNotNull);
      expect(first.disposed, isFalse);

      unawaited(other.release());
      unawaited(third.release());
      await settle(tester);
      await close(tester);
    });

    testWidgets('the player of this page loses its picture while it pairs: the pool replaces it without waiting for '
        'the turn of the second player, and the pair plays again (lot 13b)', (tester) async {
      await pumpLauncher(tester, SphericalPlayerArgs(url: file, title: args.title, rawProjection: osmo), pairing: true);
      await settle(tester);
      expect(page(tester).rawStep?.mode, RawMode.paired);
      final [first, second] = players.made;
      await page(tester).controller.seekTo(3000);
      await settle(tester);

      // A driver update or a reset of the graphics card: PlayerPool._discard runs the owner's suspend inside its turn
      first.textureLost.value = true;
      await settle(tester);
      await settle(tester);

      expect(first.disposed, isTrue, reason: 'the turn of the discard ended');
      expect(second.calls, contains('stop'), reason: 'the second player went back to the pool first');
      // The page takes a player again, the second one parked meanwhile, and pairs again with a new second player
      expect(players.made, hasLength(3));
      expect(second.calls.where((call) => call.startsWith('open $file at 3000')), isNotEmpty);
      expect(players.made.last.calls.where((call) => call.startsWith('open $file')), isNotEmpty);
      expect(page(tester).rawStep?.mode, RawMode.paired);
      expect(channel.partners.last.$2, isNotNull, reason: 'the pair drawn again');
      channel.counts = pairedSecond;
      await measureStack(tester, second, dropped: 0);
      expect(page(tester).rawStep?.mode, RawMode.paired);
      await close(tester);
    });

    testWidgets('two players measured too slow: one lens, the stack being above what keeps up', (tester) async {
      await pumpLauncher(tester, SphericalPlayerArgs(url: file, title: args.title, rawProjection: osmo), pairing: true);
      await settle(tester);
      final first = players.made.first;
      channel.counts = pairedSecond;
      await measureStack(tester, first, dropped: 70);
      final step = page(tester).rawStep!;
      expect((step.mode, step.notice), (RawMode.oneLens, RawNotice.oneLensDecoder));
      expect(first.calls, contains('open $file at 5000'), reason: 'from where the video was');
      await close(tester);
    });

    testWidgets('a second player that drew no frame: one lens, rather than half of the sphere black unsaid', (
      tester,
    ) async {
      await pumpLauncher(tester, SphericalPlayerArgs(url: file, title: args.title, rawProjection: osmo), pairing: true);
      await settle(tester);
      await measureStack(tester, players.made.first, dropped: 0);
      final step = page(tester).rawStep!;
      expect((step.mode, step.notice), (RawMode.oneLens, RawNotice.oneLensDecoder));
      expect(players.made[1].calls, contains('stop'));
      await close(tester);
    });

    testWidgets('without pairing (Linux, macOS): the stack rules as before', (tester) async {
      await pumpLauncher(tester, SphericalPlayerArgs(url: file, title: args.title, rawProjection: osmo));
      expect(page(tester).rawStep?.mode, RawMode.oneLens);
      expect(players.made, hasLength(1));
      await close(tester);
    });
  });

  /// The probe's 5 s of playback after the second in which the first frame was drawn, and its verdict
  Future<void> probe(WidgetTester tester) async {
    for (var i = 0; i < 7; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// What the probe kept, as the store holds it (its file is written in the background)
  Future<SphereRendererSettings> settings(WidgetTester tester) async =>
      (await tester.runAsync(SphereRendererStore.load))!;

  testWidgets('the decoding of the original falls short: the transcoded stream from where it was, nothing kept', (
    tester,
  ) async {
    mpvValues['current-tracks/video/codec'] = 'h264';
    await pumpLauncher(
      tester,
      const SphericalPlayerArgs(url: '/videos/original.mp4', title: 'x.mp4', fallbackUrl: '/videos/transcoded.mp4'),
      hwdec: 'no',
    );
    final engine = players.made.single;
    // 20 frames a second of 30, each drawn in 5 ms: the plugin waits for the processor's frames
    channel.counts = () => _second(frames: 20, drawMs: 5);
    engine.position.value = const Duration(seconds: 4);
    await probe(tester);
    expect(engine.calls.where((call) => call.startsWith('open /videos/transcoded.mp4 at ')), hasLength(1));
    expect(engine.calls.last, isNot('open /videos/transcoded.mp4 at 0'), reason: 'from where the video was');
    expect(
      find.text('Playing the transcoded stream: the original (H.264 1920 x 1080) exceeds what this device decodes'),
      findsOneWidget,
    );
    expect(
      (await settings(tester)).measured,
      isEmpty,
      reason: 'nothing of the renderer is kept for a decoder\'s limit',
    );
    expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.w2880));
    channel.counts = null;
    await close(tester);
  });

  testWidgets('a renderer that falls short without a transcoded stream goes down, kept for that kind of video only', (
    tester,
  ) async {
    mpvValues['current-tracks/video/codec'] = 'hevc';
    await pumpLauncher(
      tester,
      const SphericalPlayerArgs(url: '/videos/8k.mp4', title: '8k.mp4'),
      glRenderer: _nvidia,
      hwdec: 'd3d11va',
    );
    expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.full));
    // 22 of 30 with draws of 40 ms: the drawing is the limit
    channel.counts = () => _second(frames: 22, drawMs: 40);
    await probe(tester);
    expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.w4096));
    final kept = (await settings(tester)).measured.single;
    expect(
      (kept.videoClass, kept.tier, kept.glRenderer),
      ('hevc 1920x1080 30 fps hardware', PluginTier.w4096, _nvidia),
    );
    channel.counts = null;
    await close(tester);
  });

  // Desktop parity lot F1, item 1 (queue of 1 Dec 2026): a busy moment of the processor measured by the probe held for
  // that kind of video on that computer for good; it holds for the run of the app that measured it only
  testWidgets(
    'a step down kept by the probe holds for this run of the app; the next run measures from the start tier',
    (tester) async {
      final run = sphereRendererRun;
      addTearDown(() => sphereRendererRun = run);
      sphereRendererRun = 'the run that measured';
      mpvValues['current-tracks/video/codec'] = 'hevc';
      await pumpLauncher(
        tester,
        const SphericalPlayerArgs(url: '/videos/8k.mp4', title: '8k.mp4'),
        glRenderer: _nvidia,
        hwdec: 'd3d11va',
      );
      expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.full));
      // The faked slow probe: 22 of 30 with draws of 40 ms while something else held the processor
      channel.counts = () => _second(frames: 22, drawMs: 40);
      await probe(tester);
      expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.w4096));
      expect((await settings(tester)).measured.single.run, 'the run that measured');
      channel.counts = null;
      await close(tester);

      // The same run: the same kind of video starts at the tier kept
      await tester.tap(find.text('open'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.w4096));
      await close(tester);

      // A later run of the app: measured again from the GPU's start tier
      sphereRendererRun = 'a later run';
      await tester.tap(find.text('open'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.full));
      await close(tester);
    },
  );

  testWidgets('what the probe kept for a kind of video applies once its first frame shows; another kind starts at the '
      'GPU\'s tier', (tester) async {
    // Kept in memory only: the file would be written in the background by real I/O that the widget test's pumps
    // do not finish, so it is still open when the test ends and Windows refuses to delete the test's folder
    SphereRendererStore.folder = () => Future.error(const FileSystemException('no folder in this test'));
    // In the test's own zone, as the page reads it
    unawaited(
      SphereRendererStore.remember(
        RememberedRendering(
          appVersion: 'test',
          glRenderer: _nvidia,
          tier: PluginTier.w4096,
          videoClass: 'hevc 1920x1080 30 fps hardware',
          // Measured in this run of the app: a step down of an earlier run is measured again
          run: sphereRendererRun,
        ),
      ),
    );
    await tester.pump();
    mpvValues['current-tracks/video/codec'] = 'hevc';
    await pumpLauncher(
      tester,
      const SphericalPlayerArgs(url: '/videos/8k.mp4', title: '8k.mp4'),
      glRenderer: _nvidia,
      hwdec: 'd3d11va',
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.w4096));
    expect(channel.setups.map((setup) => setup.maxFrameWidth), [
      2880,
      8192,
      4096,
    ], reason: 'the GPU\'s start tier until the kind is known, then the tier kept for it');
    await close(tester);

    // The same GPU, another kind of video: the start tier
    mpvValues['current-tracks/video/codec'] = 'h264';
    await tester.tap(find.text('open'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.full));
    await close(tester);
  });

  testWidgets(
    'nothing keeps up at the lowest tier: flat with the message for this video, measured again for the next',
    (tester) async {
      await pumpLauncher(
        tester,
        const SphericalPlayerArgs(url: '/videos/8k.mp4', title: '8k.mp4'),
        hwdec: 'd3d11va',
      );
      // 10 frames a second of 30, each drawn in 40 ms
      channel.counts = () => _second(frames: 10, drawMs: 40);
      await probe(tester);
      expect(page(tester).rendering, const SphereRendering.flat(FlatReason.tooSlow));
      expect(find.textContaining('The graphics card cannot keep up with the 360° view of this video'), findsOneWidget);
      final kept = (await settings(tester)).measured.single;
      expect((kept.tier, kept.videoClass), (null, '? 1920x1080 30 fps hardware'));
      await close(tester);

      // The next video of that kind opens in 360° at the lowest tier, and is measured again
      channel.counts = null;
      await tester.tap(find.text('open'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.w2880));
      expect(find.textContaining('The graphics card cannot keep up'), findsNothing);
      await close(tester);
    },
  );

  // Queue of 1 Dec 2026 (desktop parity plan, lot S1): the words of a slow graphics card named Windows' settings on
  // every computer; Linux and macOS get them without, Windows keeps them
  group('the words of a slow graphics card', () {
    const flat = 'The graphics card cannot keep up with the 360° view of this video, so it plays flat.';
    const slow = 'This graphics card cannot show the 360° view of this video smoothly.';
    const windowsSettings = 'Windows chooses the card for each app in Settings, System, Display, Graphics.';

    for (final windows in [false, true]) {
      testWidgets('flat ${windows ? 'on Windows, with its settings' : 'on Linux and macOS, without Windows'}', (
        tester,
      ) async {
        await pumpLauncher(
          tester,
          const SphericalPlayerArgs(url: '/videos/8k.mp4', title: '8k.mp4'),
          hwdec: 'd3d11va',
          gpuSettingsWindows: windows,
        );
        channel.counts = () => _second(frames: 10, drawMs: 40);
        await probe(tester);
        expect(page(tester).rendering, const SphereRendering.flat(FlatReason.tooSlow));
        expect(find.text(windows ? '$flat A dedicated graphics card helps: $windowsSettings' : flat), findsOneWidget);
        expect(find.textContaining('Windows'), windows ? findsOneWidget : findsNothing);
        channel.counts = null;
        await close(tester);
      });

      testWidgets('slow at the lowest tier ${windows ? 'on Windows, with its settings' : 'on Linux and macOS'}', (
        tester,
      ) async {
        await pumpLauncher(
          tester,
          const SphericalPlayerArgs(url: '/videos/8k.mp4', title: '8k.mp4'),
          hwdec: 'd3d11va',
          gpuSettingsWindows: windows,
        );
        // 24 frames a second of 30 at the lowest tier: kept, not smooth
        channel.counts = () => _second(frames: 24, drawMs: 40);
        await probe(tester);
        expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.w2880));
        expect(find.text(windows ? '$slow A dedicated graphics card helps: $windowsSettings' : slow), findsOneWidget);
        expect(find.textContaining('Windows'), windows ? findsOneWidget : findsNothing);
        channel.counts = null;
        await close(tester);
      });
    }
  });

  // Tester of issue 26 (Linux, 1 Dec 2026): once the view went flat, nothing brought the sphere back until the video
  // was opened again, and the 360 / 180 button that stayed only changed the coverage of a sphere no longer drawn
  testWidgets('after a fall to the flat view, its button shows the 360° view again, measured again', (tester) async {
    await pumpLauncher(
      tester,
      const SphericalPlayerArgs(url: '/videos/8k.mp4', title: '8k.mp4'),
      hwdec: 'd3d11va',
    );
    channel.counts = () => _second(frames: 10, drawMs: 40);
    await probe(tester);
    expect(page(tester).rendering, const SphereRendering.flat(FlatReason.tooSlow));
    expect(find.byKey(const Key('spherical_coverage')), findsNothing, reason: 'no coverage for a flat frame');
    expect(find.byTooltip('Show the 360° view again'), findsOneWidget);

    channel.counts = null;
    final setups = channel.setups.length;
    // The controls hid while the video played: the mouse brings them back
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(800, 450));
    await mouse.moveTo(const Offset(810, 455));
    await tester.pump();
    await mouse.removePointer();
    await tester.pump();
    await tester.tap(find.byKey(const Key('spherical_retry_360')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(page(tester).rendering?.isFlat, isFalse);
    expect(channel.setups.length, setups + 1, reason: 'renderer C attached again');
    expect(find.textContaining('The graphics card cannot keep up'), findsNothing);
    expect(find.byKey(const Key('spherical_coverage')), findsOneWidget);
    expect(find.byKey(const Key('spherical_retry_360')), findsNothing);
    await close(tester);
  });

  // Tester of issue 26 (release-57/video-viewer.md item 3): Enhance opened in the 360° view, then the view fell to the
  // flat frame. The log says why the view went flat, when, and what the Enhance group was doing then.
  testWidgets('a fall to the flat view says why and when, and what the Enhance group was doing', (tester) async {
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    addTearDown(() => Logger.root.level = level);
    final lines = <String>[];
    final subscription = Logger.root.onRecord
        .where((record) => record.loggerName == 'SphericalPlayer' && record.message.contains('flat frame ('))
        .listen((record) => lines.add('${record.level.name} ${record.message}'));
    addTearDown(subscription.cancel);
    await pumpLauncher(
      tester,
      const SphericalPlayerArgs(url: '/videos/8k.mp4', title: '8k.mp4'),
      hwdec: 'd3d11va',
    );
    channel.counts = () => _second(frames: 10, drawMs: 40);
    await probe(tester);
    expect(page(tester).rendering, const SphereRendering.flat(FlatReason.tooSlow));
    expect(lines, [
      matches(
        RegExp(
          r'^FINE The 360° view shows the flat frame \(tooSlow\) \d+ ms after the open, its first frame shown; '
          r'the Enhance group (not opened|closed \d+ ms ago)$',
        ),
      ),
    ]);
    await close(tester);
  });

  testWidgets('a video this system plays flat by design offers no way back to a sphere it never drew', (tester) async {
    await pumpLauncher(
      tester,
      const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'),
      pluginSupported: false,
    );
    expect(page(tester).rendering?.isFlat, isTrue);
    expect(find.byKey(const Key('spherical_retry_360')), findsNothing);
    await close(tester);
  });

  // A refusal at the open is the computer's (an OpenGL ES 2.0 context, a software renderer of Linux): the sphere was
  // never drawn, and a click would only be refused again
  testWidgets('a sphere renderer C refused at the open offers no way back to a sphere it never drew', (tester) async {
    await pumpLauncher(
      tester,
      const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'),
      refuse: 'OpenGL ES 2.0 context: renderer C needs ES 3.0',
    );
    expect(page(tester).rendering, const SphereRendering.flat(FlatReason.refused));
    expect(find.byKey(const Key('spherical_retry_360')), findsNothing);
    await close(tester);
  });

  testWidgets('renderer C attached but draws nothing while the video plays: flat with the message', (tester) async {
    await pumpLauncher(tester, const SphericalPlayerArgs(url: '/videos/sphere.mp4', title: 'sphere.mp4'));
    channel.counts = () => _second(frames: 0, failed: 30, error: 'shader: ERROR: 0:12: syntax error');
    await probe(tester);
    expect(page(tester).rendering, const SphereRendering.flat(FlatReason.refused));
    expect(find.text('This computer cannot show the 360° view of this video: it plays flat.'), findsOneWidget);
    expect(channel.calls.where((call) => call.startsWith('disable')), hasLength(1));
    channel.counts = null;
    await close(tester);
  });

  testWidgets('an intermediate texture the driver refuses: a tier down, kept for that kind of video', (tester) async {
    await pumpLauncher(
      tester,
      const SphericalPlayerArgs(url: '/videos/8k.mp4', title: '8k.mp4'),
      glRenderer: _nvidia,
      hwdec: 'd3d11va',
    );
    // The driver refuses the 118 MB texture of the full tier, and takes the one of the 4096 tier
    channel.counts = () => channel.setups.last.maxFrameWidth > 4096
        ? _second(frames: 0, failed: 30, error: 'intermediate FBO incomplete (36054)')
        : _second();
    await probe(tester);
    expect(page(tester).rendering, const SphereRendering.plugin(PluginTier.w4096));
    expect(channel.setups.last.maxFrameWidth, 4096);
    expect((await settings(tester)).measured.single.tier, PluginTier.w4096);
    channel.counts = null;
    await close(tester);
  });

  testWidgets('the next step of the chain fails while it loads: the chain goes on to the end, with the error', (
    tester,
  ) async {
    var resolves = 0;
    await pumpLauncher(
      tester,
      SphericalPlayerArgs(url: first, title: 'x3.insv', rawProjection: pair),
      resolve: (source) async {
        resolves++;
        // The file opened resolves at the first open; afterwards the resolver refuses it (the bridge went down)
        if (source.path == first && resolves > 2) {
          throw UnsupportedError('Only the files of this computer, the shares and the server are played here');
        }
        return source.path;
      },
    );
    final engine = players.made.single;
    expect(page(tester).rawStep?.mode, RawMode.stacked);
    // mpv cannot build the stack: one lens of the file opened, whose load fails, then the frame unstitched, which
    // fails the same way, then the error
    engine.emit(PlayerEventKind.failed, 'libmpv: loading failed');
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(page(tester).rawStep?.mode, RawMode.unstitched);
    expect(find.text('Unable to play video'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the page closes while a raw file is prepared: nothing of it stays on the player the pool keeps', (
    tester,
  ) async {
    final second = Completer<void>();
    await pumpLauncher(
      tester,
      SphericalPlayerArgs(url: first, title: 'x3.insv', rawProjection: pair),
      resolve: (source) async {
        if (source.path != first) {
          // The other file of the pair: a share that takes its time to answer
          await second.future;
        }
        return source.path;
      },
    );
    expect(mpv, isEmpty, reason: 'still waiting for the other file');
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(find.byType(DesktopSphericalPlayerPage), findsNothing);
    second.complete();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(channel.calls.where((call) => call == 'enable'), isEmpty, reason: 'renderer C never turned on');
    expect(mpv.sublist(mpv.length - 4), ['lavfi-complex=', 'external-files=', 'hwdec=auto-safe', 'vid=auto']);
    expect(mpv, isNot(contains('keepaspect=no')));
    expect(players.pool.idleCount(PlayerKind.playback), 1);
  });
  group('a raw video stabilised with its camera\'s motion (issue 14, lot d2)', () {
    const url = '/videos/x3.insv';
    const args = SphericalPlayerArgs(url: url, title: 'x3.insv', rawProjection: _sideBySide);
    late DesktopStabilizationInbox inbox;

    setUp(() => inbox = DesktopStabilizationInbox());

    PluginStabilization table() => PluginStabilization(
      timesUs: Int64List.fromList([0, 33367, 66733]),
      corrections: Float64List.fromList([1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0]),
    );

    Future<void> showControls(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(800, 450));
      await mouse.moveTo(const Offset(805, 452));
      await tester.pump();
      await mouse.removePointer();
      await tester.pump();
    }

    double noticeOpacity(WidgetTester tester) => tester
        .widget<AnimatedOpacity>(
          find.ancestor(
            of: find.byKey(const Key('spherical_stabilization_notice')),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;

    testWidgets('a table built before the open goes with the attach, once; the button turns it off and on, the '
        'setting follows', (tester) async {
      final built = table();
      inbox.post(DesktopStabilizationMessage(url: url, enabled: true, hasTrack: true, table: built));
      await pumpLauncher(tester, args, stabilization: inbox);
      expect(page(tester).rendering, isNot(const SphereRendering.flat(FlatReason.refused)));
      expect(channel.setups.last.kind, ProjectionKind.fisheyePair);
      expect(channel.stabilizations, [(true, true, built)]);
      expect(page(tester).stabilization.active, isTrue);
      // The notice says it, then fades
      expect(find.byKey(const Key('spherical_stabilization_notice')), findsOneWidget);
      expect(noticeOpacity(tester), 1);
      await tester.pump(DesktopSphericalPlayerPageState.stabilizationNoticeTime + const Duration(milliseconds: 100));
      expect(noticeOpacity(tester), 0);

      await showControls(tester);
      // Tester of issue 26: "Disabled" read as a function that cannot be turned on. The tooltip says the state and
      // what a click does
      expect(find.byTooltip("Stabilized with the camera's gyroscope. Click to turn it off"), findsOneWidget);
      await tester.tap(find.byKey(const Key('spherical_stabilization')));
      await tester.pump();
      expect(find.byTooltip("Not stabilized. Click to stabilize with the camera's gyroscope"), findsOneWidget);
      expect(channel.stabilizations.last, (false, false, built), reason: 'the switch alone, the table stays');
      expect(session.stabilizations, [false], reason: 'the setting of the app follows, as on Android');
      await tester.tap(find.byKey(const Key('spherical_stabilization')));
      await tester.pump();
      expect(channel.stabilizations.last, (true, false, built));
      expect(session.stabilizations, [false, true]);
      expect(noticeOpacity(tester), 1, reason: 'turned on: the notice again');

      await close(tester);
      expect(channel.stabilizations.last, (false, true, null), reason: 'the table leaves with the player');
      expect(inbox.latestFor(url), isNull, reason: 'the player closed: its messages go');
    });

    testWidgets('the table comes while the video plays: the button shows while the track is read', (tester) async {
      inbox.post(const DesktopStabilizationMessage(url: url, enabled: true, hasTrack: true));
      await pumpLauncher(tester, args, stabilization: inbox);
      await showControls(tester);
      expect(find.byKey(const Key('spherical_stabilization')), findsOneWidget);
      expect(channel.stabilizations, isEmpty, reason: 'no table yet');

      final built = table();
      inbox.post(DesktopStabilizationMessage(url: url, enabled: true, hasTrack: true, table: built));
      await tester.pump();
      expect(channel.stabilizations, [(true, true, built)]);
      // Another video's message does not reach this player
      inbox.post(
        DesktopStabilizationMessage(url: '/videos/other.insv', enabled: false, hasTrack: true, table: table()),
      );
      await tester.pump();
      expect(channel.stabilizations, hasLength(1));
      await close(tester);
    });

    testWidgets('the setting off: the table waits in the player, off, until the button', (tester) async {
      final built = table();
      inbox.post(DesktopStabilizationMessage(url: url, enabled: false, hasTrack: true, table: built));
      await pumpLauncher(tester, args, stabilization: inbox);
      expect(channel.stabilizations, [(false, true, built)]);
      expect(find.byKey(const Key('spherical_stabilization_notice')), findsNothing);
      await showControls(tester);
      await tester.tap(find.byKey(const Key('spherical_stabilization')));
      await tester.pump();
      expect(channel.stabilizations.last, (true, false, built));
      await close(tester);
    });

    testWidgets('a file without a track after all: no button, and nothing said unless the user asked', (tester) async {
      inbox.post(const DesktopStabilizationMessage(url: url, enabled: true, hasTrack: true));
      await pumpLauncher(tester, args, stabilization: inbox);
      inbox.post(const DesktopStabilizationMessage(url: url, enabled: true, hasTrack: false));
      await tester.pump();
      await showControls(tester);
      expect(find.byKey(const Key('spherical_stabilization')), findsNothing);
      expect(find.byKey(const Key('spherical_stabilization_notice')), findsNothing);
      expect(channel.stabilizations, isEmpty);
      await close(tester);
    });

    testWidgets('without renderer C (Linux, macOS) the view is flat: no button, no table sent', (tester) async {
      inbox.post(DesktopStabilizationMessage(url: url, enabled: true, hasTrack: true, table: table()));
      await pumpLauncher(tester, args, stabilization: inbox, pluginSupported: false);
      await showControls(tester);
      expect(page(tester).rendering!.isFlat, isTrue);
      expect(find.byKey(const Key('spherical_stabilization')), findsNothing);
      expect(channel.stabilizations, isEmpty);
      await close(tester);
    });
  });
}
