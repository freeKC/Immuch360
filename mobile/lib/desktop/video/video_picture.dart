// The picture of a flat video on the computers (lot 1 of the video enhancement, store/m2/video-enhance-2026-11-28/
// phase0-plan.md, section 4.3), in two parts:
//
// - "Sharper picture", on Windows, Linux and macOS: until now the texture of a flat video took the size of its frames
//   (at most 1440 lines, DesktopPlayerOptions.maxRenderHeight) and Flutter stretched it to the view with a plain
//   bilinear filter, so that a 480p or 720p film on a 3200 x 2000 panel was blurred. Now, for a video smaller than the
//   view, the texture takes the size the video is shown at (the view, in physical pixels, fitted to the video's shape)
//   and mpv draws it with its spline36 scaler instead of media_kit's bilinear one. Bounded by a budget: at most 4K
//   (3840 x 2160) on a graphics card with 4 GB or more of memory of its own, at most what the 1440 line cap already
//   allowed (2560 x 1440) on an integrated chip, a smaller card or a card nothing tells about, never on a software
//   renderer (Windows' WARP, the software OpenGL mpv says it draws with, as on a Linux computer without a GPU
//   driver, or mpv's software render API the Linux plugin falls back to without a usable EGL context, which draws at
//   most 1920 x 1080 and runs none of mpv's scalers). On by default only on such a card: spline36 takes mpv out of
//   its "dumb mode" into passes over 16 bit copies of the frame, which the owner's RTX 4060 Laptop paid with about
//   470 MiB more board memory at 1080p and no dropped frame (test-laptop-2026-11-28.md, pass B), and which nothing
//   measured on an integrated chip (where the same passes, at 5.7K, doubled the memory and slowed the app's frames,
//   see DesktopPlayerOptions.common). Windows knows the card from the decoder probe; Linux from the cards Vulkan lists
//   and macOS from Metal's words since desktop build 40 (picture_gpu_of_system.dart: there an Apple chip of a Mac of
//   16 GB or more counts as such a card). Elsewhere it is off until the user turns it on. A video as large as the view
//   or larger (a 4K film, an 8K or 360° video) is drawn as before. Only the flat player of the viewer and of
//   the network page asks for it (DesktopVideoView): the 360° player, the Spatial 2.5D page, the headset view while it
//   draws the video, the live cameras and the thumbnails keep their own sizes, and an AV2 video (the y4m of its
//   companion, decoded by the processor) plays as before.
// - "Upscaling by the graphics driver", on Windows only: NVIDIA RTX Video Super Resolution, or Intel Video Super
//   Resolution, through mpv's own d3d11vpp filter (vf_d3d11vpp.c of the mpv the libmpv of the app is built from). It is
//   a feature of the graphics driver, never the app's own AI. Used only once mpv, on this computer, said the driver
//   accepted it (driver_upscaling_probe.dart reads mpv's own lines), never from the card's name. On by default since
//   29 November 2026: the owner found it the sharpest of the comparison sheets of his laptop (pass C of
//   store/m2/video-enhance-2026-11-28/test-laptop-2026-11-28.md), and the lab functions he validates are on by
//   default; its cost there (about 1 GB more graphics memory and 12 W more at 1080p) is told in the settings. While the
//   user has not set it, the driver is asked at the first video it suits ([driverWorthAsking]), in the background once
//   the video plays, never before; a user's off is never overridden (VideoPictureSettings.driverUpscaling, three
//   states). Asked only where it can work and give a right picture: a flat SDR video decoded by the card (d3d11va) of
//   144 to 1440 lines, smaller than the view. Never a condition of comfort or economy (the owner, 29 November 2026:
//   on battery too, the user's choice). Set at run time once the frame size is known, so that a filter the driver
//   refuses never drops the picture at the open. With an NVIDIA card the default also waits for RTX Video Super
//   Resolution to show as on in the NVIDIA app (nvidia_app_setting.dart, DriverOff.vendorApp): with it off the filter
//   is only the video processor's plain scaling, which would replace the sharper picture for nothing; a user's own on
//   is not held back.
//
// The state of both is told in the video details (desktop_video_decoding_tile.dart), with the reason when either is
// off. Settings, Asset Viewer, Videos turns each off or on (video_picture_setting.dart).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:immich_mobile/desktop/video/desktop_player.dart';
import 'package:immuch_desktop_video/immuch_desktop_video.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

final _log = Logger('VideoPicture');

/// mpv's scaler for the sharper picture (mpv's option scale): a spline with 3 lobes, sharper than bilinear without the
/// ringing of the Lanczos family, the one the plan names
const sharperScaler = 'spline36';

/// media_kit's scaler on every player (scale=bilinear in its real.dart), which the sharper picture gives back
const defaultScaler = 'bilinear';

/// What the app knows of the graphics card it draws with, for the budget and the default of the sharper picture
enum PictureGpu {
  /// A card with [dedicatedPictureMB] or more of memory of its own (the RTX of a laptop that runs the app on it), or
  /// an Apple chip of a Mac of 16 GB or more (picture_gpu_of_system.dart)
  dedicated,

  /// A chip that shares the computer's memory (an Intel UHD, an AMD APU), or a card with less memory of its own
  integrated,

  /// Nothing tells: a probe that failed, a Linux computer whose Vulkan lists no graphics chip, a Mac whose Metal said
  /// nothing (picture_gpu_of_system.dart)
  unknown,

  /// A software renderer: Windows' WARP (a Remote Desktop session, a missing driver), the software OpenGL mpv said it
  /// draws with (isSoftwareRendererLine), on any system, or mpv's software render API the Linux plugin fell back to
  /// (at most 1920 x 1080, none of mpv's scalers: DesktopPlayer.readFrameSource)
  software,
}

/// The memory of its own a card needs for the 4K budget and the sharper picture by default: the owner's RTX took about
/// 470 MiB more at 1080p (see the top of this file), which a card of 2 GB would feel
const dedicatedPictureMB = 4096;

/// The kind of [inUse], the card the app draws and decodes with (DesktopGpuDecoders.adapter)
PictureGpu pictureGpuOf(GpuAdapter? inUse) {
  if (inUse == null) {
    return PictureGpu.unknown;
  }
  if (inUse.software) {
    return PictureGpu.software;
  }
  return inUse.integrated || inUse.dedicatedMB < dedicatedPictureMB ? PictureGpu.integrated : PictureGpu.dedicated;
}

/// Whether the sharper picture is on while the user has not set it: only on a [PictureGpu.dedicated] card, the one
/// kind of graphics card it was measured on (see the top of this file)
bool sharperByDefault(PictureGpu gpu) => gpu == PictureGpu.dedicated;

/// The largest texture the sharper picture asks for: [maxHeight] lines and [maxPixels] pixels at most
typedef SharperBudget = ({int maxHeight, int maxPixels});

/// The budget on [gpu], null where the sharper picture is never asked (the software renderer):
/// - a dedicated card: 4K, the frame size the app already plays at the view's size on such a card;
/// - an integrated chip, or a card nothing tells about: no larger texture than the 1440 line cap of every texture
///   already allowed (DesktopPlayerOptions.maxRenderHeight, 2560 x 1440 for a 16:9 video). The texture is not the
///   whole cost: spline36 also takes mpv out of its dumb mode, which an 8K video today does not, so such a chip is
///   asked for more than before when the user turns the sharper picture on there (off by default, sharperByDefault).
SharperBudget? sharperBudgetFor(PictureGpu gpu) => switch (gpu) {
  PictureGpu.dedicated => (maxHeight: 2160, maxPixels: 3840 * 2160),
  PictureGpu.integrated || PictureGpu.unknown => (
    maxHeight: DesktopPlayerOptions.maxRenderHeight,
    maxPixels: DesktopPlayerOptions.maxRenderHeight * 16 ~/ 9 * DesktopPlayerOptions.maxRenderHeight,
  ),
  PictureGpu.software => null,
};

/// How much larger than the video the view must show it for the sharper picture to be asked: below that, mpv's
/// scaler and Flutter's stretch differ by less than a pixel
const minUpscale = 1.05;

/// The size of the texture for a video of [source] (its display size, rotation applied) shown in a view of [view]
/// physical pixels within [budget]: the view fitted to the video's shape, in even pixels, when that is at least
/// [minUpscale] times the video and fits the budget (scaled down into it when not); null when the video is drawn as
/// before (as large as the view or larger, or no room above its own size within the budget)
VideoFrameSize? sharperTextureSize(VideoFrameSize source, VideoFrameSize view, SharperBudget budget) {
  if (source.width <= 0 || source.height <= 0 || view.width <= 0 || view.height <= 0) {
    return null;
  }
  var scale = math.min(view.width / source.width, view.height / source.height);
  scale = math.min(scale, budget.maxHeight / source.height);
  scale = math.min(scale, math.sqrt(budget.maxPixels / (source.width * source.height)));
  if (scale < minUpscale) {
    return null;
  }
  // A hair above, so that 854 x (3200 / 854) is 3200 rather than 3199.9999
  final width = (source.width * scale + 1e-6).floor() & ~1;
  final height = (source.height * scale + 1e-6).floor() & ~1;
  if (width <= source.width || height <= source.height) {
    return null;
  }
  return (width: width, height: height);
}

/// What a player of the app shows
enum PictureContent {
  /// A flat video drawn by mpv straight into its texture: the viewer, the network page
  flat,

  /// A 360° video drawn by renderer C (spherical_player_route.dart)
  spherical,

  /// A stereo video drawn by the Spatial 2.5D passes (spatial_video_page.dart)
  spatial,

  /// The y4m of an AV2 companion, decoded by the processor (av2_playback.dart)
  av2,
}

/// The filters of the graphics driver mpv's d3d11vpp knows (its scaling-mode option)
enum DriverUpscaler {
  /// NVIDIA RTX Video Super Resolution
  nvidia,

  /// Intel Video Super Resolution
  intel,
}

/// The frame sizes the driver upscaling is asked for: NVIDIA states its input range as 360p to 1440p (NOT VERIFIED in
/// NVIDIA's own pages, study-nvidia.md); below 144 lines a video is a thumbnail
const driverMinSourceHeight = 144;
const driverMaxSourceHeight = 1440;

/// mpv's vf for [upscaler] scaling a frame by [scale] (one factor for both sides, which mpv rounds to even pixels)
String driverFilter(DriverUpscaler upscaler, double scale) =>
    'd3d11vpp=scaling-mode=${upscaler.name}:scale=${scale.toStringAsFixed(4)}';

/// Why the sharper picture is not drawn for a video
enum SharperOff {
  /// Turned off in the settings
  setting,

  /// Not set by the user, and off by default on this graphics chip (sharperByDefault)
  byDefault,

  /// Not a flat video drawn by mpv (360°, Spatial 2.5D, AV2)
  content,

  /// The headset view draws the video
  headset,

  /// The video is as large as the view, or larger (or the budget leaves no room above its own size)
  notLarger,

  /// A software renderer: Windows' WARP, or the software OpenGL mpv says it draws with
  software,

  /// The size of the video or of the view is not known yet
  noSize,
}

/// Why the driver upscaling is not asked for a video
enum DriverOff {
  /// Not on Windows
  notWindows,

  /// Turned off in the settings
  setting,

  /// mpv said the driver of this computer does not accept it
  notOffered,

  /// Nothing is known yet for this card and driver: the driver is being asked, or will be at a video it suits
  notAsked,

  /// Not a flat video drawn by mpv
  content,

  /// The headset view draws the video
  headset,

  /// The video is not enlarged on screen (as large as the view or larger)
  notLarger,

  /// An HDR video (PQ or HLG): the driver's scaling of such frames shifts their colours
  hdr,

  /// The card's decoder does not decode it (copied back or decoded by the processor): the filter takes the card's
  /// own frames
  decoding,

  /// Taller than [driverMaxSourceHeight] or shorter than [driverMinSourceHeight] lines
  sourceSize,

  /// On by default (not set by the user) with an NVIDIA card whose RTX Video Super Resolution the NVIDIA app does not
  /// show as on (nvidia_app_setting.dart): the filter would only be the video processor's plain scaling there, no
  /// better than mpv's own (pass C0 of test-laptop-2026-11-28.md), so the default waits for it; a user's own on is not
  /// held back
  vendorApp,

  /// On by default with an NVIDIA card whose NVIDIA app setting could not be read (VendorAppSetting.unread: the
  /// registry refused or too slow): the driver is not asked before it is read, so nothing is said of it, neither "Not
  /// now" nor the driver being asked
  vendorAppUnread,

  /// mpv or the driver refused it for this video
  refused,
}

/// The settings of the picture, see the top of this file
@immutable
class VideoPictureSettings {
  const VideoPictureSettings({this.sharper, this.driverUpscaling});

  /// "Sharper picture" as the user set it, null while not set: then on where [sharperByDefault] (bounded by
  /// [sharperBudgetFor])
  final bool? sharper;

  /// Whether the sharper picture is on with [gpu]
  bool sharperOn(PictureGpu gpu) => sharper ?? sharperByDefault(gpu);

  /// "Upscaling by the graphics driver" as the user set it, null while not set: then on ([driverByDefault]), used
  /// once mpv said the driver accepts it (see the top of this file)
  final bool? driverUpscaling;

  /// Whether the driver upscaling is wanted: as set, else [driverByDefault]
  bool get driverOn => driverUpscaling ?? driverByDefault;

  VideoPictureSettings copyWith({bool? sharper, bool? driverUpscaling}) =>
      VideoPictureSettings(sharper: sharper ?? this.sharper, driverUpscaling: driverUpscaling ?? this.driverUpscaling);

  /// The same settings with the driver upscaling back to its default (not set)
  VideoPictureSettings withDriverDefault() => VideoPictureSettings(sharper: sharper);

  @override
  bool operator ==(Object other) =>
      other is VideoPictureSettings && other.sharper == sharper && other.driverUpscaling == driverUpscaling;

  @override
  int get hashCode => Object.hash(sharper, driverUpscaling);
}

/// Whether the driver upscaling is on while the user has not set it: yes since the owner validated it on 29 November
/// 2026 (see the top of this file), with an NVIDIA card only where the NVIDIA app shows RTX Video Super Resolution as
/// on (PictureInputs.vendorAppReady). The safer choice, if a regression shows, is a default by card (on only for a
/// [PictureGpu.dedicated] card, the one kind it was measured on: Intel's, on a chip that shares the computer's memory,
/// was never measured), which needs the card passed to [VideoPictureSettings.driverOn] as sharperOn takes it.
const driverByDefault = true;

/// The probe's own reasons that may only hold for the time it ran (DriverProbeReason of driver_upscaling_probe.dart):
/// the clip not decoded by the card, no answer within the wait, no player made
const transientProbeReasons = {'decoding', 'no-answer', 'failed', null};

/// The probe's reason when its last run did not finish (DriverProbeReason.interrupted): the app closed while the
/// driver was asked (a driver that takes the app's process down with it), or the probe took longer than its limit.
/// Kept with the card's key, so that the default does not ask that driver again at each start; a user's own turn on
/// asks again
const interruptedProbeReason = 'interrupted';

/// What mpv said of the driver upscaling on this computer (driver_upscaling_probe.dart)
@immutable
class DriverProbeResult {
  const DriverProbeResult({required this.key, this.upscaler, this.reason});

  /// The card it was found on (gpuKeyOf): another card, or another driver version, is asked again
  final String key;

  /// The upscaler the driver accepted, null for none
  final DriverUpscaler? upscaler;

  /// Why none was accepted, in mpv's words or the probe's ("the video was decoded by the processor"), redacted
  final String? reason;

  bool get offered => upscaler != null;

  /// Whether this answer holds until the card or its driver changes: an upscaler accepted, or refused with mpv's own
  /// reason; not the probe's answers that may only hold for this time (no player, no answer within the wait, the clip
  /// not decoded by the card that time), which are asked again ([transientProbeReasons])
  bool get lasting => offered || !transientProbeReasons.contains(reason);

  /// The last probe did not finish ([interruptedProbeReason]): kept, but asked again when the user turns it on
  bool get interrupted => !offered && reason == interruptedProbeReason;

  /// The driver does not offer it until the card or its driver changes: refused with mpv's own reason
  bool get refusedForGood => !offered && lasting && !interrupted;

  Map<String, Object?> toJson() => {'key': key, 'upscaler': upscaler?.name, 'reason': reason};

  static DriverProbeResult? fromJson(Object? json) {
    if (json is! Map) {
      return null;
    }
    final key = json['key'];
    if (key is! String) {
      return null;
    }
    final name = json['upscaler'];
    final reason = json['reason'];
    return DriverProbeResult(
      key: key,
      upscaler: DriverUpscaler.values.where((upscaler) => upscaler.name == name).firstOrNull,
      reason: reason is String ? reason : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DriverProbeResult && other.key == key && other.upscaler == upscaler && other.reason == reason;

  @override
  int get hashCode => Object.hash(key, upscaler, reason);
}

/// The card [inUse] as the probe's result is kept for: its model and driver version, not its LUID, which changes at
/// each start of Windows
String gpuKeyOf(GpuAdapter? inUse) => inUse == null
    ? 'unknown'
    : '${inUse.vendorId.toRadixString(16)}:${inUse.deviceId.toRadixString(16)}:${inUse.driver}:${inUse.name}';

/// What decides the picture of one video
@immutable
class PictureInputs {
  const PictureInputs({
    required this.content,
    required this.source,
    required this.view,
    required this.gpu,
    required this.settings,
    this.windows = false,
    this.offered,
    this.known = true,
    this.hwdec,
    this.gamma,
    this.headset = false,
    this.refused = false,
    this.vendorAppReady = true,
    this.vendorAppRead = true,
  });

  final PictureContent content;

  /// The frames' display size (rotation applied), null until mpv tells it
  final VideoFrameSize? source;

  /// The view in physical pixels, null until it is laid out
  final VideoFrameSize? view;
  final PictureGpu gpu;
  final VideoPictureSettings settings;

  /// Running on Windows, the only system whose libmpv has d3d11vpp
  final bool windows;

  /// The upscaler mpv said the driver accepts, null for none or not known
  final DriverUpscaler? offered;

  /// Whether an answer of the driver is known for this card ([offered] null is then a no); false while the driver was
  /// not asked yet
  final bool known;

  /// These inputs with the driver's answer known as [upscaler]
  PictureInputs withOffer(DriverUpscaler upscaler) => PictureInputs(
    content: content,
    source: source,
    view: view,
    gpu: gpu,
    settings: settings,
    windows: windows,
    offered: upscaler,
    hwdec: hwdec,
    gamma: gamma,
    headset: headset,
    refused: refused,
    vendorAppReady: vendorAppReady,
    vendorAppRead: vendorAppRead,
  );

  /// mpv's hwdec-current
  final String? hwdec;

  /// mpv's video-params/gamma (its transfer function: "pq" and "hlg" for HDR)
  final String? gamma;

  /// The headset view draws this player (renderer C's flat pass)
  final bool headset;

  /// mpv or the driver refused the filter for this video
  final bool refused;

  /// False while the driver upscaling is on by default with an NVIDIA card whose NVIDIA app does not show RTX Video
  /// Super Resolution as on ([DriverOff.vendorApp])
  final bool vendorAppReady;

  /// False while the NVIDIA app's setting could not be read yet (VendorAppSetting.unread): nothing is said of it then
  /// ([DriverOff.vendorAppUnread]), and the driver is not asked before it is read
  final bool vendorAppRead;
}

/// What the player is asked for one video: the texture size ([texture], null for the video's own size as before),
/// mpv's scaler, the driver's filter, and why each part is off
@immutable
class PicturePlan {
  const PicturePlan({
    this.texture,
    this.sharper = false,
    this.upscaler,
    this.driverScale,
    this.sharperOff,
    this.driverOff,
  });

  /// As every player had it before this lot: the texture at the video's size, media_kit's scaler, no filter
  static const original = PicturePlan(sharperOff: SharperOff.noSize, driverOff: DriverOff.notWindows);

  final VideoFrameSize? texture;

  /// mpv's [sharperScaler]
  final bool sharper;
  final DriverUpscaler? upscaler;
  final double? driverScale;
  final SharperOff? sharperOff;
  final DriverOff? driverOff;

  /// mpv's vf of the driver upscaling, null for none
  String? get filter {
    final upscaler = this.upscaler;
    final scale = driverScale;
    return upscaler == null || scale == null ? null : driverFilter(upscaler, scale);
  }

  /// Whether this plan changes nothing of the player as the pool gives it
  bool get isOriginal => texture == null && !sharper && upscaler == null;

  /// The mpv properties this plan sets on a player that shows a flat video, the scaler and the filter given back
  /// when off: for any other content none, since the 360° renderer, the Spatial passes and the AV2 companion's own vf
  /// are left as they are
  Map<String, String> mpvOptions(PictureContent content) => content != PictureContent.flat
      ? const {}
      : {'scale': sharper ? sharperScaler : defaultScaler, 'vf': filter ?? ''};

  /// The same drawing asked of the player (the reasons left aside)
  bool sameDrawingAs(PicturePlan other) =>
      other.texture == texture && other.sharper == sharper && other.upscaler == upscaler && other.filter == filter;

  @override
  bool operator ==(Object other) =>
      other is PicturePlan && sameDrawingAs(other) && other.sharperOff == sharperOff && other.driverOff == driverOff;

  @override
  int get hashCode => Object.hash(texture, sharper, upscaler, filter, sharperOff, driverOff);

  @override
  String toString() =>
      'PicturePlan(${texture == null ? 'video size' : '${texture!.width}x${texture!.height}'}, '
      '${sharper ? sharperScaler : defaultScaler}${filter == null ? '' : ', $filter'}'
      '${sharperOff == null ? '' : ', sharper off: ${sharperOff!.name}'}'
      '${driverOff == null ? '' : ', driver off: ${driverOff!.name}'})';
}

bool _isHdr(String? gamma) {
  final value = gamma?.trim().toLowerCase() ?? '';
  return value == 'pq' || value == 'hlg';
}

/// The plan for a video, see the top of this file
PicturePlan planPicture(PictureInputs inputs) {
  final source = inputs.source;
  final view = inputs.view;
  final settings = inputs.settings;
  final flat = inputs.content == PictureContent.flat;
  final wantsDriver = inputs.windows && settings.driverOn && inputs.offered != null && !inputs.refused;
  final budget = sharperBudgetFor(inputs.gpu);
  final sharperOn = settings.sharperOn(inputs.gpu);
  final settingOff = settings.sharper == false ? SharperOff.setting : SharperOff.byDefault;

  SharperOff? sharperOff;
  VideoFrameSize? texture;
  if (!flat) {
    sharperOff = SharperOff.content;
  } else if (inputs.headset) {
    sharperOff = SharperOff.headset;
  } else if (source == null || view == null) {
    sharperOff = SharperOff.noSize;
  } else if (budget == null) {
    sharperOff = SharperOff.software;
  } else if (!sharperOn && !wantsDriver) {
    sharperOff = settingOff;
  } else {
    // The driver's output too is drawn at the view's size, so the texture is the same with the sharper picture off
    texture = sharperTextureSize(source, view, budget);
    if (texture == null) {
      sharperOff = SharperOff.notLarger;
    } else if (!sharperOn) {
      sharperOff = settingOff;
    }
  }

  // The size the video would be drawn at with the driver's filter, for its reasons while the driver was not asked yet
  // (the texture itself stays as the sharper picture has it until the driver accepts)
  final enlarged = flat && !inputs.headset && source != null && view != null && budget != null
      ? sharperTextureSize(source, view, budget)
      : null;
  DriverOff? driverOff;
  if (!inputs.windows) {
    driverOff = DriverOff.notWindows;
  } else if (!flat) {
    driverOff = DriverOff.content;
  } else if (inputs.headset) {
    driverOff = DriverOff.headset;
  } else if (!settings.driverOn) {
    driverOff = DriverOff.setting;
  } else if (inputs.offered == null && inputs.known) {
    driverOff = DriverOff.notOffered;
  } else if (inputs.refused) {
    driverOff = DriverOff.refused;
  } else if ((texture ?? enlarged) == null || source == null) {
    driverOff = DriverOff.notLarger;
  } else if (_isHdr(inputs.gamma)) {
    driverOff = DriverOff.hdr;
  } else if (inputs.hwdec?.trim() != 'd3d11va') {
    driverOff = DriverOff.decoding;
  } else if (source.height > driverMaxSourceHeight || source.height < driverMinSourceHeight) {
    driverOff = DriverOff.sourceSize;
  } else if (!inputs.vendorAppReady) {
    driverOff = inputs.vendorAppRead ? DriverOff.vendorApp : DriverOff.vendorAppUnread;
  } else if (inputs.offered == null) {
    // This video suits it: the driver's answer alone is missing
    driverOff = DriverOff.notAsked;
  }
  final upscaler = driverOff == null ? inputs.offered : null;
  final scale = upscaler == null || texture == null || source == null ? null : texture.height / source.height;
  return PicturePlan(
    texture: texture,
    sharper: texture != null && sharperOn,
    upscaler: upscaler,
    driverScale: scale,
    sharperOff: sharperOff,
    driverOff: driverOff,
  );
}

/// Whether the driver is worth asking for the video of [inputs], whose answer is not known yet: the driver upscaling is
/// wanted, and this video meets every condition but the driver's answer (a flat SDR video the card decodes, of 144 to
/// 1440 lines, enlarged on screen, outside the headset). While the user has not set it, that is the
/// first video the driver is asked at; a video it would not suit never asks it.
bool driverWorthAsking(PictureInputs inputs) =>
    inputs.windows && inputs.settings.driverOn && planPicture(inputs.withOffer(DriverUpscaler.nvidia)).upscaler != null;

/// What mpv said of the driver's filter, from one of its log lines
enum DriverSignalKind {
  /// The driver took the vendor's extension (mpv's VERBOSE "NVIDIA RTX Super Resolution enabled.")
  enabled,

  /// The driver refused the vendor's extension (mpv's WARN "Failed to enable ..."): the filter then scales as a plain
  /// video processor, which is no better than mpv's own scaler
  refused,

  /// mpv could not make the filter, or disabled it after a failure
  filterFailed,
}

@immutable
class DriverSignal {
  const DriverSignal(this.kind, {this.upscaler, this.reason});

  final DriverSignalKind kind;

  /// The upscaler the line is about, null for a line about the filter itself
  final DriverUpscaler? upscaler;

  /// mpv's words after the colon (an HRESULT), or the line itself for a failure of the filter
  final String? reason;

  @override
  bool operator ==(Object other) =>
      other is DriverSignal && other.kind == kind && other.upscaler == upscaler && other.reason == reason;

  @override
  int get hashCode => Object.hash(kind, upscaler, reason);

  @override
  String toString() =>
      'DriverSignal(${kind.name}${upscaler == null ? '' : ', ${upscaler!.name}'}'
      '${reason == null ? '' : ', $reason'})';
}

const _enabledLines = {
  'NVIDIA RTX Super Resolution enabled.': DriverUpscaler.nvidia,
  'Intel Video Super Resolution enabled.': DriverUpscaler.intel,
};

const _refusedLines = {
  'Failed to enable NVIDIA RTX Super Resolution': DriverUpscaler.nvidia,
  'Failed to enable Intel Video Super Resolution': DriverUpscaler.intel,
};

/// The signal of a line of mpv's log ([prefix] and [text] as mpv gives them), null for any other line. The lines are
/// those of vf_d3d11vpp.c (lines 171 to 175 and 264 to 269 at the mpv of the app's libmpv) and of mpv's filter chain
/// (user_filters.c, f_output_chain.c), as the measures of 28 November 2026 recorded them.
DriverSignal? driverSignalOf(String prefix, String text) {
  final line = text.trim();
  if (prefix == 'd3d11vpp') {
    final enabled = _enabledLines[line];
    if (enabled != null) {
      return DriverSignal(DriverSignalKind.enabled, upscaler: enabled);
    }
    for (final MapEntry(key: start, value: upscaler) in _refusedLines.entries) {
      if (line.startsWith(start)) {
        final rest = line.substring(start.length).trim();
        final reason = rest.startsWith(':') ? rest.substring(1).trim() : rest;
        return DriverSignal(DriverSignalKind.refused, upscaler: upscaler, reason: reason.isEmpty ? null : reason);
      }
    }
    return null;
  }
  if (line == "Creating filter 'd3d11vpp' failed." ||
      (line.startsWith('Disabling filter d3d11vpp') && line.endsWith('because it has failed.'))) {
    return DriverSignal(DriverSignalKind.filterFailed, reason: line);
  }
  return null;
}

/// Whether a line of mpv's log says mpv draws through a software OpenGL renderer (Mesa's llvmpipe, a virtual machine
/// without a GPU driver): mpv's WARN of video/out/opengl/common.c, which every player of the app reads at its level.
/// The sharper picture is never asked there: on the Linux package checks of the desktop workflow (llvmpipe, the
/// libmpv of Ubuntu 24.04 and Fedora 40, runs of 29 November 2026) the texture at the view's size drawn with spline36
/// stayed black, while either alone played (store/m2/video-enhance-2026-11-28/lot1-sharper-2026-11-28.md).
bool isSoftwareRendererLine(String prefix, String text) =>
    prefix.startsWith('libmpv_render') && text.trim() == 'Suspected software renderer or indirect context.';

/// mpv's log levels by module for a player whose driver filter is read (DesktopPlayer.enableDriverLog): warnings and
/// errors as every player of the app, and d3d11vpp's own VERBOSE lines, which hold no address or header
const driverMsgLevel = 'all=warn,d3d11vpp=v';

/// Reads and writes the picture settings and the probe's result in desktop_video_picture.json in the app's support
/// folder (the 360° renderer's settings sit beside it, sphere_renderer.dart): desktop only, read before the first
/// video, so the phones' settings are not involved
abstract final class VideoPictureStore {
  static const fileName = 'desktop_video_picture.json';

  /// The version of the file since the driver upscaling has three states (29 November 2026)
  static const fileVersion = 2;

  /// Where the file lives; a temporary folder in the tests
  @visibleForTesting
  static Future<Directory> Function() folder = getApplicationSupportDirectory;

  /// The settings now, defaults until the file is read
  static final settings = ValueNotifier(const VideoPictureSettings());

  /// The probe's result now, null until a probe ran or the file was read
  static final probe = ValueNotifier<DriverProbeResult?>(null);

  static Future<void>? _loaded;

  /// The card whose driver is being asked now (markProbing), written to the file before the driver is asked
  static String? _probing;

  /// Reads the file once
  static Future<void> load() => _loaded ??= _read();

  static Future<void> setSharper(bool on) async {
    await load();
    settings.value = settings.value.copyWith(sharper: on);
    await _save();
  }

  /// [on] as the user set it; null gives the default back (not set)
  static Future<void> setDriverUpscaling(bool? on) async {
    await load();
    settings.value = on == null ? settings.value.withDriverDefault() : settings.value.copyWith(driverUpscaling: on);
    await _save();
  }

  static Future<void> remember(DriverProbeResult result) async {
    await load();
    _probing = null;
    probe.value = result;
    await _save();
  }

  /// The driver of the card [key] is about to be asked: written to the file first, so that a probe that takes the
  /// app's process down is known at the next start (read as [interruptedProbeReason]) rather than run again
  static Future<void> markProbing(String key) async {
    await load();
    _probing = key;
    await _save();
  }

  /// The probe ended without an answer to keep (remember clears the mark itself)
  static Future<void> endProbing() async {
    if (_probing == null) {
      return;
    }
    _probing = null;
    await _save();
  }

  @visibleForTesting
  static void forget() {
    _loaded = null;
    _probing = null;
    _writing = false;
    _waiting.clear();
    settings.value = const VideoPictureSettings();
    probe.value = null;
  }

  static Future<void> _read() async {
    try {
      final file = File(p.join((await folder()).path, fileName));
      if (!file.existsSync()) {
        return;
      }
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) {
        return;
      }
      final sharper = json['sharper'];
      final driver = json['driverUpscaling'];
      // The file of the test builds of 28 November 2026 (no version) wrote the driver's false whether or not the user
      // set it: a false there is the old default, not a choice; true was always the user's
      final versioned = json['version'] == fileVersion;
      settings.value = VideoPictureSettings(
        sharper: sharper is bool ? sharper : null,
        driverUpscaling: driver is bool && (driver || versioned) ? driver : null,
      );
      final kept = DriverProbeResult.fromJson(json['probe']);
      probe.value = kept != null && kept.lasting ? kept : null;
      // A probe was running when the app last closed, and left no answer for its card: it did not finish
      final probing = json['probing'];
      if (probing is String && probe.value?.key != probing) {
        _log.warning('The last check of the driver upscaling did not finish: not asked again by default');
        probe.value = DriverProbeResult(key: probing, reason: interruptedProbeReason);
      }
    } catch (error) {
      // A damaged file gives the defaults rather than an error at each video
      _log.warning('The picture settings could not be read, defaults instead: $error');
    }
  }

  static bool _writing = false;
  static final _waiting = <Completer<void>>[];

  /// Writes the file with the values of now, one write at a time: a save asked while one runs is written after it
  /// (setSharper, setDriverUpscaling and remember may come at once, a turn in the menu as the probe answers), so that
  /// two writes never share the temporary file and the last values are the ones on disk
  static Future<void> _save() {
    final done = Completer<void>();
    _waiting.add(done);
    if (!_writing) {
      unawaited(_drain());
    }
    return done.future;
  }

  static Future<void> _drain() async {
    _writing = true;
    try {
      while (_waiting.isNotEmpty) {
        final batch = List.of(_waiting);
        _waiting.clear();
        await _write();
        for (final done in batch) {
          done.complete();
        }
      }
    } finally {
      _writing = false;
    }
  }

  static Future<void> _write() async {
    try {
      final file = File(p.join((await folder()).path, fileName));
      await file.parent.create(recursive: true);
      // Written beside, then renamed over: a crash in the middle leaves the previous settings, not half a file
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(
        jsonEncode({
          'version': fileVersion,
          if (settings.value.sharper != null) 'sharper': settings.value.sharper,
          if (settings.value.driverUpscaling != null) 'driverUpscaling': settings.value.driverUpscaling,
          // An answer that may only hold for this time stays in memory: the next session asks again
          if (probe.value?.lasting ?? false) 'probe': probe.value!.toJson(),
          if (_probing != null) 'probing': _probing,
        }),
        flush: true,
      );
      await temporary.rename(file.path);
    } catch (error) {
      _log.warning('The picture settings are kept for this session only: $error');
    }
  }
}

/// What a player shows of a video now, for the video details: the plan it was given, and what mpv said of the driver's
/// filter since (null while nothing was said)
typedef PictureState = ({PicturePlan plan, DriverSignal? driver});

/// The part of a player the picture is asked of: DesktopPlayer, a fake in the tests
abstract interface class PictureEngine {
  /// Asks [plan] of the player for a video of [content]: its texture size and its mpv options, only those that change
  Future<void> applyPicture(PicturePlan plan, PictureContent content);

  /// The plan applied now, [PicturePlan.original] when none
  PicturePlan get appliedPicture;

  /// What mpv says of the driver's filter, as it says it
  Stream<DriverSignal> get driverSignals;

  /// Whether mpv said it draws through a software OpenGL renderer (isSoftwareRendererLine), or the Linux plugin said
  /// its video output gets mpv's frames through mpv's software render API (DesktopPlayer.readFrameSource)
  ValueListenable<bool> get softwareRenderer;

  /// mpv's property [name] as text, empty when mpv has none
  Future<String> mpvProperty(String name);
}
