// The rules of Send by light (plan of 17 December 2026, D6, D7, D19): the 32 MiB gate, the estimate at 0.35 of
// VORQALUX's calculated rate, the rate between VORQALUX's calculated points, the automatic stop (sending time only, the
// floor of a minute, the cap of 10 minutes never under 1.5 times the estimate, the target recomputed at each start of
// the element, "Keep sending", a new count after a stop), and the display scale rule with mode values for macOS, Linux
// under Wayland and X11, Windows, and UIScreen's values on iPhone and iPad (lot VQ5-IOS-SEND).

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_rules.dart';

/// [duration] within half a second of [seconds]
Matcher _about(double seconds) => predicate<Duration?>(
  (duration) => duration != null && (duration.inMilliseconds / 1000 - seconds).abs() < 0.5,
  'about $seconds s',
);

void main() {
  group('the size that fits (D6)', () {
    test('32 MiB at most, an empty file never', () {
      expect(lightSendMaxBytes, 32 * 1024 * 1024);
      expect(lightSendFitOf(32 << 20, isVideo: true, hasSmallerCopy: false), LightSendFit.fits);
      expect(lightSendFitOf(1, isVideo: false, hasSmallerCopy: true), LightSendFit.fits);
      expect(lightSendFitOf(0, isVideo: false, hasSmallerCopy: false), LightSendFit.tooLarge);
    });

    test('a photo too large offers its smaller copy when it has one; a video never', () {
      const over = (32 << 20) + 1;
      expect(lightSendFitOf(over, isVideo: false, hasSmallerCopy: true), LightSendFit.photoTooLarge);
      expect(lightSendFitOf(over, isVideo: false, hasSmallerCopy: false), LightSendFit.tooLarge);
      expect(lightSendFitOf(412 << 20, isVideo: true, hasSmallerCopy: true), LightSendFit.tooLarge);
    });
  });

  group('the estimate (D7): 0.35 of the calculated net rate', () {
    test('the examples of the plan on the laptop window (680 KiB/s calculated) and a 1080p screen (152.8)', () {
      expect(lightSendRateFactor, 0.35);
      expect(lightSendEstimate(5000000, 680), _about(20.5));
      expect(lightSendEstimate(30000000, 680), _about(123.1));
      expect(lightSendEstimate(32 << 20, 680), _about(137.7));
      expect(lightSendEstimate(5000000, 152.8), _about(91.3));
      expect(lightSendEstimate(32 << 20, 152.8), _about(612.7));
      expect(lightSendEstimate(1000, 0), isNull);
    });

    test('VORQALUX calculated points, straight lines between them, in proportion outside', () {
      expect(lightSendCalculatedKiBs(1264, 704), closeTo(114.5, 1e-9));
      expect(lightSendCalculatedKiBs(1904, 1032), closeTo(152.8, 1e-9));
      expect(lightSendCalculatedKiBs(3184, 1920), closeTo(739.7, 1e-9));
      final between = lightSendCalculatedKiBs(2560, 1400);
      expect(between, greaterThan(152.8));
      expect(between, lessThan(739.7));
      expect(lightSendCalculatedKiBs(632, 704), closeTo(57.25, 1e-9), reason: 'half the smallest area, half its rate');
      expect(lightSendCalculatedKiBs(0, 704), 0);
    });

    test('the area: the window less the two bars (48 + 32 CSS px) and the 8 px margins', () {
      expect(lightSendZone(1920, 1080, 1), (width: 1904, height: 984));
      expect(lightSendZone(3200, 2000, 2), (width: 3184, height: 1824));
    });

    test('in words: seconds under two minutes, whole minutes above, never shorter than the estimate', () {
      expect(lightSendEstimateUnits(const Duration(milliseconds: 20500)), (count: 21, minutes: false));
      expect(lightSendEstimateUnits(const Duration(milliseconds: 300)), (count: 2, minutes: false));
      expect(lightSendEstimateUnits(const Duration(seconds: 119)), (count: 119, minutes: false));
      expect(lightSendEstimateUnits(const Duration(seconds: 123)), (count: 3, minutes: true));
      expect(lightSendEstimateUnits(const Duration(seconds: 613)), (count: 11, minutes: true));
      expect(lightSendClock(const Duration(seconds: 369)), '6:09');
      expect(lightSendClock(const Duration(milliseconds: 59001)), '1:00');
    });
  });

  group('when it stops by itself (D7)', () {
    test('three estimated laps, a minute at least', () {
      expect(lightSendStopAfter(5000000, 680), _about(61.55));
      expect(lightSendStopAfter(500000, 680), const Duration(seconds: 60), reason: 'a 0.5 MB preview: the floor');
      expect(lightSendStopAfter(30000000, 680), _about(369.3));
      expect(lightSendStopAfter(32 << 20, 680), _about(413.1));
      expect(lightSendStopAfter(5000000, 152.8), _about(273.9));
    });

    test('capped at 10 minutes, but never under 1.5 times the estimate', () {
      // 3 x 230 s = 690 s is over 10 minutes: the cap
      final bytes = (230 * lightSendRateFactor * 300 * 1024).round();
      expect(lightSendStopAfter(bytes, 300), _about(600));
      // A 32 MiB file on a 1080p screen: about 10:13 a lap, stopped at 1.5 laps rather than at 10 minutes
      expect(lightSendStopAfter(32 << 20, 152.8), _about(919.1));
    });

    test('only the time in the state sending counts; the target comes with the rate of the element', () {
      var now = Duration.zero;
      final stop = LightAutoStop(bytes: 500000, clock: () => now);
      expect(stop.remaining, isNull, reason: 'no rate yet');
      stop.onState('ready');
      stop.onState('arming');
      now += const Duration(seconds: 1);
      stop.onStart(680);
      stop.onState('sending');
      expect(stop.remaining, const Duration(seconds: 60));
      now += const Duration(seconds: 20);
      expect(stop.remaining, const Duration(seconds: 40));
      stop.onState('suspended');
      now += const Duration(minutes: 5);
      expect(stop.remaining, const Duration(seconds: 40), reason: 'a pause does not count');
      stop.onState('sending');
      now += const Duration(seconds: 39);
      expect(stop.takeDue(), isFalse);
      now += const Duration(seconds: 1);
      expect(stop.takeDue(), isTrue);
      expect(stop.takeDue(), isFalse, reason: 'asked once');
      expect(stop.totalSent, const Duration(seconds: 60));
    });

    test('the target is recomputed at each start of the element, the time already sent kept', () {
      var now = Duration.zero;
      final stop = LightAutoStop(bytes: 30000000, clock: () => now);
      stop.onStart(680);
      stop.onState('sending');
      now += const Duration(seconds: 100);
      expect(stop.remaining, _about(269.3));
      // The window got smaller: a new area, a slower rate
      stop.onState('suspended');
      stop.onStart(152.8);
      stop.onState('sending');
      // Three laps would be 27 minutes: the cap of 10 minutes, raised to 1.5 laps (13:42)
      expect(stop.target, _about(821.7));
      expect(stop.remaining, _about(721.7));
    });

    test('"Keep sending" turns it off for this emission; a stop begins a new count', () {
      var now = Duration.zero;
      final stop = LightAutoStop(bytes: 500000, clock: () => now);
      stop.onStart(680);
      stop.onState('sending');
      stop.keep();
      now += const Duration(hours: 1);
      expect(stop.remaining, isNull);
      expect(stop.takeDue(), isFalse);
      stop.onState('stopped');
      expect(stop.kept, isFalse);
      stop.onState('sending');
      expect(stop.remaining, const Duration(seconds: 60), reason: 'Start again is a new emission');
      now += const Duration(seconds: 61);
      expect(stop.takeDue(), isTrue);
      expect(stop.totalSent, const Duration(hours: 1, seconds: 61));
    });
  });

  group('the display scale (D19)', () {
    test('Windows: exact, Chromium gives the device pixels itself', () {
      expect(lightScaleOf({'system': 'windows'}), LightScale.exact);
    });

    test('macOS: the pixel width of the current mode against the panel\'s native mode', () {
      // A 2560 x 1600 panel at its default "looks like 1280 x 800": drawn at 2x, pixel for pixel
      expect(
        lightScaleOf({
          'system': 'macos',
          'pixelWidth': 2560,
          'pixelHeight': 1600,
          'nativeWidth': 2560,
          'nativeHeight': 1600,
        }),
        LightScale.exact,
      );
      // A 13 inch MacBook Air (2560 x 1664) set to "looks like 1470 x 956": a 2940 x 1912 backing, resampled
      expect(
        lightScaleOf({
          'system': 'macos',
          'pixelWidth': 2940,
          'pixelHeight': 1912,
          'nativeWidth': 2560,
          'nativeHeight': 1664,
        }),
        LightScale.resamples,
      );
      // An external 4K screen at "looks like 2560 x 1440": a 5120 x 2880 backing for a 3840 x 2160 panel
      expect(lightScaleOf({'system': 'macos', 'pixelWidth': 5120, 'nativeWidth': 3840}), LightScale.resamples);
      // The same width, another height: resampled too
      expect(
        lightScaleOf({
          'system': 'macos',
          'pixelWidth': 2560,
          'pixelHeight': 1440,
          'nativeWidth': 2560,
          'nativeHeight': 1600,
        }),
        LightScale.resamples,
      );
      expect(lightScaleOf({'system': 'macos', 'pixelWidth': 2560}), LightScale.unknown);
    });

    test('Linux under Wayland: the output mode against the logical size times the integer scale', () {
      Map<String, Object> wayland(int lw, int lh, int scale, [int? mw, int? mh]) => {
        'system': 'linux',
        'session': 'wayland',
        'logicalWidth': lw,
        'logicalHeight': lh,
        'scale': scale,
        'modeWidth': ?mw,
        'modeHeight': ?mh,
      };
      expect(lightScaleOf(wayland(1920, 1080, 1, 1920, 1080)), LightScale.exact, reason: '100 %');
      expect(lightScaleOf(wayland(960, 540, 2, 1920, 1080)), LightScale.exact, reason: '200 %');
      expect(lightScaleOf(wayland(1536, 864, 2, 1920, 1080)), LightScale.resamples, reason: '125 %: GTK takes 2');
      expect(lightScaleOf(wayland(1080, 1920, 1, 1920, 1080)), LightScale.exact, reason: 'a rotated output');
      expect(lightScaleOf(wayland(1920, 1080, 1)), LightScale.unknown, reason: 'no mode read');
    });

    test('Linux under X11: a CRTC transform that is not the identity resamples', () {
      expect(lightScaleOf({'system': 'linux', 'session': 'x11', 'transform': false}), LightScale.exact);
      expect(lightScaleOf({'system': 'linux', 'session': 'x11', 'transform': true}), LightScale.resamples);
      expect(lightScaleOf({'system': 'linux', 'session': 'x11'}), LightScale.unknown);
    });

    test("iPhone and iPad: UIScreen's native scale against its scale (Display Zoom, the Plus models)", () {
      Map<String, Object> ios(double scale, double nativeScale) => {
        'system': 'ios',
        'scale': scale,
        'nativeScale': nativeScale,
      };
      // An iPhone 14 at Default (1170 x 2532 pixels for 390 x 844 points at 3x), an iPad at 2x: pixel for pixel
      expect(lightScaleOf(ios(3, 3)), LightScale.exact);
      expect(lightScaleOf(ios(2, 2)), LightScale.exact);
      // The same iPhone with Display Zoom (320 points wide, drawn at 3x, then enlarged to 1170 pixels: 3.656)
      expect(lightScaleOf(ios(3, 3.65625)), LightScale.resamples);
      // An iPhone 8 Plus (1242 x 2208 drawn, shrunk to its 1080 x 1920 panel: 2.608)
      expect(lightScaleOf(ios(3, 2.608695652173913)), LightScale.resamples);
      // The rounding of a float is not a resampling
      expect(lightScaleOf(ios(3, 3.0000001)), LightScale.exact);
      expect(lightScaleOf({'system': 'ios', 'scale': 3}), LightScale.unknown);
      expect(lightScaleOf(ios(0, 3)), LightScale.unknown);
    });

    test('nothing read: unknown', () {
      expect(lightScaleOf(null), LightScale.unknown);
      expect(lightScaleOf({'system': 'linux'}), LightScale.unknown);
    });
  });

  test('the size a refused file shows: never the limit itself', () {
    expect(lightSendSizeText(5000000), '4.8 MiB');
    expect(lightSendSizeText(lightSendMaxBytes), '32.0 MiB');
    expect(lightSendSizeText(lightSendMaxBytes + 40000), '32.1 MiB');
    expect(lightSendSizeText(40 << 20), '40.0 MiB');
    expect(lightSendSizeText(3 << 30), '3.0 GiB');
  });
}
