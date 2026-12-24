// What stopped a remote sync reaches the pages: the backup page and the Sync status page read it from
// remoteSyncFailureProvider, with the step and the kind of data; a new sync clears it.

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/remote_sync_failure.model.dart';
import 'package:immich_mobile/providers/background_sync.provider.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/providers/remote_sync_failure.provider.dart';
import 'package:immich_mobile/providers/sync_status.provider.dart';
import 'package:immich_mobile/utils/upload_speed_calculator.dart';

import '../service.mocks.dart';

const _metadata = RemoteSyncFailure(
  step: RemoteSyncStep.write,
  cause: RemoteSyncCause.unreadable,
  dataType: 'AssetMetadataV1',
  errorType: 'TypeError',
);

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

  test('the failure is kept for the pages, the status is an error that names the step', () {
    final manager = container.read(backgroundSyncProvider);
    manager.onRemoteSyncStart!();

    manager.onRemoteSyncFailure!(_metadata);
    manager.onRemoteSyncComplete!(false);

    expect(container.read(remoteSyncFailureProvider), _metadata);
    final status = container.read(syncStatusProvider);
    expect(status.remoteSyncStatus, SyncStatus.error);
    expect(status.errorMessage, 'Remote sync failed: step write, data AssetMetadataV1, cause unreadable (TypeError)');
    expect(container.read(backupProvider).error, BackupError.syncFailed);
  });

  test('the next sync clears it, and one that ends well leaves no failure', () {
    final manager = container.read(backgroundSyncProvider);
    manager.onRemoteSyncFailure!(_metadata);
    manager.onRemoteSyncComplete!(false);

    manager.onRemoteSyncStart!();
    expect(container.read(remoteSyncFailureProvider), isNull);
    manager.onRemoteSyncComplete!(true);

    expect(container.read(remoteSyncFailureProvider), isNull);
    expect(container.read(syncStatusProvider).remoteSyncStatus, SyncStatus.success);
    expect(container.read(backupProvider).error, BackupError.none);
  });
}
