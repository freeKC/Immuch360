// The memories on a computer (video_double_click.dart, 29 November 2026): a double click on a video goes full screen
// and turns no page, a click on its right half still goes to the next one, once; a photo keeps its clicks at once.

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/desktop/window/full_screen.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/memory.model.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/presentation/pages/memory.page.dart';
import 'package:immich_mobile/presentation/widgets/memory/memory_card.widget.dart';
import 'package:immich_mobile/providers/haptic_feedback.provider.dart';

import '../../desktop/window/full_screen_fakes.dart';
import '../../test_utils.dart';
import '../../unit/presentation/presentation_context.dart';

class _NoHaptics extends HapticNotifier {
  _NoHaptics(super.ref);

  @override
  void selectionClick() {}

  @override
  void mediumImpact() {}
}

void main() {
  late PresentationContext context;
  late FakeFullScreenWindow window;
  final video = TestUtils.createRemoteAsset(id: 'v1', width: 400, height: 300).copyWith(type: AssetType.video);
  final memory = Memory(
    id: 'first',
    createdAt: DateTime(2026, 10, 1),
    updatedAt: DateTime(2026, 10, 1),
    ownerId: 'owner1',
    type: MemoryTypeEnum.onThisDay,
    data: const MemoryData(year: 2020),
    isSaved: false,
    memoryAt: DateTime(2026, 10, 1),
    assets: [
      video,
      TestUtils.createRemoteAsset(id: 'p1', width: 400, height: 300),
      TestUtils.createRemoteAsset(id: 'p2', width: 400, height: 300),
      TestUtils.createRemoteAsset(id: 'p3', width: 400, height: 300),
    ],
  );

  setUp(() async {
    context = await PresentationContext.create();
    window = FakeFullScreenWindow();
  });
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await context.dispose();
  });

  /// The images and the video cannot load here, which is beside the point
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    tester.takeException();
  }

  Future<void> pumpMemories(WidgetTester tester) async {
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
            ...context.overrides,
            hapticFeedbackProvider.overrideWith(_NoHaptics.new),
            desktopWindowProvider.overrideWithValue(window),
          ],
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: MemoryPage(memories: [memory], memoryIndex: 0),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  String current(WidgetTester tester) =>
      tester.widgetList<MemoryCard>(find.byType(MemoryCard)).firstWhere((card) => card.isCurrent).asset.id;

  Offset rightHalf(WidgetTester tester) {
    final size = tester.getSize(find.byType(MemoryPage));
    return Offset(size.width * 0.75, size.height / 2);
  }

  testWidgets('a double click on a video goes full screen and turns no page; a click still turns one', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpMemories(tester);
    expect(current(tester), 'v1');

    await doubleClickAt(tester, rightHalf(tester));
    await settle(tester);
    expect(window.calls, [true]);
    expect(current(tester), 'v1', reason: 'neither click went to the next memory');

    await doubleClickAt(tester, rightHalf(tester));
    await settle(tester);
    expect(window.calls, [true, false]);

    await tester.tapAt(rightHalf(tester), kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(current(tester), 'p1', reason: 'one click, one page');
    expect(window.calls, [true, false]);

    // A photo: its clicks as they were (the page turns), never full screen
    await doubleClickAt(tester, rightHalf(tester));
    await settle(tester);
    expect(current(tester), isNot('p1'));
    expect(window.calls, [true, false]);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a phone: two taps on a video turn the page as they did', (tester) async {
    await pumpMemories(tester);

    await doubleClickAt(tester, rightHalf(tester), kind: PointerDeviceKind.touch);
    await settle(tester);
    expect(current(tester), isNot('v1'));
    expect(window.calls, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
