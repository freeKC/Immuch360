// Whether the NVIDIA app (or the NVIDIA Control Panel) shows RTX Video Super Resolution as on for the NVIDIA card the
// app draws with, read from the registry, never changed (video_picture.dart, DriverOff.vendorApp). mpv's d3d11vpp
// filter with scaling-mode=nvidia only asks the driver: whether the driver then upscales follows that setting of the
// NVIDIA app (mpv's manual, vf.rst; study-nvidia.md). With it off the filter is the video processor's plain scaling,
// measured no better than bilinear (pass C0 of store/m2/video-enhance-2026-11-28/test-laptop-2026-11-28.md), so the
// default of the driver upscaling waits for this setting; a user's own turn on is not held back.
//
// Where: the display adapters' class key HKLM\SYSTEM\CurrentControlSet\Control\Class\
// {4d36e968-e325-11ce-bfc1-08002be10318}, the subkey (0000, 0001, ...) whose MatchingDeviceId names the card
// (pci\ven_10de&dev_XXXX), its DWORD _User_Global_VAL_SuperResolution: 0 is off, any other value on (it holds the
// quality level chosen in the NVIDIA app). Seen on the owner's RTX 4060 Laptop GPU (driver 32.0.16.1656, subkey 0002):
// on, XEN 0x80000001 and VAL 0x4 (20 December and 23 December 2026 at 12h53); switched off by him in the NVIDIA app,
// XEN still 0x80000001 and VAL 0x0 (23 December at 13h15); switched back on, XEN 0x80000001 and VAL 0x5 (23 December
// at 13h25, another quality level). So _User_Global_XEN_SuperResolution does not follow the switch: it only marks that
// the entry exists, is said in the log beside VAL and decides nothing (until 23 December the app took its lowest bit
// for the switch, and said on with the setting off). True HDR had the same shape there (XEN 0x80000001, VAL 0x0 with
// it off). NOT VERIFIED: other cards and drivers; a VAL that is missing or not a number reads as unknown, which the
// default treats as not on.
//
// Read through Windows' own registry functions (advapi32, [WindowsAdapterRegistry]), no process started: the names of
// the class key's subkeys, the MatchingDeviceId of every adapter at once, then the two values of Super Resolution of
// the card's subkey only, all within [NvidiaAppSetting.readLimit]. The owner's laptop on 20 December 2026
// (store/m2/release-61/desk-try-61.md, point B) is why: reg.exe listed each subkey whole, one after the other, 5 s at
// most each, and the Intel chip's 0000 took 10.3 s to list, so the NVIDIA card's 0002 was never reached and every
// reading failed although the setting was on; a subkey of another card, slow or failing, no longer holds the card's
// back. Kept [NvidiaAppSetting.keepFor] so that the replanning of a video does not read again, read again at each
// video's open (a switch of the NVIDIA app between two videos is seen at the next one), and once the driver answered (the state a fresh profile shows comes from a reading made then, not from one made before the driver
// was asked). A reading that failed (the class key refused, nothing of the card read within the limit) is
// [VendorAppSetting.unread]: never kept, never taken for off, read again. Each reading is said at the info level with
// what was read (the adapter's subkey, the XEN and VAL values of Super Resolution, or why nothing was) and its time.

import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

final _log = Logger('NvidiaAppSetting');

/// What the NVIDIA app shows of RTX Video Super Resolution; [unread] when the registry could not be read this time
enum VendorAppSetting { on, off, unknown, unread }

/// The PCI vendor id of NVIDIA
const nvidiaVendorId = 0x10de;

/// The display adapters' class key
const displayClassKey = r'HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}';

/// The value the NVIDIA app writes for Super Resolution that does not follow its switch (0x80000001 on and off on the
/// owner's laptop): said in the log beside [superResolutionLevelValue], never read as the switch
const superResolutionValue = '_User_Global_XEN_SuperResolution';

/// The registry value of the setting, see the top of this file: 0 off, else the quality level, on (0x4, then 0x5 on
/// the owner's laptop)
const superResolutionLevelValue = '_User_Global_VAL_SuperResolution';

/// The registry value that names the card of an adapter's subkey
const matchingDeviceIdValue = 'MatchingDeviceId';

/// The vendor and device ids of the card of [key] (gpuKeyOf of video_picture.dart: "10de:28e0:driver:name"), null for
/// a key without them
({int vendor, int device})? cardIdsOf(String? key) {
  final parts = key?.split(':');
  if (parts == null || parts.length < 2) {
    return null;
  }
  final vendor = int.tryParse(parts[0], radix: 16);
  final device = int.tryParse(parts[1], radix: 16);
  return vendor == null || device == null ? null : (vendor: vendor, device: device);
}

/// The setting in the [values] of an adapter's subkey, null when the subkey is not the card [device] of NVIDIA: on when
/// [superResolutionLevelValue] is not 0, off when it is 0, unknown when it is missing or no number; XEN changes nothing
VendorAppSetting? superResolutionOf(Map<String, String> values, int device) {
  final id = values['MatchingDeviceId']?.toLowerCase() ?? '';
  final wanted = 'ven_${nvidiaVendorId.toRadixString(16)}&dev_${device.toRadixString(16).padLeft(4, '0')}';
  if (!id.contains(wanted)) {
    return null;
  }
  final text = values[superResolutionLevelValue]?.toLowerCase();
  final value = text == null || !text.startsWith('0x') ? null : int.tryParse(text.substring(2), radix: 16);
  if (value == null) {
    return VendorAppSetting.unknown;
  }
  return value != 0 ? VendorAppSetting.on : VendorAppSetting.off;
}

/// What was read for the card in the [values] of its subkey [subkey], for the log: the subkey's last part and the two
/// values of Super Resolution as reg.exe writes them
String superResolutionDetails(String subkey, Map<String, String> values) {
  final name = subkey.split(r'\').last;
  return 'adapter $name: XEN ${values[superResolutionValue] ?? 'missing'}, '
      'VAL ${values[superResolutionLevelValue] ?? 'missing'}';
}

/// What the reading asks of the registry, under [displayClassKey]: [WindowsAdapterRegistry], a fake in the tests
abstract interface class AdapterRegistry {
  /// The names of the class key's subkeys: the adapters' (0000, 0001, ...) and the others (Configuration, Properties)
  Future<List<String>> subkeys();

  /// The value [name] of the subkey [subkey] as reg.exe writes it (0x80000001 for a DWORD, the text of a string), null
  /// when it is missing or of another type
  Future<String?> value(String subkey, String name);
}

final _adapterSubkey = RegExp(r'^\d{4}$');

/// RTX Video Super Resolution of the NVIDIA card [device] read from [registry], with what was read for the info line.
/// The MatchingDeviceId of every adapter is asked at once, so that a subkey of another card that is slow or fails never
/// holds the card's back; the two values of Super Resolution are asked of the card's subkey only. On as soon as a
/// subkey of the card reads on, else once every adapter answered, or at [limit] with what was read by then. Throws
/// when nothing of the card could be read: the class key refused or empty, or the card's subkey failing or not
/// answering within [limit]
Future<({VendorAppSetting setting, String details})> readSuperResolution(
  AdapterRegistry registry,
  int device, {
  Duration limit = NvidiaAppSetting.readLimit,
}) async {
  var names = <String>[];
  var listed = false;
  final done = <String>{};
  final readings = <String, ({VendorAppSetting setting, String details})>{};
  final failures = <String, String>{};
  final firstOn = Completer<void>();

  Future<void> readAdapter(String subkey) async {
    try {
      final id = await registry.value(subkey, matchingDeviceIdValue);
      if (id == null || superResolutionOf({matchingDeviceIdValue: id}, device) == null) {
        return;
      }
      final xen = await registry.value(subkey, superResolutionValue);
      final val = await registry.value(subkey, superResolutionLevelValue);
      final values = {matchingDeviceIdValue: id, superResolutionValue: ?xen, superResolutionLevelValue: ?val};
      final setting = superResolutionOf(values, device)!;
      readings[subkey] = (setting: setting, details: superResolutionDetails(subkey, values));
      if (setting == VendorAppSetting.on && !firstOn.isCompleted) {
        firstOn.complete();
      }
    } catch (error) {
      failures[subkey] = '$error';
    } finally {
      done.add(subkey);
    }
  }

  Future<void> readAll() async {
    names = [
      for (final name in await registry.subkeys())
        if (_adapterSubkey.hasMatch(name)) name,
    ];
    listed = true;
    await Future.wait([for (final name in names) readAdapter(name)]);
  }

  var timedOut = false;
  await Future.any<void>([readAll(), firstOn.future]).timeout(
    limit,
    onTimeout: () {
      timedOut = true;
    },
  );
  if (!listed) {
    throw StateError('the display adapters were not listed within ${limit.inMilliseconds} ms');
  }
  if (names.isEmpty) {
    throw StateError('no display adapter in the registry');
  }
  final missed = [
    for (final name in names)
      if (failures[name] != null)
        '$name not read (${failures[name]})'
      else if (timedOut && !done.contains(name))
        '$name not answered within ${limit.inMilliseconds} ms',
  ];
  final found = [
    for (final name in names)
      if (readings[name] != null) readings[name]!,
  ];
  if (found.isEmpty) {
    if (missed.isNotEmpty) {
      throw StateError('nothing of the card read: ${missed.join('; ')}');
    }
    return (setting: VendorAppSetting.unknown, details: 'no adapter of this card among ${names.length}');
  }
  // As before: on when a subkey of the card reads on, else the first of them in the class key's order
  var chosen = found.first;
  for (final reading in found) {
    if (reading.setting == VendorAppSetting.on) {
      chosen = reading;
      break;
    }
  }
  return (setting: chosen.setting, details: [for (final reading in found) reading.details, ...missed].join('; '));
}

abstract final class NvidiaAppSetting {
  /// How long a reading is kept
  static const keepFor = Duration(seconds: 10);

  /// How long the whole reading may take: each value is one call of Windows' registry functions, a few microseconds
  static const readLimit = Duration(milliseconds: 500);

  /// How long after a reading that failed the plan of a video reads again ([VendorAppSetting.unread]): after the plans
  /// of the open (about 2 s), which read too
  static const retryAfter = Duration(seconds: 3);

  /// How many readings that failed a video reads again after: one, for a registry met while the display driver is
  /// being installed or updated (the adapter's subkey written again); a class key refused stays refused, and a reading
  /// is no longer slow
  static const retries = 1;

  /// What reads the registry for the card [device]: [readRegistry] by default, a fake in the tests. A reader that
  /// throws gives [VendorAppSetting.unread].
  @visibleForTesting
  static Future<VendorAppSetting> Function(int device) reader = readRegistry;

  /// What the last reading of the registry found, for the info line (the tests' own readers give none)
  static String? _details;

  static ({int device, DateTime at, VendorAppSetting setting, Object? after})? _kept;

  /// The clock of the readings, replaced by the tests
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// RTX Video Super Resolution in the NVIDIA app for the NVIDIA card [device]. [after] is the driver's answer known
  /// when the plan asks (VideoPictureStore.probe, null before it): a reading kept from before another answer is not
  /// used, the registry is read again.
  static Future<VendorAppSetting> superResolution(int device, {Object? after}) async {
    final kept = _kept;
    final now = clock();
    if (kept != null && kept.device == device && identical(kept.after, after) && now.difference(kept.at) < keepFor) {
      return kept.setting;
    }
    final watch = Stopwatch()..start();
    _details = null;
    VendorAppSetting setting;
    String? failure;
    try {
      setting = await reader(device);
    } catch (error) {
      failure = '$error';
      setting = VendorAppSetting.unread;
    }
    final details = _details;
    _log.info(
      'RTX Video Super Resolution in the NVIDIA app: ${setting.name} for the card '
      '10de:${device.toRadixString(16).padLeft(4, '0')}${after == null ? ', before the driver answered' : ', the driver answered'}'
      '${details == null ? '' : ' ($details)'}${failure == null ? '' : ' ($failure)'}, read in ${watch.elapsedMilliseconds} ms',
    );
    if (setting == VendorAppSetting.unread) {
      // Read again at the next plan: a reading that failed is no state
      _kept = null;
    } else {
      _kept = (device: device, at: now, setting: setting, after: after);
    }
    return setting;
  }

  /// The reading kept forgotten: the next plan reads the registry again (each video's open, and the tests)
  static void forget() => _kept = null;

  /// The setting of the card [device] in the registry of this Windows; unknown elsewhere
  static Future<VendorAppSetting> readRegistry(int device) async {
    if (!Platform.isWindows) {
      return VendorAppSetting.unknown;
    }
    return readFrom(const WindowsAdapterRegistry(), device);
  }

  /// The setting of the card [device] in [registry] ([readSuperResolution]), what was read kept for the info line
  @visibleForTesting
  static Future<VendorAppSetting> readFrom(AdapterRegistry registry, int device) async {
    final reading = await readSuperResolution(registry, device);
    _details = reading.details;
    return reading.setting;
  }
}

typedef _RegOpenKeyExNative = Int32 Function(IntPtr, Pointer<Utf16>, Uint32, Uint32, Pointer<IntPtr>);
typedef _RegOpenKeyEx = int Function(int, Pointer<Utf16>, int, int, Pointer<IntPtr>);
typedef _RegEnumKeyExNative =
    Int32 Function(
      IntPtr,
      Uint32,
      Pointer<Utf16>,
      Pointer<Uint32>,
      Pointer<Uint32>,
      Pointer<Utf16>,
      Pointer<Uint32>,
      Pointer<Void>,
    );
typedef _RegEnumKeyEx =
    int Function(
      int,
      int,
      Pointer<Utf16>,
      Pointer<Uint32>,
      Pointer<Uint32>,
      Pointer<Utf16>,
      Pointer<Uint32>,
      Pointer<Void>,
    );
typedef _RegGetValueNative =
    Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Uint32>, Pointer<Void>, Pointer<Uint32>);
typedef _RegGetValue =
    int Function(int, Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Uint32>, Pointer<Void>, Pointer<Uint32>);
typedef _RegCloseKeyNative = Int32 Function(IntPtr);
typedef _RegCloseKey = int Function(int);

/// The registry of this Windows under [displayClassKey], read by advapi32's own functions: RegEnumKeyExW for the
/// subkeys' names, RegGetValueW for one value of one subkey, nothing else of the subkey listed
final class WindowsAdapterRegistry implements AdapterRegistry {
  const WindowsAdapterRegistry();

  static const _classPath = r'SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}';

  /// HKEY_LOCAL_MACHINE as winreg.h makes it, (HKEY)(ULONG_PTR)(LONG)0x80000002: sign extended on 64-bit Windows
  static const _localMachine = -0x7ffffffe;

  /// KEY_READ
  static const _keyRead = 0x20019;

  /// RRF_RT_REG_SZ | RRF_RT_REG_DWORD: a value of another type is refused (ERROR_UNSUPPORTED_TYPE)
  static const _stringOrDword = 0x02 | 0x10;
  static const _regSz = 1;
  static const _regDword = 4;
  static const _success = 0;
  static const _fileNotFound = 2;
  static const _moreData = 234;
  static const _noMoreItems = 259;
  static const _unsupportedType = 1630;

  static final _advapi = DynamicLibrary.open('advapi32.dll');
  static final _open = _advapi.lookupFunction<_RegOpenKeyExNative, _RegOpenKeyEx>('RegOpenKeyExW');
  static final _enum = _advapi.lookupFunction<_RegEnumKeyExNative, _RegEnumKeyEx>('RegEnumKeyExW');
  static final _get = _advapi.lookupFunction<_RegGetValueNative, _RegGetValue>('RegGetValueW');
  static final _close = _advapi.lookupFunction<_RegCloseKeyNative, _RegCloseKey>('RegCloseKey');

  @override
  Future<List<String>> subkeys() async {
    // A key's name holds 255 characters at most
    const capacity = 256;
    final path = _classPath.toNativeUtf16();
    final key = calloc<IntPtr>();
    final name = calloc<Uint16>(capacity).cast<Utf16>();
    final length = calloc<Uint32>();
    try {
      final opened = _open(_localMachine, path, 0, _keyRead, key);
      if (opened != _success) {
        throw StateError('the display adapters\' class key could not be opened (error $opened)');
      }
      try {
        final names = <String>[];
        for (var index = 0; ; index++) {
          length.value = capacity;
          final result = _enum(key.value, index, name, length, nullptr, nullptr, nullptr, nullptr);
          if (result == _noMoreItems) {
            return names;
          }
          if (result == _success) {
            names.add(name.toDartString(length: length.value));
          } else if (result != _moreData) {
            throw StateError('the subkeys of the display adapters\' class key could not be listed (error $result)');
          }
        }
      } finally {
        _close(key.value);
      }
    } finally {
      calloc.free(path);
      calloc.free(key);
      calloc.free(name);
      calloc.free(length);
    }
  }

  @override
  Future<String?> value(String subkey, String name) async {
    final path = '$_classPath\\$subkey'.toNativeUtf16();
    final valueName = name.toNativeUtf16();
    final type = calloc<Uint32>();
    final size = calloc<Uint32>();
    try {
      // The size first, then the value
      var result = _get(_localMachine, path, valueName, _stringOrDword, type, nullptr, size);
      if (result == _success) {
        final data = calloc<Uint8>(size.value + 2);
        try {
          result = _get(_localMachine, path, valueName, _stringOrDword, type, data.cast(), size);
          if (result == _success) {
            return switch (type.value) {
              _regDword => '0x${data.cast<Uint32>().value.toRadixString(16)}',
              _regSz => data.cast<Utf16>().toDartString(),
              _ => null,
            };
          }
        } finally {
          calloc.free(data);
        }
      }
      if (result == _fileNotFound || result == _unsupportedType) {
        return null;
      }
      throw StateError('$name of the adapter $subkey could not be read (error $result)');
    } finally {
      calloc.free(path);
      calloc.free(valueName);
      calloc.free(type);
      calloc.free(size);
    }
  }
}
