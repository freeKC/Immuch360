// The kind of data of each sync type, which the user reads in the line under "Sync failed", and the rules that keep a
// failure true to where it happened.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:immich_mobile/domain/models/remote_sync_failure.model.dart';
import 'package:openapi/api.dart';

void main() {
  test('every type of the stream has a kind of data; only the control lines have none of their own', () {
    const control = {'SyncAckV1', 'SyncResetV1', 'SyncCompleteV1'};
    for (final type in SyncEntityType.values) {
      final name = type.toJson();
      final kind = RemoteSyncDataKind.of(name);
      expect(kind == RemoteSyncDataKind.other, control.contains(name), reason: '$name is $kind');
    }
  });

  test('the kinds of a few types, the new ones of Immich 4.0 included', () {
    expect(RemoteSyncDataKind.of('AssetMetadataV1'), RemoteSyncDataKind.metadata);
    expect(RemoteSyncDataKind.of('UserMetadataV1'), RemoteSyncDataKind.settings);
    expect(RemoteSyncDataKind.of('PartnerAssetExifV1'), RemoteSyncDataKind.exif);
    expect(RemoteSyncDataKind.of('AlbumAssetCreateV2'), RemoteSyncDataKind.assets);
    expect(RemoteSyncDataKind.of('AlbumToAssetV1'), RemoteSyncDataKind.albums);
    expect(RemoteSyncDataKind.of('AlbumV3'), RemoteSyncDataKind.albums);
    expect(RemoteSyncDataKind.of('AssetFaceV3'), RemoteSyncDataKind.people);
    expect(RemoteSyncDataKind.of('PersonV1'), RemoteSyncDataKind.people);
    expect(RemoteSyncDataKind.of('MemoryToAssetV2'), RemoteSyncDataKind.memories);
    expect(RemoteSyncDataKind.of('PartnerStackV1'), RemoteSyncDataKind.stacks);
    expect(RemoteSyncDataKind.of('AssetOcrV1'), RemoteSyncDataKind.ocr);
    expect(RemoteSyncDataKind.of('AuthUserV2'), RemoteSyncDataKind.users);
    expect(RemoteSyncDataKind.of('PartnerV1'), RemoteSyncDataKind.partners);
    expect(RemoteSyncDataKind.of('SyncPendingResetV1'), RemoteSyncDataKind.other);
  });

  test('a network error while reading or writing is the stream, between two batches', () {
    final cut = RemoteSyncFailure.of(const SocketException('reset'), step: RemoteSyncStep.write, dataType: 'AssetV2');

    expect(cut.step, RemoteSyncStep.stream);
    expect(cut.cause, RemoteSyncCause.connection);
    expect(cut.dataType, isNull);
  });

  test('a TLS error wrapped by the generated client is a connection error, with no HTTP status', () {
    final failure = RemoteSyncFailure.of(
      ApiException.withInner(400, 'TLS/SSL communication failed', const TlsException('bad certificate'), null),
      step: RemoteSyncStep.serverVersion,
    );

    expect(failure.cause, RemoteSyncCause.connection);
    expect(failure.httpStatus, isNull);
  });

  test('an answer the generated client could not read is not an HTTP error of the server', () {
    final failure = RemoteSyncFailure.of(
      ApiException.withInner(500, 'Exception during deserialization.', const FormatException('bad'), null),
      step: RemoteSyncStep.serverVersion,
    );

    expect(failure.cause, RemoteSyncCause.unreadable);
    expect(failure.httpStatus, isNull);
  });

  test('the log line names the step, the data, the status and the cause, and nothing of the error\'s text', () {
    final failure = RemoteSyncFailure.of(
      http.ClientException('Connection closed', Uri.parse('https://user:secret@photos.example.org/api/sync/stream')),
      step: RemoteSyncStep.stream,
    );

    expect(failure.logLine, 'Remote sync failed: step stream, cause connection (ClientException)');
  });
}
