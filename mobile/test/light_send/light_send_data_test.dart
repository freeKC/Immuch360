// A file built in memory sent by light (lot VQ6-SETTINGS-LIGHT: a settings file sealed with the code of the other
// device), through the real media bridge: the page gets the bytes from memory, nothing is written to disk, and a stop
// asked by the app (the other device signed in) goes through /control, then the page closes and the outcome says so.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_service.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_session.dart';
import 'package:immich_mobile/domain/services/media_bridge.service.dart';
import 'package:immich_mobile/domain/services/splat_viewer_host.dart';

class _Host implements LightSendHost {
  Uri? page;
  int closes = 0;
  final closed = Completer<SplatHostClosed>();
  final opened = Completer<void>();

  @override
  Future<SplatHostClosed> openLight(Uri pageUrl, {required String title, required bool raiseBrightness}) {
    page = pageUrl;
    opened.complete();
    return closed.future;
  }

  @override
  Future<void> close() async {
    closes++;
    if (!closed.isCompleted) {
      closed.complete(SplatHostClosed.user);
    }
  }

  @override
  Future<Map<Object?, Object?>?> displayScale() async => null;

  Future<List<int>> bytes(String name) async {
    final client = HttpClient();
    try {
      final response = await (await client.getUrl(page!.resolve(name))).close();
      return [for (final chunk in await response.toList()) ...chunk];
    } finally {
      client.close();
    }
  }
}

void main() {
  late LocalMediaBridge bridge;
  late _Host host;
  late LightSendService service;
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('light_send_data_test');
    bridge = LocalMediaBridge();
    host = _Host();
    service = LightSendService(
      bridge: bridge,
      host: host,
      loadPage: () async => {
        for (final name in lightPageFiles) name: File('$lightPageAssetFolder/$name').readAsBytesSync(),
      },
      tick: const Duration(milliseconds: 10),
      closeAfterStop: const Duration(milliseconds: 50),
    );
  });

  tearDown(() async {
    await bridge.stop();
    await temp.delete(recursive: true);
  });

  final data = Uint8List.fromList(utf8.encode('{"format":"immuch360-settings","sealed":"bytes"}'));

  test('the page gets the bytes from memory, with their size, and nothing of them is written', () async {
    final before = temp.listSync(recursive: true).length;
    final sending = service.sendData(
      data: data,
      name: 'immuch360-settings-2026-12-24.json',
      lang: 'en',
      texts: const {'ready': '{name}'},
      title: 'Send by light',
    );
    await host.opened.future;
    expect(await host.bytes('file'), data);
    final light = jsonDecode(utf8.decode(await host.bytes('light.json'))) as Map<String, Object?>;
    expect(light['name'], 'immuch360-settings-2026-12-24.json');
    expect(light['size'], data.length);
    await host.close();
    final outcome = await sending;
    expect(outcome.end, LightSendEnd.closed);
    expect(outcome.stopped, isFalse);
    expect(temp.listSync(recursive: true).length, before);
  });

  test('a stop asked by the app goes through /control, then the page closes by itself', () async {
    final signedIn = Completer<void>();
    final sending = service.sendData(
      data: data,
      name: 'immuch360-settings-2026-12-24.json',
      lang: 'en',
      texts: const {},
      title: 'Send by light',
      stopWhen: signedIn.future,
    );
    await host.opened.future;
    final control = jsonDecode(utf8.decode(await host.bytes('control'))) as Map<String, Object?>;
    expect(control['stop'], 0);
    signedIn.complete();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final asked = jsonDecode(utf8.decode(await host.bytes('control'))) as Map<String, Object?>;
    expect(asked['stop'], 1);
    final outcome = await sending.timeout(const Duration(seconds: 5));
    expect(outcome.stopped, isTrue);
    expect(host.closes, 1);
  });

  test('a stop that comes after the page closed asks nothing', () async {
    final signedIn = Completer<void>();
    final sending = service.sendData(
      data: data,
      name: 'a.json',
      lang: 'en',
      texts: const {},
      title: 'Send by light',
      stopWhen: signedIn.future,
    );
    await host.opened.future;
    await host.close();
    final outcome = await sending;
    signedIn.complete();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(outcome.stopped, isFalse);
    expect(host.closes, 1);
  });
}
