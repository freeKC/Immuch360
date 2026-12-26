// Send by light and the receiving library on iPhone and iPad, in the iOS simulator of the free runner (lot VQ5-IOS-SEND,
// .github/workflows/immuch360-ios-light-sim.yml, driven by .github/ios/light_sim.py). One part per run, by
// IMMUCH360_LIGHT_SIM_PART:
//
// - "library": the library the hook built for the simulator loads (vqrx_check_abi(3, 0) answered: available), and the
//   states of a 20 KiB file written by VORQALUX's send_states example at the pin, served by the runner on its loopback
//   (IMMUCH360_LIGHT_SIM_STATES, the case IMMUCH360_LIGHT_SIM_CASE), handed to a LightReceiver as camera frames: the
//   file is rebuilt with the SHA-256 of the source;
// - "page": the light page in the WKWebView of LightPageViewController (the real PigeonLightPageHost, LightSendService
//   and LocalMediaBridge, the vendored sender) with a 20 KiB file of its own: the element takes it and plans its frame;
//   then the driver outside the app taps "Choose another file" (the page script answers it: a "chooser" event, no
//   picker) and Start (a trusted tap: the element starts only on one) while the simulator's screen is recorded, and the
//   page stays open until the automatic stop or LIGHT_SEND_HOLD_SECONDS; the recording is decoded by VORQALUX's
//   receive_states outside the app;
// - "close": a page that fails while UIKit still presents it (a URL its folder refuses): the closing comes at once and
//   the next page opens; then a page closed by the driver's swipe down ("user"), then a sending closed by the app
//   leaving the screen (the driver's Home button: "background"), and nothing of the page back on the return;
// - "missing": a build whose vorqalux_rx.framework the driver took out: the library is notLoaded, and the light page
//   still opens and takes its file (sending needs no library);
// - "floor": the light page alone on the iOS runtime a floor job downloaded: whether its WebKit runs the page (the
//   CSP's 'wasm-unsafe-eval', the module Worker), for the oldest iOS that shows it (lightSendMinIos);
// - "export" (lot VQ6-SETTINGS-LIGHT): the export page of the settings as an iPhone or iPad shows it, its fourth button
//   "Send by light" offered by itself: the code of the other device typed in its dialog, then the long warning (the
//   first time) and the sheet, and no light page before the sheet's Continue (nothing asked of the service, nothing
//   presented by UIKit); after it the light page of LightPageViewController takes the settings file sealed with that
//   code, held in memory, and plans its frame, the code on no screen; then the page is closed.
//
// Lines for the driver begin with LIGHT_SIM; nothing here clicks in the page.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_service.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_session.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_store.dart';
import 'package:immich_mobile/domain/services/media_bridge.service.dart';
import 'package:immich_mobile/domain/services/pairing/phone_pairing.service.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';
import 'package:immich_mobile/domain/services/splat_viewer_host.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/infrastructure/light_send/pigeon_light_page_host.dart';
import 'package:immich_mobile/platform/light_receive_ios_api.g.dart';
import 'package:immich_mobile/presentation/pages/settings_file/settings_file_export.page.dart';
import 'package:immich_mobile/providers/light_send/light_send.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_io.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_share_io.dart';
import 'package:immich_mobile/providers/settings_file/settings_light.provider.dart';
import 'package:immich_mobile/utils/fallback_localizations.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';
import 'package:integration_test/integration_test.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

const _part = String.fromEnvironment('IMMUCH360_LIGHT_SIM_PART', defaultValue: 'library');
const _states = String.fromEnvironment('IMMUCH360_LIGHT_SIM_STATES');
const _case = String.fromEnvironment('IMMUCH360_LIGHT_SIM_CASE', defaultValue: 'f20k');
const _bytes = int.fromEnvironment('LIGHT_SEND_BYTES', defaultValue: 20480);
const _hold = int.fromEnvironment('LIGHT_SEND_HOLD_SECONDS', defaultValue: 200);

void _say(String line) {
  // One line each: the driver reads them as they come
  // ignore: avoid_print
  print('LIGHT_SIM $line');
}

/// A PGM state (P5, 8 bits): its size and its luminance
({int width, int height, Uint8List luma}) _pgm(Uint8List bytes) {
  final fields = <String>[];
  var at = 0;
  bool space(int byte) => byte == 0x20 || byte == 0x0a || byte == 0x0d || byte == 0x09;
  while (fields.length < 4) {
    while (space(bytes[at])) {
      at++;
    }
    final start = at;
    while (!space(bytes[at])) {
      at++;
    }
    fields.add(String.fromCharCodes(bytes.sublist(start, at)));
  }
  expect(fields[0], 'P5');
  final width = int.parse(fields[1]);
  final height = int.parse(fields[2]);
  return (width: width, height: height, luma: Uint8List.sublistView(bytes, at + 1, at + 1 + width * height));
}

Future<Uint8List?> _fetch(HttpClient client, String path) async {
  final response = await (await client.getUrl(Uri.parse('$_states/$path'))).close();
  if (response.statusCode != HttpStatus.ok) {
    await response.drain<void>();
    return null;
  }
  final builder = BytesBuilder(copy: false);
  await response.forEach(builder.add);
  return builder.takeBytes();
}

/// The page of a sending in the WKWebView with a file of [bytes] bytes, until [hold] once the element took it; what the
/// page says, on LIGHT_SIM lines. With [closedBy] ("SWIPE" or "HOME"), the page is left to the driver once it is ready
/// ("HOME": once the driver's Start began a sending), which closes it from outside the app.
Future<void> _page(WidgetTester tester, {required Duration hold, required bool driven, String? closedBy}) async {
  final host = PigeonLightPageHost();
  final reading = await host.displayScale();
  _say('SCREEN ${jsonEncode(reading)}');
  _say('SHOWS ${await host.showsPage()}');
  final folder = Directory.systemTemp.createTempSync('immuch360-light-');
  addTearDown(() => folder.deleteSync(recursive: true));
  final random = Random(_bytes);
  final bytes = Uint8List.fromList(List.generate(_bytes, (_) => random.nextInt(256)));
  final file = File(p.join(folder.path, 'light-$_bytes.bin'))..writeAsBytesSync(bytes);
  _say('FILE ${p.basename(file.path)} $_bytes ${sha256.convert(bytes)}');

  final bridge = LocalMediaBridge();
  addTearDown(bridge.stop);
  final prepared = Completer<void>();
  final planned = Completer<LightSendPlan>();
  final chooser = Completer<void>();
  final sending = Completer<void>();
  final stopped = Completer<void>();
  final errors = <LightSendError>[];
  final service = LightSendService(bridge: bridge, host: host, loadPage: () => loadLightSendPage(rootBundle));
  final outcome = await tester.runAsync(() async {
    final run = service.send(
      source: file,
      name: p.basename(file.path),
      bytes: _bytes,
      lang: 'en',
      title: 'Send by light',
      raiseBrightness: true,
      texts: {
        'ready': 'Send by light: {name}. Swipe down to close this page.',
        'sending': 'Sending {name}',
        'stopsIn': 'Stops by itself in {time}',
        'untilStop': 'Sending until you stop',
        'keep': 'Keep sending',
        'chooserRefused': 'To send another file, close this and choose it in Immuch360.',
      },
      onEvent: (event) {
        switch (event) {
          case LightSendPrepared():
            _say('PREPARED');
            if (!prepared.isCompleted) {
              prepared.complete();
            }
          case LightSendPlan():
            _say('PLAN ${jsonEncode(event.fields)}');
            if (event.ok && !planned.isCompleted) {
              planned.complete(event);
            }
          case LightSendState(:final state):
            _say('STATE $state');
            if (state == 'sending' && !sending.isCompleted) {
              sending.complete();
            }
          case LightSendReady(:final name, :final size):
            _say('TAKEN $name $size');
          case LightSendStart():
            _say('START ${jsonEncode(event.fields)}');
          case LightSendStop(:final reason, :final seconds):
            _say('STOP $reason $seconds');
            if (!stopped.isCompleted) {
              stopped.complete();
            }
          case LightSendError():
            errors.add(event);
            _say('ERROR ${event.where} ${event.message}');
          case LightSendChooser():
            _say('CHOOSER');
            if (!chooser.isCompleted) {
              chooser.complete();
            }
          case LightSendKeep() || LightSendClose():
            _say('EVENT ${event.runtimeType}');
        }
      },
    );
    try {
      await Future.any([
        Future.wait([prepared.future, planned.future]),
        run.then(
          (outcome) => throw StateError('the page closed before the element took the file: ${outcome.end.name}'),
        ),
      ]).timeout(const Duration(seconds: 120));
      _say('READY');
      if (closedBy != null) {
        if (closedBy == 'HOME') {
          // The driver taps Start, then leaves the app during the sending
          _say('HOME START');
          await sending.future.timeout(const Duration(minutes: 3));
          _say('SENDING');
        }
        _say('$closedBy NOW');
        await run.timeout(const Duration(minutes: 5));
      } else if (driven) {
        // The driver taps "Choose another file" now: the page script answers it
        await chooser.future.timeout(const Duration(minutes: 3));
        _say('CHOOSER REFUSED');
        // Then Start, under the element's warning line
        await sending.future.timeout(const Duration(minutes: 3));
        _say('SENDING');
        await Future.any([stopped.future, Future<void>.delayed(hold)]);
        _say('HELD');
      }
    } finally {
      await host.close();
    }
    return run;
  });
  _say('CLOSED ${outcome!.end.name} sent ${outcome.sent.inMilliseconds} ms');
  expect(errors, isEmpty);
  expect((await planned.future).ok, isTrue);
  expect(outcome.end, LightSendEnd.closed);
  if (driven || closedBy == 'HOME') {
    expect(outcome.sent, greaterThan(Duration.zero));
  }
}

/// The code the other device shows, typed on the export page (part "export")
const _exportCode = 'K7M2Q9XRTH';

/// The real service of the light page, watched: when the app asks it for the page, what the page says, how it ends
class _WatchedService extends LightSendService {
  _WatchedService(LightSendHost host)
    : super(bridge: LocalMediaBridge(), host: host, loadPage: () => loadLightSendPage(rootBundle));

  final asked = <({String name, Uint8List data})>[];
  final prepared = Completer<void>();
  final planned = Completer<LightSendPlan>();
  final ended = Completer<LightSendOutcome>();
  final errors = <LightSendError>[];

  @override
  Future<LightSendOutcome> sendData({
    required Uint8List data,
    required String name,
    required String lang,
    required Map<String, String> texts,
    required String title,
    bool raiseBrightness = true,
    bool tv = false,
    String? display,
    Future<void>? stopWhen,
    void Function(LightSendEvent event)? onEvent,
  }) async {
    asked.add((name: name, data: data));
    _say('EXPORT ASKED $name ${data.length} ${sha256.convert(data)}');
    final outcome = await super.sendData(
      data: data,
      name: name,
      lang: lang,
      texts: texts,
      title: title,
      raiseBrightness: raiseBrightness,
      tv: tv,
      display: display,
      stopWhen: stopWhen,
      onEvent: (event) {
        onEvent?.call(event);
        switch (event) {
          case LightSendPrepared():
            _say('EXPORT PREPARED');
            if (!prepared.isCompleted) {
              prepared.complete();
            }
          case LightSendPlan():
            _say('EXPORT PLAN ${jsonEncode(event.fields)}');
            if (event.ok && !planned.isCompleted) {
              planned.complete(event);
            }
          case LightSendReady(:final name, :final size):
            _say('EXPORT TAKEN $name $size');
          case LightSendError():
            errors.add(event);
            _say('EXPORT ERROR ${event.where} ${event.message}');
          default:
            _say('EXPORT EVENT ${event.runtimeType}');
        }
      },
    );
    _say('EXPORT CLOSED ${outcome.end.name} sent ${outcome.sent.inMilliseconds} ms');
    ended.complete(outcome);
    return outcome;
  }
}

/// The settings level needs no session of the server
class _NoSessions implements PairingSessions {
  @override
  Future<({String id, String token})> create({required String deviceType, required String deviceOS}) =>
      throw const PairingSessionsException(PairingSessionsFailure.refused);

  @override
  Future<void> delete(String id) async {}

  @override
  Future<List<({String id, DateTime? createdAt, DateTime? updatedAt})>> list() async => const [];
}

class _NoChildren implements SettingsLightChildrenStore {
  @override
  Future<void> add(SettingsLightChild child) async {}

  @override
  Future<void> remove(String id) async {}

  @override
  Future<void> markUsed(String id) async {}
}

/// Nothing is saved, shared or picked in the part "export"
class _NoFiles implements SettingsFileIo {
  @override
  bool get canPick => true;
  @override
  bool get canSave => true;
  @override
  bool get canShare => true;
  @override
  Future<String?> pick() async => null;
  @override
  Future<bool> save(String text, String fileName) async => true;
  @override
  Future<void> share(String text, String fileName, {Rect? origin}) async {}
}

/// [condition] within [seconds], the frames pumped meanwhile
Future<void> _until(WidgetTester tester, bool Function() condition, int seconds, String what) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed.inSeconds > seconds) {
      fail('$what: not within $seconds s');
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  Logger.root.level = Level.ALL;
  Logger.root.onRecord.listen((record) {
    if (const {'LightPageViewController', 'LightSend', 'MediaBridge'}.contains(record.loggerName)) {
      _say('LOG ${record.loggerName} ${record.level.name}: ${record.message}');
    }
  });

  testWidgets('the library the hook built for this simulator, and the states of VORQALUX rebuilt by it', (
    tester,
  ) async {
    expect(Platform.isIOS, isTrue);
    expect(lightLinkBuilt, isTrue, reason: 'built with --dart-define=IMMUCH360_LIGHT_LINK=true');
    final status = lightLinkStatus();
    _say('STATUS ${status.name} abi $lightLinkAbiMajor.$lightLinkAbiMinor');
    expect(status, LightLinkStatus.available);
    final client = HttpClient();
    final source = await tester.runAsync(() => _fetch(client, '$_case.bin'));
    expect(source, isNotNull, reason: '$_states/$_case.bin');
    final states = <({int width, int height, Uint8List luma})>[];
    while (true) {
      final state = await tester.runAsync(
        () => _fetch(client, '$_case/state_${'${states.length}'.padLeft(6, '0')}.pgm'),
      );
      if (state == null) {
        break;
      }
      states.add(_pgm(state));
    }
    client.close();
    _say('STATES ${states.length} of ${states.first.width}x${states.first.height}');
    final result = await tester.runAsync(() async {
      final store = await Directory.systemTemp.createTemp('light_link_store_');
      final receiver = await LightReceiver.open(storeRoot: store.path);
      try {
        var frame = 0;
        var laps = 0;
        while (laps < 4 && !receiver.progress().complete) {
          laps++;
          for (final state in states) {
            // Each state seen by two frames, as a camera at twice the sender's rate
            for (var twice = 0; twice < 2; twice++) {
              while (receiver.submitLuma(
                    state.luma,
                    width: state.width,
                    height: state.height,
                    timestampNs: frame * 25000000,
                    frameNumber: frame,
                  ) ==
                  -9) {
                await Future<void>.delayed(const Duration(milliseconds: 2));
              }
              frame++;
            }
            final offer = receiver.pendingOffer();
            if (offer != null) {
              _say('OFFER ${offer.name} ${offer.fileSize}');
              receiver.confirm(offer.sessionId);
            }
            final watch = Stopwatch()..start();
            while (watch.elapsed < const Duration(seconds: 2)) {
              final progress = receiver.progress();
              if (progress.complete || progress.framesAccepted - progress.framesProcessed <= 1) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 2));
            }
          }
          _say('LAP $laps ${receiver.progress().symbolsUseful} of ${receiver.progress().symbolsNeeded}');
        }
        await receiver.finalize();
        final path = receiver.finalPath();
        return path == null ? null : File(path).readAsBytesSync();
      } finally {
        await receiver.destroy();
      }
    });
    final rebuilt = result == null ? 'nothing' : '${sha256.convert(result)}';
    _say('REBUILT $rebuilt source ${sha256.convert(source!)}');
    expect(rebuilt, '${sha256.convert(source)}');
  }, skip: _part != 'library');

  testWidgets('the light page in the WKWebView: the element takes the file, the chooser answered, Start tapped', (
    tester,
  ) async {
    await _page(tester, hold: const Duration(seconds: _hold), driven: true);
  }, skip: _part != 'page');

  testWidgets("the light page on this simulator's iOS: its WebKit runs the page", (tester) async {
    await _page(tester, hold: Duration.zero, driven: false);
  }, skip: _part != 'floor');

  testWidgets('the page closes: failed as it comes, swiped down, the app leaving the screen during a sending', (
    tester,
  ) async {
    // A URL whose last segment climbs out of its folder: LightPageRules refuses it in viewDidLoad, while UIKit still
    // presents the page; the closing must come at once, and the page must leave
    final host = PigeonLightPageHost();
    final early = await tester.runAsync(
      () => host
          .openLight(Uri.parse('http://127.0.0.1:9/early/0123456789abcdef/..'), title: 'early', raiseBrightness: false)
          .timeout(const Duration(seconds: 30), onTimeout: () => SplatHostClosed.stalled),
    );
    _say('EARLY ${early!.name}');
    expect(early, SplatHostClosed.error, reason: 'stalled: the closing never came');
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 3)));
    // The page that failed is gone: the next one opens in a page of its own and runs
    await _page(tester, hold: Duration.zero, driven: false);
    _say('EARLY GONE');
    await _page(tester, hold: Duration.zero, driven: false, closedBy: 'SWIPE');
    _say('SWIPE OK');
    await _page(tester, hold: Duration.zero, driven: false, closedBy: 'HOME');
    // Timers stop while the app is suspended: this line comes once the app is back on the screen
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 8)));
    _say('RETURNED');
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 8)));
    _say('HOME OK');
  }, skip: _part != 'close');

  testWidgets('without its library the app runs: notLoaded, and the light page still sends', (tester) async {
    final status = lightLinkStatus();
    _say('STATUS ${status.name}');
    expect(status, LightLinkStatus.notLoaded);
    await _page(tester, hold: Duration.zero, driven: false);
    _say('MISSING OK');
  }, skip: _part != 'missing');

  testWidgets('the export page: Send by light reaches the light page only through the sheet, the file sealed', (
    tester,
  ) async {
    final host = PigeonLightPageHost();
    final service = _WatchedService(host);
    final ios = LightReceiveIosApi();
    final folder = Directory.systemTemp.createTempSync('immuch360-export-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final built = <SettingsFileLevel>[];
    final sender = SettingsLightSender(
      build: ({required level, required code, childToken, signedInBy, required ownSignIn}) async {
        built.add(level);
        return sealSettingsForLight(
          content: const SettingsFileContent(
            server: SettingsFileServer(url: 'https://immich.example.invalid'),
            settings: {'themeMode': 'dark'},
          ),
          level: level,
          code: code,
          origin: const SettingsFileOrigin(appVersion: '3.4.11', platform: 'ios'),
          createdAt: DateTime.now().toUtc(),
        );
      },
      sessions: _NoSessions(),
      children: _NoChildren(),
      firstUseKnown: () async => false,
      deviceName: () async => 'iPhone of the simulator',
      signedIn: () => false,
    );
    Finder key(String name) => find.byKey(Key(name));
    Future<String?> presented() => tester.runAsync<String?>(ios.presented);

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
            settingsFileIoProvider.overrideWithValue(_NoFiles()),
            settingsFileSharesProvider.overrideWithValue(const []),
            settingsFileSharesOnlyProvider.overrideWithValue(false),
            lightSendHostProvider.overrideWithValue(host),
            lightSendServiceProvider.overrideWithValue(service),
            lightSendStoreProvider.overrideWithValue(
              LightSendStore(() async => File(p.join(folder.path, 'light_send.json'))),
            ),
            settingsLightSenderProvider.overrideWithValue(sender),
          ],
          child: Builder(
            builder: (context) => MaterialApp(
              debugShowCheckedModeBanner: false,
              localizationsDelegates: [...context.localizationDelegates, ...fallbackLocalizationDelegates],
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: const SettingsFileExportPage(),
            ),
          ),
        ),
      ),
    );
    // Offered by itself on this iPhone or iPad (lightSendOfferedProvider, the real one)
    await _until(tester, () => key('settings_file_send_light').evaluate().isNotEmpty, 60, 'Send by light');
    _say('EXPORT button offered');
    await tester.tap(key('settings_file_send_light'));
    await _until(tester, () => key('settings_light_code_dialog').evaluate().isNotEmpty, 30, 'the code dialog');
    await tester.enterText(key('settings_light_code'), _exportCode);
    await tester.tap(key('settings_light_code_continue'));

    await _until(tester, () => key('light_send_long_warning').evaluate().isNotEmpty, 60, 'the long warning');
    final atWarning = await presented();
    _say('EXPORT WARNING asked ${service.asked.length}, presented $atWarning');
    expect(service.asked, isEmpty, reason: 'no light page before the sheet');
    expect(atWarning, isNull, reason: 'UIKit presents nothing before the sheet');
    await tester.tap(key('light_send_understand'));

    await _until(tester, () => key('light_send_sheet').evaluate().isNotEmpty, 60, 'the sheet');
    final atSheet = await presented();
    _say('EXPORT SHEET asked ${service.asked.length}, presented $atSheet');
    expect(service.asked, isEmpty, reason: 'no light page before the sheet');
    expect(atSheet, isNull);
    expect(find.textContaining('K7M2Q'), findsNothing, reason: 'the code on no screen of this device');
    // The driver's screenshot of the sheet
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 3)));
    await tester.ensureVisible(key('light_send_continue'));
    await tester.pump();
    await tester.tap(key('light_send_continue'));

    // From here the light page covers the app and UIKit draws no frame of Flutter: nothing is pumped until it closes
    // (a pump there waits for a frame that never comes), the waits run in real time
    final atPage = await tester.runAsync(() async {
      await service.planned.future.timeout(const Duration(seconds: 180));
      return ios.presented();
    });
    _say('EXPORT PAGE presented $atPage');
    expect(atPage, contains('LightPage'), reason: 'LightPageViewController, presented once the sheet said Continue');
    expect(service.asked, hasLength(1));
    expect(built, [SettingsFileLevel.settings]);
    final sent = service.asked.single;
    expect(sent.name, startsWith('immuch360-settings-'));
    final text = utf8.decode(sent.data);
    expect(text, isNot(contains(_exportCode)));
    final opened = await tester.runAsync(() => openSettingsFromLight(text, _exportCode));
    expect(opened!.level, SettingsFileLevel.settings, reason: 'the file the page holds opens with the code');
    expect(find.textContaining('K7M2Q'), findsNothing);
    final outcome = await tester.runAsync(() async {
      // The driver's screenshot of the page, then the page closed
      await Future<void>.delayed(const Duration(seconds: 3));
      await host.close();
      return service.ended.future.timeout(const Duration(seconds: 60));
    });
    _say('EXPORT ended ${outcome?.end.name}');
    expect(outcome?.end, LightSendEnd.closed);
    expect(service.errors, isEmpty);
    _say('EXPORT ok');
  }, skip: _part != 'export');
}
