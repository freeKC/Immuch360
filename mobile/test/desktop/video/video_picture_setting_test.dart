// "Sharper picture" and "Upscaling by the graphics driver" in the settings of the videos on a computer
// (video_picture_setting.dart): the sharper picture on by default with a card of its own, off by default elsewhere,
// and turned on or off; on Windows the driver's switch on by default (asked at the first video it suits, never when
// the page opens), the user's off kept, and when turned on the driver asked, then the line that names the driver's
// feature, its cost and the NVIDIA app, or the reason it is not offered, or the switch back off when the driver gave
// no answer that time; on Linux and macOS the line that says why it is not
// there. The "Picture" lines of the video details for each state.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/video/desktop_video_decoding_tile.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/driver_upscaling_probe.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';
import 'package:immich_mobile/desktop/video/video_picture_setting.dart';
import 'package:immich_mobile/generated/translations.g.dart';

import '../../unit/presentation/presentation_context.dart';

void main() {
  late PresentationContext context;
  var probes = 0;

  setUp(() async {
    context = await PresentationContext.create();
    // No file: the settings stay in memory
    VideoPictureStore.folder = () async => throw const FileSystemException('no folder in this test');
    VideoPictureStore.forget();
    DriverUpscalingProbe.forget();
    DriverUpscalingProbe.cardKey = () async => 'card';
    probes = 0;
    DriverUpscalingProbe.runner = (key) async {
      probes++;
      return DriverProbeResult(key: key, upscaler: DriverUpscaler.nvidia);
    };
    desktopVideoAvailable = true;
  });

  tearDown(() {
    desktopVideoAvailable = false;
    VideoPictureStore.forget();
    DriverUpscalingProbe.forget();
    DriverUpscalingProbe.runner = null;
    return context.dispose();
  });

  final sharperSwitch = find.widgetWithText(SwitchListTile, 'Sharper picture');
  final driverSwitch = find.widgetWithText(SwitchListTile, 'Upscaling by the graphics driver');

  Future<void> pumpSetting(WidgetTester tester, {required bool windows, PictureGpu gpu = PictureGpu.unknown}) async {
    await tester.pumpTestWidget(
      context,
      SingleChildScrollView(
        child: VideoPictureSetting(windows: windows, gpu: () async => gpu),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool switchOn(WidgetTester tester, Finder tile) => tester.widget<SwitchListTile>(tile).value;

  const subtitle =
      'A video smaller than the window is drawn at the size it is shown, with a finer enlargement than a plain stretch. '
      'The gain is small, most visible on thin diagonal lines and small text. '
      'On by default with a graphics card that has 4 GB or more of memory of its own, or an Apple chip with 16 GB of '
      'memory or more, up to 4K. Off by default with other graphics chips, where it goes up to 1440 lines. Also off by '
      'default when the processor\'s own graphics may draw the picture instead of the card.';

  testWidgets('the sharper picture on by default with a card of its own, with what it does, and turned off', (
    tester,
  ) async {
    await pumpSetting(tester, windows: true, gpu: PictureGpu.dedicated);
    expect(sharperSwitch, findsOneWidget);
    expect(switchOn(tester, sharperSwitch), isTrue);
    expect(find.text(subtitle), findsOneWidget);
    await tester.tap(sharperSwitch);
    await tester.pumpAndSettle();
    expect(switchOn(tester, sharperSwitch), isFalse);
    expect(VideoPictureStore.settings.value.sharper, isFalse);
  });

  testWidgets('the sharper picture off by default on Linux, macOS or an integrated chip, and turned on', (
    tester,
  ) async {
    for (final (windows, gpu) in [(false, PictureGpu.unknown), (true, PictureGpu.integrated)]) {
      VideoPictureStore.forget();
      await pumpSetting(tester, windows: windows, gpu: gpu);
      expect(switchOn(tester, sharperSwitch), isFalse, reason: '$gpu');
      expect(VideoPictureStore.settings.value.sharper, isNull);
      await tester.tap(sharperSwitch);
      await tester.pumpAndSettle();
      expect(switchOn(tester, sharperSwitch), isTrue);
      expect(VideoPictureStore.settings.value.sharper, isTrue);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Linux and macOS: no driver switch, the line that says why', (tester) async {
    await pumpSetting(tester, windows: false);
    expect(driverSwitch, findsNothing);
    expect(find.byKey(const Key('video_picture_driver_windows_only')), findsOneWidget);
    expect(probes, 0);
  });

  const askDefault =
      'NVIDIA RTX Video Super Resolution or Intel Video Super Resolution, from the graphics driver. On by default: the '
      'graphics driver of this computer is asked at the first video it suits, while the video plays. On an RTX 4060 '
      'Laptop GPU it took about 1 GB more graphics memory and 12 W more for a 1080p video. Never used for HDR videos.';
  const nvidiaDefault =
      'NVIDIA RTX Video Super Resolution, from the graphics driver. On by default for the videos it suits; it must also '
      'be turned on in the NVIDIA app. On an RTX 4060 Laptop GPU it took about 1 GB more graphics memory and 12 W more '
      'for a 1080p video. Never used for HDR videos.';

  /// The user turns the driver's switch off, then on: the driver asked then
  Future<void> offThenOn(WidgetTester tester) async {
    await tester.tap(driverSwitch);
    await tester.pumpAndSettle();
    expect(VideoPictureStore.settings.value.driverUpscaling, isFalse);
    await tester.tap(driverSwitch);
    await tester.pumpAndSettle();
  }

  testWidgets('Windows: on by default, nothing asked of the driver when the page opens, its cost said', (tester) async {
    await pumpSetting(tester, windows: true);
    expect(probes, 0, reason: 'the page opened without the driver being asked');
    expect(driverSwitch, findsOneWidget);
    expect(switchOn(tester, driverSwitch), isTrue, reason: 'on by default, asked at the first video it suits');
    expect(VideoPictureStore.settings.value.driverUpscaling, isNull);
    expect(find.text(askDefault), findsOneWidget);

    // Turned off: the user's choice, kept, and nothing asked
    await tester.tap(driverSwitch);
    await tester.pumpAndSettle();
    expect(probes, 0);
    expect(switchOn(tester, driverSwitch), isFalse);
    expect(VideoPictureStore.settings.value.driverUpscaling, isFalse);
    expect(
      find.text(
        'NVIDIA RTX Video Super Resolution or Intel Video Super Resolution, from the graphics driver. Turning it on '
        'asks the graphics driver of this computer whether it offers it. On an RTX 4060 Laptop GPU it took about 1 GB '
        'more graphics memory and 12 W more for a 1080p video. Never used for HDR videos.',
      ),
      findsOneWidget,
    );

    // Turned on: the driver asked once, accepted, the feature named with its cost
    await tester.tap(driverSwitch);
    await tester.pumpAndSettle();
    expect(probes, 1);
    expect(switchOn(tester, driverSwitch), isTrue);
    expect(VideoPictureStore.settings.value.driverUpscaling, isTrue);
    expect(find.text(nvidiaDefault), findsOneWidget);
    // Off and on again: what the driver said is known, not asked again
    await offThenOn(tester);
    expect(probes, 1);
    expect(VideoPictureStore.settings.value.driverUpscaling, isTrue);
  });

  testWidgets('Windows, the driver accepted it before: the switch on, named as the driver feature, nothing asked', (
    tester,
  ) async {
    VideoPictureStore.probe.value = const DriverProbeResult(key: 'card', upscaler: DriverUpscaler.nvidia);
    await pumpSetting(tester, windows: true);
    expect(probes, 0);
    expect(switchOn(tester, driverSwitch), isTrue);
    expect(find.text(nvidiaDefault), findsOneWidget);

    // Turned off by the user before: it stays off, the default never overrides it
    VideoPictureStore.forget();
    VideoPictureStore.settings.value = const VideoPictureSettings(driverUpscaling: false);
    VideoPictureStore.probe.value = const DriverProbeResult(key: 'card', upscaler: DriverUpscaler.nvidia);
    await tester.pumpWidget(const SizedBox());
    await pumpSetting(tester, windows: true);
    expect(switchOn(tester, driverSwitch), isFalse);
  });

  testWidgets('Windows, the driver refuses it: the switch gone, the reason, the default kept for a new driver', (
    tester,
  ) async {
    DriverUpscalingProbe.runner = (key) async {
      probes++;
      return DriverProbeResult(key: key, reason: 'E_INVALIDARG');
    };
    await pumpSetting(tester, windows: true);
    await offThenOn(tester);
    expect(probes, 1);
    expect(driverSwitch, findsNothing);
    expect(VideoPictureStore.settings.value.driverUpscaling, isNull);
    expect(
      find.text(
        'Upscaling by the graphics driver: the graphics driver of this computer does not offer it (E_INVALIDARG)',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Windows, no answer that time: the switch back off with the reason, and asked again when turned on', (
    tester,
  ) async {
    DriverUpscalingProbe.runner = (key) async {
      probes++;
      return DriverProbeResult(key: key, reason: DriverProbeReason.decoding);
    };
    await pumpSetting(tester, windows: true);
    await offThenOn(tester);
    expect(probes, 1);
    expect(switchOn(tester, driverSwitch), isFalse);
    expect(VideoPictureStore.settings.value.driverUpscaling, isNull);
    expect(
      find.text(
        'The graphics driver gave no answer this time (the graphics card did not decode the test video). Turn it on '
        'to ask again.',
      ),
      findsOneWidget,
    );
    DriverUpscalingProbe.runner = (key) async {
      probes++;
      return DriverProbeResult(key: key, upscaler: DriverUpscaler.nvidia);
    };
    await tester.tap(driverSwitch);
    await tester.pumpAndSettle();
    expect(probes, 2);
    expect(switchOn(tester, driverSwitch), isTrue);
    expect(find.byKey(const Key('video_picture_driver_no_answer')), findsNothing);
  });

  testWidgets('Windows, the driver asked in the background by the first video: said here, and it can be turned off', (
    tester,
  ) async {
    await pumpSetting(tester, windows: true, gpu: PictureGpu.dedicated);
    expect(find.byKey(const Key('video_picture_driver_checking')), findsNothing);
    // As the first video it suits sets it off (DriverUpscalingProbe.ensure)
    DriverUpscalingProbe.running.value = true;
    await tester.pump();
    expect(find.byKey(const Key('video_picture_driver_checking')), findsOneWidget);
    expect(driverSwitch, findsOneWidget);
    await tester.tap(driverSwitch);
    await tester.pumpAndSettle();
    expect(VideoPictureStore.settings.value.driverUpscaling, isFalse);
    expect(switchOn(tester, driverSwitch), isFalse);
    expect(
      find.byKey(const Key('video_picture_driver_checking')),
      findsNothing,
      reason: 'off: nothing is asked for it',
    );
    DriverUpscalingProbe.running.value = false;
  });

  testWidgets('Windows, the last check did not finish: the switch off with that reason, asked again when turned on', (
    tester,
  ) async {
    VideoPictureStore.probe.value = const DriverProbeResult(key: 'card', reason: DriverProbeReason.interrupted);
    await pumpSetting(tester, windows: true, gpu: PictureGpu.dedicated);
    expect(driverSwitch, findsOneWidget);
    expect(switchOn(tester, driverSwitch), isFalse);
    expect(
      find.text(
        'The graphics driver gave no answer this time (the last check did not finish). Turn it on to ask again.',
      ),
      findsOneWidget,
    );
    await tester.tap(driverSwitch);
    await tester.pumpAndSettle();
    expect(probes, 1);
    expect(switchOn(tester, driverSwitch), isTrue);
  });

  testWidgets('Windows without libmpv: not offered, no probe', (tester) async {
    desktopVideoAvailable = false;
    await pumpSetting(tester, windows: true);
    expect(probes, 0);
    expect(driverSwitch, findsNothing);
    expect(find.byKey(const Key('video_picture_driver_not_offered')), findsOneWidget);
  });

  testWidgets('the Picture lines of the video details', (tester) async {
    await tester.pumpTestWidget(context, const SizedBox());
    final t = StaticTranslations.instance;
    List<String> lines(PicturePlan plan, [DriverSignal? driver]) => videoPictureLines(t, (plan: plan, driver: driver));
    const texture = (width: 3200, height: 1798);
    const filter = PicturePlan(texture: texture, sharper: true, upscaler: DriverUpscaler.nvidia, driverScale: 3.7458);

    expect(lines(const PicturePlan(texture: texture, sharper: true, driverOff: DriverOff.notWindows)), [
      'Sharper picture: drawn at 3200 × 1798 (spline36)',
      'Upscaling by the graphics driver: off, Windows only',
    ]);
    expect(lines(const PicturePlan(texture: texture, sharper: true, driverOff: DriverOff.setting)), [
      'Sharper picture: drawn at 3200 × 1798 (spline36)',
      'Upscaling by the graphics driver: off, turned off in the settings',
    ]);
    expect(lines(filter), [
      'Sharper picture: drawn at 3200 × 1798 (spline36)',
      'NVIDIA RTX Video Super Resolution: asked of the graphics driver',
    ]);
    expect(
      lines(filter, const DriverSignal(DriverSignalKind.enabled, upscaler: DriverUpscaler.nvidia)).last,
      'NVIDIA RTX Video Super Resolution: on, accepted by the graphics driver',
    );
    expect(
      lines(
        const PicturePlan(texture: texture, sharper: true, driverOff: DriverOff.refused),
        const DriverSignal(DriverSignalKind.refused, upscaler: DriverUpscaler.nvidia, reason: 'E_INVALIDARG'),
      ).last,
      'NVIDIA RTX Video Super Resolution: off, the graphics driver refused it (E_INVALIDARG)',
    );
    expect(lines(const PicturePlan(sharperOff: SharperOff.notLarger, driverOff: DriverOff.notLarger)), [
      'Sharper picture: not needed, the video is not enlarged',
      'Upscaling by the graphics driver: off, the video is not enlarged',
    ]);
    expect(
      lines(const PicturePlan(texture: texture, sharper: true, driverOff: DriverOff.hdr)).last,
      'Upscaling by the graphics driver: off, HDR video',
    );
    expect(
      lines(
        const PicturePlan(texture: texture, sharper: true, driverOff: DriverOff.refused),
        const DriverSignal(DriverSignalKind.filterFailed, reason: 'vf'),
      ).last,
      'Upscaling by the graphics driver: off, it could not be set up (the video player did not keep the filter)',
    );
    expect(
      lines(
        filter,
        const DriverSignal(DriverSignalKind.filterFailed, reason: "Creating filter 'd3d11vpp' failed."),
      ).last,
      "NVIDIA RTX Video Super Resolution: off, it could not be set up (Creating filter 'd3d11vpp' failed.)",
    );
    expect(lines(const PicturePlan(sharperOff: SharperOff.byDefault, driverOff: DriverOff.notWindows)), [
      'Sharper picture: off by default on this computer, it can be turned on in the settings',
      'Upscaling by the graphics driver: off, Windows only',
    ]);
    expect(
      lines(const PicturePlan(texture: texture, sharper: true, driverOff: DriverOff.sourceSize)).last,
      'Upscaling by the graphics driver: off, only for videos of 144 to 1440 lines',
    );
    expect(
      lines(const PicturePlan(texture: texture, sharper: true, driverOff: DriverOff.notAsked)).last,
      'Upscaling by the graphics driver: asking the graphics driver of this computer',
    );
    // The NVIDIA app's setting not read (reg.exe refused or too slow, three times at most per video): the driver is
    // not asked, so the details do not say it is; the sharper picture alone, as the Enhance menu shows the default
    final unread = planPicture(
      const PictureInputs(
        content: PictureContent.flat,
        source: (width: 854, height: 480),
        view: (width: 3200, height: 2000),
        gpu: PictureGpu.dedicated,
        settings: VideoPictureSettings(),
        windows: true,
        known: false,
        hwdec: 'd3d11va',
        gamma: 'bt.1886',
        vendorAppReady: false,
        vendorAppRead: false,
      ),
    );
    expect(lines(unread), hasLength(1));
    expect(lines(unread).single, startsWith('Sharper picture: drawn at'));
    expect(lines(PicturePlan.original), isEmpty);
  });
}
