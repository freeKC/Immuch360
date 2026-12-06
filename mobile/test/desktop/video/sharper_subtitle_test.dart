// The subtitle of "Sharper picture" in the settings of the videos (video_picture_setting.dart,
// video_picture_sharper_subtitle). Since desktop parity lot F1 (item 7) the sharper picture is on by default on Linux
// and macOS too where the graphics chip can afford it (picture_gpu_of_system.dart): no language may say it is off by
// default on Linux and macOS, and every language names the Apple chips that get it by default.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the subtitle of the sharper picture names no system, and the Apple chips, in every language', () {
    final folder = Directory('../i18n');
    final locales = folder.listSync().whereType<File>().where((file) => file.path.endsWith('.json')).toList();
    expect(locales, hasLength(89));
    for (final file in locales) {
      final values = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final value = values['video_picture_sharper_subtitle'];
      expect(value, isA<String>(), reason: file.path);
      final lower = (value as String).toLowerCase();
      for (final system in ['windows', 'macos', 'mac os', 'linux']) {
        expect(lower, isNot(contains(system)), reason: '${file.path}: $value');
      }
      expect(value, contains('Apple'), reason: '${file.path}: $value');
      expect(value, contains('16'), reason: '${file.path}: $value');
      expect(value, contains('4K'), reason: '${file.path}: $value');
      expect(value, contains('1440'), reason: '${file.path}: $value');
    }
  });
}
