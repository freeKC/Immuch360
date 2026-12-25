// Settings by light on Android, on an emulator only (lot VQ6-SETTINGS-LIGHT; never on a device of the owner), in a
// debug build of the phone flavour with the light transfer on: the whole app from its welcome page, Restore settings
// from a file, Receive by light (the settings mode, its code given to the debug build by
// IMMUCH360_SETTINGS_LIGHT_CODE_FOR_TEST), and in place of the camera the test frame source of the debug build: the
// states of a settings file sealed with that code, made on the host by VORQALUX's send_states at the pin, replayed
// through LightFrameSink, the camera's own path to RxNative.nativeSubmitFrame (as light_receive_viewer_test.dart).
// Receive is tapped as a user taps it; the restore page must open with the preview of the file, its level read from
// the content, without any passphrase asked; then Restore gives the report.
//
// A case named settings-<level> holds a file sealed at that level (settings or accounts):
//
//   python3 -m http.server 8971 --bind 127.0.0.1 --directory <folder of the cases>
//   flutter test integration_test/light_receive_settings_android_test.dart -d <emulator> --flavor phone \
//     --dart-define=IMMUCH360_LIGHT_LINK=true --dart-define=IMMUCH360_LIGHT_LINK_CASES=settings-settings \
//     --dart-define=IMMUCH360_LIGHT_LINK_STATES=http://10.0.2.2:8971 \
//     --dart-define=IMMUCH360_SETTINGS_LIGHT_CODE_FOR_TEST=K7M2Q9XRTH
//
// The states may also be the frames of a recording of the Linux build's light window (the capture proof of lot VQ1,
// done for a settings file served from memory): the case then holds the sealed file the sending held and the frames
// in the order recorded, and IMMUCH360_LIGHT_LINK_OFFERED names the file as the sending offered it.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/presentation/pages/light_receive/light_receive.page.dart';
import 'package:immich_mobile/presentation/pages/settings_file/settings_file_import.page.dart';
import 'package:immich_mobile/providers/light_receive/light_receive.provider.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'light_receive_android_test.dart' show ReplayCamera, fetchReceiveCase;
import 'test_utils/lab_server.dart';

const _cases = String.fromEnvironment('IMMUCH360_LIGHT_LINK_CASES');
const _states = String.fromEnvironment('IMMUCH360_LIGHT_LINK_STATES');
const _code = String.fromEnvironment('IMMUCH360_SETTINGS_LIGHT_CODE_FOR_TEST');
const _offered = String.fromEnvironment('IMMUCH360_LIGHT_LINK_OFFERED');

void _say(String line) {
  // ignore: avoid_print
  print('SETTINGS_LIGHT $line');
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final skip = !Platform.isAndroid || _cases.isEmpty || _states.isEmpty || _code.isEmpty
      ? 'Android with IMMUCH360_LIGHT_LINK_CASES, IMMUCH360_LIGHT_LINK_STATES and the code only'
      : null;

  testWidgets(
    'welcome page, Restore settings, Receive by light: the sealed file opens the restore page with its preview',
    (tester) async {
      final name = _cases.split(',').firstWhere((name) => name.isNotEmpty);
      final accounts = name.endsWith('accounts');
      final work = Directory(p.join((await getApplicationSupportDirectory()).path, 'settings_light_receive'))
        ..createSync(recursive: true);
      final client = HttpClient();
      final run = await fetchReceiveCase(client, name, work);
      client.close();
      final offered = _offered.isEmpty ? run.offered : _offered;
      _say('case $name offered as $offered');

      await startLabApp(tester, overrides: [lightCameraApiProvider.overrideWithValue(ReplayCamera(run.states))]);
      final restore = find.byKey(const Key('welcome_restore_settings'));
      await pumpUntil(tester, () => restore.evaluate().isNotEmpty, reason: 'the welcome page');
      await tester.ensureVisible(restore);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(restore);
      final byLight = find.byKey(const Key('settings_file_receive_light'));
      await pumpUntil(tester, () => byLight.evaluate().isNotEmpty, reason: 'Receive by light on the restore page');
      await tester.tap(byLight);
      await pumpUntil(tester, () => find.byType(LightReceivePage).evaluate().isNotEmpty, reason: 'the receive page');
      final code = find.byKey(const Key('settings_light_receive_code'));
      await pumpUntil(tester, () => code.evaluate().isNotEmpty, reason: 'the code shown');
      _say('code shown: ${tester.widget<Text>(code).data}');

      final receive = find.byKey(const Key('light_receive_receive'));
      await pumpUntil(
        tester,
        () => receive.evaluate().isNotEmpty,
        reason: 'the offer',
        timeout: const Duration(minutes: 3),
      );
      expect(code, findsNothing, reason: 'the code is hidden once a signal is read');
      expect(find.textContaining(offered), findsWidgets);
      await tester.ensureVisible(receive);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(receive);
      _say('Receive tapped');

      final level = find.byKey(const Key('settings_file_preview_level'));
      await pumpUntil(
        tester,
        () => level.evaluate().isNotEmpty,
        reason: 'the preview of the restore page',
        timeout: const Duration(minutes: 3),
      );
      expect(find.byType(SettingsFileImportPage), findsOneWidget);
      expect(find.byKey(const Key('settings_file_open_passphrase')), findsNothing);
      final shown = tester.widget<Text>(level).data;
      _say('restore page: level "$shown", NAS photos ${find.text('NAS photos').evaluate().isNotEmpty}');
      expect(shown, accounts ? 'Settings, accounts and passwords' : 'Settings only');
      expect(find.text('NAS photos'), findsOneWidget);
      expect(find.textContaining('http://10.0.2.2:2283'), findsWidgets);
      if (!accounts) {
        await tester.tap(find.byKey(const Key('settings_file_restore')));
        await pumpUntil(
          tester,
          () => find.byKey(const Key('settings_file_finish')).evaluate().isNotEmpty,
          reason: 'the report',
        );
        _say('restored: the report shows');
      }
      _say('done');
    },
    skip: skip != null,
    timeout: const Timeout(Duration(minutes: 12)),
  );
}
