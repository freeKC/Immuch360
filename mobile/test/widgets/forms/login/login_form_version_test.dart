// The version warning of the sign in page, in English and in French. Immuch360 keeps the version name of the Immich
// line it comes from (3.4.x) and is proven against Immich 4.0 (lot IMMICH-4-READY): a 4.x server shows no warning, a
// server of a major the app does not know yet (5.x) or a server really too old (1.x) still does. The warning never
// stops the sign in: the email, the password and the button stay under it.

import 'package:auto_route/auto_route.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/models/server_info/server_config.model.dart';
import 'package:immich_mobile/models/server_info/server_features.model.dart';
import 'package:immich_mobile/models/server_info/server_version.model.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/infrastructure/local_session.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/widgets/forms/login/login_form.dart';
import 'package:immich_ui/immich_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../providers/infrastructure/local_session.fake.dart';
import '../../../service.mocks.dart';
import '../../../unit/presentation/presentation_context.dart';

/// Takes any address as a server
class _Auth extends AuthNotifier {
  _Auth(Ref ref)
    : super(
        MockAuthService(),
        MockApiService(),
        MockUserService(),
        MockSecureStorageService(),
        MockWidgetService(),
        ref,
      );

  @override
  Future<String> validateServerUrl(String url) async => url;
}

const _appTooOld =
    'Your mobile app version is not compatible with the server! Please update your mobile app to the latest version.';
const _serverTooOld =
    'Your server version is not compatible with the mobile app! Please update your server to the latest version.';

void main() {
  late PresentationContext context;

  setUp(() async {
    context = await PresentationContext.create();
    // The version of the app in the stores today
    PackageInfo.setMockInitialValues(
      appName: 'Immuch360',
      packageName: 'app.alextran.immich',
      version: '3.4.8',
      buildNumber: '3030053',
      buildSignature: '',
    );
    when(() => context.service.serverInfo.refreshSupportedFileExtensions()).thenAnswer((_) async {});
    when(
      () => context.service.serverInfo.getServerFeatures(),
    ).thenAnswer((_) async => const ServerFeatures(map: true, trash: true, oauthEnabled: false, passwordLogin: true));
    when(() => context.service.serverInfo.getServerConfig()).thenAnswer(
      (_) async => const ServerConfig(
        trashDays: 30,
        oauthButtonText: '',
        externalDomain: '',
        mapDarkStyleUrl: '',
        mapLightStyleUrl: '',
      ),
    );
  });

  tearDown(() async {
    await context.dispose();
  });

  /// The sign in page in [locale], past the server step, on a server of [version]
  Future<void> signInPageOn(WidgetTester tester, ServerVersion version, {required Locale locale}) async {
    when(() => context.service.serverInfo.getServerVersion()).thenAnswer((_) async => version);
    // A new form for each server, not the one of the previous server kept by the same tree
    await tester.pumpWidget(const SizedBox());
    final router = RootStackRouter.build(
      routes: [
        AutoRoute(
          path: '/',
          initial: true,
          page: PageInfo(LoginRoute.name, builder: (_) => Scaffold(body: LoginForm())),
        ),
      ],
    );
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: locales.values.toList(),
        path: translationsPath,
        startLocale: locale,
        fallbackLocale: locales.values.first,
        saveLocale: false,
        useFallbackTranslations: true,
        assetLoader: const CodegenLoader(),
        child: ProviderScope(
          overrides: [
            ...context.overrides,
            localSessionProvider.overrideWith(FakeLocalSessionNotifier.new),
            authProvider.overrideWith(_Auth.new),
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

    await tester.enterText(find.byType(TextFormField).first, 'https://photos.example.org');
    await tester.tap(find.byIcon(Icons.arrow_forward_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(ImmichEmailInput), findsOneWidget, reason: 'the credentials step');
  }

  final warningIcon = find.byIcon(Icons.warning_amber_rounded);

  for (final (locale, email, login) in const [
    (Locale('en'), 'Email', 'Login'),
    (Locale('fr'), 'Courriel', 'Connexion'),
  ]) {
    group('in ${locale.languageCode}', () {
      testWidgets('app 3.4.8 on Immich 4.0.0-rc.3, 4.0.0 and 4.2.1: no warning', (tester) async {
        for (final version in const [
          ServerVersion(major: 4, minor: 0, patch: 0, prerelease: 3),
          ServerVersion(major: 4, minor: 0, patch: 0),
          ServerVersion(major: 4, minor: 2, patch: 1),
        ]) {
          await signInPageOn(tester, version, locale: locale);
          expect(find.text(email), findsWidgets, reason: 'the page in ${locale.languageCode}');
          expect(warningIcon, findsNothing, reason: '$version');
          expect(find.text(_appTooOld), findsNothing, reason: '$version');
        }
      });

      testWidgets('app 3.4.8 on Immich 3.4.3: no warning, as before', (tester) async {
        await signInPageOn(tester, const ServerVersion(major: 3, minor: 4, patch: 3), locale: locale);
        expect(warningIcon, findsNothing);
      });

      testWidgets('app 3.4.8 on Immich 5.0.0, a major it does not know: the warning, and the sign in under it', (
        tester,
      ) async {
        await signInPageOn(tester, const ServerVersion(major: 5, minor: 0, patch: 0), locale: locale);
        expect(warningIcon, findsOneWidget);
        expect(find.text(_appTooOld), findsOneWidget);
        expect(find.byType(ImmichEmailInput), findsOneWidget);
        expect(find.byType(ImmichPasswordInput), findsOneWidget);
        expect(find.text(login), findsWidgets, reason: 'the sign in button stays');
      });

      testWidgets('app 3.4.8 on Immich 1.135.3, really too old: the server warning', (tester) async {
        await signInPageOn(tester, const ServerVersion(major: 1, minor: 135, patch: 3), locale: locale);
        expect(find.text(_serverTooOld), findsOneWidget);
      });
    });
  }
}
