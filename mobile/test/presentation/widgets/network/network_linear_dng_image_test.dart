import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/tiff_photos.dart' show UndecodablePhotos;
import 'package:immich_mobile/presentation/widgets/network/network_linear_dng_image.dart';
import 'package:immich_mobile/presentation/widgets/network/network_tiff_image.dart' show undecodableShareKey;

import '../../../domain/services/linear_dng_fixture.dart';

/// A media bridge for the tests: serves [bytes] at any path, by ranges, and counts the bytes it sends
class _Bridge {
  _Bridge(this.bytes);

  final Uint8List bytes;
  late final HttpServer _server;
  var sent = 0;
  var whole = 0;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      final range = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
      final response = request.response;
      if (range == null) {
        whole++;
        response.contentLength = bytes.length;
        response.add(bytes);
        sent += bytes.length;
      } else {
        final start = int.parse(range.group(1)!);
        final end = int.parse(range.group(2)!).clamp(0, bytes.length - 1);
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/${bytes.length}');
        response.add(Uint8List.sublistView(bytes, start, end + 1));
        sent += end + 1 - start;
      }
      await response.close();
    });
  }

  Uri url(String name) => Uri.parse('http://127.0.0.1:${_server.port}/share/$name');

  Future<void> stop() => _server.close(force: true);
}

Future<ImageInfo> _resolve(ImageProvider provider) {
  final done = Completer<ImageInfo>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (image, _) {
      stream.removeListener(listener);
      done.complete(image);
    },
    onError: (error, stack) {
      stream.removeListener(listener);
      done.completeError(error, stack);
    },
  );
  stream.addListener(listener);
  return done.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The binding answers every request of the tests with a 400: this one talks to the bridge of the test, on loopback
  setUpAll(() => HttpOverrides.global = null);

  setUp(() {
    UndecodablePhotos.instance.clear();
    PaintingBinding.instance.imageCache.clear();
  });

  test('a LinearRaw DNG of a share is read by ranges and shown at the size asked for', () async {
    final bridge = _Bridge(buildLinearDng(width: 64, height: 32, samples: (x, y) => [x * 200, y * 400, 3000]));
    await bridge.start();
    try {
      final url = bridge.url('IMG_PureShot.dng');
      expect(NetworkLinearDngImage.handles(url, desktop: true), isTrue);
      expect(NetworkLinearDngImage.handles(url, desktop: false), isFalse);
      final info = await _resolve(NetworkLinearDngImage(url, maxSide: 32, fallback: MemoryImage(Uint8List(0))));
      expect((info.image.width, info.image.height), (32, 16));
      info.dispose();
      expect(bridge.whole, 0, reason: 'never the whole file in one answer');
    } finally {
      await bridge.stop();
    }
  });

  test('a share that drops the connection gives an error, never a picture that stays loading', () async {
    // A bridge gone wrong: each connection closed as soon as it opens
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((socket) => socket.destroy());
    try {
      final url = Uri.parse('http://127.0.0.1:${server.port}/share/IMG_PureShot.dng');
      await expectLater(
        _resolve(
          NetworkLinearDngImage(url, maxSide: 32, fallback: MemoryImage(Uint8List(0))),
        ).timeout(const Duration(seconds: 10)),
        throwsA(isA<IOException>()),
      );
      expect(UndecodablePhotos.instance.failureOf(undecodableShareKey(url)), isNull, reason: 'tried again later');
    } finally {
      await server.close();
    }
  });

  test('a DNG of sensor data takes the path of the other photos of a share', () async {
    final bridge = _Bridge(
      buildLinearDng(width: 64, height: 32, samples: (_, _) => const [1, 2, 3], photometric: 32803),
    );
    await bridge.start();
    // A PNG of 2 x 2 pixels stands for what the engine would make of the file
    final png = Uint8List.fromList(const [
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, //
      0x00, 0x02, 0x00, 0x00, 0x00, 0x02, 0x08, 0x02, 0x00, 0x00, 0x00, 0xFD, 0xD4, 0x9A, 0x73, 0x00, 0x00, 0x00, //
      0x10, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x44, 0x0C, 0x10, 0x0A, 0x00, 0x1F, //
      0xEE, 0x03, 0xFD, 0x8B, 0x5F, 0x14, 0xD4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, //
      0x82,
    ]);
    try {
      final info = await _resolve(
        NetworkLinearDngImage(bridge.url('mosaic.dng'), maxSide: 32, fallback: MemoryImage(png)),
      );
      expect((info.image.width, info.image.height), (2, 2), reason: 'the picture of the fallback');
      info.dispose();
    } finally {
      await bridge.stop();
    }
  });
}
