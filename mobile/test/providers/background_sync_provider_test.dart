// What the app shows of a remote sync (the server's sync stream written into the app's database) that did not finish:
// the backup page's "Sync failed" line, and the Sync status page, which must read an error, never a success (issue 32:
// the remote sync threw, the backup page said "Sync failed. Cannot process backup.", the Sync status page said done).

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/providers/background_sync.provider.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/providers/sync_status.provider.dart';
import 'package:immich_mobile/utils/upload_speed_calculator.dart';

import '../service.mocks.dart';

void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [
        backupProvider.overrideWith(
          (ref) => BackupNotifier(MockForegroundUploadService(), MockBackgroundUploadService(), UploadSpeedManager()),
        ),
      ],
    );
    addTearDown(container.dispose);
  });

  test('a remote sync that did not finish is an error on the Sync status page, and the backup page says it', () {
    final manager = container.read(backgroundSyncProvider);
    manager.onRemoteSyncStart!();
    expect(container.read(syncStatusProvider).remoteSyncStatus, SyncStatus.syncing);

    manager.onRemoteSyncComplete!(false);

    expect(container.read(syncStatusProvider).remoteSyncStatus, SyncStatus.error);
    expect(container.read(backupProvider).error, BackupError.syncFailed);
  });

  test('a remote sync that finished is a success, and the backup page has no error', () {
    final manager = container.read(backgroundSyncProvider);
    manager.onRemoteSyncStart!();

    manager.onRemoteSyncComplete!(true);

    expect(container.read(syncStatusProvider).remoteSyncStatus, SyncStatus.success);
    expect(container.read(backupProvider).error, BackupError.none);
  });
}
