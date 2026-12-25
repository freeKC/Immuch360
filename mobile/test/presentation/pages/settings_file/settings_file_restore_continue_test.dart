// After a settings file put an account in place, Continue ends the restore as a sign in ends (issue 32): the app asks
// for the photos permission when this install has none yet, so that the backup album chosen in the file can be read,
// and marks the message of the new release as seen, as completeSignIn does; then the start screen resumes the session
// (the websocket, the sync, the hashing and the backup, as at any start of the app).

import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/domain/services/device_permission.service.dart';
import 'package:immich_mobile/domain/services/feature_message.service.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/presentation/pages/settings_file/settings_file_import.page.dart';
import 'package:immich_mobile/providers/feature_message.provider.dart';
import 'package:immich_mobile/providers/gallery_permission.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_io.dart';
import 'package:immich_mobile/routing/router.dart';

const _origin = SettingsFileOrigin(appVersion: '3.4.10', build: '3034059', platform: 'android');

final _file = SettingsFile(
  origin: _origin,
  createdAt: DateTime.utc(2026, 12, 25, 13),
  level: SettingsFileLevel.settings,
  content: const SettingsFileContent(
    server: SettingsFileServer(url: 'https://photos.example.org', endpoint: 'https://photos.example.org/api'),
    settings: {'themeMode': 'dark'},
  ),
).encode();

const _accountLine = SettingsFileReportItem(
  SettingsFileSection.account,
  'https://photos.example.org',
  SettingsFileOutcome.restored,
);

class _FakeIo implements SettingsFileIo {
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

class _FakeService extends Fake implements SettingsFileService {
  _FakeService(this.report);

  final SettingsFileReport report;

  @override
  bool get isSignedIn => false;

  @override
  Future<SettingsFileReport> restore(SettingsFileContent content, SettingsFileRestoreMode mode) async => report;
}

/// The photos permission of the device: its status, and the requests that would show the system's dialog
class _FakePermissions extends Fake implements DevicePermissionService {
  _FakePermissions(this.status);

  DevicePermissionStatus status;
  var requests = 0;

  /// Holds the system's dialog open until it completes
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

class _FakeFeatureMessage extends Fake implements FeatureMessageService {
  var marked = 0;

  /// The setting cannot be written (a storage error)
  var fails = false;

  @override
  Future<void> markSeen() async {
    if (fails) {
      throw PlatformException(code: 'unavailable');
    }
    marked++;
  }
}

void main() {
  late _FakePermissions permissions;
  late _FakeFeatureMessage featureMessage;

  Future<void> restoreAndContinue(
    WidgetTester tester,
    SettingsFileReport report, {
    int taps = 1,
    bool settle = true,
  }) async {
    tester.view
      ..physicalSize = const Size(1200, 4000)
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final router = RootStackRouter.build(
      routes: [
        AutoRoute(
          path: '/',
          initial: true,
          page: PageInfo('RestoreRoute', builder: (_) => SettingsFileImportPage(initialText: _file, fromWelcome: true)),
        ),
        AutoRoute(
          path: '/start',
          page: PageInfo(SplashScreenRoute.name, builder: (_) => const Scaffold(body: Text('the start screen'))),
        ),
        AutoRoute(
          path: '/login',
          page: PageInfo(LoginRoute.name, builder: (_) => const Scaffold(body: Text('the sign in form'))),
        ),
        AutoRoute(
          path: '/welcome',
          page: PageInfo(WelcomeRoute.name, builder: (_) => const Scaffold(body: Text('the welcome page'))),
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
            settingsFileServiceProvider.overrideWithValue(_FakeService(report)),
            settingsFileIoProvider.overrideWithValue(_FakeIo()),
            tvModeProvider.overrideWithValue(false),
            galleryPermissionServiceProvider.overrideWithValue(permissions),
            featureMessageServiceProvider.overrideWithValue(featureMessage),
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
    await tester.tap(find.byKey(const Key('settings_file_restore')));
    await tester.pumpAndSettle();
    for (var tap = 0; tap < taps; tap++) {
      await tester.tap(find.byKey(const Key('settings_file_finish')), warnIfMissed: false);
      await tester.pump();
    }
    if (settle) {
      await tester.pumpAndSettle();
    }
  }

  setUp(() {
    permissions = _FakePermissions(DevicePermissionStatus.denied);
    featureMessage = _FakeFeatureMessage();
  });

  const signedIn = SettingsFileReport(
    [_accountLine],
    accountRestored: true,
    signIn: SettingsFileSignIn(SettingsFileSignInResult.signedIn, name: 'Alice', email: 'alice@example.org'),
  );

  testWidgets('a new install: Continue asks for the photos permission, then opens the start screen', (tester) async {
    await restoreAndContinue(tester, signedIn);

    expect(permissions.requests, 1);
    expect(featureMessage.marked, 1, reason: 'as a sign in does');
    expect(find.text('the start screen'), findsOneWidget);
  });

  testWidgets('an install that has the permission already is not asked again', (tester) async {
    for (final status in [DevicePermissionStatus.granted, DevicePermissionStatus.limited]) {
      permissions = _FakePermissions(status);
      await restoreAndContinue(tester, signedIn);

      expect(permissions.requests, 0, reason: '$status');
      expect(find.text('the start screen'), findsOneWidget);
    }
  });

  testWidgets('a second tap on Continue while the dialog is open asks nothing more', (tester) async {
    permissions.dialog = Completer();
    // The dialog open: the page waits (its progress turns), so the frames do not settle
    await restoreAndContinue(tester, signedIn, taps: 2, settle: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('the start screen'), findsNothing, reason: 'the dialog is still open');

    permissions.dialog!.complete();
    await tester.pumpAndSettle();

    expect(permissions.requests, 1);
    expect(featureMessage.marked, 1);
    expect(find.text('the start screen'), findsOneWidget);
  });

  testWidgets('a step of the end of the sign in that fails: the start screen opens all the same', (tester) async {
    featureMessage.fails = true;
    await restoreAndContinue(tester, signedIn);

    expect(permissions.requests, 1);
    expect(find.text('the start screen'), findsOneWidget);
  });

  testWidgets('a server that did not answer: the account is kept, the permission asked all the same', (tester) async {
    await restoreAndContinue(
      tester,
      const SettingsFileReport(
        [_accountLine],
        accountRestored: true,
        signIn: SettingsFileSignIn(SettingsFileSignInResult.unreachable),
      ),
    );

    expect(permissions.requests, 1);
    expect(find.text('the start screen'), findsOneWidget);
  });

  testWidgets('a refused session: the sign in form, which asks for the permission itself', (tester) async {
    await restoreAndContinue(
      tester,
      const SettingsFileReport([
        SettingsFileReportItem(SettingsFileSection.server, 'https://photos.example.org', SettingsFileOutcome.restored),
      ], signIn: SettingsFileSignIn(SettingsFileSignInResult.refused)),
    );

    expect(permissions.requests, 0);
    expect(featureMessage.marked, 0);
    expect(find.text('the sign in form'), findsOneWidget);
  });

  testWidgets('no account in the file: Done, and nothing asked', (tester) async {
    await restoreAndContinue(
      tester,
      const SettingsFileReport([
        SettingsFileReportItem(SettingsFileSection.settings, '1', SettingsFileOutcome.restored),
      ]),
    );

    expect(permissions.requests, 0);
    expect(featureMessage.marked, 0);
  });
}
