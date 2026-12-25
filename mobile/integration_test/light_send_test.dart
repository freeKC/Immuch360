// Send by light in a built app (lot VQ1): the page of a sending in the web view of this device (the window of
// desktop_webview_window on Windows, Linux and macOS: WebView2, WebKitGTK, WKWebView; SplatViewerActivity with its light
// purpose on Android), served by the media bridge, VORQALUX's element loading its WebAssembly and its module Worker and
// taking the file; and what the native check of the display scale reads (D19), with the sheet's hint when it resamples.
//
// The sending never starts here: the element starts only on a real click under its warning line. In the CI it shows
// the ready panel, then the window closes (LIGHT_SEND_HOLD_SECONDS 0). For the capture proofs of the build host, a
// driver outside the app clicks Start as a user would (swaymsg seat cursor press on the headless sway of the rig, adb
// shell input tap on an emulator) while LIGHT_SEND_HOLD_SECONDS keeps the window open after the sending began; what
// the app sees goes to the standard output on lines that begin with LIGHT_SEND.
//   xvfb-run -a flutter test integration_test/light_send_test.dart -d linux        (the switch of the light transfer on:
//   .github/desktop/light_link_switch.py on, which declares the page and the sender in the pubspec)
// Defines: LIGHT_SEND_BYTES (20480), LIGHT_SEND_HOLD_SECONDS (0), LIGHT_SEND_EXPECT_SCALE (any, exact, resamples,
// unknown). Settings by light (lot VQ6-SETTINGS-LIGHT): with LIGHT_SEND_SETTINGS_CODE, the page sends a settings file
// sealed with that code at LIGHT_SEND_SETTINGS_LEVEL (accounts, or settings), built in memory and given to
// LightSendService.sendData, never written to disk by the sending; for the receiver's check of the capture proof, the
// test itself writes a copy of the sealed text to LIGHT_SEND_SETTINGS_KEEP when given (fake secrets only).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/desktop/splat/desktop_splat_viewer_host.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_rules.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_service.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_session.dart';
import 'package:immich_mobile/domain/services/media_bridge.service.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/infrastructure/splat/pigeon_splat_viewer_host.dart';
import 'package:immich_mobile/presentation/widgets/light_send/light_send_sheet.dart';
import 'package:integration_test/integration_test.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

const _bytes = int.fromEnvironment('LIGHT_SEND_BYTES', defaultValue: 20480);
const _hold = int.fromEnvironment('LIGHT_SEND_HOLD_SECONDS');
const _expectScale = String.fromEnvironment('LIGHT_SEND_EXPECT_SCALE', defaultValue: 'any');
const _settingsCode = String.fromEnvironment('LIGHT_SEND_SETTINGS_CODE');
const _settingsLevel = String.fromEnvironment('LIGHT_SEND_SETTINGS_LEVEL', defaultValue: 'accounts');
const _settingsKeep = String.fromEnvironment('LIGHT_SEND_SETTINGS_KEEP');

/// What the settings file of the capture proof holds: the server of the emulator's receiver, a share with its password,
/// an Immich sign in (all fake)
const _settingsContent = SettingsFileContent(
  server: SettingsFileServer(url: 'http://10.0.2.2:2283', accessToken: 'not-a-real-session'),
  settings: {'themeMode': 'dark'},
  sources: [
    {'id': 'a1', 'type': 'smb', 'name': 'NAS photos', 'host': '192.168.1.10'},
  ],
  sourceSecrets: {'a1': SettingsFileSourceSecrets(password: 'not-a-real-password')},
);

/// How long the window stays open once the sending began, read at run time
int _holdSeconds() => _hold;

void _say(String line) {
  // One line each, flushed by print: the driver of the capture reads them as they come
  // ignore: avoid_print
  print('LIGHT_SEND $line');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // What the host, the service and the bridge log, on the same output: why a window closed, if it does
  Logger.root.level = Level.ALL;
  Logger.root.onRecord.listen((record) {
    if (const {'SplatViewerWindow', 'SplatViewerActivity', 'LightSend', 'MediaBridge'}.contains(record.loggerName)) {
      _say('LOG ${record.loggerName} ${record.level.name}: ${record.message}');
    }
  });

  testWidgets('the page of a sending by light: the element takes the file in this web view, the scale is read', (
    tester,
  ) async {
    expect(CurrentPlatform.isDesktop || CurrentPlatform.isAndroid, isTrue, reason: 'computers, Android phones');
    final LightSendHost host = CurrentPlatform.isDesktop
        ? DesktopSplatViewerHost(
            place: () async => (x: 0, y: 0, width: 1280, height: 800, maximized: true),
            highPerformanceGpu: () => false,
          )
        : PigeonSplatViewerHost(listen: true);

    // D19: what the display says, and the sheet's hint when it resamples
    final reading = await host.displayScale();
    final scale = CurrentPlatform.isDesktop ? lightScaleOf(reading) : null;
    _say('SCALE ${jsonEncode(reading)} => ${scale?.name}');
    if (_expectScale != 'any') {
      expect(scale?.name, _expectScale);
    }
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: locales.values.toList(),
        path: translationsPath,
        startLocale: locales.values.first,
        fallbackLocale: locales.values.first,
        saveLocale: false,
        useFallbackTranslations: true,
        assetLoader: const CodegenLoader(),
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            home: Scaffold(
              body: LightSendSheet(
                facts: LightSendFacts(
                  name: 'light.bin',
                  bytes: _bytes,
                  isVideo: false,
                  computer: CurrentPlatform.isDesktop,
                  estimate: const Duration(seconds: 3),
                  scale: scale,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final hint = find.byKey(const Key('light_send_scale_hint')).evaluate().isNotEmpty;
    _say('HINT ${hint ? 'shown' : 'not shown'}');
    expect(hint, scale == LightScale.resamples);

    // A file of its own, the same bytes on every run of a size
    final folder = Directory.systemTemp.createTempSync('immuch360-light-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final random = Random(_bytes);
    final bytes = Uint8List.fromList(List.generate(_bytes, (_) => random.nextInt(256)));
    final file = File(p.join(folder.path, 'light-$_bytes.bin'))..writeAsBytesSync(bytes);
    // Settings by light: a settings file sealed with the code, held in memory only
    Uint8List? settings;
    var settingsName = '';
    if (_settingsCode.isNotEmpty) {
      final level = SettingsFileLevel.values.byName(_settingsLevel);
      final sealed = await tester.runAsync(
        () => sealSettingsForLight(
          content: _settingsContent,
          level: level,
          code: _settingsCode,
          origin: SettingsFileOrigin(appVersion: '3.4.11', platform: Platform.operatingSystem),
          createdAt: DateTime.now().toUtc(),
        ),
      );
      expect(sealed, isNot(contains('NAS photos')));
      settings = Uint8List.fromList(utf8.encode(sealed!));
      settingsName = SettingsFile.fileName(DateTime.now());
      if (_settingsKeep.isNotEmpty) {
        // The receiver's check only: the sending below never reads it
        File(_settingsKeep).writeAsBytesSync(settings);
      }
      _say('FILE $settingsName ${settings.length} ${sha256.convert(settings)} sealed at ${level.name}, in memory');
    } else {
      _say('FILE ${p.basename(file.path)} $_bytes ${sha256.convert(bytes)}');
    }

    final bridge = LocalMediaBridge();
    addTearDown(bridge.stop);
    final prepared = Completer<void>();
    final planned = Completer<LightSendPlan>();
    final sending = Completer<void>();
    final errors = <LightSendError>[];
    LightSendStart? started;
    final service = LightSendService(bridge: bridge, host: host, loadPage: () => loadLightSendPage(rootBundle));
    final outcome = await tester.runAsync(() async {
      const texts = {
        'ready': 'Send by light: {name}',
        'sending': 'Sending {name}',
        'stopsIn': 'Stops by itself in {time}',
        'untilStop': 'Sending until you stop',
        'keep': 'Keep sending',
      };
      void onEvent(LightSendEvent event) {
          switch (event) {
            case LightSendPrepared():
              _say('PREPARED');
              if (!prepared.isCompleted) {
                prepared.complete();
              }
            case LightSendPlan():
              _say('PLAN ${jsonEncode(event.fields)}');
              // A plan is made again at each change of the area: the first may come while the window is not laid
              // out yet (1 x 1 px under Xvfb in the CI), the one that counts is the first that fits
              if (event.ok && !planned.isCompleted) {
                planned.complete(event);
              }
            case LightSendState(:final state):
              _say('STATE $state');
              if (state == 'sending' && !sending.isCompleted) {
                sending.complete();
              }
            case LightSendReady(:final name, :final size):
              _say('READY $name $size');
            case LightSendStart():
              started = event;
              _say('START ${jsonEncode(event.fields)}');
            case LightSendStop(:final reason, :final seconds):
              _say('STOP $reason $seconds');
            case LightSendError():
              errors.add(event);
              _say('ERROR ${event.where} ${event.message}');
            case LightSendKeep() || LightSendClose() || LightSendChooser():
              _say('EVENT ${event.runtimeType}');
          }
      }

      final data = settings;
      final run = data != null
          ? service.sendData(
              data: data,
              name: settingsName,
              lang: 'en',
              title: 'Send by light',
              raiseBrightness: false,
              texts: texts,
              onEvent: onEvent,
            )
          : service.send(
              source: file,
              name: p.basename(file.path),
              bytes: _bytes,
              lang: 'en',
              title: 'Send by light',
              raiseBrightness: false,
              texts: texts,
              onEvent: onEvent,
            );
      try {
        await Future.any([
          Future.wait([prepared.future, planned.future]),
          run.then(
            (outcome) => throw StateError('the page closed before the element took the file: ${outcome.end.name}'),
          ),
        ]).timeout(const Duration(seconds: 90));
        _say('READY');
        final hold = _holdSeconds();
        if (hold > 0) {
          // The driver clicks Start now; the window stays open while the sending runs
          await sending.future.timeout(const Duration(minutes: 3));
          await Future<void>.delayed(Duration(seconds: hold));
        }
      } finally {
        await host.close();
      }
      return run;
    });
    _say('CLOSED ${outcome!.end.name} sent ${outcome.sent.inMilliseconds} ms');
    expect(errors, isEmpty);
    final plan = await planned.future;
    expect(plan.ok, isTrue, reason: 'the element found room for its frame: ${plan.fields}');
    expect(outcome.end, LightSendEnd.closed);
    if (_hold > 0) {
      expect(started?.netKiBs, isNotNull);
      expect(outcome.sent, greaterThan(Duration.zero));
    }
  });
}
