// The line under the backup page's "Sync failed. Cannot process backup.": the step that stopped the remote sync in
// plain words, in English and in French, and the way to the Logs page (issue 32: the red sentence alone said nothing
// the user could act on).

import 'package:auto_route/auto_route.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/domain/models/remote_sync_failure.model.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/providers/remote_sync_failure.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/widgets/backup/remote_sync_failure_notice.dart';

const _metadata = RemoteSyncFailure(
  step: RemoteSyncStep.write,
  cause: RemoteSyncCause.unreadable,
  dataType: 'AssetMetadataV1',
  errorType: '_TypeError',
);
const _badGateway = RemoteSyncFailure(step: RemoteSyncStep.stream, cause: RemoteSyncCause.http, httpStatus: 502);
const _cut = RemoteSyncFailure(step: RemoteSyncStep.stream, cause: RemoteSyncCause.connection);
const _unknownType = RemoteSyncFailure(
  step: RemoteSyncStep.read,
  cause: RemoteSyncCause.unreadable,
  dataType: 'AlbumV9',
);
const _foreignKey = RemoteSyncFailure(
  step: RemoteSyncStep.write,
  cause: RemoteSyncCause.database,
  dataType: 'AssetExifV1',
);
const _version = RemoteSyncFailure(step: RemoteSyncStep.serverVersion, cause: RemoteSyncCause.http, httpStatus: 401);
const _unreachable = RemoteSyncFailure(step: RemoteSyncStep.serverVersion, cause: RemoteSyncCause.connection);
const _resetCut = RemoteSyncFailure(step: RemoteSyncStep.resetProgress, cause: RemoteSyncCause.connection);
const _finishDatabase = RemoteSyncFailure(step: RemoteSyncStep.finish, cause: RemoteSyncCause.database);

final _texts = {
  'en': {
    _metadata:
        'The sync stopped while saving data from the server on this device: photo metadata. A value did not have the '
        'form the app expects.',
    _badGateway: 'The sync stopped while receiving the changes from the server. The server answered with error 502.',
    _cut: 'The sync stopped while receiving the changes from the server. The connection to the server was lost.',
    _unknownType: 'The sync stopped on data from the server that the app could not read: albums.',
    _foreignKey:
        'The sync stopped while saving data from the server on this device: photo details. The app\'s database '
        'refused to save the data.',
    _version: 'The sync stopped while asking the server for its version. The server answered with error 401.',
    _unreachable: 'The sync stopped while asking the server for its version. The app could not reach the server.',
    _resetCut:
        'The sync stopped while asking the server to send some data again. The connection to the server was lost.',
    _finishDatabase: 'The sync stopped while finishing on this device. The app\'s database refused to save the data.',
  },
  'fr': {
    _metadata:
        'La synchronisation s\'est arrêtée en enregistrant sur cet appareil des données du serveur : métadonnées des '
        'photos. Une valeur n\'avait pas la forme attendue par l\'application.',
    _badGateway:
        'La synchronisation s\'est arrêtée en recevant les changements du serveur. Le serveur a répondu par l\'erreur '
        '502.',
    _cut:
        'La synchronisation s\'est arrêtée en recevant les changements du serveur. La connexion au serveur a été '
        'perdue.',
    _unknownType:
        'La synchronisation s\'est arrêtée sur des données du serveur que l\'application n\'a pas pu lire : albums.',
    _foreignKey:
        'La synchronisation s\'est arrêtée en enregistrant sur cet appareil des données du serveur : détails des '
        'photos. La base de données de l\'application a refusé d\'enregistrer les données.',
    _version:
        'La synchronisation s\'est arrêtée en demandant sa version au serveur. Le serveur a répondu par l\'erreur 401.',
    _unreachable:
        'La synchronisation s\'est arrêtée en demandant sa version au serveur. L\'application n\'a pas pu joindre le '
        'serveur.',
    _resetCut:
        'La synchronisation s\'est arrêtée en demandant au serveur de renvoyer certaines données. La connexion au '
        'serveur a été perdue.',
    _finishDatabase:
        'La synchronisation s\'est arrêtée alors qu\'elle se terminait sur cet appareil. La base de données de '
        'l\'application a refusé d\'enregistrer les données.',
  },
};

const _openLogs = {'en': 'Open the logs', 'fr': 'Ouvrir les journaux'};

void main() {
  Future<void> pumpNotice(WidgetTester tester, RemoteSyncFailure? failure, {required Locale locale}) async {
    await tester.pumpWidget(const SizedBox());
    final router = RootStackRouter.build(
      routes: [
        AutoRoute(
          path: '/',
          initial: true,
          page: PageInfo('NoticeRoute', builder: (_) => const Scaffold(body: RemoteSyncFailureNotice())),
        ),
        AutoRoute(
          path: '/logs',
          page: PageInfo(AppLogRoute.name, builder: (_) => const Scaffold(body: Text('the Logs page'))),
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
          overrides: [remoteSyncFailureProvider.overrideWith((ref) => failure)],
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
  }

  for (final language in const ['en', 'fr']) {
    final locale = Locale(language);
    group('in $language', () {
      testWidgets('names the step that failed, in plain words', (tester) async {
        for (final MapEntry(key: failure, value: text) in _texts[language]!.entries) {
          await pumpNotice(tester, failure, locale: locale);
          expect(find.text(text), findsOneWidget, reason: '$failure');
        }
      });

      testWidgets('opens the Logs page', (tester) async {
        await pumpNotice(tester, _metadata, locale: locale);

        await tester.tap(find.text(_openLogs[language]!));
        await tester.pumpAndSettle();

        expect(find.text('the Logs page'), findsOneWidget);
      });
    });
  }

  testWidgets('shows nothing while no sync failed', (tester) async {
    await pumpNotice(tester, null, locale: const Locale('en'));

    expect(find.byIcon(Icons.article_outlined), findsNothing);
    expect(find.textContaining('The sync'), findsNothing);
  });

  testWidgets('every step and every kind of data has its words, none left to the key', (tester) async {
    await pumpNotice(tester, _metadata, locale: const Locale('en'));
    final t = tester.element(find.byType(RemoteSyncFailureNotice)).t;
    for (final step in RemoteSyncStep.values) {
      for (final cause in RemoteSyncCause.values) {
        for (final kind in [null, 'AssetMetadataV1', 'AlbumV9', 'AssetFaceV3', 'UserMetadataV1', 'SyncAckV1']) {
          final text = remoteSyncFailureText(
            t,
            RemoteSyncFailure(step: step, cause: cause, httpStatus: 500, dataType: kind),
          );
          expect(text, isNot(contains('backup_error')), reason: '$step $cause $kind');
        }
      }
    }
  });
}
