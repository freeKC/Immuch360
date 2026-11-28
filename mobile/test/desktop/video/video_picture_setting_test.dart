// "Sharper picture" and "Upscaling by the graphics driver" in the settings of the videos on a computer
// (video_picture_setting.dart): the sharper picture on by default and turned off; on Windows the driver's switch only
// where the probe found the driver accepts it, off by default, with the line that names the driver's feature and the
// NVIDIA app; otherwise the reason it is not offered; on Linux and macOS the line that says why it is not there. The
// "Picture" lines of the video details for each state.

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

  Future<void> pumpSetting(WidgetTester tester, {required bool windows}) async {
    await tester.pumpTestWidget(context, SingleChildScrollView(child: VideoPictureSetting(windows: windows)));
    await tester.pumpAndSettle();
  }

  testWidgets('the sharper picture on by default, with what it does, and turned off', (tester) async {
    await pumpSetting(tester, windows: false);
    expect(sharperSwitch, findsOneWidget);
    expect(tester.widget<SwitchListTile>(sharperSwitch).value, isTrue);
    expect(
      find.text(
        'A video smaller than the window is drawn at the size it is shown, with a finer enlargement than a plain '
        'stretch. Up to 4K on a graphics card with memory of its own, up to 1440 lines on other graphics chips.',
      ),
      findsOneWidget,
    );
    await tester.tap(sharperSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(sharperSwitch).value, isFalse);
    expect(VideoPictureStore.settings.value.sharper, isFalse);
  });

  testWidgets('Linux and macOS: no driver switch, the line that says why', (tester) async {
    await pumpSetting(tester, windows: false);
    expect(driverSwitch, findsNothing);
    expect(find.byKey(const Key('video_picture_driver_windows_only')), findsOneWidget);
    expect(probes, 0);
  });

  testWidgets('Windows, the driver accepts it: the switch, off by default, named as the driver feature it is', (
    tester,
  ) async {
    await pumpSetting(tester, windows: true);
    expect(probes, 1);
    expect(driverSwitch, findsOneWidget);
    expect(tester.widget<SwitchListTile>(driverSwitch).value, isFalse);
    expect(
      find.text(
        'NVIDIA RTX Video Super Resolution, from the graphics driver. It must also be turned on in the NVIDIA app. It '
        'uses more graphics memory and more power, and stays off on battery and for HDR videos.',
      ),
      findsOneWidget,
    );
    await tester.tap(driverSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(driverSwitch).value, isTrue);
    expect(VideoPictureStore.settings.value.driverUpscaling, isTrue);
  });

  testWidgets('Windows, the driver does not accept it: no switch, the reason', (tester) async {
    DriverUpscalingProbe.runner = (key) async => DriverProbeResult(key: key, reason: DriverProbeReason.decoding);
    await pumpSetting(tester, windows: true);
    expect(driverSwitch, findsNothing);
    expect(
      find.text(
        'Upscaling by the graphics driver: the graphics driver of this computer does not offer it (the graphics card '
        'did not decode the test video)',
      ),
      findsOneWidget,
    );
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
      lines(const PicturePlan(texture: texture, sharper: true, driverOff: DriverOff.battery)).last,
      'Upscaling by the graphics driver: off, the computer runs on its battery',
    );
    expect(lines(PicturePlan.original), isEmpty);
  });
}
