// ignore_for_file: avoid_slow_async_io

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/platform/view_intent_api.g.dart';
import 'package:immich_mobile/services/view_intent.service.dart';
import 'package:mocktail/mocktail.dart';

class MockViewIntentHostApi extends Mock implements ViewIntentHostApi {}

void main() {
  late MockViewIntentHostApi hostApi;
  late ViewIntentService service;
  late Directory tempRoot;
  late Directory cacheDir;

  final attachment = ViewIntentPayload(path: '/tmp/file.jpg', mimeType: 'image/jpeg', localAssetId: '42');

  setUp(() {
    hostApi = MockViewIntentHostApi();
    tempRoot = Directory.systemTemp.createTempSync('view-intent-root');
    cacheDir = Directory('${tempRoot.path}/cache')..createSync();
    service = ViewIntentService(hostApi, temporaryDirectory: () async => cacheDir);
  });

  tearDown(() async {
    clearInteractions(hostApi);
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('consumeViewIntent returns null when no attachment', () async {
    when(() => hostApi.consumeViewIntent()).thenAnswer((_) async => null);

    final result = await service.consumeViewIntent();

    expect(result, isNull);
    verify(() => hostApi.consumeViewIntent()).called(1);
  });

  test('consumeViewIntent returns attachment when present', () async {
    when(() => hostApi.consumeViewIntent()).thenAnswer((_) async => attachment);

    final result = await service.consumeViewIntent();

    expect(result, attachment);
    verify(() => hostApi.consumeViewIntent()).called(1);
  });

  test('consumeViewIntent swallows host api errors', () async {
    when(() => hostApi.consumeViewIntent()).thenThrow(Exception('boom'));

    final result = await service.consumeViewIntent();

    expect(result, isNull);
    verify(() => hostApi.consumeViewIntent()).called(1);
  });

  test('setManagedTempFilePath cleans previous managed temp file', () async {
    final firstFile = File('${cacheDir.path}/view_intent_first.jpg')..writeAsStringSync('first');
    final secondFile = File('${cacheDir.path}/view_intent_second.jpg')..writeAsStringSync('second');

    await service.setManagedTempFilePath(firstFile.path);
    await service.setManagedTempFilePath(secondFile.path);

    expect(await firstFile.exists(), isFalse);
    expect(await secondFile.exists(), isTrue);

    await service.cleanupManagedTempFile();
    expect(await secondFile.exists(), isFalse);
  });

  test('cleanupTempFile ignores non-managed paths', () async {
    final nonManagedFile = File('${tempRoot.path}/plain_file.jpg')..writeAsStringSync('content');

    await service.cleanupTempFile(nonManagedFile.path);

    expect(await nonManagedFile.exists(), isTrue);
  });

  test('a file of the user named like a copy, in a folder named cache elsewhere, is never deleted', () async {
    // Opened with the app by its path ("Open with"), then another file opened after it
    final elsewhere = Directory('${tempRoot.path}/Movies/cache')..createSync(recursive: true);
    final userFile = File('${elsewhere.path}/view_intent_x.mp4')..writeAsStringSync("the user's video");
    final copy = File('${cacheDir.path}/view_intent_copy.mp4')..writeAsStringSync('copy');

    await service.setManagedTempFilePath(userFile.path);
    await service.setManagedTempFilePath(copy.path);
    await service.cleanupTempFile(userFile.path);

    expect(await userFile.exists(), isTrue);

    // The app's own copy still goes
    await service.cleanupManagedTempFile();
    expect(await copy.exists(), isFalse);
  });

  test("a file named like a copy in a sub folder of the app's cache is not one of its copies", () async {
    final inner = Directory('${cacheDir.path}/cache')..createSync();
    final other = File('${inner.path}/view_intent_y.jpg')..writeAsStringSync('other');

    await service.cleanupTempFile(other.path);

    expect(await other.exists(), isTrue);
  });

  test('the copy of a file shared to the app, opened in the viewer, goes too; the file of a user never', () async {
    final copy = File('${cacheDir.path}/shared_to_app/a/clip.mp4')..createSync(recursive: true);
    final userFile = File('${tempRoot.path}/shared_to_app/a/clip.mp4')..createSync(recursive: true);

    await service.setManagedTempFilePath(copy.path);
    await service.cleanupStaleTempFiles();
    expect(await copy.exists(), isTrue, reason: 'on screen');
    await service.setManagedTempFilePath(userFile.path);
    expect(await copy.parent.exists(), isFalse);

    await service.cleanupManagedTempFile();
    expect(await userFile.exists(), isTrue);
  });

  test('cleanupStaleTempFiles removes view-intent temp files and keeps unrelated files', () async {
    final firstFile = File('${cacheDir.path}/view_intent_first.jpg')..writeAsStringSync('first');
    final secondFile = File('${cacheDir.path}/view_intent_second.jpg')..writeAsStringSync('second');
    final unrelatedFile = File('${cacheDir.path}/plain_file.jpg')..writeAsStringSync('plain');

    await service.cleanupStaleTempFiles();

    expect(await firstFile.exists(), isFalse);
    expect(await secondFile.exists(), isFalse);
    expect(await unrelatedFile.exists(), isTrue);
  });

  test('returnToCaller asks the platform, and an error leaves the app where it is', () async {
    when(() => hostApi.returnToCaller()).thenAnswer((_) async {});
    await service.returnToCaller();
    verify(() => hostApi.returnToCaller()).called(1);

    when(() => hostApi.returnToCaller()).thenThrow(Exception('no activity'));
    await expectLater(service.returnToCaller(), completes);
  });
}
