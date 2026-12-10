// The selection on the page of the files opened with the program (lib/desktop/files/opened_files.page.dart), on a
// computer: the selection of the folders of the library (Control click, Shift click, a click while selecting, a long
// press, Control A, Escape, "N selected" in the bar), and for the selection "Upload to Immich (N)" with a server, N
// the files the server is not known to hold, the other lens of a split 360° recording sent with its pair, behind the
// progress dialog of the viewer and its end message; Share and Copy, which only read the files; nothing that deletes,
// moves or renames them, and none of the AI entries, which write new files. A new batch on the page comes with no
// selection.

import 'dart:async';
import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/desktop/ai/creator/conversion_job.dart';
import 'package:immich_mobile/desktop/ai/enhance/enhance_dialog.dart';
import 'package:immich_mobile/desktop/ai/hardware_gate.dart';
import 'package:immich_mobile/desktop/ai/ui/conversion_dialog.dart';
import 'package:immich_mobile/desktop/ai/ui/splat_dialog.dart';
import 'package:immich_mobile/desktop/files/opened_files.dart';
import 'package:immich_mobile/desktop/files/opened_files.page.dart';
import 'package:immich_mobile/desktop/library/folder_library.dart';
import 'package:immich_mobile/desktop/library/folder_roots.dart';
import 'package:immich_mobile/desktop/selection/desktop_selection.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/local_panorama.service.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/actions/action.widget.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail_tile.widget.dart';
import 'package:immich_mobile/presentation/widgets/timeline/timeline.widget.dart';
import 'package:immich_mobile/providers/infrastructure/local_session.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/infrastructure/toast.provider.dart';
import 'package:immich_mobile/providers/timeline/multiselect.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:mocktail/mocktail.dart';

import '../../unit/presentation/presentation_context.dart';
import '../selection/selection_test_app.dart';

class _MockTimelineFactory extends Mock implements TimelineFactory {}

/// A photo or a video opened with the program from /photos; [remoteId] when the server is known to hold it
OpenedFile _file(String name, {String? remoteId}) {
  final video = name.toLowerCase().endsWith('.insv') || name.toLowerCase().endsWith('.mp4');
  return OpenedFile(
    file: LibraryFile(
      assetId: 'f-$name',
      path: '/photos/$name',
      name: name,
      kind: video ? LibraryMediaKind.video : LibraryMediaKind.image,
      size: 1,
      modifiedMs: 0,
      createdSeconds: 0,
      mimeType: video ? 'video/mp4' : 'image/jpeg',
      cloudOnly: false,
      available: true,
    ),
    asset: LocalAsset(
      id: 'f-$name',
      name: name,
      remoteId: remoteId,
      type: video ? AssetType.video : AssetType.image,
      createdAt: DateTime.utc(2026, 12, 9),
      updatedAt: DateTime.utc(2026, 12, 9),
      playbackStyle: video ? AssetPlaybackStyle.video : AssetPlaybackStyle.image,
      isEdited: false,
    ),
    record: LocalPanoramaRecord(isPanorama: false, checkedAt: DateTime.utc(2026)),
  );
}

/// [count] photos named p0.jpg, p1.jpg...
List<OpenedFile> _photos(int count) => [for (var i = 0; i < count; i++) _file('p$i.jpg')];

void main() {
  late PresentationContext context;
  late _MockTimelineFactory timelines;
  final t = StaticTranslations.instance;

  setUpAll(() {
    registerFallbackValue(<BaseAsset>[]);
    registerFallbackValue(TimelineOrigin.deepLink);
  });

  setUp(() async {
    context = await PresentationContext.create();
    when(() => context.service.asset.service.watchAsset(any())).thenAnswer((_) => const Stream.empty());
    timelines = _MockTimelineFactory();
    when(() => timelines.fromAssetsWithBuckets(any(), any())).thenAnswer((call) {
      final assets = call.positionalArguments[0] as List<BaseAsset>;
      return TimelineService((
        assetSource: (i, n) async => assets.sublist(math.min(i, assets.length), math.min(i + n, assets.length)),
        bucketSource: () => Stream.value([TimeBucket(date: DateTime(2026, 12, 9), assetCount: assets.length)]),
        origin: call.positionalArguments[1] as TimelineOrigin,
      ));
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await context.dispose();
  });

  /// A second of frames: the header of the page animates its pictures without end, which pumpAndSettle would wait for
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    tester.takeException();
  }

  /// The page of [files] (or the page [page] builds) under the window shell, with a server signed in when [server]
  Future<RootStackRouter> pumpPage(
    WidgetTester tester, {
    List<OpenedFile> files = const [],
    Widget Function()? page,
    bool server = true,
  }) async {
    tester.view
      ..physicalSize = const Size(1600, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final batch = OpenedBatch(files, fromFolder: true);
    final router = RootStackRouter.build(
      routes: [
        AutoRoute(
          path: '/',
          initial: true,
          page: PageInfo(
            'Opened',
            builder: (_) => page?.call() ?? OpenedFilesPage(title: 'Trip', files: Future.value(batch)),
          ),
        ),
        AutoRoute(
          path: '/viewer',
          page: PageInfo(AssetViewerRoute.name, builder: (_) => const Scaffold(body: Text('viewer'))),
        ),
      ],
    );
    await pumpSelectionApp(
      tester,
      router: router,
      overrides: [
        ...context.overrides,
        timelineFactoryProvider.overrideWithValue(timelines),
        appConfigProvider.overrideWithValue(const AppConfig()),
        hasServerProvider.overrideWithValue(server),
        foregroundUploadServiceProvider.overrideWithValue(context.service.upload),
        toastServiceProvider.overrideWithValue(context.service.toast),
        // The AI features on, so that their absence here is the page's choice
        aiFeaturesEnabledProvider.overrideWith((ref) => true),
        offeredConversionKindsProvider.overrideWith((ref) => const [ConversionKind.sbsFromPhoto]),
        aiSplatScenesOnProvider.overrideWith((ref) => true),
        aiGateResultForProvider.overrideWith((ref, _) => Completer<AiGateResult>().future),
      ],
    );
    // The translations, the batch, the segments, then the assets of the rows
    for (var i = 0; i < 50 && find.byType(Timeline).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    // The thumbnails of the computer do not load in a test
    tester.takeException();
    return router;
  }

  Finder tileNamed(String name) =>
      find.byWidgetPredicate((widget) => widget is ThumbnailTile && widget.asset?.name == name);

  Finder tile(int index) => tileNamed('p$index.jpg');

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(Timeline, skipOffstage: false)));

  Set<String> selected(WidgetTester tester) => {
    for (final asset in container(tester).read(multiSelectProvider).selectedAssets) asset.name.split('.').first,
  };

  Future<void> clickWith(WidgetTester tester, List<LogicalKeyboardKey> keys, Finder finder) =>
      withKeys(tester, keys, () async {
        await click(tester, finder);
        await settle(tester);
      });

  /// The labels of the menu of a right click, in their order
  List<String> menuLabels(WidgetTester tester) => [
    for (final entry in tester.widgetList<DesktopSelectionMenuEntry>(find.byType(DesktopSelectionMenuEntry)))
      entry.label,
  ];

  /// The labels of the actions of the bottom sheet, in their order
  List<String> sheetLabels(WidgetTester tester) => [
    for (final button in tester.widgetList<ActionColumnButton>(find.byType(ActionColumnButton)))
      for (final text in tester.widgetList<Text>(
        find.descendant(of: find.byWidget(button), matching: find.byType(Text)),
      ))
        ?text.data,
  ];

  testWidgets('Control click selects without opening, Shift click adds a range, a click while selecting adds or '
      'takes out, with the check on each selected tile and "N selected" in the bar', (tester) async {
    final router = await pumpPage(tester, files: _photos(10));

    await clickWith(tester, [LogicalKeyboardKey.controlLeft], tile(1));
    expect(selected(tester), {'p1'}, reason: 'Control click selects');
    expect(router.current.name, 'Opened', reason: 'nothing opened');
    await clickWith(tester, [LogicalKeyboardKey.shiftLeft], tile(4));
    expect(selected(tester), {'p1', 'p2', 'p3', 'p4'}, reason: 'Shift click adds the range');
    await click(tester, tile(2));
    await settle(tester);
    expect(selected(tester), {'p1', 'p3', 'p4'}, reason: 'a click while selecting takes out');
    await click(tester, tile(7));
    await settle(tester);
    expect(selected(tester), {'p1', 'p3', 'p4', 'p7'}, reason: 'and adds');
    expect(router.current.name, 'Opened');
    expect(find.text(t.selected_count(count: 4)), findsOneWidget, reason: '"4 selected" in the bar');
    final checks = find
        .byIcon(Icons.check_circle_rounded)
        .evaluate()
        .where((element) => element.findAncestorWidgetOfExactType<Opacity>()?.opacity == 1);
    expect(checks, hasLength(4), reason: 'the check shows on each selected tile');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a long press selects, and with nothing selected a click still opens the file', (tester) async {
    final router = await pumpPage(tester, files: _photos(10));

    await tester.longPress(tile(3));
    await settle(tester);
    expect(selected(tester), {'p3'});
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(selected(tester), isEmpty);

    await click(tester, tile(0));
    await settle(tester);
    expect(router.current.name, AssetViewerRoute.name, reason: 'nothing selected: the file opens, as before');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Control A selects every file of the batch, Escape ends the selection', (tester) async {
    await pumpPage(tester, files: _photos(24));

    expect(await withShortcut(tester, LogicalKeyboardKey.keyA), isTrue, reason: 'the window took Control A');
    await settle(tester);
    expect(selected(tester), {for (var i = 0; i < 24; i++) 'p$i'});
    expect(find.text(t.selected_count(count: 24)), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(selected(tester), isEmpty);
    expect(find.text(t.selected_count(count: 24)), findsNothing, reason: 'the bar of the selection went');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('with a server, "Upload to Immich (N)" first in the sheet and in the menu of a right click, N the files '
      'the server is not known to hold; then Share and Copy; nothing that deletes, moves or renames, no AI entry', (
    tester,
  ) async {
    await pumpPage(
      tester,
      files: [
        ..._photos(3),
        _file('sent.jpg', remoteId: 'r-sent'),
      ],
    );

    await withShortcut(tester, LogicalKeyboardKey.keyA);
    await settle(tester);
    expect(selected(tester), {'p0', 'p1', 'p2', 'sent'});
    expect(sheetLabels(tester), [t.upload_to_immich(count: 3), t.share], reason: 'the sheet of the selection');

    await rightClick(tester, tile(1));
    await settle(tester);
    expect(selected(tester), {'p0', 'p1', 'p2', 'sent'}, reason: 'a right click on the selection keeps it');
    expect(menuLabels(tester), [t.upload_to_immich(count: 3), t.share, t.desktop_copy, t.select_all, t.unselect_all]);
    expect(find.byKey(const Key('desktop_selection_upload')), findsOneWidget);
    expect(find.byType(DesktopMakeImmersiveButton), findsNothing, reason: 'the AI entries write new files');
    expect(find.byType(DesktopEnhanceButton), findsNothing);
    expect(find.byType(DesktopMakeSplatButton), findsNothing);
    expect(find.text(t.delete), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('without a server, no Upload to Immich: Share and Copy only', (tester) async {
    await pumpPage(tester, files: _photos(3), server: false);

    await withShortcut(tester, LogicalKeyboardKey.keyA);
    await settle(tester);
    expect(sheetLabels(tester), [t.share]);
    await rightClick(tester, tile(0));
    await settle(tester);
    expect(menuLabels(tester), [t.share, t.desktop_copy, t.select_all, t.unselect_all]);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Upload to Immich sends each selected file once, the other lens of a split recording with it, behind '
      'the progress of the viewer; a file that failed is told', (tester) async {
    const lens0 = 'VID_20261209_101010_00_001.insv';
    const lens1 = 'VID_20261209_101010_10_001.insv';
    final release = Completer<void>();
    when(
      () => context.service.upload.uploadManual(
        any(),
        cancelToken: any(named: 'cancelToken'),
        callbacks: any(named: 'callbacks'),
      ),
    ).thenAnswer((call) async {
      await release.future;
      final assets = call.positionalArguments[0] as List<LocalAsset>;
      final callbacks = call.namedArguments[#callbacks] as UploadCallbacks;
      for (final asset in assets) {
        if (asset.name == 'p2.jpg') {
          callbacks.onError?.call(asset.id, 'the server refused it');
        } else {
          callbacks.onSuccess?.call(asset.id, 'r-${asset.id}');
        }
      }
    });
    await pumpPage(tester, files: [..._photos(3), _file(lens0), _file(lens1)]);

    await clickWith(tester, [LogicalKeyboardKey.controlLeft], tile(0));
    await clickWith(tester, [LogicalKeyboardKey.controlLeft], tile(2));
    await clickWith(tester, [LogicalKeyboardKey.controlLeft], tileNamed(lens0));
    expect(selected(tester), {'p0', 'p2', lens0.split('.').first});
    final upload = find.text(t.upload_to_immich(count: 4));
    expect(upload, findsOneWidget, reason: 'the pair counts whole: ${sheetLabels(tester)}');

    await tester.tap(upload);
    await tester.pump();
    await tester.pump();
    expect(find.text(t.uploading), findsOneWidget, reason: 'the progress dialog of the viewer');
    final sent =
        verify(
              () => context.service.upload.uploadManual(
                captureAny(),
                cancelToken: any(named: 'cancelToken'),
                callbacks: any(named: 'callbacks'),
              ),
            ).captured.single
            as List<LocalAsset>;
    expect([for (final asset in sent) asset.name], ['p0.jpg', 'p2.jpg', lens0, lens1], reason: 'each once');

    release.complete();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(find.text(t.uploading), findsNothing, reason: 'the dialog closed at the end');
    verify(() => context.service.toast.error(t.scaffold_body_error_occurred)).called(1);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a new batch while the page is open shows its files with no selection', (tester) async {
    final files = ValueNotifier<Future<OpenedBatch>>(Future.value(OpenedBatch(_photos(5), fromFolder: true)));
    addTearDown(files.dispose);
    await pumpPage(
      tester,
      page: () => ValueListenableBuilder(
        valueListenable: files,
        builder: (_, value, _) => OpenedFilesPage(title: 'Trip', files: value),
      ),
    );
    await withShortcut(tester, LogicalKeyboardKey.keyA);
    await settle(tester);
    expect(selected(tester), hasLength(5));

    files.value = Future.value(OpenedBatch([_file('new.jpg')], fromFolder: true));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    tester.takeException();
    expect(tileNamed('new.jpg'), findsOneWidget);
    expect(selected(tester), isEmpty, reason: 'no selection carried over');
    expect(find.text(t.upload_to_immich(count: 5)), findsNothing);
    expect(find.text(t.upload_to_immich(count: 1)), findsNothing);
    await withShortcut(tester, LogicalKeyboardKey.keyA);
    await settle(tester);
    expect(selected(tester), {'new'}, reason: 'Control A reaches the new files');
    debugDefaultTargetPlatformOverride = null;
  });
}
