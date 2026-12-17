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

  // Desktop parity lot M2 (the F1 audit's note 3): on Linux the default keeps the sharper picture off when Vulkan lists
  // the processor's graphics beside the card (a hybrid laptop draws on them unless told otherwise, and the app cannot
  // tell which one draws), so the subtitle says so instead of promising it with any card of 4 GB
  test('the English subtitle says when the processor\'s graphics keep it off by default', () {
    final values = jsonDecode(File('../i18n/en.json').readAsStringSync()) as Map<String, dynamic>;
    expect(
      values['video_picture_sharper_subtitle'],
      'A video smaller than the window is drawn at the size it is shown, with a finer enlargement than a plain stretch. '
      'The gain is small, most visible on thin diagonal lines and small text. '
      'On by default with a graphics card that has 4 GB or more of memory of its own, or an Apple chip with 16 GB of '
      'memory or more, up to 4K. Off by default with other graphics chips, where it goes up to 1440 lines. Also off by '
      'default when the processor\'s own graphics may draw the picture instead of the card.',
    );
  });

  // Promised to a user of Discussion 25 who saw no change on a sharp 720p clip (1 Dec): the description of the switch
  // says plainly that the gain is small, right after what the switch does, in English and in French
  test('the subtitle says the gain is small, in English and in French', () {
    String subtitle(String locale) {
      final values = jsonDecode(File('../i18n/$locale.json').readAsStringSync()) as Map<String, dynamic>;
      return values['video_picture_sharper_subtitle'] as String;
    }

    expect(
      subtitle('en'),
      startsWith(
        'A video smaller than the window is drawn at the size it is shown, with a finer enlargement than a plain '
        'stretch. The gain is small, most visible on thin diagonal lines and small text. On by default',
      ),
    );
    expect(subtitle('en_GB'), subtitle('en'));
    expect(
      subtitle('fr'),
      startsWith(
        'Une vidéo plus petite que la fenêtre est rendue à la taille où elle s’affiche, avec un agrandissement plus fin '
        'qu’un simple étirement. L’amélioration est légère et se voit surtout sur les fines lignes obliques et les '
        'petits caractères. Activé par défaut',
      ),
    );
  });

  // The same sentence in the 87 other languages, each in its own words: one sentence more than the four of what the
  // switch does and its defaults. Thai and Northern Khmer (in Thai script) part their sentences with a space and no
  // mark, so they are read for the words of thin slanted lines instead.
  test('the subtitle has the sentence of the small gain in every language', () {
    final ends = RegExp(r'。|[.։។।۔](?=\s|$)');
    final locales = Directory('../i18n').listSync().whereType<File>().where((file) => file.path.endsWith('.json'));
    for (final file in locales) {
      final value =
          (jsonDecode(file.readAsStringSync()) as Map<String, dynamic>)['video_picture_sharper_subtitle'] as String;
      final locale = file.uri.pathSegments.last.replaceAll('.json', '');
      if (locale == 'th' || locale == 'kxm') {
        expect(value, contains('เส้นเฉียงบาง'), reason: '${file.path}: $value');
      } else {
        expect(ends.allMatches(value), hasLength(5), reason: '${file.path}: $value');
      }
    }
  });
}
