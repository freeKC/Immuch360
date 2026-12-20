// The rules of "Send by light" (VORQALUX's web sender, plan of 17 December 2026, D6, D7 and D19), pure so that they are
// tested without a screen: the size that fits, the time a file takes, when the sending stops by itself, and whether the
// display scale of a computer blurs the signal.
//
// The time is an estimate, never a promise: VORQALUX calculated the net rate of its standard programme for a few sizes
// of the area that flickers, and the only end to end measure from a browser (one Chrome window, 8 MiB) reached 0.37 to
// 0.41 of the calculated rate. The app counts 0.35 of it.

import 'dart:math';

import 'package:immich_mobile/utils/bytes_units.dart';

/// The largest file the web sender takes: it holds the whole file in the memory of its WebAssembly module
const lightSendMaxBytes = 32 << 20;

/// The share of VORQALUX's calculated net rate the estimates count on (the measure gave 0.37 to 0.41)
const lightSendRateFactor = 0.35;

/// The height of the app's bar above the element, and of the element's own bar, in CSS pixels; and the black margin
/// the element keeps on each side of the area, in physical pixels
const lightPageBarCss = 48;
const lightSenderBarCss = 32;
const lightSenderMarginPx = 8;

/// VORQALUX's calculated net rates of the standard programme at 20 states a second (web/sender/README.md section 4):
/// the area that flickers in physical pixels, and its net KiB/s
const lightSendCalculatedRates = <(int width, int height, double kiBs)>[
  (1264, 704, 114.5),
  (1904, 1032, 152.8),
  (3184, 1920, 739.7),
];

/// The area that flickers in a window of [width] x [height] physical pixels at [devicePixelRatio]: the window less the
/// two bars and the element's margins
({int width, int height}) lightSendZone(int width, int height, double devicePixelRatio) => (
  width: max(0, width - 2 * lightSenderMarginPx),
  height: max(0, height - ((lightPageBarCss + lightSenderBarCss) * devicePixelRatio).round() - 2 * lightSenderMarginPx),
);

/// The calculated net rate for an area of [width] x [height] physical pixels: VORQALUX's points joined by straight
/// lines over the area, and in proportion to the area outside them (smaller: slower; larger: the frame grows with it)
double lightSendCalculatedKiBs(int width, int height) {
  final area = width * height.toDouble();
  if (area <= 0) {
    return 0;
  }
  final points = [for (final (w, h, rate) in lightSendCalculatedRates) (w * h.toDouble(), rate)];
  if (area <= points.first.$1) {
    return points.first.$2 * area / points.first.$1;
  }
  for (var i = 1; i < points.length; i++) {
    final (a0, r0) = points[i - 1];
    final (a1, r1) = points[i];
    if (area <= a1) {
      return r0 + (r1 - r0) * (area - a0) / (a1 - a0);
    }
  }
  // The element brings a frame larger than 5120 x 2880 back to it
  final (lastArea, lastRate) = points.last;
  return lastRate * min(area, 5120 * 2880.0) / lastArea;
}

/// The time [bytes] take at [netKiBs] calculated, counted at [lightSendRateFactor] of it; null without a rate
Duration? lightSendEstimate(int bytes, double netKiBs) {
  if (netKiBs <= 0 || bytes < 0) {
    return null;
  }
  return Duration(milliseconds: (bytes / (lightSendRateFactor * netKiBs * 1024) * 1000).ceil());
}

/// When a sending of [bytes] at [netKiBs] calculated stops by itself: three estimated laps and at least a minute,
/// at most 10 minutes but never under 1.5 times the estimate (a 32 MiB file on a 1080p screen is estimated at about
/// 10 minutes, and a plain cap would cut it before one real lap)
Duration lightSendStopAfter(int bytes, double netKiBs) {
  final estimate = lightSendEstimate(bytes, netKiBs);
  if (estimate == null) {
    return const Duration(minutes: 10);
  }
  final ms = estimate.inMilliseconds;
  final target = max(const Duration(seconds: 60).inMilliseconds, 3 * ms);
  final cap = max(const Duration(minutes: 10).inMilliseconds, (1.5 * ms).ceil());
  return Duration(milliseconds: min(target, cap));
}

/// What the size of a file allows
enum LightSendFit {
  /// It fits
  fits,

  /// A photo too large: its smaller copy may be sent (the server's preview)
  photoTooLarge,

  /// Too large, and no smaller copy: the other ways to share it
  tooLarge,
}

/// Whether [bytes] fit; a photo over the limit that has a smaller copy ([hasSmallerCopy]) offers it
LightSendFit lightSendFitOf(int bytes, {required bool isVideo, required bool hasSmallerCopy}) {
  if (bytes > 0 && bytes <= lightSendMaxBytes) {
    return LightSendFit.fits;
  }
  return !isVideo && hasSmallerCopy ? LightSendFit.photoTooLarge : LightSendFit.tooLarge;
}

/// The size of a file as the sheet shows it ([formatBytes]), but a file over the limit in MiB rounded up to a tenth,
/// so that a file just over the limit never reads as the limit itself (32.04 MiB shows 32.1 MiB, not 32.0)
String lightSendSizeText(int bytes) {
  if (bytes > lightSendMaxBytes && bytes < 1 << 30) {
    final tenths = (bytes * 10 / (1 << 20)).ceil();
    return '${tenths ~/ 10}.${tenths % 10} MiB';
  }
  return formatBytes(bytes);
}

/// An estimate in words: seconds under two minutes, whole minutes above (rounded up, never shorter than it is)
({int count, bool minutes}) lightSendEstimateUnits(Duration estimate) {
  final seconds = max(1, (estimate.inMilliseconds / 1000).ceil());
  if (seconds < 120) {
    return (count: max(2, seconds), minutes: false);
  }
  return (count: (seconds / 60).ceil(), minutes: true);
}

/// A countdown as m:ss
String lightSendClock(Duration duration) {
  final seconds = max(0, (duration.inMilliseconds / 1000).ceil());
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// The automatic stop of one emission (D7): the time spent in the state `sending` counts (pauses do not), the target
/// is recomputed at each `vorqalux-start` from the rate the element calculated for its area, "Keep sending" turns it
/// off for this emission, and a stop of the element ends the emission (its "Start again" begins a new count)
class LightAutoStop {
  LightAutoStop({required this.bytes, required this._clock});

  /// The size of the file the element holds: the app's, then the one the user chose or dropped on it
  int bytes;
  final Duration Function() _clock;

  Duration _sent = Duration.zero;
  Duration _total = Duration.zero;
  Duration? _sendingSince;
  double? _netKiBs;
  bool _kept = false;
  bool _asked = false;

  /// The element's state changed to [state] (`vorqalux-state`)
  void onState(String state) {
    final now = _clock();
    final since = _sendingSince;
    if (state == 'sending') {
      _sendingSince ??= now;
    } else if (since != null) {
      _sent += now - since;
      _total += now - since;
      _sendingSince = null;
    }
    if (state == 'stopped' || state == 'error' || state == 'idle' || state == 'ready') {
      // The emission ended: the next Start is a new one
      _sent = Duration.zero;
      _kept = false;
      _asked = false;
    }
  }

  /// The element showed its first state at [netKiBs] calculated (`vorqalux-start`, again at each resume)
  void onStart(double netKiBs) {
    if (netKiBs > 0) {
      _netKiBs = netKiBs;
    }
  }

  /// "Keep sending": no automatic stop for this emission
  void keep() => _kept = true;

  bool get kept => _kept;

  /// The time spent sending in this emission
  Duration get sent {
    final since = _sendingSince;
    return since == null ? _sent : _sent + (_clock() - since);
  }

  /// The time spent sending since the window opened, every emission together ("Sent for 2 min 10 s")
  Duration get totalSent {
    final since = _sendingSince;
    return since == null ? _total : _total + (_clock() - since);
  }

  /// When this emission stops by itself, null before the element gave its rate
  Duration? get target {
    final rate = _netKiBs;
    return rate == null ? null : lightSendStopAfter(bytes, rate);
  }

  /// The time left before the automatic stop, null when there is none (kept, or no rate yet)
  Duration? get remaining {
    final target = this.target;
    if (_kept || target == null) {
      return null;
    }
    final left = target - sent;
    return left.isNegative ? Duration.zero : left;
  }

  /// Whether the app asks the stop now: once per emission, when the target is reached
  bool takeDue() {
    final left = remaining;
    if (_asked || left == null || left > Duration.zero) {
      return false;
    }
    _asked = true;
    return true;
  }
}

/// Whether the display of a computer, an iPhone or an iPad shows the light page pixel for pixel (D19)
enum LightScale {
  /// Pixel for pixel: 100 % or 200 % on a panel drawn as such, or Windows (WebView2 gives the exact size itself)
  exact,

  /// The compositor or the WindowServer resamples the window: the signal blurs
  resamples,

  /// The scale could not be read (a Wayland session whose mode the app cannot see): the hint is given as advice
  unknown,
}

int? _int(Object? value) => value is num ? value.toInt() : null;

double? _double(Object? value) => value is num ? value.toDouble() : null;

/// What the native check of the display (desktop_webview_window's displayScale) says, as [LightScale]:
/// - macOS: the pixel width of the current mode (its backing size) against the panel's own (the mode flagged native);
///   different means the WindowServer resamples ("looks like" modes);
/// - Linux under Wayland: the current mode of the output against its logical size times GDK's integer scale;
///   different means a fractional scale the compositor resamples; no mode read: unknown;
/// - Linux under X11: a CRTC transform that is not the identity resamples;
/// - Windows: exact (Chromium gives the element its device pixel size);
/// - iPhone and iPad: UIScreen's native scale (points to the panel's pixels) against its scale (points to the pixels
///   the app draws); different means the screen resamples what the app draws (Display Zoom, the Plus models), and
///   WebKit, which has no device pixel size, cannot tell the element.
LightScale lightScaleOf(Map<Object?, Object?>? reading) {
  if (reading == null) {
    return LightScale.unknown;
  }
  switch (reading['system']) {
    case 'windows':
      return LightScale.exact;
    case 'macos':
      final pixelWidth = _int(reading['pixelWidth']);
      final nativeWidth = _int(reading['nativeWidth']);
      if (pixelWidth == null || nativeWidth == null || pixelWidth <= 0 || nativeWidth <= 0) {
        return LightScale.unknown;
      }
      final pixelHeight = _int(reading['pixelHeight']);
      final nativeHeight = _int(reading['nativeHeight']);
      final sameHeight = pixelHeight == null || nativeHeight == null || pixelHeight == nativeHeight;
      return pixelWidth == nativeWidth && sameHeight ? LightScale.exact : LightScale.resamples;
    case 'linux':
      if (reading['session'] == 'x11') {
        final transform = reading['transform'];
        return transform == true
            ? LightScale.resamples
            : transform == false
            ? LightScale.exact
            : LightScale.unknown;
      }
      final scale = _int(reading['scale']);
      final logicalWidth = _int(reading['logicalWidth']);
      final logicalHeight = _int(reading['logicalHeight']);
      final modeWidth = _int(reading['modeWidth']);
      final modeHeight = _int(reading['modeHeight']);
      if (scale == null || logicalWidth == null || logicalHeight == null || modeWidth == null || modeHeight == null) {
        return LightScale.unknown;
      }
      // A rotated output gives its mode across: either way round matches
      final width = logicalWidth * scale;
      final height = logicalHeight * scale;
      final same = (modeWidth == width && modeHeight == height) || (modeWidth == height && modeHeight == width);
      return same ? LightScale.exact : LightScale.resamples;
    case 'ios':
      final scale = _double(reading['scale']);
      final nativeScale = _double(reading['nativeScale']);
      if (scale == null || nativeScale == null || scale <= 0 || nativeScale <= 0) {
        return LightScale.unknown;
      }
      // A float's rounding is not a resampling: the scales of iOS are whole or far apart (3 against 2.61 or 3.66)
      return (nativeScale - scale).abs() < 0.001 ? LightScale.exact : LightScale.resamples;
    default:
      return LightScale.unknown;
  }
}
