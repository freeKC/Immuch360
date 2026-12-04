// The sphere of the 360° photo viewer on a computer is drawn per pixel by a shader, not with drawVertices. Under
// software OpenGL (Mesa llvmpipe: virtual machines, remote desktops, the Xvfb takes of the films) the texture
// coordinates drawVertices hands to the rasteriser lost their precision: an 8191 px wide panorama showed square blocks
// of a few texels at normal zoom, from a share as from a local folder (desktop build 38, report of 3 Dec 2026). The
// phones, on a GPU, keep the mesh.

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

  Future<void> pumpViewer(WidgetTester tester, {required int width, required int height}) async {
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
}
