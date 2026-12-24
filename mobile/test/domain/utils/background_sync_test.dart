// The remote sync of BackgroundSyncManager: a sync that stops hands what stopped it to onRemoteSyncFailure before
// onRemoteSyncComplete gives false, so the pages can tell the truth; a sync that ends well hands nothing; a cancelled
// sync is no failure. The task stands in for the isolate, which a test cannot start.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/remote_sync_failure.model.dart';
import 'package:immich_mobile/domain/utils/background_sync.dart';
import 'package:worker_manager/worker_manager.dart';

const _cut = RemoteSyncFailure(
  step: RemoteSyncStep.stream,
  cause: RemoteSyncCause.connection,
  errorType: 'ClientException',
);

void main() {
  late List<String> calls;
  late List<RemoteSyncFailure> failures;

  BackgroundSyncManager manager(Cancelable<RemoteSyncResult?> Function() task) => BackgroundSyncManager(
    remoteSyncTask: task,
    onRemoteSyncStart: () => calls.add('start'),
    onRemoteSyncFailure: (failure) {
      calls.add('failure');
      failures.add(failure);
    },
    onRemoteSyncComplete: (success) => calls.add('complete $success'),
    onRemoteSyncError: (_) => calls.add('error'),
  );

  setUp(() {
    calls = [];
    failures = [];
  });

  test('a sync that stops: its failure, then the completion with false', () async {
    final sync = manager(() => Cancelable.fromFuture(Future.value(const RemoteSyncResult.failed(_cut))));

    expect(await sync.syncRemote(), isFalse);

    expect(calls, ['start', 'failure', 'complete false']);
    expect(failures, [_cut]);
  });

  test('a sync that ends well: no failure, the completion with true', () async {
    final sync = manager(() => Cancelable.fromFuture(Future.value(const RemoteSyncResult.success())));

    expect(await sync.syncRemote(), isTrue);

    expect(calls, ['start', 'complete true']);
    expect(failures, isEmpty);
  });

  test('a task that could not run the sync: a failure at its start, and no success', () async {
    final sync = manager(() => Cancelable.fromFuture(Future<RemoteSyncResult?>.error(StateError('no isolate'))));

    expect(await sync.syncRemote(), isFalse);

    expect(calls, ['start', 'error', 'failure']);
    expect(failures.single.step, RemoteSyncStep.start);
    expect(failures.single.errorType, 'StateError');
  });

  test('a cancelled sync is no failure', () async {
    final completer = Completer<RemoteSyncResult?>();
    final task = Cancelable<RemoteSyncResult?>(
      completer: completer,
      onCancel: () => completer.completeError(CanceledError()),
    );
    final sync = manager(() => task);

    final result = sync.syncRemote();
    await sync.cancel();

    expect(await result, isFalse);
    expect(calls, ['start']);
    expect(failures, isEmpty);
  });

  test('a second caller waits for the running sync and reads its result', () async {
    final completer = Completer<RemoteSyncResult?>();
    final sync = manager(() => Cancelable(completer: completer));

    final first = sync.syncRemote();
    final second = sync.syncRemote();
    completer.complete(const RemoteSyncResult.failed(_cut));

    expect(await first, isFalse);
    expect(await second, isFalse);
    expect(failures, [_cut], reason: 'one sync, one failure');
  });
}
