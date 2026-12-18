// The session of one sending by light (lot VQ1), served by the real media bridge over HTTP on loopback, as the web view
// fetches it: the page under its Content-Security-Policy (the app's origin only, WebAssembly and the module Worker of
// the same origin, no inline script or style), the sender byte for byte, light.json, the file and /control never
// cached, only under the session's random id; the element's events posted back, the stop asked through /control.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_session.dart';
import 'package:immich_mobile/domain/services/media_bridge.service.dart';

Future<({int status, HttpHeaders headers, Uint8List body})> _send(
  Uri url, {
  String method = 'GET',
  List<int>? body,
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, url);
    if (body != null) {
      request.contentLength = body.length;
      request.add(body);
    }
    final response = await request.close();
    final received = BytesBuilder(copy: false);
    await response.forEach(received.add);
    return (status: response.statusCode, headers: response.headers, body: received.takeBytes());
  } finally {
    client.close();
  }
}

Map<String, Uint8List> _page() => {
  for (final name in lightPageFiles) name: File('$lightPageAssetFolder/$name').readAsBytesSync(),
  for (final name in vorqaluxSenderFiles) name: File('$vorqaluxSenderAssetFolder/$name').readAsBytesSync(),
};

void main() {
  late LocalMediaBridge bridge;
  late Directory folder;
  late File source;
  late LightSendControl control;
  final events = <LightSendEvent>[];
  const id = '00112233445566778899aabbccddeeff';
  final light = {'v': 1, 'lang': 'fr', 'name': 'beach.jpg', 'size': 20480, 'ready': 'Prêt'};

  setUp(() async {
    events.clear();
    folder = await Directory.systemTemp.createTemp('light_send_session_test');
    source = File('${folder.path}/beach.jpg')..writeAsBytesSync(List.generate(20480, (i) => i % 251));
    control = LightSendControl();
    bridge = LocalMediaBridge();
    await bridge.start();
    bridge.registerGenerated(
      id,
      LightSendSession(id: id, page: _page(), light: light, source: source, control: control, onEvent: events.add),
    );
  });

  tearDown(() async {
    await bridge.stop();
    await folder.delete(recursive: true);
  });

  test('every file of the page is in the assets', () {
    for (final name in lightPageFiles) {
      expect(File('$lightPageAssetFolder/$name').existsSync(), isTrue, reason: name);
    }
  });

  test('the page under the CSP of the plan, never cached', () async {
    final reply = await _send(bridge.urlFor(id, 'index.html'));
    expect(reply.status, HttpStatus.ok);
    expect(reply.headers.value(HttpHeaders.contentTypeHeader), 'text/html; charset=utf-8');
    expect(
      reply.headers.value('content-security-policy'),
      "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; worker-src 'self'; connect-src 'self'; "
      "style-src 'self'; img-src 'self' data: blob:",
    );
    expect(reply.headers.value(HttpHeaders.cacheControlHeader), 'no-store');
    expect(reply.headers.value('x-content-type-options'), 'nosniff');
    expect(reply.headers.value('referrer-policy'), 'no-referrer');
  });

  test('the page has no inline script or style, and the element as the plan sets it', () {
    final html = File('$lightPageAssetFolder/index.html').readAsStringSync();
    expect(RegExp(r'<script(?![^>]*\bsrc=)').hasMatch(html), isFalse, reason: 'every script from a file');
    expect(html, isNot(contains('<style')));
    expect(html, isNot(contains('style=')));
    expect(html, isNot(contains('onclick')));
    final element = RegExp(r'<vorqalux-sender[^>]*>').firstMatch(html)!.group(0)!;
    expect(element, contains('no-picker'));
    expect(element, contains('no-fullscreen'));
    expect(element, contains('speed="standard"'));
    expect(element, isNot(contains('fill')), reason: 'its height comes from light.css');
    final css = File('$lightPageAssetFolder/light.css').readAsStringSync();
    expect(css, contains('height: calc(100vh - 48px)'));
    expect(css, contains('--vorqalux-reserved-height: 48px'));
    expect(css, contains('flex: 0 0 48px'));
  });

  test('the page never starts the sending itself: only the user\'s click on the element\'s Start does', () {
    final js = File('$lightPageAssetFolder/light.js').readAsStringSync();
    expect(js, isNot(contains('.click(')));
    expect(js, isNot(contains('_start')));
    expect(js, isNot(contains('dispatchEvent')));
    expect(js, isNot(contains('requestFullscreen')));
    expect(js, contains('sender.prepare('));
    expect(js, contains('sender.stop()'));
  });

  test('a file chosen or dropped on the element: the page tells its name and size, and puts its name in the bar', () {
    final js = File('$lightPageAssetFolder/light.js').readAsStringSync();
    expect(js, contains("addEventListener('vorqalux-ready'"));
    expect(js, contains("post('ready', { name: detail.name, size: detail.size })"));
    expect(js, contains("fill(texts.ready, '{name}', fileName)"));
    expect(js, contains("fill(texts.sending, '{name}', fileName)"));
  });

  test('the sender byte for byte, as a module script and as WebAssembly', () async {
    final script = await _send(bridge.urlFor(id, 'vorqalux-sender.js'));
    expect(script.headers.value(HttpHeaders.contentTypeHeader), 'text/javascript; charset=utf-8');
    expect(script.body, File('$vorqaluxSenderAssetFolder/vorqalux-sender.js').readAsBytesSync());
    expect(script.headers.value(HttpHeaders.cacheControlHeader), 'no-store');
    final wasm = await _send(bridge.urlFor(id, 'vorqalux-sender.wasm'));
    expect(wasm.headers.value(HttpHeaders.contentTypeHeader), 'application/wasm');
    expect(wasm.body.sublist(0, 4), [0, 0x61, 0x73, 0x6d]);
    expect((await _send(bridge.urlFor(id, 'vorqalux-sender-notice.txt'))).status, HttpStatus.notFound);
  });

  test('light.json and the file, never cached; nothing else', () async {
    final json = await _send(bridge.urlFor(id, 'light.json'));
    expect(jsonDecode(utf8.decode(json.body)), light);
    expect(json.headers.value(HttpHeaders.cacheControlHeader), 'no-store');
    final file = await _send(bridge.urlFor(id, 'file'));
    expect(file.body, source.readAsBytesSync());
    expect(file.headers.value(HttpHeaders.cacheControlHeader), 'no-store');
    expect((await _send(bridge.urlFor(id, 'beach.jpg'))).status, HttpStatus.notFound);
    expect((await _send(bridge.urlFor(id, '..%2Fsecret'))).status, HttpStatus.notFound);
  });

  test('only under the session\'s random id and the bridge\'s token', () async {
    final url = bridge.urlFor(id, 'file');
    expect(
      (await _send(url.replace(path: url.path.replaceFirst(id, 'ffeeddccbbaa99887766554433221100')))).status,
      HttpStatus.notFound,
    );
    final segments = url.pathSegments;
    final otherToken = url.replace(pathSegments: ['0' * segments.first.length, ...segments.skip(1)]);
    expect((await _send(otherToken)).status, HttpStatus.notFound);
  });

  test('/control: the stops asked, the countdown, "Keep sending"', () async {
    Future<Map<String, Object?>> read() async =>
        jsonDecode(utf8.decode((await _send(bridge.urlFor(id, 'control'))).body)) as Map<String, Object?>;
    expect(await read(), {'stop': 0, 'remaining': null, 'keep': false});
    control.remaining = const Duration(seconds: 369);
    control.stop();
    expect(await read(), {'stop': 1, 'remaining': 369, 'keep': false});
    control.kept = true;
    control.remaining = null;
    expect(await read(), {'stop': 1, 'remaining': null, 'keep': true});
    final reply = await _send(bridge.urlFor(id, 'control'));
    expect(reply.headers.value(HttpHeaders.cacheControlHeader), 'no-store');
  });

  test('the events of the element and of the page reach the app; anything else is dropped', () async {
    Future<int> post(String name, String body) async =>
        (await _send(bridge.urlFor(id, name), method: 'POST', body: utf8.encode(body))).status;
    expect(await post('events', '{"type":"prepared"}'), HttpStatus.noContent);
    expect(await post('events', '{"type":"state","state":"sending","previous":"arming"}'), HttpStatus.noContent);
    expect(
      await post(
        'events',
        '{"type":"start","netKiBs":739.7,"minSeconds":2.1,"restart":false,"zoneWidth":3184,"zoneHeight":1920,'
            '"hz":60.0,"exactPixels":true}',
      ),
      HttpStatus.noContent,
    );
    expect(await post('events', '{"type":"stop","reason":"button","seconds":12.5}'), HttpStatus.noContent);
    expect(await post('events', '{"type":"error","where":"init","message":"no worker"}'), HttpStatus.noContent);
    expect(await post('events', '{"type":"keep"}'), HttpStatus.noContent);
    expect(await post('events', '{"type":"close"}'), HttpStatus.noContent);
    expect(await post('events', '{"type":"ready","name":"other.bin","size":30000000}'), HttpStatus.noContent);
    expect(await post('events', '{"type":"ready","name":7,"size":"many"}'), HttpStatus.noContent);
    expect(await post('events', 'not json'), HttpStatus.noContent);
    expect(await post('events', '{"type":"something new"}'), HttpStatus.noContent);
    expect(await post('control', '{"stop":5}'), HttpStatus.notFound);
    expect(await post('file', 'x'), HttpStatus.notFound);
    expect(events, hasLength(9));
    expect(events[0], isA<LightSendPrepared>());
    expect((events[1] as LightSendState).state, 'sending');
    final start = events[2] as LightSendStart;
    expect(start.netKiBs, 739.7);
    expect(start.zoneWidth, 3184);
    expect(start.exactPixels, isTrue);
    expect((events[3] as LightSendStop).reason, 'button');
    expect((events[4] as LightSendError).where, 'init');
    expect(events[5], isA<LightSendKeep>());
    expect(events[6], isA<LightSendClose>());
    final ready = events[7] as LightSendReady;
    expect((ready.name, ready.size), ('other.bin', 30000000));
    final odd = events[8] as LightSendReady;
    expect((odd.name, odd.size), (null, null), reason: 'fields of another type are left out');
  });

  test('nothing is served once the session is unregistered', () async {
    bridge.unregisterGenerated(id);
    expect((await _send(bridge.urlFor(id, 'index.html'))).status, HttpStatus.notFound);
    expect((await _send(bridge.urlFor(id, 'file'))).status, HttpStatus.notFound);
  });
}
