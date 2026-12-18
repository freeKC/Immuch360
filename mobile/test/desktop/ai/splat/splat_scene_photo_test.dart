// The photo of a splat scene the computer made (lot DESK-SCENES, splat_scene_photo.dart): written from a real SPZ with
// a poster drawn from it, it is a splat photo the app opens (our packet, Origin ReconstructedFromPhotos, the scene byte
// for byte at its end) and a photo the folder library lists at the date of its source, where the .spz beside it is no
// media: the scene shows in the Photos grid through it.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:image/image.dart' as img;
import 'package:immich_mobile/desktop/ai/splat/splat_scene_photo.dart';
import 'package:immich_mobile/desktop/library/folder_roots.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_format.dart';
import 'package:immich_mobile/domain/models/splat/splat_header.dart';
import 'package:immich_mobile/domain/models/splat/splat_photo_xmp.dart';
import 'package:immich_mobile/domain/services/splat_photo/splat_photo_writer.dart';
import 'package:path/path.dart' as p;

import '../../library/library_test_support.dart';

void main() {
  late Directory folder;
  final spz = File(p.join('test', 'fixtures', 'splat', 'scene_sh3_v2.spz'));

  setUp(() => folder = Directory.systemTemp.createTempSync('splat_scene_photo_'));
  tearDown(() => folder.deleteSync(recursive: true));

  SplatScenePhotoRequest requestFor(File out, {SplatQuality quality = SplatQuality.headset}) => SplatScenePhotoRequest(
    scene: spz,
    sceneName: 'moped_splat.spz',
    out: out,
    date: DateTime(2026, 12, 2, 19, 58),
    quality: quality,
    software: 'Immuch360 3.4.10',
    creatorTool: 'Immuch360 3.4.10 (windows)',
  );

  test('a splat photo of the scene: its packet, a poster drawn from it, the scene byte for byte at its end', () async {
    final out = File(p.join(folder.path, splatScenePhotoNameOf('moped_splat.spz')));
    final written = await writeSplatScenePhoto(
      requestFor(out),
      caption: (count) => 'Splat scene of $count gaussians.',
      cardLine: (count) => '$count gaussians',
    );

    expect(p.basename(out.path), 'moped_splat.jpg');
    expect(isSplatPhotoCandidate(p.basename(out.path)), isTrue);
    final bytes = out.readAsBytesSync();
    final scene = spz.readAsBytesSync();
    final head = probeSplatHead(Uint8List.fromList(scene), scene.length) as SplatHead;
    final xmp = SplatPhotoXmp.findIn(bytes)!;
    expect(written.xmp, xmp);
    expect(
      (xmp.origin, xmp.splatName, xmp.splatQuality),
      (splatPhotoOriginReconstructed, 'moped_splat.spz', 'headset'),
    );
    expect(
      (xmp.splatGaussians, xmp.splatLength, xmp.splatPoster),
      (head.gaussians, scene.length, SplatPosterKind.render),
    );
    expect(xmp.description, 'Splat scene of ${head.gaussians} gaussians.');
    expect(xmp.head, isNotNull, reason: 'complete: the devices open it');
    expect(Uint8List.sublistView(bytes, bytes.length - scene.length), scene);
    final poster = img.decodeJpg(bytes)!;
    expect((poster.width, poster.height), (1600, 1067));
    expect(File('${out.path}.part').existsSync(), isFalse);
  });

  test('a poster that cannot be drawn: the card with the name of the scene', () async {
    final out = File(p.join(folder.path, 'moped_splat.jpg'));
    String? cardName;
    await writeSplatScenePhoto(
      requestFor(out, quality: SplatQuality.detailed),
      caption: (count) => '',
      cardLine: (count) => '$count gaussians',
      drawPoster: (scene, head, mark) => throw StateError('no drawing'),
      drawCard: (name, line, mark) async {
        cardName = name;
        return img.encodeJpg(img.Image(width: 1600, height: 1067));
      },
    );

    final xmp = SplatPhotoXmp.findIn(out.readAsBytesSync())!;
    expect((cardName, xmp.splatPoster, xmp.splatQuality), ('moped_splat.spz', SplatPosterKind.card, 'detailed'));
  });

  test('a file that is no SPZ makes no photo', () async {
    final notSpz = File(p.join(folder.path, 'moped_splat.spz'))..writeAsBytesSync(List.filled(64, 7));
    final out = File(p.join(folder.path, 'moped_splat.jpg'));

    await expectLater(
      writeSplatScenePhoto(
        SplatScenePhotoRequest(
          scene: notSpz,
          sceneName: 'moped_splat.spz',
          out: out,
          date: DateTime(2026, 12, 2),
          quality: SplatQuality.headset,
          software: 'Immuch360',
          creatorTool: 'Immuch360',
        ),
        caption: (count) => '',
        cardLine: (count) => '',
      ),
      throwsA(isA<SplatPhotoWriteException>()),
    );
    expect(out.existsSync(), isFalse);
  });

  test('the folder library lists the photo of the scene at the date of its source, never the .spz', () async {
    final library = TestLibrary();
    addTearDown(library.dispose);
    library.probe.mounts[library.files.path] = 'win-0000beef';
    final splat = Directory(p.join(library.files.path, 'Splat'))..createSync();
    spz.copySync(p.join(splat.path, 'moped_splat.spz'));
    await writeSplatScenePhoto(
      requestFor(File(p.join(splat.path, 'moped_splat.jpg'))),
      caption: (count) => 'Splat scene of $count gaussians.',
      cardLine: (count) => '$count gaussians',
    );
    final rootId = library.library().addRoot(splat.path).id;

    await library.scan();
    final index = library.index();

    final photo = index.file(library.ids.file(rootId, 'moped_splat.jpg'));
    expect(photo, isNotNull, reason: 'the scene is in the Photos grid through its photo');
    expect(photo!.type, LibraryMediaKind.image.assetType);
    expect((photo.width, photo.height), (1600, 1067));
    expect(photo.createdSeconds, DateTime(2026, 12, 2, 19, 58).millisecondsSinceEpoch ~/ 1000);
    expect(index.file(library.ids.file(rootId, 'moped_splat.spz')), isNull);
  });
}
