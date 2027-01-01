// The dates at the top of the range calendar of a phone (the search page and the 360° tab): both are shown whole, also
// for a range over two years, which is what Last month is in January. Drawn with the theme and the font of the app.

import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/presentation/widgets/search/range_picker_header.dart';
import 'package:immich_mobile/theme/theme_data.dart';
import 'package:immich_mobile/utils/fallback_localizations.dart';

final _ranges = [
  // Last month on 15 January, the last three months on 1 January
  DateTimeRange(start: DateTime(2026, 12), end: DateTime(2027, 1, 15)),
  DateTimeRange(start: DateTime(2026, 10), end: DateTime(2027)),
  // Two long dates
  DateTimeRange(start: DateTime(2025, 9, 30), end: DateTime(2026, 11, 28)),
  // Within a past year, where only the end has its year
  DateTimeRange(start: DateTime(2025, 5), end: DateTime(2025, 6, 15)),
];

void main() {
  setUpAll(() async {
    final font = FontLoader('GoogleSans');
    for (final face in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final bytes = File('fonts/GoogleSans/GoogleSans-$face.ttf').readAsBytesSync();
      font.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await font.load();
  });

  /// The calendar of the app on [range], on a screen of [size] in [locale] with the texts at [scale]
  Future<void> openCalendar(
    WidgetTester tester, {
    required Size size,
    required Locale locale,
    required double scale,
    required DateTimeRange range,
  }) async {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      EasyLocalization(
        key: UniqueKey(),
        supportedLocales: locales.values.toList(),
        path: translationsPath,
        startLocale: locale,
        fallbackLocale: locales.values.first,
        saveLocale: false,
        useFallbackTranslations: true,
        assetLoader: const CodegenLoader(),
        child: Builder(
          builder: (context) => MaterialApp(
            // As main.dart does
            localizationsDelegates: [...context.localizationDelegates, ...fallbackLocalizationDelegates],
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            theme: getThemeData(
              colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
              locale: context.locale,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDateRangePicker(
                    context: context,
                    firstDate: DateTime(1900),
                    lastDate: DateTime(2027, 1, 15),
                    initialDateRange: range,
                    builder: fitRangePickerHeader,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(Localizations.localeOf(tester.element(find.text('Open'))), locale);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  /// The start, the dash and the end at the top of the calendar
  List<RenderParagraph> header(WidgetTester tester) {
    final row = find.ancestor(of: find.text(' – '), matching: find.byType(Row)).first;
    return tester.renderObjectList<RenderParagraph>(find.descendant(of: row, matching: find.byType(RichText))).toList();
  }

  void expectWhole(WidgetTester tester, String reason) {
    expect(tester.takeException(), isNull, reason: reason);
    final texts = header(tester);
    expect(texts, hasLength(3), reason: reason);
    for (final text in texts) {
      expect(text.didExceedMaxLines, isFalse, reason: '"${text.text.toPlainText()}" is cut: $reason');
    }
  }

  for (final language in ['en', 'fr', 'de']) {
    for (final width in [320.0, 360.0, 412.0]) {
      testWidgets('$language, $width dp: both dates are whole at each text size', (tester) async {
        for (final scale in [1.0, 1.15, 1.3, 2.0]) {
          for (final range in _ranges) {
            await openCalendar(tester, size: Size(width, 780), locale: Locale(language), scale: scale, range: range);
            expectWhole(tester, '$range at $scale');
          }
        }
      });
    }
  }

  testWidgets('both dates are whole in every language of the app on a 360 dp phone', (tester) async {
    for (final locale in locales.values) {
      await openCalendar(tester, size: const Size(360, 780), locale: locale, scale: 1.3, range: _ranges.first);
      expectWhole(tester, '$locale');
    }
  });

  testWidgets('the dates keep the size of the theme where there is room for them', (tester) async {
    await openCalendar(tester, size: const Size(800, 1280), locale: const Locale('en'), scale: 1, range: _ranges.first);
    expectWhole(tester, 'tablet');
    expect(header(tester).first.text.style!.fontSize, 26);
  });

  testWidgets('both dates are whole in every language with the bold text of the phone settings', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(boldText: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final range = DateTimeRange(start: DateTime(2025, 9, 28), end: DateTime(2026, 9, 28));
    for (final locale in locales.values) {
      await openCalendar(tester, size: const Size(360, 780), locale: locale, scale: 1, range: range);
      expectWhole(tester, '$locale');
    }
  });

  testWidgets('the dates follow the screen that turns', (tester) async {
    await openCalendar(tester, size: const Size(780, 360), locale: const Locale('en'), scale: 1, range: _ranges.first);
    expect(header(tester).first.text.style!.fontSize, 26);

    tester.view.physicalSize = const Size(360, 780) * 3;
    await tester.pumpAndSettle();
    expectWhole(tester, 'back in portrait');
  });

  // From a screen with room for the largest dates to one without, and back
  const turns = [
    (Size(360, 780), Size(780, 360)),
    (Size(780, 360), Size(360, 780)),
    // The window of a computer, a split screen
    (Size(700, 800), Size(450, 800)),
  ];
  for (final (from, to) in turns) {
    final range = DateTimeRange(start: DateTime(2026, 6, 10), end: DateTime(2026, 6, 12));
    final name = '${from.width.toInt()}x${from.height.toInt()} to ${to.width.toInt()}x${to.height.toInt()}';

    testWidgets('the days just picked stay when the screen turns, $name', (tester) async {
      await openCalendar(tester, size: from, locale: const Locale('en'), scale: 1, range: range);
      for (final day in ['17', '19']) {
        await tester.tap(find.text(day).hitTestable().first);
        await tester.pumpAndSettle();
      }
      List<String> dates() => [for (final text in header(tester)) text.text.toPlainText()];
      final picked = dates();
      expect(picked.first, startsWith('Jun 17'));
      expect(picked.last, startsWith('Jun 19'));

      tester.view.physicalSize = to * 3;
      await tester.pumpAndSettle();
      expect(dates(), picked);
      expectWhole(tester, name);
    });

    testWidgets('the text entry stays open with its text when the screen turns, $name', (tester) async {
      await openCalendar(tester, size: from, locale: const Locale('en'), scale: 1, range: range);
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pumpAndSettle();
      // A date being typed, and a whole one
      await tester.enterText(find.byType(TextField).first, '6/5/');
      await tester.enterText(find.byType(TextField).last, '6/20/2026');
      await tester.pumpAndSettle();

      tester.view.physicalSize = to * 3;
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNWidgets(2));
      expect(find.text('6/5/'), findsOneWidget);
      expect(find.text('6/20/2026'), findsOneWidget);
    });
  }
}
