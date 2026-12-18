// The macOS volumes and iCloud placeholders of the folder library, with the calls of macOS given by the test: a drive
// by its volume UUID, found again under its new name or mount point, the startup disk and the shares by their mount
// point as before, a root added by an earlier build keeping the ids it gave, and the SF_DATALESS flag as the
// attributes Windows gives a placeholder. The same calls on a real Mac: mac_library_test.dart.
@TestOn('!windows')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/library/folder_library.dart';
import 'package:immich_mobile/desktop/library/folder_roots.dart';
import 'package:immich_mobile/desktop/library/mac_file_system.dart';
import 'package:immich_mobile/desktop/library/placeholder_check.dart';
import 'package:immich_mobile/desktop/library/volume_id.dart';
import 'package:path/path.dart' as p;

const _uuid = '1F2E3D4C-5B6A-4978-8695-A4B3C2D1E0F9';

/// A Mac whose mounts and volume UUIDs the test sets
class _FakeMac {
  final mounts = <MacMountedVolume>[
    const MacMountedVolume(mountPoint: '/', fsType: 'apfs', local: true),
    const MacMountedVolume(mountPoint: '/System/Volumes/Data', fsType: 'apfs', local: true),
  ];
  final uuids = <String, String>{'/': 'AAAAAAAA-0000-0000-0000-000000000001'};

  MacMountedVolume? mountOf(String path) {
    MacMountedVolume? best;
    for (final mount in mounts) {
      final holds = mount.mountPoint == '/' || mount.mountPoint == path || p.posix.isWithin(mount.mountPoint, path);
      if (holds && (best == null || mount.mountPoint.length > best.mountPoint.length)) {
        best = mount;
      }
    }
    return best;
  }

  MacVolumeProbe get probe =>
      MacVolumeProbe(MacVolumeCalls(mountOf: mountOf, mounts: () => mounts, uuidOf: (mount) => uuids[mount]));

  void mount(String mountPoint, {String fsType = 'exfat', bool local = true, String? uuid}) {
    mounts.add(MacMountedVolume(mountPoint: mountPoint, fsType: fsType, local: local));
    if (uuid != null) {
      uuids[mountPoint] = uuid;
    }
  }

  void unmount(String mountPoint) {
    mounts.removeWhere((mount) => mount.mountPoint == mountPoint);
    uuids.remove(mountPoint);
  }
}

void main() {
  group('the volume of a folder on macOS', () {
    test('a drive by its volume UUID, with the name an earlier build gave it', () {
      final mac = _FakeMac()..mount('/Volumes/X4 Card', uuid: _uuid.toLowerCase());
      final identity = mac.probe.identify('/Volumes/X4 Card/DCIM/100GOPRO')!;
      expect(identity.volumeKey, 'uuid-$_uuid');
      expect(identity.mountPoint, '/Volumes/X4 Card');
      expect(identity.pathInVolume, '/DCIM/100GOPRO');
      expect(identity.isNetwork, isFalse);
      expect(identity.rootId(caseFold: true), 'uuid-$_uuid:/dcim/100gopro');
      expect(identity.former!.volumeKey, 'mnt-/Volumes/X4 Card');
      expect(identity.former!.rootId(caseFold: true), 'mnt-/Volumes/X4 Card:/dcim/100gopro');
      expect(mac.probe.identify('/Volumes/X4 Card')!.pathInVolume, '/');
    });

    test('the startup disk, a share, a volume without a UUID and a path through a link keep the mount point', () {
      final mac = _FakeMac()
        ..mount('/Volumes/photos', fsType: 'smbfs', local: false, uuid: _uuid)
        ..mount('/Volumes/Old Disk', fsType: 'msdos');
      for (final path in [
        '/Users/me/Pictures',
        '/System/Volumes/Data/Users/me/Pictures',
        '/Volumes/photos/2024',
        '/Volumes/Old Disk/DCIM',
      ]) {
        final identity = mac.probe.identify(path)!;
        final before = const MountPathVolumeProbe().identify(path)!;
        expect(identity.volumeKey, before.volumeKey, reason: path);
        expect(identity.pathInVolume, before.pathInVolume, reason: path);
        expect(identity.former, isNull, reason: path);
      }
      expect(mac.probe.identify('/Users/me/Pictures')!.volumeKey, 'mnt-/');

      // statfs follows the link to the drive, whose mount point is not in the path
      final throughLink = _FakeMac()..mount('/Volumes/Footage', uuid: _uuid);
      final linked = MacVolumeProbe(
        MacVolumeCalls(
          mountOf: (path) => throughLink.mountOf('/Volumes/Footage/2024'),
          mounts: () => throughLink.mounts,
          uuidOf: (mount) => throughLink.uuids[mount],
        ),
      ).identify('/Users/me/Footage/2024')!;
      expect(linked.volumeKey, 'mnt-/');
    });

    test('a share is a network volume, rescanned now and then rather than watched, under the name it had', () {
      final mac = _FakeMac()
        ..mount('/Volumes/photos', fsType: 'smbfs', local: false, uuid: _uuid)
        ..mount('/Volumes/nas', fsType: 'nfs', local: false)
        ..mount('/Volumes/old', fsType: 'afpfs', local: false)
        ..mount('/Volumes/cloud', fsType: 'webdav', local: false)
        ..mount('/Users/me/nas', fsType: 'nfs', local: false)
        ..mount('/Volumes/Card', uuid: _uuid);
      for (final path in [
        '/Volumes/photos/2024',
        '/Volumes/nas/DCIM',
        '/Volumes/old',
        '/Volumes/cloud/Photos',
        '/Users/me/nas/2024',
      ]) {
        final identity = mac.probe.identify(path)!;
        final before = const MountPathVolumeProbe().identify(path)!;
        expect(identity.isNetwork, isTrue, reason: path);
        // The ids of its files do not change
        expect(identity.rootId(caseFold: true), before.rootId(caseFold: true), reason: path);
        expect(identity.former, isNull, reason: path);
      }
      for (final path in ['/Users/me/Pictures', '/Volumes/Card/DCIM']) {
        expect(mac.probe.identify(path)!.isNetwork, isFalse, reason: path);
      }
    });

    test('a drive renamed, or mounted elsewhere, is found again by its UUID', () {
      final dir = Directory.systemTemp.createTempSync('mac_volume_probe_test_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final first = p.posix.join(dir.path, 'Volumes', 'Footage');
      final renamed = p.posix.join(dir.path, 'Volumes', 'Footage 2026');
      final elsewhere = p.posix.join(dir.path, 'mnt', 'card');
      final other = p.posix.join(dir.path, 'Volumes', 'Other');
      for (final mountPoint in [first, renamed, elsewhere, other]) {
        Directory(p.posix.join(mountPoint, 'X4', '2024')).createSync(recursive: true);
      }

      final mac = _FakeMac()..mount(first, uuid: _uuid);
      final identity = mac.probe.identify(p.posix.join(first, 'X4'))!;
      expect(identity.volumeKey, 'uuid-$_uuid');
      // Mounted outside /Volumes: the earlier builds took it for the startup disk, a name it never takes again
      expect(identity.former, isNull);
      expect(mac.probe.locate(identity.volumeKey, identity.pathInVolume), p.posix.join(first, 'X4'));

      mac
        ..unmount(first)
        ..mount(renamed, uuid: _uuid)
        // A drive with no UUID and one with another UUID, both holding the same folder: never taken for it
        ..mount(elsewhere)
        ..mount(other, uuid: 'BBBBBBBB-0000-0000-0000-000000000002');
      expect(mac.probe.locate(identity.volumeKey, identity.pathInVolume), p.posix.join(renamed, 'X4'));
      expect(mac.probe.identify(p.posix.join(renamed, 'X4'))!.rootId(caseFold: true), identity.rootId(caseFold: true));

      mac
        ..unmount(renamed)
        ..unmount(elsewhere)
        ..mount(elsewhere, uuid: _uuid);
      expect(mac.probe.locate(identity.volumeKey, identity.pathInVolume), p.posix.join(elsewhere, 'X4'));
      // The folder is not on the drive any more
      expect(mac.probe.locate(identity.volumeKey, '/X5'), isNull);

      mac.unmount(elsewhere);
      expect(mac.probe.locate(identity.volumeKey, identity.pathInVolume), isNull);
    });

    test('a root of an earlier build is still found where its drive is mounted, by its mount point', () {
      final dir = Directory.systemTemp.createTempSync('mac_volume_probe_test_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final mountPoint = p.posix.join(dir.path, 'Footage');
      Directory(p.posix.join(mountPoint, 'X4')).createSync(recursive: true);
      final mac = _FakeMac()..mount(mountPoint, uuid: _uuid);
      expect(mac.probe.locate('mnt-$mountPoint', '/X4'), p.posix.join(mountPoint, 'X4'));
      expect(mac.probe.locate('mnt-$mountPoint', '/X5'), isNull);
      expect(mac.probe.locate('net-//nas/photos', '/X4'), isNull);
    });

    test('the UUID as diskutil shows it; none when the file system gives zeros', () {
      final bytes = Uint8List.fromList([for (var i = 0; i < 16; i++) i * 17]);
      expect(formatMacVolumeUuid(bytes), '00112233-4455-6677-8899-AABBCCDDEEFF');
      expect(formatMacVolumeUuid(Uint8List(16)), isNull);
      expect(formatMacVolumeUuid(Uint8List(4)), isNull);
      expect(isMacStartupMount('/'), isTrue);
      expect(isMacStartupMount('/System/Volumes/Data'), isTrue);
      expect(isMacStartupMount('/Volumes/Data'), isFalse);
    });
  });

  group('a library whose roots an earlier build added on macOS', () {
    late Directory dir;
    late String card;
    late _SwitchingProbe probe;
    final rules = LibraryPathRules(context: p.posix, caseFold: true);

    setUp(() {
      dir = Directory.systemTemp.createTempSync('mac_volume_probe_test_');
      card = p.posix.join(dir.path, 'Volumes', 'Card');
      Directory(p.posix.join(card, 'Photos', '2024')).createSync(recursive: true);
      Directory(p.posix.join(card, 'Videos')).createSync(recursive: true);
      probe = _SwitchingProbe(card);
    });

    tearDown(() => dir.deleteSync(recursive: true));

    FolderLibrary open() {
      final library = FolderLibrary(p.posix.join(dir.path, 'index.sqlite'), probe: probe, rules: rules);
      addTearDown(library.close);
      return library;
    }

    test('a folder inside or beside its root keeps the name that build gave the drive, and the ids with it', () {
      final library = open();
      final old = library.addRoot(p.posix.join(card, 'Photos'));
      expect(old.id, 'mnt-$card:/photos');
      final oldFileId = library.idOfPath(p.posix.join(card, 'Photos', '2024', 'a.jpg'));

      probe.byUuid = true;
      // The folder inside the root is that root, not a second root with other ids for the same files
      expect(library.addRoot(p.posix.join(card, 'Photos', '2024')).id, old.id);
      expect(library.roots().map((root) => root.id), [old.id]);
      expect(library.idOfPath(p.posix.join(card, 'Photos', '2024', 'a.jpg')), oldFileId);
      expect(library.holdsFolder(p.posix.join(card, 'Photos', '2024')), isTrue);
      expect(library.holdsFolder(p.posix.join(card, 'Videos')), isFalse);
      // Another folder of the same drive is named the same way, so that the two stay comparable
      expect(library.addRoot(p.posix.join(card, 'Videos')).id, 'mnt-$card:/videos');
    });

    test('without such a root, a drive is named by its UUID', () {
      probe.byUuid = true;
      final library = open();
      final root = library.addRoot(p.posix.join(card, 'Photos'));
      expect(root.id, 'uuid-$_uuid:/photos');
      expect(root.volumeKey, 'uuid-$_uuid');
      expect(library.holdsFolder(p.posix.join(card, 'Photos', '2024')), isTrue);
    });

    test('a folder of a share is added as a network folder', () {
      final share = p.posix.join(dir.path, 'Volumes', 'photos');
      Directory(p.posix.join(share, '2024')).createSync(recursive: true);
      final mac = _FakeMac()..mount(share, fsType: 'smbfs', local: false);
      final library = FolderLibrary(p.posix.join(dir.path, 'share.sqlite'), probe: mac.probe, rules: rules);
      addTearDown(library.close);
      expect(library.addRoot(p.posix.join(share, '2024')).isNetwork, isTrue);
      expect(library.roots().single.isNetwork, isTrue);
    });

    test('a folder added by UUID keeps that name when its drive gets back the name of a root of that build', () {
      final a = p.posix.join(dir.path, 'Volumes', 'A');
      final b = p.posix.join(dir.path, 'Volumes', 'B');
      for (final mountPoint in [a, b]) {
        Directory(p.posix.join(mountPoint, 'x')).createSync(recursive: true);
        Directory(p.posix.join(mountPoint, 'y', 'sub')).createSync(recursive: true);
        Directory(p.posix.join(mountPoint, 'z')).createSync(recursive: true);
      }
      final library = open();
      probe.mountPoint = a;
      final old = library.addRoot(p.posix.join(a, 'x'));
      expect(old.id, 'mnt-$a:/x');

      // After the update the drive is renamed B, and a folder of it is added: no root carries that name, so its UUID
      probe
        ..byUuid = true
        ..mountPoint = b;
      final byUuid = library.addRoot(p.posix.join(b, 'y'));
      expect(byUuid.id, 'uuid-$_uuid:/y');
      final fileId = library.idOfPath(p.posix.join(b, 'y', 'f.jpg'));

      // Renamed back to A, the name of the old root: the folder added by UUID is still that root, with the same ids
      probe.mountPoint = a;
      expect(library.holdsFolder(p.posix.join(a, 'y')), isTrue);
      expect(library.idOfPath(p.posix.join(a, 'y', 'f.jpg')), fileId);
      expect(library.addRoot(p.posix.join(a, 'y', 'sub')).id, byUuid.id);
      expect(library.roots().map((root) => root.id), unorderedEquals([old.id, byUuid.id]));
      // The old root and a new folder beside both still take the old name
      expect(library.idOfPath(p.posix.join(a, 'x', 'f.jpg')), library.index.ids.file(old.id, 'f.jpg'));
      expect(library.addRoot(p.posix.join(a, 'z')).id, 'mnt-$a:/z');
    });
  });

  group('iCloud placeholders on macOS', () {
    test('a dataless file reads as one recalled on data access, a dataless folder as one recalled on open', () {
      final file = macPlaceholderAttributes((type: macObjectFile, flags: macDatalessFlag));
      expect(isCloudPlaceholder(file), isTrue);
      expect(file & fileAttributeRecallOnDataAccess, isNonZero);

      final folder = macPlaceholderAttributes((type: macObjectDirectory, flags: macDatalessFlag | macHiddenFlag));
      expect(isCloudPlaceholder(folder), isTrue);
      expect(folder & fileAttributeDirectory, isNonZero);
      // Hidden in the Finder is not hidden from the library: only the dataless flag is told
      expect(isHiddenFolder(folder), isFalse);

      expect(macPlaceholderAttributes((type: macObjectFile, flags: 0)), 0);
      expect(macPlaceholderAttributes((type: macObjectFile, flags: macHiddenFlag)), 0);
      expect(isCloudPlaceholder(macPlaceholderAttributes((type: macObjectDirectory, flags: 0))), isFalse);
    });

    test('the reader of the system: the flags on macOS, none on Linux', () {
      expect(systemFileAttributesReader(), Platform.isMacOS ? isNotNull : isNull);
    });
  });
}

/// The drive at [mountPoint] (which a rename changes) by its mount point, as the builds before the volume UUID named it,
/// then, once [byUuid], by its UUID with that former name, as MacVolumeProbe gives it
class _SwitchingProbe extends VolumeProbe {
  _SwitchingProbe(this.mountPoint);

  String mountPoint;
  var byUuid = false;

  @override
  VolumeIdentity? identify(String absolutePath) {
    final relative = p.posix.relative(absolutePath, from: mountPoint);
    final inside = relative == '.' ? '/' : '/$relative';
    final former = VolumeIdentity(
      volumeKey: 'mnt-$mountPoint',
      mountPoint: mountPoint,
      pathInVolume: inside,
      isNetwork: false,
    );
    if (!byUuid) {
      return former;
    }
    return VolumeIdentity(
      volumeKey: 'uuid-$_uuid',
      mountPoint: mountPoint,
      pathInVolume: inside,
      isNetwork: false,
      former: former,
    );
  }

  @override
  String? locate(String volumeKey, String pathInVolume) => null;
}
