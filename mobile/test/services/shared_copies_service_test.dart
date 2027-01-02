// The copies Android makes of the files shared to the app and from it: deleted once not needed, and nothing else is.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/services/shared_copies.service.dart';

void main() {
  late Directory root;
  late Directory cache;
  late SharedCopies copies;
  final now = DateTime(2027, 1, 2, 12);

  setUp(() {
    root = Directory.systemTemp.createTempSync('shared-copies');
    cache = Directory('${root.path}/cache')..createSync();
    copies = SharedCopies(cache: () async => cache, now: () => now);
  });

  tearDown(() => root.deleteSync(recursive: true));

  File write(String path, {Duration age = Duration.zero}) => File('${root.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync('content')
    ..setLastModifiedSync(now.subtract(age));

  test('the copy of a shared file goes with its folder, the others stay', () async {
    final copy = write('cache/shared_to_app/a/clip.mp4');
    final other = write('cache/shared_to_app/b/clip.mp4');

    await copies.discard([copy.path]);

    expect(copy.parent.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
    await expectLater(copies.discard([copy.path]), completes, reason: 'gone already');
  });

  test('a file of the user, or any other file of the cache, is never deleted', () async {
    final kept = [
      // Shared by its own path
      write('sdcard/DCIM/Camera/clip.mp4'),
      // A folder of that name elsewhere
      write('sdcard/shared_to_app/a/clip.mp4'),
      // Other files of the cache, and of the folder of the copies, which are not where a copy is
      write('cache/clip.mp4'),
      write('cache/share_plus/sent_1/0/clip.mp4'),
      write('cache/shared_to_app/clip.mp4'),
      write('cache/shared_to_app/a/b/clip.mp4'),
      write('sdcard/clip.mp4'),
    ];

    await copies.discard([
      for (final file in kept) file.path,
      '${cache.path}/shared_to_app/a/../../../sdcard/clip.mp4',
      // Names the folder of the copies, not a copy
      '${cache.path}/shared_to_app/a/..',
    ]);

    for (final file in kept) {
      expect(file.existsSync(), isTrue, reason: file.path);
    }
  });

  test('at the start, what both folders hold for more than a day goes', () async {
    const old = Duration(hours: 25);
    final gone = [
      write('cache/shared_to_app/a/clip.mp4', age: old),
      write('cache/share_plus/sent_1/0/clip.mp4', age: old),
      // As share_plus left it before
      write('cache/share_plus/clip.mp4', age: old),
    ];
    final kept = [
      write('cache/shared_to_app/b/clip.mp4', age: const Duration(hours: 23)),
      write('cache/share_plus/sent_2/0/clip.mp4', age: const Duration(hours: 23)),
      write('cache/clip.mp4', age: old),
      write('cache/other/a/clip.mp4', age: old),
    ];
    // The time of a folder is the one of its last entry, not of the clock of this test
    Process.runSync('touch', ['-d', '2026-12-31', '${cache.path}/shared_to_app/a']);
    Process.runSync('touch', ['-d', '2026-12-31', '${cache.path}/share_plus/sent_1/0']);
    Process.runSync('touch', ['-d', '2026-12-31', '${cache.path}/share_plus/sent_1']);
    Process.runSync('touch', ['-d', '2026-12-31', '${cache.path}/shared_to_app/b']);

    await copies.discardOld();

    for (final file in gone) {
      expect(file.existsSync(), isFalse, reason: file.path);
    }
    for (final file in kept) {
      expect(file.existsSync(), isTrue, reason: file.path);
    }
  });

  test('a start with no copy at all goes on', () async {
    await expectLater(copies.discardOld(), completes);
    final broken = SharedCopies(cache: () async => throw const FileSystemException('no cache'));
    await expectLater(broken.discardOld(), completes);
    await expectLater(broken.discard(['/x']), completes);
  });
}
