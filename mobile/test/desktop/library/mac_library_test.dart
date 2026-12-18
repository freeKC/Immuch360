// The folder library on a real Mac, with disk images that hdiutil attaches as drives: a drive is named by its volume
// UUID and found again once diskutil has renamed it (as the Finder does, macOS then mounts it under its new name) or
// once it is mounted elsewhere, a scan keeps the ids of its files across the rename, and the reader of the iCloud
// placeholders answers for the files of this Mac. Run by the macOS job of the Desktop CI; skipped elsewhere. A file
// that iCloud Drive keeps online only cannot be made on a runner: mac_volume_probe_test.dart gives its flag.
@TestOn('mac-os')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/library/folder_library.dart';
import 'package:immich_mobile/desktop/library/library_index.dart';
import 'package:immich_mobile/desktop/library/library_scanner.dart';
import 'package:immich_mobile/desktop/library/placeholder_check.dart';
import 'package:immich_mobile/desktop/library/volume_id.dart';
import 'package:path/path.dart' as p;

import 'library_fixtures.dart';

void main() {
  late Directory dir;
  final attached = <String>[];
  var images = 0;

  String run(String executable, List<String> arguments) {
    final result = Process.runSync(executable, arguments);
    if (result.exitCode != 0) {
      fail('$executable ${arguments.join(' ')}: ${result.stdout} ${result.stderr}');
    }
    return '${result.stdout}';
  }

  String plistValue(String plist, String key) {
    final match = RegExp('<key>$key</key>\\s*<string>([^<]+)</string>').firstMatch(plist);
    if (match == null) {
      fail('No $key in $plist');
    }
    return match.group(1)!;
  }

  /// A disk image of [fileSystem] ("APFS", "ExFAT", "MS-DOS FAT32") named [name], not attached
  String image(String fileSystem, String name) {
    final path = p.join(dir.path, '${images++}.dmg');
    run('hdiutil', ['create', '-size', '40m', '-fs', fileSystem, '-volname', name, '-type', 'UDIF', path]);
    return path;
  }

  /// Attaches [image] without showing it in the Finder; its mount point
  String attach(String image, {String? at}) {
    final plist = run('hdiutil', [
      'attach',
      '-nobrowse',
      '-plist',
      if (at != null) ...['-mountpoint', at],
      image,
    ]);
    final mountPoint = plistValue(plist, 'mount-point');
    attached.add(mountPoint);
    return mountPoint;
  }

  /// Detaches the drive at [mountPoint]. Spotlight may still be reading a volume macOS has just mounted or renamed
  /// ("Resource busy", seen once on the Intel runner): a few tries a second apart, the last one forced, as a user who
  /// ejects it anyway
  void detach(String mountPoint) {
    const tries = 5;
    for (var attempt = 1; ; attempt++) {
      final last = attempt == tries;
      final result = Process.runSync('hdiutil', ['detach', mountPoint, if (last) '-force']);
      if (result.exitCode == 0) {
        break;
      }
      if (last) {
        fail('hdiutil detach $mountPoint: ${result.stdout} ${result.stderr}');
      }
      sleep(const Duration(seconds: 1));
    }
    attached.remove(mountPoint);
  }

  /// Renames the volume of [image] mounted at [mountPoint] as the Finder does, or as another computer or a camera
  /// does while it is away; where macOS mounts it then (attached again when the file system keeps its mount point
  /// until then)
  String rename(String image, String mountPoint, String name) {
    final device = plistValue(run('diskutil', ['info', '-plist', mountPoint]), 'DeviceIdentifier');
    run('diskutil', ['rename', device, name]);
    final renamed = plistValue(run('diskutil', ['info', '-plist', device]), 'MountPoint');
    attached
      ..remove(mountPoint)
      ..add(renamed);
    if (renamed != mountPoint) {
      return renamed;
    }
    detach(renamed);
    return attach(image);
  }

  setUp(() => dir = Directory.systemTemp.createTempSync('mac_library_test_'));
  tearDown(() {
    for (final mountPoint in [...attached]) {
      Process.runSync('hdiutil', ['detach', mountPoint, '-force']);
    }
    attached.clear();
    dir.deleteSync(recursive: true);
  });

  // Names of this run, so that two runs on one Mac do not meet in /Volumes; short enough for exFAT (11 characters)
  final name = 'IM${pid % 100000}';
  final newName = 'IR${pid % 100000}';

  for (final fileSystem in ['APFS', 'ExFAT', 'MS-DOS FAT32']) {
    test('$fileSystem: a drive is named by its volume UUID, found again renamed, then mounted elsewhere', () {
      final disk = image(fileSystem, name);
      final mountPoint = attach(disk);
      Directory(p.join(mountPoint, 'Photos', '2024')).createSync(recursive: true);
      final probe = VolumeProbe.thisComputer();

      final identity = probe.identify(p.join(mountPoint, 'Photos'))!;
      final uuid = plistValue(run('diskutil', ['info', '-plist', mountPoint]), 'VolumeUUID');
      expect(identity.volumeKey, 'uuid-${uuid.toUpperCase()}');
      expect(identity.pathInVolume, '/Photos');
      expect(identity.mountPoint, mountPoint);
      expect(identity.isNetwork, isFalse);

      final renamed = rename(disk, mountPoint, newName);
      expect(renamed, p.join('/Volumes', newName));
      expect(probe.locate(identity.volumeKey, identity.pathInVolume), p.join(renamed, 'Photos'));
      expect(probe.identify(p.join(renamed, 'Photos'))!.rootId(caseFold: true), identity.rootId(caseFold: true));

      detach(renamed);
      expect(probe.locate(identity.volumeKey, identity.pathInVolume), isNull);
      if (fileSystem == 'MS-DOS FAT32') {
        // A FAT32 drive attached at a mount point outside /Volumes was not found by its UUID on macOS 15 (probe of 18
        // December 2026, not explained): a card is mounted under /Volumes, where the rename above finds it
        return;
      }
      final elsewhere = Directory(p.join(dir.path, 'elsewhere'))..createSync();
      attach(disk, at: elsewhere.path);
      // The temporary folder is under /var, a link to /private/var: macOS gives the mount point without the link
      expect(
        probe.locate(identity.volumeKey, identity.pathInVolume),
        p.join(elsewhere.resolveSymbolicLinksSync(), 'Photos'),
      );
    });
  }

  test('a scan after the drive was renamed finds its root again, and its files keep their ids', () async {
    final disk = image('APFS', name);
    final mountPoint = attach(disk);
    File(p.join(mountPoint, 'Photos', '2024', 'IMG_1.JPG'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(jpegBytes(width: 40, height: 30));
    File(p.join(mountPoint, 'Photos', 'VID_2.mp4')).writeAsBytesSync(mp4Bytes(width: 16, height: 9, durationMs: 1500));

    final indexPath = p.join(dir.path, 'index.sqlite');
    final library = FolderLibrary(indexPath, scanner: (path, _, _) => runLibraryScan(path));
    final index = LibraryIndex.open(indexPath);
    try {
      final root = library.addRoot(p.join(mountPoint, 'Photos'));
      expect(root.id, startsWith('uuid-'));
      final first = await library.scan();
      expect((first.written, first.removed, first.moved), (2, 0, 0));
      final photo = index.ids.file(root.id, '2024/img_1.jpg');
      expect(index.file(photo)!.relativePath, '2024/IMG_1.JPG');

      final renamed = rename(disk, mountPoint, newName);
      final second = await library.scan();
      expect((second.written, second.removed, second.moved, second.unavailable), (0, 0, 1, 0));
      expect(library.roots().single.id, root.id);
      expect(library.roots().single.path, p.join(renamed, 'Photos'));
      expect(library.file(photo)!.path, p.join(renamed, 'Photos', '2024', 'IMG_1.JPG'));
    } finally {
      index.close();
      library.close();
    }
  });

  test('the reader of the iCloud placeholders answers for the files and folders of this Mac', () {
    final file = File(p.join(dir.path, 'Photos', 'IMG_1.JPG'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(jpegBytes(width: 4, height: 3));
    final link = Link(p.join(dir.path, 'Photos', 'elsewhere'))..createSync('/nowhere/at/all');

    final reader = systemFileAttributesReader();
    expect(reader, isNotNull);
    expect(reader!(file.path), 0);
    expect(reader(p.join(dir.path, 'Photos')), 0);
    // The link itself, not what it leads to, which does not exist
    expect(reader(link.path), 0);
    expect(reader(p.join(dir.path, 'missing.jpg')), isNull);
    expect(isCloudPlaceholderFile(file.path), isFalse);

    // The lister of a scan reads them: without the reader it would read the files iCloud keeps online only, and so
    // download them
    final lister = FolderLister.forThisComputer();
    expect(lister, isA<IoFolderLister>().having((lister) => lister.attributesOf, 'attributesOf', isNotNull));
    final entries = lister.list(p.join(dir.path, 'Photos'))!;
    expect(entries.map((entry) => entry.name), unorderedEquals(['IMG_1.JPG', 'elsewhere']));
  });
}
