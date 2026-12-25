import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show DriftWrappedException, InvalidDataException;
import 'package:http/http.dart' show ClientException;
import 'package:openapi/api.dart' show ApiException;
import 'package:sqlite3/common.dart' show SqliteException;

/// The step of the remote sync (the server's sync stream written into the app's database) that was running when it
/// stopped, in the order a sync runs them
enum RemoteSyncStep {
  /// The sync could not start on this device
  start,

  /// GET /server/version
  serverVersion,

  /// The first run's DELETE /sync/ack, which asks the server to send some data again from the start
  resetProgress,

  /// POST /sync/stream, its answer and the reading of the stream
  stream,

  /// A line of the stream turned into the app's data
  read,

  /// A batch of one kind of data written into the app's database
  write,

  /// POST /sync/ack, which tells the server what was received
  acknowledge,

  /// The tasks after the stream, on this device
  finish,
}

/// What went wrong at that step
enum RemoteSyncCause {
  /// The server answered with an HTTP error
  http,

  /// The connection to the server failed or closed before the end
  connection,

  /// A value did not have the form the app expects
  unreadable,

  /// The app's database refused to write
  database,

  /// The app's database refused the account's own photos: their owner, the account's own user, is not there, since
  /// the server did not send it before them (SQLite 787, the foreign key of remote_asset_entity.owner_id)
  ownerMissing,

  /// Anything else
  other,
}

/// The kind of data a sync type carries, in the words the user reads
enum RemoteSyncDataKind {
  assets,
  exif,
  edits,
  metadata,
  albums,
  memories,
  stacks,
  people,
  ocr,
  settings,
  users,
  partners,
  other;

  /// The kind of the sync type [type] (`AssetMetadataV1`, `PartnerAssetV2`, `AlbumToAssetV1` ...), read from its name
  /// so that a type the app does not know yet still gets a kind
  static RemoteSyncDataKind of(String type) {
    if (type.contains('Exif')) {
      return exif;
    }
    if (type.contains('Edit')) {
      return edits;
    }
    if (type.startsWith('UserMetadata')) {
      return settings;
    }
    if (type.contains('Metadata')) {
      return metadata;
    }
    if (type.contains('Ocr')) {
      return ocr;
    }
    if (type.contains('Face') || type.startsWith('Person')) {
      return people;
    }
    if (type.contains('Stack')) {
      return stacks;
    }
    if (type.contains('Memor')) {
      return memories;
    }
    if (type.startsWith('AlbumToAsset')) {
      return albums;
    }
    if (type.contains('Asset')) {
      return assets;
    }
    if (type.startsWith('Album')) {
      return albums;
    }
    if (type.startsWith('Partner')) {
      return partners;
    }
    if (type.contains('User')) {
      return users;
    }
    return other;
  }
}

/// Why a remote sync stopped: its step, the cause, the HTTP status and the kind of data, without the message of the
/// error, which may hold an address, a token or a value of the user's library. Plain values only, so that it crosses
/// from the sync's isolate to the app
class RemoteSyncFailure {
  const RemoteSyncFailure({
    required this.step,
    required this.cause,
    this.httpStatus,
    this.dataType,
    this.errorType = 'none',
  });

  /// The failure of [error] thrown at [step], while the sync was on the type [dataType]
  factory RemoteSyncFailure.of(Object error, {required RemoteSyncStep step, String? dataType}) {
    final cause = _isOwnerMissing(error, step: step, dataType: dataType)
        ? RemoteSyncCause.ownerMissing
        : _causeOf(error);
    final network = cause == RemoteSyncCause.http || cause == RemoteSyncCause.connection;
    // Reading and writing run on the device: a network error there is the stream itself, between two batches
    final at = switch (step) {
      RemoteSyncStep.read || RemoteSyncStep.write when network => RemoteSyncStep.stream,
      // A line that is not JSON fails before its type is known
      RemoteSyncStep.stream when cause == RemoteSyncCause.unreadable => RemoteSyncStep.read,
      _ => step,
    };
    return RemoteSyncFailure(
      step: at,
      cause: cause,
      httpStatus: cause == RemoteSyncCause.http && error is ApiException ? error.code : null,
      dataType: at == RemoteSyncStep.read || at == RemoteSyncStep.write ? dataType : null,
      errorType: error.runtimeType.toString(),
    );
  }

  final RemoteSyncStep step;
  final RemoteSyncCause cause;
  final int? httpStatus;

  /// The sync type as the server names it (`AssetMetadataV1`), when the step is on one
  final String? dataType;

  /// The type of the error (`TypeError`, `SqliteException` ...), for the log
  final String errorType;

  RemoteSyncDataKind? get dataKind => dataType == null ? null : RemoteSyncDataKind.of(dataType!);

  /// The line of the log, in English: what we need to read a user's exported log
  String get logLine {
    final parts = [
      'step ${step.name}',
      if (dataType != null) 'data $dataType',
      if (httpStatus != null) 'HTTP $httpStatus',
      'cause ${cause.name} ($errorType)',
    ];
    return 'Remote sync failed: ${parts.join(', ')}';
  }

  /// The only foreign key of remote_asset_entity is its owner, and the server sends AssetV1 and AssetV2 for the
  /// account's own photos only
  static bool _isOwnerMissing(Object error, {required RemoteSyncStep step, String? dataType}) =>
      step == RemoteSyncStep.write && (dataType == 'AssetV2' || dataType == 'AssetV1') && isForeignKey(error);

  /// A row the app's database refused because a row it refers to is not there (SQLite 787), also when drift wraps it
  static bool isForeignKey(Object error) {
    final sqlite = error is DriftWrappedException ? error.cause : error;
    return sqlite is SqliteException && sqlite.extendedResultCode == _sqliteForeignKey;
  }

  static const _sqliteForeignKey = 787;

  static RemoteSyncCause _causeOf(Object error) {
    if (error is ApiException) {
      // The generated client wraps a socket, TLS or connection error, and one of its own reading, into an
      // ApiException of status 400 or 500 that the server never sent: the cause is the inner error
      final inner = error.innerException;
      return inner == null ? RemoteSyncCause.http : _causeOf(inner);
    }
    if (error is ClientException || error is IOException || error is TimeoutException) {
      return RemoteSyncCause.connection;
    }
    // The app's database (sqlite_async) throws the SqliteException of sqlite3, and drift its own wrappers
    if (error is SqliteException || error is DriftWrappedException || error is InvalidDataException) {
      return RemoteSyncCause.database;
    }
    if (error is TypeError || error is FormatException) {
      return RemoteSyncCause.unreadable;
    }
    return RemoteSyncCause.other;
  }

  @override
  bool operator ==(Object other) =>
      other is RemoteSyncFailure &&
      other.step == step &&
      other.cause == cause &&
      other.httpStatus == httpStatus &&
      other.dataType == dataType &&
      other.errorType == errorType;

  @override
  int get hashCode => Object.hash(step, cause, httpStatus, dataType, errorType);

  @override
  String toString() => logLine;
}

/// The end of a remote sync: success, or the failure
class RemoteSyncResult {
  const RemoteSyncResult.success() : failure = null;

  const RemoteSyncResult.failed(RemoteSyncFailure this.failure);

  final RemoteSyncFailure? failure;

  bool get isSuccess => failure == null;
}
