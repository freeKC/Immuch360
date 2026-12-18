// "Video decoding" in the details of a video on the computers, in the style of the Video source line: how mpv decodes
// the video playing in the viewer (its own decoder, with a copy, or the processor) and on which graphics card, and,
// when the app runs on the power saving card of a computer that has a high performance one, where Windows chooses the
// card for a 4K or 8K video to play smoothly (video_gpu.dart). While the server's copy of a video plays because its
// original is beyond this computer, that advice is about the original: on the high performance card, the original
// would play. Nothing on the phones, nor while no video plays here: one video plays at a time on the computers
// (activeDesktopVideo), the one of the page on screen.
//
// An AV2 video is decoded by the processor with the AV2 decoder, not by mpv (store/m2/av2-2026-11-02/
// plan-2026-11-02.md, section 1.4): its line says how fast this computer decodes it against the frame rate it needs,
// from the stat lines of the decoder (activeAv2Decoding), as it plays, and a processor without AVX2 is said.
//
// Below, "Picture" (video_picture.dart): whether the sharper picture draws the video and at which size, and on Windows
// whether the graphics driver's upscaling was asked, accepted or refused, or why it is off.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/desktop/video/av2_decoding.dart';
import 'package:immich_mobile/desktop/video/desktop_player.dart';
import 'package:immich_mobile/desktop/video/gpu_decoders.dart';
import 'package:immich_mobile/desktop/video/media_kit_controller_adapter.dart';
import 'package:immich_mobile/desktop/video/video_gpu.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/services/video_source_policy.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/theme_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/sheet_tile.widget.dart';
import 'package:immich_mobile/providers/asset_viewer/video_source.provider.dart';
import 'package:immuch_desktop_video/immuch_desktop_video.dart';

/// How a video plays: mpv's hwdec-current and the size of its frames (MediaKitVideoPlayerController.decoding)
typedef VideoDecoding = ({String? hwdec, VideoFrameSize? size});

const _separator = '  •  ';

/// NVIDIA's PCI vendor id: the card of mpv's CUDA decoders
const _nvidia = 0x10DE;

/// The card that decodes with [hwdec] on [machine]: NVIDIA's for mpv's CUDA decoders, which reach it whichever card
/// the app runs on, else the card in use
GpuAdapter? _decodingCard(String hwdec, VideoMachine machine) {
  if (hwdec.startsWith('nvdec') || hwdec.startsWith('cuda')) {
    for (final gpu in machine.gpus?.adapters ?? const <GpuAdapter>[]) {
      if (gpu.vendorId == _nvidia && !gpu.software) {
        return gpu;
      }
    }
  }
  return machine.inUse;
}

/// The frame of the original of a server video while the server's copy plays in its place because the original is
/// beyond this computer ([chosen], what the player chose: the copy, with the notice that it switched, which holds the
/// original's size as its probe read it); null while the original plays, and when the settings or the user chose the
/// copy, since another card would not play the original then
VideoFrameSize? originalInPlaceOfCopy(ChosenVideoSource? chosen) {
  final notice = chosen?.notice;
  return chosen?.kind == VideoSourceKind.transcoded && notice != null && notice.kind == VideoSourceNoticeKind.switched
      ? (width: notice.width, height: notice.height)
      : null;
}

/// The lines of the tile: how [decoding] decodes on [machine], and what to do when another card suits it better, for
/// the [original] while the server's copy plays in its place (never larger than its original), else for the frame that
/// plays; null while mpv has not said how it decodes
({String decoder, String? advice})? videoDecodingLines(
  Translations t,
  VideoDecoding decoding,
  VideoMachine machine, {
  VideoFrameSize? original,
}) {
  final hwdec = decoding.hwdec?.trim() ?? '';
  final kind = videoDecodingKind(hwdec);
  if (kind == null) {
    return null;
  }
  final String decoder;
  if (kind == VideoDecodingKind.software) {
    decoder = t.video_decoding_software;
  } else {
    final card = _decodingCard(hwdec, machine);
    decoder = [
      card == null ? t.video_decoding_hardware_unknown : t.video_decoding_hardware(gpu: card.name),
      if (kind == VideoDecodingKind.hardwareCopy) t.video_decoding_copied,
      hwdec,
    ].join(_separator);
  }
  final size = original ?? decoding.size;
  final choice = size == null ? null : chooseVideoGpu(machine, width: size.width, height: size.height);
  final better = choice?.advice == VideoGpuAdvice.useHighPerformanceCard ? choice?.card : null;
  return (decoder: decoder, advice: better == null ? null : t.video_decoding_use_high_performance(gpu: better.name));
}

/// The lines of the tile for an AV2 video that decodes as [stats] say, in [locale]: how fast this computer decodes it
/// against what it needs (measuring until the decoder timed a run of frames), and a processor without AVX2
({String decoder, String? advice}) av2DecodingLines(Translations t, Av2DecodingStats stats, String locale) {
  final decoded = stats.decodedFps;
  return (
    decoder: decoded == null || decoded <= 0
        ? t.av2_decoding_measuring
        : t.av2_decoding(fps: av2FpsText(decoded, locale), needed: av2FpsText(stats.neededFps, locale, exact: true)),
    advice: stats.lacksAvx2 ? t.av2_decoding_no_avx2 : null,
  );
}

/// The product name of [upscaler], as its vendor writes it
String driverUpscalerName(DriverUpscaler upscaler) => switch (upscaler) {
  DriverUpscaler.nvidia => 'NVIDIA RTX Video Super Resolution',
  DriverUpscaler.intel => 'Intel Video Super Resolution',
};

/// The words for a reason the probe kept (driver_upscaling_probe.dart): its own codes, else mpv's words as they are
String driverProbeReasonText(Translations t, String? reason) => switch (reason) {
  'decoding' => t.video_picture_reason_decoding,
  'filter' => t.video_picture_reason_filter,
  'vf' => t.video_picture_reason_not_kept,
  'failed' => t.video_picture_reason_failed,
  'interrupted' => t.video_picture_reason_interrupted,
  null || 'no-answer' => t.video_picture_reason_no_answer,
  _ => reason,
};

/// The lines of "Picture" for [state]: the sharper picture, then the driver's upscaling on Windows; none while the
/// size of the video or of the view is not known
List<String> videoPictureLines(Translations t, PictureState state) {
  final plan = state.plan;
  final texture = plan.texture;
  final lines = <String>[];
  final sharper = switch (plan.sharperOff) {
    null when texture != null => t.video_picture_sharper_on(width: '${texture.width}', height: '${texture.height}'),
    null || SharperOff.noSize => null,
    SharperOff.setting => t.video_picture_sharper_off_setting,
    SharperOff.byDefault => t.video_picture_sharper_off_default,
    SharperOff.content => t.video_picture_sharper_off_content,
    SharperOff.headset => t.video_picture_sharper_off_headset,
    SharperOff.notLarger => t.video_picture_sharper_off_larger,
    SharperOff.software => t.video_picture_sharper_off_software,
  };
  if (sharper == null) {
    return lines;
  }
  lines.add(sharper);
  final upscaler = plan.upscaler;
  final driver = state.driver;
  // A refusal is the driver's; a filter mpv could not make, or did not keep, never reached the driver
  String offLine(String name, DriverSignal signal) => signal.kind == DriverSignalKind.refused
      ? t.video_picture_driver_refused(name: name, reason: driverProbeReasonText(t, signal.reason))
      : t.video_picture_driver_not_set_up(name: name, reason: driverProbeReasonText(t, signal.reason));
  if (upscaler != null) {
    final name = driverUpscalerName(upscaler);
    lines.add(switch (driver?.kind) {
      null => t.video_picture_driver_asked(name: name),
      DriverSignalKind.enabled => t.video_picture_driver_on(name: name),
      DriverSignalKind.refused || DriverSignalKind.filterFailed => offLine(name, driver!),
    });
    return lines;
  }
  final refusedBy = driver?.upscaler;
  if (plan.driverOff == DriverOff.refused && driver != null && driver.kind != DriverSignalKind.enabled) {
    lines.add(offLine(refusedBy == null ? t.video_picture_driver_title : driverUpscalerName(refusedBy), driver));
    return lines;
  }
  final reason = switch (plan.driverOff) {
    null => null,
    DriverOff.notWindows => t.video_picture_off_windows,
    DriverOff.setting => t.video_picture_off_setting,
    DriverOff.notOffered => t.video_picture_off_not_offered,
    DriverOff.notAsked => null,
    DriverOff.content => t.video_picture_off_content,
    DriverOff.headset => t.video_picture_off_headset,
    DriverOff.notLarger => t.video_picture_off_not_larger,
    DriverOff.hdr => t.video_picture_off_hdr,
    DriverOff.decoding => t.video_picture_off_decoding,
    DriverOff.sourceSize => t.video_picture_off_size,
    DriverOff.vendorApp => t.video_picture_off_nvidia_app,
    // Nothing asked of the driver while the NVIDIA app's setting is not read: no line rather than an untrue one
    DriverOff.vendorAppUnread => null,
    DriverOff.refused => t.video_picture_off_not_offered,
  };
  if (plan.driverOff == DriverOff.notAsked) {
    // On by default, or turned on: this video suits it and the driver is asked in the background
    lines.add(t.video_picture_driver_checking);
  } else if (reason != null) {
    lines.add(t.video_picture_driver_off(reason: reason));
  }
  return lines;
}

class DesktopVideoDecodingTile extends StatefulWidget {
  const DesktopVideoDecodingTile({super.key, this.asset, this.decoding, this.av2, this.machine, this.picture});

  /// The video of the details: what the player chose for it (chosenVideoSourcesProvider) tells when the server's copy
  /// plays in place of its original
  final BaseAsset? asset;

  /// How the video shown decodes; by default that of the player that played or loaded last (activeDesktopVideo)
  final ValueListenable<VideoDecoding>? decoding;

  /// How fast the AV2 video playing decodes, null while none plays; by default activeAv2Decoding
  final ValueListenable<Av2DecodingStats?>? av2;

  /// The cards of the computer, read once per run by default (DesktopGpuDecoders.machine)
  final Future<VideoMachine> Function()? machine;

  /// The picture of the video shown, with [decoding]; by default that of the player of activeDesktopVideo
  final ValueListenable<PictureState?>? picture;

  @override
  State<DesktopVideoDecodingTile> createState() => _DesktopVideoDecodingTileState();
}

class _DesktopVideoDecodingTileState extends State<DesktopVideoDecodingTile> {
  late final Future<VideoMachine> _machine = (widget.machine ?? DesktopGpuDecoders.machine)();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Av2DecodingStats?>(
    valueListenable: widget.av2 ?? activeAv2Decoding,
    builder: (context, av2, _) => av2 == null
        ? _mpv(context)
        : _sheet(av2DecodingLines(context.t, av2, Localizations.localeOf(context).toLanguageTag())),
  );

  Widget _mpv(BuildContext context) {
    final videoId = widget.asset?.remoteId;
    if (videoId == null) {
      return _playing(null);
    }
    return Consumer(
      builder: (context, ref, _) =>
          _playing(originalInPlaceOfCopy(ref.watch(chosenVideoSourcesProvider.select((sources) => sources[videoId])))),
    );
  }

  Widget _playing(VideoFrameSize? original) {
    final given = widget.decoding;
    if (given != null) {
      return _tile(given, original, widget.picture);
    }
    return ValueListenableBuilder<MediaKitVideoPlayerController?>(
      valueListenable: activeDesktopVideo,
      builder: (context, active, _) =>
          active == null ? const SizedBox.shrink() : _tile(active.decoding, original, widget.picture ?? active.picture),
    );
  }

  Widget _tile(
    ValueListenable<VideoDecoding> decoding,
    VideoFrameSize? original,
    ValueListenable<PictureState?>? picture,
  ) => FutureBuilder<VideoMachine>(
    future: _machine,
    builder: (context, machine) => ValueListenableBuilder<VideoDecoding>(
      valueListenable: decoding,
      builder: (context, value, _) {
        final lines = videoDecodingLines(
          context.t,
          value,
          machine.data ?? (inUse: null, gpus: null),
          original: original,
        );
        if (lines == null) {
          return const SizedBox.shrink();
        }
        if (picture == null) {
          return _sheet(lines);
        }
        return ValueListenableBuilder<PictureState?>(
          valueListenable: picture,
          builder: (context, state, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [_sheet(lines), if (state != null) ..._pictureSheet(videoPictureLines(context.t, state))],
          ),
        );
      },
    ),
  );

  Widget _sheet(({String decoder, String? advice}) lines) {
    final titleStyle = context.textTheme.labelLarge;
    return Column(
      key: const Key('desktop_video_decoding'),
      children: [
        const SizedBox(height: 16),
        SheetTile(
          title: context.t.video_decoding_title,
          titleStyle: titleStyle,
          leading: Icon(Icons.memory_rounded, size: 24, color: titleStyle?.color),
          subtitle: [lines.decoder, ?lines.advice].join('\n'),
          subtitleStyle: context.textTheme.bodyMedium?.copyWith(color: context.colorScheme.onSurfaceSecondary),
        ),
      ],
    );
  }

  List<Widget> _pictureSheet(List<String> lines) {
    if (lines.isEmpty) {
      return const [];
    }
    final titleStyle = context.textTheme.labelLarge;
    return [
      const SizedBox(height: 16),
      SheetTile(
        key: const Key('desktop_video_picture'),
        title: context.t.video_picture_title,
        titleStyle: titleStyle,
        leading: Icon(Icons.high_quality_rounded, size: 24, color: titleStyle?.color),
        subtitle: lines.join('\n'),
        subtitleStyle: context.textTheme.bodyMedium?.copyWith(color: context.colorScheme.onSurfaceSecondary),
      ),
    ];
  }
}
