// The setting of the videos the server converts while they play: three values, stored by name.

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/realtime_conversion.dart';
import 'package:immich_mobile/domain/models/settings_key.dart';

void main() {
  test('automatic until the user picks another value', () {
    expect(defaultConfig.viewer.realtimeConversion, RealtimeConversion.automatic);
    expect(defaultConfig.read(SettingsKey.viewerRealtimeConversion), RealtimeConversion.automatic);
  });

  test('each value is stored under its name and read again', () {
    expect(RealtimeConversion.values.map(SettingsKey.viewerRealtimeConversion.encode), [
      'automatic',
      'onRequest',
      'always',
    ]);
    for (final value in RealtimeConversion.values) {
      final stored = SettingsKey.viewerRealtimeConversion.decode(SettingsKey.viewerRealtimeConversion.encode(value));
      final config = defaultConfig.write(SettingsKey.viewerRealtimeConversion, stored);
      expect(config.read(SettingsKey.viewerRealtimeConversion), value);
      expect(config.viewer.videoSource, defaultConfig.viewer.videoSource, reason: 'the other settings stay');
    }
  });
}
