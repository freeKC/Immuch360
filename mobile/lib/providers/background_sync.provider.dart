import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/utils/background_sync.dart';
import 'package:immich_mobile/providers/backup/backup.provider.dart';
import 'package:immich_mobile/providers/remote_sync_failure.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file.provider.dart';
import 'package:immich_mobile/providers/sync_status.provider.dart';

final backgroundSyncProvider = Provider<BackgroundSyncManager>((ref) {
  final syncStatusNotifier = ref.read(syncStatusProvider.notifier);

  final manager = BackgroundSyncManager(
    onRemoteSyncStart: () {
      syncStatusNotifier.startRemoteSync();
      ref.read(remoteSyncFailureProvider.notifier).state = null;
      // ignore: dispose-provided-instances
      final backupNotifier = ref.read(backupProvider.notifier);
      if (backupNotifier.mounted) {
        backupNotifier.updateError(BackupError.none);
      }
    },
    onRemoteSyncComplete: (isSuccess) {
      // A failed sync is an error on the Sync status page, never a success
      if (isSuccess == true) {
        syncStatusNotifier.completeRemoteSync();
      } else if (ref.read(syncStatusProvider).remoteSyncStatus != SyncStatus.error) {
        syncStatusNotifier.errorRemoteSync('Remote sync failed');
      }
      // ignore: dispose-provided-instances
      final backupNotifier = ref.read(backupProvider.notifier);
      if (backupNotifier.mounted) {
        backupNotifier.updateError(isSuccess == true ? BackupError.none : BackupError.syncFailed);
      }
    },
    onRemoteSyncError: syncStatusNotifier.errorRemoteSync,
    onRemoteSyncFailure: (failure) {
      ref.read(remoteSyncFailureProvider.notifier).state = failure;
      syncStatusNotifier.errorRemoteSync(failure.logLine);
      // ignore: dispose-provided-instances
      final backupNotifier = ref.read(backupProvider.notifier);
      if (backupNotifier.mounted) {
        backupNotifier.updateError(BackupError.syncFailed);
      }
    },
    onLocalSyncStart: syncStatusNotifier.startLocalSync,
    onLocalSyncComplete: () {
      syncStatusNotifier.completeLocalSync();
      // The backup albums a settings file restored before this device's albums were listed (issue 16)
      unawaited(ref.read(settingsFileServiceProvider).applyPendingBackupAlbums());
    },
    onLocalSyncError: syncStatusNotifier.errorLocalSync,
    onHashingStart: syncStatusNotifier.startHashJob,
    onHashingComplete: syncStatusNotifier.completeHashJob,
    onHashingError: syncStatusNotifier.errorHashJob,
    onCloudIdSyncStart: syncStatusNotifier.startCloudIdSync,
    onCloudIdSyncComplete: syncStatusNotifier.completeCloudIdSync,
    onCloudIdSyncError: syncStatusNotifier.errorCloudIdSync,
  );
  ref.onDispose(manager.cancel);
  return manager;
});
