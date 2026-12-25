import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/remote_sync_failure.model.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/providers/remote_sync_failure.provider.dart';
import 'package:immich_mobile/routing/router.dart';

/// The step that stopped the remote sync, in one plain line: what the app was doing, then what went wrong when it says
/// more than the step
String remoteSyncFailureText(Translations t, RemoteSyncFailure failure) {
  final kind = _kindText(t, failure.dataKind ?? RemoteSyncDataKind.other);
  final step = switch (failure.step) {
    RemoteSyncStep.start => t.backup_error_sync_step_start,
    RemoteSyncStep.serverVersion => t.backup_error_sync_step_server_version,
    RemoteSyncStep.resetProgress => t.backup_error_sync_step_reset_progress,
    RemoteSyncStep.stream => t.backup_error_sync_step_stream,
    RemoteSyncStep.read => t.backup_error_sync_step_read(kind: kind),
    RemoteSyncStep.write => t.backup_error_sync_step_write(kind: kind),
    RemoteSyncStep.acknowledge => t.backup_error_sync_step_acknowledge,
    RemoteSyncStep.finish => t.backup_error_sync_step_finish,
  };
  final status = failure.httpStatus;
  final cause = switch (failure.cause) {
    RemoteSyncCause.http => status == null ? null : t.backup_error_sync_cause_http(status: '$status'),
    // The first request of the sync: the server was never reached, rather than lost
    RemoteSyncCause.connection when failure.step == RemoteSyncStep.serverVersion =>
      t.backup_error_sync_cause_unreachable,
    RemoteSyncCause.connection => t.backup_error_sync_cause_connection,
    // The step already says the app could not read it
    RemoteSyncCause.unreadable => failure.step == RemoteSyncStep.read ? null : t.backup_error_sync_cause_unreadable,
    RemoteSyncCause.database => t.backup_error_sync_cause_database,
    RemoteSyncCause.ownerMissing => t.backup_error_sync_cause_owner_missing,
    RemoteSyncCause.other => null,
  };
  return cause == null ? step : '$step $cause';
}

String _kindText(Translations t, RemoteSyncDataKind kind) => switch (kind) {
  RemoteSyncDataKind.assets => t.backup_error_sync_kind_assets,
  RemoteSyncDataKind.exif => t.backup_error_sync_kind_exif,
  RemoteSyncDataKind.edits => t.backup_error_sync_kind_edits,
  RemoteSyncDataKind.metadata => t.backup_error_sync_kind_metadata,
  RemoteSyncDataKind.albums => t.backup_error_sync_kind_albums,
  RemoteSyncDataKind.memories => t.backup_error_sync_kind_memories,
  RemoteSyncDataKind.stacks => t.backup_error_sync_kind_stacks,
  RemoteSyncDataKind.people => t.backup_error_sync_kind_people,
  RemoteSyncDataKind.ocr => t.backup_error_sync_kind_ocr,
  RemoteSyncDataKind.settings => t.backup_error_sync_kind_settings,
  RemoteSyncDataKind.users => t.backup_error_sync_kind_users,
  RemoteSyncDataKind.partners => t.backup_error_sync_kind_partners,
  RemoteSyncDataKind.other => t.backup_error_sync_kind_other,
};

/// Under the backup page's "Sync failed" line: the step that failed, and the way to the Logs page, whose entries the
/// user can open and share
class RemoteSyncFailureNotice extends ConsumerWidget {
  const RemoteSyncFailureNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final failure = ref.watch(remoteSyncFailureProvider);
    if (failure == null) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 6, left: 8, right: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            remoteSyncFailureText(context.t, failure),
            style: context.textTheme.bodySmall?.copyWith(color: context.colorScheme.error),
            textAlign: TextAlign.center,
          ),
          TextButton.icon(
            onPressed: () => unawaited(context.pushRoute(const AppLogRoute())),
            icon: const Icon(Icons.article_outlined),
            label: Text(context.t.backup_error_open_logs),
          ),
        ],
      ),
    );
  }
}
