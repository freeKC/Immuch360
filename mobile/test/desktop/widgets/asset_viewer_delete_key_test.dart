// The Delete key of a computer in the photo viewer: it does what the delete button of the viewer's bottom bar does,
// with the same confirmation (a photo of the server goes to its trash with an Undo; a permanent delete asks first).
// Nothing where that button is not offered (a file only on this computer, the read only mode), and a phone is not
// changed.

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/asset_viewer.page.dart';
import 'package:immich_mobile/providers/asset_viewer/asset_viewer.provider.dart';
import 'package:immich_mobile/providers/infrastructure/readonly_mode.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/widgets/common/confirm_dialog.dart';
import 'package:immich_ui/immich_ui.dart' show scaffoldMessengerKey;
import 'package:mocktail/mocktail.dart';

import '../../service.mocks.dart';
import '../../unit/factories/local_asset_factory.dart';
import '../../unit/factories/remote_asset_factory.dart';
import '../../unit/presentation/presentation_context.dart';

class _SeededAssetViewerNotifier extends AssetViewerStateNotifier {
  _SeededAssetViewerNotifier(this._asset);

  final BaseAsset _asset;

  @override
  AssetViewerState build() {
    super.build();
    return AssetViewerState(currentAsset: _asset, showingControls: true);
  }
}

class _ReadOnly extends ReadOnlyModeNotifier {
  @override
  bool build() => true;
}

void main() {
  late PresentationContext context;
  late MockAssetService assetService;

  setUp(() async {
    context = await PresentationContext.create();
    assetService = context.service.asset.service;
    when(() => assetService.watchAsset(any())).thenAnswer((_) => const Stream.empty());
    when(() => assetService.watchExif(any())).thenAnswer((_) => Stream.value(null));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[]),
    );
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      null,
    );
    await context.dispose();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    // The photos cannot load without the platform: their errors are not what is tested here
    tester.takeException();
  }

  Future<void> pumpViewer(WidgetTester tester, BaseAsset asset, {bool readOnly = false}) async {
    final timeline = TimelineService((
      assetSource: (index, count) async => [asset].skip(index).take(count).toList(),
      bucketSource: () => Stream.value([const Bucket(assetCount: 1)]),
      origin: TimelineOrigin.main,
    ));
    addTearDown(timeline.dispose);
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
            tvModeProvider.overrideWithValue(false),
            if (readOnly) readonlyModeProvider.overrideWith(_ReadOnly.new),
            assetViewerProvider.overrideWith(() => _SeededAssetViewerNotifier(asset)),
          ],
          child: Builder(
            builder: (context) => MaterialApp(
              debugShowCheckedModeBanner: false,
              scaffoldMessengerKey: scaffoldMessengerKey,
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: Material(child: AssetViewerPage(initialIndex: 0, timelineService: timeline)),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> pressDelete(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await settle(tester);
  }

  RemoteAsset owned({DateTime? deletedAt}) =>
      RemoteAssetFactory.create(ownerId: context.currentUser.id, deletedAt: deletedAt);

  for (final platform in const [TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS]) {
    group(platform.name, () {
      testWidgets('Delete moves the photo on screen to the trash of the server, as the delete button does', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        final asset = owned();
        await pumpViewer(tester, asset);

        await pressDelete(tester);

        verify(() => assetService.trash([asset.id])).called(1);
        expect(find.text('Undo'), findsOneWidget, reason: 'the trash keeps its Undo');
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('a permanent delete asks first, and Cancel keeps the photo', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        final asset = owned(deletedAt: DateTime(2026));
        await pumpViewer(tester, asset);

        await pressDelete(tester);

        expect(find.byType(ConfirmDialog), findsOneWidget);
        await tester.tap(find.descendant(of: find.byType(ConfirmDialog), matching: find.byType(TextButton)).at(0));
        await settle(tester);
        verifyNever(() => assetService.delete(any()));
        verifyNever(() => assetService.trash(any()));
        debugDefaultTargetPlatformOverride = null;
      });
    });
  }

  testWidgets('a file only on this computer has no delete button, and Delete does nothing to it', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpViewer(tester, LocalAssetFactory.create());

    await pressDelete(tester);

    expect(find.byType(ConfirmDialog), findsNothing);
    verifyNever(() => assetService.trash(any()));
    verifyNever(() => assetService.delete(any()));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the read only mode deletes nothing', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    await pumpViewer(tester, owned(), readOnly: true);

    await pressDelete(tester);

    verifyNever(() => assetService.trash(any()));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Delete while the description field has the keyboard deletes no photo', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpViewer(tester, owned());
    ProviderScope.containerOf(
      tester.element(find.byType(AssetViewer)),
    ).read(assetViewerProvider.notifier).setShowingDetails(true);
    await settle(tester);
    final field = find.byType(TextField);
    expect(field, findsWidgets);
    await tester.showKeyboard(field.first);
    await settle(tester);
    expect(
      tester.widget<EditableText>(find.descendant(of: field.first, matching: find.byType(EditableText))).focusNode,
      FocusManager.instance.primaryFocus,
    );

    await pressDelete(tester);

    verifyNever(() => assetService.trash(any()));
    verifyNever(() => assetService.delete(any()));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Delete held down deletes one photo, not one per repeat of the key', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final asset = owned();
    await pumpViewer(tester, asset);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.delete);
    for (var repeat = 0; repeat < 3; repeat++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.delete);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.delete);
    await settle(tester);

    verify(() => assetService.trash([asset.id])).called(1);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a phone is not changed', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await pumpViewer(tester, owned());

    await pressDelete(tester);

    verifyNever(() => assetService.trash(any()));
    debugDefaultTargetPlatformOverride = null;
  });
}
