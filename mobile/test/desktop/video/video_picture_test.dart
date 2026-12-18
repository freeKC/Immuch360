// The picture of a flat video (video_picture.dart): the texture size within the budget of each kind of card, the mpv
// options a player is given for each kind of video (a flat video smaller than the view, one as large or larger, a 360°
// video, a Spatial 2.5D one, the y4m of an AV2 companion), when the graphics driver's upscaling is asked and why not,
// the lines of mpv's log that tell what the driver did (as the measures of 28 November 2026 on the owner's laptop
// recorded them), and the settings file.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';
import 'package:immuch_desktop_video/immuch_desktop_video.dart';
import 'package:path/path.dart' as p;

/// The owner's laptop: a 3200 x 2000 panel, the video full screen
const _panel = (width: 3200, height: 2000);

PictureInputs _inputs({
  PictureContent content = PictureContent.flat,
  ({int width, int height})? source = (width: 854, height: 480),
  ({int width, int height})? view = _panel,
  PictureGpu gpu = PictureGpu.dedicated,
  VideoPictureSettings settings = const VideoPictureSettings(),
  bool windows = false,
  DriverUpscaler? offered,
  bool known = true,
  String? hwdec = 'd3d11va',
  String? gamma = 'bt.1886',
  bool headset = false,
  bool refused = false,
  bool vendorAppReady = true,
  bool vendorAppRead = true,
}) => PictureInputs(
  content: content,
  source: source,
  view: view,
  gpu: gpu,
  settings: settings,
  windows: windows,
  offered: offered,
  known: known,
  hwdec: hwdec,
  gamma: gamma,
  headset: headset,
  refused: refused,
  vendorAppReady: vendorAppReady,
  vendorAppRead: vendorAppRead,
);

const _driverOn = VideoPictureSettings(driverUpscaling: true);

GpuAdapter _adapter({bool integrated = false, bool software = false, int? dedicatedMB}) => GpuAdapter(
  index: -1,
  name: integrated ? 'Intel(R) UHD Graphics' : 'NVIDIA GeForce RTX 4060 Laptop GPU',
  vendorId: integrated ? 0x8086 : 0x10DE,
  deviceId: integrated ? 0xa788 : 0x28e0,
  driver: '32.0.16.1656',
  dedicatedMB: dedicatedMB ?? (integrated ? 128 : 7956),
  sharedMB: 8000,
  integrated: integrated,
  software: software,
  luid: '00000000:00015fa9',
);

void main() {
  group('the card and its budget', () {
    test('a card with memory of its own, an integrated chip, nothing known, the software renderer', () {
      expect(pictureGpuOf(_adapter()), PictureGpu.dedicated);
      expect(pictureGpuOf(_adapter(integrated: true)), PictureGpu.integrated);
      expect(pictureGpuOf(null), PictureGpu.unknown);
      expect(pictureGpuOf(_adapter(software: true)), PictureGpu.software);
      // A card of 2 GB counts as an integrated chip: the 4K budget and the default want 4 GB of its own
      expect(pictureGpuOf(_adapter(dedicatedMB: 2048)), PictureGpu.integrated);
      expect(pictureGpuOf(_adapter(dedicatedMB: 4096)), PictureGpu.dedicated);
      expect(sharperBudgetFor(PictureGpu.dedicated), (maxHeight: 2160, maxPixels: 3840 * 2160));
      // What the 1440 line cap of every texture already allowed
      expect(sharperBudgetFor(PictureGpu.integrated), (maxHeight: 1440, maxPixels: 2560 * 1440));
      expect(sharperBudgetFor(PictureGpu.unknown), sharperBudgetFor(PictureGpu.integrated));
      expect(sharperBudgetFor(PictureGpu.software), isNull);
    });

    test('the key of the card holds its model and driver, not its LUID, which changes at each start', () {
      expect(gpuKeyOf(_adapter()), '10de:28e0:32.0.16.1656:NVIDIA GeForce RTX 4060 Laptop GPU');
      expect(gpuKeyOf(null), 'unknown');
    });
  });

  group('the texture size', () {
    final dedicated = sharperBudgetFor(PictureGpu.dedicated)!;
    final integrated = sharperBudgetFor(PictureGpu.integrated)!;

    test('the view fitted to the shape of the video, in even pixels', () {
      expect(sharperTextureSize((width: 854, height: 480), _panel, dedicated), (width: 3200, height: 1798));
      expect(sharperTextureSize((width: 1280, height: 720), _panel, dedicated), (width: 3200, height: 1800));
      expect(sharperTextureSize((width: 1920, height: 1080), _panel, dedicated), (width: 3200, height: 1800));
      // A portrait video of a phone, pillarboxed
      expect(sharperTextureSize((width: 720, height: 1280), _panel, dedicated), (width: 1124, height: 2000));
    });

    test('at most what the 1440 line cap allowed on an integrated chip', () {
      expect(sharperTextureSize((width: 854, height: 480), _panel, integrated), (width: 2560, height: 1438));
      expect(sharperTextureSize((width: 1280, height: 720), _panel, integrated), (width: 2560, height: 1440));
    });

    test('at most 4K on a dedicated card: a 4K panel at full screen', () {
      expect(sharperTextureSize((width: 1920, height: 1080), (width: 3840, height: 2160), dedicated), (
        width: 3840,
        height: 2160,
      ));
      expect(sharperTextureSize((width: 1920, height: 1080), (width: 5120, height: 2880), dedicated), (
        width: 3840,
        height: 2160,
      ));
    });

    test('none for a video as large as the view or larger, nor without room above its size', () {
      expect(sharperTextureSize((width: 3840, height: 2160), _panel, dedicated), isNull);
      expect(sharperTextureSize((width: 7680, height: 3840), _panel, dedicated), isNull, reason: 'an 8K 360° video');
      expect(sharperTextureSize((width: 3200, height: 1800), _panel, dedicated), isNull);
      // Less than 5 % larger on screen
      expect(sharperTextureSize((width: 3100, height: 1744), _panel, dedicated), isNull);
      // A 1440p video on an integrated chip: the cap is its own size
      expect(sharperTextureSize((width: 2560, height: 1440), _panel, integrated), isNull);
      expect(sharperTextureSize((width: 0, height: 0), _panel, dedicated), isNull);
    });
  });

  group('the options sent to mpv', () {
    test('a flat video smaller than the view: the texture at its size on screen and the spline36 scaler', () {
      final plan = planPicture(_inputs());
      expect(plan.texture, (width: 3200, height: 1798));
      expect(plan.mpvOptions(PictureContent.flat), {'scale': 'spline36', 'vf': ''});
      expect(plan.sharperOff, isNull);
      expect(plan.driverOff, DriverOff.notWindows);
      expect(plan.isOriginal, isFalse);
    });

    test('a flat video as large as the view or larger: as before, the video size and the bilinear scaler', () {
      final plan = planPicture(_inputs(source: (width: 3840, height: 2160)));
      expect(plan.texture, isNull);
      expect(plan.mpvOptions(PictureContent.flat), {'scale': 'bilinear', 'vf': ''});
      expect(plan.sharperOff, SharperOff.notLarger);
      expect(plan.isOriginal, isTrue);
      expect(plan.sameDrawingAs(PicturePlan.original), isTrue);
    });

    test('a 360° video: nothing, renderer C sizes its own frame', () {
      final plan = planPicture(_inputs(content: PictureContent.spherical));
      expect(plan.texture, isNull);
      expect(plan.mpvOptions(PictureContent.spherical), isEmpty);
      expect(plan.sharperOff, SharperOff.content);
      expect(plan.isOriginal, isTrue);
    });

    test('a Spatial 2.5D video: nothing, its passes keep their own sizes', () {
      final plan = planPicture(_inputs(content: PictureContent.spatial, windows: true, offered: DriverUpscaler.nvidia));
      expect(plan.mpvOptions(PictureContent.spatial), isEmpty);
      expect(plan.isOriginal, isTrue);
      expect(plan.driverOff, DriverOff.content);
    });

    test("the y4m of an AV2 companion: nothing, its own vf stays", () {
      final plan = planPicture(
        _inputs(content: PictureContent.av2, windows: true, offered: DriverUpscaler.nvidia, settings: _driverOn),
      );
      expect(plan.mpvOptions(PictureContent.av2), isEmpty);
      expect(plan.texture, isNull);
      expect(plan.filter, isNull);
      expect(plan.driverOff, DriverOff.content);
    });

    test('the headset view draws the video: nothing', () {
      final plan = planPicture(
        _inputs(headset: true, windows: true, settings: _driverOn, offered: DriverUpscaler.nvidia),
      );
      expect(plan.isOriginal, isTrue);
      expect(plan.sharperOff, SharperOff.headset);
      expect(plan.driverOff, DriverOff.headset);
    });

    test('off in the settings, or on the software renderer, or before the sizes are known: nothing', () {
      expect(planPicture(_inputs(settings: const VideoPictureSettings(sharper: false))).isOriginal, isTrue);
      expect(planPicture(_inputs(settings: const VideoPictureSettings(sharper: false))).sharperOff, SharperOff.setting);
      expect(planPicture(_inputs(gpu: PictureGpu.software)).sharperOff, SharperOff.software);
      expect(planPicture(_inputs(source: null)).sharperOff, SharperOff.noSize);
      expect(planPicture(_inputs(view: null)).isOriginal, isTrue);
    });

    test('an integrated chip, or Linux and macOS: off by default, within the 1440 line cap once turned on', () {
      for (final gpu in [PictureGpu.integrated, PictureGpu.unknown]) {
        final plan = planPicture(_inputs(gpu: gpu));
        expect(plan.isOriginal, isTrue, reason: '$gpu');
        expect(plan.sharperOff, SharperOff.byDefault);
        expect(plan.mpvOptions(PictureContent.flat), {'scale': 'bilinear', 'vf': ''});
        final on = planPicture(_inputs(gpu: gpu, settings: const VideoPictureSettings(sharper: true)));
        expect(on.texture, (width: 2560, height: 1438));
        expect(on.sharper, isTrue);
      }
      // On by default only on a card with memory of its own, the kind it was measured on
      expect(planPicture(_inputs()).texture, (width: 3200, height: 1798));
      expect(planPicture(_inputs()).sharper, isTrue);
      expect(planPicture(_inputs(settings: const VideoPictureSettings(sharper: false))).sharperOff, SharperOff.setting);
      expect(
        planPicture(_inputs(gpu: PictureGpu.software, settings: const VideoPictureSettings(sharper: true))).sharperOff,
        SharperOff.software,
      );
    });
  });

  group("the graphics driver's upscaling (Windows)", () {
    PicturePlan driver({
      ({int width, int height})? source = (width: 854, height: 480),
      VideoPictureSettings settings = _driverOn,
      DriverUpscaler? offered = DriverUpscaler.nvidia,
      String? hwdec = 'd3d11va',
      String? gamma = 'bt.1886',
      bool refused = false,
      bool windows = true,
    }) => planPicture(
      _inputs(
        source: source,
        settings: settings,
        windows: windows,
        offered: offered,
        hwdec: hwdec,
        gamma: gamma,
        refused: refused,
      ),
    );

    test('asked for a flat SDR video the card decodes, smaller than the view, at the scale of its size on screen', () {
      final plan = driver();
      expect(plan.texture, (width: 3200, height: 1798));
      expect(plan.upscaler, DriverUpscaler.nvidia);
      expect(plan.filter, 'd3d11vpp=scaling-mode=nvidia:scale=3.7458');
      expect(plan.mpvOptions(PictureContent.flat), {
        'scale': 'spline36',
        'vf': 'd3d11vpp=scaling-mode=nvidia:scale=3.7458',
      });
      expect(plan.driverOff, isNull);
      expect(driver(source: (width: 1280, height: 720)).filter, 'd3d11vpp=scaling-mode=nvidia:scale=2.5000');
      expect(driver(offered: DriverUpscaler.intel).filter, startsWith('d3d11vpp=scaling-mode=intel:'));
    });

    test('with the sharper picture off: the texture still at the size on screen, the bilinear scaler', () {
      final plan = driver(settings: const VideoPictureSettings(sharper: false, driverUpscaling: true));
      expect(plan.texture, (width: 3200, height: 1798));
      expect(plan.mpvOptions(PictureContent.flat), {
        'scale': 'bilinear',
        'vf': 'd3d11vpp=scaling-mode=nvidia:scale=3.7458',
      });
      expect(plan.sharperOff, SharperOff.setting);
    });

    test('on by default since the owner validated it, and each reason it is not asked', () {
      expect(const VideoPictureSettings().driverUpscaling, isNull);
      expect(const VideoPictureSettings().driverOn, isTrue);
      expect(const VideoPictureSettings(driverUpscaling: false).driverOn, isFalse);
      // The default asks for nothing the driver did not accept
      expect(driver(settings: const VideoPictureSettings()).upscaler, DriverUpscaler.nvidia);
      expect(driver(settings: const VideoPictureSettings(), offered: null).filter, isNull);
      expect(const VideoPictureSettings().sharper, isNull);
      expect(const VideoPictureSettings().sharperOn(PictureGpu.dedicated), isTrue);
      expect(const VideoPictureSettings().sharperOn(PictureGpu.integrated), isFalse);
      expect(const VideoPictureSettings().sharperOn(PictureGpu.unknown), isFalse);
      expect(const VideoPictureSettings().sharperOn(PictureGpu.software), isFalse);
      expect(driver(settings: const VideoPictureSettings(driverUpscaling: false)).driverOff, DriverOff.setting);
      expect(driver(windows: false).driverOff, DriverOff.notWindows);
      expect(driver(offered: null).driverOff, DriverOff.notOffered);
      expect(driver(refused: true).driverOff, DriverOff.refused);
      expect(driver(source: (width: 3840, height: 2160)).driverOff, DriverOff.notLarger);
      expect(driver(gamma: 'pq').driverOff, DriverOff.hdr);
      expect(driver(gamma: 'hlg').driverOff, DriverOff.hdr);
      expect(driver(hwdec: 'd3d11va-copy').driverOff, DriverOff.decoding);
      expect(driver(hwdec: 'no').driverOff, DriverOff.decoding);
      expect(driver(hwdec: null).driverOff, DriverOff.decoding);
      expect(driver(source: (width: 2560, height: 1600)).driverOff, DriverOff.sourceSize);
      expect(driver(source: (width: 200, height: 112)).driverOff, DriverOff.sourceSize);
      for (final plan in [driver(gamma: 'pq'), driver(refused: true)]) {
        expect(plan.filter, isNull);
        expect(plan.mpvOptions(PictureContent.flat), {'scale': 'spline36', 'vf': ''});
      }
    });
  });

  group('the driver upscaling by default (not set): asked at the first video it suits, never at another', () {
    PictureInputs notAsked({
      ({int width, int height})? source = (width: 854, height: 480),
      VideoPictureSettings settings = const VideoPictureSettings(),
      String? hwdec = 'd3d11va',
      String? gamma = 'bt.1886',
      bool headset = false,
      PictureContent content = PictureContent.flat,
      bool windows = true,
      bool vendorAppReady = true,
      bool vendorAppRead = true,
    }) => _inputs(
      content: content,
      source: source,
      settings: settings,
      windows: windows,
      known: false,
      hwdec: hwdec,
      gamma: gamma,
      headset: headset,
      vendorAppReady: vendorAppReady,
      vendorAppRead: vendorAppRead,
    );

    test('a flat SDR video the card decodes, of 144 to 1440 lines, enlarged: worth asking', () {
      expect(driverWorthAsking(notAsked()), isTrue);
      final plan = planPicture(notAsked());
      // Nothing asked of mpv before the driver answers: the sharper picture alone, the reason told
      expect(plan.filter, isNull);
      expect(plan.sharper, isTrue);
      expect(plan.driverOff, DriverOff.notAsked);
      expect(driverWorthAsking(notAsked(source: (width: 1920, height: 1080))), isTrue);
    });

    test("each condition the lot has keeps the driver from being asked, and the video's own reason is told", () {
      final cases = <String, (PictureInputs, DriverOff?)>{
        'not Windows': (notAsked(windows: false), DriverOff.notWindows),
        "the user's off": (notAsked(settings: const VideoPictureSettings(driverUpscaling: false)), DriverOff.setting),
        'HDR (PQ)': (notAsked(gamma: 'pq'), DriverOff.hdr),
        'HDR (HLG)': (notAsked(gamma: 'hlg'), DriverOff.hdr),
        'copied back': (notAsked(hwdec: 'd3d11va-copy'), DriverOff.decoding),
        'the processor decodes': (notAsked(hwdec: 'no'), DriverOff.decoding),
        'more than 1440 lines': (notAsked(source: (width: 2560, height: 1600)), DriverOff.sourceSize),
        'less than 144 lines': (notAsked(source: (width: 200, height: 112)), DriverOff.sourceSize),
        'as large as the view': (notAsked(source: (width: 3840, height: 2160)), DriverOff.notLarger),
        'the headset view': (notAsked(headset: true), DriverOff.headset),
        'an AV2 companion': (notAsked(content: PictureContent.av2), DriverOff.content),
        '360°': (notAsked(content: PictureContent.spherical), DriverOff.content),
        'Spatial 2.5D': (notAsked(content: PictureContent.spatial), DriverOff.content),
      };
      for (final MapEntry(key: name, value: (inputs, off)) in cases.entries) {
        expect(driverWorthAsking(inputs), isFalse, reason: name);
        expect(planPicture(inputs).driverOff, off, reason: name);
        expect(planPicture(inputs).filter, isNull, reason: name);
      }
      // With the sharper picture off, the video still counts as enlarged for the driver's reasons
      final sharperOff = notAsked(settings: const VideoPictureSettings(sharper: false));
      expect(driverWorthAsking(sharperOff), isTrue);
      expect(planPicture(sharperOff).texture, isNull, reason: 'no texture for a driver that did not answer');
    });

    test('an NVIDIA card whose NVIDIA app does not show Super Resolution as on: neither asked nor set by default, the '
        'sharper picture kept', () {
      final waiting = notAsked(vendorAppReady: false);
      expect(driverWorthAsking(waiting), isFalse, reason: 'the driver is not asked for a filter it would not upscale');
      expect(planPicture(waiting).driverOff, DriverOff.vendorApp);
      final accepted = planPicture(waiting.withOffer(DriverUpscaler.nvidia));
      expect(accepted.filter, isNull, reason: "the video processor's plain scaling is no better than spline36");
      expect(accepted.sharper, isTrue);
      expect(accepted.texture, (width: 3200, height: 1798));
      expect(accepted.driverOff, DriverOff.vendorApp);
      // A reason of the video itself is told first
      expect(planPicture(notAsked(vendorAppReady: false, gamma: 'pq')).driverOff, DriverOff.hdr);
    });

    test('an NVIDIA app setting that could not be read: neither asked nor said to be asked, the sharper picture '
        'kept', () {
      final unread = notAsked(vendorAppReady: false, vendorAppRead: false);
      expect(driverWorthAsking(unread), isFalse, reason: 'the driver is not asked before the setting is read');
      final plan = planPicture(unread);
      expect(plan.driverOff, DriverOff.vendorAppUnread, reason: 'not notAsked: nothing is asked of the driver');
      expect(plan.sharper, isTrue);
      expect(plan.filter, isNull);
      expect(planPicture(unread.withOffer(DriverUpscaler.nvidia)).driverOff, DriverOff.vendorAppUnread);
      expect(planPicture(notAsked(vendorAppReady: false, vendorAppRead: false, gamma: 'pq')).driverOff, DriverOff.hdr);
    });

    test('accepted: the filter, as for the setting turned on; refused: the video as before', () {
      final accepted = planPicture(notAsked().withOffer(DriverUpscaler.nvidia));
      expect(accepted.filter, 'd3d11vpp=scaling-mode=nvidia:scale=3.7458');
      final refused = planPicture(_inputs(source: (width: 854, height: 480), windows: true));
      expect(refused.driverOff, DriverOff.notOffered);
      expect(refused.filter, isNull);
    });
  });

  group("the lines of mpv's log", () {
    // As mpv gave them in the runs of 28 November 2026 (pass C on the RTX 4060 Laptop, d3d11vpp at VERBOSE)
    const recorded = [
      ('cplayer', 'Set property: vf="d3d11vpp=scaling-mode=nvidia:scale=3.7471" -> 1'),
      ('vf', 'User filter list:'),
      ('vf', 'd3d11vpp (d3d11vpp.00)'),
      ('vf', '[d3d11vpp] 854x480 d3d11[nv12] bt.709<path> CL=mpeg2<path> crop=854x480+0+0 A=none'),
      ('d3d11vpp', 'Found 1 rate conversion caps for progressive frame. Looking for caps=0.'),
      ('d3d11vpp', '● 0: processor_caps=0x17 past_frames=2 future_frames=1 itelecine_caps=0 custom_rate_count=6'),
      ('vf', '[out] 3200x1798 d3d11[nv12] bt.709<path> CL=mpeg2<path> A=none'),
    ];

    test('the driver took NVIDIA RTX Super Resolution: the line of the runs', () {
      expect(
        driverSignalOf('d3d11vpp', 'NVIDIA RTX Super Resolution enabled.'),
        const DriverSignal(DriverSignalKind.enabled, upscaler: DriverUpscaler.nvidia),
      );
      expect(
        driverSignalOf('d3d11vpp', 'NVIDIA RTX Super Resolution enabled.\n'),
        const DriverSignal(DriverSignalKind.enabled, upscaler: DriverUpscaler.nvidia),
      );
      for (final (prefix, text) in recorded) {
        expect(driverSignalOf(prefix, text), isNull, reason: '$prefix: $text');
      }
    });

    test('Intel Video Super Resolution, the refusals and the failures of the filter (the words of mpv)', () {
      expect(
        driverSignalOf('d3d11vpp', 'Intel Video Super Resolution enabled.'),
        const DriverSignal(DriverSignalKind.enabled, upscaler: DriverUpscaler.intel),
      );
      expect(
        driverSignalOf('d3d11vpp', 'Failed to enable NVIDIA RTX Super Resolution: The parameter is incorrect.'),
        const DriverSignal(
          DriverSignalKind.refused,
          upscaler: DriverUpscaler.nvidia,
          reason: 'The parameter is incorrect.',
        ),
      );
      expect(
        driverSignalOf('d3d11vpp', 'Failed to enable Intel Video Super Resolution: E_INVALIDARG'),
        const DriverSignal(DriverSignalKind.refused, upscaler: DriverUpscaler.intel, reason: 'E_INVALIDARG'),
      );
      expect(
        driverSignalOf('vf', "Creating filter 'd3d11vpp' failed."),
        const DriverSignal(DriverSignalKind.filterFailed, reason: "Creating filter 'd3d11vpp' failed."),
      );
      expect(
        driverSignalOf('vf', 'Disabling filter d3d11vpp.00 because it has failed.')?.kind,
        DriverSignalKind.filterFailed,
      );
      // Another filter, or the same words from another module
      expect(driverSignalOf('vf', "Creating filter 'lavfi' failed."), isNull);
      expect(driverSignalOf('cplayer', 'NVIDIA RTX Super Resolution enabled.'), isNull);
      expect(driverSignalOf('d3d11vpp', 'NVIDIA RTX Video HDR enabled.'), isNull);
    });

    test('a software OpenGL renderer: the warning of mpv on the Linux package checks (llvmpipe)', () {
      expect(isSoftwareRendererLine('libmpv_render', 'Suspected software renderer or indirect context.'), isTrue);
      expect(isSoftwareRendererLine('libmpv_render', 'Suspected software renderer or indirect context.\n'), isTrue);
      expect(isSoftwareRendererLine('libmpv_render', 'Detected suspected software renderer.'), isFalse);
      expect(isSoftwareRendererLine('cplayer', 'Suspected software renderer or indirect context.'), isFalse);
      expect(isSoftwareRendererLine('cplayer', 'Sending hook command failed. Removing hook.'), isFalse);
    });

    test('the filter and the levels of the log', () {
      expect(driverFilter(DriverUpscaler.nvidia, 2), 'd3d11vpp=scaling-mode=nvidia:scale=2.0000');
      expect(driverMsgLevel, 'all=warn,d3d11vpp=v');
    });
  });

  group('the settings file', () {
    late Directory folder;

    setUp(() async {
      folder = await Directory.systemTemp.createTemp('video_picture_test');
      VideoPictureStore.folder = () async => folder;
      VideoPictureStore.forget();
    });

    tearDown(() async {
      VideoPictureStore.forget();
      await folder.delete(recursive: true);
    });

    test('the defaults without a file: the sharper picture not set, the driver upscaling off, no probe', () async {
      await VideoPictureStore.load();
      expect(VideoPictureStore.settings.value, const VideoPictureSettings());
      expect(VideoPictureStore.settings.value.sharper, isNull);
      expect(VideoPictureStore.probe.value, isNull);
    });

    test(
      'the sharper picture not set is not written, and an answer that only held that time stays in memory',
      () async {
        await VideoPictureStore.setDriverUpscaling(false);
        for (final reason in ['decoding', 'no-answer', 'failed']) {
          await VideoPictureStore.remember(DriverProbeResult(key: 'k', reason: reason));
          expect(VideoPictureStore.probe.value!.lasting, isFalse, reason: reason);
          final json = jsonDecode(File(p.join(folder.path, VideoPictureStore.fileName)).readAsStringSync());
          expect(json, {'version': 2, 'driverUpscaling': false}, reason: reason);
          expect(VideoPictureStore.probe.value?.reason, reason, reason: 'kept for the session');
        }
        // A refusal with mpv's own reason, or the filter mpv could not make, holds until the card or driver changes
        await VideoPictureStore.remember(const DriverProbeResult(key: 'k', reason: 'E_INVALIDARG'));
        expect(VideoPictureStore.probe.value!.lasting, isTrue);
        expect(const DriverProbeResult(key: 'k', reason: 'filter').lasting, isTrue);
        VideoPictureStore.forget();
        await VideoPictureStore.load();
        expect(VideoPictureStore.probe.value, const DriverProbeResult(key: 'k', reason: 'E_INVALIDARG'));
        expect(VideoPictureStore.settings.value.sharper, isNull);

        // A file of the first builds of the lot, with an answer that only held that time: not believed
        File(p.join(folder.path, VideoPictureStore.fileName)).writeAsStringSync(
          jsonEncode({
            'sharper': true,
            'probe': {'key': 'k', 'upscaler': null, 'reason': 'no-answer'},
          }),
        );
        VideoPictureStore.forget();
        await VideoPictureStore.load();
        expect(VideoPictureStore.probe.value, isNull);
        expect(VideoPictureStore.settings.value.sharper, isTrue);
      },
    );

    test('kept and read again, with what the probe found for the card', () async {
      await VideoPictureStore.setSharper(false);
      await VideoPictureStore.setDriverUpscaling(true);
      await VideoPictureStore.remember(const DriverProbeResult(key: 'k', upscaler: DriverUpscaler.nvidia));
      final json = jsonDecode(File(p.join(folder.path, VideoPictureStore.fileName)).readAsStringSync());
      expect(json, {
        'version': 2,
        'sharper': false,
        'driverUpscaling': true,
        'probe': {'key': 'k', 'upscaler': 'nvidia', 'reason': null},
      });

      VideoPictureStore.forget();
      await VideoPictureStore.load();
      expect(VideoPictureStore.settings.value, const VideoPictureSettings(sharper: false, driverUpscaling: true));
      expect(VideoPictureStore.probe.value, const DriverProbeResult(key: 'k', upscaler: DriverUpscaler.nvidia));
      expect(VideoPictureStore.probe.value!.offered, isTrue);
    });

    test(
      "the driver upscaling: the user's off kept, the default not written, the old files' false not a choice",
      () async {
        await VideoPictureStore.setDriverUpscaling(false);
        VideoPictureStore.forget();
        await VideoPictureStore.load();
        expect(VideoPictureStore.settings.value.driverUpscaling, isFalse, reason: "the user's off, never overridden");
        expect(VideoPictureStore.settings.value.driverOn, isFalse);

        await VideoPictureStore.setDriverUpscaling(null);
        final json = jsonDecode(File(p.join(folder.path, VideoPictureStore.fileName)).readAsStringSync());
        expect(json, {'version': 2}, reason: 'the default is not written');
        VideoPictureStore.forget();
        await VideoPictureStore.load();
        expect(VideoPictureStore.settings.value.driverUpscaling, isNull);
        expect(VideoPictureStore.settings.value.driverOn, isTrue);

        // The test builds of 28 November 2026 wrote false whether or not the user set it, and no version
        File(p.join(folder.path, VideoPictureStore.fileName)).writeAsStringSync(jsonEncode({'driverUpscaling': false}));
        VideoPictureStore.forget();
        await VideoPictureStore.load();
        expect(VideoPictureStore.settings.value.driverUpscaling, isNull);
        File(p.join(folder.path, VideoPictureStore.fileName)).writeAsStringSync(jsonEncode({'driverUpscaling': true}));
        VideoPictureStore.forget();
        await VideoPictureStore.load();
        expect(VideoPictureStore.settings.value.driverUpscaling, isTrue, reason: 'true was always the user');
      },
    );

    test('a probe the app did not live through: read at the next start as interrupted, kept for that card', () async {
      await VideoPictureStore.setSharper(true);
      await VideoPictureStore.markProbing('k');
      final file = File(p.join(folder.path, VideoPictureStore.fileName));
      expect(jsonDecode(file.readAsStringSync()), {'version': 2, 'sharper': true, 'probing': 'k'});

      // The app closed there: the next start knows the probe did not finish
      VideoPictureStore.forget();
      await VideoPictureStore.load();
      final interrupted = VideoPictureStore.probe.value!;
      expect(interrupted, const DriverProbeResult(key: 'k', reason: 'interrupted'));
      expect(interrupted.lasting, isTrue, reason: 'not asked again by default');
      expect(interrupted.interrupted, isTrue);
      expect(interrupted.refusedForGood, isFalse, reason: 'the user may still turn it on to ask again');
      expect(VideoPictureStore.settings.value.sharper, isTrue);

      // An answer clears the mark; a probe that ended without one too
      await VideoPictureStore.markProbing('k');
      await VideoPictureStore.remember(const DriverProbeResult(key: 'k', upscaler: DriverUpscaler.nvidia));
      expect(jsonDecode(file.readAsStringSync()), contains('probe'));
      expect(jsonDecode(file.readAsStringSync()), isNot(contains('probing')));
      await VideoPictureStore.markProbing('k2');
      await VideoPictureStore.endProbing();
      expect(jsonDecode(file.readAsStringSync()), isNot(contains('probing')));
      VideoPictureStore.forget();
      await VideoPictureStore.load();
      expect(VideoPictureStore.probe.value, const DriverProbeResult(key: 'k', upscaler: DriverUpscaler.nvidia));
    });

    test('saves asked at once are written one after the other, the last values on disk', () async {
      await VideoPictureStore.load();
      // Each write asks for the folder first; a slow folder shows whether two writes run at once
      var writing = 0;
      var most = 0;
      VideoPictureStore.folder = () async {
        most = writing + 1 > most ? writing + 1 : most;
        writing++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        writing--;
        return folder;
      };
      final saves = [
        for (var i = 0; i < 20; i++) ...[
          VideoPictureStore.setSharper(i.isEven),
          VideoPictureStore.setDriverUpscaling(i.isOdd),
          VideoPictureStore.remember(DriverProbeResult(key: 'k$i', upscaler: DriverUpscaler.nvidia)),
        ],
        VideoPictureStore.setDriverUpscaling(false),
      ];
      await Future.wait(saves);
      final file = File(p.join(folder.path, VideoPictureStore.fileName));
      expect(jsonDecode(file.readAsStringSync()), {
        'version': 2,
        'sharper': false,
        'driverUpscaling': false,
        'probe': {'key': 'k19', 'upscaler': 'nvidia', 'reason': null},
      });
      expect(File('${file.path}.tmp').existsSync(), isFalse);
      expect(most, 1, reason: 'never two writes of the same temporary file at once');
    });

    test('a damaged file gives the defaults', () async {
      File(p.join(folder.path, VideoPictureStore.fileName)).writeAsStringSync('{not json');
      await VideoPictureStore.load();
      expect(VideoPictureStore.settings.value, const VideoPictureSettings());
    });

    test('a probe that found nothing keeps its reason', () {
      const result = DriverProbeResult(key: 'k', reason: 'decoding');
      expect(DriverProbeResult.fromJson(result.toJson()), result);
      expect(result.offered, isFalse);
      expect(DriverProbeResult.fromJson('nothing'), isNull);
      expect(DriverProbeResult.fromJson({'upscaler': 'nvidia'}), isNull);
    });
  });
}
