// The picture of a flat video as the controller of the flat view asks it (video_picture.dart, MediaKitVideoPlayerController
// .setPictureView): after the view's size rests, for the player held; nothing for a controller whose view never tells
// a size (the 360° player, the Spatial page, the Quest's films) nor for an AV2 video; given back before the player goes
// to the pool or to the headset view; on Windows the driver's filter where the probe found it and the settings ask for
// it, with what mpv says of it, and taken off when the driver refuses it.

import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/video/desktop_player.dart';
import 'package:immich_mobile/desktop/video/driver_upscaling_probe.dart';
import 'package:immich_mobile/desktop/video/media_kit_controller_adapter.dart';
import 'package:immich_mobile/desktop/video/nvidia_app_setting.dart';
import 'package:immich_mobile/desktop/video/player_pool.dart';
import 'package:immich_mobile/desktop/video/player_resource_options.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';
import 'package:logging/logging.dart';
import 'package:native_video_player/native_video_player.dart';

import 'fake_playback_engine.dart';

class _PictureEngine extends FakePlaybackEngine implements PictureEngine {
  _PictureEngine(int number) : super(PlayerKind.playback, number);

  final applied = <(PicturePlan, PictureContent)>[];
  final properties = <String, String>{'video-params/gamma': 'bt.1886'};
  final signals = StreamController<DriverSignal>.broadcast(sync: true);
  PicturePlan _plan = PicturePlan.original;

  @override
  Future<void> applyPicture(PicturePlan plan, PictureContent content) async {
    applied.add((plan, content));
    _plan = content == PictureContent.flat ? plan : PicturePlan.original;
    // mpv's vf as a run time set leaves it
    properties['vf'] = _plan.filter ?? '';
  }

  @override
  PicturePlan get appliedPicture => _plan;

  @override
  Stream<DriverSignal> get driverSignals => signals.stream;

  @override
  final ValueNotifier<bool> softwareRenderer = ValueNotifier(false);

  @override
  Future<String> mpvProperty(String name) async => properties[name] ?? '';

  @override
  Future<void> dispose() async {
    await signals.close();
    await super.dispose();
  }
}

/// The registry of the owner's laptop (lots/DESK-VSR-READ, try of 23 December 2026): the Intel chip, a virtual monitor
/// and the NVIDIA card, whose two values of Super Resolution are [xen] and [val]
class _LaptopRegistry implements AdapterRegistry {
  String xen = '0x80000001';
  String val = '0x4';

  @override
  Future<List<String>> subkeys() async => ['0000', '0001', '0002', 'Configuration', 'Properties'];

  @override
  Future<String?> value(String subkey, String name) async => switch ((subkey, name)) {
    ('0000', matchingDeviceIdValue) => r'pci\ven_8086&dev_a7a8',
    ('0001', matchingDeviceIdValue) => r'root\metavirtualmonitor',
    ('0002', matchingDeviceIdValue) => r'pci\ven_10de&dev_28a0&subsys_299d1043',
    ('0002', superResolutionValue) => xen,
    ('0002', superResolutionLevelValue) => val,
    _ => null,
  };
}

/// The key the driver's answer is kept with on the owner's laptop (desktop_video_picture.json of the try)
const _laptopKey = '10de:28a0:32.0.16.1656:NVIDIA GeForce RTX 4060 Laptop GPU';

Future<String> _asIs(VideoSource source) async => source.path;

/// The media bridge's address of a video (VideoSource.init of a file reads the disk, which fake time never sees end)
const _bridge = 'http://127.0.0.1:41000/token/smb-1';

void main() {
  late List<_PictureEngine> made;

  setUp(() {
    made = [];
    // No file: the settings stay in memory, without a read or a write of the disk that fake time would never see end
    VideoPictureStore.folder = () async => throw const FileSystemException('no folder in this test');
    VideoPictureStore.forget();
    MediaKitVideoPlayerController.pictureGpu = () async => PictureGpu.dedicated;
    DriverUpscalingProbe.forget();
    DriverUpscalingProbe.cardKey = () async => 'card';
    DriverUpscalingProbe.runner = (key) async => DriverProbeResult(key: key, upscaler: DriverUpscaler.nvidia);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    desktopResourceOptions.clear();
    VideoPictureStore.forget();
    DriverUpscalingProbe.forget();
    DriverUpscalingProbe.runner = null;
    NvidiaAppSetting.forget();
  });

  /// A controller over a pool of picture engines, made in the zone of the test's fake time as the pool's own futures
  /// must be
  MediaKitVideoPlayerController controller() {
    final pool = PlayerPool(
      create: (kind) async {
        final engine = _PictureEngine(made.length + 1)..autoLoad = const Duration(seconds: 10);
        engine.autoSize = (width: 640, height: 360);
        made.add(engine);
        return engine;
      },
      maxIdle: 1,
    );
    return MediaKitVideoPlayerController(pool: pool, resolve: _asIs, positionInterval: Duration.zero);
  }

  /// Loads [path], a URL, in [video] and lets the view's size rest
  void load(FakeAsync async, MediaKitVideoPlayerController video, String path) {
    unawaited(
      VideoSource.init(path: path, type: VideoSourceType.network).then((source) => video.loadVideoSource(source)),
    );
    async.flushMicrotasks();
    async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
    async.flushMicrotasks();
  }

  // The Windows session of 1 Dec 2026 (store/m2/release-57/video-viewer.md item 8): a dark window image about 0.8 s
  // after the open. The plan's line says when it came against the load and the first frame, and how long it took.
  test('the picture line says when it came against the load and the first frame, at the fine level', () {
    fakeAsync((async) {
      final level = Logger.root.level;
      Logger.root.level = Level.ALL;
      final lines = <String>[];
      final subscription = Logger.root.onRecord
          .where((record) => record.level == Level.FINE && record.message.startsWith('Picture: '))
          .listen((record) => lines.add(record.message));
      final video = controller();
      video.setPictureView((width: 1920, height: 1080));
      unawaited(
        VideoSource.init(path: '$_bridge/small.mp4', type: VideoSourceType.network).then(video.loadVideoSource),
      );
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 11));
      async.flushMicrotasks();
      unawaited(video.play());
      video.setPictureView((width: 1600, height: 900));
      async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
      async.flushMicrotasks();
      // The fake player shows its first frame as the file opens, before the first plan
      expect(lines, [
        matches(RegExp(r'^Picture: .*, applied in \d+ ms, \d+ ms after the load \(first frame at \d+ ms\), paused$')),
        matches(RegExp(r'^Picture: .*, applied in \d+ ms, \d+ ms after the load \(first frame at \d+ ms\), playing$')),
      ]);
      unawaited(subscription.cancel());
      Logger.root.level = level;
      video.dispose();
      async.flushMicrotasks();
    });
  });

  test('a video smaller than the view: the texture at its size on screen with the sharper scaler', () {
    fakeAsync((async) {
      final video = controller();
      video.setPictureView((width: 1920, height: 1080));
      load(async, video, '$_bridge/small.mp4');

      final engine = made.single;
      final (plan, content) = engine.applied.single;
      expect(content, PictureContent.flat);
      expect(plan.texture, (width: 1920, height: 1080));
      expect(plan.mpvOptions(content), {'scale': 'spline36', 'vf': ''});
      expect(video.picture.value?.plan, plan);

      // The window resized: one new texture once its size rests
      video.setPictureView((width: 1280, height: 720));
      async.elapse(const Duration(milliseconds: 100));
      video.setPictureView((width: 1600, height: 900));
      async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
      async.flushMicrotasks();
      expect(engine.applied.map((entry) => entry.$1.texture), [
        (width: 1920, height: 1080),
        (width: 1600, height: 900),
      ]);

      // Given back before the player goes back to the pool
      video.dispose();
      async.flushMicrotasks();
      expect(engine.applied.last.$1, PicturePlan.original);
      expect(engine.appliedPicture.isOriginal, isTrue);
    });
  });

  test('a controller whose view tells no size (360°, Spatial, the Quest) leaves its player as it is', () {
    fakeAsync((async) {
      final video = controller();
      load(async, video, '$_bridge/small.mp4');
      expect(made.single.applied, isEmpty);
      expect(video.picture.value, isNull);
      video.dispose();
      async.flushMicrotasks();
      expect(made.single.applied, isEmpty);
    });
  });

  test('a video as large as the view, or an AV2 video, is drawn as before', () {
    fakeAsync((async) {
      final video = controller();
      video.setPictureView((width: 640, height: 360));
      load(async, video, '$_bridge/small.mp4');
      expect(made.single.applied, isEmpty);
      expect(video.picture.value?.plan.sharperOff, SharperOff.notLarger);

      const companion = 'http://127.0.0.1:50123/token/video.y4m';
      desktopResourceOptions[companion] = {'vf': 'format=yuv420p'};
      video.setPictureView((width: 1920, height: 1080));
      unawaited(
        VideoSource.init(
          path: companion,
          type: VideoSourceType.network,
        ).then((source) => video.loadVideoSource(source)),
      );
      async.flushMicrotasks();
      async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
      async.flushMicrotasks();
      expect(made.single.applied, isEmpty);
      expect(video.picture.value?.plan.sharperOff, SharperOff.content);
      video.dispose();
      async.flushMicrotasks();
    });
  });

  test('the headset view takes the player: the picture of the pool meanwhile, the sharper one after', () {
    fakeAsync((async) {
      final video = controller();
      video.setPictureView((width: 1920, height: 1080));
      load(async, video, '$_bridge/small.mp4');
      final engine = made.single;
      expect(engine.appliedPicture.sharper, isTrue);

      unawaited(video.holdPicture(true));
      async.flushMicrotasks();
      expect(engine.appliedPicture.isOriginal, isTrue);
      expect(video.picture.value?.plan.sharperOff, SharperOff.headset);

      unawaited(video.holdPicture(false));
      async.flushMicrotasks();
      expect(engine.appliedPicture.texture, (width: 1920, height: 1080));
      video.dispose();
      async.flushMicrotasks();
    });
  });

  test('mpv says it draws through a software OpenGL renderer: the player given back, the reason told', () {
    fakeAsync((async) {
      final video = controller();
      video.setPictureView((width: 1920, height: 1080));
      load(async, video, '$_bridge/small.mp4');
      final engine = made.single;
      expect(engine.appliedPicture.sharper, isTrue);

      // As DesktopPlayer marks it on mpv's warning (isSoftwareRendererLine)
      engine.softwareRenderer.value = true;
      async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
      async.flushMicrotasks();
      expect(engine.appliedPicture.isOriginal, isTrue);
      expect(video.picture.value?.plan.sharperOff, SharperOff.software);
      video.dispose();
      async.flushMicrotasks();
    });
  });

  test('turned off in the settings: the player as before', () {
    fakeAsync((async) {
      final video = controller();
      video.setPictureView((width: 1920, height: 1080));
      load(async, video, '$_bridge/small.mp4');
      final engine = made.single;
      unawaited(VideoPictureStore.setSharper(false));
      async.flushMicrotasks();
      async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
      async.flushMicrotasks();
      expect(engine.appliedPicture.isOriginal, isTrue);
      expect(video.picture.value?.plan.sharperOff, SharperOff.setting);
      video.dispose();
      async.flushMicrotasks();
    });
  });

  group("on Windows, the graphics driver's upscaling", () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.windows);

    /// The calls of [engine] that would restart or move the video: a new open, a stop, a seek, a pause
    List<String> restarts(FakePlaybackEngine engine, int from) => engine.calls
        .skip(from)
        .where((call) => call.startsWith('open') || call == 'stop' || call.startsWith('seek') || call == 'pause')
        .toList();

    test('on by default: asked of the driver at the first video it suits, in the background, the video as it is '
        'until the driver accepts', () {
      fakeAsync((async) {
        final answer = Completer<DriverProbeResult>();
        var probes = 0;
        DriverUpscalingProbe.runner = (key) {
          probes++;
          return answer.future;
        };
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));
        load(async, video, '$_bridge/small.mp4');
        final engine = made.single..hwdec.value = 'd3d11va';
        unawaited(video.play());
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(probes, 1, reason: 'the first video it suits asks the driver');
        expect(
          engine.calls.where((call) => call.startsWith('open')),
          hasLength(1),
          reason: 'the video opened as today',
        );
        expect(engine.calls.last, 'play', reason: 'nothing waited for the driver');
        expect(engine.appliedPicture.sharper, isTrue);
        expect(engine.appliedPicture.filter, isNull, reason: 'nothing asked of mpv before the driver answers');
        expect(video.picture.value?.plan.driverOff, DriverOff.notAsked);

        // The driver answers a long while later: the filter comes in at run time, the video not opened again
        final calls = engine.calls.length;
        async.elapse(const Duration(seconds: 20));
        answer.complete(const DriverProbeResult(key: 'card', upscaler: DriverUpscaler.nvidia));
        async.flushMicrotasks();
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(engine.appliedPicture.filter, 'd3d11vpp=scaling-mode=nvidia:scale=3.0000');
        expect(restarts(engine, calls), isEmpty);
        expect(probes, 1);
        expect(VideoPictureStore.settings.value.driverUpscaling, isNull, reason: 'still the default, not a choice');
        video.dispose();
        async.flushMicrotasks();
      });
    });

    test('on by default: a refusal, or no answer, leaves the video untouched, and is not asked again this session', () {
      for (final refusal in [
        const DriverProbeResult(key: 'card', reason: 'E_INVALIDARG'),
        const DriverProbeResult(key: 'card', reason: DriverProbeReason.noAnswer),
      ]) {
        fakeAsync((async) {
          VideoPictureStore.forget();
          DriverUpscalingProbe.forget();
          made.clear();
          var probes = 0;
          DriverUpscalingProbe.runner = (key) async {
            probes++;
            return refusal;
          };
          final video = controller();
          video.setPictureView((width: 1920, height: 1080));
          load(async, video, '$_bridge/small.mp4');
          final engine = made.single..hwdec.value = 'd3d11va';
          async.elapse(MediaKitVideoPlayerController.pictureDelay * 4);
          async.flushMicrotasks();
          expect(probes, 1, reason: refusal.reason);
          expect(engine.appliedPicture.filter, isNull, reason: refusal.reason);
          expect(engine.appliedPicture.sharper, isTrue, reason: refusal.reason);
          expect(video.picture.value?.plan.driverOff, DriverOff.notOffered, reason: refusal.reason);

          // The next video of the session: not asked again
          unawaited(
            VideoSource.init(path: '$_bridge/next.mp4', type: VideoSourceType.network).then(video.loadVideoSource),
          );
          async.flushMicrotasks();
          async.elapse(const Duration(seconds: 12));
          async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
          async.flushMicrotasks();
          expect(probes, 1, reason: refusal.reason);
          video.dispose();
          async.flushMicrotasks();
        });
      }
    });

    test('on by default: a driver that never answers holds nothing back, and is given up after the limit', () {
      fakeAsync((async) {
        var probes = 0;
        DriverUpscalingProbe.runner = (key) {
          probes++;
          return Completer<DriverProbeResult>().future;
        };
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));
        load(async, video, '$_bridge/small.mp4');
        final engine = made.single..hwdec.value = 'd3d11va';
        unawaited(video.play());
        async.elapse(const Duration(seconds: 5));
        async.flushMicrotasks();
        expect(probes, 1);
        expect(DriverUpscalingProbe.running.value, isTrue);
        expect(video.picture.value?.plan.driverOff, DriverOff.notAsked);
        async.elapse(const Duration(minutes: 2));
        async.flushMicrotasks();
        expect(probes, 1, reason: 'not asked again by default');
        expect(DriverUpscalingProbe.running.value, isFalse, reason: 'the menu no longer says it is asking');
        expect(VideoPictureStore.probe.value?.reason, DriverProbeReason.interrupted);
        expect(engine.calls.last, 'play');
        expect(engine.appliedPicture.sharper, isTrue);
        expect(engine.appliedPicture.filter, isNull);
        expect(video.picture.value?.plan.driverOff, DriverOff.notOffered);
        video.dispose();
        async.flushMicrotasks();
        expect(engine.appliedPicture.isOriginal, isTrue);
      });
    });

    test('on by default with an NVIDIA card: only where the NVIDIA app shows RTX Video Super Resolution as on; a '
        "user's own on is not held back", () {
      const key = '10de:28e0:32.0.15.6094:NVIDIA GeForce RTX 4060 Laptop GPU';
      for (final (setting, settings, asked, filter) in [
        (VendorAppSetting.unknown, const VideoPictureSettings(), 0, false),
        (VendorAppSetting.off, const VideoPictureSettings(), 0, false),
        (VendorAppSetting.on, const VideoPictureSettings(), 1, true),
        (VendorAppSetting.off, const VideoPictureSettings(driverUpscaling: true), 1, true),
      ]) {
        fakeAsync((async) {
          final name = '$setting, ${settings.driverUpscaling}';
          VideoPictureStore.forget();
          DriverUpscalingProbe.forget();
          NvidiaAppSetting.forget();
          made.clear();
          var reads = 0;
          NvidiaAppSetting.reader = (device) async {
            reads++;
            expect(device, 0x28e0);
            return setting;
          };
          DriverUpscalingProbe.cardKey = () async => key;
          var probes = 0;
          DriverUpscalingProbe.runner = (key) async {
            probes++;
            return DriverProbeResult(key: key, upscaler: DriverUpscaler.nvidia);
          };
          VideoPictureStore.settings.value = settings;
          final video = controller();
          video.setPictureView((width: 1920, height: 1080));
          load(async, video, '$_bridge/small.mp4');
          final engine = made.single..hwdec.value = 'd3d11va';
          async.elapse(MediaKitVideoPlayerController.pictureDelay * 4);
          async.flushMicrotasks();
          expect(probes, asked, reason: name);
          expect(engine.appliedPicture.filter != null, filter, reason: name);
          expect(engine.appliedPicture.sharper, isTrue, reason: name);
          if (!filter) {
            expect(video.picture.value?.plan.driverOff, DriverOff.vendorApp, reason: name);
          }
          expect(reads > 0, settings.driverUpscaling == null, reason: '$name: read only for the default');
          video.dispose();
          async.flushMicrotasks();
        });
      }
      DriverUpscalingProbe.cardKey = () async => 'card';
    });

    test('another card than NVIDIA: the NVIDIA app is neither read nor said, the driver asked as before', () {
      const key = '8086:a788:31.0.101.5333:Intel(R) UHD Graphics';
      fakeAsync((async) {
        var reads = 0;
        NvidiaAppSetting.reader = (device) async {
          reads++;
          return VendorAppSetting.on;
        };
        final level = Logger.root.level;
        Logger.root.level = Level.ALL;
        final lines = <String>[];
        final subscription = Logger.root.onRecord
            .where((record) => record.loggerName == 'NvidiaAppSetting')
            .listen((record) => lines.add(record.message));
        DriverUpscalingProbe.cardKey = () async => key;
        var probes = 0;
        DriverUpscalingProbe.runner = (key) async {
          probes++;
          return DriverProbeResult(key: key, upscaler: DriverUpscaler.intel);
        };
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));
        load(async, video, '$_bridge/small.mp4');
        final engine = made.single..hwdec.value = 'd3d11va';
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 6);
        async.flushMicrotasks();
        expect(reads, 0, reason: 'no reading of the NVIDIA app for another card');
        expect(lines, isEmpty, reason: 'no line of the NVIDIA app for another card');
        expect(probes, 1);
        expect(engine.appliedPicture.filter, isNotNull);
        expect(video.picture.value?.plan.upscaler, DriverUpscaler.intel);
        expect(video.picture.value?.plan.driverOff, isNull);
        unawaited(subscription.cancel());
        Logger.root.level = level;
        video.dispose();
        async.flushMicrotasks();
      });
      DriverUpscalingProbe.cardKey = () async => 'card';
    });

    // The Windows session of 1 Dec 2026 (store/m2/release-57/video-viewer.md item 7): a fresh profile with RTX Video
    // Super Resolution on in the NVIDIA app showed "Not now: it needs RTX Video Super Resolution turned on in the
    // NVIDIA app". A reading that failed (reg.exe slow at the first run of a copy just extracted) was taken for off and
    // kept for the whole video.
    test('a fresh profile: a reading of the NVIDIA app that failed says nothing and is read again, then the driver is '
        'asked and its filter set', () {
      const key = '10de:28e0:32.0.15.6094:NVIDIA GeForce RTX 4060 Laptop GPU';
      fakeAsync((async) {
        // reg.exe answers once the copy of the app is no longer being scanned
        var answers = false;
        var reads = 0;
        NvidiaAppSetting.reader = (device) async {
          reads++;
          if (!answers) {
            throw TimeoutException('reg.exe', const Duration(seconds: 5));
          }
          return VendorAppSetting.on;
        };
        DriverUpscalingProbe.cardKey = () async => key;
        var probes = 0;
        DriverUpscalingProbe.runner = (key) async {
          probes++;
          return DriverProbeResult(key: key, upscaler: DriverUpscaler.nvidia);
        };
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));
        load(async, video, '$_bridge/small.mp4');
        final engine = made.single..hwdec.value = 'd3d11va';
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 4);
        async.flushMicrotasks();
        expect(reads, greaterThanOrEqualTo(1));
        expect(
          video.picture.value?.plan.driverOff,
          DriverOff.vendorAppUnread,
          reason: 'nothing said of a setting not read, nor of a driver asked',
        );
        expect(probes, 0, reason: 'the driver is not asked before the setting is read');

        answers = true;
        final before = reads;
        async.elapse(NvidiaAppSetting.retryAfter + MediaKitVideoPlayerController.pictureDelay * 4);
        async.flushMicrotasks();
        expect(reads, greaterThan(before), reason: 'read again without anything else changing');
        expect(probes, 1);
        expect(engine.appliedPicture.filter, isNotNull);
        expect(video.picture.value?.plan.driverOff, isNull);
        video.dispose();
        async.flushMicrotasks();
      });
      DriverUpscalingProbe.cardKey = () async => 'card';
    });

    test('a reading that keeps failing is read again a few times only, and never says "Not now"', () {
      const key = '10de:28e0:32.0.15.6094:NVIDIA GeForce RTX 4060 Laptop GPU';
      fakeAsync((async) {
        var reads = 0;
        NvidiaAppSetting.reader = (device) async {
          reads++;
          throw StateError('reg.exe listed no display adapter');
        };
        DriverUpscalingProbe.cardKey = () async => key;
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));
        load(async, video, '$_bridge/small.mp4');
        made.single.hwdec.value = 'd3d11va';
        async.elapse(const Duration(minutes: 1));
        async.flushMicrotasks();
        final settled = reads;
        // The plans of the open (the size, the decoding known) read too: the retries come on top of them
        expect(settled, inInclusiveRange(1 + NvidiaAppSetting.retries, 2 + NvidiaAppSetting.retries));
        async.elapse(const Duration(minutes: 1));
        async.flushMicrotasks();
        expect(reads, settled, reason: 'no reg.exe run every few seconds for the whole video');
        expect(video.picture.value?.plan.driverOff, DriverOff.vendorAppUnread);
        video.dispose();
        async.flushMicrotasks();
      });
      DriverUpscalingProbe.cardKey = () async => 'card';
    });

    test('the NVIDIA app is read again once the driver answered: the state comes from that reading', () {
      const key = '10de:28e0:32.0.15.6094:NVIDIA GeForce RTX 4060 Laptop GPU';
      fakeAsync((async) {
        final afters = <bool>[];
        var setting = VendorAppSetting.on;
        NvidiaAppSetting.reader = (device) async => setting;
        DriverUpscalingProbe.cardKey = () async => key;
        DriverUpscalingProbe.runner = (key) async {
          // The user turned it off in the NVIDIA app while the driver was asked
          setting = VendorAppSetting.off;
          return DriverProbeResult(key: key, upscaler: DriverUpscaler.nvidia);
        };
        final level = Logger.root.level;
        Logger.root.level = Level.ALL;
        final subscription = Logger.root.onRecord
            .where((record) => record.loggerName == 'NvidiaAppSetting')
            .listen((record) => afters.add(!record.message.contains('before the driver answered')));
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));
        load(async, video, '$_bridge/small.mp4');
        made.single.hwdec.value = 'd3d11va';
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 6);
        async.flushMicrotasks();
        expect(afters, [false, true], reason: 'one reading before the driver was asked, one once it answered');
        expect(video.picture.value?.plan.driverOff, DriverOff.vendorApp);
        unawaited(subscription.cancel());
        Logger.root.level = level;
        video.dispose();
        async.flushMicrotasks();
      });
      DriverUpscalingProbe.cardKey = () async => 'card';
    });

    // The owner's try of 23 December 2026, part 2 (lots/DESK-VSR-READ/try-part2.md): a profile that kept the driver's
    // answer of an earlier video (desktop_video_picture.json: upscaler nvidia), Super Resolution switched off in the
    // NVIDIA app (XEN 0x80000001 unchanged, VAL 0x0), the app started again: the plan still asked the NVIDIA scaling
    // of d3d11vpp and Enhance said "On, accepted by the graphics driver"
    test("a profile that kept the driver's answer, the NVIDIA app's setting read off at the next start: no NVIDIA "
        'scaling asked, "Not now"', () {
      fakeAsync((async) {
        final registry = _LaptopRegistry()..val = '0x0';
        NvidiaAppSetting.reader = (device) => NvidiaAppSetting.readFrom(registry, device);
        DriverUpscalingProbe.cardKey = () async => _laptopKey;
        var probes = 0;
        DriverUpscalingProbe.runner = (key) async {
          probes++;
          return DriverProbeResult(key: key, upscaler: DriverUpscaler.nvidia);
        };
        VideoPictureStore.probe.value = const DriverProbeResult(key: _laptopKey, upscaler: DriverUpscaler.nvidia);
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));
        load(async, video, '$_bridge/small.mp4');
        final engine = made.single..hwdec.value = 'd3d11va';
        unawaited(video.play());
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 4);
        async.flushMicrotasks();
        expect(engine.applied, isNotEmpty);
        expect(
          [for (final (plan, _) in engine.applied) ?plan.filter],
          isEmpty,
          reason: 'no plan asks the NVIDIA scaling of d3d11vpp',
        );
        expect(engine.appliedPicture.sharper, isTrue, reason: 'the sharper picture stays');
        expect(video.picture.value?.plan.upscaler, isNull);
        expect(
          video.picture.value?.plan.driverOff,
          DriverOff.vendorApp,
          reason: 'Enhance: "Not now: it needs RTX Video Super Resolution turned on in the NVIDIA app"',
        );
        expect(probes, 0, reason: 'the kept answer is not asked again');
        video.dispose();
        async.flushMicrotasks();
      });
      DriverUpscalingProbe.cardKey = () async => 'card';
    });

    test('switched off in the NVIDIA app between two videos, then back on: each video reads the setting at its open, '
        "the driver's acceptance of the video before outlives no switch", () {
      fakeAsync((async) {
        final registry = _LaptopRegistry();
        NvidiaAppSetting.reader = (device) => NvidiaAppSetting.readFrom(registry, device);
        DriverUpscalingProbe.cardKey = () async => _laptopKey;
        VideoPictureStore.probe.value = const DriverProbeResult(key: _laptopKey, upscaler: DriverUpscaler.nvidia);
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));

        void open(String name) {
          load(async, video, '$_bridge/$name.mp4');
          made.single.hwdec.value = 'd3d11va';
          async.elapse(MediaKitVideoPlayerController.pictureDelay * 4);
          async.flushMicrotasks();
        }

        open('first');
        final engine = made.single;
        expect(engine.appliedPicture.filter, 'd3d11vpp=scaling-mode=nvidia:scale=3.0000', reason: 'on with level 4');
        engine.signals.add(const DriverSignal(DriverSignalKind.enabled, upscaler: DriverUpscaler.nvidia));
        expect(video.picture.value?.driver?.kind, DriverSignalKind.enabled, reason: 'accepted by the graphics driver');

        // Switched off a few seconds later, sooner than a reading is kept
        registry.val = '0x0';
        async.elapse(const Duration(seconds: 2));
        open('second');
        expect(engine.appliedPicture.filter, isNull, reason: 'off: no NVIDIA scaling asked');
        expect(video.picture.value?.plan.driverOff, DriverOff.vendorApp, reason: '"Not now" in Enhance');
        expect(video.picture.value?.driver, isNull, reason: 'the acceptance of the first video is not said');

        // Back on at another level, without restarting the app
        registry.val = '0x5';
        async.elapse(const Duration(seconds: 2));
        open('third');
        expect(engine.appliedPicture.filter, 'd3d11vpp=scaling-mode=nvidia:scale=3.0000', reason: 'on with level 5');
        expect(video.picture.value?.plan.driverOff, isNull);
        video.dispose();
        async.flushMicrotasks();
      });
      DriverUpscalingProbe.cardKey = () async => 'card';
    });

    test('on by default: never asked for a video it would not suit, nor once the user turned it off', () {
      fakeAsync((async) {
        var probes = 0;
        DriverUpscalingProbe.runner = (key) async {
          probes++;
          return DriverProbeResult(key: key, upscaler: DriverUpscaler.nvidia);
        };
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));
        // Decoded by the processor, then HDR: neither asks the driver
        load(async, video, '$_bridge/small.mp4');
        final engine = made.single..hwdec.value = 'no';
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(video.picture.value?.plan.driverOff, DriverOff.decoding);
        engine.properties['video-params/gamma'] = 'pq';
        unawaited(
          VideoSource.init(path: '$_bridge/hdr.mp4', type: VideoSourceType.network).then(video.loadVideoSource),
        );
        async.flushMicrotasks();
        engine.hwdec.value = 'd3d11va';
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(video.picture.value?.plan.driverOff, DriverOff.hdr);
        expect(probes, 0);

        // Turned off by the user, then a video it suits: still nothing asked, nothing set
        unawaited(VideoPictureStore.setDriverUpscaling(false));
        async.flushMicrotasks();
        engine.properties['video-params/gamma'] = 'bt.1886';
        unawaited(
          VideoSource.init(path: '$_bridge/sdr.mp4', type: VideoSourceType.network).then(video.loadVideoSource),
        );
        async.flushMicrotasks();
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        video.setPictureView((width: 1920, height: 1078));
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(probes, 0);
        expect(engine.appliedPicture.filter, isNull);
        expect(video.picture.value?.plan.driverOff, DriverOff.setting);
        video.dispose();
        async.flushMicrotasks();
      });
    });

    test('a switch turned while the video plays applies to it at once: no new open, no seek, no pause', () {
      fakeAsync((async) {
        VideoPictureStore.probe.value = const DriverProbeResult(key: 'card', upscaler: DriverUpscaler.nvidia);
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));
        load(async, video, '$_bridge/small.mp4');
        final engine = made.single..hwdec.value = 'd3d11va';
        unawaited(video.play());
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(engine.appliedPicture.mpvOptions(PictureContent.flat), {
          'scale': 'spline36',
          'vf': 'd3d11vpp=scaling-mode=nvidia:scale=3.0000',
        });
        final calls = engine.calls.length;

        // The sharper picture off, as the Enhance group of the menu writes it: the scaler back, the driver's filter kept
        unawaited(VideoPictureStore.setSharper(false));
        async.flushMicrotasks();
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(engine.appliedPicture.mpvOptions(PictureContent.flat), {
          'scale': 'bilinear',
          'vf': 'd3d11vpp=scaling-mode=nvidia:scale=3.0000',
        });
        // The driver's upscaling off: the filter chain rebuilt by mpv at run time, nothing else
        unawaited(VideoPictureStore.setDriverUpscaling(false));
        async.flushMicrotasks();
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(engine.appliedPicture.isOriginal, isTrue);
        // Both on again
        unawaited(VideoPictureStore.setSharper(true));
        unawaited(VideoPictureStore.setDriverUpscaling(true));
        async.flushMicrotasks();
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(engine.appliedPicture.mpvOptions(PictureContent.flat), {
          'scale': 'spline36',
          'vf': 'd3d11vpp=scaling-mode=nvidia:scale=3.0000',
        });
        expect(restarts(engine, calls), isEmpty, reason: 'the position and the pause stay as mpv has them');
        video.dispose();
        async.flushMicrotasks();
      });
    });

    // The Windows session of 1 Dec 2026 (queue, desktop build 39): "Sharper picture" turned while the video was paused
    // changed the menu, not the picture, until a seek drew the frame again
    test('a switch turned while the video is paused draws its frame again at once, where it is', () {
      fakeAsync((async) {
        VideoPictureStore.probe.value = const DriverProbeResult(key: 'card', upscaler: DriverUpscaler.nvidia);
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));
        load(async, video, '$_bridge/small.mp4');
        final engine = made.single..hwdec.value = 'd3d11va';
        unawaited(video.play());
        async.elapse(const Duration(seconds: 2));
        async.flushMicrotasks();
        unawaited(video.pause());
        async.flushMicrotasks();
        final at = engine.position.value.inMilliseconds;
        final calls = engine.calls.length;

        unawaited(VideoPictureStore.setSharper(false));
        async.flushMicrotasks();
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(engine.appliedPicture.mpvOptions(PictureContent.flat)['scale'], 'bilinear');
        expect(restarts(engine, calls), ['seek $at'], reason: 'the paused frame drawn again, at its place');
        expect(engine.calls.skip(calls), isNot(contains('play')), reason: 'it stays paused');
        video.dispose();
        async.flushMicrotasks();
      });
    });

    test('turned on: the probe asked once, the filter set at run time, what mpv says of it told', () {
      fakeAsync((async) {
        var probes = 0;
        DriverUpscalingProbe.runner = (key) async {
          probes++;
          return DriverProbeResult(key: key, upscaler: DriverUpscaler.nvidia);
        };
        unawaited(VideoPictureStore.setDriverUpscaling(true));
        async.flushMicrotasks();
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));
        load(async, video, '$_bridge/small.mp4');
        final engine = made.single..hwdec.value = 'd3d11va';
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(probes, 1);
        expect(engine.appliedPicture.filter, 'd3d11vpp=scaling-mode=nvidia:scale=3.0000');
        expect(video.picture.value?.driver, isNull, reason: 'asked, mpv has not said yet');

        engine.signals.add(const DriverSignal(DriverSignalKind.enabled, upscaler: DriverUpscaler.nvidia));
        expect(video.picture.value?.driver?.kind, DriverSignalKind.enabled);
        // mpv's vf holds the filter: not taken for a refusal
        async.elapse(MediaKitVideoPlayerController.filterCheckDelay * 2);
        async.flushMicrotasks();
        expect(engine.appliedPicture.filter, isNotNull);
        expect(probes, 1);

        // A smaller window: the filter follows at its new scale (on battery as on the mains: the app does not read
        // the power state for it, the user's choice decides)
        video.setPictureView((width: 1280, height: 720));
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(engine.appliedPicture.filter, 'd3d11vpp=scaling-mode=nvidia:scale=2.0000');
        expect(video.picture.value?.plan.driverOff, isNull);
        video.dispose();
        async.flushMicrotasks();
        expect(engine.appliedPicture.isOriginal, isTrue);
      });
    });

    test('refused by the driver: taken off for this video, the sharper picture left, the reason told', () {
      fakeAsync((async) {
        VideoPictureStore.probe.value = const DriverProbeResult(key: 'card', upscaler: DriverUpscaler.nvidia);
        unawaited(VideoPictureStore.setDriverUpscaling(true));
        async.flushMicrotasks();
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));
        load(async, video, '$_bridge/small.mp4');
        final engine = made.single..hwdec.value = 'd3d11va';
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(engine.appliedPicture.filter, isNotNull);

        engine.signals.add(
          const DriverSignal(DriverSignalKind.refused, upscaler: DriverUpscaler.nvidia, reason: 'E_INVALIDARG'),
        );
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(engine.appliedPicture.filter, isNull);
        expect(engine.appliedPicture.sharper, isTrue);
        expect(video.picture.value?.plan.driverOff, DriverOff.refused);
        expect(video.picture.value?.driver?.reason, 'E_INVALIDARG');
        video.dispose();
        async.flushMicrotasks();
      });
    });

    test('a filter mpv did not keep (its vf read back without it) counts as refused', () {
      fakeAsync((async) {
        VideoPictureStore.probe.value = const DriverProbeResult(key: 'card', upscaler: DriverUpscaler.nvidia);
        unawaited(VideoPictureStore.setDriverUpscaling(true));
        async.flushMicrotasks();
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));
        load(async, video, '$_bridge/small.mp4');
        final engine = made.single..hwdec.value = 'd3d11va';
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(engine.appliedPicture.filter, isNotNull);
        engine.properties['vf'] = '';
        async.elapse(MediaKitVideoPlayerController.filterCheckDelay + MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(engine.appliedPicture.filter, isNull);
        expect(video.picture.value?.plan.driverOff, DriverOff.refused);
        video.dispose();
        async.flushMicrotasks();
      });
    });

    test('an HDR video, or one the card does not decode: not asked', () {
      fakeAsync((async) {
        VideoPictureStore.probe.value = const DriverProbeResult(key: 'card', upscaler: DriverUpscaler.nvidia);
        unawaited(VideoPictureStore.setDriverUpscaling(true));
        async.flushMicrotasks();
        final video = controller();
        video.setPictureView((width: 1920, height: 1080));
        load(async, video, '$_bridge/small.mp4');
        final engine = made.single..hwdec.value = 'no';
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(engine.appliedPicture.filter, isNull);
        expect(video.picture.value?.plan.driverOff, DriverOff.decoding);

        engine.properties['video-params/gamma'] = 'pq';
        unawaited(
          VideoSource.init(path: '$_bridge/hdr.mp4', type: VideoSourceType.network).then(video.loadVideoSource),
        );
        async.flushMicrotasks();
        engine.hwdec.value = 'd3d11va';
        async.elapse(MediaKitVideoPlayerController.pictureDelay * 2);
        async.flushMicrotasks();
        expect(engine.appliedPicture.filter, isNull);
        expect(video.picture.value?.plan.driverOff, DriverOff.hdr);
        video.dispose();
        async.flushMicrotasks();
      });
    });
  });
}
