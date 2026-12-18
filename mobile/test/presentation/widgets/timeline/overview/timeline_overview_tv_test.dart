// The months and the years of a timeline on a 1080p TV, with the remote alone: three chips above the list (All,
// Months, Years) that OK switches to, the focus staying on the chip; channel down from a tile goes to the months, the
// block of its month focused, then to the years, the cell of its month focused; channel up comes back the same way,
// to the very tile it left. OK on a month or on a cell of a year opens the grid at that month, its first tile focused.
// Back in the months returns to the grid with the focus on the month that had it. A held channel key moves one level,
// page down still scrolls the grid, and the tiles per row of the setting are never written. Two level keys one frame
// apart keep the focus on the month, and Right at the end of a short row never lands on a chip far above. On a phone
// nothing of it shows: no chips, the channel keys do nothing, the cells of a year take no focus.

import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/config/timeline_config.dart';
import 'package:immich_mobile/domain/models/settings_key.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail_tile.widget.dart';
import 'package:immich_mobile/presentation/widgets/timeline/overview/overview_blocks.widget.dart';
import 'package:immich_mobile/presentation/widgets/timeline/timeline.widget.dart';
import 'package:immich_mobile/presentation/widgets/tv/remote_focusable.widget.dart';
import 'package:immich_mobile/presentation/widgets/tv/tv_shell.widget.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/widgets/common/mesmerizing_sliver_app_bar.dart';

import '../../../../fixtures/asset.stub.dart';
import '../../../../unit/presentation/presentation_context.dart';

/// The settings the timeline writes, kept here
class _Settings extends Fake implements SettingsRepository {
  final writes = <Object?>[];

  @override
  Future<void> write<T, U extends T>(SettingsKey<T> key, U value) async => writes.add(value);
}

/// Two days a month of three assets each, every month from December 2026 down to January 2024: the assets of a month
/// are six, December 2026 holds a0 to a5, November a6 to a11, and so on
List<Bucket> _threeYears() => [
  for (var year = 2026; year >= 2024; year--)
    for (var month = 12; month >= 1; month--) ...[
      TimeBucket(date: DateTime(year, month, 20), assetCount: 3),
      TimeBucket(date: DateTime(year, month, 5), assetCount: 3),
    ],
];

void main() {
  late PresentationContext context;
  late _Settings settings;

  setUp(() async {
    context = await PresentationContext.create();
    settings = _Settings();
  });
  tearDown(() => context.dispose());

  /// The timeline on a Google TV at 1920 x 1080 and 320 dpi (960 x 540 dp) in the remote control layout, or on a phone
  /// [tilesPerRow]: the setting, 4 by default; [buckets]: three years of two days a month by default
  Future<void> pumpTimeline(
    WidgetTester tester, {
    bool tvMode = true,
    int tilesPerRow = 4,
    List<Bucket>? buckets,
  }) async {
    if (tvMode) {
      tester.view
        ..physicalSize = const Size(1920, 1080)
        ..devicePixelRatio = 2;
    } else {
      tester.view
        ..physicalSize = const Size(1206, 2622)
        ..devicePixelRatio = 3;
    }
    addTearDown(tester.view.reset);

    final shown = buckets ?? _threeYears();
    final total = shown.fold<int>(0, (sum, bucket) => sum + bucket.assetCount);
    final assets = List<BaseAsset>.generate(total, (i) => LocalAssetStub.image1.copyWith(id: 'a$i'));
    final service = TimelineService((
      assetSource: (i, n) async => assets.sublist(math.min(i, assets.length), math.min(i + n, assets.length)),
      bucketSource: () => Stream.value(shown),
      origin: TimelineOrigin.main,
    ));
    addTearDown(service.dispose);

    final router = RootStackRouter.build(
      routes: [
        AutoRoute(
          initial: true,
          page: PageInfo(
            'Timeline',
            builder: (_) => Timeline(
              readOnly: true,
              groupBy: GroupAssetsBy.day,
              // One bar on a TV; on a phone a plain one, the picture header animates without end
              appBar: tvMode
                  ? const MesmerizingSliverAppBar(title: 'Trip')
                  : const SliverToBoxAdapter(child: SizedBox(height: kToolbarHeight)),
            ),
          ),
        ),
      ],
    );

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
            timelineServiceProvider.overrideWithValue(service),
            appConfigProvider.overrideWithValue(AppConfig(timeline: TimelineConfig(tilesPerRow: tilesPerRow))),
            settingsProvider.overrideWithValue(settings),
            tvModeProvider.overrideWithValue(tvMode),
          ],
          child: Builder(
            builder: (context) => MaterialApp.router(
              routerConfig: router.config(),
              // As main.dart does
              builder: (context, child) => tvMode ? TvShell(child: child!) : child!,
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
            ),
          ),
        ),
      ),
    );
    // The translations, the segments, then the assets of the rows
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
  }

  Finder tiles() => find.byType(ThumbnailTile);
  Finder monthBlocks() => find.byType(OverviewMonthBlock);
  Finder yearBlocks() => find.byType(OverviewYearBlock);
  Finder chip(String label) => find.widgetWithText(ChoiceChip, label);

  /// Whether the focus is on [finder] or inside it
  bool focusIn(Finder finder) {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) {
      return false;
    }
    final targets = finder.evaluate().toSet();
    var found = targets.contains(focused);
    focused.visitAncestorElements((element) {
      found = found || targets.contains(element);
      return !found;
    });
    return found;
  }

  /// The block of a month, by its title
  Finder monthBlock(String title) => find.ancestor(of: find.text(title), matching: find.byType(OverviewMonthBlock));

  /// The cell of [month] (its short name) in the block of [year]
  Finder yearCell(int year, String month) => find.ancestor(
    of: find.descendant(of: find.byKey(ValueKey(year)), matching: find.text(month)),
    matching: find.byType(OverviewYearCell),
  );

  /// The asset of the focused tile, null when the focus is on no tile
  String? focusedAsset(WidgetTester tester) {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) {
      return null;
    }
    final tile = find.descendant(of: find.byWidget(focused.widget), matching: tiles());
    if (tile.evaluate().length != 1) {
      return null;
    }
    return tester.widget<ThumbnailTile>(tile).asset?.id;
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle(tester);
  }

  /// The focus on the tile of [assetId], built on the first screen
  Future<void> focusTile(WidgetTester tester, String assetId) async {
    final tile = find.byWidgetPredicate((widget) => widget is ThumbnailTile && widget.asset?.id == assetId);
    expect(tile, findsOneWidget);
    Focus.of(tester.element(tile)).requestFocus();
    await settle(tester);
    expect(focusedAsset(tester), assetId);
  }

  /// From the first tile, Down twice and Right: the second tile of 20 November 2026
  Future<void> toSecondTileOfNovember(WidgetTester tester) async {
    await focusTile(tester, 'a0');
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedAsset(tester), 'a7');
  }

  /// The arrows towards [target] until it has the focus, as a hand on a remote would go, 24 presses at most
  Future<void> walkTo(WidgetTester tester, Finder target) async {
    for (var i = 0; i < 24 && !focusIn(target); i++) {
      final focused = FocusManager.instance.primaryFocus!.rect;
      final goal = tester.getRect(target);
      final key = goal.center.dy > focused.bottom
          ? LogicalKeyboardKey.arrowDown
          : goal.center.dy < focused.top
          ? LogicalKeyboardKey.arrowUp
          : goal.center.dx < focused.center.dx
          ? LogicalKeyboardKey.arrowLeft
          : LogicalKeyboardKey.arrowRight;
      await press(tester, key);
    }
  }

  group('on a 1080p TV', () {
    testWidgets('the chips All, Months and Years: OK on Months shows the months and keeps the focus on the chip', (
      tester,
    ) async {
      await pumpTimeline(tester);
      expect(chip('All'), findsOneWidget, reason: 'the grid, shown');
      expect(chip('Months'), findsOneWidget);
      expect(chip('Years'), findsOneWidget);
      expect(tester.widget<ChoiceChip>(chip('All')).selected, isTrue);

      await focusTile(tester, 'a0');
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusIn(chip('All')), isTrue, reason: 'Up from the first row reaches the chips');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusIn(chip('Months')), isTrue);

      await press(tester, LogicalKeyboardKey.select);
      expect(monthBlocks(), findsWidgets, reason: 'OK on Months');
      expect(tiles(), findsNothing);
      expect(tester.widget<ChoiceChip>(chip('Months')).selected, isTrue);
      expect(focusIn(chip('Months')), isTrue, reason: 'the focus stays on the chip');

      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.select);
      expect(yearBlocks(), findsWidgets, reason: 'OK on Years');
      expect(focusIn(chip('Years')), isTrue);

      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusIn(find.byKey(const ValueKey(2026))), isTrue, reason: 'Down reaches the newest year');

      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(focusIn(chip('All')), isTrue);
      await press(tester, LogicalKeyboardKey.select);
      expect(tiles(), findsWidgets, reason: 'OK on All: the grid again');
      expect(yearBlocks(), findsNothing);
      expect(focusIn(chip('All')), isTrue);
      expect(settings.writes, isEmpty, reason: 'the tiles per row of the setting stay as they are');
    });

    testWidgets('channel down to the months and the years on the month of the tile, channel up back to that tile', (
      tester,
    ) async {
      await pumpTimeline(tester);
      await toSecondTileOfNovember(tester);

      await press(tester, LogicalKeyboardKey.channelDown);
      expect(monthBlocks(), findsWidgets, reason: 'channel down: the months');
      expect(focusIn(monthBlock('November 2026')), isTrue, reason: 'the block of the month of the tile');

      await press(tester, LogicalKeyboardKey.channelDown);
      expect(yearBlocks(), findsWidgets, reason: 'channel down again: the years');
      expect(focusIn(yearCell(2026, 'Nov')), isTrue, reason: 'the cell of the month in its year');

      await press(tester, LogicalKeyboardKey.channelDown);
      expect(yearBlocks(), findsWidgets, reason: 'the years are the last level');

      await press(tester, LogicalKeyboardKey.channelUp);
      expect(monthBlocks(), findsWidgets);
      expect(focusIn(monthBlock('November 2026')), isTrue);

      await press(tester, LogicalKeyboardKey.channelUp);
      expect(tiles(), findsWidgets, reason: 'channel up: the grid');
      expect(focusedAsset(tester), 'a7', reason: 'the very tile the remote left');
      expect(settings.writes, isEmpty);
    });

    testWidgets('deep in the grid, the months and back keep the month of the tile on screen and focused', (
      tester,
    ) async {
      await pumpTimeline(tester);
      await focusTile(tester, 'a0');
      // Down a row a day, two days a month: March 2025 is 21 months and a day further
      for (var press = 0; press < 43; press++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 150));
      }
      await settle(tester);
      expect(focusedAsset(tester), 'a129', reason: 'the first tile of 5 March 2025');

      await press(tester, LogicalKeyboardKey.channelDown);
      expect(focusIn(monthBlock('March 2025')), isTrue);
      final rect = FocusManager.instance.primaryFocus!.rect;
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(540));

      await press(tester, LogicalKeyboardKey.channelUp);
      expect(focusedAsset(tester), 'a129');
    });

    testWidgets('OK on a month opens the grid at that month, its first tile focused', (tester) async {
      await pumpTimeline(tester);
      await toSecondTileOfNovember(tester);
      await press(tester, LogicalKeyboardKey.channelDown);
      expect(focusIn(monthBlock('November 2026')), isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusIn(monthBlock('October 2026')), isTrue);

      await press(tester, LogicalKeyboardKey.select);
      expect(monthBlocks(), findsNothing);
      expect(tiles(), findsWidgets);
      expect(focusedAsset(tester), 'a12', reason: 'the first tile of October 2026');
      final rect = FocusManager.instance.primaryFocus!.rect;
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(540));
    });

    testWidgets('OK on a cell of a year opens the grid at that month, its first tile focused', (tester) async {
      await pumpTimeline(tester);
      await focusTile(tester, 'a0');
      await press(tester, LogicalKeyboardKey.channelDown);
      await press(tester, LogicalKeyboardKey.channelDown);
      expect(focusIn(yearCell(2026, 'Dec')), isTrue);

      // Down to the year 2025, then along its months to March
      await walkTo(tester, yearCell(2025, 'Mar'));
      expect(focusIn(yearCell(2025, 'Mar')), isTrue, reason: 'the cells of a year take the focus');

      await press(tester, LogicalKeyboardKey.select);
      expect(yearBlocks(), findsNothing);
      expect(focusedAsset(tester), 'a126', reason: 'the first tile of March 2025');
    });

    testWidgets('a chip focused earlier never takes the focus back while the grid comes, at the top of the list', (
      tester,
    ) async {
      // Seen on the emulator: the cell of the year left the screen with the years, Flutter gave the focus back to the
      // last item it had that was still there, the chip All, and the list scrolled up to it
      await pumpTimeline(tester);
      await focusTile(tester, 'a0');
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusIn(chip('All')), isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedAsset(tester), 'a0');

      await press(tester, LogicalKeyboardKey.channelDown);
      await press(tester, LogicalKeyboardKey.channelDown);
      await walkTo(tester, yearCell(2025, 'Mar'));
      await press(tester, LogicalKeyboardKey.select);
      expect(focusedAsset(tester), 'a126', reason: 'the first tile of March 2025, not the chip');

      await press(tester, LogicalKeyboardKey.channelDown);
      expect(focusIn(monthBlock('March 2025')), isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusIn(monthBlock('February 2025')), isTrue);
      await press(tester, LogicalKeyboardKey.channelUp);
      expect(focusedAsset(tester), 'a132', reason: 'the first tile of February 2025');
    });

    testWidgets('Back in the months: the grid, the focus on the month that had it', (tester) async {
      await pumpTimeline(tester);
      await toSecondTileOfNovember(tester);
      await press(tester, LogicalKeyboardKey.channelDown);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusIn(monthBlock('October 2026')), isTrue);

      final handled = await tester.binding.handlePopRoute();
      await settle(tester);
      expect(handled, isTrue, reason: 'the page stays');
      expect(monthBlocks(), findsNothing);
      expect(focusedAsset(tester), 'a12', reason: 'the first tile of October 2026');
    });

    testWidgets('a held channel key moves one level; page down still scrolls the grid', (tester) async {
      await pumpTimeline(tester);
      await focusTile(tester, 'a0');
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: find.byType(Timeline), matching: find.byType(Scrollable)).first,
      );
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(scrollable.position.pixels, greaterThan(0), reason: 'a screen further');
      expect(tiles(), findsWidgets);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.channelDown);
      await tester.pump();
      for (var repeat = 0; repeat < 5; repeat++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.channelDown);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.channelDown);
      await settle(tester);
      expect(monthBlocks(), findsWidgets, reason: 'the months, not the years');
    });

    testWidgets('two channel keys one frame apart: the years on the month of the tile, then back to that tile', (
      tester,
    ) async {
      // The second key came while the focus waited on the holder for the block of the month: the wait was dropped and
      // nothing took the focus again
      await pumpTimeline(tester);
      await toSecondTileOfNovember(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.channelDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.channelDown);
      await tester.pump();
      await settle(tester);
      expect(yearBlocks(), findsWidgets, reason: 'channel down twice: the years');
      expect(focusIn(yearCell(2026, 'Nov')), isTrue, reason: 'the cell of the month of the tile');

      await tester.sendKeyEvent(LogicalKeyboardKey.channelUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.channelUp);
      await tester.pump();
      await settle(tester);
      expect(tiles(), findsWidgets, reason: 'channel up twice: the grid');
      expect(focusedAsset(tester), 'a7', reason: 'the very tile the remote left');
    });

    testWidgets('OK on a month, then channel down a frame later: the months, the focus on that month', (tester) async {
      await pumpTimeline(tester);
      await focusTile(tester, 'a0');
      await press(tester, LogicalKeyboardKey.channelDown);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusIn(monthBlock('November 2026')), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.sendKeyEvent(LogicalKeyboardKey.channelDown);
      await settle(tester);
      expect(monthBlocks(), findsWidgets);
      expect(focusIn(monthBlock('November 2026')), isTrue, reason: 'the month OK opened');
    });

    testWidgets('Right from a tile alone at the end of its row keeps the focus and the list where they are', (
      tester,
    ) async {
      // One photo a day, one tile in each row: nothing to its right. The pinned bar of the page has nothing at its right
      // either, and Right went to a chip of the levels far above, the list back to its top.
      await pumpTimeline(
        tester,
        buckets: [
          for (var year = 2026; year >= 2025; year--)
            for (var month = 12; month >= 1; month--) ...[
              TimeBucket(date: DateTime(year, month, 20), assetCount: 1),
              TimeBucket(date: DateTime(year, month, 5), assetCount: 1),
            ],
        ],
      );
      await focusTile(tester, 'a0');
      for (var press = 0; press < 20; press++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 150));
      }
      await settle(tester);
      expect(focusedAsset(tester), 'a20');
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: find.byType(Timeline), matching: find.byType(Scrollable)).first,
      );
      final offset = scrollable.position.pixels;
      expect(offset, greaterThan(0));

      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedAsset(tester), 'a20', reason: 'nothing to the right of the tile');
      expect(scrollable.position.pixels, offset, reason: 'the list stays where it is');
    });
  });

  group('on a phone', () {
    testWidgets('no chips, the channel keys do nothing, the cells of a year take no focus', (tester) async {
      // 6 per row, from where a pinch goes on to the months and the years
      await pumpTimeline(tester, tvMode: false, tilesPerRow: 6);
      expect(find.byType(ChoiceChip), findsNothing);
      Focus.of(tester.element(tiles().first)).requestFocus();
      await settle(tester);
      await press(tester, LogicalKeyboardKey.channelDown);
      expect(tiles(), findsWidgets);
      expect(monthBlocks(), findsNothing);

      // The years by a pinch, as on a phone
      final center = tester.getCenter(find.byType(Timeline));
      final left = await tester.startGesture(center - const Offset(200, 0), pointer: 21);
      final right = await tester.startGesture(center + const Offset(200, 0), pointer: 22);
      await tester.pump();
      for (var i = 1; i <= 8; i++) {
        final span = 400 - 230 * i / 8;
        await left.moveTo(center - Offset(span / 2, 0));
        await right.moveTo(center + Offset(span / 2, 0));
        await tester.pump();
      }
      await left.up();
      await right.up();
      await settle(tester);
      expect(yearBlocks(), findsWidgets);
      expect(find.descendant(of: find.byType(OverviewYearCell), matching: find.byType(RemoteFocusable)), findsNothing);
      expect(find.byType(ChoiceChip), findsNothing);
    });
  });
}

Future<void> settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  // The thumbnails of the device do not load in a test
  tester.takeException();
}
