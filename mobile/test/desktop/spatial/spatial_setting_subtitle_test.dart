// The subtitle of the Spatial 2.5D switch on a computer (video_viewer_settings.dart, desktop_spatial_setting_subtitle).
// Since desktop parity lot T1, Linux opens 3D videos in Spatial 2.5D as Windows and macOS do, and the switch shows the
// same subtitle on the three systems: no language may name one system for the 3D videos (the text of build 39 said
// "3D videos on Windows and macOS", which told a Linux user the function did not exist).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the subtitle of the Spatial 2.5D switch names no system, in every language', () {
    final folder = Directory('../i18n');
    final locales = folder.listSync().whereType<File>().where((file) => file.path.endsWith('.json')).toList();
    expect(locales, hasLength(89));
    final english = jsonDecode(File('${folder.path}/en.json').readAsStringSync()) as Map<String, dynamic>;
    expect(
      english['desktop_spatial_setting_subtitle'],
      '3D photos and 3D videos gain depth on a flat screen: the view moves with your head, the mouse, by itself or '
      'with the arrow keys',
    );
    for (final file in locales) {
      final values = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final value = values['desktop_spatial_setting_subtitle'];
      expect(value, isA<String>(), reason: file.path);
      final lower = (value as String).toLowerCase();
      for (final system in ['windows', 'macos', 'mac os', 'linux']) {
        expect(lower, isNot(contains(system)), reason: '${file.path}: $value');
      }
    }
  });
}
