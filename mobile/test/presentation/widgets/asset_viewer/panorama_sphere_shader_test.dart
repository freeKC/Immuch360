// The sphere of the 360° photo viewer on a computer is drawn per pixel by a shader, not with drawVertices. Under
// software OpenGL (Mesa llvmpipe: virtual machines, remote desktops, the Xvfb takes of the films) the texture
// coordinates drawVertices hands to the rasteriser lost their precision: an 8191 px wide panorama showed square blocks
// of a few texels at normal zoom, from a share as from a local folder (desktop build 38, report of 3 Dec 2026). The
// phones, on a GPU, keep the mesh. The shader is checked against the viewer's own projection on a panorama of 8192 x
// 4096 random cells (at the back of the image, across its seam, near a pole, a VR180 eye, a crop round the back), its
// uniforms, and the mesh that draws until it loads, and if it cannot.

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/sphere_coverage.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/panorama_viewer.widget.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/store.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';

/// Yields [image] once, as an image from a share would
class _TestImageProvider extends ImageProvider<_TestImageProvider> {
  const _TestImageProvider(this.image);

  final ui.Image image;

  @override
  Future<_TestImageProvider> obtainKey(ImageConfiguration configuration) => Future.value(this);

  @override
  ImageStreamCompleter loadImage(_TestImageProvider key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image.clone())));
}

/// Records what a painter draws, and draws nothing
class _RecordingCanvas implements Canvas {
  final calls = <Invocation>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add(invocation);
    return null;
  }

  Iterable<Invocation> named(String name) => calls.where((call) => call.memberName == Symbol(name));
}

/// An equirectangular image of [width] x [width] / 2 texels in square cells of [cell] texels, each of its own random
/// opaque colour
class _Cells {
  _Cells(this.width, this.cell) : height = width ~/ 2 {
    final random = math.Random(39);
    _colors = Uint32List.fromList(
      List.generate((width ~/ cell) * (height ~/ cell), (_) => 0xff000000 | random.nextInt(0x1000000)),
    );
  }

  final int width;
  final int height;
  final int cell;
  late final Uint32List _colors;

  /// The colour of the cell at [column] and [row], as 0xAABBGGRR (the bytes R, G, B, A)
  int color(int column, int row) => _colors[row * (width ~/ cell) + column];

  Future<ui.Image> image() {
    final pixels = Uint32List(width * height);
    final columns = width ~/ cell;
    for (var y = 0; y < height; y++) {
      final row = (y ~/ cell) * columns;
      final line = y * width;
      for (var x = 0; x < width; x++) {
        pixels[line + x] = _colors[row + x ~/ cell];
      }
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(pixels.buffer.asUint8List(), width, height, ui.PixelFormat.rgba8888, completer.complete);
    return completer.future;
  }
}

Future<Uint8List> _render(CustomPainter painter, Size size) async {
  final recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder), size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.round(), size.height.round());
  final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return bytes!.buffer.asUint8List();
}

void main() {
  late Drift db;
  late StoreService store;

  setUp(() async {
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    store = await StoreService.create(storeRepository: StoreRepository(db), listenUpdates: false);
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await store.dispose();
    await db.close();
  });

  Future<void> pumpViewer(
    WidgetTester tester, {
    required int width,
    required int height,
    Future<ui.FragmentProgram> Function()? program,
  }) async {
    final image = (await tester.runAsync(() => createTestImage(width: width, height: height)))!;
    addTearDown(image.dispose);
    final PanoramaSource source = (image: _TestImageProvider(image), name: 'lilienstein.jpg', length: null, read: null);
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: locales.values.toList(),
        path: translationsPath,
        startLocale: locales.values.first,
        fallbackLocale: locales.values.first,
        saveLocale: false,
        useFallbackTranslations: true,
        assetLoader: const CodegenLoader(),
        child: ProviderScope(
          overrides: [
            storeServiceProvider.overrideWithValue(store),
            isHorizonOsProvider.overrideWith((ref) => false),
            tvModeProvider.overrideWithValue(false),
            if (program != null) panoramaSphereProgramProvider.overrideWithValue(program),
          ],
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: PanoramaViewerPage.source(source: source),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The shader is read from the assets of the app, off the frames
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
  }

  /// What the painter of the sphere draws on a view of [size]
  _RecordingCanvas paintSphere(WidgetTester tester, Size size) {
    final painters = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .where((painter) => painter.runtimeType.toString() == '_SpherePainter')
        .toList();
    expect(painters, hasLength(1), reason: 'the sphere shows');
    final canvas = _RecordingCanvas();
    painters.single!.paint(canvas, size);
    return canvas;
  }

  for (final platform in [TargetPlatform.linux, TargetPlatform.windows, TargetPlatform.macOS]) {
    testWidgets('${platform.name}: the sphere of an 8192 x 4096 panorama is drawn per pixel by the shader', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      await pumpViewer(tester, width: 8192, height: 4096);
      final canvas = paintSphere(tester, const Size(2560, 1440));
      expect(
        canvas.named('drawVertices'),
        isEmpty,
        reason:
            'drawVertices hands texture coordinates to the rasteriser, which software OpenGL rounds to a few texels '
            'of an 8192 px panorama: blocks',
      );
      final rects = canvas.named('drawRect').toList();
      expect(rects, hasLength(1), reason: 'one rectangle over the view');
      expect(rects.single.positionalArguments[0], Offset.zero & const Size(2560, 1440));
      expect((rects.single.positionalArguments[1] as Paint).shader, isA<ui.FragmentShader>());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a phone keeps the mesh of the sphere', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await pumpViewer(tester, width: 512, height: 256);
    final canvas = paintSphere(tester, const Size(800, 600));
    expect(canvas.named('drawVertices'), hasLength(1));
    expect(canvas.named('drawRect'), isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the mesh draws the sphere until the shader is loaded, then the shader', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final loading = Completer<ui.FragmentProgram>();
    await pumpViewer(tester, width: 512, height: 256, program: () => loading.future);
    expect(paintSphere(tester, const Size(800, 600)).named('drawVertices'), hasLength(1), reason: 'no wait');
    final program = (await tester.runAsync(() => ui.FragmentProgram.fromAsset(panoramaSphereShaderAsset)))!;
    loading.complete(program);
    await tester.pumpAndSettle();
    final canvas = paintSphere(tester, const Size(800, 600));
    expect(canvas.named('drawVertices'), isEmpty);
    expect(canvas.named('drawRect'), hasLength(1));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a shader that cannot be loaded leaves the mesh, and no error over the picture', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    await pumpViewer(tester, width: 512, height: 256, program: () => Future.error(Exception('no shader')));
    expect(paintSphere(tester, const Size(800, 600)).named('drawVertices'), hasLength(1));
    expect(find.text('Error loading image'), findsNothing);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  test('the uniforms, in the order of the shader; four points per pixel only where the image is shrunk', () {
    List<double> uniforms(double fov, {Rect crop = fullSphereCrop, Rect texture = const Rect.fromLTWH(0, 0, 1, 1)}) =>
        panoramaSphereUniforms(
          size: const Size(2560, 1440),
          image: const Size(8191, 4095),
          crop: crop,
          textureRect: texture,
          longitude: 90,
          latitude: -30,
          fov: fov,
        );
    final normal = uniforms(90);
    expect(normal, hasLength(16));
    expect(normal.sublist(0, 4), [2560, 1440, math.pi / 2, -math.pi / 6]);
    expect(normal[4], closeTo(720, 1e-9), reason: 'the focal length at 90°');
    // 8191 texels over 360° at 720 px per radian: 1.81 texels per pixel
    expect(normal[5], 1);
    expect(normal.sublist(6, 10), [0, 0, 1, 1]);
    expect(normal.sublist(10, 14), [0, 0, 1, 1]);
    expect(normal[14], closeTo(0.5 / 8191, 1e-12));
    expect(normal[15], closeTo(0.5 / 4095, 1e-12));
    expect(uniforms(45)[5], 0, reason: '0.75 texels per pixel');
    // The left half of a side by side VR180: half as many texels over half the sphere
    final vr180 = uniforms(90, crop: halfSphereCrop, texture: const Rect.fromLTWH(0, 0, 0.5, 1));
    expect(vr180.sublist(6, 14), [0.25, 0, 0.5, 1, 0, 0, 0.5, 1]);
    expect(vr180[5], 1);
  });

  group('the shader in the tests, on 8192 x 4096 cells of 8 texels', () {
    late _Cells cells;
    late ui.Image image;
    late ui.FragmentProgram program;

    setUpAll(() async {
      cells = _Cells(8192, 8);
      image = await cells.image();
      program = await ui.FragmentProgram.fromAsset(panoramaSphereShaderAsset);
    });

    tearDownAll(() => image.dispose());

    const size = Size(320, 240);

    /// Renders the sphere and, at the point where the viewer's own projection puts the centre of each cell of
    /// [textureRect] in view, compares the pixel with the colour of that cell. Returns the cells compared and those that
    /// differ by more than 2 in a channel.
    Future<({int compared, int wrong})> check(
      WidgetTester tester, {
      required double longitude,
      required double latitude,
      double fov = 10,
      Rect crop = fullSphereCrop,
      Rect textureRect = const Rect.fromLTWH(0, 0, 1, 1),
    }) async {
      final out = (await tester.runAsync(
        () => _render(
          panoramaSpherePainter(
            program: program,
            image: image,
            crop: crop,
            textureRect: textureRect,
            longitude: longitude,
            latitude: latitude,
            fov: fov,
          ),
          size,
        ),
      ))!;
      var compared = 0;
      var wrong = 0;
      final columns = cells.width ~/ cells.cell;
      final rows = cells.height ~/ cells.cell;
      for (var row = 0; row < rows; row++) {
        for (var column = 0; column < columns; column++) {
          final tx = (column + 0.5) / columns;
          final ty = (row + 0.5) / rows;
          if (!textureRect.contains(Offset(tx, ty))) {
            continue;
          }
          final sx = crop.left + crop.width * (tx - textureRect.left) / textureRect.width;
          final sy = crop.top + crop.height * (ty - textureRect.top) / textureRect.height;
          final at = projectSpherePoint(
            (longitude: 360 * (sx - 0.5), latitude: 90 - 180 * sy),
            longitude: longitude,
            latitude: latitude,
            fov: fov,
            size: size,
          );
          if (at == null || at.dx < 2 || at.dy < 2 || at.dx > size.width - 2 || at.dy > size.height - 2) {
            continue;
          }
          final i = (at.dy.floor() * size.width.round() + at.dx.floor()) * 4;
          final expected = cells.color(column, row);
          compared++;
          for (var channel = 0; channel < 4; channel++) {
            if ((out[i + channel] - ((expected >> (8 * channel)) & 0xff)).abs() > 2) {
              wrong++;
              break;
            }
          }
        }
      }
      return (compared: compared, wrong: wrong);
    }

    Future<int> alphaAt(WidgetTester tester, Offset at, {required double longitude, required Rect crop}) async {
      final out = (await tester.runAsync(
        () => _render(
          panoramaSpherePainter(
            program: program,
            image: image,
            crop: crop,
            textureRect: const Rect.fromLTWH(0, 0, 0.5, 1),
            longitude: longitude,
            latitude: 0,
            fov: 10,
          ),
          size,
        ),
      ))!;
      return out[(at.dy.floor() * size.width.round() + at.dx.floor()) * 4 + 3];
    }

    testWidgets('each cell where the viewer projects it, to the texel', (tester) async {
      final views = {
        'the back half of the image (u from 0.5 to 1), where a half precision coordinate is 4 texels': await check(
          tester,
          longitude: 120,
          latitude: 10,
        ),
        'across the seam of the image, behind the start of the view': await check(
          tester,
          longitude: 180,
          latitude: -20,
        ),
        'near the top pole': await check(tester, longitude: -60, latitude: 70),
        'zoomed in, 4.7 px per texel': await check(tester, longitude: 33, latitude: 0, fov: 2),
        'a VR180 eye, the left half of a side by side picture': await check(
          tester,
          longitude: 60,
          latitude: 5,
          crop: halfSphereCrop,
          textureRect: const Rect.fromLTWH(0, 0, 0.5, 1),
        ),
        'a partial panorama whose crop goes round the back': await check(
          tester,
          longitude: 175,
          latitude: 0,
          crop: const Rect.fromLTWH(0.8, 0.25, 0.4, 0.5),
        ),
      };
      for (final MapEntry(key: view, value: result) in views.entries) {
        debugPrint('$view: ${result.compared} cells, ${result.wrong} wrong');
        expect(result.compared, greaterThan(40), reason: view);
        expect(result.wrong, 0, reason: view);
      }
    });

    testWidgets('outside the crop, the black of the viewer shows through', (tester) async {
      // A VR180 eye covers the front half: behind, nothing is drawn; in front, opaque
      expect(await alphaAt(tester, size.center(Offset.zero), longitude: 180, crop: halfSphereCrop), 0);
      expect(await alphaAt(tester, size.center(Offset.zero), longitude: 0, crop: halfSphereCrop), 255);
    });
  });
}
