// Whether the NVIDIA app (or the NVIDIA Control Panel) shows RTX Video Super Resolution as on for the NVIDIA card the
// app draws with, read from the registry, never changed (video_picture.dart, DriverOff.vendorApp). mpv's d3d11vpp
// filter with scaling-mode=nvidia only asks the driver: whether the driver then upscales follows that setting of the
// NVIDIA app (mpv's manual, vf.rst; study-nvidia.md). With it off the filter is the video processor's plain scaling,
// measured no better than bilinear (pass C0 of store/m2/video-enhance-2026-11-28/test-laptop-2026-11-28.md), so the
// default of the driver upscaling waits for this setting; a user's own turn on is not held back.
//
// Where: the display adapters' class key HKLM\SYSTEM\CurrentControlSet\Control\Class\
// {4d36e968-e325-11ce-bfc1-08002be10318}, the subkey (0000, 0001, ...) whose MatchingDeviceId names the card
// (pci\ven_10de&dev_XXXX), its DWORD _User_Global_XEN_SuperResolution. On the owner's RTX 4060 Laptop GPU with Super
// Resolution on it read 0x80000001 (28 November 2026). NOT VERIFIED: the value with Super Resolution off (read here as
// off when its lowest bit is 0) and on other drivers; a value that is missing or not a DWORD reads as unknown, which
// the default treats as not on.
//
// Read with Windows' own reg.exe, one query of the class key and one per subkey of an adapter, each under a few
// seconds; kept [NvidiaAppSetting.keepFor] so that the replanning of a video does not run them again, and read again
// once the driver answered (the state a fresh profile shows comes from a reading made then, not from one made before
// the driver was asked). A reading that failed (reg.exe refused or took too long, which a copy of the app just
// extracted saw on a fresh profile) is [VendorAppSetting.unread]: never kept, never taken for off, read again. Each
// reading is said at the info level with what reg.exe gave (the adapter's subkey, the XEN and VAL values of Super
// Resolution) and its time, so that a log tells which bit follows the switch of the NVIDIA app.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

final _log = Logger('NvidiaAppSetting');

/// What the NVIDIA app shows of RTX Video Super Resolution; [unread] when the registry could not be read this time
enum VendorAppSetting { on, off, unknown, unread }

/// The PCI vendor id of NVIDIA
const nvidiaVendorId = 0x10de;

/// The display adapters' class key
const displayClassKey = r'HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}';

/// The registry value of the setting, see the top of this file
const superResolutionValue = '_User_Global_XEN_SuperResolution';

/// The other value the NVIDIA app writes for Super Resolution (4 with it on, on the owner's laptop): said in the log
/// beside [superResolutionValue], never read as the switch (not verified)
const superResolutionLevelValue = '_User_Global_VAL_SuperResolution';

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

/// The subkeys of an adapter (0000, 0001, ...) in reg.exe's listing of [displayClassKey]
List<String> adapterSubkeys(String listing) => [
  for (final line in listing.split(RegExp(r'\r?\n')))
    if (RegExp(r'\\\d{4}$').hasMatch(line.trim()) && line.trim().toUpperCase().startsWith('HKEY_LOCAL_MACHINE'))
      line.trim(),
];

/// The values of one key in reg.exe's listing of it: name to data, as reg.exe writes them
Map<String, String> registryValues(String listing) {
  final values = <String, String>{};
  for (final line in listing.split(RegExp(r'\r?\n'))) {
    final match = RegExp(r'^\s+(\S.*?)\s{2,}(REG_\w+)\s*(.*)$').firstMatch(line);
    if (match != null) {
      values[match.group(1)!] = match.group(3)!.trim();
    }
  }
  return values;
}

/// The setting in the [values] of an adapter's subkey, null when the subkey is not the card [device] of NVIDIA
VendorAppSetting? superResolutionOf(Map<String, String> values, int device) {
  final id = values['MatchingDeviceId']?.toLowerCase() ?? '';
  final wanted = 'ven_${nvidiaVendorId.toRadixString(16)}&dev_${device.toRadixString(16).padLeft(4, '0')}';
  if (!id.contains(wanted)) {
    return null;
  }
  final text = values[superResolutionValue]?.toLowerCase();
  final value = text == null || !text.startsWith('0x') ? null : int.tryParse(text.substring(2), radix: 16);
  if (value == null) {
    return VendorAppSetting.unknown;
  }
  return value & 1 == 1 ? VendorAppSetting.on : VendorAppSetting.off;
}

/// What reg.exe gave for the card [device] in the [values] of its subkey [subkey], for the log: the subkey's last part
/// and the two values of Super Resolution as reg.exe wrote them
String superResolutionDetails(String subkey, Map<String, String> values) {
  final name = subkey.split(r'\').last;
  return 'adapter $name: XEN ${values[superResolutionValue] ?? 'missing'}, '
      'VAL ${values[superResolutionLevelValue] ?? 'missing'}';
}

abstract final class NvidiaAppSetting {
  /// How long a reading is kept
  static const keepFor = Duration(seconds: 10);

  /// How long after a reading that failed the plan of a video reads again ([VendorAppSetting.unread])
  static const retryAfter = Duration(seconds: 3);

  /// How many readings that failed a video reads again after
  static const retries = 3;

  /// What reads the registry for the card [device]: reg.exe by default, a fake in the tests. A reader that throws gives
  /// [VendorAppSetting.unread].
  @visibleForTesting
  static Future<VendorAppSetting> Function(int device) reader = _readRegistry;

  /// What the last reading of reg.exe found, for the info line (the tests' readers give none)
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

  @visibleForTesting
  static void forget() => _kept = null;

  static Future<String> _query(List<String> arguments) async {
    final result = await Process.run('reg', ['query', ...arguments]).timeout(const Duration(seconds: 5));
    return result.exitCode == 0 ? '${result.stdout}' : '';
  }

  static Future<VendorAppSetting> _readRegistry(int device) async {
    if (!Platform.isWindows) {
      return VendorAppSetting.unknown;
    }
    final subkeys = adapterSubkeys(await _query([displayClassKey]));
    if (subkeys.isEmpty) {
      // reg.exe refused the class key or gave nothing: a reading that failed, not a setting
      throw StateError('reg.exe listed no display adapter');
    }
    var found = VendorAppSetting.unknown;
    final details = <String>[];
    for (final subkey in subkeys) {
      final values = registryValues(await _query([subkey]));
      final setting = superResolutionOf(values, device);
      if (setting != null) {
        details.add(superResolutionDetails(subkey, values));
        _details = details.join('; ');
      }
      if (setting == VendorAppSetting.on) {
        return VendorAppSetting.on;
      }
      if (setting != null && found == VendorAppSetting.unknown) {
        found = setting;
      }
    }
    if (details.isEmpty) {
      _details = 'no adapter of this card among ${subkeys.length}';
    }
    return found;
  }
}
