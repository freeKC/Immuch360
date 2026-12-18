// The calls of macOS the folder library makes through dart:ffi, which dart:io does not expose: the flags of a file
// (getattrlist with ATTR_CMN_FLAGS, where iCloud Drive marks the files and folders it keeps online only with
// SF_DATALESS), the file system a path is on (statfs), every mounted file system (getfsstat), and the UUID of a
// volume (getattrlist with ATTR_VOL_UUID, the "Volume UUID" of diskutil info). All in libSystem; synchronous, as the
// scanner runs them in its own isolate. Used on macOS only (volume_id.dart, placeholder_check.dart).

import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

// sys/attr.h
const _attrBitMapCount = 5;
const _attrCmnObjType = 0x00000008;
const _attrCmnFlags = 0x00040000;
const _attrVolUuid = 0x00040000;
const _attrVolInfo = 0x80000000;
const _fsOptNoFollow = 0x00000001;

// sys/vnode.h: the object types of ATTR_CMN_OBJTYPE
const macObjectFile = 1;
const macObjectDirectory = 2;

// sys/stat.h: the flags of a file
const macHiddenFlag = 0x00008000; // UF_HIDDEN
const macDatalessFlag = 0x40000000; // SF_DATALESS

// sys/mount.h
const _mntLocal = 0x00001000;
const _mntNoWait = 2;

// struct statfs of the 64 bit inodes (the only one on Apple silicon, statfs$INODE64 on Intel): f_flags at byte 64,
// f_fstypename (16 bytes) at 72, f_mntonname (MAXPATHLEN, 1024 bytes) at 88; 2168 bytes in all
const _statfsLength = 2168;
const _statfsFlags = 64;
const _statfsTypeName = 72;
const _statfsTypeNameLength = 16;
const _statfsMountOnName = 88;
const _maxPathLength = 1024;

/// A mounted file system of macOS
class MacMountedVolume {
  const MacMountedVolume({required this.mountPoint, required this.fsType, required this.local});

  /// "/", "/System/Volumes/Data", "/Volumes/Photos"
  final String mountPoint;

  /// "apfs", "hfs", "exfat", "msdos", "smbfs", "nfs" ...
  final String fsType;

  /// MNT_LOCAL: the file system is on a disk of this Mac, not on a server
  final bool local;

  @override
  String toString() => 'MacMountedVolume($mountPoint, $fsType, local: $local)';
}

/// The type and the flags of a file or folder: [type] is [macObjectFile], [macObjectDirectory] or another vnode type
typedef MacFileFlags = ({int type, int flags});

typedef _GetAttrListNative = Int32 Function(Pointer<Utf8>, Pointer<Uint8>, Pointer<Uint8>, Size, Uint32);
typedef _GetAttrList = int Function(Pointer<Utf8>, Pointer<Uint8>, Pointer<Uint8>, int, int);
typedef _StatFsNative = Int32 Function(Pointer<Utf8>, Pointer<Uint8>);
typedef _StatFs = int Function(Pointer<Utf8>, Pointer<Uint8>);
typedef _GetFsStatNative = Int32 Function(Pointer<Uint8>, Int32, Int32);
typedef _GetFsStat = int Function(Pointer<Uint8>, int, int);

/// The calls, bound once per isolate on first use
class MacFileSystem {
  MacFileSystem._() : _intel = Abi.current() == Abi.macosX64 {
    final system = DynamicLibrary.process();
    _getAttrList = system.lookupFunction<_GetAttrListNative, _GetAttrList>('getattrlist');
    _statFs = system.lookupFunction<_StatFsNative, _StatFs>(_intel ? r'statfs$INODE64' : 'statfs');
    _getFsStat = system.lookupFunction<_GetFsStatNative, _GetFsStat>(_intel ? r'getfsstat$INODE64' : 'getfsstat');
  }

  static MacFileSystem? _instance;

  /// The calls of this process
  static MacFileSystem get instance => _instance ??= MacFileSystem._();

  final bool _intel;
  late final _GetAttrList _getAttrList;
  late final _StatFs _statFs;
  late final _GetFsStat _getFsStat;

  Pointer<Uint8> _attrList(Arena arena, {int common = 0, int volume = 0}) {
    final list = arena<Uint8>(24);
    final view = list.cast<Uint16>();
    view[0] = _attrBitMapCount;
    view[1] = 0;
    final groups = (list + 4).cast<Uint32>();
    groups[0] = common;
    groups[1] = volume;
    groups[2] = 0;
    groups[3] = 0;
    groups[4] = 0;
    return list;
  }

  /// The type and the flags of [path] itself (a link is not followed); null when it cannot be read
  MacFileFlags? flagsOf(String path) => using((arena) {
    const length = 12;
    final buffer = arena<Uint8>(length);
    final status = _getAttrList(
      path.toNativeUtf8(allocator: arena),
      _attrList(arena, common: _attrCmnObjType | _attrCmnFlags),
      buffer,
      length,
      _fsOptNoFollow,
    );
    if (status != 0) {
      return null;
    }
    // The length of what was returned, then the attributes in the order of their bits
    final view = ByteData.sublistView(buffer.asTypedList(length));
    return (type: view.getUint32(4, Endian.host), flags: view.getUint32(8, Endian.host));
  });

  /// The UUID of the volume mounted at [mountPoint] in the form diskutil shows ("1F2E...-..."); null when it cannot
  /// be read or the file system has none (all zeros)
  String? volumeUuidOf(String mountPoint) => using((arena) {
    const length = 20;
    final buffer = arena<Uint8>(length);
    final status = _getAttrList(
      mountPoint.toNativeUtf8(allocator: arena),
      _attrList(arena, volume: _attrVolInfo | _attrVolUuid),
      buffer,
      length,
      0,
    );
    if (status != 0) {
      return null;
    }
    return formatMacVolumeUuid(Uint8List.fromList(buffer.asTypedList(length).sublist(4, 20)));
  });

  /// The mounted file system that holds [path]; null when it cannot be read
  MacMountedVolume? mountOf(String path) => using((arena) {
    final buffer = arena<Uint8>(_statfsLength);
    if (_statFs(path.toNativeUtf8(allocator: arena), buffer) != 0) {
      return null;
    }
    return _readStatFs(buffer.asTypedList(_statfsLength));
  });

  /// Every mounted file system, as getfsstat gives them without waiting for a server
  List<MacMountedVolume> mounts() {
    final count = _getFsStat(nullptr, 0, _mntNoWait);
    if (count <= 0) {
      return const [];
    }
    // Room for a few more, in case a volume comes while the table is read
    final room = count + 8;
    return using((arena) {
      final buffer = arena<Uint8>(room * _statfsLength);
      final got = _getFsStat(buffer, room * _statfsLength, _mntNoWait);
      if (got <= 0) {
        return const <MacMountedVolume>[];
      }
      final bytes = buffer.asTypedList(room * _statfsLength);
      return [
        for (var i = 0; i < got; i++)
          _readStatFs(Uint8List.sublistView(bytes, i * _statfsLength, (i + 1) * _statfsLength)),
      ];
    });
  }
}

MacMountedVolume _readStatFs(Uint8List statfs) {
  final view = ByteData.sublistView(statfs);
  return MacMountedVolume(
    mountPoint: _cString(statfs, _statfsMountOnName, _maxPathLength),
    fsType: _cString(statfs, _statfsTypeName, _statfsTypeNameLength),
    local: view.getUint32(_statfsFlags, Endian.host) & _mntLocal != 0,
  );
}

String _cString(Uint8List bytes, int offset, int length) {
  final field = Uint8List.sublistView(bytes, offset, offset + length);
  final end = field.indexOf(0);
  return const Utf8Decoder(allowMalformed: true).convert(end < 0 ? field : Uint8List.sublistView(field, 0, end));
}

/// [uuid] (16 bytes) as diskutil shows a volume UUID: upper case, in groups of 8, 4, 4, 4 and 12; null when every
/// byte is zero, which a file system without a UUID gives
String? formatMacVolumeUuid(Uint8List uuid) {
  if (uuid.length != 16 || uuid.every((byte) => byte == 0)) {
    return null;
  }
  final hex = [for (final byte in uuid) byte.toRadixString(16).padLeft(2, '0')].join().toUpperCase();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}
