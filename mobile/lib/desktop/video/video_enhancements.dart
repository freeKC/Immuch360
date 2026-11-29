// The enhancement technologies of the videos on the computers, in one list ([videoEnhancements]) that both the Enhance
// group of the viewers' menus (desktop_enhance_menu.dart) and the settings page (video_picture_setting.dart) read:
// lot 2 of the video enhancement (store/m2/video-enhance-2026-11-28/lot2-menu-2026-11-29.md). The owner asked on
// 29 November 2026 that every technology the project validates has its switch in the menu at the top right of the
// viewer while a video plays, not only in the settings. A later technology (frame generation, SDR to HDR) is one more
// [VideoEnhancement] in the list, with the notifiers of its own setting in [VideoEnhancement.sources] and its state
// read from them; the menus do not change (the group listens to the sources of every entry).
//
// Each entry gives, for this computer and the video that plays, a switch (its value is the setting as it applies here,
// the one the settings page shows), whether it can be used now, and one short line: on and what it does for this
// video, off, or why not (not for this video, not now, not on this computer). A switch turned in the menu writes the
// same setting as the settings page (VideoPictureStore), and the controller of the video that plays follows it at
// once (MediaKitVideoPlayerController.setPictureView): mpv's options change on the player that plays, without a new
// open and without a seek, so the position and the pause stay as they are.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:immich_mobile/desktop/video/desktop_video_decoding_tile.dart';
import 'package:immich_mobile/desktop/video/driver_upscaling_probe.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:logging/logging.dart';

final _log = Logger('VideoEnhancements');

/// What the computer is, for the entries
@immutable
class EnhanceSystem {
  const EnhanceSystem({
    required this.windows,
    this.gpu = PictureGpu.unknown,
    this.cardKey,
    this.playerAvailable = true,
  });

  /// Running on Windows, the only system whose libmpv has d3d11vpp
  final bool windows;

  /// The kind of graphics card the videos are drawn with
  final PictureGpu gpu;

  /// The card in use as the driver's answer is kept for (gpuKeyOf), null while not read
  final String? cardKey;

  /// Whether libmpv loaded (desktopVideoAvailable): without it no player can ask the driver
  final bool playerAvailable;
}

/// What the entries read now
@immutable
class EnhanceInputs {
  const EnhanceInputs({required this.system, required this.settings, this.probe, this.asking = false, this.playing});

  final EnhanceSystem system;
  final VideoPictureSettings settings;

  /// The driver's answer the app knows (VideoPictureStore.probe), for any card
  final DriverProbeResult? probe;

  /// The driver is being asked now (DriverUpscalingProbe.running)
  final bool asking;

  /// The picture of the video that plays now (MediaKitVideoPlayerController.picture), null while none
  final PictureState? playing;

  /// The driver's answer for the card in use, null while none is known (never asked, or asked for another card or
  /// driver); without libmpv, a failure the user is told
  DriverProbeResult? get offer {
    if (!system.playerAvailable) {
      return const DriverProbeResult(key: '', reason: DriverProbeReason.failed);
    }
    final known = probe;
    return known != null && known.key == system.cardKey ? known : null;
  }
}

/// One line of the Enhance group: a switch with its name and one short state line
@immutable
class EnhanceEntryState {
  const EnhanceEntryState({
    required this.title,
    required this.line,
    this.on = false,
    this.enabled = true,
    this.hasSwitch = true,
  });

  final String title;

  /// On, what it does for this video, off, or why not
  final String line;

  /// The switch's value: the setting as it applies on this computer
  final bool on;

  /// Whether the switch can be turned now; false shows it greyed, with the reason in [line]
  final bool enabled;

  /// False where the technology does not exist at all on this system: [line] alone says so
  final bool hasSwitch;

  @override
  bool operator ==(Object other) =>
      other is EnhanceEntryState &&
      other.title == title &&
      other.line == line &&
      other.on == on &&
      other.enabled == enabled &&
      other.hasSwitch == hasSwitch;

  @override
  int get hashCode => Object.hash(title, line, on, enabled, hasSwitch);

  @override
  String toString() =>
      'EnhanceEntryState($title: ${hasSwitch ? (on ? 'on' : 'off') : 'no switch'}'
      '${enabled ? '' : ', disabled'}, $line)';
}

/// One enhancement technology of the videos
abstract class VideoEnhancement {
  const VideoEnhancement();

  /// Its name in keys and logs
  String get id;

  /// What its state is read from besides the video that plays: the group shows it again when one of them changes
  List<Listenable> get sources;

  /// What the group shows of it now
  EnhanceEntryState state(Translations t, EnhanceInputs inputs);

  /// The user turned it [on] (or off): the same setting as the settings page's
  Future<void> turn(bool on, EnhanceSystem system);
}

/// Every technology of the group, in its order
const videoEnhancements = <VideoEnhancement>[SharperPictureEnhancement(), DriverUpscalingEnhancement()];

/// Whether the sharper picture's switch is on: the settings page and the menu show this one value
bool sharperSwitchOn(VideoPictureSettings settings, PictureGpu gpu) =>
    gpu != PictureGpu.software && settings.sharperOn(gpu);

/// Whether the driver upscaling's switch is on, [offer] being the driver's answer for the card in use (null while not
/// asked): wanted, and not refused by the driver. The settings page and the menu show this one value.
bool driverSwitchOn(VideoPictureSettings settings, DriverProbeResult? offer) =>
    settings.driverOn && (offer == null || offer.offered);

/// The user turns the driver upscaling [on] or off, from the menu or the settings page. Off is kept as the user's
/// choice and never overridden. On asks the driver first when its answer is not known for this card (or was an answer
/// for that time only): accepted, it stays on as the user's choice; refused or unanswered, the setting goes back to
/// its default (which follows a new driver), and the answer says why.
Future<void> turnDriverUpscaling(bool on, {required bool windows}) async {
  // The last turn wins: an off chosen while a turn on waits for the driver is not undone by its answer
  final turn = ++_driverTurns;
  if (!on) {
    await VideoPictureStore.setDriverUpscaling(false);
    return;
  }
  await VideoPictureStore.load();
  // Wanted from now: the default (on) while the driver is asked, so that the menu and the settings page say so and an
  // off chosen meanwhile is the user's last word; the answer then makes it the user's own on, or leaves the default
  if (VideoPictureStore.settings.value.driverUpscaling == false) {
    await VideoPictureStore.setDriverUpscaling(null);
  }
  String? key;
  try {
    key = await DriverUpscalingProbe.cardKey();
  } catch (_) {
    key = null;
  }
  final known = VideoPictureStore.probe.value;
  var offered = known != null && known.key == key && known.offered;
  if (!offered) {
    final answer = await DriverUpscalingProbe.ensure(windows: windows, retry: true);
    offered = answer?.offered ?? false;
    if (answer == null) {
      // The probe itself failed: said so, and asked again at the next turn on
      VideoPictureStore.probe.value = DriverProbeResult(key: key ?? '', reason: DriverProbeReason.failed);
    }
  }
  if (turn != _driverTurns) {
    return;
  }
  await VideoPictureStore.setDriverUpscaling(offered ? true : null);
}

var _driverTurns = 0;

/// "Sharper picture", on every computer (video_picture.dart)
class SharperPictureEnhancement extends VideoEnhancement {
  const SharperPictureEnhancement();

  @override
  String get id => 'sharper';

  @override
  List<Listenable> get sources => [VideoPictureStore.settings];

  @override
  EnhanceEntryState state(Translations t, EnhanceInputs inputs) {
    final title = t.video_picture_sharper_title;
    final plan = inputs.playing?.plan;
    if (inputs.system.gpu == PictureGpu.software || plan?.sharperOff == SharperOff.software) {
      // The value the settings page shows, greyed with the reason
      return EnhanceEntryState(
        title: title,
        on: sharperSwitchOn(inputs.settings, inputs.system.gpu),
        enabled: false,
        line: t.video_enhance_not_here(reason: t.video_enhance_reason_software),
      );
    }
    final on = sharperSwitchOn(inputs.settings, inputs.system.gpu);
    if (!on) {
      return EnhanceEntryState(
        title: title,
        line: inputs.settings.sharper == null ? t.video_enhance_off_default : t.video_enhance_off,
      );
    }
    final texture = plan?.texture;
    final line = switch (plan?.sharperOff) {
      null when texture != null && plan!.sharper => t.video_enhance_sharper_on(
        width: '${texture.width}',
        height: '${texture.height}',
      ),
      SharperOff.notLarger => t.video_enhance_not_for_video(reason: t.video_picture_off_not_larger),
      SharperOff.headset => t.video_enhance_not_now(reason: t.video_picture_off_headset),
      _ => null,
    };
    return EnhanceEntryState(
      title: title,
      on: true,
      enabled: switch (plan?.sharperOff) {
        SharperOff.notLarger || SharperOff.headset => false,
        _ => true,
      },
      line: line ?? t.video_enhance_on,
    );
  }

  @override
  Future<void> turn(bool on, EnhanceSystem system) => VideoPictureStore.setSharper(on);
}

/// "Upscaling by the graphics driver", on Windows only (video_picture.dart, driver_upscaling_probe.dart)
class DriverUpscalingEnhancement extends VideoEnhancement {
  const DriverUpscalingEnhancement();

  @override
  String get id => 'driver';

  @override
  List<Listenable> get sources => [VideoPictureStore.settings, VideoPictureStore.probe, DriverUpscalingProbe.running];

  @override
  EnhanceEntryState state(Translations t, EnhanceInputs inputs) {
    if (!inputs.system.windows) {
      return EnhanceEntryState(
        title: t.video_picture_driver_title,
        hasSwitch: false,
        line: t.video_enhance_windows_only,
      );
    }
    final settings = inputs.settings;
    final offer = inputs.offer;
    final accepted = offer?.upscaler;
    // Named as the driver's feature it is, once the driver said which
    final title = accepted == null ? t.video_picture_driver_title : driverUpscalerName(accepted);
    final reason = driverProbeReasonText(t, offer?.reason);
    if (offer != null && (offer.refusedForGood || (!offer.offered && !inputs.system.playerAvailable))) {
      return EnhanceEntryState(
        title: title,
        enabled: false,
        line: t.video_enhance_not_here(reason: t.video_enhance_reason_not_offered(reason: reason)),
      );
    }
    if (!settings.driverOn) {
      return EnhanceEntryState(title: title, line: t.video_enhance_off);
    }
    // Asked now: by a turn on of the menu or of the settings page (before the setting is written), or at the first
    // video it suits while not set; it can still be turned off meanwhile
    if (inputs.asking) {
      return EnhanceEntryState(title: title, on: true, line: t.video_enhance_asking);
    }
    if (offer != null && !offer.offered) {
      // No answer that time: off for this session, turned on again to ask again
      return EnhanceEntryState(
        title: title,
        line: t.video_picture_driver_no_answer(reason: reason),
      );
    }
    final plan = inputs.playing?.plan;
    final signal = inputs.playing?.driver;
    String offLine(DriverSignal signal) => signal.kind == DriverSignalKind.refused
        ? t.video_enhance_refused(reason: driverProbeReasonText(t, signal.reason))
        : t.video_enhance_not_set_up(reason: driverProbeReasonText(t, signal.reason));
    if (plan != null && plan.upscaler != null) {
      return EnhanceEntryState(
        title: driverUpscalerName(plan.upscaler!),
        on: true,
        line: switch (signal?.kind) {
          null => t.video_enhance_asked,
          DriverSignalKind.enabled => t.video_enhance_accepted,
          DriverSignalKind.refused || DriverSignalKind.filterFailed => offLine(signal!),
        },
      );
    }
    if (plan?.driverOff == DriverOff.refused && signal != null && signal.kind != DriverSignalKind.enabled) {
      return EnhanceEntryState(title: title, on: true, enabled: false, line: offLine(signal));
    }
    final notFor = switch (plan?.driverOff) {
      DriverOff.hdr => t.video_picture_off_hdr,
      DriverOff.decoding => t.video_picture_off_decoding,
      DriverOff.sourceSize => t.video_picture_off_size,
      DriverOff.notLarger => t.video_picture_off_not_larger,
      _ => null,
    };
    if (notFor != null) {
      return EnhanceEntryState(
        title: title,
        on: true,
        enabled: false,
        line: t.video_enhance_not_for_video(reason: notFor),
      );
    }
    if (plan?.driverOff == DriverOff.vendorApp) {
      // On by default, waiting for RTX Video Super Resolution in the NVIDIA app: the user may still turn it off, or
      // off and on again to have it as their own choice
      return EnhanceEntryState(
        title: title,
        on: true,
        line: t.video_enhance_not_now(reason: t.video_picture_off_nvidia_app),
      );
    }
    if (plan?.driverOff == DriverOff.headset) {
      return EnhanceEntryState(
        title: title,
        on: true,
        enabled: false,
        line: t.video_enhance_not_now(reason: t.video_picture_off_headset),
      );
    }
    return EnhanceEntryState(
      title: title,
      on: true,
      line: offer == null ? t.video_enhance_driver_default : t.video_enhance_on,
    );
  }

  @override
  Future<void> turn(bool on, EnhanceSystem system) => turnDriverUpscaling(on, windows: system.windows);
}

/// The states of [enhancements] for [inputs], in their order
List<(VideoEnhancement, EnhanceEntryState)> enhanceStates(
  Translations t,
  EnhanceInputs inputs, [
  List<VideoEnhancement> enhancements = videoEnhancements,
]) => [for (final enhancement in enhancements) (enhancement, enhancement.state(t, inputs))];

/// Whether the video that plays is one of the views not enhanced yet: the picture of an AV2 companion (its plan says
/// another content than a flat video)
bool notEnhancedYet(PictureState? playing) => playing?.plan.sharperOff == SharperOff.content;

/// Turns [enhancement] as the user asked
Future<void> turnEnhancement(VideoEnhancement enhancement, bool on, EnhanceSystem system) async {
  _log.info('${enhancement.id} turned ${on ? 'on' : 'off'}');
  try {
    await enhancement.turn(on, system);
  } catch (error, stackTrace) {
    _log.warning('${enhancement.id} could not be turned ${on ? 'on' : 'off'}', error, stackTrace);
  }
}
