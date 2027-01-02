// The lines said when a file is shared to the app with no session (share_needs_server) or without a server
// (share_received_needs_server): the app's snackbar shows two lines and cuts the rest, so each must hold in them on a small phone, in English and in French, and name the
// choice of the welcome page as its button does. Drawn with the app's own snackbar, theme and font.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/services/toast.service.dart';
import 'package:immich_mobile/theme/theme_data.dart';
import 'package:immich_ui/immich_ui.dart';

void main() {
  setUpAll(() async {
    final font = FontLoader('GoogleSans');
    for (final face in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final bytes = File('fonts/GoogleSans/GoogleSans-$face.ttf').readAsBytesSync();
      font.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await font.load();
  });

  for (final language in ['en', 'fr']) {
    final texts = jsonDecode(File('../i18n/$language.json').readAsStringSync()) as Map<String, Object?>;
    final line = texts['share_needs_server']! as String;
    // The longest of its two forms, as the plural of the app's translations gives it
    final received = RegExp(
      r'other \{([^}]*)\}',
    ).firstMatch(texts['share_received_needs_server']! as String)!.group(1)!.replaceAll('#', '128');

    test('$language: the line names the choice of the welcome page', () {
      expect(line, contains(texts['login_form_use_without_server']! as String));
    });

    for (final width in [360.0, 412.0, 800.0, 960.0]) {
      testWidgets('$language: whole within the two lines shown, ${width.round()} dp wide', (tester) async {
        tester.view.physicalSize = Size(width, 780) * 3;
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
        for (final shown in [line, received]) {
          await const ToastService().error(shown);
          await tester.pumpAndSettle();

          final paragraph = tester.renderObject<RenderParagraph>(find.text(shown));
          expect(paragraph.maxLines, 2);
          expect(paragraph.didExceedMaxLines, isFalse, reason: shown);
          scaffoldMessengerKey.currentState!.removeCurrentSnackBar();
          await tester.pumpAndSettle();
        }
      });
    }
  }
}
