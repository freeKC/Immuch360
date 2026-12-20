// Receive by light in the whole app on an Android emulator (lot VQ3-ANDROID-RX; never on a device of the owner), in a
// debug build of the phone flavour with the light transfer on: the app started without a server, Library, the card
// "Receive by light", the page, the offer, Receive; the JPEG lands in the album "Immuch360" and opens in the viewer,
// where Upload is. The camera is the test frame source of the debug build (light_receive_android_test.dart): the states
// of the case replayed through the camera's own path. The host grants the gallery and the camera permissions
// (pm grant) and serves the case as for that test:
//
//   flutter test integration_test/light_receive_viewer_test.dart -d <emulator> --flavor phone \
//     --dart-define=IMMUCH360_LIGHT_LINK=true --dart-define=IMMUCH360_LIGHT_LINK_CASES=jpeg1m \
//     --dart-define=IMMUCH360_LIGHT_LINK_STATES=http://10.0.2.2:8971

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/pages/common/tab_shell.page.dart';
import 'package:immich_mobile/presentation/pages/light_receive/light_receive.page.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/asset_viewer.page.dart';
import 'package:immich_mobile/providers/light_receive/light_receive.provider.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'light_receive_android_test.dart' show ReplayCamera, fetchReceiveCase;
import 'test_utils/lab_server.dart';

const _cases = String.fromEnvironment('IMMUCH360_LIGHT_LINK_CASES');
const _states = String.fromEnvironment('IMMUCH360_LIGHT_LINK_STATES');

void _say(String line) {
  // ignore: avoid_print
  print('LIGHT_RECEIVE $line');
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final skip = !Platform.isAndroid || _cases.isEmpty || _states.isEmpty
      ? 'Android with IMMUCH360_LIGHT_LINK_CASES and IMMUCH360_LIGHT_LINK_STATES only'
      : null;

  testWidgets(
    'Library, Receive by light, Receive: the JPEG in the album Immuch360, opened in the viewer',
    (tester) async {
      final name = _cases.split(',').firstWhere((name) => name.isNotEmpty);
      final work = Directory(p.join((await getApplicationSupportDirectory()).path, 'light_receive_viewer'))
        ..createSync(recursive: true);
      final client = HttpClient();
      final run = await fetchReceiveCase(client, name, work);
      client.close();
      _say('VIEWER case $name offered as ${run.offered}');

      await startLabApp(tester, overrides: [lightCameraApiProvider.overrideWithValue(ReplayCamera(run.states))]);
      await pumpUntil(
        tester,
        () =>
            find.byKey(const Key('welcome_without_server')).evaluate().isNotEmpty ||
            find.byType(TabShellPage).evaluate().isNotEmpty,
        reason: 'the welcome page or the tabs',
      );
      if (find.byType(TabShellPage).evaluate().isEmpty) {
        await tester.tap(find.byKey(const Key('welcome_without_server')));
        await pumpUntil(tester, () => find.byType(TabShellPage).evaluate().isNotEmpty, reason: 'the tabs');
      }
      // The Library tab, then its card
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      bar.onDestinationSelected!(3);
      final card = find.byKey(const Key('light_receive_card'));
      await pumpUntil(tester, () => find.byType(Scrollable).evaluate().isNotEmpty, reason: 'the Library');
      await pumpUntil(tester, () async {
        if (card.evaluate().isNotEmpty) {
          return true;
        }
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
        return false;
      }, reason: 'the card Receive by light');
      await tester.ensureVisible(card);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(card);
      await pumpUntil(tester, () => find.byType(LightReceivePage).evaluate().isNotEmpty, reason: 'the receive page');
      _say('VIEWER the receive page');

      final receive = find.byKey(const Key('light_receive_receive'));
      await pumpUntil(
        tester,
        () => receive.evaluate().isNotEmpty,
        reason: 'the offer',
        timeout: const Duration(minutes: 3),
      );
      expect(find.textContaining(run.offered), findsWidgets);
      await tester.ensureVisible(receive);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(receive);
      _say('VIEWER Receive tapped');
      await pumpUntil(
        tester,
        () => find.byType(AssetViewer).evaluate().isNotEmpty,
        reason: 'the viewer of the received photo',
        timeout: const Duration(minutes: 5),
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      _say('VIEWER the received photo is open in the viewer');
    },
    skip: skip != null,
    timeout: const Timeout(Duration(minutes: 12)),
  );
}
