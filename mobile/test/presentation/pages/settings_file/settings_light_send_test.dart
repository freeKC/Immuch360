// "Send by light" of the export page (lot VQ6-SETTINGS-LIGHT; plan of 17 December 2026, D7, D8, D20; plan of 20
// December, M9, M12): the fourth button where Send by light is offered (a computer, an Android phone, an iPhone, a
// TV), the code of the other device in place of the passphrase, the accounts line, a new session made for the other
// device (never this one's own unless the user says so when the server cannot make one), no light page without the
// warning and the sheet, the file sealed with the code and held in memory, the code gone from the screen before the
// page shows, the sending stopped once the other device signed in (a recent server) or left to its timer (an older
// one), and a session that never left deleted at once.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_service.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_session.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_store.dart';
import 'package:immich_mobile/domain/services/media_bridge.service.dart';
import 'package:immich_mobile/domain/services/pairing/phone_pairing.service.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';
import 'package:immich_mobile/domain/services/splat_viewer_host.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/repositories/storage.repository.dart';
import 'package:immich_mobile/platform/native_sync_api.g.dart';
import 'package:immich_mobile/presentation/pages/settings_file/settings_file_export.page.dart';
import 'package:immich_mobile/providers/light_send/light_send.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_io.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_share_io.dart';
import 'package:immich_mobile/providers/settings_file/settings_light.provider.dart';
import 'package:immich_mobile/repositories/asset_media.repository.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;

import '../../../widget_tester_extensions.dart';

class _NativeSyncApi extends Mock implements NativeSyncApi {}

class _Storage extends Mock implements StorageRepository {}

class _Io implements SettingsFileIo {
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

class _Host implements LightSendHost {
  @override
  Future<SplatHostClosed> openLight(Uri pageUrl, {required String title, required bool raiseBrightness}) async =>
      SplatHostClosed.user;
  @override
  Future<void> close() async {}
  @override
  Future<Map<Object?, Object?>?> displayScale() async => null;
}

/// The sendings, recorded rather than shown; each waits for [release] or for its stop
class _Service extends LightSendService {
  _Service(LightSendHost host) : super(bridge: LocalMediaBridge(), host: host, loadPage: () async => {});

  final sent = <({Uint8List data, String name, Map<String, String> texts, Future<void>? stopWhen})>[];
  final release = Completer<void>();
  final shown = Completer<void>();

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
    sent.add((data: data, name: name, texts: texts, stopWhen: stopWhen));
    shown.complete();
    final stopped = await Future.any([
      release.future.then((_) => false),
      if (stopWhen != null) stopWhen.then((_) => true),
    ]);
    return LightSendOutcome(LightSendEnd.closed, sent: const Duration(seconds: 12), stopped: stopped);
  }
}

class _Sessions implements PairingSessions {
  PairingSessionsFailure? failure;
  final created = <({String deviceType, String deviceOS})>[];
  final deleted = <String>[];
  final listed = <({String id, DateTime? createdAt, DateTime? updatedAt})>[];

  @override
  Future<({String id, String token})> create({required String deviceType, required String deviceOS}) async {
    if (failure case final failure?) {
      throw PairingSessionsException(failure);
    }
    created.add((deviceType: deviceType, deviceOS: deviceOS));
    return (id: 'child-${created.length}', token: 'child-token-${created.length}');
  }

  @override
  Future<void> delete(String id) async => deleted.add(id);

  @override
  Future<List<({String id, DateTime? createdAt, DateTime? updatedAt})>> list() async => listed;
}

class _Children implements SettingsLightChildrenStore {
  var state = <SettingsLightChild>[];

  @override
  Future<void> add(SettingsLightChild child) async => state = [child, ...state];

  @override
  Future<void> remove(String id) async => state = state.where((child) => child.id != id).toList();

  @override
  Future<void> markUsed(String id) async =>
      state = [for (final child in state) child.id == id ? child.asUsed() : child];
}

typedef _Built = ({SettingsFileLevel level, String code, String? childToken, String? signedInBy, bool ownSignIn});

const _content = SettingsFileContent(
  server: SettingsFileServer(url: 'https://photos.example.org', accessToken: 'own-token'),
  settings: {'themeMode': 'dark'},
);

void main() {
  final t = StaticTranslations.instance;
  late Directory temp;
  late _Service service;
  late _Sessions sessions;
  late _Children children;
  late LightSendStore store;
  late List<_Built> built;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('settings-light-send-test');
    service = _Service(_Host());
    sessions = _Sessions();
    children = _Children();
    store = LightSendStore(() async => File(p.join(temp.path, 'light_send.json')));
    built = [];
  });

  tearDown(() {
    if (!service.release.isCompleted) {
      service.release.complete();
    }
    if (temp.existsSync()) {
      temp.deleteSync(recursive: true);
    }
  });

  Future<void> pump(
    WidgetTester tester, {
    bool offered = true,
    bool signedIn = true,
    bool firstUseKnown = true,
    bool ios = false,
  }) async {
    tester.view
      ..physicalSize = const Size(1400, 3000)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final sender = SettingsLightSender(
      build: ({required level, required code, childToken, signedInBy, required ownSignIn}) async {
        built.add((level: level, code: code, childToken: childToken, signedInBy: signedInBy, ownSignIn: ownSignIn));
        // The real sealing, with a small derivation so that the test runs fast
        final content = childToken == null
            ? _content
            : SettingsFileContent(
                server: SettingsFileServer(url: _content.server!.url, accessToken: childToken),
                settings: _content.settings,
              );
        return sealSettingsForLight(
          content: ownSignIn || childToken != null ? content : content.withoutSecrets(),
          level: level,
          code: code,
          origin: const SettingsFileOrigin(appVersion: '3.4.11', platform: 'linux'),
          createdAt: DateTime.utc(2026, 12, 24),
          kdf: SettingsFileKdf(salt: List.filled(16, 2), memoryKiB: 64, iterations: 1),
        );
      },
      sessions: sessions,
      children: children,
      firstUseKnown: () async => firstUseKnown,
      deviceName: () async => 'Office PC',
      signedIn: () => signedIn,
      every: const Duration(milliseconds: 20),
    );
    await tester.pumpConsumerWidget(
      const SettingsFileExportPage(),
      overrides: [
        settingsFileIoProvider.overrideWithValue(_Io()),
        settingsFileSharesProvider.overrideWithValue(const []),
        settingsFileSharesOnlyProvider.overrideWithValue(false),
        lightSendBuiltProvider.overrideWithValue(offered),
        lightSendOfferedProvider.overrideWithValue(offered),
        lightSendIosProvider.overrideWithValue(ios),
        lightSendTvProvider.overrideWithValue(false),
        lightSendHostProvider.overrideWithValue(_Host()),
        lightSendServiceProvider.overrideWithValue(service),
        lightSendStoreProvider.overrideWithValue(store),
        assetMediaRepositoryProvider.overrideWithValue(AssetMediaRepository(_NativeSyncApi(), _Storage())),
        settingsLightSenderProvider.overrideWithValue(sender),
      ],
    );
  }

  Finder key(String name) => find.byKey(Key(name));

  Future<void> until(WidgetTester tester, bool Function() condition) async {
    for (var i = 0; i < 300 && !condition(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(condition(), isTrue, reason: 'waited');
  }

  Future<void> typeCode(WidgetTester tester, String code) async {
    await tester.tap(key('settings_file_send_light'));
    await tester.pumpAndSettle();
    expect(key('settings_light_code_dialog'), findsOneWidget);
    await tester.enterText(key('settings_light_code'), code);
    await tester.tap(key('settings_light_code_continue'));
    await tester.pump();
    // The dialog's closing animation, as long as a person takes to read the next one
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> throughTheWarnings(WidgetTester tester) async {
    await until(tester, () => key('light_send_long_warning').evaluate().isNotEmpty);
    await tester.tap(key('light_send_understand'));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
  }

  testWidgets('the fourth button only where Send by light is offered; the other three stay as they are', (
    tester,
  ) async {
    await pump(tester, offered: false);
    expect(key('settings_file_send_light'), findsNothing);
    expect(key('settings_file_save'), findsOneWidget);
    await pump(tester);
    expect(key('settings_file_send_light'), findsOneWidget);
    expect(key('settings_file_save'), findsOneWidget);
    expect(key('settings_file_passphrase'), findsNothing, reason: 'the settings level, as before');
  });

  testWidgets('the code of the other device replaces the passphrase, and a code that is not one is said so', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(key('settings_file_level_accounts'));
    await tester.pumpAndSettle();
    // The passphrase of the other buttons is not asked for this one: it is enabled with the fields empty
    expect(tester.widget<OutlinedButton>(key('settings_file_send_light')).onPressed, isNotNull);
    await tester.tap(key('settings_file_send_light'));
    await tester.pumpAndSettle();
    expect(find.text(t.settings_light_code_intro), findsOneWidget);
    expect(find.text(t.settings_light_accounts_line), findsOneWidget);
    await tester.enterText(key('settings_light_code'), 'correct horse');
    await tester.tap(key('settings_light_code_continue'));
    await tester.pumpAndSettle();
    expect(find.text(t.settings_light_code_invalid), findsOneWidget);
    expect(key('settings_light_code_dialog'), findsOneWidget);
    expect(sessions.created, isEmpty);
    await tester.tap(find.text(t.cancel));
    await tester.pumpAndSettle();
    expect(service.sent, isEmpty);
    expect(built, isEmpty);
  });

  testWidgets('the settings level: no accounts line, no session made, sealed with the code, held in memory', (
    tester,
  ) async {
    await pump(tester);
    await typeCode(tester, 'k7m2q 9xrth');
    await throughTheWarnings(tester);
    expect(find.text(t.settings_light_sheet_receiver), findsOneWidget);
    expect(find.text(t.settings_light_sheet_sealed), findsOneWidget);
    expect(find.text(t.light_send_anyone), findsNothing);
    expect(key('light_send_play_link'), findsNothing, reason: 'the receiver is Immuch360, not the VORQALUX app');
    expect(find.text(t.light_send_warning), findsOneWidget, reason: 'the warning line every time');
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty);
    expect(sessions.created, isEmpty);
    expect(built.single.level, SettingsFileLevel.settings);
    expect(built.single.code, 'K7M2Q9XRTH');
    expect(built.single.childToken, isNull);
    final sent = service.sent.single;
    expect(sent.name, startsWith('immuch360-settings-'));
    expect(sent.stopWhen, isNull);
    final text = utf8.decode(sent.data);
    expect(text, isNot(contains('K7M2Q9XRTH')));
    expect(sent.texts.values.join(), isNot(contains('K7M2Q')));
    // While the page shows, the code is on no screen of this device
    expect(find.textContaining('K7M2Q'), findsNothing);
    expect(key('settings_light_code_dialog'), findsNothing);
    late SettingsLightOpened opened;
    await tester.runAsync(() async => opened = await openSettingsFromLight(text, 'K7M2Q9XRTH'));
    expect(opened.level, SettingsFileLevel.settings);
    service.release.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('no light page without the sheet: Cancel there sends nothing and deletes the session made', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(key('settings_file_level_accounts'));
    await tester.pumpAndSettle();
    await typeCode(tester, 'K7M2Q9XRTH');
    await throughTheWarnings(tester);
    await tester.tap(key('light_send_cancel'));
    await until(tester, () => sessions.deleted.isNotEmpty);
    expect(service.sent, isEmpty);
    expect(sessions.created, hasLength(1));
    expect(sessions.deleted, ['child-1'], reason: 'a session that never left is deleted at once');
    expect(children.state, isEmpty);
  });

  testWidgets('the long warning the first time on this device, the sheet every time', (tester) async {
    await tester.runAsync(store.setWarningRead);
    await pump(tester);
    await typeCode(tester, 'K7M2Q9XRTH');
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(key('light_send_long_warning'), findsNothing);
    await tester.tap(key('light_send_cancel'));
    await tester.pumpAndSettle();
    expect(service.sent, isEmpty);
  });

  testWidgets('accounts on a recent server: a new session for the other device, its name on it, and the sending '
      'stops once the other device signed in', (tester) async {
    await pump(tester);
    await tester.tap(key('settings_file_level_accounts'));
    await tester.pumpAndSettle();
    await typeCode(tester, 'K7M2Q9XRTH');
    await throughTheWarnings(tester);
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty);
    expect(sessions.created.single.deviceType, settingsLightSessionName);
    final made = built.single;
    expect(made.childToken, 'child-token-1');
    expect(made.ownSignIn, isFalse);
    expect(made.signedInBy, 'Office PC');
    expect(children.state.single.id, 'child-1');
    expect(children.state.single.firstUseKnown, isTrue);
    expect(service.sent.single.stopWhen, isNotNull);
    late SettingsLightOpened opened;
    await tester.runAsync(
      () async => opened = await openSettingsFromLight(utf8.decode(service.sent.single.data), 'K7M2Q9XRTH'),
    );
    expect(opened.content.server?.accessToken, 'child-token-1', reason: 'never this device own session');
    // The other device's first request: the server writes the session's updatedAt
    final at = DateTime.utc(2026, 12, 24, 9);
    sessions.listed.add((id: 'child-1', createdAt: at, updatedAt: at.add(const Duration(seconds: 20))));
    await until(tester, () => children.state.single.used);
    expect(sessions.deleted, isEmpty);
  });

  testWidgets('accounts on an older server: the timer only, and the session is kept', (tester) async {
    await pump(tester, firstUseKnown: false);
    await tester.tap(key('settings_file_level_accounts'));
    await tester.pumpAndSettle();
    await typeCode(tester, 'K7M2Q9XRTH');
    await throughTheWarnings(tester);
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty);
    expect(service.sent.single.stopWhen, isNull);
    service.release.complete();
    await tester.pumpAndSettle();
    expect(children.state.single.firstUseKnown, isFalse);
    expect(children.state.single.used, isFalse);
    expect(sessions.deleted, isEmpty);
  });

  testWidgets('the server cannot make a session: the question of D8, and the user chooses', (tester) async {
    sessions.failure = PairingSessionsFailure.serverTooOld;
    await pump(tester);
    await tester.tap(key('settings_file_level_accounts'));
    await tester.pumpAndSettle();
    await typeCode(tester, 'K7M2Q9XRTH');
    await until(tester, () => key('settings_light_own_sign_in_question').evaluate().isNotEmpty);
    expect(find.text(t.settings_light_own_sign_in_question), findsOneWidget);
    await tester.tap(find.text(t.cancel));
    await tester.pumpAndSettle();
    expect(built, isEmpty);
    expect(service.sent, isEmpty);

    await typeCode(tester, 'K7M2Q9XRTH');
    await until(tester, () => key('settings_light_own_sign_in_question').evaluate().isNotEmpty);
    await tester.tap(key('settings_light_own_sign_in_send'));
    await throughTheWarnings(tester);
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty);
    expect(built.last.ownSignIn, isTrue);
    expect(built.last.signedInBy, isNull, reason: 'the other device is not told it was signed in by this one');
    expect(children.state, isEmpty);
  });

  testWidgets('the server refuses to make a session: the question of D8 too', (tester) async {
    sessions.failure = PairingSessionsFailure.refused;
    await pump(tester);
    await tester.tap(key('settings_file_level_accounts'));
    await tester.pumpAndSettle();
    await typeCode(tester, 'K7M2Q9XRTH');
    await until(tester, () => key('settings_light_own_sign_in_question').evaluate().isNotEmpty);
    expect(key('settings_light_server_unreachable'), findsNothing);
    await tester.tap(find.text(t.cancel));
    await tester.pumpAndSettle();
    expect(built, isEmpty);
    expect(service.sent, isEmpty);
  });

  testWidgets('this device cannot reach its server: said so, no question of D8, nothing sent', (tester) async {
    sessions.failure = PairingSessionsFailure.phoneOffline;
    await pump(tester);
    await tester.tap(key('settings_file_level_accounts'));
    await tester.pumpAndSettle();
    await typeCode(tester, 'K7M2Q9XRTH');
    await until(tester, () => key('settings_light_server_unreachable').evaluate().isNotEmpty);
    expect(find.text(t.settings_light_server_unreachable), findsOneWidget);
    expect(key('settings_light_own_sign_in_question'), findsNothing);
    await tester.tap(find.text(t.ok));
    await tester.pumpAndSettle();
    expect(key('settings_light_server_unreachable'), findsNothing);
    expect(key('settings_light_own_sign_in_question'), findsNothing);
    expect(key('light_send_long_warning'), findsNothing);
    expect(key('light_send_sheet'), findsNothing);
    expect(built, isEmpty, reason: 'neither the own sign in nor any file');
    expect(service.sent, isEmpty);
    expect(children.state, isEmpty);
    expect(sessions.created, isEmpty);
  });

  test('in the flow, the sending of a file held in memory comes only after the sheet answered "send"', () {
    final flow = File('lib/presentation/widgets/light_send/light_send_flow.dart').readAsStringSync();
    final start = flow.indexOf('Future<LightSendOutcome?> sendData(');
    expect(start, greaterThan(0));
    final sheet = flow.indexOf('await showLightSendSheet(', start);
    final send = flow.indexOf('await service.sendData(', start);
    expect(sheet, greaterThan(start));
    expect(send, greaterThan(sheet));
    expect(flow.substring(sheet, send), contains('if (choice != LightSendChoice.send || !navigator.mounted) {'));
    // The export page reaches the light page through the flow only
    final widget = File('lib/presentation/widgets/settings_file/settings_light_send.dart').readAsStringSync();
    expect(widget, isNot(contains('lightSendServiceProvider')));
    expect(widget, isNot(contains('.sendData(')));
    expect(widget, contains('LightSendFlow.of(ref)'));
  });

  testWidgets('on an iPhone too, the page comes only through the warning and the sheet', (tester) async {
    await pump(tester, ios: true);
    await typeCode(tester, 'K7M2Q9XRTH');
    await throughTheWarnings(tester);
    expect(service.sent, isEmpty);
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty);
  });
}
