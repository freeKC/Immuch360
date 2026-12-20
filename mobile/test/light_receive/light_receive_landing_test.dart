// Where a file received by light lands (lot VQ3-ANDROID-RX; plan of 17 December 2026, D10 and D21): the kind is read
// from the first bytes, never from the sender's name (a JPEG named .txt is a photo, a text named .jpg a plain file, a
// settings .json a plain file); a program or an installer is said as such; a photo or a video whose extension does not
// fit takes its content's; a file never lands over another, a second one of the same name gets a free name.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_landing.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:path/path.dart' as p;

Uint8List _bytes(List<int> head, [int rest = 64]) => Uint8List.fromList([...head, ...List.filled(rest, 0x41)]);

Uint8List _ftyp(String brand) => _bytes([0, 0, 0, 0x18, ...'ftyp'.codeUnits, ...brand.codeUnits, 0, 0, 0, 0]);

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('light-receive-landing-test'));
  tearDown(() => temp.deleteSync(recursive: true));

  test('photos and videos are recognised by their first bytes', () {
    final cases = {
      _bytes([0xFF, 0xD8, 0xFF, 0xE0]): ('image/jpeg', LightReceivedKind.photo),
      _bytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]): ('image/png', LightReceivedKind.photo),
      _bytes('GIF89a'.codeUnits): ('image/gif', LightReceivedKind.photo),
      _bytes([...'RIFF'.codeUnits, 1, 2, 3, 4, ...'WEBP'.codeUnits]): ('image/webp', LightReceivedKind.photo),
      _ftyp('heic'): ('image/heic', LightReceivedKind.photo),
      _ftyp('mif1'): ('image/heic', LightReceivedKind.photo),
      _ftyp('avif'): ('image/avif', LightReceivedKind.photo),
      _ftyp('isom'): ('video/mp4', LightReceivedKind.video),
      _ftyp('mp42'): ('video/mp4', LightReceivedKind.video),
      _ftyp('qt  '): ('video/quicktime', LightReceivedKind.video),
      _ftyp('3gp5'): ('video/3gpp', LightReceivedKind.video),
      _bytes([0x1A, 0x45, 0xDF, 0xA3]): ('video/x-matroska', LightReceivedKind.video),
    };
    for (final MapEntry(key: head, value: (mime, kind)) in cases.entries) {
      final type = lightReceivedTypeOf(head);
      expect(type.mimeType, mime, reason: '${head.take(12)}');
      expect(type.kind, kind, reason: mime);
      expect(type.isMedia, isTrue, reason: mime);
    }
  });

  test('anything else is a plain file: text, a settings file, a PDF, a zip, an empty file, an unknown ftyp', () {
    for (final head in [
      Uint8List.fromList('Hello, this is a note.'.codeUnits),
      Uint8List.fromList('{"format":"immuch360-settings","version":1}'.codeUnits),
      _bytes('%PDF-1.7'.codeUnits),
      _bytes([0x50, 0x4B, 0x03, 0x04]),
      Uint8List(0),
      Uint8List.fromList([0xFF, 0xD8]),
      _ftyp('crx '),
    ]) {
      final type = lightReceivedTypeOf(head);
      expect(type.kind, LightReceivedKind.file, reason: String.fromCharCodes(head.take(16)));
      expect(type.isMedia, isFalse);
      expect(type.mimeType, 'application/octet-stream');
    }
  });

  test(
    'the kind comes from the content, never from the name: a JPEG named .txt is a photo, a text named .jpg a file',
    () async {
      final jpeg = File(p.join(temp.path, 'holiday.txt'))..writeAsBytesSync(_bytes([0xFF, 0xD8, 0xFF, 0xE1], 4096));
      final text = File(p.join(temp.path, 'notes.jpg'))..writeAsStringSync('Not a photo at all');
      final jpegType = await lightReceivedTypeOfFile(jpeg);
      expect(jpegType.kind, LightReceivedKind.photo);
      expect(lightLandingName('holiday.txt', jpegType), 'holiday.jpg');
      final textType = await lightReceivedTypeOfFile(text);
      expect(textType.kind, LightReceivedKind.file);
      expect(lightLandingName('notes.jpg', textType), 'notes.jpg', reason: 'a plain file keeps its name');
    },
  );

  test('a settings .json received in photo mode is a plain file under its own name', () async {
    final settings = File('test/fixtures/settings_file/accounts_from_python.json');
    final type = await lightReceivedTypeOfFile(settings);
    expect(type.kind, LightReceivedKind.file);
    expect(lightLandingName('immuch360-settings.json', type), 'immuch360-settings.json');
  });

  test('a photo or a video keeps an extension that fits it, and takes its own otherwise', () {
    final jpeg = lightReceivedTypeOf(_bytes([0xFF, 0xD8, 0xFF]));
    expect(lightLandingName('IMG_0042.JPG', jpeg), 'IMG_0042.JPG');
    expect(lightLandingName('IMG_0042.jpeg', jpeg), 'IMG_0042.jpeg');
    expect(lightLandingName('IMG_0042', jpeg), 'IMG_0042.jpg');
    expect(lightLandingName('clip.mp4', jpeg), 'clip.jpg');
    expect(lightLandingName('  ', jpeg), 'received.jpg');
    final mov = lightReceivedTypeOf(_ftyp('qt  '));
    expect(lightLandingName('clip.MOV', mov), 'clip.MOV');
    expect(lightLandingName('clip.mp4', mov), 'clip.mov');
  });

  test('a program or an installer is said as such (D21); a photo or a document is not', () {
    for (final name in [
      'setup.exe',
      'Setup.EXE',
      'tool.msi',
      'run.bat',
      'run.cmd',
      'x.ps1',
      'x.vbs',
      'app.apk',
      'a.apks',
      'a.xapk',
      'x.desktop',
      'install.sh',
      'Some.app',
      'x.command',
      'x.pkg',
      'x.dmg',
    ]) {
      expect(lightReceiveIsExecutable(name), isTrue, reason: name);
    }
    for (final name in ['photo.jpg', 'notes.txt', 'report.pdf', 'exe', 'apk', 'settings.json', 'archive.zip']) {
      expect(lightReceiveIsExecutable(name), isFalse, reason: name);
    }
  });

  test('a free name beside a file of the same name: name (1).ext, then (2)', () {
    final taken = {'photo.jpg', 'photo (1).jpg', 'notes', 'archive.tar.gz'};
    expect(lightFreeName('new.jpg', taken.contains), 'new.jpg');
    expect(lightFreeName('photo.jpg', taken.contains), 'photo (2).jpg');
    expect(lightFreeName('notes', taken.contains), 'notes (1)');
    expect(lightFreeName('archive.tar.gz', taken.contains), 'archive.tar (1).gz');
  });

  test('the folder landing never overwrites: a second file of the same name gets a free name', () async {
    final landing = LightFolderLanding(
      mediaFolder: Directory(p.join(temp.path, 'Immuch360 album')),
      fileFolder: Directory(p.join(temp.path, 'Downloads', 'Immuch360')),
    );
    final jpeg = lightReceivedTypeOf(_bytes([0xFF, 0xD8, 0xFF]));
    final first = File(p.join(temp.path, 'first'))..writeAsStringSync('first');
    final second = File(p.join(temp.path, 'second'))..writeAsStringSync('second');
    final a = await landing.land(first, name: 'photo.jpg', type: jpeg);
    final b = await landing.land(second, name: 'photo.jpg', type: jpeg);
    expect(a.status, LightLandStatus.landed);
    expect(b.status, LightLandStatus.landed);
    expect(a.name, 'photo.jpg');
    expect(b.name, 'photo (1).jpg');
    expect(File(a.path!).readAsStringSync(), 'first', reason: 'the first file is untouched');
    expect(File(b.path!).readAsStringSync(), 'second');
    expect(p.dirname(a.path!), p.join(temp.path, 'Immuch360 album'));
    final note = await landing.land(first, name: 'photo.jpg', type: LightReceivedType.file);
    expect(note.path, p.join(temp.path, 'Downloads', 'Immuch360', 'photo.jpg'), reason: 'a plain file to Downloads');
  });
}
