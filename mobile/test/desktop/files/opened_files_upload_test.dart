// The files opened with the program sent to the server by "Upload to Immich" of their page: the upload service of the
// app (ForegroundUploadService.uploadManual) over the storage of the computers (DesktopStorageRepository), which finds
// each opened file by its asset id, read from real files, and an upload repository standing for the server. Each file
// is sent once, under its own name; one the server refuses is told by its error, and the others are still sent. A file
// whose type the server does not accept (its list of media types) is told without being sent, as on the phones.

import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/desktop/files/opened_files.dart';
import 'package:immich_mobile/desktop/library/desktop_storage_repository.dart';
import 'package:immich_mobile/domain/models/settings_key.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/repositories/backup.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/repositories/upload.repository.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;

import '../../api.mocks.dart';
import '../../infrastructure/repository.mock.dart';
import '../../repository.mocks.dart';
import '../../service.mocks.dart';
import '../library/library_fixtures.dart';

void main() {
  late Directory folder;
  late MockUploadRepository server;
  late MockAssetService assets;
  late MockAssetMediaRepository media;
  late ForegroundUploadService uploads;
  late Drift db;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => 'test',
    );
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    await StoreService.init(storeRepository: StoreRepository(db));
    await SettingsRepository.ensureInitialized(db);
    await Store.put(StoreKey.serverEndpoint, 'http://demo.immich.app');
    await Store.put(StoreKey.deviceId, 'device-id');
    registerFallbackValue(File('file'));
    registerFallbackValue(<String, String>{});
  });

  tearDownAll(() async {
    await SettingsRepository.reset();
    await db.close();
  });

  setUp(() {
    folder = Directory.systemTemp.createTempSync('opened-upload-test');
    OpenedFiles.clear();
    server = MockUploadRepository();
    assets = MockAssetService();
    media = MockAssetMediaRepository();
    // Not in the library: no record of the server for them
    when(() => assets.getLocalAsset(any())).thenAnswer((_) async => null);
    when(() => assets.stackEditedUpload(any(), any(), any())).thenAnswer((_) async {});
    when(() => media.getOriginalFilename(any())).thenAnswer((_) async => null);
    uploads = ForegroundUploadService(
      server,
      DesktopStorageRepository(library: () => throw StateError('an opened file is never looked for in the library')),
      // The backup repository of the app: it reads the media types the server accepts from the settings
      BackupRepository(db),
      MockConnectivityApi(),
      media,
      assets,
    );
  });

  tearDown(() async {
    await SettingsRepository.instance.clear([SettingsKey.supportedFileExtensions]);
    OpenedFiles.clear();
    folder.deleteSync(recursive: true);
  });

  test('sends each opened file once under its name; one the server refuses is told and the others still go', () async {
    final names = ['IMG_1.jpg', 'IMG_2.jpg', 'VID_20261209_101010_00_001.insv', 'VID_20261209_101010_10_001.insv'];
    for (final name in names) {
      File(p.join(folder.path, name)).writeAsBytesSync(
        name.endsWith('.jpg')
            ? jpegBytes(width: 40, height: 30)
            : mp4Bytes(width: 2880, height: 2880, durationMs: 1000),
      );
    }
    final batch = await readOpenedPaths([
      folder.path,
    ], ids: (paths) async => {for (final path in paths) path: 'o-$path'});
    OpenedFiles.remember(batch.files);
    expect([for (final file in batch.files) file.asset.name], names);

    final sent = <String>[];
    when(
      () => server.uploadFile(
        file: any(named: 'file'),
        originalFileName: any(named: 'originalFileName'),
        fields: any(named: 'fields'),
        cancelToken: any(named: 'cancelToken'),
        onProgress: any(named: 'onProgress'),
        logContext: any(named: 'logContext'),
      ),
    ).thenAnswer((call) async {
      final name = call.namedArguments[#originalFileName] as String;
      final file = call.namedArguments[#file] as File;
      expect(p.basename(file.path), name, reason: 'the opened file itself is read');
      sent.add(name);
      return name == 'IMG_2.jpg'
          ? UploadResult.error(statusCode: 500, errorMessage: 'refused')
          : UploadResult.success(remoteAssetId: 'r-$name');
    });

    final succeeded = <String>[];
    final failed = <String, String>{};
    await uploads.uploadManual(
      [for (final file in batch.files) file.asset],
      callbacks: UploadCallbacks(
        onSuccess: (id, _) => succeeded.add(id),
        onError: (id, message) => failed[id] = message,
      ),
    );

    expect(sent..sort(), [...names]..sort(), reason: 'each file once');
    String idOf(String name) => batch.files.firstWhere((file) => file.asset.name == name).asset.id;
    expect(failed, {idOf('IMG_2.jpg'): 'refused'});
    expect(succeeded.toSet(), {
      for (final name in names)
        if (name != 'IMG_2.jpg') idOf(name),
    });
  });
  test('a file of a type the server does not accept is told without being sent, the others still go', () async {
    // A server that takes the photos and the Insta360 videos, not the raw videos of the DJI Osmo 360
    await SettingsRepository.instance.write(SettingsKey.supportedFileExtensions, {'.jpg', '.mp4', '.insv'});
    final names = ['CAM_20261209101010_0001_D.osv', 'IMG_1.jpg'];
    File(p.join(folder.path, names.first)).writeAsBytesSync(mp4Bytes(width: 2880, height: 2880, durationMs: 1000));
    File(p.join(folder.path, names.last)).writeAsBytesSync(jpegBytes(width: 40, height: 30));
    final batch = await readOpenedPaths([
      folder.path,
    ], ids: (paths) async => {for (final path in paths) path: 'o-$path'});
    OpenedFiles.remember(batch.files);
    String idOf(String name) => batch.files.firstWhere((file) => file.asset.name == name).asset.id;

    final sent = <String>[];
    when(
      () => server.uploadFile(
        file: any(named: 'file'),
        originalFileName: any(named: 'originalFileName'),
        fields: any(named: 'fields'),
        cancelToken: any(named: 'cancelToken'),
        onProgress: any(named: 'onProgress'),
        logContext: any(named: 'logContext'),
      ),
    ).thenAnswer((call) async {
      final name = call.namedArguments[#originalFileName] as String;
      sent.add(name);
      return UploadResult.success(remoteAssetId: 'r-$name');
    });

    final succeeded = <String>[];
    final failed = <String, String>{};
    await uploads.uploadManual(
      [for (final file in batch.files) file.asset],
      callbacks: UploadCallbacks(
        onSuccess: (id, _) => succeeded.add(id),
        onError: (id, message) => failed[id] = message,
      ),
    );

    expect(sent, ['IMG_1.jpg'], reason: 'the server is not asked to take the .osv file');
    expect(failed.keys, [idOf(names.first)]);
    expect(
      failed.values.single,
      StaticTranslations.instance.unsupported_file_type(file: names.first, type: '.osv'),
      reason: 'the message of a type the server does not accept',
    );
    expect(succeeded, [idOf('IMG_1.jpg')]);
  });
}
