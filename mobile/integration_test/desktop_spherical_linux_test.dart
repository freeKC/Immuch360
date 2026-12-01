// The 360° player route of the computers drawing a sphere on Linux (issue 26): renderer C of media_kit_360 (its patch
// 19) in a built app, on a virtual screen with Mesa's software renderer in CI. The clip
// test/fixtures/video/sphere-directions-60s.mp4 (sphere-directions.sh next to it) is an equirectangular picture whose
// colour is its own direction: red the longitude, green the latitude. The route opens it, renderer C attaches, then:
// - for views turned by known angles (the renderer's setView, as the route sends them), the five pixels of the plugin's
//   probe (the centre and four points an eighth inside the edges) show the direction a sphere seen from its centre
//   shows there, within 3.5 degrees (a step of red is 1.4 degrees of longitude, and the 4:4:4 YUV of the clip read by
//   the libmpv of Ubuntu 22.04 adds about one step); with the view pitched, the left and right points of the middle row are below the
//   centre's latitude, as on a sphere (a flat picture slid would keep one latitude along a row);
// - a drag on the page turns the view, and the probe then shows the view the page says it has;
// - a screenshot of the screen (ImageMagick's import) is taken at each view, with the view and the video's place,
//   for .github/desktop/packaging/linux/sphere_route_check.py, which checks every pixel.
// Run in the Linux job of the desktop workflow:
//   IMMUCH360_SPHERE_CLIP=$PWD/test/fixtures/video/sphere-directions-60s.mp4 IMMUCH360_SPHERE_OUT=<folder> \
//     xvfb-run -a -s "-screen 0 1280x800x24" flutter test integration_test/desktop_spherical_linux_test.dart -d linux
// Also on Windows, where renderer C draws too (not run there by the workflow).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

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
/// (common/renderer/projection_shaders.h of media_kit_360), the first row the top of the view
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

/// The places of the probe's five pixels (ProjectionRenderer::ReadProbe)
List<(int, int)> _probePoints(int width, int height) => [
  (width ~/ 2, height ~/ 2),
  (width ~/ 2, height ~/ 8),
  (width ~/ 2, height - height ~/ 8 - 1),
  (width ~/ 8, height ~/ 2),
  (width - width ~/ 8 - 1, height ~/ 2),
];

double _wrap(double degrees) => (degrees + 540) % 360 - 180;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final env = Platform.environment;
  final clip = env['IMMUCH360_SPHERE_CLIP'] ?? '';
  final skip = clip.isEmpty || !(Platform.isLinux || Platform.isWindows);

  testWidgets(
    'the 360 route draws a sphere',
    (tester) async {
      final out = Directory(env['IMMUCH360_SPHERE_OUT'] ?? Directory.systemTemp.createTempSync('sphere').path)
        ..createSync(recursive: true);
      final record = <String, Object?>{};
      final progress = File('${out.path}/progress.txt');
      void note(String what) =>
          progress.writeAsStringSync('${DateTime.now().toIso8601String()} $what\n', mode: FileMode.append, flush: true);

      setUpDesktopVideo();
      expect(desktopVideoAvailable, isTrue, reason: 'libmpv loaded');
      final settingsFolder = Directory.systemTemp.createTempSync('immuch360-sphere-linux');
      SphereRendererStore.folder = () async => settingsFolder;
      // The lowest tier, forced, so that the probe never takes a slow software renderer to the flat player
      await SphereRendererStore.saveChoice(SphereRendererChoice.plugin2880);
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
        appVersion: () async => 'sphere-linux-test',
      );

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
                              builder: (_) => DesktopSphericalPlayerPage(
                                args: SphericalPlayerArgs(url: clip, title: '360 clip'),
                                dependencies: dependencies,
                              ),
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
      await tester.tap(find.text('open'));
      await tester.pump();
      note('opened');

      DesktopSphericalPlayerPageState page() =>
          tester.state<DesktopSphericalPlayerPageState>(find.byType(DesktopSphericalPlayerPage));
      Future<void> wait(Duration duration) async {
        final end = DateTime.now().add(duration);
        while (DateTime.now().isBefore(end)) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump();
        }
      }

      // Until renderer C draws: at most 60 s, Mesa's software renderer is slow to start
      for (var i = 0; i < 600 && (renderer == null || !renderer!.attached); i++) {
        await wait(const Duration(milliseconds: 100));
      }
      final plugin = renderer;
      record['attached'] = plugin?.attached ?? false;
      record['glRenderer'] = plugin?.glRenderer;
      record['rendering'] = page().rendering?.toString();
      note('attached: $record');
      expect(plugin?.attached, isTrue, reason: 'renderer C attached: ${page().rendering}');
      // The renderer probe of the page measures its first 5 s of playback and keeps the tier, then stops reading the
      // plugin's stats (which would take the probe's pixels asked below); then the picture stands still: every view
      // below is drawn from the frame kept
      await wait(const Duration(seconds: 10));
      await page().controller.pause();
      await wait(const Duration(seconds: 1));

      final window = await _windowOrigin();
      final shots = <Map<String, Object?>>[];
      final probes = <String, List<List<double>>>{};
      final failures = <String>[];

      Future<void> check(String name, double yaw, double pitch, double fov) async {
        // The probe's pixels come with the stats read after the next draw; asked again when a read of the page took
        // them first
        ProjectionStats? stats;
        for (var attempt = 0; attempt < 5 && stats?.probe == null; attempt++) {
          await wait(const Duration(milliseconds: 800));
          await plugin!.stats(probe: true);
          await wait(const Duration(milliseconds: 800));
          stats = await plugin.stats();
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
            final lon = ((pixel & 0xff) / 255 - 0.5) * 360;
            final lat = (((pixel >> 8) & 0xff) / 255 - 0.5) * 180;
            seen.add([lon, lat]);
            final (wantLon, wantLat) = _direction(yaw, pitch, fov, width, height, points[i].$1, points[i].$2);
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
          }
        }
        // The screen, with the video's place on it, for the check of every pixel
        final file = '${out.path}/$name.png';
        final shot = await Process.run('import', ['-window', 'root', file]);
        final texture = find.byType(Texture);
        final rect = texture.evaluate().isEmpty ? Rect.zero : tester.getRect(texture.first);
        final ratio = tester.view.devicePixelRatio;
        shots.add({
          'name': name,
          'file': shot.exitCode == 0 ? '$name.png' : null,
          'view': [yaw, pitch, fov],
          'rect': [
            (window.$1 + rect.left * ratio).round(),
            (window.$2 + rect.top * ratio).round(),
            (rect.width * ratio).round(),
            (rect.height * ratio).round(),
          ],
          'output': [width, height],
          'probe': seen,
        });
        probes[name] = seen;
        note('$name: ${shots.last}');
      }

      // Views turned by known angles
      const views = <(String, double, double, double)>[
        ('0-ahead', 0, 0, 90),
        ('1-right-30', 30, 0, 90),
        ('2-right-30-up-30', 30, 30, 90),
        ('3-left-60', -60, 0, 90),
        ('4-down-45-fov-100', 0, -45, 100),
      ];
      for (final (name, yaw, pitch, fov) in views) {
        plugin!.setView(PluginView(yaw: yaw, pitch: pitch, fov: fov), moving: false);
        await check(name, yaw, pitch, fov);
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
      plugin!.setView(const PluginView(), moving: false);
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
      await check('5-drag', view.yaw, view.pitch, view.fov);

      record['shots'] = shots;
      record['failures'] = failures;
      File(
        '${out.path}/record.json',
      ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(record).replaceAll(clip, '<clip>'));
      // ignore: avoid_print
      print('SPHERE ${jsonEncode(record).replaceAll(clip, '<clip>')}');

      await tester.tap(find.byKey(const Key('spherical_close')), warnIfMissed: false);
      await wait(const Duration(seconds: 2));
      PlayerEventsHub.setUpSpherical(null);
      expect(failures, isEmpty);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

/// Where the app's window is on the screen, (0, 0) when xdotool cannot tell (no window manager places it elsewhere on
/// the CI's virtual screen)
Future<(int, int)> _windowOrigin() async {
  if (!Platform.isLinux) {
    return (0, 0);
  }
  try {
    final search = await Process.run('xdotool', ['search', '--onlyvisible', '--pid', '$pid']);
    final id = '${search.stdout}'.split('\n').where((line) => line.trim().isNotEmpty).firstOrNull;
    if (id == null) {
      return (0, 0);
    }
    final geometry = await Process.run('xdotool', ['getwindowgeometry', '--shell', id.trim()]);
    final values = {
      for (final match in RegExp(r'(\w+)=(\d+)').allMatches('${geometry.stdout}'))
        match.group(1)!: int.parse(match.group(2)!),
    };
    return (values['X'] ?? 0, values['Y'] ?? 0);
  } on ProcessException {
    return (0, 0);
  }
}
