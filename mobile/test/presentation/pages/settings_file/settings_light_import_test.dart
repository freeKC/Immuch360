// After a restore by light (lot VQ6-SETTINGS-LIGHT; plan of 17 December 2026, D20): when the sign in is a session the
// other device made for this one (it named itself as the device that signed this one in), the report says once that
// signing out there signs this device out too, with "Sign in with my password", which gives this device a session of
// its own; never for a file opened from another app, nor when the other device sent its own sign in. On the sender,
// the Sign out dialog names the devices it passed its settings to by light.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/pages/settings_file/settings_file_import.page.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/light_receive/light_receive.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_io.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_share_io.dart';
import 'package:immich_mobile/providers/settings_file/settings_light.provider.dart';
import 'package:immich_mobile/widgets/common/app_bar_dialog/app_bar_dialog.dart';

import '../../../widget_tester_extensions.dart';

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
  _Service({this.account = true});

  final bool account;
  final restored = <SettingsFileContent>[];

  @override
  bool get isSignedIn => false;

  @override
  Future<SettingsFileReport> restore(SettingsFileContent content, SettingsFileRestoreMode mode) async {
    restored.add(content);
    if (!account) {
      return const SettingsFileReport([
        SettingsFileReportItem(SettingsFileSection.settings, 'themeMode', SettingsFileOutcome.restored),
      ], accountRestored: false);
    }
    return const SettingsFileReport(
      [SettingsFileReportItem(SettingsFileSection.account, 'https://photos.example.org', SettingsFileOutcome.restored)],
      accountRestored: true,
      signIn: SettingsFileSignIn(SettingsFileSignInResult.signedIn, name: 'Ana', email: 'ana@example.org'),
    );
  }
}

const _code = 'K7M2Q9XRTH';

SettingsFileContent _content({bool signedInBy = true}) => SettingsFileContent(
  server: const SettingsFileServer(url: 'https://photos.example.org', accessToken: 'child-token'),
  pairing: {if (signedInBy) 'pairingSignedInBy': 'Office PC'},
);

Future<String> _sealed(SettingsFileContent content, String passphrase) => sealSettingsForLight(
  content: content,
  level: SettingsFileLevel.accounts,
  code: passphrase,
  origin: const SettingsFileOrigin(appVersion: '3.4.11', platform: 'windows'),
  createdAt: DateTime.utc(2026, 12, 24),
  kdf: SettingsFileKdf(salt: List.filled(16, 9), memoryKiB: 64, iterations: 1),
);

void main() {
  final t = StaticTranslations.instance;
  late List<String> passwords;
  late SettingsLightOwnSignInResult answer;

  setUp(() {
    passwords = [];
    answer = SettingsLightOwnSignInResult.signedIn;
  });

  Finder key(String name) => find.byKey(Key(name));

  Future<void> until(WidgetTester tester, bool Function() condition) async {
    for (var i = 0; i < 100 && !condition(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(condition(), isTrue, reason: 'waited');
  }

  Future<void> restoreBy(WidgetTester tester, String text, {String? code}) async {
    tester.view
      ..physicalSize = const Size(1200, 4000)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpConsumerWidget(
      SettingsFileImportPage(initialText: text, code: code),
      overrides: [
        settingsFileServiceProvider.overrideWithValue(_Service()),
        settingsFileIoProvider.overrideWithValue(_Io()),
        settingsFileSharesProvider.overrideWithValue(const []),
        tvModeProvider.overrideWithValue(false),
        lightReceiveOfferedProvider.overrideWithValue(true),
        settingsLightOwnSignInProvider.overrideWithValue((password) async {
          passwords.add(password);
          return answer;
        }),
      ],
      // The file opens in an isolate while its spinner turns
      settle: false,
    );
    await tester.pump();
    if (code == null) {
      await tester.enterText(key('settings_file_open_passphrase'), _code);
      await tester.tap(key('settings_file_open'));
    }
    await until(tester, () => key('settings_file_restore').evaluate().isNotEmpty);
    await tester.tap(key('settings_file_restore'));
    await until(tester, () => key('settings_file_finish').evaluate().isNotEmpty);
  }

  testWidgets('a sign in made for this device by light: the card once, then a sign in of its own', (tester) async {
    late String text;
    await tester.runAsync(() async => text = await _sealed(_content(), _code));
    await restoreBy(tester, text, code: _code);
    expect(key('settings_light_child_card'), findsOneWidget);
    expect(find.text(t.settings_light_child_card), findsOneWidget);
    await tester.tap(key('settings_light_own_sign_in'));
    await tester.pumpAndSettle();
    await tester.enterText(key('settings_light_password'), 'wrong');
    answer = SettingsLightOwnSignInResult.wrongPassword;
    await tester.tap(key('settings_light_password_continue'));
    await tester.pumpAndSettle();
    expect(find.text(t.pairing_web_bad_credentials), findsOneWidget);
    answer = SettingsLightOwnSignInResult.signedIn;
    await tester.tap(key('settings_light_own_sign_in'));
    await tester.pumpAndSettle();
    await tester.enterText(key('settings_light_password'), 'right');
    await tester.tap(key('settings_light_password_continue'));
    await tester.pumpAndSettle();
    expect(passwords, ['wrong', 'right']);
    expect(find.text(t.settings_light_own_sign_in_done), findsOneWidget);
    expect(key('settings_light_own_sign_in'), findsNothing);
  });

  testWidgets('the same content in a file opened from another app: no card', (tester) async {
    late String text;
    await tester.runAsync(() async => text = await _sealed(_content(), _code));
    await restoreBy(tester, text);
    expect(key('settings_light_child_card'), findsNothing);
  });

  testWidgets('by light with the other device own sign in (it did not name itself): no card', (tester) async {
    late String text;
    await tester.runAsync(() async => text = await _sealed(_content(signedInBy: false), _code));
    await restoreBy(tester, text, code: _code);
    expect(key('settings_light_child_card'), findsNothing);
  });

  testWidgets('the settings level by light: Done leaves the restore pages, not back to the first one', (tester) async {
    late String text;
    await tester.runAsync(
      () async => text = await sealSettingsForLight(
        content: const SettingsFileContent(settings: {'themeMode': 'dark'}),
        level: SettingsFileLevel.settings,
        code: _code,
        origin: const SettingsFileOrigin(appVersion: '3.4.11', platform: 'windows'),
        createdAt: DateTime.utc(2026, 12, 24),
        kdf: SettingsFileKdf(salt: List.filled(16, 9), memoryKiB: 64, iterations: 1),
      ),
    );
    tester.view
      ..physicalSize = const Size(1200, 4000)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpConsumerWidget(
      Builder(
        builder: (context) => TextButton(
          key: const Key('home'),
          onPressed: () => openSettingsFileImport(context),
          child: const Text('home'),
        ),
      ),
      overrides: [
        settingsFileServiceProvider.overrideWithValue(_Service(account: false)),
        settingsFileIoProvider.overrideWithValue(_Io()),
        settingsFileSharesProvider.overrideWithValue(const []),
        tvModeProvider.overrideWithValue(false),
        lightReceiveOfferedProvider.overrideWithValue(true),
      ],
    );
    // The first restore page, then, as the receive page leaves its place to it, the restore page with the code
    await tester.tap(key('home'));
    await tester.pumpAndSettle();
    expect(key('settings_file_receive_light'), findsOneWidget);
    final navigator = Navigator.of(tester.element(key('settings_file_receive_light')));
    final page = SettingsFileImportPage(initialText: text, code: _code);
    unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => page)));
    await tester.pump();
    await until(tester, () => key('settings_file_restore').evaluate().isNotEmpty);
    // The page slides in from the side: tapped once it is in place, as a person does
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(key('settings_file_restore'));
    await until(tester, () => key('settings_file_finish').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(key('settings_file_finish'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsFileImportPage), findsNothing);
    expect(key('home'), findsOneWidget);
  });

  testWidgets('a file opened by hand: Done goes back one page, as before', (tester) async {
    late String text;
    await tester.runAsync(() async => text = await _sealed(_content(), _code));
    tester.view
      ..physicalSize = const Size(1200, 4000)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpConsumerWidget(
      Builder(
        builder: (context) => TextButton(
          key: const Key('home'),
          onPressed: () => openSettingsFileImport(context),
          child: const Text('home'),
        ),
      ),
      overrides: [
        settingsFileServiceProvider.overrideWithValue(_Service(account: false)),
        settingsFileIoProvider.overrideWithValue(_Io()),
        settingsFileSharesProvider.overrideWithValue(const []),
        tvModeProvider.overrideWithValue(false),
        lightReceiveOfferedProvider.overrideWithValue(true),
      ],
    );
    await tester.tap(key('home'));
    await tester.pumpAndSettle();
    final navigator = Navigator.of(tester.element(key('settings_file_receive_light')));
    final page = SettingsFileImportPage(initialText: text);
    unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => page)));
    await tester.pump();
    await until(tester, () => key('settings_file_open_passphrase').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.enterText(key('settings_file_open_passphrase'), _code);
    await tester.tap(key('settings_file_open'));
    await until(tester, () => key('settings_file_restore').evaluate().isNotEmpty);
    // The page slides in from the side: tapped once it is in place, as a person does
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(key('settings_file_restore'));
    await until(tester, () => key('settings_file_finish').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(key('settings_file_finish'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsFileImportPage), findsOneWidget, reason: 'the first restore page stays');
  });

  test('the Sign out dialog names the devices passed the settings by light, and the screens, as before', () {
    expect(appBarSignOutContent(t, paired: 0, byLight: 0), t.app_bar_signout_dialog_content);
    expect(
      appBarSignOutContent(t, paired: 1, byLight: 0),
      '${t.app_bar_signout_dialog_content}\n\n${t.pairing_signout_warning(count: 1)}',
    );
    expect(
      appBarSignOutContent(t, paired: 0, byLight: 2),
      '${t.app_bar_signout_dialog_content}\n\n${t.settings_light_signout_warning(count: 2)}',
    );
    expect(appBarSignOutContent(t, paired: 2, byLight: 1), contains(t.settings_light_signout_warning(count: 1)));
    expect(t.settings_light_signout_warning(count: 1), isNot(t.settings_light_signout_warning(count: 2)));
  });

  test('the name of the sending device travels sealed, never in clear', () async {
    final text = await _sealed(_content(), _code);
    expect(text, isNot(contains('pairingSignedInBy')));
    expect(text, isNot(contains('Office PC')));
  });
}
