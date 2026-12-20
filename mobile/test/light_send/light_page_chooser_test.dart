// "Choose another file" of the light page on a phone (lot VQ3-ANDROID-RX; plan of 20 December 2026, M8): VORQALUX's
// element shows it whatever no-picker says, and on a phone the file is chosen in the app. Android answers the element's
// file chooser with nothing and calls window.immuchChooserRefused() (SplatViewerRules.chooserRefusedScript, tested in
// Kotlin); the iPhone's page script calls the same function (lot VQ5-IOS-SEND). The function puts the app's line in the
// bar until a file is taken or a sending starts, and the flow gives that line, in the user's language.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_session.dart';

void main() {
  final js = File('$lightPageAssetFolder/light.js').readAsStringSync();

  test('the page has window.immuchChooserRefused, which shows the chooser line in the bar', () {
    expect(js, contains('window.immuchChooserRefused = () => {'));
    final body = js.substring(js.indexOf('window.immuchChooserRefused = () => {'));
    final function = body.substring(0, body.indexOf('};') + 2);
    expect(function, contains('chooserRefused = true;'));
    expect(function, contains('showBar();'));
    expect(js, contains('if (chooserRefused && !ACTIVE.has(state) && texts.chooserRefused) {'));
    expect(js, contains('line = texts.chooserRefused;'));
  });

  test('the line goes once a file is taken or a sending starts; the function never starts anything', () {
    final ready = js.substring(js.indexOf("sender.addEventListener('vorqalux-ready'"));
    expect(ready.substring(0, ready.indexOf('});')), contains('chooserRefused = false;'));
    expect(js, contains('if (ACTIVE.has(state)) chooserRefused = false;'));
    final body = js.substring(js.indexOf('window.immuchChooserRefused = () => {'));
    final function = body.substring(0, body.indexOf('};') + 2);
    expect(function, isNot(contains('post(')));
    expect(function, isNot(contains('sender.')));
  });

  test('the line in English and French: close this, choose the other file in Immuch360', () {
    final en = File('../i18n/en.json').readAsStringSync();
    expect(
      en,
      contains('"light_send_bar_chooser_refused": "To send another file, close this and choose it in Immuch360."'),
    );
    final fr = File('../i18n/fr.json').readAsStringSync();
    expect(
      fr,
      contains(
        '"light_send_bar_chooser_refused": "Pour envoyer un autre fichier, fermez cette page et choisissez-le dans '
        'Immuch360."',
      ),
    );
  });
}
