// A remote sync that stops because the server did not send the account's own user before its photos (issue 32): the
// app's database refuses the first photo (SQLite 787, FOREIGN KEY, on remote_asset_entity.owner_id) and every sync
// after it. The failure names that cause, in the log and under the backup page's red sentence, with the way out that
// works: sign out, then sign in with the password (a new session, whose stream sends the account first).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/remote_sync_failure.model.dart';
import 'package:immich_mobile/domain/utils/remote_sync_trace.dart';
import 'package:immich_mobile/providers/remote_sync_failure.provider.dart';
import 'package:immich_mobile/widgets/backup/remote_sync_failure_notice.dart';
import 'package:sqlite3/common.dart' show SqliteException;

import '../../widget_tester_extensions.dart';
import '../services/sync_stream_harness.dart';

SqliteException _sqlite(int code) => SqliteException(extendedResultCode: code, message: 'constraint failed');

const _ownerMissing = RemoteSyncFailure(
  step: RemoteSyncStep.write,
  cause: RemoteSyncCause.ownerMissing,
  dataType: 'AssetV2',
  errorType: 'SqliteException',
);

const _texts = {
  'en':
      'The sync stopped while saving data from the server on this device: photos and videos. The server did not send '
      'this account\'s own record. Sign out, then sign in again with your password.',
  'fr':
      'La synchronisation s\'est arrêtée en enregistrant sur cet appareil des données du serveur : photos et vidéos. '
      'Le serveur n\'a pas envoyé la fiche de ce compte. Déconnectez-vous, puis reconnectez-vous avec votre mot de '
      'passe.',
};

void main() {
  group('the cause of a refused photo of the account', () {
    test('a FOREIGN KEY on the account\'s own photos: the server did not send the account', () {
      for (final type in ['AssetV2', 'AssetV1']) {
        final failure = RemoteSyncFailure.of(_sqlite(787), step: RemoteSyncStep.write, dataType: type);
        expect(failure.cause, RemoteSyncCause.ownerMissing, reason: type);
      }
      expect(
        RemoteSyncFailure.of(_sqlite(787), step: RemoteSyncStep.write, dataType: 'AssetV2').logLine,
        'Remote sync failed: step write, data AssetV2, cause ownerMissing (SqliteException)',
      );
    });

    test('anything else stays a refusal of the database', () {
      final others = [
        // An exif before its photo, a partner's photo, another constraint, another step
        (787, RemoteSyncStep.write, 'AssetExifV1'),
        (787, RemoteSyncStep.write, 'PartnerAssetV2'),
        (2067, RemoteSyncStep.write, 'AssetV2'),
        (787, RemoteSyncStep.finish, null),
      ];
      for (final (code, step, type) in others) {
        final failure = RemoteSyncFailure.of(_sqlite(code), step: step, dataType: type);
        expect(failure.cause, RemoteSyncCause.database, reason: '$code $step $type');
      }
    });
  });

  group('a sync whose stream brings the photos without their owner, nobody signed in to write it', () {
    final harness = SyncStreamHarness();
    setUpAll(harness.setUpAll);
    tearDownAll(harness.tearDownAll);
    setUp(harness.setUp);

    test('stops on the cause, at the write of the photos', () async {
      harness.lines = [syncLine('AssetV2', syncAssetJson('a1'), '1')];

      final result = await RemoteSyncTrace.run(harness.service.sync);

      expect(result.failure?.step, RemoteSyncStep.write);
      expect(result.failure?.dataType, 'AssetV2');
      expect(result.failure?.cause, RemoteSyncCause.ownerMissing);
    });
  });

  for (final MapEntry(key: language, value: text) in _texts.entries) {
    testWidgets('in $language, the line under the red sentence names it and gives the way out', (tester) async {
      await tester.pumpConsumerWidget(
        const RemoteSyncFailureNotice(),
        overrides: [remoteSyncFailureProvider.overrideWith((ref) => _ownerMissing)],
        locale: Locale(language),
      );

      expect(find.text(text), findsOneWidget);
    });
  }
}
