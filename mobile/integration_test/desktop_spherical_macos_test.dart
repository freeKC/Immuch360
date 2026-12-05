// The 360° player route of the computers drawing a sphere on macOS (desktop parity lot S1): renderer C's 360 view of
// media_kit_360 (its patch 20, the viewport pass in Metal) in a built app, the macOS twin of
// desktop_spherical_linux_test.dart. The debug app runs in its sandbox, which reads no file of the repository, so the
// clips are written here as y4m (4:4:4, BT.601 limited range, as mpv reads a picture of that size) in the app's
// temporary folder: their colour is their own direction, red the longitude, green the latitude, blue 128.
// - a 360° clip (1024 x 512): for views turned by known angles (the renderer's setView, as the route sends them), the
//   five pixels of the plugin's probe (the centre and four points an eighth inside the edges, renderer C's places)
//   show the direction a sphere seen from its centre shows there, within 3.5 degrees; with the view pitched, the left
//   and right points of the middle row are below the centre's latitude, as on a sphere; a drag on the page turns the
//   view, and the probe then shows the view the page says;
// - a VR180 side by side clip (each eye 512 x 512, the left one coded over longitudes -90 to 90, the right one
//   another colour): ahead the left eye, turned to the side black beyond its edge, behind black;
// - a top and bottom 3D 360° clip (each eye 512 x 256, the top one coded, the bottom one magenta): the top eye on the
//   whole sphere, wrapping behind the viewer, and nothing of the bottom eye, the south pole included;
// - every read of the plugin's stats says no frame of mpv was copied on its way to the Metal pass (copiedFrames 0);
//   the renderer ("Metal (<device>)"), the way mpv hands its frames over (TextureSW where macOS gives no OpenGL
//   context, as on GitHub's runners; TextureHW on a Mac with OpenGL) and the start tier are printed and recorded;
//   an Apple GPU, the runner's paravirtual one included, starts above the lowest tier (PluginTier.startFor);
// - a screenshot of the screen is taken at each view by the CI step (screencapture, which a sandboxed app cannot
//   run): the test writes a request file and waits for the picture, with the bounds of its window
//   (.github/desktop/packaging/macos/sphere_shots.py, window_bounds.swift), for
//   .github/desktop/packaging/linux/sphere_route_check.py, which checks every pixel.
// Run in the macOS job of the desktop workflow (see its step "The 360° view of the player in a built app (Metal)"):
//   flutter test integration_test/desktop_spherical_macos_test.dart -d macos
// Skipped on the other systems.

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
import 'package:immich_mobile/desktop/video/desktop_player.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/gpu_decoders.dart';
import 'package:immich_mobile/desktop/video/render/sphere_renderer.dart';
import 'package:immich_mobile/desktop/video/spherical_player_route.dart';
import 'package:immich_mobile/domain/models/sphere_coverage.dart';
import 'package:immich_mobile/domain/models/stereo_layout.dart';
import 'package:immich_mobile/domain/services/player_events_hub.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/platform/spherical_video_api.g.dart' show SphericalVideoEvents;
import 'package:integration_test/integration_test.dart';
import 'package:media_kit_video/sphere.dart';

class _Session implements SphericalVideoEvents {
  @override
  void closed(StereoLayout stereoLayout, SphereCoverage coverage) {}

  @override
  void stabilizationChanged(bool enabled) {}

  @override
  void motionChanged(bool enabled) {}
}

/// The direction a pixel of the output shows, longitude and latitude in degrees: the pass's own formula
/// (common/renderer/projection_shaders.h of media_kit_360, the Metal viewport of its patch 20 draws the same), the
/// first row the top of the view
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

double _wrap(double degrees) => (degrees + 540) % 360 - 180;

int _coded(double value) => (value.clamp(0.0, 1.0) * 255).round();

/// The colour of a direction: red the longitude, green the latitude, blue 128
(int, int, int) _directionColour(double longitude, double latitude) =>
    (_coded(longitude / 360 + 0.5), _coded(latitude / 180 + 0.5), 128);

/// A y4m clip of [seconds] at 5 frames a second of one still picture, 4:4:4, BT.601 limited range (what mpv takes for
/// a picture of at most 576 lines without colour tags), written frame by frame
void _writeY4m(String path, int width, int height, int seconds, (int, int, int) Function(int x, int y) rgb) {
  final planes = Uint8List(3 * width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final (r8, g8, b8) = rgb(x, y);
      final r = r8 / 255;
      final g = g8 / 255;
      final b = b8 / 255;
      final i = y * width + x;
      planes[i] = (16 + 65.481 * r + 128.553 * g + 24.966 * b).round().clamp(0, 255);
      planes[width * height + i] = (128 - 37.797 * r - 74.203 * g + 112.0 * b).round().clamp(0, 255);
      planes[2 * width * height + i] = (128 + 112.0 * r - 93.786 * g - 18.214 * b).round().clamp(0, 255);
    }
  }
  final file = File(path).openSync(mode: FileMode.write);
  try {
    file.writeStringSync('YUV4MPEG2 W$width H$height F5:1 Ip A1:1 C444\n');
    for (var frame = 0; frame < 5 * seconds; frame++) {
      file.writeStringSync('FRAME\n');
      file.writeFromSync(planes);
    }
  } finally {
    file.closeSync();
  }
}

/// What a view must show at a direction
enum _Expect { coded, black, either }

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'the 360 route draws a sphere on macOS, 3D 360 and VR180 included',
    (tester) async {
      final out = Directory('${Directory.systemTemp.path}/immuch360-sphere-macos')..createSync(recursive: true);
      final clips = Directory('${out.path}/clips')..createSync(recursive: true);
      final record = <String, Object?>{'pid': pid, 'out': out.path};
      final progress = File('${out.path}/progress.txt');
      void note(String what) =>
          progress.writeAsStringSync('${DateTime.now().toIso8601String()} $what\n', mode: FileMode.append, flush: true);
      final failures = <String>[];

      // The three clips, written once
      final mono = '${clips.path}/sphere-directions.y4m';
      _writeY4m(
        mono,
        1024,
        512,
        30,
        (x, y) => _directionColour((x + 0.5) / 1024 * 360 - 180, 90 - (y + 0.5) / 512 * 180),
      );
      final vr180 = '${clips.path}/vr180-sbs.y4m';
      _writeY4m(
        vr180,
        1024,
        512,
        20,
        (x, y) => x >= 512 ? (40, 200, 230) : _directionColour(-90 + (x + 0.5) / 512 * 180, 90 - (y + 0.5) / 512 * 180),
      );
      final topBottom = '${clips.path}/tb-3d-360.y4m';
      _writeY4m(
        topBottom,
        512,
        512,
        20,
        (x, y) => y >= 256 ? (230, 40, 230) : _directionColour((x + 0.5) / 512 * 360 - 180, 90 - (y + 0.5) / 256 * 180),
      );
      note('clips written');

      setUpDesktopVideo();
      expect(desktopVideoAvailable, isTrue, reason: 'libmpv loaded');
      final settingsFolder = Directory('${out.path}/settings')..createSync(recursive: true);
      SphereRendererStore.folder = () async => settingsFolder;
      // Automatic, as a user's: the start tier of the GPU is what the plugin picks (PluginTier.startFor)
      await SphereRendererStore.saveChoice(SphereRendererChoice.automatic);
      PlayerEventsHub.setUpSpherical(_Session());
      final container = ProviderContainer();
      PluginRenderer? renderer;
      final dependencies = SphericalPlayerDependencies(
        resolve: (source) async => source.path,
        pluginFor: (engine) {
          final videoController = engine.videoController;
          if (videoController == null) {
            return null;
          }
          return renderer = PluginRenderer.forController(
            videoController,
            maxOutputHeight: DesktopPlayerOptions.maxRenderHeight,
            adapter: DesktopGpuDecoders.pluginAdapter,
          );
        },
        appVersion: () async => 'sphere-macos-test',
      );

      var openArgs = SphericalPlayerArgs(url: mono, title: '360 clip');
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

      final shots = <Map<String, Object?>>[];
      final probes = <String, List<List<double>>>{};
      var statsRead = 0;
      var framesSeen = 0;
      var copied = 0;
      final sources = <String>{};

      /// A screenshot of the screen by the CI step's watcher: a request file, then the picture and the window's bounds
      Future<String?> screenshot(String name) async {
        File('${out.path}/$name.request.json').writeAsStringSync(jsonEncode({'name': name, 'pid': pid}));
        final done = File('${out.path}/$name.done');
        for (var i = 0; i < 300 && !done.existsSync(); i++) {
          await wait(const Duration(milliseconds: 100));
        }
        if (!done.existsSync()) {
          failures.add('$name: no screenshot within 30 s (is the watcher of the CI step running?)');
          return null;
        }
        return '$name.png';
      }

      /// The view [name] at (yaw, pitch, fov): the probe checked against [expect], the screenshot recorded with what
      /// its check is ([check]: sphere, black, or none)
      Future<void> check(
        PluginRenderer plugin,
        String name,
        double yaw,
        double pitch,
        double fov, {
        _Expect Function(double longitude, double latitude)? expect,
        String screen = 'sphere',
      }) async {
        // The probe's pixels come with the stats read after the next draw; asked again when a read of the page took
        // them first
        ProjectionStats? stats;
        for (var attempt = 0; attempt < 5 && stats?.probe == null; attempt++) {
          await wait(const Duration(milliseconds: 800));
          final asked = await plugin.stats(probe: true);
          await wait(const Duration(milliseconds: 800));
          stats = await plugin.stats();
          for (final read in [asked, stats]) {
            if (read != null) {
              statsRead++;
              framesSeen += read.frames + read.redraws;
              copied += read.copiedFrames;
              if (read.frameSource != null) {
                sources.add(read.frameSource!);
              }
            }
          }
        }
        final probe = stats?.probe;
        final width = stats?.outputWidth ?? 0;
        final height = stats?.outputHeight ?? 0;
        final seen = <List<double>>[];
        if (probe == null || probe.length != 5 || width < 2 || height < 2) {
          failures.add('$name: no probe ($stats)');
        } else {
          final points = _probePoints(width, height);
          for (var i = 0; i < 5; i++) {
            final pixel = probe[i];
            final r = pixel & 0xff;
            final g = (pixel >> 8) & 0xff;
            final b = (pixel >> 16) & 0xff;
            final lon = (r / 255 - 0.5) * 360;
            final lat = (g / 255 - 0.5) * 180;
            seen.add([lon, lat, b.toDouble()]);
            final (wantLon, wantLat) = _direction(yaw, pitch, fov, width, height, points[i].$1, points[i].$2);
            switch ((expect ?? (_, _) => _Expect.coded)(wantLon, wantLat)) {
              case _Expect.black:
                if (r > 8 || g > 8 || b > 8) {
                  failures.add('$name: probe $i is not black: $r, $g, $b');
                }
              case _Expect.coded:
                if ((b - 128).abs() > 8) {
                  failures.add('$name: probe $i is not the eye\'s colour: $r, $g, $b');
                  continue;
                }
                if (wantLon.abs() > 172 || wantLat.abs() > 80) {
                  continue;
                }
                final error = math.max(
                  _wrap(lon - wantLon).abs() * math.cos(wantLat * math.pi / 180),
                  (lat - wantLat).abs(),
                );
                if (error > 3.5) {
                  failures.add(
                    '$name: probe $i shows (${lon.toStringAsFixed(1)}, ${lat.toStringAsFixed(1)}), the sphere '
                    '(${wantLon.toStringAsFixed(1)}, ${wantLat.toStringAsFixed(1)})',
                  );
                }
              case _Expect.either:
                break;
            }
          }
        }
        final file = await screenshot(name);
        final texture = find.byType(Texture);
        final rect = texture.evaluate().isEmpty ? Rect.zero : tester.getRect(texture.first);
        final ratio = tester.view.devicePixelRatio;
        final viewSize = tester.view.physicalSize;
        shots.add({
          'name': name,
          'file': file,
          'window': file == null ? null : '$name.window.json',
          'check': screen,
          'view': [yaw, pitch, fov],
          // The video's place in the Flutter view, in physical pixels; the checker adds the window's place on the
          // screen (sphere_shots.py)
          'rect': [
            (rect.left * ratio).round(),
            (rect.top * ratio).round(),
            (rect.width * ratio).round(),
            (rect.height * ratio).round(),
          ],
          'viewSize': [viewSize.width.round(), viewSize.height.round()],
          'devicePixelRatio': ratio,
          'output': [width, height],
          'probe': seen,
        });
        probes[name] = seen;
        note('$name: ${shots.last}');
      }

      /// Opens [args] in the route and waits until renderer C draws it; null when it never attached
      Future<PluginRenderer?> open(String label, SphericalPlayerArgs args) async {
        openArgs = args;
        renderer = null;
        await tester.tap(find.text('open'));
        await tester.pump();
        note('$label: opened');
        // Until renderer C draws: at most 60 s
        for (var i = 0; i < 600 && (renderer == null || !renderer!.attached); i++) {
          await wait(const Duration(milliseconds: 100));
        }
        final plugin = renderer;
        final clip = <String, Object?>{
          'attached': plugin?.attached ?? false,
          'glRenderer': plugin?.glRenderer,
          'tier': plugin?.tier?.name,
          'rendering': page().rendering?.toString(),
        };
        record[label] = clip;
        note('$label: attached: $clip');
        if (plugin == null || !plugin.attached) {
          failures.add('$label: renderer C did not attach (${page().rendering})');
          return null;
        }
        // The renderer probe of the page measures its first 5 s of playback and keeps the tier, then stops reading
        // the plugin's stats (which would take the probe's pixels asked below); then the picture stands still: every
        // view below is drawn from the frame kept
        await wait(const Duration(seconds: 10));
        clip['afterProbe'] = page().rendering?.toString();
        if (page().rendering?.isFlat ?? true) {
          failures.add('$label: the view went flat: ${page().rendering}');
        }
        await page().controller.pause();
        await wait(const Duration(seconds: 1));
        return plugin;
      }

      Future<void> closePage() async {
        await tester.tap(find.byKey(const Key('spherical_close')), warnIfMissed: false);
        await wait(const Duration(seconds: 2));
      }

      // 1. The 360° clip: views turned by known angles, then a drag on the page
      final plugin = await open('360', openArgs);
      if (plugin != null) {
        final glRenderer = plugin.glRenderer ?? '';
        final start = PluginTier.startFor(glRenderer);
        if (plugin.tier != start) {
          failures.add('360: attached at ${plugin.tier}, the start tier of $glRenderer is $start');
        }
        if (glRenderer.startsWith('Metal (Apple') && start == PluginTier.w2880) {
          failures.add('360: an Apple GPU at the lowest tier ($glRenderer)');
        }
        if (!glRenderer.startsWith('Metal (')) {
          failures.add('360: renderer C is not the Metal one: $glRenderer');
        }
        const views = <(String, double, double, double)>[
          ('0-ahead', 0, 0, 90),
          ('1-right-30', 30, 0, 90),
          ('2-right-30-up-30', 30, 30, 90),
          ('3-left-60', -60, 0, 90),
          ('4-down-45-fov-100', 0, -45, 100),
        ];
        for (final (name, yaw, pitch, fov) in views) {
          plugin.setView(PluginView(yaw: yaw, pitch: pitch, fov: fov), moving: false);
          await check(plugin, name, yaw, pitch, fov);
        }
        final pitched = probes['2-right-30-up-30'] ?? const <List<double>>[];
        if (pitched.length == 5) {
          // On a sphere a row of the view pitched up bends down at its ends
          record['pitchedRow'] = [pitched[3][1], pitched[0][1], pitched[4][1]];
          if (!(pitched[3][1] < pitched[0][1] - 3 && pitched[4][1] < pitched[0][1] - 3)) {
            failures.add('the middle row of a view pitched up does not bend: ${record['pitchedRow']}');
          }
        }

        // The page's own gesture: a drag turns the view, the probe shows the view the page says
        plugin.setView(const PluginView(), moving: false);
        final center = tester.getCenter(find.byType(DesktopSphericalPlayerPage));
        await tester.timedDragFrom(center, const Offset(-300, 120), const Duration(milliseconds: 900));
        // The inertia of the drag, then the view rests
        var view = page().view;
        for (var i = 0; i < 40; i++) {
          await wait(const Duration(milliseconds: 250));
          final now = page().view;
          if (now.yaw == view.yaw && now.pitch == view.pitch && now.fov == view.fov) {
            break;
          }
          view = now;
        }
        record['dragView'] = [view.yaw, view.pitch, view.fov];
        if (view.yaw.abs() < 5) {
          failures.add('the drag did not turn the view: ${record['dragView']}');
        }
        await check(plugin, '5-drag', view.yaw, view.pitch, view.fov);
      }
      await closePage();

      // 2. A VR180 side by side clip: the left eye on the front half of the sphere, black beyond it
      final halfSphere = await open(
        'vr180',
        SphericalPlayerArgs(
          url: vr180,
          title: 'VR180 clip',
          layout: StereoLayout.leftRight,
          coverage: SphereCoverage.half,
        ),
      );
      if (halfSphere != null) {
        _Expect front(double longitude, double latitude) =>
            longitude.abs() < 86 ? _Expect.coded : (longitude.abs() > 94 ? _Expect.black : _Expect.either);
        for (final (name, yaw, pitch, fov, screen) in const <(String, double, double, double, String)>[
          ('vr180-ahead', 0, 0, 90, 'sphere'),
          ('vr180-turned', 60, 15, 90, 'none'),
          ('vr180-behind', 180, 0, 60, 'black'),
        ]) {
          halfSphere.setView(PluginView(yaw: yaw, pitch: pitch, fov: fov), moving: false);
          await check(halfSphere, name, yaw, pitch, fov, expect: front, screen: screen);
        }
      }
      await closePage();

      // 3. A top and bottom 3D 360° clip: the top (left) eye on the whole sphere
      final stereo = await open(
        'topBottom',
        SphericalPlayerArgs(url: topBottom, title: '3D 360 clip', layout: StereoLayout.topBottom),
      );
      if (stereo != null) {
        for (final (name, yaw, pitch, fov, screen) in const <(String, double, double, double, String)>[
          ('tb-ahead', 0, 0, 90, 'sphere'),
          ('tb-wrap-170', 170, 0, 90, 'sphere'),
          ('tb-south', 0, -60, 90, 'none'),
        ]) {
          stereo.setView(PluginView(yaw: yaw, pitch: pitch, fov: fov), moving: false);
          await check(stereo, name, yaw, pitch, fov, screen: screen);
        }
      }
      await closePage();

      // No frame of mpv copied on its way to the Metal pass, over every read of the stats
      record['statsRead'] = statsRead;
      record['framesSeen'] = framesSeen;
      record['copiedFrames'] = copied;
      record['frameSource'] = sources.toList();
      if (copied != 0) {
        failures.add('$copied frames of mpv copied on their way to the Metal pass (${sources.join(', ')})');
      }
      if (framesSeen == 0) {
        failures.add('no frame drawn over the reads of the stats');
      }
      record['shots'] = shots;
      record['failures'] = failures;
      File(
        '${out.path}/record.json',
      ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(record).replaceAll(clips.path, '<clips>'));
      // ignore: avoid_print
      print('SPHERE_MACOS ${jsonEncode(record).replaceAll(clips.path, '<clips>')}');
      File('${out.path}/record.done').writeAsStringSync('done');

      PlayerEventsHub.setUpSpherical(null);
      expect(failures, isEmpty);
    },
    skip: !Platform.isMacOS,
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
