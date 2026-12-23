// Receive by light in settings mode (lot VQ6-SETTINGS-LIGHT; plan of 17 December 2026, D8, D10, D21): the code shown
// large until the camera reads something of a signal; the file received never lands, it is read into memory and its
// session deleted; a file sealed with the code opens the restore page, given the code (never the passphrase prompt),
// whose preview reads the level from the content; another code, a clear file or a file too large for settings are
// refused, the code shown again and kept for a new try.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_choices.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_session.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immich_mobile/presentation/pages/light_receive/light_receive.page.dart';
import 'package:immich_mobile/presentation/pages/settings_file/settings_file_import.page.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/light_receive/light_receive.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_io.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_share_io.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';
import 'package:path/path.dart' as p;

import '../widget_tester_extensions.dart';
import 'light_receive_session_test.dart' show FakeCamera, FakeReceiver, FakeStore;

class _Landing implements LightLandingTarget {
  final landed = <String>[];

  @override
  Future<LightLanded> land(File file, {required String name, required LightReceivedType type}) async {
    landed.add(name);
    return LightLanded(status: LightLandStatus.landed, name: name, path: '/storage/emulated/0/Download/$name');
  }
}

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

class _Service extends Fake implements SettingsFileService {
  @override
  bool get isSignedIn => false;
}

const _code = 'K7M2Q9XRTH';

const _content = SettingsFileContent(
  server: SettingsFileServer(url: 'https://photos.example.org', accessToken: 'child-token'),
  settings: {'themeMode': 'dark'},
  sourceSecrets: {'a1': SettingsFileSourceSecrets(password: 'smb-pass')},
  sources: [
    {'id': 'a1', 'type': 'smb', 'name': 'NAS photos', 'host': '192.168.1.10'},
  ],
);

Future<String> _sealed(SettingsFileLevel level, String code) => sealSettingsForLight(
  content: _content,
  level: level,
  code: code,
  origin: const SettingsFileOrigin(appVersion: '3.4.11', platform: 'windows'),
  createdAt: DateTime.utc(2026, 12, 24),
  kdf: SettingsFileKdf(salt: List.filled(16, 5), memoryKiB: 64, iterations: 1),
);

void main() {
  late Directory temp;
  late FakeReceiver receiver;
  late FakeStore store;
  late _Landing landing;
  final t = StaticTranslations.instance;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('light-receive-settings-test');
    receiver = FakeReceiver(Directory(p.join(temp.path, 'store')));
    store = FakeStore(receiver);
    landing = _Landing();
  });

  tearDown(() => temp.deleteSync(recursive: true));

  LightOffer offerOf(String name, int size) => LightOffer(
    sessionId: Uint8List.fromList(List.generate(32, (i) => i + 1)),
    fileSha256: Uint8List(32),
    fileSize: size,
    chunkCount: 1,
    name: name,
    resumable: false,
  );

  List<Override> overrides({bool offered = true}) => [
    lightReceiveSessionProvider.overrideWithValue(
      () async => LightReceiveSession(
        store: store,
        camera: FakeCamera(),
        landing: landing,
        storeRoot: p.join(temp.path, 'store'),
        freeBytes: (_) async => 64 << 30,
        tick: const Duration(milliseconds: 100),
      ),
    ),
    lightReceiveChoicesProvider.overrideWithValue(
      LightReceiveChoices(() async => File(p.join(temp.path, 'light_receive.json'))),
    ),
    lightReceiveBackupTakesAlbumProvider.overrideWithValue(false),
    lightReceiveOfferedProvider.overrideWithValue(offered),
    settingsFileIoProvider.overrideWithValue(_Io()),
    settingsFileServiceProvider.overrideWithValue(_Service()),
    settingsFileSharesProvider.overrideWithValue(const []),
    tvModeProvider.overrideWithValue(false),
  ];

  Finder key(String name) => find.byKey(Key(name));

  Future<void> until(WidgetTester tester, bool Function() condition) async {
    for (var i = 0; i < 100 && !condition(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(condition(), isTrue, reason: 'waited');
  }

  Future<void> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpConsumerWidget(const LightReceivePage(settings: true, code: _code), overrides: overrides());
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> receive(WidgetTester tester, String text) async {
    final bytes = Uint8List.fromList(utf8.encode(text));
    receiver
      ..offer = offerOf('immuch360-settings-2026-12-24.json', bytes.length)
      ..content = bytes
      ..symbols = 40;
    await until(tester, () => key('light_receive_receive').evaluate().isNotEmpty);
    await tester.tap(key('light_receive_receive'));
    await tester.pump(const Duration(milliseconds: 300));
    receiver
      ..verified = bytes.length
      ..complete = true;
  }

  testWidgets('the code shows large until the camera reads something, then it is hidden', (tester) async {
    await pumpPage(tester);
    expect(key('settings_light_code_card'), findsOneWidget);
    expect(find.text('K7M2Q 9XRTH'), findsOneWidget);
    expect(find.text(t.settings_light_receive_code_help), findsOneWidget);
    expect(find.text(t.settings_light_receive_help), findsOneWidget);
    expect(find.text(t.light_receive_album_help), findsNothing);
    receiver.symbols = 3;
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('K7M2Q 9XRTH'), findsNothing);
    expect(key('settings_light_code_hidden'), findsOneWidget);
  });

  testWidgets('a page without a code of its own makes a new one, of the pairing alphabet', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpConsumerWidget(const LightReceivePage(settings: true), overrides: overrides());
    await tester.pump(const Duration(milliseconds: 300));
    final shown = tester.widget<Text>(key('settings_light_receive_code')).data!;
    expect(normalizeSettingsLightCode(shown), isNotNull);
  });

  testWidgets('sealed with the code: nothing lands, the session goes, and the restore page opens with the code', (
    tester,
  ) async {
    late String text;
    await tester.runAsync(() async => text = await _sealed(SettingsFileLevel.settings, _code));
    await pumpPage(tester);
    await receive(tester, text);
    await until(tester, () => find.byType(SettingsFileImportPage).evaluate().isNotEmpty);
    final page = tester.widget<SettingsFileImportPage>(find.byType(SettingsFileImportPage));
    expect(page.code, _code);
    expect(page.initialText, text);
    expect(landing.landed, isEmpty, reason: 'a settings file received by light never lands');
    expect(store.deleted, hasLength(1));
    expect(Directory(p.join(temp.path, 'store', 'sessions')).listSync(recursive: true).whereType<File>(), isEmpty);
    // The preview, without any passphrase asked, and the level read from the content
    await until(tester, () => key('settings_file_preview_level').evaluate().isNotEmpty);
    expect(key('settings_file_open_passphrase'), findsNothing);
    expect(tester.widget<Text>(key('settings_file_preview_level')).data, t.settings_file_level_settings);
    expect(find.text('NAS photos'), findsOneWidget);
  });

  testWidgets('the accounts level: the preview says accounts, read from the content', (tester) async {
    late String text;
    await tester.runAsync(() async => text = await _sealed(SettingsFileLevel.accounts, _code));
    await pumpPage(tester);
    await receive(tester, text);
    await until(tester, () => key('settings_file_preview_level').evaluate().isNotEmpty);
    expect(tester.widget<Text>(key('settings_file_preview_level')).data, t.settings_file_level_accounts);
  });

  testWidgets('another code: refused, the code shown again and kept for a new try', (tester) async {
    late String text;
    await tester.runAsync(() async => text = await _sealed(SettingsFileLevel.accounts, 'ABCDEFGHJK'));
    await pumpPage(tester);
    await receive(tester, text);
    await until(tester, () => key('settings_light_error').evaluate().isNotEmpty);
    expect(find.text(t.settings_light_wrong_code), findsOneWidget);
    expect(find.text('K7M2Q 9XRTH'), findsOneWidget);
    expect(find.byType(SettingsFileImportPage), findsNothing);
    expect(landing.landed, isEmpty);
    await tester.tap(key('settings_light_again'));
    await tester.pumpAndSettle();
    final again = tester.widget<LightReceivePage>(find.byType(LightReceivePage));
    expect(again.settings, isTrue);
    expect(again.code, _code);
  });

  testWidgets('a clear settings file is refused, never opened', (tester) async {
    final clear = SettingsFile(
      origin: const SettingsFileOrigin(appVersion: '3.4.11'),
      createdAt: DateTime.utc(2026, 12, 24),
      level: SettingsFileLevel.settings,
      content: _content.withoutSecrets(),
    ).encode();
    await pumpPage(tester);
    await receive(tester, clear);
    await until(tester, () => key('settings_light_error').evaluate().isNotEmpty);
    expect(find.text(t.settings_light_clear_file), findsOneWidget);
    expect(find.byType(SettingsFileImportPage), findsNothing);
    expect(landing.landed, isEmpty);
  });

  testWidgets('an offer larger than a settings file can be is refused before Receive', (tester) async {
    await pumpPage(tester);
    receiver
      ..offer = offerOf('film.mp4', 40 << 20)
      ..symbols = 10;
    await until(tester, () => key('light_receive_block').evaluate().isNotEmpty);
    expect(find.text(t.settings_light_offer_not_settings(fileSize: '40.0 MiB')), findsOneWidget);
    expect(tester.widget<FilledButton>(key('light_receive_receive')).onPressed, isNull);
  });

  testWidgets('the restore page offers Receive by light where it is offered, and opens the settings mode', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpConsumerWidget(const SettingsFileImportPage(fromWelcome: true), overrides: overrides());
    expect(key('settings_file_receive_light'), findsOneWidget);
    expect(key('settings_file_choose'), findsOneWidget, reason: 'Choose a file stays');
    await tester.tap(key('settings_file_receive_light'));
    await tester.pumpAndSettle();
    final page = tester.widget<LightReceivePage>(find.byType(LightReceivePage));
    expect(page.settings, isTrue);
    expect(page.fromWelcome, isTrue);
    expect(key('settings_light_code_card'), findsOneWidget);
  });

  testWidgets('without Receive by light, the restore page is as it was', (tester) async {
    await tester.pumpConsumerWidget(const SettingsFileImportPage(), overrides: overrides(offered: false));
    expect(key('settings_file_receive_light'), findsNothing);
    expect(key('settings_file_choose'), findsOneWidget);
  });
}
