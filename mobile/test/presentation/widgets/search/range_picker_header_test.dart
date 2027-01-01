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

  testWidgets('the dates follow the screen that turns', (tester) async {
    await openCalendar(tester, size: const Size(780, 360), locale: const Locale('en'), scale: 1, range: _ranges.first);
    expect(header(tester).first.text.style!.fontSize, 26);

    tester.view.physicalSize = const Size(360, 780) * 3;
    await tester.pumpAndSettle();
    expectWhole(tester, 'back in portrait');
  });
}
