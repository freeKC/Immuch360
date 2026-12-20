// A settings file opened or shared from another app (lot VQ1, plan of 17 December 2026, section 3.2): a .json that is
// an Immuch360 settings file, 4 MiB at most, opens the restore page with its text, as from the welcome page when no
// session is open; anything else is refused in one line and opens nothing.

import 'dart:async';
import 'dart:io';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_io.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_open.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_ui/immich_ui.dart' show scaffoldMessengerKey;
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;

class _MockAppRouter extends Mock implements AppRouter {}

void main() {
  late Directory folder;
  late _MockAppRouter router;
  late GlobalKey<NavigatorState> navigator;
  final t = StaticTranslations.instance;
  const settings = '{"format": "${SettingsFile.formatName}", "version": 1, "level": "settings"}';

  setUp(() {
    folder = Directory.systemTemp.createTempSync('settings_file_open_test');
    router = _MockAppRouter();
    navigator = GlobalKey<NavigatorState>();
    when(() => router.navigatorKey).thenReturn(navigator);
  });

  tearDown(() => folder.deleteSync(recursive: true));

  String file(String name, String text) {
    final path = p.join(folder.path, name);
    File(path).writeAsStringSync(text);
    return path;
  }

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      scaffoldMessengerKey: scaffoldMessengerKey,
      home: const Scaffold(body: Text('tabs')),
    ),
  );

  Widget page(String text, {required bool fromWelcome}) =>
      Scaffold(body: Text('restore ${fromWelcome ? 'from welcome' : 'in session'}: $text'));

  Future<bool> open(WidgetTester tester, String path, {required bool hasSession}) async {
    // In the zone of the test (the file is read at once): the snackbar's timers are the test's
    final opened = await openSettingsFileFromOutside(
      router,
      path,
      hasSession: hasSession,
      whenShown: (_) async {},
      page: page,
    );
    await tester.pumpAndSettle();
    return opened;
  }

  test('a settings file is a .json, whatever the case of its extension', () {
    expect(isSettingsFilePath('/home/me/immuch360-settings-2026-12-17.json'), isTrue);
    expect(isSettingsFilePath(r'C:\Users\me\Downloads\SETTINGS.JSON'), isTrue);
    expect(isSettingsFilePath('/home/me/photo.jpg'), isFalse);
    expect(isSettingsFilePath('/home/me/json'), isFalse);
    expect(settingsFileMimeType, 'application/json');
  });

  testWidgets('a settings file opens the restore page with its text, in a session', (tester) async {
    await pump(tester);
    expect(await open(tester, file('immuch360-settings.json', settings), hasSession: true), isTrue);
    expect(find.text('restore in session: $settings'), findsOneWidget);
  });

  testWidgets('without a session: restored as from the welcome page', (tester) async {
    await pump(tester);
    expect(await open(tester, file('immuch360-settings.json', settings), hasSession: false), isTrue);
    expect(find.text('restore from welcome: $settings'), findsOneWidget);
  });

  testWidgets('another .json, a file over 4 MiB, or no .json at all: refused in one line, nothing opens', (
    tester,
  ) async {
    await pump(tester);
    final big = file('big.json', settings + ' ' * settingsFileMaxBytes);
    for (final path in [file('notes.json', '{"a": 1}'), big, file('settings.txt', settings)]) {
      expect(await open(tester, path, hasSession: true), isFalse, reason: p.basename(path));
      expect(find.textContaining('restore'), findsNothing);
      expect(find.text(t.settings_file_not_a_settings_file), findsWidgets);
    }
    // The snackbars of this test gone before its app is
    scaffoldMessengerKey.currentState?.clearSnackBars();
    await tester.pumpAndSettle();
  });

  test('the wait for the first page of the app ends at its timeout when none comes', () async {
    when(() => router.stackData).thenReturn([]);
    final watch = Stopwatch()..start();
    await untilAppFirstPage(router, timeout: const Duration(milliseconds: 50));
    expect(watch.elapsedMilliseconds, lessThan(5000));
  });

  testWidgets('at a cold start the restore page stays: pushed once the splash has given way to the first page', (
    tester,
  ) async {
    // As the splash page does: its route replaced by the tabs after its first frame. The router says "tabs" before
    // its navigator has built them: a page pushed in between sits on the splash's page and goes with it (lot
    // VQ3-ANDROID-RX, "Open with" and "Share to" of a settings file at a cold start, run on an emulator)
    late RootStackRouter real;
    real = RootStackRouter.build(
      routes: [
        AutoRoute(
          path: '/',
          initial: true,
          page: PageInfo(
            SplashScreenRoute.name,
            builder: (_) {
              WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(real.replacePath('/tabs')));
              return const Scaffold(body: Text('splash'));
            },
          ),
        ),
        AutoRoute(
          path: '/tabs',
          page: PageInfo(TabShellRoute.name, builder: (_) => const Scaffold(body: Text('tabs'))),
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: real.config()));
    // Pushed as soon as the wait ends, as openSettingsFileFromOutside does
    var pushed = false;
    unawaited(
      untilAppFirstPage(real).then((_) {
        pushed = true;
        unawaited(real.navigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('restore'))));
      }),
    );
    for (var i = 0; i < 20 && !pushed; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(pushed, isTrue);
    await tester.pumpAndSettle();
    expect(find.text('restore'), findsOneWidget);
    expect(real.current.name, TabShellRoute.name);
  });

  testWidgets('at a warm start over a page pushed above the tabs, the wait ends at once', (tester) async {
    // The app already open in Settings, an album or the viewer: the tabs are under that page, and the restore page
    // goes over it without waiting
    final real = RootStackRouter.build(
      routes: [
        AutoRoute(
          path: '/',
          initial: true,
          page: PageInfo(TabShellRoute.name, builder: (_) => const Scaffold(body: Text('tabs'))),
        ),
        AutoRoute(
          path: '/settings',
          page: PageInfo(SettingsRoute.name, builder: (_) => const Scaffold(body: Text('settings'))),
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: real.config()));
    await tester.pumpAndSettle();
    unawaited(real.pushPath('/settings'));
    await tester.pumpAndSettle();
    expect(find.text('settings'), findsOneWidget);
    var done = false;
    unawaited(untilAppFirstPage(real).then((_) => done = true));
    var waited = 0;
    while (!done && waited < 10000) {
      await tester.pump(const Duration(milliseconds: 50));
      waited += 50;
    }
    expect(done, isTrue);
    expect(waited, lessThan(500), reason: 'the tabs are already there: no wait');
  });
}
