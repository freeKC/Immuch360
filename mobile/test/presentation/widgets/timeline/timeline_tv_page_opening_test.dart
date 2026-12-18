// A page of photos opened on a TV, the real timeline under the bar of an album of the server (its header of 400 dp) or
// under the bar of favorites, pushed through the router with the real navigation observer: the page opens on its first
// photo, focused and wholly on screen, as before the chips All, Months and Years came above the list; the chips are
// reached with Up from the first row, and Down comes back to that photo. A page whose photos are still read focuses
// no item meanwhile and its first photo once it shows, as before; an empty one (no chips then) gets what it got before.
// Off a TV (phones, tablets, the Quest, computers) the observer gives a new page nothing, whatever the
// platform: the same pages show no chips and no item of theirs is focused.

import 'dart:async';
import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/domain/models/album/album.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/config/timeline_config.dart';
import 'package:immich_mobile/domain/models/settings_key.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/models/user.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail_tile.widget.dart';
import 'package:immich_mobile/presentation/widgets/timeline/timeline.widget.dart';
import 'package:immich_mobile/presentation/widgets/tv/tv_shell.widget.dart';
import 'package:immich_mobile/providers/infrastructure/current_album.provider.dart';
import 'package:immich_mobile/providers/infrastructure/remote_album.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/routing/app_navigation_observer.dart';
import 'package:immich_mobile/widgets/common/mesmerizing_sliver_app_bar.dart';
import 'package:immich_mobile/widgets/common/remote_album_sliver_app_bar.dart';

import '../../../fixtures/asset.stub.dart';
import '../../../unit/presentation/presentation_context.dart';

class _Settings extends Fake implements SettingsRepository {
  @override
  Future<void> write<T, U extends T>(SettingsKey<T> key, U value) async {}
}

/// Two days a month of three assets each, every month from December 2026 down to January 2024
List<Bucket> _threeYears() => [
  for (var year = 2026; year >= 2024; year--)
    for (var month = 12; month >= 1; month--) ...[
      TimeBucket(date: DateTime(year, month, 20), assetCount: 3),
      TimeBucket(date: DateTime(year, month, 5), assetCount: 3),
    ],
];

final _album = RemoteAlbum(
  id: 'album-1',
  name: 'Panoramas',
  ownerId: 'owner-1',
  description: '',
  createdAt: DateTime(2024, 11, 9),
  updatedAt: DateTime(2024, 11, 9),
  isActivityEnabled: false,
  order: AlbumAssetOrder.desc,
  assetCount: 216,
  ownerName: 'Owner',
  isShared: false,
);

class _CurrentAlbum extends CurrentAlbumNotifier {
  @override
  RemoteAlbum? build() => _album;
}

/// The app with the real navigation observer and an auto router, as main.dart has them: "open" has the focus and
/// pushes [page]
class _Opener extends ConsumerStatefulWidget {
  const _Opener({required this.page, required this.localizations, required this.tvMode});

  final Widget page;
  final BuildContext localizations;
  final bool tvMode;

  @override
  ConsumerState<_Opener> createState() => _OpenerState();
}

class _OpenerState extends ConsumerState<_Opener> {
  late final _observer = AppNavigationObserver(ref: ref);
  late final _router = RootStackRouter.build(
    routes: [
      AutoRoute(
        initial: true,
        path: '/',
        page: PageInfo(
          'Home',
          builder: (_) => Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                autofocus: true,
                onPressed: () => context.router.pushPath('/page'),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
      AutoRoute(
        path: '/page',
        page: PageInfo('Page', builder: (_) => widget.page),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    routerConfig: _router.config(navigatorObservers: () => [_observer]),
    builder: (context, child) => TvShell(enabled: widget.tvMode, child: child!),
    localizationsDelegates: widget.localizations.localizationDelegates,
    supportedLocales: widget.localizations.supportedLocales,
    locale: widget.localizations.locale,
  );
}

/// The two shapes of a page of photos on a TV: an album of the server (its header of 400 dp puts the first row under
/// the bottom of a TV screen) and favorites (one bar; archive, places, videos, a folder of the device are built alike)
enum _Shape { album, favorites }

void main() {
  late PresentationContext context;

  setUp(() async => context = await PresentationContext.create());
  tearDown(() => context.dispose());

  final chipAll = find.byKey(const ValueKey('timeline_tv_level_grid'));
  final anyChip = find.byWidgetPredicate(
    (widget) => widget.key is ValueKey<String> && (widget.key! as ValueKey<String>).value.startsWith('timeline_tv_'),
  );
  final back = find.byIcon(Icons.arrow_back);

  Finder tile(String id) => find.byWidgetPredicate((widget) => widget is ThumbnailTile && widget.asset?.id == id);

  /// The asset of the focused tile, or null when the focus is on something else
  String? focusedAsset(WidgetTester tester) {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) {
      return null;
    }
    final found = find.descendant(of: find.byWidget(focused.widget), matching: find.byType(ThumbnailTile));
    return found.evaluate().length == 1 ? tester.widget<ThumbnailTile>(found).asset?.id : null;
  }

  /// Whether the focused item is [finder] or inside it
  bool focusIn(WidgetTester tester, Finder finder) {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) {
      return false;
    }
    final target = tester.element(finder);
    var inside = identical(focused, target);
    focused.visitAncestorElements((element) {
      inside = inside || identical(element, target);
      return !inside;
    });
    return inside;
  }

  /// What has the focus, for the reason of a failure
  String focusName() => '${FocusManager.instance.primaryFocus}';

  Widget pageOf(_Shape shape) => Timeline(
    readOnly: true,
    groupBy: GroupAssetsBy.day,
    appBar: switch (shape) {
      _Shape.album => RemoteAlbumSliverAppBar(
        kebabMenu: IconButton(icon: const Icon(Icons.more_vert), tooltip: 'Menu', onPressed: () {}),
      ),
      _Shape.favorites => const MesmerizingSliverAppBar(title: 'Favorites'),
    },
  );

  Future<void> wait(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Opens a page of [shape] with OK on a screen of 960 x 540 dp (a 1080p TV), in the remote control layout when
  /// [tvMode]. [buckets]: three years by default; its assets are read once [read] completes (at once without it).
  Future<void> open(
    WidgetTester tester,
    _Shape shape, {
    bool tvMode = true,
    List<Bucket>? buckets,
    Future<void>? read,
  }) async {
    tester.view
      ..physicalSize = const Size(1920, 1080)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final shown = buckets ?? _threeYears();
    final total = shown.fold<int>(0, (sum, bucket) => sum + bucket.assetCount);
    final assets = List<BaseAsset>.generate(total, (i) => LocalAssetStub.image1.copyWith(id: 'a$i'));
    final service = TimelineService((
      assetSource: (i, n) async {
        await read;
        return assets.sublist(math.min(i, assets.length), math.min(i + n, assets.length));
      },
      bucketSource: () => Stream.value(shown),
      origin: shape == _Shape.album ? TimelineOrigin.remoteAlbum : TimelineOrigin.favorite,
    ));
    addTearDown(service.dispose);
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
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
            timelineServiceProvider.overrideWithValue(service),
            appConfigProvider.overrideWithValue(const AppConfig(timeline: TimelineConfig(tilesPerRow: 4))),
            settingsProvider.overrideWithValue(_Settings()),
            tvModeProvider.overrideWithValue(tvMode),
            currentRemoteAlbumProvider.overrideWith(_CurrentAlbum.new),
            remoteAlbumDateRangeProvider.overrideWith(
              (ref, _) => Stream.value((DateTime(2024, 1, 5, 9), DateTime(2026, 12, 20, 18))),
            ),
            remoteAlbumSharedUsersProvider.overrideWith((ref, _) async => const <UserDto>[]),
          ],
          child: Builder(
            builder: (localizations) => _Opener(localizations: localizations, page: pageOf(shape), tvMode: tvMode),
          ),
        ),
      ),
    );
    await wait(tester);
    // OK on "open" with the remote, a tap elsewhere
    if (tvMode) {
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
    } else {
      await tester.tap(find.text('open'));
    }
    await tester.pump();
    await tester.pump();
    await wait(tester);
  }

  void expectWhollyOnScreen(WidgetTester tester, Finder finder, String reason) {
    final rect = tester.getRect(finder);
    expect(rect.top, greaterThanOrEqualTo(0), reason: reason);
    expect(rect.bottom, lessThanOrEqualTo(540), reason: reason);
  }

  group('on a TV, a page of photos opened through the navigation observer', () {
    for (final shape in _Shape.values) {
      testWidgets('${shape.name}: the first photo has the focus, wholly on screen, not the chip All', (tester) async {
        await open(tester, shape);

        expect(focusedAsset(tester), 'a0', reason: 'OK opens the first photo (focus on ${focusName()})');
        expectWhollyOnScreen(tester, tile('a0'), 'the first photo comes into view');
        expect(chipAll, findsOneWidget, reason: 'the chips of the levels show above the list');
      });

      testWidgets('${shape.name}: Up from the first photo reaches the chip All, Down comes back to that photo', (
        tester,
      ) async {
        await open(tester, shape);
        expect(focusedAsset(tester), 'a0', reason: 'the page opens on its first photo (focus on ${focusName()})');

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await wait(tester);
        expect(focusIn(tester, chipAll), isTrue, reason: 'Up from the first row reaches the chips');
        expectWhollyOnScreen(tester, chipAll, 'the chip comes into view');

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await wait(tester);
        expect(focusedAsset(tester), 'a0', reason: 'Down comes back to the photo it left (focus on ${focusName()})');
        expectWhollyOnScreen(tester, tile('a0'), 'the photo is in view');
      });
    }

    testWidgets(
      'album: photos read after the chips show: no item of the page meanwhile, as before, then the first photo',
      (tester) async {
        final read = Completer<void>();
        await open(tester, _Shape.album, read: read.future);
        expect(tile('a0'), findsNothing, reason: 'the photos are still read');
        expect(
          FocusManager.instance.primaryFocus,
          isA<FocusScopeNode>(),
          reason: 'the page waits for its first photo, as before the chips (focus on ${focusName()})',
        );
        expect(chipAll, findsOneWidget, reason: 'the chips show with the months, before the photos are read');

        read.complete();
        await wait(tester);

        expect(focusedAsset(tester), 'a0', reason: 'the first photo once it shows (focus on ${focusName()})');
        expectWhollyOnScreen(tester, tile('a0'), 'the first photo comes into view');
      },
    );

    for (final shape in _Shape.values) {
      testWidgets('${shape.name}: an empty timeline shows no chips and gets what it got before them', (tester) async {
        await open(tester, shape, buckets: const []);

        expect(anyChip, findsNothing);
        expect(back, findsOneWidget);
        // Before the chips too: the bar comes with the empty list, after the observer looked, and the observer hands
        // the focus over to an item of the body only (lot.md, round 3)
        expect(
          FocusManager.instance.primaryFocus,
          isA<FocusScopeNode>(),
          reason: 'the scope of the page, as before (focus on ${focusName()})',
        );
      });
    }
  });

  group('off a TV the navigation observer gives a new page nothing', () {
    for (final shape in _Shape.values) {
      testWidgets('${shape.name}: no chips, no item of the page focused', (tester) async {
        await open(tester, shape, tvMode: false);

        expect(tile('a0'), findsOneWidget, reason: 'the page shows its photos');
        expect(anyChip, findsNothing);
        final focused = FocusManager.instance.primaryFocus;
        expect(focused, isA<FocusScopeNode>(), reason: 'the scope of the route, no item in it (${focusName()})');
        expect(focusedAsset(tester), isNull);
      }, variant: TargetPlatformVariant.all());
    }
  });
}
