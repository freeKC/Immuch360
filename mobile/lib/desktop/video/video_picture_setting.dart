// "Sharper picture" and "Upscaling by the graphics driver" in the settings of the videos on the computers
// (video_picture.dart). The first on every computer, on by default. The second on Windows only, and only once mpv said
// the graphics driver of this computer accepts it (driver_upscaling_probe.dart, run when this page shows it and nothing
// is kept for the card in use): its switch, off by default, with the line that names the driver's feature and, for
// NVIDIA's, that it must also be turned on in the NVIDIA app; otherwise the line that says the driver does not offer
// it, and why. On Linux and macOS one line says it needs the graphics driver of Windows.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:immich_mobile/desktop/video/desktop_video_decoding_tile.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/driver_upscaling_probe.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/extensions/theme_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_ui/immich_ui.dart';

class VideoPictureSetting extends StatefulWidget {
  const VideoPictureSetting({super.key, this.windows});

  /// Whether the computer runs Windows; by default the platform's
  final bool? windows;

  @override
  State<VideoPictureSetting> createState() => _VideoPictureSettingState();
}

class _VideoPictureSettingState extends State<VideoPictureSetting> {
  final _sharper = ValueNotifier(VideoPictureStore.settings.value.sharper);
  final _driver = ValueNotifier(VideoPictureStore.settings.value.driverUpscaling);
  late final bool _windows = widget.windows ?? CurrentPlatform.isWindows;

  /// The probe's answer for the card in use, null while it is asked
  DriverProbeResult? _offer;
  bool _asked = false;

  @override
  void initState() {
    super.initState();
    VideoPictureStore.settings.addListener(_onSettings);
    unawaited(_load());
  }

  Future<void> _load() async {
    await VideoPictureStore.load();
    _onSettings();
    if (!_windows) {
      return;
    }
    // Without libmpv (a DLL that did not load) no player can ask the driver: not offered, said so
    final offer = desktopVideoAvailable
        ? await DriverUpscalingProbe.ensure(windows: _windows)
        : const DriverProbeResult(key: '', reason: DriverProbeReason.failed);
    if (mounted) {
      setState(() {
        _offer = offer;
        _asked = true;
      });
    }
  }

  void _onSettings() {
    if (!mounted) {
      return;
    }
    // SettingsSwitchListTile reads its notifier when it is built, without listening to it
    setState(() {
      _sharper.value = VideoPictureStore.settings.value.sharper;
      _driver.value = VideoPictureStore.settings.value.driverUpscaling;
    });
  }

  @override
  void dispose() {
    VideoPictureStore.settings.removeListener(_onSettings);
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
        else if (!_asked)
          line(t.video_picture_driver_checking, const Key('video_picture_driver_checking'))
        else if (upscaler == null)
          line(
            t.video_picture_driver_not_offered(reason: driverProbeReasonText(t, offer?.reason)),
            const Key('video_picture_driver_not_offered'),
          )
        else
          SettingsSwitchListTile(
            key: const Key('video_picture_driver'),
            valueNotifier: _driver,
            title: t.video_picture_driver_title,
            subtitle: switch (upscaler) {
              DriverUpscaler.nvidia => t.video_picture_driver_nvidia,
              DriverUpscaler.intel => t.video_picture_driver_intel,
            },
            onChanged: (on) {
              setState(() {});
              unawaited(VideoPictureStore.setDriverUpscaling(on));
            },
          ),
      ],
    );
  }
}
