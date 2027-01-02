// The share sheet for the files of the app. On Android share_plus copied each file on the main thread, which held the
// app for as long as a long video took: the app makes the copies itself, and hands them over ready.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/services/share_files.dart';
import 'package:immich_mobile/services/shared_copies.service.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const sharePlus = MethodChannel('dev.fluttercommunity.plus/share');
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  late Directory root;
  late Directory cache;
  late List<Map<Object?, Object?>> opened;
  late List<MethodCall> sharePlusCalls;
  late AndroidShareSheet sheet;

  Directory sent() => Directory('${cache.path}/share_plus');

  setUp(() {
    root = Directory.systemTemp.createTempSync('share-files');
    cache = Directory('${root.path}/cache')..createSync();
    opened = [];
    sharePlusCalls = [];
    sheet = AndroidShareSheet(copies: SharedCopies(cache: () async => cache));
    messenger
      ..setMockMethodCallHandler(pathProvider, (_) async => cache.path)
      ..setMockMethodCallHandler(AndroidShareSheet.channel, (call) async {
        opened.add(call.arguments as Map<Object?, Object?>);
        return null;
      })
      ..setMockMethodCallHandler(sharePlus, (call) async {
        sharePlusCalls.add(call);
        return 'success';
      });
  });

  tearDown(() {
    messenger
      ..setMockMethodCallHandler(pathProvider, null)
      ..setMockMethodCallHandler(AndroidShareSheet.channel, null)
      ..setMockMethodCallHandler(sharePlus, null);
    root.deleteSync(recursive: true);
  });

  File write(String path, [int length = 4]) => File('${root.path}/$path')
    ..createSync(recursive: true)
    ..writeAsBytesSync(Uint8List(length)..setAll(0, [for (var i = 0; i < length && i < 99999; i++) i % 251]));

  FileToShare file(File file, {bool move = false}) => (path: file.path, mimeType: null, move: move);

  List<String> paths() => (opened.single['paths']! as List).cast<String>();

  test('a file of the gallery is copied whole, its progress told, and stays', () async {
    final video = write('DCIM/clip.mp4', 3 * AndroidShareSheet.copyPart + 5);
    final progress = <double>[];

    expect(await sheet.share([file(video)], onProgress: progress.add), isTrue);

    final copy = File(paths().single);
    expect(p.isWithin(sent().path, copy.path), isTrue, reason: 'where the other app may read it');
    expect(p.basename(copy.path), 'clip.mp4');
    expect(copy.readAsBytesSync(), video.readAsBytesSync());
    expect(progress, hasLength(4));
    expect(progress, orderedEquals([...progress]..sort()));
    expect(progress.last, 1);
    expect(opened.single['mimeType'], 'video/mp4');
  });

  test('a download is moved, not copied', () async {
    final download = write('cache/share-original-1/clip.mp4');
    await sheet.share([file(download, move: true)]);
    expect(download.existsSync(), isFalse);
    expect(File(paths().single).lengthSync(), 4);
  });

  test('two files of the same name both arrive', () async {
    await sheet.share([file(write('a/IMG.jpg', 1)), file(write('b/IMG.jpg', 2))]);
    expect(paths().map(p.basename), ['IMG.jpg', 'IMG.jpg']);
    expect(paths().map((path) => File(path).lengthSync()), [1, 2]);
  });

  test('stopped during the copy: no sheet, nothing left, the file stays', () async {
    final video = write('DCIM/clip.mp4', 3 * AndroidShareSheet.copyPart);
    final download = write('cache/share-original-1/other.mp4');
    var parts = 0;
    final shared = await sheet.share(
      [file(download, move: true), file(video)],
      onProgress: (_) => parts++,
      stopped: () => parts > 0,
    );
    expect(shared, isFalse);
    expect(parts, 1, reason: 'not at the end of the copy');
    expect(download.existsSync(), isTrue);
    expect(opened, isEmpty);
    expect(sent().listSync(), isEmpty);
    expect(video.existsSync(), isTrue);
  });

  for (final givenUp in [false, true]) {
    test(
      'the app left during the copy: the sheet opens when the user comes back${givenUp ? ', not once given up' : ''}',
      () async {
        final binding = WidgetsBinding.instance;
        void become(List<AppLifecycleState> states) => states.forEach(binding.handleAppLifecycleStateChanged);
        become([
          AppLifecycleState.resumed,
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]);
        var stop = false;
        final shared = sheet.share([file(write('a.jpg'))], stopped: () => stop);
        for (var i = 0; i < 100 && (!sent().existsSync() || sent().listSync(recursive: true).length < 3); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(opened, isEmpty);

        stop = givenUp;
        become([AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
        expect(await shared, !givenUp);
        expect(opened, hasLength(givenUp ? 0 : 1));
        expect(sent().listSync(), hasLength(givenUp ? 0 : 1));
      },
    );
  }

  test('a file that cannot be read, or a sheet that does not open, is told and leaves nothing', () async {
    final earlier = write('cache/share_plus/sent_1/0/before.mp4');
    final missing = (path: '${root.path}/gone.mp4', mimeType: null, move: false);
    await expectLater(sheet.share([missing]), throwsA(isA<FileSystemException>()));
    messenger.setMockMethodCallHandler(
      AndroidShareSheet.channel,
      (_) async => throw PlatformException(code: 'no_activity'),
    );
    await expectLater(sheet.share([file(write('a.jpg'))]), throwsA(isA<PlatformException>()));
    expect(sent().listSync().map((entry) => p.basename(entry.path)), ['sent_1']);
    expect(earlier.existsSync(), isTrue, reason: 'another app may still read it');
  });

  test('an earlier share stays an hour, and gives its room when the storage is full', () async {
    final old = write('cache/share_plus/before.mp4');
    Process.runSync('touch', ['-d', '2 hours ago', old.path]);
    final recent = write('cache/share_plus/sent_1/0/recent.mp4');

    await sheet.share([file(write('a.jpg'))]);
    expect(old.existsSync(), isFalse);
    expect(recent.existsSync(), isTrue);

    var tries = 0;
    opened.clear();
    final full = AndroidShareSheet(
      copies: SharedCopies(cache: () async => cache),
      copy: (source, target, check, onCopied) async {
        tries++;
        if (recent.existsSync()) {
          throw const FileSystemException('write failed', '', OSError('No space left on device', 28));
        }
        target.writeAsBytesSync(source.readAsBytesSync());
      },
    );
    expect(await full.share([file(write('b.jpg'))]), isTrue);
    expect(tries, 2);
    expect(sent().listSync(), hasLength(1));
    expect(File(paths().single).existsSync(), isTrue);
  });

  test('the type of a share of several files, as share_plus told it', () {
    expect(AndroidShareSheet.commonMimeType(['image/jpeg', 'image/jpeg']), 'image/jpeg');
    expect(AndroidShareSheet.commonMimeType(['image/jpeg', 'image/png']), 'image/*');
    expect(AndroidShareSheet.commonMimeType(['image/jpeg', 'video/mp4', 'image/jpeg']), '*/*');
  });

  test('a file of the app (a log, a settings file): on Android by the app, its type and text kept', () async {
    final settings = write('settings.json');
    await shareFiles(
      [XFile(settings.path, mimeType: 'application/json')],
      text: 'text',
      subject: 'subject',
    );
    expect(sharePlusCalls, isEmpty);
    expect(opened.single, containsPair('mimeType', 'application/json'));
    expect(opened.single, containsPair('text', 'text'));
    expect(opened.single, containsPair('subject', 'subject'));
    expect(settings.existsSync(), isTrue);
  });

  test('on iPhone it stays with share_plus', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final settings = write('settings.json');
    await shareFiles([XFile(settings.path)], subject: 'subject', origin: const Rect.fromLTWH(0, 0, 1, 1));
    expect(opened, isEmpty);
    final arguments = sharePlusCalls.single.arguments as Map;
    expect(arguments['paths'], [settings.path]);
    expect(arguments['subject'], 'subject');
  });
}
