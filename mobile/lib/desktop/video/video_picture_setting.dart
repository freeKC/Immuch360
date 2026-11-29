// "Sharper picture" and "Upscaling by the graphics driver" in the settings of the videos on the computers
// (video_picture.dart). The first on every computer: on by default only with a graphics card of 4 GB or more of its
// own (sharperByDefault, Windows), off by default elsewhere, the switch showing what applies on this computer. The
// second on Windows only, off by default, and asked of the graphics driver only when the user turns it on
// (driver_upscaling_probe.dart, in the app's process): until then nothing is asked of the driver. Turned on, the
// driver is asked; if it accepts, the switch stays on with the line that names the driver's feature and, for
// NVIDIA's, that it must also be turned on in the NVIDIA app; if it refuses for good, the switch goes and the line
// says the driver does not offer it, and why; if it gave no answer that time, the switch goes back off with that
// reason and can be turned on again to ask again. On Linux and macOS one line says it needs the graphics driver of
// Windows.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:immich_mobile/desktop/video/desktop_video_decoding_tile.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/driver_upscaling_probe.dart';
import 'package:immich_mobile/desktop/video/media_kit_controller_adapter.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/extensions/theme_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_ui/immich_ui.dart';

class VideoPictureSetting extends StatefulWidget {
  const VideoPictureSetting({super.key, this.windows, this.gpu});

  /// Whether the computer runs Windows; by default the platform's
  final bool? windows;

  /// The kind of graphics card the videos are drawn with; by default the one the video players plan for
  final Future<PictureGpu> Function()? gpu;

  @override
  State<VideoPictureSetting> createState() => _VideoPictureSettingState();
}

class _VideoPictureSettingState extends State<VideoPictureSetting> {
  final _sharper = ValueNotifier(false);
  final _driver = ValueNotifier(VideoPictureStore.settings.value.driverUpscaling);
  late final bool _windows = widget.windows ?? CurrentPlatform.isWindows;

  /// The card the sharper picture's default is for, unknown until read
  PictureGpu _gpu = PictureGpu.unknown;

  /// The key of the card in use (gpuKeyOf), null until read or where it cannot be read
  String? _cardKey;

  /// The driver is being asked now
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    VideoPictureStore.settings.addListener(_onSettings);
    VideoPictureStore.probe.addListener(_onSettings);
    unawaited(_load());
  }

  Future<void> _load() async {
    await VideoPictureStore.load();
    try {
      _gpu = await (widget.gpu ?? MediaKitVideoPlayerController.pictureGpuInUse)();
    } catch (_) {
      _gpu = PictureGpu.unknown;
    }
    if (_windows && desktopVideoAvailable) {
      try {
        _cardKey = await DriverUpscalingProbe.cardKey();
      } catch (_) {
        _cardKey = null;
      }
    }
    _onSettings();
  }

  /// What is known of the driver's upscaling for the card in use, without asking the driver: null while nothing is
  /// (never asked, or asked for another card or driver)
  DriverProbeResult? get _offer {
    if (!desktopVideoAvailable) {
      // Without libmpv (a DLL that did not load) no player can ask the driver: not offered, said so
      return const DriverProbeResult(key: '', reason: DriverProbeReason.failed);
    }
    final known = VideoPictureStore.probe.value;
    return known != null && known.key == _cardKey ? known : null;
  }

  void _onSettings() {
    if (!mounted) {
      return;
    }
    // SettingsSwitchListTile reads its notifier when it is built, without listening to it
    setState(() {
      _sharper.value = VideoPictureStore.settings.value.sharperOn(_gpu);
      _driver.value = VideoPictureStore.settings.value.driverUpscaling && (_offer?.offered ?? false);
    });
  }

  Future<void> _onDriver(bool on) async {
    if (!on) {
      await VideoPictureStore.setDriverUpscaling(false);
      return;
    }
    var offered = _offer?.offered ?? false;
    if (!offered) {
      setState(() => _asking = true);
      final answer = await DriverUpscalingProbe.ensure(windows: _windows, retry: true);
      offered = answer?.offered ?? false;
      _cardKey ??= answer?.key;
      if (answer == null) {
        // The probe itself failed: said so, and asked again at the next turn on
        VideoPictureStore.probe.value = DriverProbeResult(key: _cardKey ?? '', reason: DriverProbeReason.failed);
      }
      if (mounted) {
        setState(() => _asking = false);
      }
    }
    await VideoPictureStore.setDriverUpscaling(offered);
    _onSettings();
  }

  @override
  void dispose() {
    VideoPictureStore.settings.removeListener(_onSettings);
    VideoPictureStore.probe.removeListener(_onSettings);
    _sharper.dispose();
    _driver.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final secondary = context.textTheme.bodyMedium?.copyWith(color: context.colorScheme.onSurfaceSecondary);
    Widget line(String text, Key key) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Text(text, key: key, style: secondary),
    );
    final offer = _offer;
    final upscaler = offer?.upscaler;
    return Column(
      key: const Key('video_picture_setting'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsSwitchListTile(
          key: const Key('video_picture_sharper'),
          valueNotifier: _sharper,
          title: t.video_picture_sharper_title,
          subtitle: t.video_picture_sharper_subtitle,
          onChanged: (on) {
            setState(() {});
            unawaited(VideoPictureStore.setSharper(on));
          },
        ),
        if (!_windows)
          line(t.video_picture_driver_windows_only, const Key('video_picture_driver_windows_only'))
        else if (_asking)
          line(t.video_picture_driver_checking, const Key('video_picture_driver_checking'))
        else if (offer != null && !offer.offered && (offer.lasting || !desktopVideoAvailable))
          line(
            t.video_picture_driver_not_offered(reason: driverProbeReasonText(t, offer.reason)),
            const Key('video_picture_driver_not_offered'),
          )
        else ...[
          SettingsSwitchListTile(
            key: const Key('video_picture_driver'),
            valueNotifier: _driver,
            title: t.video_picture_driver_title,
            subtitle: switch (upscaler) {
              DriverUpscaler.nvidia => t.video_picture_driver_nvidia,
              DriverUpscaler.intel => t.video_picture_driver_intel,
              null => t.video_picture_driver_ask,
            },
            onChanged: (on) {
              setState(() {});
              unawaited(_onDriver(on));
            },
          ),
          if (offer != null && !offer.offered)
            line(
              t.video_picture_driver_no_answer(reason: driverProbeReasonText(t, offer.reason)),
              const Key('video_picture_driver_no_answer'),
            ),
        ],
      ],
    );
  }
}
