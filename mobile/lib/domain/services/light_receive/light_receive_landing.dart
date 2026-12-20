// Where a file received by light lands (lot VQ3-ANDROID-RX; plan of 17 December 2026, D10 and D21): chosen from the
// content, never from the name the sender gives. A photo or a video recognised by its first bytes goes to the gallery
// album "Immuch360" and opens in the viewer, where Upload is (nothing is uploaded by itself); anything else goes to
// Downloads/Immuch360 as a plain file the app never opens, a settings .json included (in this mode it is never routed to
// Restore: a settings file from a stranger would fill a server address into the sign in form). A file never lands over
// another: a free name is taken beside it, as VORQALUX's integrator page asks ("without overwriting anything").
//
// The rules are platform free; [LightLandingTarget] is the platform's part (the Android gallery and Downloads through
// LightLandingApi, the iPhone's Photos and Files later, the computers' folders with [LightFolderLanding]).

import 'dart:io';
import 'dart:typed_data';

import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:path/path.dart' as p;

/// What a received file is
enum LightReceivedKind { photo, video, file }

/// The kind of a received file read from its first bytes, its MIME type and the extensions that fit it (the first one
/// is given to a photo or a video whose name says otherwise)
class LightReceivedType {
  const LightReceivedType(this.kind, this.mimeType, this.extensions);

  final LightReceivedKind kind;
  final String mimeType;
  final List<String> extensions;

  bool get isMedia => kind != LightReceivedKind.file;

  static const file = LightReceivedType(LightReceivedKind.file, 'application/octet-stream', []);

  @override
  String toString() => '$kind $mimeType';
}

/// How many first bytes [lightReceivedTypeOf] reads
const lightReceiveHeadBytes = 32;

bool _at(Uint8List head, int offset, List<int> bytes) {
  if (head.length < offset + bytes.length) {
    return false;
  }
  for (var i = 0; i < bytes.length; i++) {
    if (head[offset + i] != bytes[i]) {
      return false;
    }
  }
  return true;
}

String _ascii(Uint8List head, int offset, int length) =>
    head.length < offset + length ? '' : String.fromCharCodes(head.sublist(offset, offset + length));

const _heifBrands = {'heic', 'heix', 'heim', 'heis', 'hevc', 'hevx', 'mif1', 'msf1'};
const _avifBrands = {'avif', 'avis'};
const _quickTimeBrands = {'qt  '};
const _mp4Brands = {
  'isom',
  'iso2',
  'iso4',
  'iso5',
  'iso6',
  'mp41',
  'mp42',
  'avc1',
  'dash',
  'M4V ',
  'M4VP',
  'MSNV',
  'XAVC',
  'f4v ',
  'mmp4',
  'NDAS',
  'NDSC',
  'NDSH',
  'NDSM',
  'NDSP',
  'NDSS',
  'NDXC',
  'NDXH',
  'NDXM',
  'NDXP',
  'NDXS',
};
const _threeGpBrands = {'3gp4', '3gp5', '3gp6', '3g2a', '3gg6'};

/// The kind of a file from its first bytes ([head], [lightReceiveHeadBytes] are enough): JPEG, PNG, GIF, WebP, HEIC and
/// HEIF, AVIF, MP4, MOV, 3GP, WebM and Matroska are photos and videos; anything else is a plain file
LightReceivedType lightReceivedTypeOf(Uint8List head) {
  if (_at(head, 0, const [0xFF, 0xD8, 0xFF])) {
    return const LightReceivedType(LightReceivedKind.photo, 'image/jpeg', ['jpg', 'jpeg']);
  }
  if (_at(head, 0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    return const LightReceivedType(LightReceivedKind.photo, 'image/png', ['png']);
  }
  if (_ascii(head, 0, 6) == 'GIF87a' || _ascii(head, 0, 6) == 'GIF89a') {
    return const LightReceivedType(LightReceivedKind.photo, 'image/gif', ['gif']);
  }
  if (_ascii(head, 0, 4) == 'RIFF' && _ascii(head, 8, 4) == 'WEBP') {
    return const LightReceivedType(LightReceivedKind.photo, 'image/webp', ['webp']);
  }
  if (_at(head, 0, const [0x1A, 0x45, 0xDF, 0xA3])) {
    return const LightReceivedType(LightReceivedKind.video, 'video/x-matroska', ['mkv', 'webm']);
  }
  if (_ascii(head, 4, 4) == 'ftyp') {
    final brand = _ascii(head, 8, 4);
    if (_heifBrands.contains(brand)) {
      return const LightReceivedType(LightReceivedKind.photo, 'image/heic', ['heic', 'heif']);
    }
    if (_avifBrands.contains(brand)) {
      return const LightReceivedType(LightReceivedKind.photo, 'image/avif', ['avif']);
    }
    if (_quickTimeBrands.contains(brand)) {
      return const LightReceivedType(LightReceivedKind.video, 'video/quicktime', ['mov']);
    }
    if (_mp4Brands.contains(brand)) {
      return const LightReceivedType(LightReceivedKind.video, 'video/mp4', ['mp4', 'm4v']);
    }
    if (_threeGpBrands.contains(brand)) {
      return const LightReceivedType(LightReceivedKind.video, 'video/3gpp', ['3gp']);
    }
  }
  return LightReceivedType.file;
}

/// The kind of the file at [file], from its first bytes
Future<LightReceivedType> lightReceivedTypeOfFile(File file) async {
  final handle = await file.open();
  try {
    return lightReceivedTypeOf(await handle.read(lightReceiveHeadBytes));
  } finally {
    await handle.close();
  }
}

/// The extensions of programs and installers (D21): the offer says so before Receive
const lightReceiveExecutableExtensions = {
  'exe',
  'msi',
  'bat',
  'cmd',
  'ps1',
  'vbs',
  'apk',
  'apks',
  'xapk',
  'desktop',
  'sh',
  'app',
  'command',
  'pkg',
  'dmg',
};

/// Whether the offered [name] is a program or an installer
bool lightReceiveIsExecutable(String name) {
  final extension = p.extension(name).toLowerCase();
  return extension.length > 1 && lightReceiveExecutableExtensions.contains(extension.substring(1));
}

/// The name a received file lands under: the offered [name], but a photo or a video whose extension does not fit its
/// content takes the content's ("note.txt" holding a JPEG lands as "note.jpg"); a plain file keeps its name
String lightLandingName(String name, LightReceivedType type) {
  final base = name.trim().isEmpty ? 'received' : name.trim();
  if (!type.isMedia) {
    return base;
  }
  final extension = p.extension(base).toLowerCase();
  if (extension.length > 1 && type.extensions.contains(extension.substring(1))) {
    return base;
  }
  final stem = p.basenameWithoutExtension(base);
  return '${stem.isEmpty ? 'received' : stem}.${type.extensions.first}';
}

/// [name], or the first of "name (1).ext", "name (2).ext" ... that [taken] does not hold: a received file never lands
/// over another
String lightFreeName(String name, bool Function(String candidate) taken) {
  if (!taken(name)) {
    return name;
  }
  final extension = p.extension(name);
  final stem = name.substring(0, name.length - extension.length);
  for (var n = 1; ; n++) {
    final candidate = '$stem ($n)$extension';
    if (!taken(candidate)) {
      return candidate;
    }
  }
}

/// The platform's part of the landing: a photo or a video to the gallery album "Immuch360", anything else to
/// Downloads/Immuch360, under [name] or a free name beside a file of the same name
abstract interface class LightLandingTarget {
  Future<LightLanded> land(File file, {required String name, required LightReceivedType type});
}

/// The landing through LightLandingApi (the Android gallery and Downloads)
class PigeonLightLanding implements LightLandingTarget {
  PigeonLightLanding([LightLandingApi? api]) : _api = api ?? LightLandingApi();

  final LightLandingApi _api;

  @override
  Future<LightLanded> land(File file, {required String name, required LightReceivedType type}) =>
      _api.land(file.path, name, type.mimeType, type.isMedia);
}

/// The landing into two folders of this device: [mediaFolder] for the photos and videos, [fileFolder] for anything
/// else, created when missing; a file of the same name is never replaced
class LightFolderLanding implements LightLandingTarget {
  const LightFolderLanding({required this.mediaFolder, required this.fileFolder});

  final Directory mediaFolder;
  final Directory fileFolder;

  @override
  Future<LightLanded> land(File file, {required String name, required LightReceivedType type}) async {
    final folder = type.isMedia ? mediaFolder : fileFolder;
    try {
      await folder.create(recursive: true);
      final free = lightFreeName(
        p.basename(name),
        (candidate) => FileSystemEntity.typeSync(p.join(folder.path, candidate)) != FileSystemEntityType.notFound,
      );
      final target = p.join(folder.path, free);
      await file.copy(target);
      return LightLanded(status: LightLandStatus.landed, name: free, path: target);
    } on FileSystemException {
      return LightLanded(status: LightLandStatus.failed, name: name);
    }
  }
}
