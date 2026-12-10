// The page of the files opened with the program in a built app (lib/desktop/files/opened_files.page.dart): the app
// starts as lib/main_desktop.dart starts it, with several files on its command line, which is how it also receives
// files dropped on the program (DesktopOpenRequests); without a server session it is started as "Use without a
// server" starts it. The files open on their page; Control A on the keyboard selects every photo of the batch, "N
// selected" shows, and the selection offers "Upload to Immich (N)". No server answers on the runner: the page is told
// that one takes its files (openedFilesHaveServerProvider), nothing is sent. Escape ends the selection.
// Run in the Linux job of the desktop workflow, and by hand on a Linux machine:
//   xvfb-run -a flutter test integration_test/desktop_opened_files_test.dart -d linux
// Never in a profile someone uses: a profile without a session is left in a session without a server.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/store.dart';
import 'package:immich_mobile/desktop/files/open_files.dart';
import 'package:immich_mobile/desktop/files/opened_files.page.dart';
import 'package:immich_mobile/desktop/files/opened_files_actions.dart';
import 'package:immich_mobile/desktop/platform/desktop_overrides.dart';
import 'package:immich_mobile/desktop/platform/linux_secret_storage.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/main.dart' as app;
import 'package:immich_mobile/pages/login/welcome.page.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail_tile.widget.dart';
import 'package:immich_mobile/utils/bootstrap.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

/// A PNG of [width] x [height] pixels of one colour, drawn here (no file of anyone else's)
Future<List<int>> _png(int width, int height, Color color) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()), ui.Paint()..color = color);
  final image = await recorder.endRecording().toImage(width, height);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('files given on the command line open on their page, Control A selects them all, Upload to Immich '
      'counts them', (tester) async {
    expect(CurrentPlatform.isDesktop, isTrue, reason: 'run with -d linux, -d windows or -d macos');
    final folder = Directory.systemTemp.createTempSync('immuch360-opened-');
    addTearDown(() => folder.deleteSync(recursive: true));
    const colors = [Colors.red, Colors.green, Colors.blue, Colors.orange, Colors.purple, Colors.teal];
    final paths = <String>[];
    for (final (index, color) in colors.indexed) {
      final path = p.join(folder.path, 'IMG_${index + 1}.png');
      File(path).writeAsBytesSync(await tester.runAsync(() => _png(64, 48, color)) ?? const []);
      paths.add(path);
    }
    // Not a photo: left out of the page
    paths.add((File(p.join(folder.path, 'notes.txt'))..writeAsStringSync('notes')).path);

    // As lib/main_desktop.dart: the command line, then the start the phones share
    DesktopOpenRequests.add(paths);
    if (Platform.isLinux) {
      LinuxSecretStorage.install();
    }
    await EasyLocalization.ensureInitialized();
    final (dataController, apiService) = await Bootstrap.initDomain();
    // The app catches every error for its logs; the test framework needs its own handler back, or a failed expectation
    // leaves the test hanging
    final onFlutterError = FlutterError.onError;
    final onPlatformError = ui.PlatformDispatcher.instance.onError;
    await app.initApp();
    FlutterError.onError = onFlutterError;
    ui.PlatformDispatcher.instance.onError = onPlatformError;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...Store.overrideWith(dataController: dataController, apiService: apiService),
          ...desktopOverrides(),
          openedFilesHaveServerProvider.overrideWithValue(true),
        ],
        child: const app.MainWidget(),
      ),
    );

    final page = find.byType(OpenedFilesPage);
    final welcome = find.byKey(const Key('welcome_without_server'));
    var started = false;
    for (var i = 0; i < 600 && page.evaluate().isEmpty; i++) {
      if (!started && find.byType(WelcomePage).evaluate().isNotEmpty && welcome.evaluate().isNotEmpty) {
        debugPrint('Welcome page: starting without a server');
        started = true;
        await tester.tap(welcome);
      }
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(page, findsOneWidget, reason: 'the files given open on their page');

    // The tiles in the window (the rows below it are built as they scroll in); Control A below counts every file
    final tiles = find.byType(ThumbnailTile);
    for (var i = 0; i < 300 && tiles.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tiles, findsWidgets, reason: 'the photos given show');
    debugPrint('Tiles built: ${tiles.evaluate().length}');
    final t = tester.element(page).t;

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    final selected = find.text(t.selected_count(count: colors.length));
    for (var i = 0; i < 100 && selected.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(selected, findsOneWidget, reason: 'Control A selects every photo given, the text file left out');
    final upload = find.text(t.upload_to_immich(count: colors.length));
    for (var i = 0; i < 50 && upload.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(upload, findsOneWidget, reason: 'the action of the selection with its count');
    debugPrint('Selected ${colors.length} files, offered: ${t.upload_to_immich(count: colors.length)}');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    for (var i = 0; i < 50 && selected.evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(selected, findsNothing, reason: 'Escape ends the selection');
    expect(upload, findsNothing);

    // What the session started (the sign out of a profile without a saved login, the scans) ends before the providers
    // are torn down
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  });
}
