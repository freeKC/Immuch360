import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/remote_sync_failure.model.dart';

/// What stopped the last remote sync, which the backup page and the Sync status page show; null once a sync starts
/// again or ends well
final remoteSyncFailureProvider = StateProvider<RemoteSyncFailure?>((ref) => null);
