// The end of a restore by light (lot VQ6-SETTINGS-LIGHT) since an account restored from a settings file ends as a sign
// in ends (lot RESTORE-SESSION-SYNC, issue 32): the restore page opened with the code of the receive page, above the
// first restore page, and an account put in place: Continue asks for the photos permission once, however often it is
// tapped, also after "Sign in with my password", then the start screen takes the place of both restore pages. At the
// settings level, Done leaves both pages, and the sign in form follows only when the first one was opened from the
// welcome page.

import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/domain/services/device_permission.service.dart';
import 'package:immich_mobile/domain/services/feature_message.service.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/presentation/pages/settings_file/settings_file_import.page.dart';
import 'package:immich_mobile/providers/feature_message.provider.dart';
import 'package:immich_mobile/providers/gallery_permission.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/light_receive/light_receive.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_io.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_share_io.dart';
import 'package:immich_mobile/providers/settings_file/settings_light.provider.dart';
import 'package:immich_mobile/routing/router.dart';

const _code = 'K7M2Q9XRTH';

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
  _Service(this.report);

  final SettingsFileReport report;

  @override
  bool get isSignedIn => false;

  @override
  Future<SettingsFileReport> restore(SettingsFileContent content, SettingsFileRestoreMode mode) async => report;
}

/// The photos permission of a new device: none yet; the system's dialog held open until [dialog] completes
class _Permissions extends Fake implements DevicePermissionService {
  DevicePermissionStatus status = DevicePermissionStatus.denied;
  var requests = 0;
  Completer<void>? dialog;

  @override
  Future<DevicePermissionStatus> galleryStatus() async => status;

  @override
  Future<DevicePermissionStatus> requestGallery() async {
    requests++;
    await dialog?.future;
    return status = DevicePermissionStatus.granted;
  }
}

class _FeatureMessage extends Fake implements FeatureMessageService {
  var marked = 0;

  @override
  Future<void> markSeen() async => marked++;
}

const _accountRestored = SettingsFileReport(
  [SettingsFileReportItem(SettingsFileSection.account, 'https://photos.example.org', SettingsFileOutcome.restored)],
  accountRestored: true,
  signIn: SettingsFileSignIn(SettingsFileSignInResult.signedIn, name: 'Ana', email: 'ana@example.org'),
);

const _settingsRestored = SettingsFileReport([
  SettingsFileReportItem(SettingsFileSection.server, 'https://photos.example.org', SettingsFileOutcome.restored),
  SettingsFileReportItem(SettingsFileSection.settings, 'themeMode', SettingsFileOutcome.restored),
]);

/// A file sealed with the code as the other device seals it, at [level]; with accounts, the sign in a session the
/// other device made for this one (it names itself)
Future<String> _sealed(SettingsFileLevel level) => sealSettingsForLight(
  content: const SettingsFileContent(
    server: SettingsFileServer(url: 'https://photos.example.org', accessToken: 'child-token'),
    settings: {'themeMode': 'dark'},
    pairing: {'pairingSignedInBy': 'Office PC'},
  ),
  level: level,
  code: _code,
  origin: const SettingsFileOrigin(appVersion: '3.4.11', platform: 'windows'),
  createdAt: DateTime.utc(2026, 12, 26),
  kdf: SettingsFileKdf(salt: List.filled(16, 9), memoryKiB: 64, iterations: 1),
);

void main() {
  late _Permissions permissions;
  late _FeatureMessage featureMessage;
  late List<String> passwords;

  setUp(() {
    permissions = _Permissions();
    featureMessage = _FeatureMessage();
    passwords = [];
  });

  Finder key(String name) => find.byKey(Key(name));

  Future<void> until(WidgetTester tester, bool Function() condition) async {
    for (var i = 0; i < 150 && !condition(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(condition(), isTrue, reason: 'waited');
  }

  /// The first restore page (from the welcome page or not), then the restore page the receive page leaves its place
  /// to, opened with the code, the file restored: its report on the screen
  Future<void> restoredByLight(
    WidgetTester tester,
    SettingsFileLevel level,
    SettingsFileReport report, {
    bool fromWelcome = true,
  }) async {
    late String text;
    await tester.runAsync(() async => text = await _sealed(level));
    tester.view
      ..physicalSize = const Size(1200, 4000)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final router = RootStackRouter.build(
      routes: [
        AutoRoute(
          path: '/',
          initial: true,
          page: PageInfo(
            'HomeRoute',
            builder: (_) => Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  key: const Key('home'),
                  onPressed: () => openSettingsFileImport(context, fromWelcome: fromWelcome),
                  child: const Text('home'),
                ),
              ),
            ),
          ),
        ),
        AutoRoute(
          path: '/start',
          page: PageInfo(SplashScreenRoute.name, builder: (_) => const Scaffold(body: Text('the start screen'))),
        ),
        AutoRoute(
          path: '/login',
          page: PageInfo(LoginRoute.name, builder: (_) => const Scaffold(body: Text('the sign in form'))),
        ),
      ],
    );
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
            settingsFileServiceProvider.overrideWithValue(_Service(report)),
            settingsFileIoProvider.overrideWithValue(_Io()),
            settingsFileSharesProvider.overrideWithValue(const []),
            tvModeProvider.overrideWithValue(false),
            lightReceiveOfferedProvider.overrideWithValue(true),
            galleryPermissionServiceProvider.overrideWithValue(permissions),
            featureMessageServiceProvider.overrideWithValue(featureMessage),
            settingsLightOwnSignInProvider.overrideWithValue((password) async {
              passwords.add(password);
              return SettingsLightOwnSignInResult.signedIn;
            }),
          ],
          child: Builder(
            builder: (context) => MaterialApp.router(
              debugShowCheckedModeBanner: false,
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              routerConfig: router.config(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(key('home'));
    await tester.pumpAndSettle();
    expect(key('settings_file_receive_light'), findsOneWidget, reason: 'the first restore page');
    // As the receive page leaves its place to it: the restore page with the code, above the first one
    final navigator = Navigator.of(tester.element(key('settings_file_receive_light')));
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => SettingsFileImportPage(initialText: text, code: _code, fromWelcome: fromWelcome),
        ),
      ),
    );
    await tester.pump();
    await until(tester, () => key('settings_file_restore').evaluate().isNotEmpty);
    expect(key('settings_file_open_passphrase'), findsNothing, reason: 'opened with the code');
    // The page slides in from the side: tapped once it is in place, as a person does
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(key('settings_file_restore'));
    await until(tester, () => key('settings_file_finish').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('accounts by light: Continue tapped twice asks for the photos permission once, then the start screen', (
    tester,
  ) async {
    await restoredByLight(tester, SettingsFileLevel.accounts, _accountRestored);
    expect(key('settings_light_child_card'), findsOneWidget, reason: 'the sign in the other device made');
    permissions.dialog = Completer();
    await tester.tap(key('settings_file_finish'));
    await tester.pump();
    await tester.tap(key('settings_file_finish'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('the start screen'), findsNothing, reason: 'the dialog is still open');

    permissions.dialog!.complete();
    await tester.pumpAndSettle();
    expect(permissions.requests, 1);
    expect(featureMessage.marked, 1);
    expect(find.text('the start screen'), findsOneWidget);
    expect(find.byType(SettingsFileImportPage), findsNothing, reason: 'neither restore page is left');
  });

  testWidgets('accounts by light, then Sign in with my password: Continue still asks for the permission once', (
    tester,
  ) async {
    await restoredByLight(tester, SettingsFileLevel.accounts, _accountRestored);
    await tester.tap(key('settings_light_own_sign_in'));
    await tester.pumpAndSettle();
    await tester.enterText(key('settings_light_password'), 'right');
    await tester.tap(key('settings_light_password_continue'));
    await tester.pumpAndSettle();
    expect(passwords, ['right']);
    await tester.tap(key('settings_file_finish'));
    await tester.pumpAndSettle();
    expect(permissions.requests, 1);
    expect(featureMessage.marked, 1);
    expect(find.text('the start screen'), findsOneWidget);
    expect(find.byType(SettingsFileImportPage), findsNothing);
  });

  testWidgets('the settings level by light from the welcome page: Done leaves both pages, the sign in form follows', (
    tester,
  ) async {
    await restoredByLight(tester, SettingsFileLevel.settings, _settingsRestored);
    await tester.tap(key('settings_file_finish'));
    await tester.pumpAndSettle();
    expect(find.text('the sign in form'), findsOneWidget);
    expect(find.byType(SettingsFileImportPage), findsNothing);
    expect(permissions.requests, 0, reason: 'no account: the sign in form asks for it itself');
    expect(featureMessage.marked, 0);
  });

  testWidgets('the settings level by light from the settings: Done leaves both pages, and no sign in form', (
    tester,
  ) async {
    await restoredByLight(tester, SettingsFileLevel.settings, _settingsRestored, fromWelcome: false);
    await tester.tap(key('settings_file_finish'));
    await tester.pumpAndSettle();
    expect(find.text('the sign in form'), findsNothing);
    expect(find.byType(SettingsFileImportPage), findsNothing);
    expect(key('home'), findsOneWidget);
    expect(permissions.requests, 0);
  });
}
