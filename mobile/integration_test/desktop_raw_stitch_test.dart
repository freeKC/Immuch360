// The raw files of the 360 cameras stitched on the sphere by the 360° player route (desktop parity lot S2), on macOS
// (renderer C's stitches ported to Metal, media_kit_360 patch 22) and on Linux (renderer C on Mesa's llvmpipe): the
// same test on both, whose records a job of the desktop workflow compares (.github/desktop/packaging/
// raw_stitch_compare.py). Three raw files, each as the app sends it to the route (its RawVideoPlan, the rawProjection
// JSON the viewer makes), written as y4m clips in the test's temporary folder (the macOS debug app runs in its
// sandbox, which reads no file of the repository):
// - an Insta360 X3 side by side file (the nominal Mei calibration at squares of 256, one stream of 512 x 256);
// - an Insta360 split pair (two files of 256 x 256, the equidistant calibration of a real X3's V1 string): both
//   streams stacked in one player by lavfi-complex "[vid1] [vid2] hstack [vo]" with the second file as an external
//   track, as on every computer whose players do not pair (Linux and macOS);
// - the two EAC tracks of a GoPro MAX (624 x 192: faces of 192, split faces overlapping by 24, the MAX's table),
//   stacked the same way. A y4m holds one track, so the two tracks are two files here (layout twoFiles); a real .360
//   holds both in one file, which changes only how mpv opens them, not the stacked frame renderer C stitches.
// Each stream's colour is its own position: red across, green down, blue the stream (70 for the first, 190 for the
// second). For views turned by known angles, the five pixels of the plugin's probe are checked against the app's CPU
// reference of the stitch (RawVideoPlan.sampler, the steps the shaders follow, read bilinear from the same pictures):
// every channel within 12 of 255 (the y4m's limited range BT.601 round trip, its chroma of 2 x 2 pixels and the GPU's
// filter). The route must attach renderer C (not show the file as recorded), stack the two streams (the step "stacked",
// mpv's lavfi-complex set) and draw the stacked frame (512 and 1248 wide: under 1280, as an mpv without colour tags
// takes a wider picture for BT.709, which 0.34 of the Ubuntu 22.04 runner does for the stacked frame, and these clips
// are BT.601). Whether this libmpv stacks at all is asked of it first, with a player of its own (the two files of the
// pair, lavfi-complex with hstack): Linux's must, and the Mac's must too since the app takes libmpv-macos-20261206-4 of
// immuch360/libmpv-builds, the first macOS build with FFmpeg's hstack filter (libmpv-macos-20261113-2 had none: desktop
// parity lots S2 and M2). Where a libmpv does not stack, the test fails, and still records the route's own fallback:
// one lens, the frame of one stream, its half of the sphere as the CPU reference has it, the other half black. The
// decoding speed of a runner is not what this test is about: mpv's counters of dropped frames read as none to the
// route's switch, which keeps the path it tried first (raw_two_stream_switch_test.dart covers the switch), and the
// route's renderer probe is given no frame rate, so it keeps renderer C's tier (renderer_probe_test.dart of the plugin
// covers its verdicts). The page is laid out in a box of 800 x 450 so that the output, and so the probe's places, are
// the same on every system. A screenshot of each clip ahead and behind is kept for a person to look at: macOS by the CI
// step's watcher (packaging/macos/sphere_shots.py --name immuch360-raw-stitch, screencapture), Linux by ImageMagick's
// import.
// Run in the macOS and Linux jobs of the desktop workflow (steps "Raw 360° files stitched in a built app"):
//   flutter test integration_test/desktop_raw_stitch_test.dart -d macos   (or -d linux under xvfb-run)
// Skipped on Windows, whose route test of raw files is the owner's (desktop_raw_two_lens_test.dart).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/desktop/video/decoder_measure.dart';
import 'package:immich_mobile/desktop/video/desktop_player.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/gpu_decoders.dart';
import 'package:immich_mobile/desktop/video/raw_two_stream_switch.dart';
import 'package:immich_mobile/desktop/video/raw_two_streams.dart';
import 'package:immich_mobile/desktop/video/render/sphere_renderer.dart';
import 'package:immich_mobile/desktop/video/spherical_player_route.dart';
import 'package:immich_mobile/domain/models/sphere_coverage.dart';
import 'package:immich_mobile/domain/models/stereo_layout.dart';
import 'package:immich_mobile/domain/services/player_events_hub.dart';
import 'package:immich_mobile/domain/services/raw/dual_fisheye_math.dart';
import 'package:immich_mobile/domain/services/raw/gopro_eac.dart';
import 'package:immich_mobile/domain/services/raw/insta360_trailer.dart';
import 'package:immich_mobile/domain/services/raw/raw_360_detection.dart';
import 'package:immich_mobile/domain/services/raw/raw_sampler.dart';
import 'package:immich_mobile/domain/services/raw/raw_video_plan.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/platform/spherical_video_api.g.dart' show SphericalVideoEvents;
import 'package:integration_test/integration_test.dart';
import 'package:logging/logging.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/sphere.dart';

class _Session implements SphericalVideoEvents {
  @override
  void closed(StereoLayout stereoLayout, SphereCoverage coverage) {}

  @override
  void stabilizationChanged(bool enabled) {}

  @override
  void motionChanged(bool enabled) {}
}

/// The direction a pixel of the output shows, longitude and latitude in degrees: renderer C's view
/// (common/renderer/projection_view.h of media_kit_360), the first row the top of the view
(double, double) _direction(double yaw, double pitch, double fov, int width, int height, int x, int y) {
  final half = math.tan(fov * math.pi / 360);
  final aspect = width / height;
  final tx = (x + 0.5) / width;
  final ty = (y + 0.5) / height;
  final rx = -half * aspect + 2 * half * aspect * tx;
  final ry = half - 2 * half * ty;
  const rz = 1.0;
  final cy = math.cos(yaw * math.pi / 180);
  final sy = math.sin(yaw * math.pi / 180);
  final cp = math.cos(pitch * math.pi / 180);
  final sp = math.sin(pitch * math.pi / 180);
  final dx = cy * rx - sy * sp * ry + sy * cp * rz;
  final dy = cp * ry + sp * rz;
  final dz = -sy * rx - cy * sp * ry + cy * cp * rz;
  final n = math.sqrt(dx * dx + dy * dy + dz * dz);
  return (math.atan2(dx, dz) * 180 / math.pi, math.asin(dy / n) * 180 / math.pi);
}

/// The places of the probe's five pixels (ProjectionRenderer::ReadProbe, rows from the top of the view)
List<(int, int)> _probePoints(int width, int height) => [
  (width ~/ 2, height ~/ 2),
  (width ~/ 2, height ~/ 8),
  (width ~/ 2, height - height ~/ 8 - 1),
  (width ~/ 8, height ~/ 2),
  (width - width ~/ 8 - 1, height ~/ 2),
];

/// The colour of pixel (x, y) of stream [stream] of [width] x [height]: red across, green down, blue the stream
(int, int, int) _coded(int x, int y, int width, int height, int stream) =>
    (((x + 0.5) / width * 255).round(), ((y + 0.5) / height * 255).round(), stream == 0 ? 70 : 190);

/// A stream as the CPU reference reads it
RgbaTexture _texture(int width, int height, int stream) {
  final rgba = Uint8List(4 * width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final (r, g, b) = _coded(x, y, width, height, stream);
      final at = 4 * (y * width + x);
      rgba[at] = r;
      rgba[at + 1] = g;
      rgba[at + 2] = b;
      rgba[at + 3] = 255;
    }
  }
  return (rgba: rgba, width: width, height: height);
}

/// A y4m clip of [seconds] at 5 frames a second of one still picture, 4:2:0 with the chroma of each 2 x 2 pixels
/// averaged (C420jpeg; the pictures are smooth, so the colours keep within a level or two, and the clips stay under
/// 40 MB), BT.601 limited range (what mpv takes for a picture of at most 576 lines without colour tags), written frame
/// by frame. At one frame a second the plugin of the Linux runner drew a fifth of the frames and its probe judged the
/// view too slow (Desktop CI run 47604374845)
void _writeY4m(String path, RgbaTexture picture, int seconds) {
  final (:rgba, :width, :height) = picture;
  final chroma = (width ~/ 2) * (height ~/ 2);
  final planes = Uint8List(width * height + 2 * chroma);
  final u = Float64List(width * height);
  final v = Float64List(width * height);
  for (var i = 0; i < width * height; i++) {
    final r = rgba[4 * i] / 255;
    final g = rgba[4 * i + 1] / 255;
    final b = rgba[4 * i + 2] / 255;
    planes[i] = (16 + 65.481 * r + 128.553 * g + 24.966 * b).round().clamp(0, 255);
    u[i] = 128 - 37.797 * r - 74.203 * g + 112.0 * b;
    v[i] = 128 + 112.0 * r - 93.786 * g - 18.214 * b;
  }
  for (var y = 0; y < height ~/ 2; y++) {
    for (var x = 0; x < width ~/ 2; x++) {
      final at = [
        for (final (dx, dy) in const [(0, 0), (1, 0), (0, 1), (1, 1)]) (2 * y + dy) * width + 2 * x + dx,
      ];
      final i = y * (width ~/ 2) + x;
      planes[width * height + i] = (at.fold(0.0, (sum, j) => sum + u[j]) / 4).round().clamp(0, 255);
      planes[width * height + chroma + i] = (at.fold(0.0, (sum, j) => sum + v[j]) / 4).round().clamp(0, 255);
    }
  }
  final file = File(path).openSync(mode: FileMode.write);
  try {
    file.writeStringSync('YUV4MPEG2 W$width H$height F5:1 Ip A1:1 C420jpeg\n');
    for (var frame = 0; frame < 5 * seconds; frame++) {
      file.writeStringSync('FRAME\n');
      file.writeFromSync(planes);
    }
  } finally {
    file.closeSync();
  }
}

/// What the CPU reference of the stitch shows in the direction (longitude, latitude) in degrees, read bilinear from
/// [textures] as the GPU samples; with [alone], what it shows with stream [alone] decoded alone, as the one lens step
/// draws it: a fisheye pair with the other lens left out (the lens decoded taken wherever it sees, its blend weight
/// aside), an EAC pair black on the faces of the other track
List<double> _expected(
  RawVideoPlan plan,
  List<RgbaTexture> textures,
  double longitude,
  double latitude, {
  int alone = -1,
}) {
  var sampler = plan.sampler;
  final calibration = plan.calibration;
  if (alone >= 0 && calibration != null) {
    final textureOfLens = plan.textureOfLens ?? const [0, 1];
    sampler = FisheyePairSampler(
      calibration,
      regions: [
        for (final texture in textureOfLens)
          // A texture no stream has: the lens is left out
          (texture: texture == alone ? texture : 99, x: 0.0, y: 0.0, width: 1.0, height: 1.0),
      ],
      textureSizes: sampler.textureSizes,
    );
  }
  final colour = Float64List(3);
  final sizes = sampler.textureSizes;
  final samples = sampler.sample(longitude * math.pi / 180, latitude * math.pi / 180);
  if (alone >= 0 && samples.any((sample) => sample.texture != alone)) {
    return [0, 0, 0];
  }
  for (final sample in samples) {
    final texture = textures[sample.texture];
    final size = sizes[sample.texture];
    addBilinearRgba(
      texture,
      sample.x * texture.width / size.width,
      sample.y * texture.height / size.height,
      sample.weight,
      colour,
    );
  }
  return [colour[0], colour[1], colour[2]];
}

/// A raw file of the test: its plan, the JSON the route gets, its streams and the stacked frame's width
class _Clip {
  _Clip(this.name, this.plan, this.json, this.textures, this.frameWidth);

  final String name;
  final RawVideoPlan plan;
  final String json;
  final List<RgbaTexture> textures;
  final int frameWidth;

  bool get twoStreams => textures.length == 2;
}

/// The MAX's view to camera table (goProViewToCamera of a 4096 x 1344 MAX), for faces of another size
final _maxTable = goProViewToCamera(const GoProEacGeometry(trackWidth: 4096, trackHeight: 1344));

/// The V1 calibration string of a real X3 (the equidistant model), as the app's test fixture x3OffsetV1 has it
const _x3OffsetV1 =
    '2_2905.880_2960.630_3009.220_0.171_0.125_89.532_2897.780_8937.430_3000.010_-0.013_-0.020_89.463_11904_5952_2887';

const _box = Size(800, 450);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'raw 360 files of three cameras play stitched on the sphere',
    (tester) async {
      final out = Directory(
        Platform.environment['IMMUCH360_RAW_STITCH_OUT'] ?? '${Directory.systemTemp.path}/immuch360-raw-stitch',
      )..createSync(recursive: true);
      final clips = Directory('${out.path}/clips')..createSync(recursive: true);
      final record = <String, Object?>{'pid': pid, 'system': Platform.operatingSystem};
      final progress = File('${out.path}/progress.txt');
      void note(String what) =>
          progress.writeAsStringSync('${DateTime.now().toIso8601String()} $what\n', mode: FileMode.append, flush: true);
      final failures = <String>[];

      // The three raw files, as the viewer plans them
      final x3Picture = _texture(512, 256, 0);
      final x3Path = '${clips.path}/x3-side-by-side.y4m';
      _writeY4m(x3Path, x3Picture, 40);
      final x3 = RawVideoPlan(
        kind: RawMediaKind.insta360Video,
        layout: RawVideoLayout.sideBySide,
        camera: 'Insta360 X3',
        tracks: const [RawVideoTrack(file: 0, videoTrack: 0, width: 512, height: 256)],
        calibration: nominalX3(256),
        url: x3Path,
        trackOrderSource: 'single',
      );
      final pairPictures = [_texture(256, 256, 0), _texture(256, 256, 1)];
      final pairPaths = ['${clips.path}/VID_pair_00_.y4m', '${clips.path}/VID_pair_10_.y4m'];
      for (var i = 0; i < 2; i++) {
        _writeY4m(pairPaths[i], pairPictures[i], 40);
      }
      final pair = RawVideoPlan(
        kind: RawMediaKind.insta360Video,
        layout: RawVideoLayout.twoFiles,
        camera: 'Insta360 X3',
        tracks: const [
          RawVideoTrack(file: 0, videoTrack: 0, width: 256, height: 256),
          RawVideoTrack(file: 1, videoTrack: 0, width: 256, height: 256),
        ],
        calibration: calibrationForFrame(parseInsta360OffsetV1(_x3OffsetV1)!, 256),
        textureOfLens: const [0, 1],
        url: pairPaths[0],
        secondUrl: pairPaths[1],
        trackOrderSource: 'fileName',
      );
      final goProPictures = [_texture(624, 192, 0), _texture(624, 192, 1)];
      final goProPaths = ['${clips.path}/gopro-track-0.y4m', '${clips.path}/gopro-track-1.y4m'];
      for (var i = 0; i < 2; i++) {
        _writeY4m(goProPaths[i], goProPictures[i], 40);
      }
      final goPro = RawVideoPlan(
        kind: RawMediaKind.goProVideo,
        layout: RawVideoLayout.twoFiles,
        camera: 'GoPro MAX',
        tracks: const [
          RawVideoTrack(file: 0, videoTrack: 0, width: 624, height: 192),
          RawVideoTrack(file: 1, videoTrack: 0, width: 624, height: 192),
        ],
        eac: const GoProEacGeometry(trackWidth: 624, trackHeight: 192),
        viewToCamera: _maxTable,
        url: goProPaths[0],
        secondUrl: goProPaths[1],
        trackOrderSource: 'goPro',
      );
      final cases = [
        _Clip('x3-side-by-side', x3, x3.toNativeJson(), [x3Picture], 512),
        _Clip('x3-split-pair', pair, pair.toNativeJson(), pairPictures, 512),
        // A .360 holds its two tracks in one file (layout twoTracks); as two y4m files here the JSON says twoFiles,
        // which the checks of RawVideoPlan.toNativeJson keep for fisheye pairs: written without them
        _Clip('gopro-max-eac', goPro, encodeRawProjection(goPro.toNativeMap()), goProPictures, 1248),
      ];
      note('clips written');

      setUpDesktopVideo();
      expect(desktopVideoAvailable, isTrue, reason: 'libmpv loaded');

      // Does this libmpv stack two streams? The pair's files, lavfi-complex with hstack, in a player of its own
      Future<String> stackedWidth() async {
        final player = Player();
        try {
          final native = player.platform! as NativePlayer;
          await native.setProperty('external-files', pairPaths[1]);
          await native.setProperty('lavfi-complex', '[vid1] [vid2] hstack [vo]');
          await player.open(Media(pairPaths[0]), play: false);
          for (var i = 0; i < 100; i++) {
            final width = await native.getProperty('video-params/w');
            if (width.isNotEmpty) {
              return width;
            }
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          return '';
        } finally {
          await player.dispose();
        }
      }

      final probedWidth = await stackedWidth();
      final stacks = probedWidth == '512';
      record['libmpvStacks'] = {'width': probedWidth, 'stacks': stacks};
      note('this libmpv stacks two streams: $stacks ($probedWidth)');
      if (!stacks) {
        failures.add(
          'this libmpv does not stack two streams with hstack (${probedWidth.isEmpty ? 'no frame' : probedWidth} wide)',
        );
      }
      final state = Directory('${out.path}/state')..createSync(recursive: true);
      SphereRendererStore.folder = () async => state;
      // Automatic, as a user's: the start tier of the GPU is what the plugin picks (PluginTier.startFor)
      await SphereRendererStore.saveChoice(SphereRendererChoice.automatic);
      PlayerEventsHub.setUpSpherical(_Session());
      final container = ProviderContainer();
      PluginRenderer? renderer;
      PlaybackEngine? engine;
      // The switch keeps its measures in the test's own folder: the measures of the build decide the first time
      final twoStreams = TwoStreamSwitch(
        store: TwoStreamMeasureStore(folder: () async => state),
        decoderMeasures: DecoderMeasureStore(folder: () async => state),
      );
      final dependencies = SphericalPlayerDependencies(
        resolve: (source) async => source.path,
        pluginFor: (player) {
          engine = player;
          final videoController = player.videoController;
          if (videoController == null) {
            return null;
          }
          return renderer = PluginRenderer.forController(
            videoController,
            maxOutputHeight: DesktopPlayerOptions.maxRenderHeight,
            adapter: DesktopGpuDecoders.pluginAdapter,
          );
        },
        twoStreams: () => twoStreams,
        // No drop read: a slow runner must not move the stack to another path while the views are checked
        readMpv: (player, name) async {
          if (name == 'frame-drop-count' || name == 'decoder-frame-drop-count') {
            return '0';
          }
          final native = player.videoController?.player.platform;
          return native is NativePlayer ? native.getProperty(name) : '';
        },
        // No rate to measure against: the renderer probe keeps the tier whatever frames a runner's mpv delivers (the
        // Ubuntu 22.04 runner gave 1.6 of these clips' 5 frames a second, drawn in 1.6 ms each), and still logs them
        framesPerSecond: (_) async => null,
        appVersion: () async => 'raw-stitch-test',
      );
      Future<String> readMpv(String property) async {
        try {
          final native = engine?.videoController?.player.platform;
          return native is NativePlayer ? await native.getProperty(property) : '';
        } catch (_) {
          return '';
        }
      }

      var openArgs = SphericalPlayerArgs(url: x3Path, title: 'raw clip');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: EasyLocalization(
            supportedLocales: locales.values.toList(),
            path: translationsPath,
            startLocale: locales.values.first,
            fallbackLocale: locales.values.first,
            saveLocale: false,
            useFallbackTranslations: true,
            assetLoader: const CodegenLoader(),
            child: Builder(
              builder: (context) => MaterialApp(
                debugShowCheckedModeBanner: false,
                localizationsDelegates: context.localizationDelegates,
                supportedLocales: context.supportedLocales,
                locale: context.locale,
                // The same box on every system: the same output, the same places of the probe
                builder: (context, child) => Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(width: _box.width, height: _box.height, child: child),
                ),
                home: Builder(
                  builder: (context) => Scaffold(
                    body: Center(
                      child: TextButton(
                        onPressed: () => unawaited(
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => DesktopSphericalPlayerPage(args: openArgs, dependencies: dependencies),
                            ),
                          ),
                        ),
                        child: const Text('open'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(seconds: 1));
      await tester.pump();

      DesktopSphericalPlayerPageState page() =>
          tester.state<DesktopSphericalPlayerPageState>(find.byType(DesktopSphericalPlayerPage));
      Future<void> wait(Duration duration) async {
        final end = DateTime.now().add(duration);
        while (DateTime.now().isBefore(end)) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump();
        }
      }

      /// A screenshot for a person to look at: macOS by the CI step's watcher (the sandboxed app cannot run
      /// screencapture), Linux by ImageMagick's import
      Future<String?> screenshot(String name) async {
        if (Platform.isLinux) {
          final shot = await Process.run('import', ['-window', 'root', '${out.path}/$name.png']);
          return shot.exitCode == 0 ? '$name.png' : null;
        }
        File('${out.path}/$name.request.json').writeAsStringSync(jsonEncode({'name': name, 'pid': pid}));
        final done = File('${out.path}/$name.done');
        for (var i = 0; i < 300 && !done.existsSync(); i++) {
          await wait(const Duration(milliseconds: 100));
        }
        return done.existsSync() ? '$name.png' : null;
      }

      /// Closes the page with its close button, as the user does: paused first, so that the controls show (they hide
      /// while a video plays); by the navigator when the button could not be reached
      Future<void> closePage() async {
        await page().controller.pause();
        await wait(const Duration(seconds: 1));
        await tester.tap(find.byKey(const Key('spherical_close')), warnIfMissed: false);
        await wait(const Duration(seconds: 2));
        if (find.byType(DesktopSphericalPlayerPage).evaluate().isNotEmpty) {
          note('closed by the navigator: the close button was not reached');
          Navigator.of(tester.element(find.byType(DesktopSphericalPlayerPage))).pop();
          await wait(const Duration(seconds: 2));
        }
      }

      // The route's log in the progress file; its probe's verdicts to keep the tier counted
      var keeps = 0;
      final logs = Logger.root.onRecord.listen((record) {
        if (record.loggerName == 'SphericalPlayer' && record.message.startsWith('Renderer probe at ')) {
          if (record.message.endsWith(', keep')) {
            keeps++;
          }
        }
        note('log ${record.loggerName}: ${record.message}');
      });

      var copied = 0;
      final sources = <String>{};
      void count(ProjectionStats? stats) {
        if (stats != null) {
          copied += stats.copiedFrames;
          if (stats.frameSource != null) {
            sources.add(stats.frameSource!);
          }
        }
      }

      const views = <(String, double, double, double)>[
        ('ahead', 0, 0, 90),
        ('right', 90, 0, 90),
        ('behind', 180, 0, 90),
        ('left-up', -60, 30, 90),
        ('down', 30, -50, 100),
      ];

      for (final clip in cases) {
        final clipRecord = <String, Object?>{};
        record[clip.name] = clipRecord;
        openArgs = SphericalPlayerArgs(url: clip.plan.url, title: clip.name, rawProjection: clip.json);
        final keepsBefore = keeps;
        renderer = null;
        engine = null;
        await tester.tap(find.text('open'));
        await tester.pump();
        note('${clip.name}: opened');
        // Until renderer C draws: at most 60 s
        for (var i = 0; i < 600 && (renderer == null || !renderer!.attached); i++) {
          await wait(const Duration(milliseconds: 100));
        }
        final plugin = renderer;
        // The clip starts again at its end: a slow runner reads past its 40 s (the Ubuntu 22.04 runner reached the
        // GoPro clip's fifth view 53 s after it opened, and the stacked pair drew nothing more there: Desktop CI runs
        // 47630723210 and 47636065821, desktop parity lot S3)
        await engine?.videoController?.player.setPlaylistMode(PlaylistMode.single);
        clipRecord['attached'] = plugin?.attached ?? false;
        clipRecord['glRenderer'] = plugin?.glRenderer;
        clipRecord['tier'] = plugin?.tier?.name;
        clipRecord['step'] = '${page().rawStep}';
        if (plugin == null || !plugin.attached) {
          failures.add('${clip.name}: renderer C did not attach (${page().rendering}, ${page().rawStep})');
          await closePage();
          continue;
        }
        // The page's renderer probe reads the plugin's counts over the first seconds of playback (a stack's once the
        // switch measured it keeps up), and a read of the test would take its frames: the views wait for its verdict
        // to keep the tier, which the route logs (a verdict that steps down measures again), 90 s at most
        final kept = DateTime.now().add(const Duration(seconds: 90));
        while (keeps <= keepsBefore && DateTime.now().isBefore(kept) && !(page().rendering?.isFlat ?? true)) {
          await wait(const Duration(milliseconds: 250));
        }
        clipRecord['probeKept'] = keeps > keepsBefore;
        if (keeps <= keepsBefore) {
          failures.add('${clip.name}: no verdict of the renderer probe to keep the tier (${page().rendering})');
        }
        clipRecord['afterProbe'] = page().rendering?.toString();
        clipRecord['stepAfterMeasure'] = '${page().rawStep}';
        clipRecord['lavfiComplex'] = await readMpv('lavfi-complex');
        clipRecord['mpvFrame'] = '${await readMpv('video-params/w')}x${await readMpv('video-params/h')}';
        if (page().rendering?.isFlat ?? true) {
          failures.add('${clip.name}: the view went flat: ${page().rendering}');
        }
        // The stream drawn alone where this libmpv cannot stack, -1 when both are
        var alone = -1;
        if (clip.twoStreams && stacks) {
          if (page().rawStep?.mode != RawMode.stacked) {
            failures.add('${clip.name}: the two streams are not stacked: ${page().rawStep}');
          }
          if (!(clipRecord['lavfiComplex'] as String? ?? '').contains('hstack')) {
            failures.add('${clip.name}: no hstack in lavfi-complex: ${clipRecord['lavfiComplex']}');
          }
        } else if (clip.twoStreams) {
          // The route's fallback where the libmpv has no hstack: one lens, with the phones' words for it
          final step = page().rawStep;
          if (step?.mode != RawMode.oneLens || step!.streams.length != 1) {
            failures.add('${clip.name}: without hstack, not one lens: $step');
          } else {
            alone = step.streams.single;
          }
          clipRecord['oneLens'] = alone;
        }
        final frameWidth = alone < 0 ? clip.frameWidth : clip.textures[alone].width;
        // The clip plays on (the same still picture five times a second): each new frame is a draw, which carries the
        // probe's pixels asked for; a paused frame is drawn again on Linux only when the view changes

        final viewRecords = <String, Object?>{};
        clipRecord['views'] = viewRecords;
        for (final (name, yaw, pitch, fov) in views) {
          plugin.setView(PluginView(yaw: yaw, pitch: pitch, fov: fov), moving: false);
          ProjectionStats? stats;
          // Up to ten tries: the Ubuntu 22.04 runner's mpv once gave no frame and no probe through five of them, at
          // the fifth view of the third clip (Desktop CI run 47630723210, desktop parity lot S3)
          var attempts = 0;
          // What the plugin drew while no probe came, for the record of a view without one
          var frames = 0;
          var redraws = 0;
          for (var attempt = 0; attempt < 10 && stats?.probe == null; attempt++) {
            attempts = attempt + 1;
            await wait(const Duration(milliseconds: 700));
            // A view a twentieth of a degree aside, then the view again after the probe is asked: that change is a
            // draw even when no new frame comes (the Ubuntu 22.04 runner's mpv delivered under two a second and
            // once none for 7 s, Desktop CI run 47613177993), and a draw of the aside view would differ by a third
            // of a pixel
            plugin.setView(
              PluginView(yaw: yaw + (attempt.isEven ? 0.05 : -0.05), pitch: pitch, fov: fov),
              moving: false,
            );
            await wait(const Duration(milliseconds: 300));
            final asked = await plugin.stats(probe: true);
            count(asked);
            plugin.setView(PluginView(yaw: yaw, pitch: pitch, fov: fov), moving: false);
            // The probe comes with the first draw after it was asked: read until it is there, 5 s at most. A single
            // read 700 ms later missed a probe drawn after it, and the request of the next try then took that probe
            // with its own answer and dropped it, try after try (the GoPro clip on llvmpipe, Desktop CI runs
            // 50087207380 and 50236366582: ten tries without a probe)
            final drawn = DateTime.now().add(const Duration(seconds: 5));
            do {
              await wait(const Duration(milliseconds: 100));
              stats = await plugin.stats();
              count(stats);
              frames += stats?.frames ?? 0;
              redraws += stats?.redraws ?? 0;
            } while (stats?.probe == null && DateTime.now().isBefore(drawn));
          }
          final probe = stats?.probe;
          final width = stats?.outputWidth ?? 0;
          final height = stats?.outputHeight ?? 0;
          if (probe == null || probe.length != 5 || width < 2 || height < 2) {
            failures.add(
              '${clip.name} $name: no probe in $attempts tries ($frames new frames and $redraws redraws drawn '
              'meanwhile, error "${stats?.error}")',
            );
            continue;
          }
          if (stats!.frameWidth != frameWidth) {
            failures.add(
              '${clip.name} $name: a frame of ${stats.frameWidth} x ${stats.frameHeight} drawn, not $frameWidth wide',
            );
          }
          final seen = <List<int>>[];
          final wanted = <List<double>>[];
          var worst = 0.0;
          final points = _probePoints(width, height);
          for (var i = 0; i < 5; i++) {
            final pixel = probe[i];
            final rgb = [pixel & 0xff, (pixel >> 8) & 0xff, (pixel >> 16) & 0xff];
            final (longitude, latitude) = _direction(yaw, pitch, fov, width, height, points[i].$1, points[i].$2);
            final want = _expected(clip.plan, clip.textures, longitude, latitude, alone: alone);
            seen.add(rgb);
            wanted.add([for (final value in want) (value * 10).round() / 10]);
            final off = [for (var c = 0; c < 3; c++) (rgb[c] - want[c]).abs()].reduce(math.max);
            worst = math.max(worst, off);
            if (off > 12) {
              failures.add(
                '${clip.name} $name: probe $i shows $rgb, the CPU reference of the stitch '
                '${want.map((v) => v.round()).toList()} (direction ${longitude.toStringAsFixed(1)}, '
                '${latitude.toStringAsFixed(1)})',
              );
            }
          }
          viewRecords[name] = {
            'view': [yaw, pitch, fov],
            'attempts': attempts,
            'output': [width, height],
            'frame': [stats.frameWidth, stats.frameHeight],
            'probe': seen,
            'reference': wanted,
            'worst': worst.round(),
          };
          note('${clip.name} $name: ${viewRecords[name]}');
          if (name == 'ahead' || name == 'behind') {
            viewRecords['$name-shot'] = await screenshot('${clip.name}-$name');
          }
        }
        await closePage();
      }

      record['copiedFrames'] = copied;
      record['frameSource'] = sources.toList();
      if (Platform.isMacOS && copied != 0) {
        failures.add('$copied frames of mpv copied on their way to the Metal pass (${sources.join(', ')})');
      }
      record['failures'] = failures;
      File(
        '${out.path}/record.json',
      ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(record).replaceAll(clips.path, '<clips>'));
      // ignore: avoid_print
      print('RAW_STITCH ${jsonEncode(record).replaceAll(clips.path, '<clips>')}');
      File('${out.path}/record.done').writeAsStringSync('done');
      // The clips are written again by each run: not kept
      clips.deleteSync(recursive: true);

      await logs.cancel();
      PlayerEventsHub.setUpSpherical(null);
      expect(failures, isEmpty);
    },
    skip: !(Platform.isMacOS || Platform.isLinux),
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
