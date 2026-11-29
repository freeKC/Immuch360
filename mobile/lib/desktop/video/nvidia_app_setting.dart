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
// seconds; kept [NvidiaAppSetting.keepFor] so that the replanning of a video does not run them again.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

final _log = Logger('NvidiaAppSetting');

/// What the NVIDIA app shows of RTX Video Super Resolution
enum VendorAppSetting { on, off, unknown }

/// The PCI vendor id of NVIDIA
const nvidiaVendorId = 0x10de;

/// The display adapters' class key
const displayClassKey = r'HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}';

/// The registry value of the setting, see the top of this file
const superResolutionValue = '_User_Global_XEN_SuperResolution';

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

abstract final class NvidiaAppSetting {
  /// How long a reading is kept
  static const keepFor = Duration(seconds: 10);

  /// What reads the registry for the card [device]: reg.exe by default, a fake in the tests
  @visibleForTesting
  static Future<VendorAppSetting> Function(int device) reader = _readRegistry;

  static ({int device, DateTime at, VendorAppSetting setting})? _kept;

  /// RTX Video Super Resolution in the NVIDIA app for the NVIDIA card [device]
  static Future<VendorAppSetting> superResolution(int device) async {
    final kept = _kept;
    final now = DateTime.now();
    if (kept != null && kept.device == device && now.difference(kept.at) < keepFor) {
      return kept.setting;
    }
    VendorAppSetting setting;
    try {
      setting = await reader(device);
    } catch (error) {
      _log.fine('The NVIDIA app setting could not be read: $error');
      setting = VendorAppSetting.unknown;
    }
    _kept = (device: device, at: now, setting: setting);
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
    var found = VendorAppSetting.unknown;
    for (final subkey in adapterSubkeys(await _query([displayClassKey]))) {
      final setting = superResolutionOf(registryValues(await _query([subkey])), device);
      if (setting == VendorAppSetting.on) {
        return VendorAppSetting.on;
      }
      if (setting != null && found == VendorAppSetting.unknown) {
        found = setting;
      }
    }
    return found;
  }
}
