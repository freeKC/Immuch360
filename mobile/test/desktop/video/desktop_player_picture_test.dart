// What DesktopPlayer asks of mpv for the picture of a flat video (video_picture.dart), over a media_kit without libmpv
// (no texture there: its size is checked by the adapter's test and by the integration test of the Windows build):
// only the options that change, the sharper scaler and the driver's filter given back at the next open before the
// options of the resource (the y4m of an AV2 companion sets its own vf), nothing for another kind of video or for
// another kind of player, and what mpv's log says of the driver's filter passed on.

import 'dart:async';
import 'dart:ffi';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/video/desktop_player.dart';
import 'package:immich_mobile/desktop/video/player_resource_options.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';
import 'package:logging/logging.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as mpv;
import 'package:media_kit/media_kit.dart';

Stream<T> _none<T>() => Stream<T>.empty();

/// media_kit's player without libmpv: records the properties and commands DesktopPlayer sends, in order
class _FakeNativePlayer extends Fake implements NativePlayer {
  final calls = <String>[];
  final properties = <String, String>{};
  final logs = StreamController<PlayerLog>.broadcast(sync: true);

  @override
  final List<Future<void> Function()> onLoadHooks = [];

  @override
  final List<Future<void> Function()> onUnloadHooks = [];

  @override
  late final PlayerStream stream = PlayerStream(
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    _none(),
    logs.stream,
    _none(),
  );

  @override
  Future<void> setProperty(String property, String value, {bool waitForInitialization = true}) async {
    calls.add('set $property=$value');
    properties[property] = value;
  }

  @override
  Future<String> getProperty(String property, {bool waitForInitialization = true}) async => properties[property] ?? '';

  @override
  Future<void> command(List<String> command, {bool waitForInitialization = true}) async {
    calls.add(command.join(' '));
  }

  @override
  Future<void> observeEvent(
    int event,
    Future<void> Function(Pointer<mpv.mpv_event>) listener, {
    bool waitForInitialization = true,
  }) async {}

  @override
  Future<void> observeProperty(
    String property,
    Future<void> Function(String) listener, {
    bool waitForInitialization = true,
  }) async {}

  @override
  Future<void> stop({bool open = false, bool notify = true, bool synchronized = true}) async {
    calls.add('stop');
  }

  @override
  Future<void> dispose({bool synchronized = true}) => logs.close();

  @override
  Future<int> get handle async => 42;
}

const _sharper = PicturePlan(texture: (width: 3200, height: 1798), sharper: true);
const _driver = PicturePlan(
  texture: (width: 3200, height: 1798),
  sharper: true,
  upscaler: DriverUpscaler.nvidia,
  driverScale: 1798 / 480,
);

void main() {
  late _FakeNativePlayer native;
  late DesktopPlayer player;

  setUp(() async {
    native = _FakeNativePlayer();
    player = await DesktopPlayer.withPlatform(PlayerKind.playback, native);
    native.calls.clear();
  });

  tearDown(() async {
    desktopResourceOptions.clear();
    await player.dispose();
  });

  List<String> pictureCalls() => [
    for (final call in native.calls)
      if (call.startsWith('set scale=') || call.startsWith('set vf=')) call,
  ];

  test('the sharper picture sets the spline36 scaler once, and the next open gives back the bilinear one', () async {
    await player.open('/videos/small.mp4');
    native.calls.clear();
    await player.applyPicture(_sharper, PictureContent.flat);
    expect(native.calls, ['set scale=spline36'], reason: 'vf is already empty');
    expect(player.appliedPicture, _sharper);

    native.calls.clear();
    await player.applyPicture(_sharper, PictureContent.flat);
    expect(native.calls, isEmpty, reason: 'nothing changed');

    native.calls.clear();
    await player.open('/videos/next.mp4');
    expect(pictureCalls(), ['set scale=bilinear']);
    // The path as the system writes it (Windows turns the slashes): the load of the next video, whatever its spelling
    final load = native.calls.indexWhere((call) => call.startsWith('loadfile ') && call.contains('next.mp4'));
    expect(load, isNonNegative, reason: 'the next video is loaded: ${native.calls}');
    expect(native.calls.indexOf('set scale=bilinear'), lessThan(load));
    expect(player.appliedPicture, PicturePlan.original);
  });

  test(
    "the driver's filter is set at run time, and taken off before the AV2 companion's own vf at the next open",
    () async {
      await player.open('/videos/small.mp4');
      native.calls.clear();
      await player.applyPicture(_driver, PictureContent.flat);
      expect(pictureCalls(), ['set scale=spline36', 'set vf=d3d11vpp=scaling-mode=nvidia:scale=3.7458']);

      const companion = 'http://127.0.0.1:50123/token/video.y4m';
      desktopResourceOptions[companion] = {'vf': 'format=yuv420p'};
      native.calls.clear();
      await player.open(companion, streamed: true);
      expect(pictureCalls(), ['set scale=bilinear', 'set vf=', 'set vf=format=yuv420p']);
      expect(native.properties['vf'], 'format=yuv420p');
    },
  );

  // The Windows session of 1 Dec 2026 (store/m2/release-57/video-viewer.md item 8): one window image drawn almost black
  // about 0.8 s after a 720p video opened with both sharpeners on, while the log had no line between the open and the
  // switches. What changed, and how long it took, is said at the fine level beside the frame times.
  test('what the picture changed in mpv and how long it took, in the log at the fine level', () async {
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    addTearDown(() => Logger.root.level = level);
    final lines = <String>[];
    final subscription = Logger.root.onRecord
        .where((record) => record.level == Level.FINE && record.message.startsWith('Picture set:'))
        .listen((record) => lines.add(record.message));
    addTearDown(subscription.cancel);
    await player.open('/videos/small.mp4');
    await player.applyPicture(_driver, PictureContent.flat);
    await player.applyPicture(_driver, PictureContent.flat);
    await player.applyPicture(PicturePlan.original, PictureContent.flat);
    expect(lines, [
      matches(RegExp(r'^Picture set: scale spline36, vf d3d11vpp=scaling-mode=nvidia:scale=3\.7458, \d+ ms in all$')),
      matches(RegExp(r'^Picture set: scale bilinear, vf off, \d+ ms in all$')),
    ]);
  });

  test("another kind of video gets nothing, its own vf left alone", () async {
    const companion = 'http://127.0.0.1:50123/token/video.y4m';
    desktopResourceOptions[companion] = {'vf': 'format=yuv420p'};
    await player.open(companion, streamed: true);
    native.calls.clear();
    for (final content in [PictureContent.av2, PictureContent.spherical, PictureContent.spatial]) {
      await player.applyPicture(_driver, content);
    }
    expect(native.calls, isEmpty);
    expect(native.properties['vf'], 'format=yuv420p');
    expect(player.appliedPicture, PicturePlan.original);
  });

  test('a player of the thumbnails or of a live camera is left as it is', () async {
    for (final kind in [PlayerKind.thumbnail, PlayerKind.live]) {
      final other = _FakeNativePlayer();
      final engine = await DesktopPlayer.withPlatform(kind, other);
      other.calls.clear();
      await engine.applyPicture(_driver, PictureContent.flat);
      expect(other.calls, isEmpty, reason: kind.name);
      await engine.dispose();
    }
  });

  test("what mpv's log says of the driver's filter is passed on, the other lines are not", () async {
    final signals = <DriverSignal>[];
    final subscription = player.driverSignals.listen(signals.add);
    native.logs
      ..add(const PlayerLog(prefix: 'vf', level: 'v', text: 'd3d11vpp (d3d11vpp.00)'))
      ..add(const PlayerLog(prefix: 'd3d11vpp', level: 'v', text: 'NVIDIA RTX Super Resolution enabled.\n'))
      ..add(const PlayerLog(prefix: 'vf', level: 'error', text: "Creating filter 'd3d11vpp' failed."));
    await pumpEventQueue();
    expect(signals, [
      const DriverSignal(DriverSignalKind.enabled, upscaler: DriverUpscaler.nvidia),
      const DriverSignal(DriverSignalKind.filterFailed, reason: "Creating filter 'd3d11vpp' failed."),
    ]);
    await subscription.cancel();
  });

  test('mpv saying it draws through a software OpenGL renderer marks the player, its other lines do not', () async {
    expect(player.softwareRenderer.value, isFalse);
    native.logs.add(
      const PlayerLog(prefix: 'cplayer', level: 'warn', text: 'Sending hook command failed. Removing hook.'),
    );
    await pumpEventQueue();
    expect(player.softwareRenderer.value, isFalse);
    // The line of the Linux package checks of 29 November 2026 (llvmpipe, Ubuntu 24.04)
    native.logs.add(
      const PlayerLog(
        prefix: 'libmpv_render',
        level: 'warn',
        text: 'Suspected software renderer or indirect context.\n',
      ),
    );
    await pumpEventQueue();
    expect(player.softwareRenderer.value, isTrue);
  });

  // Desktop parity lot F1, item 3 (queue of 1 Dec 2026): where the Linux plugin fell back to mpv's software render API
  // (TextureSW: at most 1920 x 1080, none of mpv's scalers), mpv's own line of a software OpenGL renderer never comes,
  // and the sharper picture showed on while nothing changed; the plugin says it since media_kit_360's patch 24
  group('the frame path the plugin tells (Linux)', () {
    final reader = DesktopPlayer.frameSourceOf;
    tearDown(() => DesktopPlayer.frameSourceOf = reader);

    for (final (source, software) in const [('TextureSW', true), ('TextureGL', false), (null, false)]) {
      test('$source: ${software ? 'a software renderer' : 'not a software renderer'}', () async {
        final asked = <int>[];
        DesktopPlayer.frameSourceOf = (handle) async {
          asked.add(handle);
          return source;
        };
        await player.readFrameSource();
        expect(asked, [42], reason: 'the plugin is asked about this player');
        expect(player.softwareRenderer.value, software);
      });
    }

    test('a plugin that cannot answer leaves the player as it was', () async {
      DesktopPlayer.frameSourceOf = (_) async => throw MissingPluginException('no plugin in this test');
      await player.readFrameSource();
      expect(player.softwareRenderer.value, isFalse);
    });

    // The F1 audit's note 1: the call itself, made by the player once its video output exists, on Linux only (the
    // plugins of Windows and macOS are not asked here)
    for (final platform in const [TargetPlatform.linux, TargetPlatform.windows, TargetPlatform.macOS]) {
      final linux = platform == TargetPlatform.linux;
      test('${platform.name}: ${linux ? 'read' : 'not read'} once the video output is made', () async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final asked = <int>[];
        DesktopPlayer.frameSourceOf = (handle) async {
          asked.add(handle);
          return 'TextureSW';
        };
        final made = Completer<void>();
        final engine = await DesktopPlayer.withPlatform(
          PlayerKind.playback,
          _FakeNativePlayer(),
          outputMade: made.future,
        );
        addTearDown(engine.dispose);
        await pumpEventQueue();
        expect(asked, isEmpty, reason: 'not before the video output exists');
        made.complete();
        await pumpEventQueue();
        expect(asked, linux ? [42] : isEmpty);
        expect(engine.softwareRenderer.value, linux, reason: 'TextureSW marks the player on Linux');
      });
    }
  });
}
