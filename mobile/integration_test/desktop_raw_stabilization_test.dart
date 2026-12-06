// A raw 360 camera file stabilised with its camera's motion by the 360° player route (desktop parity lot S3): on macOS
// renderer C's stabilisation ported to Swift and drawn by the Metal stitch (media_kit_360 patch 23), on Linux renderer
// C itself (patch 19). One raw file, as the app sends it to the route (its RawVideoPlan, the rawProjection JSON the
// viewer makes, and the stabilisation table the app builds from the motion track, posted to the route's inbox as the
// platform API posts it), written as a y4m clip in the test's temporary folder (the macOS debug app runs in its sandbox,
// which reads no file of the repository):
// - an Insta360 X3 side by side file of 384 x 192 (the equidistant calibration of a real X3's V1 string, squares of
//   192), 60 s at 5 frames a second;
// - the camera turns: frame k is what the camera saw at k / 5 s while it turned about an axis near the vertical by
//   30 degrees x sin(2 pi t / 4 s), up to 9.4 degrees between two frames. Each pixel of a lens shows the direction of
//   the world it sees, coded as its colour (red x, green y, blue z of the unit direction, 127.5 + 127.5 x each): the
//   direction the lens pixel looks along, from the equidistant model, turned back by the camera's turn of that frame;
// - the table is the camera's turn undone, one correction a frame at its time (the convention of the app's tables:
//   K = R^-1, the stitch read at K^T v).
// With the switch on, the five pixels of the plugin's probe show the world's directions of the view's five places
// whatever the camera does: each within 4 degrees of its direction, at every read while the clip plays, and
// ProjectionStats counts stabilised views. With the switch off, the probe moves with the camera (more than 10 degrees
// away at some read) and shows what the clip's frames show unturned, and no view is counted. Then on again. The
// frame times the plugin reads with each probe are kept in the record, and on macOS how many frames its frame clock
// timed with mpv's target time (clockFrames, clockTargets: a raw read of ProjectionStats). As in
// desktop_raw_stitch_test.dart, mpv's counters of dropped frames read as none to the route's switch, the route's
// renderer probe is given no frame rate, and the page is laid out in a box of 800 x 450.
// Run in the macOS job of the desktop workflow (step "A raw 360° file stabilised in a built app (Metal)"):
//   flutter test integration_test/desktop_raw_stabilization_test.dart -d macos   (or -d linux under xvfb-run)
// Skipped on Windows, whose route test of raw files is the owner's (desktop_raw_two_lens_test.dart).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/desktop/video/decoder_measure.dart';
import 'package:immich_mobile/desktop/video/desktop_player.dart';
import 'package:immich_mobile/desktop/video/desktop_stabilization.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/gpu_decoders.dart';
import 'package:immich_mobile/desktop/video/raw_two_stream_switch.dart';
import 'package:immich_mobile/desktop/video/render/sphere_renderer.dart';
import 'package:immich_mobile/desktop/video/spherical_player_route.dart';
import 'package:immich_mobile/domain/models/raw/dual_fisheye_calibration.dart';
import 'package:immich_mobile/domain/models/sphere_coverage.dart';
import 'package:immich_mobile/domain/models/stereo_layout.dart';
import 'package:immich_mobile/domain/services/player_events_hub.dart';
import 'package:immich_mobile/domain/services/raw/dual_fisheye_math.dart';
import 'package:immich_mobile/domain/services/raw/insta360_trailer.dart';
import 'package:immich_mobile/domain/services/raw/raw_360_detection.dart';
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

const _width = 384;
const _height = 192;
const _square = 192;
const _framesPerSecond = 5;
const _seconds = 60;

/// The axis of the camera's turn, in the stitch's view frame (x right, y down, z forward): near the vertical
final Vec3 _axis = () {
  const x = 0.25;
  const y = 1.0;
  const z = 0.15;
  final n = math.sqrt(x * x + y * y + z * z);
  return (x: x / n, y: y / n, z: z / n);
}();

/// The camera's turn at [seconds], in radians
double _turnAt(double seconds) => 30 * math.pi / 180 * math.sin(2 * math.pi * seconds / 4);

/// The rotation by [angle] about [_axis] (Rodrigues, right handed), row major
Mat3 _rotation(double angle) {
  final (:x, :y, :z) = _axis;
  final c = math.cos(angle);
  final s = math.sin(angle);
  final t = 1 - c;
  return Mat3([
    t * x * x + c, t * x * y - s * z, t * x * z + s * y, //
    t * x * y + s * z, t * y * y + c, t * y * z - s * x, //
    t * x * z - s * y, t * y * z + s * x, t * z * z + c,
  ]);
}

/// The camera at frame time [seconds]: a world direction w is seen at R w; so the lens pixel that looks along v shows
/// the world's direction R^T v
Mat3 _cameraAt(double seconds) => _rotation(_turnAt(seconds));

Vec3 _unit(Vec3 v) {
  final n = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z);
  return (x: v.x / n, y: v.y / n, z: v.z / n);
}

double _angleDegrees(Vec3 a, Vec3 b) {
  final ua = _unit(a);
  final ub = _unit(b);
  final dot = (ua.x * ub.x + ua.y * ub.y + ua.z * ub.z).clamp(-1.0, 1.0);
  return math.acos(dot) * 180 / math.pi;
}

/// The world's direction coded by a probe pixel (0xAABBGGRR)
Vec3 _decoded(int pixel) => _unit((
  x: ((pixel & 0xff) - 127.5) / 127.5,
  y: (((pixel >> 8) & 0xff) - 127.5) / 127.5,
  z: (((pixel >> 16) & 0xff) - 127.5) / 127.5,
));

/// The direction of longitude [lon] and latitude [lat] (degrees) in the stitch's view frame (y down)
Vec3 _viewOf(double lon, double lat) => viewDirection(lon * math.pi / 180, lat * math.pi / 180);

/// For each pixel of the side by side frame, the direction its lens looks along in the stitch's view frame: the
/// equidistant model of the calibration undone (the distance to the lens centre over the radius gives the angle off
/// axis, equidistantRadiusDegrees at the radius) and the lens's pose (viewToLens) turned back
List<Vec3> _lensDirections(DualFisheyeCalibration calibration) {
  final poses = viewToLens(calibration);
  final directions = <Vec3>[];
  for (var y = 0; y < _height; y++) {
    for (var x = 0; x < _width; x++) {
      final index = x < _square ? 0 : 1;
      final lens = calibration.lenses[index];
      final dx = x + 0.5 - lens.cx;
      final dy = y + 0.5 - lens.cy;
      final r = math.sqrt(dx * dx + dy * dy);
      final theta = r / lens.radius! * equidistantRadiusDegrees * math.pi / 180;
      final phi = math.atan2(dy, dx);
      final inLens = (x: math.sin(theta) * math.cos(phi), y: math.sin(theta) * math.sin(phi), z: math.cos(theta));
      directions.add(poses[index].transposed.apply(inLens));
    }
  }
  return directions;
}

/// The y4m clip: each frame the colour of the world's direction each lens pixel sees at that frame's time, 4:2:0 with
/// the chroma of each 2 x 2 pixels averaged (C420jpeg), BT.601 limited range (what mpv takes for a picture of at most
/// 576 lines without colour tags), written frame by frame
void _writeClip(String path, List<Vec3> lensDirections) {
  const chroma = (_width ~/ 2) * (_height ~/ 2);
  final planes = Uint8List(_width * _height + 2 * chroma);
  final u = Float64List(_width * _height);
  final v = Float64List(_width * _height);
  final file = File(path).openSync(mode: FileMode.write);
  try {
    file.writeStringSync('YUV4MPEG2 W$_width H$_height F$_framesPerSecond:1 Ip A1:1 C420jpeg\n');
    for (var frame = 0; frame < _framesPerSecond * _seconds; frame++) {
      final turned = _cameraAt(frame / _framesPerSecond).transposed;
      for (var i = 0; i < _width * _height; i++) {
        final world = turned.apply(lensDirections[i]);
        final r = (127.5 + 127.5 * world.x) / 255;
        final g = (127.5 + 127.5 * world.y) / 255;
        final b = (127.5 + 127.5 * world.z) / 255;
        planes[i] = (16 + 65.481 * r + 128.553 * g + 24.966 * b).round().clamp(0, 255);
        u[i] = 128 - 37.797 * r - 74.203 * g + 112.0 * b;
        v[i] = 128 + 112.0 * r - 93.786 * g - 18.214 * b;
      }
      for (var y = 0; y < _height ~/ 2; y++) {
        for (var x = 0; x < _width ~/ 2; x++) {
          final a = 2 * y * _width + 2 * x;
          final at = [a, a + 1, a + _width, a + _width + 1];
          final i = y * (_width ~/ 2) + x;
          planes[_width * _height + i] = (at.fold(0.0, (sum, j) => sum + u[j]) / 4).round().clamp(0, 255);
          planes[_width * _height + chroma + i] = (at.fold(0.0, (sum, j) => sum + v[j]) / 4).round().clamp(0, 255);
        }
      }
      file.writeStringSync('FRAME\n');
      file.writeFromSync(planes);
    }
  } finally {
    file.closeSync();
  }
}

/// The table the app builds from the camera's motion: one correction a frame, the camera's turn undone (K = R^T), as
/// a unit quaternion w, x, y, z at the frame's time
PluginStabilization _table() {
  const frames = _framesPerSecond * _seconds;
  final times = Int64List(frames);
  final corrections = Float64List(4 * frames);
  for (var k = 0; k < frames; k++) {
    final seconds = k / _framesPerSecond;
    times[k] = (seconds * 1e6).round();
    final half = -_turnAt(seconds) / 2;
    corrections[4 * k] = math.cos(half);
    corrections[4 * k + 1] = math.sin(half) * _axis.x;
    corrections[4 * k + 2] = math.sin(half) * _axis.y;
    corrections[4 * k + 3] = math.sin(half) * _axis.z;
  }
  return PluginStabilization(timesUs: times, corrections: corrections);
}

/// The V1 calibration string of a real X3 (the equidistant model), as the app's test fixture x3OffsetV1 has it
const _x3OffsetV1 =
    '2_2905.880_2960.630_3009.220_0.171_0.125_89.532_2897.780_8937.430_3000.010_-0.013_-0.020_89.463_11904_5952_2887';

const _box = Size(800, 450);

/// The view the probe is read at: aside and a little up, so that its five places see both lenses
const _view = (yaw: 35.0, pitch: 10.0, fov: 90.0);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'a raw 360 file whose camera turns plays steady with its motion track, and turns with the switch off',
    (tester) async {
      final out = Directory(
        Platform.environment['IMMUCH360_RAW_STABILIZATION_OUT'] ??
            '${Directory.systemTemp.path}/immuch360-raw-stabilization',
      )..createSync(recursive: true);
      final clips = Directory('${out.path}/clips')..createSync(recursive: true);
      final record = <String, Object?>{'pid': pid, 'system': Platform.operatingSystem};
      final progress = File('${out.path}/progress.txt');
      void note(String what) =>
          progress.writeAsStringSync('${DateTime.now().toIso8601String()} $what\n', mode: FileMode.append, flush: true);
      final failures = <String>[];

      // The raw file, as the viewer plans it, and its table
      final calibration = calibrationForFrame(parseInsta360OffsetV1(_x3OffsetV1)!, _square);
      final path = '${clips.path}/x3-turning.y4m';
      _writeClip(path, _lensDirections(calibration));
      final plan = RawVideoPlan(
        kind: RawMediaKind.insta360Video,
        layout: RawVideoLayout.sideBySide,
        camera: 'Insta360 X3',
        tracks: const [RawVideoTrack(file: 0, videoTrack: 0, width: _width, height: _height)],
        calibration: calibration,
        url: path,
        trackOrderSource: 'single',
      );
      final table = _table();
      note('clip written: ${File(path).lengthSync()} bytes, ${table.length} corrections');

      setUpDesktopVideo();
      expect(desktopVideoAvailable, isTrue, reason: 'libmpv loaded');
      final state = Directory('${out.path}/state')..createSync(recursive: true);
      SphereRendererStore.folder = () async => state;
      await SphereRendererStore.saveChoice(SphereRendererChoice.automatic);
      PlayerEventsHub.setUpSpherical(_Session());
      final container = ProviderContainer();
      final inbox = DesktopStabilizationInbox();
      PluginRenderer? renderer;
      PlaybackEngine? engine;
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
        readMpv: (player, name) async {
          if (name == 'frame-drop-count' || name == 'decoder-frame-drop-count') {
            return '0';
          }
          final native = player.videoController?.player.platform;
          return native is NativePlayer ? native.getProperty(name) : '';
        },
        framesPerSecond: (_) async => null,
        appVersion: () async => 'raw-stabilization-test',
        stabilization: inbox,
      );

      final openArgs = SphericalPlayerArgs(url: path, title: 'raw clip', rawProjection: plan.toNativeJson());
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

      var keeps = 0;
      final logs = Logger.root.onRecord.listen((record) {
        if (record.loggerName == 'SphericalPlayer' && record.message.startsWith('Renderer probe at ')) {
          if (record.message.endsWith(', keep')) {
            keeps++;
          }
        }
        note('log ${record.loggerName}: ${record.message}');
      });

      // The table comes as the platform API posts it: the setting on, the track read
      inbox.post(DesktopStabilizationMessage(url: path, enabled: true, hasTrack: true, table: table));
      await tester.tap(find.text('open'));
      await tester.pump();
      note('opened');
      for (var i = 0; i < 600 && (renderer == null || !renderer!.attached); i++) {
        await wait(const Duration(milliseconds: 100));
      }
      final plugin = renderer;
      // The clip starts again at its end, so that a slow runner never reads past it (the stitch test's GoPro clip did)
      await engine?.videoController?.player.setPlaylistMode(PlaylistMode.single);
      record['attached'] = plugin?.attached ?? false;
      record['glRenderer'] = plugin?.glRenderer;
      record['tier'] = plugin?.tier?.name;
      if (plugin == null || !plugin.attached) {
        failures.add('renderer C did not attach (${page().rendering}, ${page().rawStep})');
      } else {
        // The page's renderer probe reads the plugin's counts over the first seconds: the reads wait for its verdict
        final kept = DateTime.now().add(const Duration(seconds: 90));
        while (keeps == 0 && DateTime.now().isBefore(kept) && !(page().rendering?.isFlat ?? true)) {
          await wait(const Duration(milliseconds: 250));
        }
        record['probeKept'] = keeps > 0;
        record['rendering'] = page().rendering?.toString();
        if (page().rendering?.isFlat ?? true) {
          failures.add('the view went flat: ${page().rendering}');
        }
        final handle = await engine!.videoController!.player.handle;
        const channel = MethodChannel('com.alexmercerind/media_kit_video');

        plugin.setView(PluginView(yaw: _view.yaw, pitch: _view.pitch, fov: _view.fov), moving: false);
        await wait(const Duration(seconds: 1));

        /// [count] reads of the probe while the clip plays: per read, the angle of each of the five pixels from the
        /// world's direction of its place (steady), and from what the frame of the read's time shows unturned
        Future<Map<String, Object?>> phase(String name, {required bool on, int count = 14}) async {
          // What was drawn before the phase (before the switch reached the plugin) is not the phase's
          await plugin.stats();
          final reads = <Map<String, Object?>>[];
          var stabilized = 0;
          var stabilizing = 0;
          var worstSteady = 0.0;
          var worstClip = 0.0;
          for (var attempt = 0; attempt < count; attempt++) {
            final asked = await plugin.stats(probe: true);
            stabilized += asked?.stabilizedFrames ?? 0;
            await wait(const Duration(milliseconds: 350));
            final stats = await plugin.stats();
            stabilized += stats?.stabilizedFrames ?? 0;
            stabilizing += (stats?.stabilizing ?? false) ? 1 : 0;
            final probe = stats?.probe;
            final width = stats?.outputWidth ?? 0;
            final height = stats?.outputHeight ?? 0;
            if (probe == null || probe.length != 5 || width < 2 || height < 2) {
              reads.add({'probe': null});
              continue;
            }
            final points = _probePoints(width, height);
            final steady = <double>[];
            final unturned = <double>[];
            for (var i = 0; i < 5; i++) {
              final (lon, lat) = _direction(
                _view.yaw,
                _view.pitch,
                _view.fov,
                width,
                height,
                points[i].$1,
                points[i].$2,
              );
              final place = _viewOf(lon, lat);
              final seen = _decoded(probe[i]);
              steady.add(_angleDegrees(seen, place));
              // What some frame of the clip shows unturned at that place: the nearest of every frame
              var nearest = 180.0;
              for (var k = 0; k < _framesPerSecond * 4; k++) {
                nearest = math.min(
                  nearest,
                  _angleDegrees(seen, _cameraAt(k / _framesPerSecond).transposed.apply(place)),
                );
              }
              unturned.add(nearest);
            }
            worstSteady = math.max(worstSteady, steady.reduce(math.max));
            worstClip = math.max(worstClip, unturned.reduce(math.max));
            reads.add({
              'frameTime': stats!.frameTime,
              'steady': [for (final a in steady) (a * 10).round() / 10],
              'unturned': [for (final a in unturned) (a * 10).round() / 10],
            });
          }
          final missing = reads.where((read) => !read.containsKey('steady')).length;
          final result = <String, Object?>{
            'reads': reads,
            'missingProbes': missing,
            'stabilizedFrames': stabilized,
            'stabilizingReads': stabilizing,
            'worstSteadyDegrees': (worstSteady * 10).round() / 10,
            'worstUnturnedDegrees': (worstClip * 10).round() / 10,
          };
          note('$name: ${jsonEncode(result)}');
          if (missing > count ~/ 3) {
            failures.add('$name: $missing of $count reads without probe pixels');
          }
          if (on) {
            if (worstSteady > 4) {
              failures.add('$name: the view moved with the camera, ${worstSteady.toStringAsFixed(1)} degrees off');
            }
            if (stabilized == 0 || stabilizing == 0) {
              failures.add('$name: no view counted as stabilised ($stabilized, $stabilizing reads stabilising)');
            }
          } else {
            if (worstSteady < 10) {
              failures.add(
                '$name: the view held still with the switch off (${worstSteady.toStringAsFixed(1)} degrees)',
              );
            }
            if (worstClip > 4) {
              failures.add('$name: a read not what a frame shows unturned (${worstClip.toStringAsFixed(1)} degrees)');
            }
            if (stabilized != 0 || stabilizing != 0) {
              failures.add('$name: views counted as stabilised with the switch off ($stabilized, $stabilizing)');
            }
          }
          return result;
        }

        record['on'] = await phase('on', on: true);
        // macOS: how the frame clock timed the frames of the last two seconds (a raw read: these two are not in
        // ProjectionStats, and every read takes them)
        if (Platform.isMacOS) {
          await wait(const Duration(seconds: 2));
          final raw = await channel.invokeMethod<Object?>('VideoOutputManager.ProjectionStats', {
            'handle': handle,
            'probe': false,
          });
          if (raw is Map) {
            record['frameClock'] = {
              'clockFrames': raw['clockFrames'],
              'clockTargets': raw['clockTargets'],
              'frameSource': raw['frameSource'],
              'copiedFrames': raw['copiedFrames'],
            };
          }
        }
        // The switch off, as the user's setting or button: the same table, the switch alone
        inbox.post(DesktopStabilizationMessage(url: path, enabled: false, hasTrack: true, table: table));
        await wait(const Duration(seconds: 1));
        record['off'] = await phase('off', on: false);
        inbox.post(DesktopStabilizationMessage(url: path, enabled: true, hasTrack: true, table: table));
        await wait(const Duration(seconds: 1));
        record['onAgain'] = await phase('on again', on: true, count: 8);
        record['step'] = '${page().rawStep}';
        record['afterReads'] = page().rendering?.toString();
        await page().controller.pause();
        await wait(const Duration(seconds: 1));
        Navigator.of(tester.element(find.byType(DesktopSphericalPlayerPage))).pop();
        await wait(const Duration(seconds: 2));
      }

      record['failures'] = failures;
      File(
        '${out.path}/record.json',
      ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(record).replaceAll(clips.path, '<clips>'));
      // ignore: avoid_print
      print('RAW_STABILIZATION ${jsonEncode(record).replaceAll(clips.path, '<clips>')}');
      File('${out.path}/record.done').writeAsStringSync('done');
      // The clip is written again by each run: not kept
      clips.deleteSync(recursive: true);

      await logs.cancel();
      PlayerEventsHub.setUpSpherical(null);
      expect(failures, isEmpty);
    },
    skip: !(Platform.isMacOS || Platform.isLinux),
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
