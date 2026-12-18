// The calls of macOS of mac_file_system.dart on a real Mac, against what the command line tools of macOS say of the
// same files and volumes: the flags of a file (chflags), the file system of a path and the mounted ones (mount), the
// UUID of a volume (diskutil). Run by the macOS job of the Desktop CI; skipped elsewhere.
@TestOn('mac-os')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/library/mac_file_system.dart';
import 'package:path/path.dart' as p;

// sys/vnode.h
const _objectLink = 5;

void main() {
  late Directory dir;
  final system = MacFileSystem.instance;

  setUp(() => dir = Directory.systemTemp.createTempSync('mac_file_system_test_'));
  tearDown(() => dir.deleteSync(recursive: true));

  String run(String executable, List<String> arguments) {
    final result = Process.runSync(executable, arguments);
    expect(result.exitCode, 0, reason: '$executable ${arguments.join(' ')}: ${result.stderr}');
    return '${result.stdout}';
  }

  test('the type and the flags of a file, a folder and a link, the link not followed', () {
    final file = File(p.join(dir.path, 'IMG_1.JPG'))..writeAsBytesSync([1, 2, 3]);
    final folder = Directory(p.join(dir.path, 'Photos'))..createSync();
    final link = Link(p.join(dir.path, 'link'))..createSync(file.path);

    expect(system.flagsOf(file.path), (type: macObjectFile, flags: 0));
    expect(system.flagsOf(folder.path), (type: macObjectDirectory, flags: 0));
    expect(system.flagsOf(link.path)!.type, _objectLink);
    expect(system.flagsOf(p.join(dir.path, 'missing')), isNull);

    // The flag the Finder's "hidden" sets, read in the same word as SF_DATALESS
    run('chflags', ['hidden', file.path]);
    expect(system.flagsOf(file.path)!.flags & macHiddenFlag, isNonZero);
    expect(system.flagsOf(file.path)!.flags & macDatalessFlag, 0);
    expect(system.flagsOf(link.path)!.flags & macHiddenFlag, 0);
  });

  test('the file system of a path and the mounted file systems, as mount lists them', () {
    final root = system.mountOf('/')!;
    expect((root.mountPoint, root.fsType, root.local), ('/', 'apfs', true));
    // The user's folders are on the data volume of the startup disk
    expect(system.mountOf(Platform.environment['HOME']!)!.mountPoint, '/System/Volumes/Data');
    expect(system.mountOf(p.join(dir.path, 'missing')), isNull);

    final mounts = system.mounts();
    final listed = RegExp(r' on (/.*) \(').allMatches(run('/sbin/mount', const [])).map((match) => match.group(1));
    expect(mounts.map((mount) => mount.mountPoint), containsAll(listed));
    expect(mounts.map((mount) => mount.mountPoint), containsAll(['/', '/System/Volumes/Data']));
    expect(mounts.firstWhere((mount) => mount.mountPoint == '/').fsType, 'apfs');
  });

  test('the UUID of a volume is the one diskutil shows', () {
    for (final mountPoint in ['/', '/System/Volumes/Data']) {
      final plist = run('diskutil', ['info', '-plist', mountPoint]);
      final uuid = RegExp(r'<key>VolumeUUID</key>\s*<string>([^<]+)</string>').firstMatch(plist)!.group(1)!;
      expect(system.volumeUuidOf(mountPoint), uuid.toUpperCase(), reason: mountPoint);
    }
    expect(system.volumeUuidOf(p.join(dir.path, 'missing')), isNull);
  });
}
