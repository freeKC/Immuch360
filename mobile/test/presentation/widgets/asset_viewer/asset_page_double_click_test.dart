// A double click on a video of the asset viewer (the Immich library, the albums, the search, the opened files) on a
// computer: full screen, never the zoom of PhotoView (video_double_click.dart, 29 November 2026). A photo keeps the zoom
// of release 53 (desktop_photo_zoom.dart), a motion photo too; a phone keeps the double tap zoom of PhotoView.

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/desktop/window/desktop_photo_zoom.dart';
import 'package:immich_mobile/desktop/window/full_screen.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/asset_page.widget.dart';
import 'package:immich_mobile/providers/asset_viewer/asset_viewer.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/widgets/photo_view/photo_view.dart';

import '../../../desktop/window/full_screen_fakes.dart';
import '../../../fixtures/asset.stub.dart';
import '../../../unit/presentation/presentation_context.dart';

class _OneAssetTimeline extends TimelineService {
  _OneAssetTimeline(this.asset)
    : super((
        assetSource: (_, _) async => [],
        bucketSource: () => Stream.value(const [Bucket(assetCount: 1)]),
        origin: TimelineOrigin.main,
      ));

  final BaseAsset asset;

  @override
  int get totalAssets => 1;

  @override
  BaseAsset? getAssetSafe(int index) => index == 0 ? asset : null;
}

class _Viewer extends AssetViewerStateNotifier {
  _Viewer(this.asset);

  final BaseAsset asset;

  @override
  AssetViewerState build() {
    super.build();
    return AssetViewerState(currentAsset: asset);
  }
}

void main() {
  late PresentationContext context;
  late FakeFullScreenWindow window;
  final photo = LocalAssetStub.image1;
  final video = LocalAssetStub.image1.copyWith(id: 'video1', type: AssetType.video, durationMs: 120000);

  setUp(() async {
    context = await PresentationContext.create();
    window = FakeFullScreenWindow();
  });
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await context.dispose();
  });

  Future<ProviderContainer> pumpPage(WidgetTester tester, BaseAsset asset) async {
    final container = ProviderContainer(
      overrides: [
        ...context.overrides,
        timelineServiceProvider.overrideWithValue(_OneAssetTimeline(asset)),
        assetViewerProvider.overrideWith(() => _Viewer(asset)),
        desktopWindowProvider.overrideWithValue(window),
      ],
    );
    addTearDown(container.dispose);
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
              home: const Material(child: AssetPage(index: 0, heroOffset: 0)),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    return container;
  }

  PhotoView view(WidgetTester tester) => tester.widget<PhotoView>(find.byType(PhotoView));

  Offset middle(WidgetTester tester) => tester.getCenter(find.byType(PhotoView));

  for (final platform in const [TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS]) {
    testWidgets('${platform.name}: a double click on a video goes full screen once and zooms nothing; again leaves', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      final container = await pumpPage(tester, video);
      expect(view(tester).onDoubleTap, isNotNull);
      final controls = container.read(assetViewerProvider).showingControls;

      await doubleClickAt(tester, middle(tester));
      await tester.pump(kDoubleTapTimeout);
      await tester.pump(const Duration(milliseconds: 400));
      expect(window.calls, [true]);
      expect(container.read(assetViewerProvider).isZoomed, isFalse, reason: 'no zoom');
      expect(container.read(assetViewerProvider).showingControls, controls, reason: 'the bars did not flip');

      await doubleClickAt(tester, middle(tester));
      await tester.pump(kDoubleTapTimeout);
      await tester.pump(const Duration(milliseconds: 400));
      expect(window.calls, [true, false]);
      expect(container.read(assetViewerProvider).isZoomed, isFalse);
      expect(container.read(assetViewerProvider).showingControls, controls);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a single click on a video still shows or hides the bars, once', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final container = await pumpPage(tester, video);
    final before = container.read(assetViewerProvider).showingControls;

    await tester.tapAt(middle(tester), kind: PointerDeviceKind.mouse);
    await tester.pump(kDoubleTapTimeout);
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(assetViewerProvider).showingControls, !before);
    expect(window.calls, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a photo keeps the double click zoom of release 53 and no full screen', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpPage(tester, photo);
    expect(view(tester).onDoubleTap, isNull);
    expect(find.byType(DesktopPhotoZoom), findsOneWidget, reason: 'the zoom of a computer has the double click');
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
    expect(window.calls, isEmpty);
  });

  testWidgets('a phone: a video keeps the double tap of PhotoView', (tester) async {
    await pumpPage(tester, video);
    expect(view(tester).onDoubleTap, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
