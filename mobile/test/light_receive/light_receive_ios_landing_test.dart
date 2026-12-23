// Where a file received by light lands on iPhone and iPad (lot VQ5-IOS-RX; plan of 17 December 2026, D10 and D21),
// with the access to Photos the app already has: full access, Photos and the album "Immuch360", then the viewer;
// limited or add-only access, Photos without an album (the page says where); never asked, the system asks once;
// refused, the file is kept in the app and offered to Save to Files; a photo or a video that Photos does not take while
// the access is there (a file it refuses, a Matroska or WebM video, which it never imports and is not asked about),
// kept in the app and said as such, never as no access; anything that is not a photo or a video, a settings .json
// included, kept in the app as a plain file, never opened; a kept file never replaces another, and kept files go after
// a week.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_ios_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_landing.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immich_mobile/platform/light_receive_ios_api.g.dart';
import 'package:path/path.dart' as p;

/// Photos at a given access: what it was asked, and the files it took (their name and bytes, read while it took them)
class FakePhotos implements LightPhotos {
  FakePhotos(this.now, {this.afterAsking, this.refuses = false, this.albumRefused = false});

  LightPhotosAccess now;

  /// The access the system's prompt gives
  final LightPhotosAccess? afterAsking;
  final bool refuses;
  final bool albumRefused;
  int asked = 0;

  /// Every file handed to Photos, taken or not
  int tried = 0;
  final saved = <({String name, Uint8List bytes, bool video, String? album})>[];

  @override
  Future<LightPhotosAccess> access() async => now;

  @override
  Future<LightPhotosAccess> requestAccess() async {
    asked++;
    if (now == LightPhotosAccess.notDetermined) {
      now = afterAsking ?? LightPhotosAccess.denied;
    }
    return now;
  }

  @override
  Future<LightPhotosSaved> save(String path, {required bool video, String? album}) async {
    tried++;
    if (refuses) {
      return LightPhotosSaved(inAlbum: false, error: 'PHPhotosErrorDomain 3302');
    }
    saved.add((name: p.basename(path), bytes: File(path).readAsBytesSync(), video: video, album: album));
    final inAlbum = album != null && !albumRefused;
    return LightPhotosSaved(assetId: 'ABCD-${saved.length}/L0/001', inAlbum: inAlbum);
  }
}

final _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(60, 7)]);
final _mp4 = Uint8List.fromList([0, 0, 0, 0x18, ...'ftypmp42'.codeUnits, ...List.filled(40, 1)]);
final _webm = Uint8List.fromList([0x1A, 0x45, 0xDF, 0xA3, ...List.filled(60, 2)]);

void main() {
  late Directory temp;
  late Directory kept;
  late Directory stage;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('light-receive-ios-landing');
    kept = Directory(p.join(temp.path, 'Library', 'Application Support', lightReceiveKeptFolder));
    stage = Directory(p.join(temp.path, 'tmp', 'light-receive-photos'));
  });

  tearDown(() => temp.deleteSync(recursive: true));

  IosLightLanding landing(FakePhotos photos) =>
      IosLightLanding(photos: photos, keptFolder: kept, stageFolder: stage, album: 'Immuch360');

  /// The library's checked file, under the name the store gave it
  File received(String name, Uint8List bytes) {
    final file = File(p.join(temp.path, 'store', name))..createSync(recursive: true);
    return file..writeAsBytesSync(bytes);
  }

  Future<LightLanded> land(IosLightLanding target, File file, String offered) async {
    final type = await lightReceivedTypeOfFile(file);
    return target.land(file, name: lightLandingName(offered, type), type: type);
  }

  test(
    'full access: the photo in Photos and in the album Immuch360, under the name of its content, then viewed',
    () async {
      final photos = FakePhotos(LightPhotosAccess.full);
      final landed = await land(landing(photos), received('holiday.bin', _jpeg), 'holiday.txt');
      expect(landed.status, LightLandStatus.landed);
      expect(landed.place, LightLandPlace.album);
      expect(landed.assetId, 'ABCD-1/L0/001');
      expect(landed.name, 'holiday.jpg');
      expect(photos.asked, 0, reason: 'nothing asked: the access is there');
      expect(photos.saved.single.name, 'holiday.jpg', reason: 'Photos reads the type from the name');
      expect(photos.saved.single.bytes, _jpeg);
      expect(photos.saved.single.album, 'Immuch360');
      expect(photos.saved.single.video, isFalse);
      expect(lightReceiveOpensViewer(landed), isTrue);
      expect(kept.existsSync(), isFalse, reason: 'nothing kept in the app');
      expect(stage.listSync(), isEmpty, reason: 'the copy Photos took from is gone');
    },
  );

  test('a video goes to Photos as a video', () async {
    final photos = FakePhotos(LightPhotosAccess.full);
    final landed = await land(landing(photos), received('clip.mp4', _mp4), 'clip.mp4');
    expect(landed.place, LightLandPlace.album);
    expect(photos.saved.single.video, isTrue);
    expect(photos.saved.single.name, 'clip.mp4');
  });

  test('limited and add-only access: in Photos without an album, said by the page, not opened', () async {
    for (final access in [LightPhotosAccess.limited, LightPhotosAccess.addOnly]) {
      final photos = FakePhotos(access);
      final landed = await land(landing(photos), received('photo.jpg', _jpeg), 'photo.jpg');
      expect(landed.status, LightLandStatus.landed, reason: '$access');
      expect(landed.place, LightLandPlace.photos, reason: '$access');
      expect(landed.assetId, isNotNull, reason: '$access');
      expect(photos.saved.single.album, isNull, reason: '$access: no album is asked, none can be found or made');
      expect(photos.asked, 0, reason: '$access');
      expect(lightReceiveOpensViewer(landed), isFalse, reason: '$access');
    }
  });

  test('full access but the album refused: in Photos without the album, said as such', () async {
    final photos = FakePhotos(LightPhotosAccess.full, albumRefused: true);
    final landed = await land(landing(photos), received('photo.jpg', _jpeg), 'photo.jpg');
    expect(landed.place, LightLandPlace.photos);
    expect(lightReceiveOpensViewer(landed), isFalse);
  });

  test('never asked: the system asks once, and the access given is the one used', () async {
    final granted = FakePhotos(LightPhotosAccess.notDetermined, afterAsking: LightPhotosAccess.full);
    var landed = await land(landing(granted), received('a.jpg', _jpeg), 'a.jpg');
    expect(granted.asked, 1);
    expect(landed.place, LightLandPlace.album);

    final limited = FakePhotos(LightPhotosAccess.notDetermined, afterAsking: LightPhotosAccess.limited);
    landed = await land(landing(limited), received('b.jpg', _jpeg), 'b.jpg');
    expect(limited.asked, 1);
    expect(landed.place, LightLandPlace.photos);
  });

  test(
    'no access to Photos: refused at the prompt, or before, the photo is kept in the app for Save to Files',
    () async {
      final refused = FakePhotos(LightPhotosAccess.notDetermined, afterAsking: LightPhotosAccess.denied);
      var landed = await land(landing(refused), received('c.bin', _jpeg), 'c.jpg');
      expect(refused.asked, 1, reason: 'asked once');
      expect(refused.saved, isEmpty);
      expect(landed.status, LightLandStatus.landed);
      expect(landed.place, LightLandPlace.kept);
      expect(landed.path, p.join(kept.path, 'c.jpg'));
      expect(File(landed.path!).readAsBytesSync(), _jpeg);
      expect(lightReceiveOpensViewer(landed), isFalse);

      final denied = FakePhotos(LightPhotosAccess.denied);
      landed = await land(landing(denied), received('d.jpg', _jpeg), 'd.jpg');
      expect(denied.asked, 0, reason: 'a refusal is never asked again by the app');
      expect(landed.place, LightLandPlace.kept);
    },
  );

  test('Photos refusing the file while the access is there: kept in the app, as not taken, not as no access', () async {
    for (final access in [LightPhotosAccess.full, LightPhotosAccess.limited, LightPhotosAccess.addOnly]) {
      final photos = FakePhotos(access, refuses: true);
      final landed = await land(landing(photos), received('e.bin', _jpeg), 'e-${access.name}.jpg');
      expect(photos.tried, 1, reason: '$access: Photos was given the file');
      expect(photos.asked, 0, reason: '$access');
      expect(landed.status, LightLandStatus.landed, reason: '$access');
      expect(landed.place, LightLandPlace.notTaken, reason: '$access: the access is there, Photos did not take it');
      expect(landed.path, p.join(kept.path, 'e-${access.name}.jpg'), reason: '$access');
      expect(File(landed.path!).readAsBytesSync(), _jpeg, reason: '$access');
      expect(lightReceiveOpensViewer(landed), isFalse, reason: '$access');
      expect(stage.listSync(), isEmpty, reason: '$access: the copy Photos was given is gone');
    }
  });

  test(
    'a Matroska or WebM video, which Photos does not import: kept in the app, Photos never asked nor given it',
    () async {
      for (final access in LightPhotosAccess.values) {
        final photos = FakePhotos(access, afterAsking: LightPhotosAccess.full);
        final landed = await land(landing(photos), received('clip.bin', _webm), 'clip-${access.name}.webm');
        expect(landed.status, LightLandStatus.landed, reason: '$access');
        expect(landed.place, LightLandPlace.notTaken, reason: '$access');
        expect(landed.name, 'clip-${access.name}.webm', reason: '$access');
        expect(File(landed.path!).readAsBytesSync(), _webm, reason: '$access');
        expect(photos.asked, 0, reason: '$access: no prompt for a file Photos would not take');
        expect(photos.tried, 0, reason: '$access');
        expect(lightReceiveOpensViewer(landed), isFalse, reason: '$access');
      }
    },
  );

  test('a plain file and a settings .json: kept in the app as plain files, never in Photos, never opened', () async {
    final photos = FakePhotos(LightPhotosAccess.full);
    final target = landing(photos);
    final notes = await land(target, received('notes.jpg', Uint8List.fromList('my notes\n'.codeUnits)), 'notes.jpg');
    expect(notes.place, LightLandPlace.kept);
    expect(notes.name, 'notes.jpg', reason: 'a plain file keeps its name');
    final settings = await land(
      target,
      received('immuch360-settings.json', Uint8List.fromList('{"format":"immuch360-settings","v":1}'.codeUnits)),
      'immuch360-settings.json',
    );
    expect(settings.place, LightLandPlace.kept);
    expect(settings.path, p.join(kept.path, 'immuch360-settings.json'));
    expect(photos.saved, isEmpty);
    expect(photos.asked, 0);
    expect(lightReceiveOpensViewer(settings), isFalse);
    // Under Application Support, never under Documents (the app's database is there and is never shared)
    expect(p.split(settings.path!), contains('Application Support'));
    expect(p.split(settings.path!), isNot(contains('Documents')));
  });

  test('a kept file never replaces another: the second takes a free name', () async {
    final target = landing(FakePhotos(LightPhotosAccess.denied));
    final first = await land(target, received('report.txt', Uint8List.fromList('one'.codeUnits)), 'report.txt');
    final second = await land(target, received('report.txt', Uint8List.fromList('two'.codeUnits)), 'report.txt');
    expect(first.name, 'report.txt');
    expect(second.name, 'report (1).txt');
    expect(File(first.path!).readAsStringSync(), 'one');
    expect(File(second.path!).readAsStringSync(), 'two');
  });

  test('kept files older than a week are deleted, the others stay', () async {
    final target = landing(FakePhotos(LightPhotosAccess.denied));
    kept.createSync(recursive: true);
    final now = DateTime(2026, 12, 23, 18);
    final old = File(p.join(kept.path, 'old.txt'))
      ..writeAsStringSync('old')
      ..setLastModifiedSync(now.subtract(const Duration(days: 8)));
    final recent = File(p.join(kept.path, 'recent.txt'))
      ..writeAsStringSync('recent')
      ..setLastModifiedSync(now.subtract(const Duration(days: 6)));
    await target.purge(now);
    expect(old.existsSync(), isFalse);
    expect(recent.existsSync(), isTrue);
    // No folder yet: nothing to do
    await landing(FakePhotos(LightPhotosAccess.denied)).purge(now);
  });

  test('Android lands with no place: its photos open in the viewer as before', () {
    expect(
      lightReceiveOpensViewer(LightLanded(status: LightLandStatus.landed, name: 'a.jpg', path: '/x', assetId: '1')),
      isTrue,
    );
  });
}
