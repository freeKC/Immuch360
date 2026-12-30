// The line said when a file handed over by another app cannot be read (view_intent_cannot_read): the app's snackbar
// shows two lines and cuts the rest, so what to do (another file browser, a network share) must come within those two
// lines on a small phone, with the long path of a phone's camera folder, in English and in French. Drawn with the
// app's own snackbar, theme and font.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/services/toast.service.dart';
import 'package:immich_mobile/theme/theme_data.dart';
import 'package:immich_ui/immich_ui.dart';

/// The words of the way forward, per language: each must be on screen
const _wayForward = {
  'en': ['another file browser', 'from a network share'],
  'fr': ['autre gestionnaire de fichiers', 'depuis un partage réseau'],
};

const _paths = [
  // A raw Insta360 video in the camera folder of a phone
  '/storage/emulated/0/DCIM/Camera/VID_20241230_101500_00_001.insv',
  // A DJI video on a USB disk
  '/storage/1A2B-3C4D/DCIM/DJI_001/CAM_20261021143200_0003_D.OSV',
  // A link whose copy failed
  'content://com.android.externalstorage.documents/document/primary%3AMovies%2Fflat.mkv',
];

/// The screens it must hold on, in logical pixels: a small phone (Galaxy S24), a larger one, a tablet, a 1080p TV
const _screens = {
  'phone 360 dp': Size(360, 780),
  'phone 412 dp': Size(412, 915),
  'tablet 800 dp': Size(800, 1280),
  'TV 960 dp': Size(960, 540),
};

String _line(String language, String path) {
  final texts = jsonDecode(File('../i18n/$language.json').readAsStringSync()) as Map<String, Object?>;
  return (texts['view_intent_cannot_read']! as String).replaceAll('{path}', path);
}

void main() {
  setUpAll(() async {
    final font = FontLoader('GoogleSans');
    for (final face in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final bytes = File('fonts/GoogleSans/GoogleSans-$face.ttf').readAsBytesSync();
      font.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await font.load();
  });

  for (final screen in _screens.entries) {
    for (final language in _wayForward.keys) {
      testWidgets('${screen.key}, $language: what to do is within the two lines shown, whatever the path', (
        tester,
      ) async {
        tester.view.physicalSize = screen.value * 3;
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        final locale = Locale(language);
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            theme: getThemeData(
              colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
              locale: locale,
            ),
            scaffoldMessengerKey: scaffoldMessengerKey,
            home: const Scaffold(body: SizedBox.expand()),
          ),
        );

        for (final path in _paths) {
          final line = _line(language, path);
          await const ToastService().error(line);
          await tester.pumpAndSettle();

          final paragraph = tester.renderObject<RenderParagraph>(find.text(line));
          expect(paragraph.maxLines, 2, reason: 'the snackbar shows two lines');
          for (final words in _wayForward[language]!) {
            final end = line.indexOf(words);
            expect(end, isNonNegative, reason: '"$words" in the $language line');
            // The line up to these words, then the ellipsis the snackbar puts where it cuts: within two lines
            final shown = TextPainter(
              text: TextSpan(text: '${line.substring(0, end + words.length)}\u2026', style: paragraph.text.style),
              textDirection: TextDirection.ltr,
              textScaler: paragraph.textScaler,
            )..layout(maxWidth: paragraph.size.width);
            expect(
              shown.computeLineMetrics().length,
              lessThanOrEqualTo(2),
              reason: '"$words" shown on a ${screen.key} screen for $path: $line',
            );
            shown.dispose();
          }
          scaffoldMessengerKey.currentState!.removeCurrentSnackBar();
          await tester.pumpAndSettle();
        }
      });
    }
  }
}
