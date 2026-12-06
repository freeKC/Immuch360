// The picture of a flat video (lib/desktop/video/video_picture.dart) in a built app, with the app's flat view
// (DesktopVideoView), its controller and real players of the app (DesktopPlayer, libmpv and media_kit_video of
// media_kit_360). On the Windows build job of the desktop workflow, whose runner has no GPU (ANGLE draws with WARP,
// Windows' software renderer): the budget is the one of a card nothing tells about, given by the test, since on WARP
// itself the app asks for no sharper picture, with the setting turned on as the user would (off by default on such a
// card). Checked:
// - the clip test/fixtures/video/flat-6s.mp4 (320 x 180) in a view of 960 x 540 physical pixels: the texture of the
//   player takes 960 x 540, mpv draws into it (osd-width and osd-height) with its spline36 scaler, the frames still
//   320 x 180 (no filter), and the video plays on; the driver's upscaling, on by default, is not asked of a video the
//   card does not decode (WARP decodes none): the reason is told and nothing is asked of the driver;
// - the sharper picture turned off, then on again, from the Enhance group of the viewer's menu (desktop_enhance_menu
//   .dart) while the video plays: the setting written, mpv's scaler and the texture follow at once, the same file
//   open (no new open), not paused, and the video plays on;
// - the probe of the graphics driver's upscaling (driver_upscaling_probe.dart) answers within its wait, with its
//   reason when the driver does not offer it, and leaves no folder behind;
// - the driver's upscaling turned on as if the probe had found it: asked only of a video the card decodes (d3d11va),
//   which WARP never does, so the reason is told, the sharper picture stays and the video plays on;
// - the view gone, the player is given back as the pool gives it: the video's own size, the bilinear scaler, no vf.
// With --dart-define=IMMUCH360_PICTURE_CARD=dedicated (the Linux and macOS build jobs, desktop parity lot M2, the F1
// audit's note 2: the sharper picture is on by default there since lot F1 where the card can afford it), the flat part
// only: the card is given as a dedicated one (PictureGpu.dedicated, as picture_gpu_of_system.dart reads a lone card of
// 4 GB on Linux and an Apple chip of a Mac of 16 GB), the setting is never set by the test, so the sharper picture is
// on by default; on Linux mpv's line about Mesa's software renderer (llvmpipe) is not taken as one, the runner standing
// in for a card. The driver's upscaling (Windows only) is left out there.
// Run by:
//   flutter test integration_test/desktop_video_picture_test.dart -d windows
//   flutter test integration_test/desktop_video_picture_test.dart -d linux (or macos) \
//     --dart-define=IMMUCH360_PICTURE_CARD=dedicated

import 'dart:io';
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/desktop/video/desktop_enhance_menu.dart';
import 'package:immich_mobile/desktop/video/desktop_player.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/desktop_video_view.dart';
import 'package:immich_mobile/desktop/video/driver_upscaling_probe.dart';
import 'package:immich_mobile/desktop/video/media_kit_controller_adapter.dart';
import 'package:immich_mobile/desktop/video/player_pool.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:integration_test/integration_test.dart';
import 'package:native_video_player/native_video_player.dart';
import 'package:path/path.dart' as p;

/// Waits up to [limit] for [done], pumping frames meanwhile
Future<void> _until(
  WidgetTester tester,
  bool Function() done,
  String what, {
  Duration limit = const Duration(seconds: 20),
}) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed > limit) {
      fail('$what did not happen within ${limit.inSeconds} s');
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Checks that the clip went on from [from] to [to] in [elapsed] without a seek back. The clip of 6 s loops: when
/// [from] plus [elapsed] reaches its end, the position starts again from 0, which is no seek of the app's; a jump back
/// is then told from the loop by where the position is (about [from] plus [elapsed] past the end, within [slack]),
/// and a position still after [from] is a clip that played slower than the clock and has not looped yet
void _playedOn(Duration from, Duration to, Duration elapsed, Duration length, String what) {
  const slack = Duration(milliseconds: 1500);
  if (from + elapsed + const Duration(milliseconds: 300) < length) {
    expect(to, greaterThanOrEqualTo(from), reason: 'no seek back: $what');
    return;
  }
  // Not looped yet: WARP played slower than the wall clock (lot F1's run 47595579383: from where it was, 5.8 s on,
  // where the wall clock would have looped it), still no seek back
  if (to >= from) {
    expect(to, lessThanOrEqualTo(from + elapsed + slack), reason: 'played on, no jump ahead: $what');
    // ignore: avoid_print
    print('$what: the clip played on slower than the clock, not looped yet (from $from, $elapsed later at $to)');
    return;
  }
  // Looped: at most where the loop puts it
  expect(to, lessThanOrEqualTo(from + elapsed - length + slack), reason: 'looped, no other jump: $what');
  // ignore: avoid_print
  print('$what: the clip looped (from $from, $elapsed later at $to)');
}

/// The clip: the repository's test/fixtures/video/flat-6s.mp4 (320 x 180, 6 s), or, where the debug app runs in its
/// sandbox and reads no file of the repository (macOS), a y4m of the same size and length written in the app's
/// temporary folder: 10 frames a second of 4:2:0, a gradient that moves a little each frame
String _clip() {
  final fixture = p.absolute(p.join('test', 'fixtures', 'video', 'flat-6s.mp4'));
  if (File(fixture).existsSync()) {
    return fixture;
  }
  const width = 320;
  const height = 180;
  const frames = 60;
  final path = p.join(Directory.systemTemp.path, 'immuch360-picture-flat-6s.y4m');
  final out = File(path).openSync(mode: FileMode.write);
  try {
    out.writeStringSync('YUV4MPEG2 W$width H$height F10:1 Ip A1:1 C420jpeg\n');
    final luma = Uint8List(width * height);
    final chroma = Uint8List(width * height ~/ 4)..fillRange(0, width * height ~/ 4, 128);
    for (var frame = 0; frame < frames; frame++) {
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          luma[y * width + x] = 16 + ((x + y + frame * 4) % 220);
        }
      }
      out
        ..writeStringSync('FRAME\n')
        ..writeFromSync(luma)
        ..writeFromSync(chroma)
        ..writeFromSync(chroma);
    }
  } finally {
    out.closeSync();
  }
  return path;
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('a small flat clip drawn at the size of its view, then given back', (tester) async {
    final clip = _clip();
    expect(File(clip).existsSync(), isTrue, reason: 'the clip $clip');
    setUpDesktopVideo();
    expect(desktopVideoAvailable, isTrue, reason: 'libmpv loaded');
    // The texts of the Enhance group, as the app has them
    await EasyLocalization.ensureInitialized();
    final settings = Directory.systemTemp.createTempSync('immuch360-picture-test');
    VideoPictureStore.folder = () async => settings;
    VideoPictureStore.forget();
    const dedicated = String.fromEnvironment('IMMUCH360_PICTURE_CARD') == 'dedicated';
    if (dedicated) {
      // A card that can afford it: on by default (sharperByDefault), the setting left unset as a new user has it
      MediaKitVideoPlayerController.pictureGpu = () async => PictureGpu.dedicated;
      DesktopPlayer.softwareRendererLine = (_, _) => false;
      // ignore: avoid_print
      print('the card given as dedicated, the setting of the sharper picture not set');
    } else {
      // WARP is Windows' software renderer, for which the app asks no sharper picture: the budget of a card nothing
      // tells about (at most 1440 lines) stands in for a real card here, where the sharper picture is off by default
      // (sharperByDefault): turned on as the user would
      MediaKitVideoPlayerController.pictureGpu = () async => PictureGpu.unknown;
      await VideoPictureStore.setSharper(true);
    }
    final pool = PlayerPool(create: (kind) => DesktopPlayer.create(kind, measureDecoding: false));
    MediaKitVideoPlayerController? controller;
    final ratio = tester.view.devicePixelRatio;
    // 960 x 540 physical pixels, or 640 x 360 in a smaller window (the macOS debug app opens at 800 x 600, where the
    // view was laid out at 800 x 450: Desktop CI 47660585997)
    final window = tester.view.physicalSize;
    final view = window.width >= 960 && window.height >= 540 ? (width: 960, height: 540) : (width: 640, height: 360);

    await tester.pumpWidget(
      ProviderScope(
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
              debugShowCheckedModeBanner: false,
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: Material(
                color: Colors.black,
                child: Stack(
                  children: [
                    Center(
                      child: SizedBox(
                        width: view.width / ratio,
                        height: view.height / ratio,
                        child: DesktopVideoView(
                          pool: pool,
                          resolve: (source) async => source.path,
                          onViewReady: (ready) => controller = ready as MediaKitVideoPlayerController,
                        ),
                      ),
                    ),
                    // The Enhance group as the viewer's menu shows it, for the video that plays (activeDesktopVideo)
                    const Align(alignment: Alignment.topRight, child: DesktopEnhanceGroup()),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await _until(tester, () => controller != null, 'the view handing its controller');
    final video = controller!;
    await video.loadVideoSource(await VideoSource.init(path: clip, type: VideoSourceType.file));
    await video.setLoop(true);
    await video.play();

    // The picture: the texture of the view's size, mpv's scaler
    await _until(tester, () => video.picture.value?.plan.texture != null, 'the sharper picture');
    final engine = video.engine! as DesktopPlayer;
    final texture = engine.videoController!;
    await _until(
      tester,
      () => texture.rect.value?.width == view.width && texture.rect.value?.height == view.height,
      'a texture of ${view.width} x ${view.height}',
    );
    final plan = video.picture.value!.plan;
    expect(plan.texture, view);
    expect(plan.sharper, isTrue);
    expect(VideoPictureStore.settings.value.sharper, dedicated ? isNull : isTrue, reason: 'on by default, or set');
    if (Platform.isWindows) {
      // On by default, but WARP decodes nothing on a card: the reason told, the driver not asked
      expect(plan.driverOff, DriverOff.decoding, reason: 'on by default, the video not decoded by the card');
      expect(VideoPictureStore.settings.value.driverUpscaling, isNull);
      expect(DriverUpscalingProbe.running.value, isFalse);
      expect(
        VideoPictureStore.probe.value,
        isNull,
        reason: 'nothing asked of the driver for a video it would not suit',
      );
    } else {
      expect(plan.driverOff, DriverOff.notWindows);
    }
    expect(await engine.mpvProperty('scale'), sharperScaler);
    await tester.pump(const Duration(seconds: 1));
    expect(await engine.mpvProperty('osd-width'), '${view.width}', reason: 'mpv draws at the size of the texture');
    expect(await engine.mpvProperty('osd-height'), '${view.height}');
    expect(await engine.mpvProperty('video-out-params/w'), '320');
    expect(await engine.mpvProperty('video-out-params/h'), '180');
    final before = engine.position.value;
    await tester.pump(const Duration(seconds: 1));
    expect(engine.position.value, isNot(before), reason: 'the video plays on');
    // ignore: avoid_print
    print('picture: $plan, hwdec ${await engine.mpvProperty('hwdec-current')}');

    // The sharper picture turned off from the Enhance group while the video plays, then on again: mpv's options
    // follow at once, on the same open file, not paused, and the video plays on
    final sharperSwitch = find.byKey(const Key('video_enhance_sharper'));
    bool switchOn() => tester.widget<SwitchListTile>(sharperSwitch).value;
    await _until(
      tester,
      () => sharperSwitch.evaluate().isNotEmpty && switchOn(),
      'the switch of the sharper picture, on, in the Enhance group',
    );
    final path = await engine.mpvProperty('path');
    // No seek: the position never goes back from where it was at the tap (a jump to the start would)
    final length = Duration(
      milliseconds: ((double.tryParse(await engine.mpvProperty('duration')) ?? 6.0) * 1000).round(),
    );
    final atTapOff = engine.position.value;
    final sinceOff = Stopwatch()..start();
    await tester.tap(sharperSwitch);
    await _until(tester, () => !switchOn(), 'the switch turned off');
    expect(VideoPictureStore.settings.value.sharper, isFalse);
    await _until(tester, () => !engine.appliedPicture.sharper, 'the sharper picture taken off the playing video');
    await _until(
      tester,
      () => (texture.rect.value?.width ?? view.width) < view.width,
      "the texture back at the video's own size",
    );
    final rectOff = texture.rect.value;
    await tester.pump(const Duration(milliseconds: 500));
    final scaleOff = await engine.mpvProperty('scale');
    expect(scaleOff, defaultScaler);
    expect(await engine.mpvProperty('path'), path, reason: 'no new open');
    expect(await engine.mpvProperty('pause'), 'no');
    final off = engine.position.value;
    _playedOn(atTapOff, off, sinceOff.elapsed, length, 'the sharper picture off');
    sinceOff.reset();
    await tester.pump(const Duration(seconds: 1));
    expect(engine.position.value, isNot(off), reason: 'the video plays on with the sharper picture off');
    _playedOn(off, engine.position.value, sinceOff.elapsed, length, 'one second after the sharper picture went off');
    final atTapOn = engine.position.value;
    final sinceOn = Stopwatch()..start();
    await tester.tap(sharperSwitch);
    await _until(tester, () => switchOn(), 'the switch turned on again');
    expect(VideoPictureStore.settings.value.sharper, isTrue);
    await _until(
      tester,
      () => texture.rect.value?.width == view.width && texture.rect.value?.height == view.height,
      'the texture of ${view.width} x ${view.height} again',
    );
    await tester.pump(const Duration(milliseconds: 500));
    final scaleOn = await engine.mpvProperty('scale');
    expect(scaleOn, sharperScaler);
    expect(await engine.mpvProperty('path'), path, reason: 'no new open');
    expect(await engine.mpvProperty('pause'), 'no');
    final on = engine.position.value;
    _playedOn(atTapOn, on, sinceOn.elapsed, length, 'the sharper picture on again');
    sinceOn.reset();
    await tester.pump(const Duration(seconds: 1));
    expect(engine.position.value, isNot(on), reason: 'the video plays on with the sharper picture on again');
    _playedOn(on, engine.position.value, sinceOn.elapsed, length, 'one second after the sharper picture came on');
    // ignore: avoid_print
    print(
      'from the Enhance group: scale $scaleOff, texture ${rectOff?.width} x ${rectOff?.height}, then $scaleOn, '
      'path kept, not paused, playing on',
    );

    if (Platform.isWindows) {
      await _driverPart(tester, video, engine, view);
    }

    // The view gone: the player as the pool gives it
    await tester.pumpWidget(const SizedBox());
    await _until(tester, () => engine.appliedPicture.isOriginal, 'the picture given back');
    await tester.pump(const Duration(milliseconds: 500));
    expect(await engine.mpvProperty('scale'), defaultScaler);
    expect(await engine.mpvProperty('vf'), isEmpty);
    await tester.runAsync(() => pool.close(timeout: const Duration(seconds: 10)));
    settings.deleteSync(recursive: true);
  });
}

/// The driver's upscaling, Windows only: its probe, then turned on as if the probe had found it
Future<void> _driverPart(
  WidgetTester tester,
  MediaKitVideoPlayerController video,
  DesktopPlayer engine,
  ({int width, int height}) view,
) async {
  // The probe of the driver's upscaling: an answer, and nothing left behind
  final temporary = Directory.systemTemp.listSync().map((entry) => entry.path).toSet();
  final probe = await tester.runAsync(() => probeDriverUpscaling('ci-runner'));
  // ignore: avoid_print
  print('driver upscaling probe: ${probe?.upscaler?.name ?? 'not offered (${probe?.reason})'}');
  expect(probe, isNotNull);
  expect(probe!.key, 'ci-runner');
  expect(probe.offered || probe.reason != null, isTrue);
  final left = Directory.systemTemp.listSync().map((entry) => entry.path).where((path) {
    return !temporary.contains(path) && p.basename(path).startsWith('immuch360-picture-');
  });
  expect(left, isEmpty, reason: "the probe's folder is deleted");

  // The driver's upscaling turned on, as if the probe had found it on this card: the view's controller asks it only
  // of a video the card decodes (d3d11va), which WARP never does; the reason is told, the sharper picture stays and
  // the video plays on
  VideoPictureStore.probe.value = DriverProbeResult(
    key: await DriverUpscalingProbe.cardKey(),
    upscaler: DriverUpscaler.nvidia,
  );
  final signals = <DriverSignal>[];
  final subscription = engine.driverSignals.listen(signals.add);
  await VideoPictureStore.setDriverUpscaling(true);
  await _until(
    tester,
    () => video.picture.value?.plan.driverOff != DriverOff.setting,
    'the plan with the driver upscaling on',
  );
  await tester.pump(const Duration(seconds: 2));
  final hwdec = await engine.mpvProperty('hwdec-current');
  final driverPlan = video.picture.value!.plan;
  // ignore: avoid_print
  print(
    'with the driver upscaling on: $driverPlan, hwdec $hwdec, vf "${await engine.mpvProperty('vf')}", '
    'mpv said: $signals',
  );
  if (hwdec == 'd3d11va') {
    expect(driverPlan.filter, isNotNull);
  } else {
    expect(driverPlan.driverOff, DriverOff.decoding);
    expect(driverPlan.filter, isNull);
    expect(await engine.mpvProperty('vf'), isEmpty);
  }
  expect(driverPlan.texture, view);
  expect(engine.hasVideo.value, isTrue, reason: 'the video keeps its picture');
  final playing = engine.position.value;
  await tester.pump(const Duration(seconds: 1));
  expect(engine.position.value, isNot(playing), reason: 'and plays on');
  await subscription.cancel();
  await VideoPictureStore.setDriverUpscaling(false);
}
