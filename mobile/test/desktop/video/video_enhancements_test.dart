// The Enhance group of the viewers' menus on a computer (video_enhancements.dart, desktop_enhance_menu.dart): one list
// of technologies, each with its switch and one state line for this computer and the video that plays, disabled with
// the reason where it cannot work, one line where the technology does not exist on the system; the views not
// enhanced yet; a switch turned in the menu writes the setting the settings page shows, and both show one value.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/video/desktop_enhance_menu.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/driver_upscaling_probe.dart';
import 'package:immich_mobile/desktop/video/media_kit_controller_adapter.dart';
import 'package:immich_mobile/desktop/video/video_enhancements.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';
import 'package:immich_mobile/desktop/video/video_picture_setting.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:logging/logging.dart';

import '../../unit/presentation/presentation_context.dart';

const _windows = EnhanceSystem(windows: true, gpu: PictureGpu.dedicated, cardKey: 'card');
const _texture = (width: 3200, height: 1798);
const _accepted = DriverProbeResult(key: 'card', upscaler: DriverUpscaler.nvidia);

/// The picture of a flat 854 x 480 video drawn at 3200 x 1798, with the driver's filter when [upscaler] is given
PictureState _playing({DriverUpscaler? upscaler, DriverOff? driverOff, DriverSignal? driver, SharperOff? sharperOff}) =>
    (
      plan: PicturePlan(
        texture: sharperOff == null ? _texture : null,
        sharper: sharperOff == null,
        upscaler: upscaler,
        driverScale: upscaler == null ? null : 3.7458,
        sharperOff: sharperOff,
        driverOff: driverOff,
      ),
      driver: driver,
    );

void main() {
  late PresentationContext context;
  var probes = 0;

  setUp(() async {
    context = await PresentationContext.create();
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
    MediaKitVideoPlayerController.pictureGpu = () async => PictureGpu.dedicated;
  });

  tearDown(() {
    desktopVideoAvailable = false;
    VideoPictureStore.forget();
    DriverUpscalingProbe.forget();
    DriverUpscalingProbe.runner = null;
    return context.dispose();
  });

  Future<Translations> translations(WidgetTester tester) async {
    await tester.pumpTestWidget(context, const SizedBox());
    return StaticTranslations.instance;
  }

  EnhanceEntryState sharper(
    Translations t, {
    EnhanceSystem system = _windows,
    VideoPictureSettings settings = const VideoPictureSettings(),
    PictureState? playing,
  }) => const SharperPictureEnhancement().state(t, EnhanceInputs(system: system, settings: settings, playing: playing));

  EnhanceEntryState driver(
    Translations t, {
    EnhanceSystem system = _windows,
    VideoPictureSettings settings = const VideoPictureSettings(),
    DriverProbeResult? probe = _accepted,
    bool asking = false,
    PictureState? playing,
  }) => const DriverUpscalingEnhancement().state(
    t,
    EnhanceInputs(system: system, settings: settings, probe: probe, asking: asking, playing: playing),
  );

  test('one list for the menus and the settings, in its order', () {
    expect(videoEnhancements.map((enhancement) => enhancement.id), ['sharper', 'driver']);
  });

  testWidgets('the sharper picture: on with its size, off, off by default, and why not', (tester) async {
    final t = await translations(tester);
    expect(
      sharper(t, playing: _playing()),
      const EnhanceEntryState(title: 'Sharper picture', on: true, line: 'On, drawn at 3200 × 1798'),
    );
    expect(sharper(t), const EnhanceEntryState(title: 'Sharper picture', on: true, line: 'On'));
    expect(
      sharper(t, settings: const VideoPictureSettings(sharper: false), playing: _playing()),
      const EnhanceEntryState(title: 'Sharper picture', line: 'Off'),
    );
    expect(
      sharper(t, system: const EnhanceSystem(windows: false)),
      const EnhanceEntryState(title: 'Sharper picture', line: 'Off by default on this computer'),
      reason: 'Linux and macOS: off until the user turns it on, who can; not a matter of the graphics chip there',
    );
    expect(
      sharper(t, playing: _playing(sharperOff: SharperOff.notLarger)),
      const EnhanceEntryState(
        title: 'Sharper picture',
        on: true,
        enabled: false,
        line: 'Not for this video: the video is not enlarged',
      ),
    );
    expect(sharper(t, playing: _playing(sharperOff: SharperOff.headset)).line, 'Not now: the headset shows the video');
    final software = sharper(t, system: const EnhanceSystem(windows: true, gpu: PictureGpu.software));
    expect(software.enabled, isFalse);
    expect(software.on, isFalse);
    expect(software.line, 'Not on this computer: a software renderer draws the videos');
    // mpv draws through a software OpenGL renderer while the card is a dedicated one: greyed, with the value the
    // settings page shows (the setting itself), not a value of its own
    final softwarePlan = sharper(t, playing: _playing(sharperOff: SharperOff.software));
    expect(softwarePlan.enabled, isFalse);
    expect(softwarePlan.on, isTrue, reason: 'on as the settings page shows it on this card');
    expect(softwarePlan.line, 'Not on this computer: a software renderer draws the videos');
    expect(
      sharper(
        t,
        settings: const VideoPictureSettings(sharper: false),
        playing: _playing(sharperOff: SharperOff.software),
      ).on,
      isFalse,
    );
  });

  testWidgets('the driver upscaling: named as the driver feature, and each state line', (tester) async {
    final t = await translations(tester);
    const nvidia = 'NVIDIA RTX Video Super Resolution';
    // Accepted by the driver for the video that plays
    expect(
      driver(t, playing: _playing(upscaler: DriverUpscaler.nvidia)),
      const EnhanceEntryState(title: nvidia, on: true, line: 'On, asked of the graphics driver'),
    );
    expect(
      driver(
        t,
        playing: _playing(
          upscaler: DriverUpscaler.nvidia,
          driver: const DriverSignal(DriverSignalKind.enabled, upscaler: DriverUpscaler.nvidia),
        ),
      ),
      const EnhanceEntryState(title: nvidia, on: true, line: 'On, accepted by the graphics driver'),
    );
    expect(
      driver(
        t,
        playing: _playing(
          driverOff: DriverOff.refused,
          driver: const DriverSignal(DriverSignalKind.refused, upscaler: DriverUpscaler.nvidia, reason: 'E_FAIL'),
        ),
      ),
      const EnhanceEntryState(
        title: nvidia,
        on: true,
        enabled: false,
        line: 'Off for this video, the graphics driver refused it (E_FAIL)',
      ),
    );
    expect(
      driver(
        t,
        playing: _playing(
          driverOff: DriverOff.refused,
          driver: const DriverSignal(DriverSignalKind.filterFailed, reason: 'vf'),
        ),
      ).line,
      'Off for this video, it could not be set up (the video player did not keep the filter)',
    );
    // Not for this video, not now: greyed with the reason
    for (final (off, line) in [
      (DriverOff.hdr, 'Not for this video: HDR video'),
      (DriverOff.decoding, 'Not for this video: the video is not decoded by the graphics card'),
      (DriverOff.sourceSize, 'Not for this video: only for videos of 144 to 1440 lines'),
      (DriverOff.notLarger, 'Not for this video: the video is not enlarged'),
      (DriverOff.headset, 'Not now: the headset shows the video'),
    ]) {
      expect(
        driver(t, playing: _playing(driverOff: off)),
        EnhanceEntryState(title: nvidia, on: true, enabled: false, line: line),
        reason: '$off',
      );
    }
    // Off by the user
    expect(
      driver(t, settings: const VideoPictureSettings(driverUpscaling: false), playing: _playing()),
      const EnhanceEntryState(title: nvidia, line: 'Off'),
    );
    // On by default, not asked yet; being asked
    expect(
      driver(t, probe: null),
      const EnhanceEntryState(
        title: 'Upscaling by the graphics driver',
        on: true,
        line: 'On, the graphics driver is asked at the first video it suits',
      ),
    );
    expect(
      driver(t, probe: null, playing: _playing(driverOff: DriverOff.notAsked)).line,
      'On, the graphics driver is asked at the first video it suits',
    );
    // The NVIDIA app's setting not read: the default line too, never "Not now"
    expect(
      driver(t, probe: null, playing: _playing(driverOff: DriverOff.vendorAppUnread)).line,
      'On, the graphics driver is asked at the first video it suits',
    );
    expect(
      driver(t, probe: null, asking: true),
      const EnhanceEntryState(
        title: 'Upscaling by the graphics driver',
        on: true,
        line: 'On, asking the graphics driver',
      ),
      reason: 'it can be turned off while the driver is asked',
    );
    // Turned off while the driver is asked (from the settings page, say): off at once, whatever the probe does
    expect(
      driver(t, probe: null, asking: true, settings: const VideoPictureSettings(driverUpscaling: false)),
      const EnhanceEntryState(title: 'Upscaling by the graphics driver', line: 'Off'),
    );
    // On by default with an NVIDIA card whose NVIDIA app does not show RTX Video Super Resolution as on
    expect(
      driver(t, playing: _playing(driverOff: DriverOff.vendorApp)),
      const EnhanceEntryState(
        title: nvidia,
        on: true,
        line: 'Not now: it needs RTX Video Super Resolution turned on in the NVIDIA app',
      ),
    );
    // An answer for another card or driver counts as none
    expect(
      driver(
        t,
        probe: const DriverProbeResult(key: 'other', reason: 'E_FAIL'),
      ).line,
      contains('first video'),
    );
  });

  testWidgets('the driver upscaling where it cannot work: not offered, no answer, no libmpv, not Windows', (
    tester,
  ) async {
    final t = await translations(tester);
    expect(
      driver(
        t,
        probe: const DriverProbeResult(key: 'card', reason: 'filter'),
      ),
      const EnhanceEntryState(
        title: 'Upscaling by the graphics driver',
        enabled: false,
        line:
            'Not on this computer: the graphics driver does not offer it (the video processor of Direct3D 11 is not '
            'available)',
      ),
    );
    expect(
      driver(
        t,
        probe: const DriverProbeResult(key: 'card', reason: DriverProbeReason.noAnswer),
      ),
      const EnhanceEntryState(
        title: 'Upscaling by the graphics driver',
        line: 'The graphics driver gave no answer this time (no answer from the driver). Turn it on to ask again.',
      ),
      reason: 'for this session only, turned on again to ask again',
    );
    // The last check did not finish (the app closed during it, or it took too long): not asked again by default,
    // the switch can be turned on to ask again
    expect(
      driver(
        t,
        probe: const DriverProbeResult(key: 'card', reason: DriverProbeReason.interrupted),
      ),
      const EnhanceEntryState(
        title: 'Upscaling by the graphics driver',
        line: 'The graphics driver gave no answer this time (the last check did not finish). Turn it on to ask again.',
      ),
    );
    final noPlayer = driver(t, system: const EnhanceSystem(windows: true, playerAvailable: false), probe: null);
    expect(noPlayer.enabled, isFalse);
    expect(noPlayer.line, 'Not on this computer: the graphics driver does not offer it (the check could not run)');
    expect(
      driver(t, system: const EnhanceSystem(windows: false)),
      const EnhanceEntryState(
        title: 'Upscaling by the graphics driver',
        hasSwitch: false,
        line: 'Upscaling by the graphics driver needs the graphics driver of Windows.',
      ),
    );
  });

  test('the views not enhanced yet: an AV2 companion as it plays', () {
    expect(notEnhancedYet(_playing(sharperOff: SharperOff.content)), isTrue);
    expect(notEnhancedYet(_playing()), isFalse);
    expect(notEnhancedYet(null), isFalse);
  });

  Future<void> pumpGroup(
    WidgetTester tester, {
    EnhanceView view = EnhanceView.video,
    EnhanceSystem system = _windows,
    ValueListenable<PictureState?>? playing,
    bool withSettings = false,
  }) async {
    await tester.pumpTestWidget(
      context,
      SingleChildScrollView(
        child: Column(
          children: [
            DesktopEnhanceGroup(view: view, system: () async => system, playing: playing ?? ValueNotifier(null)),
            if (withSettings) VideoPictureSetting(windows: system.windows, gpu: () async => system.gpu),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool menuSwitch(WidgetTester tester, String id) =>
      tester.widget<SwitchListTile>(find.byKey(Key('video_enhance_$id'))).value;
  bool settingsSwitch(WidgetTester tester, String key) => tester
      .widget<SwitchListTile>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(SwitchListTile)))
      .value;

  testWidgets('the menu and the settings page show one value, whichever turns it', (tester) async {
    VideoPictureStore.probe.value = _accepted;
    await pumpGroup(tester, withSettings: true);
    expect(menuSwitch(tester, 'sharper'), isTrue);
    expect(settingsSwitch(tester, 'video_picture_sharper'), isTrue);
    expect(menuSwitch(tester, 'driver'), isTrue);
    expect(settingsSwitch(tester, 'video_picture_driver'), isTrue);

    // Off from the menu
    await tester.tap(find.byKey(const Key('video_enhance_sharper')));
    await tester.tap(find.byKey(const Key('video_enhance_driver')));
    await tester.pumpAndSettle();
    expect(VideoPictureStore.settings.value, const VideoPictureSettings(sharper: false, driverUpscaling: false));
    expect(settingsSwitch(tester, 'video_picture_sharper'), isFalse);
    expect(settingsSwitch(tester, 'video_picture_driver'), isFalse);
    expect(find.byKey(const Key('video_enhance_driver_line')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('video_enhance_driver_line'))).data, 'Off');

    // On from the settings page: the menu follows
    await tester.tap(find.byKey(const Key('video_picture_sharper')));
    await tester.tap(find.byKey(const Key('video_picture_driver')));
    await tester.pumpAndSettle();
    expect(menuSwitch(tester, 'sharper'), isTrue);
    expect(menuSwitch(tester, 'driver'), isTrue);
    expect(probes, 0, reason: 'the answer of this card was known');
  });

  testWidgets('turned on in the menu with nothing known: the driver asked once, as from the settings', (tester) async {
    final answer = Completer<DriverProbeResult>();
    DriverUpscalingProbe.runner = (key) {
      probes++;
      return answer.future;
    };
    VideoPictureStore.settings.value = const VideoPictureSettings(driverUpscaling: false);
    await pumpGroup(tester);
    expect(menuSwitch(tester, 'driver'), isFalse);
    await tester.tap(find.byKey(const Key('video_enhance_driver')));
    await tester.pump();
    expect(probes, 1);
    expect(
      tester.widget<Text>(find.byKey(const Key('video_enhance_driver_line'))).data,
      'On, asking the graphics driver',
    );
    answer.complete(const DriverProbeResult(key: 'card', upscaler: DriverUpscaler.nvidia));
    await tester.pumpAndSettle();
    expect(VideoPictureStore.settings.value.driverUpscaling, isTrue);
    expect(menuSwitch(tester, 'driver'), isTrue);
    expect(find.text('NVIDIA RTX Video Super Resolution'), findsOneWidget);
  });

  testWidgets('turned on in the menu, then off while the driver is asked: the off stays when the driver answers', (
    tester,
  ) async {
    final answer = Completer<DriverProbeResult>();
    DriverUpscalingProbe.runner = (key) {
      probes++;
      return answer.future;
    };
    VideoPictureStore.settings.value = const VideoPictureSettings(driverUpscaling: false);
    await pumpGroup(tester);
    await tester.tap(find.byKey(const Key('video_enhance_driver')));
    await tester.pump();
    expect(probes, 1);
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('video_enhance_driver'))).onChanged, isNotNull);
    await tester.tap(find.byKey(const Key('video_enhance_driver')));
    await tester.pump();
    expect(VideoPictureStore.settings.value.driverUpscaling, isFalse);
    answer.complete(const DriverProbeResult(key: 'card', upscaler: DriverUpscaler.nvidia));
    await tester.pumpAndSettle();
    expect(VideoPictureStore.settings.value.driverUpscaling, isFalse, reason: "the user's last word");
    expect(menuSwitch(tester, 'driver'), isFalse);
    expect(tester.widget<Text>(find.byKey(const Key('video_enhance_driver_line'))).data, 'Off');
  });

  testWidgets('a later technology with a setting of its own: one more entry, the group follows its own notifier', (
    tester,
  ) async {
    final later = _LaterEnhancement();
    await tester.pumpTestWidget(
      context,
      DesktopEnhanceGroup(
        system: () async => _windows,
        playing: ValueNotifier(null),
        enhancements: [const SharperPictureEnhancement(), later],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Frame generation'), findsOneWidget);
    expect(menuSwitch(tester, 'later'), isFalse);
    later.setting.value = true;
    await tester.pump();
    expect(menuSwitch(tester, 'later'), isTrue, reason: 'its own notifier, which the group knew nothing of');
    await tester.tap(find.byKey(const Key('video_enhance_later')));
    await tester.pump();
    expect(later.setting.value, isFalse);
    expect(tester.widget<Text>(find.byKey(const Key('video_enhance_later_line'))).data, 'Off');
  });

  testWidgets('the group follows the video that plays: its lines change as the picture does', (tester) async {
    VideoPictureStore.probe.value = _accepted;
    final playing = ValueNotifier<PictureState?>(_playing(upscaler: DriverUpscaler.nvidia));
    await pumpGroup(tester, playing: playing);
    String line(String id) => tester.widget<Text>(find.byKey(Key('video_enhance_${id}_line'))).data!;
    expect(line('sharper'), 'On, drawn at 3200 × 1798');
    expect(line('driver'), 'On, asked of the graphics driver');
    playing.value = _playing(
      upscaler: DriverUpscaler.nvidia,
      driver: const DriverSignal(DriverSignalKind.enabled, upscaler: DriverUpscaler.nvidia),
    );
    await tester.pump();
    expect(line('driver'), 'On, accepted by the graphics driver');
    // An AV2 companion: not enhanced yet, no switch
    playing.value = _playing(sharperOff: SharperOff.content, driverOff: DriverOff.content);
    await tester.pump();
    expect(find.byKey(const Key('video_enhance_not_yet')), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
  });

  testWidgets('360°, Spatial 2.5D, camera views: one line, no switch', (tester) async {
    await pumpGroup(tester, view: EnhanceView.notYet);
    expect(find.text('Enhance'), findsOneWidget);
    expect(find.text('360°, Spatial 2.5D, AV2 and camera views are not enhanced yet.'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
  });

  // Tester of issue 26 (store/m2/release-57/video-viewer.md item 3): the 360° view fell to the flat frame after Enhance.
  // The group says when it opened and closed, which the 360° player's line of a fall to flat repeats.
  testWidgets('the group says when it opened and closed, for the line of a 360° view that falls to flat', (
    tester,
  ) async {
    forgetEnhanceGroupActivity();
    var now = DateTime(2026, 12, 18, 10);
    enhanceGroupClock = () => now;
    addTearDown(() {
      enhanceGroupClock = DateTime.now;
      forgetEnhanceGroupActivity();
    });
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    addTearDown(() => Logger.root.level = level);
    final lines = <String>[];
    final subscription = Logger.root.onRecord
        .where((record) => record.loggerName == 'DesktopEnhanceGroup' && record.level == Level.FINE)
        .listen((record) => lines.add(record.message));
    addTearDown(subscription.cancel);

    expect(enhanceGroupActivity(), 'the Enhance group not opened');
    await pumpGroup(tester, view: EnhanceView.notYet);
    now = now.add(const Duration(milliseconds: 1200));
    expect(enhanceGroupActivity(), 'the Enhance group open for 1200 ms');
    await tester.pumpWidget(const SizedBox());
    now = now.add(const Duration(milliseconds: 300));
    expect(enhanceGroupActivity(), 'the Enhance group closed 300 ms ago');
    expect(lines, ['The Enhance group opened (notYet)', 'The Enhance group closed (notYet) after 1200 ms']);
  });

  testWidgets('Linux and macOS: the sharper picture switch, one line for the driver upscaling', (tester) async {
    await pumpGroup(tester, system: const EnhanceSystem(windows: false));
    expect(find.byType(SwitchListTile), findsOneWidget);
    expect(find.text('Upscaling by the graphics driver needs the graphics driver of Windows.'), findsOneWidget);
    expect(probes, 0);
  });

  testWidgets('in a popup menu (the video page of the shares): switches turn without closing it', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await tester.pumpTestWidget(
        context,
        Center(
          child: PopupMenuButton<void>(
            key: const Key('menu'),
            itemBuilder: (context) => [
              const PopupMenuItem<void>(child: Text('Upload')),
              ...desktopEnhancePopupEntries<void>(isVideo: true, tv: false),
            ],
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('menu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('video_enhance_group')), findsOneWidget);
      expect(find.byType(PopupMenuDivider), findsOneWidget);
      await tester.tap(find.byKey(const Key('video_enhance_sharper')));
      await tester.pumpAndSettle();
      expect(VideoPictureStore.settings.value.sharper, isNotNull);
      expect(find.byKey(const Key('video_enhance_group')), findsOneWidget, reason: 'the menu stays open');
      expect(desktopEnhancePopupEntries<void>(isVideo: false, tv: false), isEmpty, reason: 'a photo');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

/// A technology of a later lot, with its own setting
class _LaterEnhancement extends VideoEnhancement {
  final setting = ValueNotifier(false);

  @override
  String get id => 'later';

  @override
  List<Listenable> get sources => [setting];

  @override
  EnhanceEntryState state(Translations t, EnhanceInputs inputs) => EnhanceEntryState(
    title: 'Frame generation',
    on: setting.value,
    line: setting.value ? t.video_enhance_on : t.video_enhance_off,
  );

  @override
  Future<void> turn(bool on, EnhanceSystem system) async => setting.value = on;
}
