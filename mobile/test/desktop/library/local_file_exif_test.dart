import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/library/local_file_exif.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/utils/camera.utils.dart';
import 'package:path/path.dart' as p;

import '../../domain/services/linear_dng_fixture.dart';

LocalAsset _asset(String name) => LocalAsset(
  id: 'a1',
  name: name,
  type: AssetType.image,
  createdAt: DateTime.utc(2026, 10, 15),
  updatedAt: DateTime.utc(2026, 10, 15),
  width: 64,
  height: 32,
  playbackStyle: AssetPlaybackStyle.image,
  isEdited: false,
);

void main() {
  late Directory folder;

  setUp(() => folder = Directory.systemTemp.createTempSync('immuch360-local-exif'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('a DNG of an Insta360 X3: its camera, its size and when it was taken, for the info panel', () async {
    final file = File(p.join(folder.path, 'IMG_20261015_152835_00_001_PureShot.dng'))
      ..writeAsBytesSync(buildLinearDng(samples: (_, _) => const [100, 100, 100]));
    final exif = await localFileExif(_asset('IMG_20261015_152835_00_001_PureShot.dng'), fileOf: (_) async => file);
    expect(exif, isNotNull);
    expect(getCameraName(exif!.make, exif.model), 'Insta360 X3');
    expect((exif.width, exif.height), (64, 32));
    expect(exif.fileSize, file.lengthSync());
    expect(exif.dateTimeOriginal, DateTime.utc(2026, 10, 15, 14, 28, 38));
  });

  test('any other file tells nothing here, as before', () async {
    final file = File(p.join(folder.path, 'photo.jpg'))..writeAsBytesSync(const [0xFF, 0xD8, 0xFF, 0xD9]);
    expect(await localFileExif(_asset('photo.jpg'), fileOf: (_) async => file), isNull);
    expect(await localFileExif(_asset('gone.dng'), fileOf: (_) async => null), isNull);
  });
}
