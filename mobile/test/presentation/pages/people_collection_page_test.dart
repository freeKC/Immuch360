// The People page: on a computer the faces fill the width of the window, as many per row as fit, each sized to its
// cell (gthrepwood, Discussion 12: "small face placeholders 6 x 3 row" on a large screen); a phone keeps its 3 columns
// of fixed faces.

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/data/store.dart';
import 'package:immich_mobile/domain/models/person.model.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/presentation/pages/people_collection.page.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';

import '../../unit/presentation/presentation_context.dart';

void main() {
  late PresentationContext context;

  // The face thumbnails read the server address from the store
  setUp(() async => context = await PresentationContext.create());
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await context.dispose();
  });

  final people = [for (var i = 0; i < 30; i++) Person(id: 'person-$i', name: 'Person $i')];

  Future<void> pumpPage(WidgetTester tester, Size window) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
            Store.people.all().overrideWith((ref) => Stream.value(people)),
            tvModeProvider.overrideWithValue(false),
          ],
          child: Builder(
            builder: (context) => MaterialApp(
              debugShowCheckedModeBanner: false,
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: const PeopleCollectionPage(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // The faces cannot load without a server: their errors are not what is tested here
    tester.takeException();
  }

  /// The faces of the first row and the diameter of a face
  (int, double) firstRow(WidgetTester tester) {
    final faces = find.byType(CircleAvatar);
    final top = tester.getTopLeft(faces.first).dy;
    final inRow = faces.evaluate().where((face) => tester.getTopLeft(find.byWidget(face.widget)).dy == top).length;
    return (inRow, tester.getSize(faces.first).width);
  }

  for (final platform in const [TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS]) {
    testWidgets('${platform.name}: a wide window shows more and larger faces', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      await pumpPage(tester, const Size(1920, 1080));

      final (columns, diameter) = firstRow(tester);
      expect(columns, inInclusiveRange(9, 12), reason: 'build 38 kept 6 per row whatever the width');
      expect(diameter, greaterThan(120), reason: 'build 38 kept 100 pixels whatever the cell');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('${platform.name}: a narrow window keeps faces that fill their cells', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      await pumpPage(tester, const Size(900, 800));

      final (columns, diameter) = firstRow(tester);
      expect(columns, 5);
      expect(diameter, greaterThan(120));
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a phone keeps its 3 columns of fixed faces', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await pumpPage(tester, const Size(400, 800));

    final (columns, diameter) = firstRow(tester);
    expect(columns, 3);
    expect(diameter, 96);
    debugDefaultTargetPlatformOverride = null;
  });
}
