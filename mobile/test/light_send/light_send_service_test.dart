// One sending by light from start to end (lot VQ1) through the real media bridge, the page played by a fake web view
// that fetches and posts as light.js does: the automatic stop asked through /control once the sending time reaches its
// target (pauses left out), "Keep sending" keeping it off, Esc while nothing is sent closing the page, an element that
// cannot start in this web view said as a web view too old, and the session gone once the page closed. On a TV (lot
// VQ-TV-SEND): the page told it is a TV, and the facts of its screen in the app's log at the first plan.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_service.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_session.dart';
import 'package:immich_mobile/domain/services/media_bridge.service.dart';
import 'package:immich_mobile/domain/services/splat_viewer_host.dart';
import 'package:logging/logging.dart';

/// A web view that the test drives as the page would: [page] is the URL it was given
class _Host implements LightSendHost {
  Uri? page;
  String? title;
  bool? brightness;
  int closes = 0;
  Completer<SplatHostClosed> closed = Completer();
  final opened = Completer<void>();
  SplatHostClosed onClose = SplatHostClosed.user;

  @override
  Future<SplatHostClosed> openLight(Uri pageUrl, {required String title, required bool raiseBrightness}) {
    page = pageUrl;
    this.title = title;
    brightness = raiseBrightness;
    opened.complete();
    return closed.future;
  }

  @override
  Future<void> close() async {
    closes++;
    if (!closed.isCompleted) {
      closed.complete(onClose);
    }
  }

  @override
  Future<Map<Object?, Object?>?> displayScale() async => null;

  Uri url(String name) => page!.resolve(name);

  Future<Map<String, Object?>> get(String name) async {
    final client = HttpClient();
    try {
      final response = await (await client.getUrl(url(name))).close();
      return jsonDecode(await utf8.decodeStream(response)) as Map<String, Object?>;
    } finally {
      client.close();
    }
  }

  Future<int> status(String name) async {
    final client = HttpClient();
    try {
      final response = await (await client.getUrl(url(name))).close();
      await response.drain<void>();
      return response.statusCode;
    } finally {
      client.close();
    }
  }

  Future<void> post(Map<String, Object?> event) async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(url('events'));
      request.add(utf8.encode(jsonEncode(event)));
      await (await request.close()).drain<void>();
    } finally {
      client.close();
    }
  }
}

void main() {
  late LocalMediaBridge bridge;
  late Directory folder;
  late File source;
  late _Host host;
  late Duration now;
  late LightSendService service;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('light_send_service_test');
    source = File('${folder.path}/clip.mp4')..writeAsBytesSync(List.filled(500000, 7));
    bridge = LocalMediaBridge();
    host = _Host();
    now = Duration.zero;
    service = LightSendService(
      bridge: bridge,
      host: host,
      loadPage: () async => {
        for (final name in lightPageFiles) name: File('$lightPageAssetFolder/$name').readAsBytesSync(),
        for (final name in vorqaluxSenderFiles) name: File('$vorqaluxSenderAssetFolder/$name').readAsBytesSync(),
      },
      clock: () => now,
      tick: const Duration(milliseconds: 10),
    );
  });

  tearDown(() async {
    await bridge.stop();
    await folder.delete(recursive: true);
  });

  Future<LightSendOutcome> start({bool raiseBrightness = true, bool tv = false, String? display}) {
    final sending = service.send(
      source: source,
      name: 'clip.mp4',
      bytes: 500000,
      lang: 'en',
      title: 'Send by light',
      raiseBrightness: raiseBrightness,
      texts: {'ready': 'Send by light: clip.mp4', 'stopsIn': 'Stops by itself in {time}'},
      tv: tv,
      display: display,
    );
    return sending;
  }

  Future<void> ticks() => Future<void>.delayed(const Duration(milliseconds: 60));

  test('the page and its texts; the automatic stop asked once the sending time reaches its target', () async {
    final sending = start(raiseBrightness: false);
    await host.opened.future;
    expect(host.page!.path, endsWith('/index.html'));
    expect(host.title, 'Send by light');
    expect(host.brightness, isFalse);
    final light = await host.get('light.json');
    expect(light['lang'], 'en');
    expect(light['name'], 'clip.mp4');
    expect(light['size'], 500000);
    expect(light['stopsIn'], 'Stops by itself in {time}');
    expect(light.containsKey('tv'), isFalse, reason: 'not a TV: the page as before');

    await host.post({'type': 'state', 'state': 'arming'});
    await host.post({'type': 'start', 'netKiBs': 680.0});
    await host.post({'type': 'state', 'state': 'sending'});
    await ticks();
    expect(await host.get('control'), {'stop': 0, 'remaining': 60, 'keep': false});
    now += const Duration(seconds: 30);
    await host.post({'type': 'state', 'state': 'suspended'});
    now += const Duration(minutes: 10);
    await ticks();
    expect((await host.get('control'))['stop'], 0, reason: 'a pause does not count');
    await host.post({'type': 'state', 'state': 'sending'});
    now += const Duration(seconds: 30);
    await ticks();
    expect((await host.get('control'))['stop'], 1, reason: 'the stop asked');
    await ticks();
    expect((await host.get('control'))['stop'], 1, reason: 'once');
    await host.post({'type': 'state', 'state': 'stopped'});
    await host.post({'type': 'stop', 'reason': 'api'});

    // Esc while nothing is sent: the page asks to close
    await host.post({'type': 'close'});
    final outcome = await sending;
    expect(host.closes, 1);
    expect(outcome.end, LightSendEnd.closed);
    expect(outcome.sent, const Duration(seconds: 60));
    expect(await host.status('index.html'), HttpStatus.notFound, reason: 'the session is gone');
  });

  test('"Keep sending": no automatic stop for this emission', () async {
    final sending = start();
    await host.opened.future;
    await host.post({'type': 'start', 'netKiBs': 680.0});
    await host.post({'type': 'state', 'state': 'sending'});
    await host.post({'type': 'keep'});
    now += const Duration(hours: 2);
    await ticks();
    expect(await host.get('control'), {'stop': 0, 'remaining': null, 'keep': true});
    await host.close();
    final outcome = await sending;
    expect(outcome.end, LightSendEnd.closed);
    expect(outcome.sent, const Duration(hours: 2));
  });

  test('another file chosen or dropped on the element: the automatic stop counts on its size', () async {
    final sending = start();
    await host.opened.future;
    // The app's own file first (0.5 MB: the floor of 60 s), then a clip of 30 MB the user chose in the element
    await host.post({'type': 'state', 'state': 'ready'});
    await host.post({'type': 'ready', 'name': 'clip.mp4', 'size': 500000});
    await host.post({'type': 'state', 'state': 'ready'});
    await host.post({'type': 'ready', 'name': 'other.bin', 'size': 30000000});
    await host.post({'type': 'state', 'state': 'arming'});
    await host.post({'type': 'start', 'netKiBs': 680.0});
    await host.post({'type': 'state', 'state': 'sending'});
    await ticks();
    // 30,000,000 bytes at 0.35 of 680 KiB/s: about 123 s a lap, three laps 369 s
    expect(await host.get('control'), {'stop': 0, 'remaining': 369, 'keep': false});
    now += const Duration(seconds: 61);
    await ticks();
    expect((await host.get('control'))['stop'], 0, reason: 'the first lap of the larger file is not cut');

    // Back to a small file: its own floor again
    await host.post({'type': 'state', 'state': 'stopped'});
    await host.post({'type': 'ready', 'name': 'small.jpg', 'size': 400000});
    await host.post({'type': 'state', 'state': 'sending'});
    await host.post({'type': 'start', 'netKiBs': 680.0});
    await ticks();
    expect((await host.get('control'))['remaining'], 60);
    await host.close();
    await sending;
  });

  test('an element that cannot start in this web view: the page closes, said as a web view too old', () async {
    final sending = start();
    await host.opened.future;
    await host.post({'type': 'error', 'where': 'init', 'message': 'Worker blocked'});
    final outcome = await sending;
    expect(host.closes, 1);
    expect(outcome.end, LightSendEnd.noWebView);
  });

  test('no web view, or one that failed, as the host says', () async {
    host.onClose = SplatHostClosed.noWebView;
    var sending = start();
    await host.opened.future;
    await host.close();
    expect((await sending).end, LightSendEnd.noWebView);

    host = _Host()..onClose = SplatHostClosed.rendererGone;
    service = LightSendService(
      bridge: bridge,
      host: host,
      loadPage: () async => {
        for (final name in lightPageFiles) name: File('$lightPageAssetFolder/$name').readAsBytesSync(),
      },
      clock: () => now,
    );
    sending = start();
    await host.opened.future;
    await host.close();
    expect((await sending).end, LightSendEnd.failed);
  });

  test('a TV: the page told so, and the facts of its screen in the log at the first plan, once', () async {
    final records = <LogRecord>[];
    final listening = Logger.root.onRecord.listen(records.add);
    addTearDown(listening.cancel);
    final level = Logger.root.level;
    Logger.root.level = Level.ALL;
    addTearDown(() => Logger.root.level = level);
    final sending = start(
      tv: true,
      display: 'WebView 131; mode 3840x2160 at 50.0 Hz (id 2); offers 3840x2160 at 60.0, 50.0 Hz',
    );
    await host.opened.future;
    final light = await host.get('light.json');
    expect(light['tv'], isTrue);
    const view = {'cssWidth': 960, 'cssHeight': 540, 'dpr': 2, 'boxWidth': 864, 'boxHeight': 432};
    await host.post({'type': 'plan', 'ok': true, 'frameWidth': 1712, 'frameHeight': 848, 'module': 16, 'view': view});
    await host.post({'type': 'plan', 'ok': true, 'frameWidth': 1712, 'frameHeight': 848, 'module': 16, 'view': view});
    await ticks();
    final lines = records.where((record) => record.message.startsWith('The screen of this TV')).toList();
    expect(lines, hasLength(1), reason: 'at the first plan only');
    expect(lines.single.level, Level.INFO);
    expect(
      lines.single.message,
      'The screen of this TV at the first plan: web view 960x540 CSS px at devicePixelRatio 2, the element 864x432 CSS '
      'px, 1728x864 device px, frame 1712x848 (module 16); WebView 131; mode 3840x2160 at 50.0 Hz (id 2); offers '
      '3840x2160 at 60.0, 50.0 Hz',
    );
    await host.close();
    await sending;
  });

  test('not a TV: no line of a TV, whatever the page posts', () async {
    final records = <LogRecord>[];
    final listening = Logger.root.onRecord.listen(records.add);
    addTearDown(listening.cancel);
    final sending = start();
    await host.opened.future;
    await host.post({'type': 'plan', 'ok': true, 'frameWidth': 1712, 'frameHeight': 848, 'module': 16});
    await ticks();
    expect(records.where((record) => record.message.startsWith('The screen of this TV')), isEmpty);
    await host.close();
    await sending;
  });
}
