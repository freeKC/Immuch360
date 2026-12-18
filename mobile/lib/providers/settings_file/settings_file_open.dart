// A settings file opened or shared from another app (lot VQ1, plan of 17 December 2026, section 3.2): Android's "Open
// with" and "Share to" for application/json, a .json opened with the app on a computer or dropped on its window. A file
// that is an Immuch360 settings file (4 MiB at most) opens the restore page with its text, which shows a preview and
// asks Merge or Replace before anything changes; anything else is refused in one line. The page waits for the app's
// first page (the tabs, or the welcome and sign in pages when no session is open, where it restores as from the
// welcome page's own Restore settings).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/pages/settings_file/settings_file_import.page.dart';
import 'package:immich_mobile/providers/asset_viewer/share_intent_upload.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_ui/immich_ui.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('SettingsFileOpen');

/// The MIME type of a settings file
const settingsFileMimeType = 'application/json';

/// Whether [path] names a file a settings file may be in
bool isSettingsFilePath(String path) => p.extension(path).toLowerCase() == '.json';

/// Completes once the first page of the app is on the stack of [router] (the tabs, or the welcome or sign in page of
/// a device without a session), at the latest after [timeout]
Future<void> untilAppFirstPage(AppRouter router, {Duration timeout = const Duration(seconds: 15)}) async {
  bool shown() => router.stackData.any(
    (route) => route.name == TabShellRoute.name || route.name == WelcomeRoute.name || route.name == LoginRoute.name,
  );
  if (shown()) {
    return;
  }
  final ready = Completer<void>();
  void check() {
    if (!ready.isCompleted && shown()) {
      ready.complete();
    }
  }

  router.addListener(check);
  try {
    await ready.future.timeout(timeout, onTimeout: () {});
  } finally {
    router.removeListener(check);
  }
}

/// What opens a settings file given by another app: [openSettingsFileFromOutside]; the tests give theirs
typedef SettingsFileOpener = Future<bool> Function(AppRouter router, String path, {required bool hasSession});

final settingsFileOpenerProvider = Provider<SettingsFileOpener>((ref) => openSettingsFileFromOutside);

/// Opens the restore page for the settings file at [path], given by another app; [hasSession] false restores as from
/// the welcome page. False when the file is no settings file (said in one line) or no page could be shown. [page]
/// makes the page of a text (the restore page; the tests give theirs).
Future<bool> openSettingsFileFromOutside(
  AppRouter router,
  String path, {
  required bool hasSession,
  Future<void> Function(AppRouter router)? whenShown,
  String? Function(String path)? read,
  Widget Function(String text, {required bool fromWelcome})? page,
}) async {
  final text = (read ?? readSettingsFileAttachment)(path);
  if (text == null) {
    _log.info('A file given to the app is no settings file: ${p.extension(path)}');
    snackbar.error(StaticTranslations.instance.settings_file_not_a_settings_file);
    return false;
  }
  await (whenShown ?? untilAppFirstPage)(router);
  final navigator = router.navigatorKey.currentState;
  if (navigator == null || !navigator.mounted) {
    _log.warning('No page to show the restore page over');
    return false;
  }
  _log.info('A settings file given to the app opens the restore page');
  final restorePage = page ?? _restorePage;
  unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => restorePage(text, fromWelcome: !hasSession))));
  return true;
}

Widget _restorePage(String text, {required bool fromWelcome}) =>
    SettingsFileImportPage(initialText: text, fromWelcome: fromWelcome);
