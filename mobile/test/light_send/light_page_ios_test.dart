// Send by light on iPhone and iPad (lot VQ5-IOS-SEND; plan of 20 December 2026, M8 and M12), read in the sources:
// the light page opens only through the flow that shows the warning and the sheet (no other path in the app calls a
// host's openLight or the sending service), and "Choose another file" of VORQALUX's element is answered by the page
// script of the iPhone's host: the element's hidden file input and a file dropped on the page never reach the system's
// picker, window.immuchChooserRefused() (light.js, lot VQ3-ANDROID-RX) puts M8's line in the bar where the page has it,
// and the page tells the app with a "chooser" event. The script runs in the WKWebView of the simulator workflow
// (immuch360-ios-light-sim.yml); here its text and the event are checked.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_session.dart';
import 'package:path/path.dart' as p;

/// The Dart files of the app, with their text
Map<String, String> _lib() => {
  for (final file in Directory('lib').listSync(recursive: true).whereType<File>())
    if (file.path.endsWith('.dart') && !file.path.endsWith('.g.dart'))
      p.posix.joinAll(p.split(file.path)): file.readAsStringSync(),
};

/// [text] without its comments, so that a sentence that names a call is not one
String _code(String text) => text.replaceAll(RegExp(r'//[^\n]*'), '');

void main() {
  final rules = File('ios/Runner/Core/LightPageRules.swift');
  final controller = File('ios/Runner/Core/LightPageViewController.swift');

  test('the light page opens only from the sending service, which only the flow of the sheet starts', () {
    final lib = _lib();
    final opens = {
      for (final MapEntry(:key, :value) in lib.entries)
        if (RegExp(r'\.openLight\(').hasMatch(_code(value))) key,
    };
    expect(opens, {
      'lib/domain/services/light_send/light_send_service.dart',
      // The two hosts that forward the call to their native side
      'lib/infrastructure/splat/pigeon_splat_viewer_host.dart',
    });
    final services = {
      for (final MapEntry(:key, :value) in lib.entries)
        if (_code(value).contains('lightSendServiceProvider')) key,
    };
    expect(services, {
      'lib/providers/light_send/light_send.provider.dart',
      'lib/presentation/widgets/light_send/light_send_flow.dart',
    });
    final pages = {
      for (final MapEntry(:key, :value) in lib.entries)
        if (_code(value).contains('LightPageHostApi')) key,
    };
    expect(pages, {'lib/infrastructure/light_send/pigeon_light_page_host.dart'});
    // In the flow, the sending comes after the sheet's answer, and only when it is "send"
    final flow = _code(lib['lib/presentation/widgets/light_send/light_send_flow.dart']!);
    final sheet = flow.indexOf('await showLightSendSheet(');
    final send = flow.indexOf('await service.send(');
    expect(sheet, greaterThan(0));
    expect(send, greaterThan(sheet));
    expect(flow.substring(sheet, send), contains('if (choice != LightSendChoice.send || !navigator.mounted) {'));
  });

  test("the iPhone's page script turns the element's file input and a dropped file into the app's answer", () {
    final swift = rules.readAsStringSync();
    final start = swift.indexOf('static let chooserScript = """');
    expect(start, greaterThan(0));
    final script = swift.substring(start, swift.indexOf('"""', start + 32));
    // The element calls its hidden input's click() (vorqalux-sender.js L1277): the prototype's, replaced for a file
    // input only
    expect(script, contains('const click = HTMLInputElement.prototype.click;'));
    expect(script, contains('HTMLInputElement.prototype.click = function () {'));
    expect(script, contains("if (this.type === 'file') {"));
    expect(script, contains('return click.call(this);'));
    expect(script, contains('HTMLInputElement.prototype.showPicker'));
    // A file dropped on the page: stopped at the window, before the element's own listener
    // Each handler on its own: in capture, the browser's own handling prevented, the element's listener never reached
    String handler(String type) {
      final at = script.indexOf("window.addEventListener('$type', (event) => {");
      expect(at, greaterThan(0), reason: type);
      return script.substring(at, script.indexOf('}, true);', at) + '}, true);'.length);
    }

    for (final type in ['dragover', 'drop']) {
      final body = handler(type);
      expect(body, contains('if (!files(event)) return;'), reason: type);
      expect(body, contains('event.preventDefault();'), reason: type);
      expect(body, contains('event.stopImmediatePropagation();'), reason: type);
    }
    expect(handler('drop'), contains('refuse();'));
    expect(handler('dragover'), isNot(contains('refuse();')));
    // M8's line where the page has it (light.js of lot VQ3-ANDROID-RX), and the app told
    expect(script, contains("if (typeof window.immuchChooserRefused === 'function') window.immuchChooserRefused();"));
    expect(script, contains("JSON.stringify({ type: 'chooser' })"));
    expect(script, contains("fetch('events',"));
    // Never a click of its own: the element starts only on a trusted click
    expect(script, isNot(contains('.click()')));
    expect(script, isNot(contains('dispatchEvent')));
  });

  test('the script is the host\'s own, at document start, in the main frame; light.js is not changed for it', () {
    final swift = controller.readAsStringSync();
    expect(
      swift,
      contains(
        'WKUserScript(source: LightPageRules.chooserScript, injectionTime: .atDocumentStart, '
        'forMainFrameOnly: true)',
      ),
    );
    final js = File('$lightPageAssetFolder/light.js').readAsStringSync();
    expect(js, isNot(contains('HTMLInputElement')));
  });

  test('the "chooser" event of the page is read by the app', () {
    expect(LightSendEvent.parse({'type': 'chooser'}), isA<LightSendChooser>());
  });
}
