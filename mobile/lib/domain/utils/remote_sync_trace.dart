import 'dart:async';

import 'package:immich_mobile/domain/models/remote_sync_failure.model.dart';
import 'package:logging/logging.dart';

final _log = Logger('RemoteSync');

/// Where a remote sync is, so that a failure names its step and the kind of data it was on. The sync's code marks its
/// steps with [at] and [reading], which do nothing outside [run]: the trace lives in the zone [run] makes, so neither
/// the service nor the repositories carry it
class RemoteSyncTrace {
  RemoteSyncTrace._();

  static final _key = Object();

  RemoteSyncStep _step = RemoteSyncStep.start;
  String? _dataType;

  static RemoteSyncTrace? get _current => Zone.current[_key] as RemoteSyncTrace?;

  /// The sync is now at [step], on the sync type [dataType] when the step is on one
  static void at(RemoteSyncStep step, [String? dataType]) {
    final trace = _current;
    if (trace != null) {
      trace
        .._step = step
        .._dataType = dataType;
    }
  }

  /// The sync reads the line [json] of the stream, of the type it names
  static void reading(Object? json) {
    final trace = _current;
    if (trace != null) {
      final type = json is Map ? json['type'] : null;
      trace
        .._step = RemoteSyncStep.read
        .._dataType = type is String ? _typeName(type) : null;
    }
  }

  /// A type name as the server sends it, kept to its letters and digits: nothing else of the line reaches the log
  static String? _typeName(String type) {
    final name = type.replaceAll(RegExp('[^A-Za-z0-9]'), '');
    if (name.isEmpty) {
      return null;
    }
    return name.length > 40 ? name.substring(0, 40) : name;
  }

  /// Runs the remote sync [sync] and gives its end. A failure, whether [sync] throws or gives false, is logged with
  /// its step and the kind of data it was on, and comes back as a [RemoteSyncResult] instead of an error
  static Future<RemoteSyncResult> run(Future<bool> Function() sync) async {
    final (result, _, _) = await _run(sync);
    return result;
  }

  /// Runs the remote sync [sync] as [run] does, for the callers that read its error themselves: its result and its
  /// error are the ones of [sync], unchanged
  static Future<bool> guard(Future<bool> Function() sync) async {
    final (result, error, stack) = await _run(sync);
    if (error != null) {
      Error.throwWithStackTrace(error, stack ?? StackTrace.current);
    }
    return result.isSuccess;
  }

  static Future<(RemoteSyncResult, Object?, StackTrace?)> _run(Future<bool> Function() sync) async {
    final trace = RemoteSyncTrace._();
    try {
      final done = await runZoned(sync, zoneValues: {_key: trace});
      if (done) {
        return (const RemoteSyncResult.success(), null, null);
      }
      // The only false of the sync: the server gave no version
      final failure = RemoteSyncFailure(step: trace._step, cause: RemoteSyncCause.other, errorType: 'empty answer');
      _log.severe(failure.logLine);
      return (RemoteSyncResult.failed(failure), null, null);
    } catch (error, stack) {
      final failure = RemoteSyncFailure.of(error, step: trace._step, dataType: trace._dataType);
      _log.severe(failure.logLine, error, stack);
      return (RemoteSyncResult.failed(failure), error, stack);
    }
  }
}
