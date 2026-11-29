// A double click on a video of the slideshow, on a computer: full screen (video_double_click.dart, 29 November 2026),
// never the tap of the slideshow; a photo and a phone keep what they did.

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/desktop/window/full_screen.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/presentation/widgets/slideshow/slideshow_slide.widget.dart';
import 'package:immich_mobile/widgets/photo_view/photo_view.dart';

import '../../../desktop/window/full_screen_fakes.dart';
import '../../../fixtures/asset.stub.dart';
import '../../../unit/presentation/presentation_context.dart';

void main() {
  late PresentationContext context;
  late FakeFullScreenWindow window;
  late int taps;
  final photo = LocalAssetStub.image1;
  final video = LocalAssetStub.image1.copyWith(id: 'video1', type: AssetType.video, durationMs: 120000);

  setUp(() async {
    context = await PresentationContext.create();
    window = FakeFullScreenWindow();
    taps = 0;
  });
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await context.dispose();
  });

  Future<void> pumpSlide(WidgetTester tester, BaseAsset asset) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [...context.overrides, desktopWindowProvider.overrideWithValue(window)],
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
              home: Material(
                child: SlideshowSlide(
                  asset: asset,
                  index: 0,
                  look: SlideshowLook.contain,
                  zoom: const AlwaysStoppedAnimation(0),
                  isCurrent: true,
                  onTapUp: () => taps++,
                  onCompleted: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
  }

  PhotoView view(WidgetTester tester) => tester.widget<PhotoView>(find.byType(PhotoView));

  testWidgets('a computer: a double click on a video goes full screen, again leaves it; a tap still taps once', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpSlide(tester, video);
    final middle = tester.getCenter(find.byType(PhotoView));

    await doubleClickAt(tester, middle);
    await tester.pump(kDoubleTapTimeout);
    expect(window.calls, [true]);
    expect(taps, 0);
    await doubleClickAt(tester, middle);
    await tester.pump(kDoubleTapTimeout);
    expect(window.calls, [true, false]);

    await tester.tapAt(middle, kind: PointerDeviceKind.mouse);
    await tester.pump(kDoubleTapTimeout);
    expect(taps, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a computer: a photo slide has no full screen of its own', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpSlide(tester, photo);
    expect(view(tester).onDoubleTap, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a phone: a video slide has none either', (tester) async {
    await pumpSlide(tester, video);
    expect(view(tester).onDoubleTap, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
