// Receive by light in the whole app on an Android emulator (lot VQ3-ANDROID-RX, follow-up of 18 December 2026; never on
// a device of the owner), in a debug build of the phone flavour with the light transfer on: the page "Receive by light"
// films with the emulator's back camera; Home sends the app to the background, where the page stops the camera; back
// in the foreground, the page films again by itself, without a tap. Then the system takes the camera while the page
// films: the page says it with Retry, and Retry films again. Wiring only: the emulated scene carries no signal.
//
// The host grants the camera (pm grant), presses Home when the test says LIGHT_RECEIVE HOME, then brings the app back
// with its launcher intent; on LIGHT_RECEIVE IDLE it runs "cmd media.camera set-uid-state <package> idle", on
// LIGHT_RECEIVE LOST "reset-uid-state"; it takes screenshots and keeps the log of the camera:
//
//   flutter test integration_test/light_receive_lifecycle_test.dart -d <emulator> --flavor phone \
//     --dart-define=IMMUCH360_LIGHT_LINK=true --dart-define=LIGHT_RECEIVE_CAMERA=true

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/pages/common/tab_shell.page.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immich_mobile/presentation/pages/light_receive/light_receive.page.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';
import 'package:integration_test/integration_test.dart';

import 'test_utils/lab_server.dart';

const _camera = bool.fromEnvironment('LIGHT_RECEIVE_CAMERA');

void _say(String line) {
  // ignore: avoid_print
  print('LIGHT_RECEIVE $line');
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'Home stops the camera of the page, back in the foreground it films again by itself; a camera taken, Retry',
    (tester) async {
      final camera = LightCameraApi();
      // The emulator's camera gives less than 1920 x 1080: wiring only, the floor lowered (debug builds only)
      await LightLinkAndroid.allowSmallCamera();
      await startLabApp(tester);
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

      final looking = find.text(StaticTranslations.instance.light_receive_looking);
      await pumpUntil(tester, () => looking.evaluate().isNotEmpty, reason: 'the camera films');
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final first = (await camera.counts()).frames;
      expect(first, greaterThan(0), reason: 'the camera gives frames');
      _say('FILMING frames $first');

      _say('HOME');
      await waitUntil(
        () => binding.lifecycleState == AppLifecycleState.paused,
        reason: 'the app in the background',
        timeout: const Duration(seconds: 90),
      );
      // The page stopped the camera: no frame while the app is in the background
      await Future<void>.delayed(const Duration(seconds: 2));
      final stopped = (await camera.counts()).frames;
      await Future<void>.delayed(const Duration(seconds: 3));
      expect((await camera.counts()).frames, stopped, reason: 'no frame in the background');
      _say('BACKGROUND no frame for 3 s (frames $stopped), lost ${await camera.lost()}');

      await waitUntil(
        () => binding.lifecycleState == AppLifecycleState.resumed,
        reason: 'the app back in the foreground',
        timeout: const Duration(seconds: 90),
      );
      await pumpUntil(tester, () => looking.evaluate().isNotEmpty, reason: 'the camera films again');
      // A new start counts from 0
      await pumpUntil(tester, () async => (await camera.counts()).frames > 30, reason: 'frames again');
      expect(find.byKey(const Key('light_receive_retry')), findsNothing, reason: 'no tap needed');
      _say('BACK filming again, frames ${(await camera.counts()).frames}');
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // The system takes the camera from the app in the foreground (the host sets the app's uid idle, as Android does
      // to an app in the background): Camera2's onError reaches the page through lost(), which says it with Retry
      _say('IDLE');
      final retry = find.byKey(const Key('light_receive_retry'));
      await pumpUntil(tester, () => retry.evaluate().isNotEmpty, reason: 'the lost camera said with Retry');
      expect(find.text(StaticTranslations.instance.light_receive_camera_failed), findsOneWidget);
      _say('LOST said with Retry');
      // The host gives the camera back (reset-uid-state) within a few seconds
      await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 8)));
      await tester.tap(retry);
      await pumpUntil(tester, () => looking.evaluate().isNotEmpty, reason: 'the camera films after Retry');
      await pumpUntil(tester, () async => (await camera.counts()).frames > 30, reason: 'frames after Retry');
      _say('RETRY filming again, frames ${(await camera.counts()).frames}');
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      _say('DONE');
    },
    skip: !Platform.isAndroid || !_camera,
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
