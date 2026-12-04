import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:image/image.dart' as img;
import 'package:immich_mobile/domain/services/linear_dng.dart';
import 'package:immich_mobile/domain/services/tiff_photos.dart' show UndecodablePhotos;
import 'package:immich_mobile/presentation/widgets/network/network_linear_dng_image.dart';
import 'package:immich_mobile/presentation/widgets/network/network_media_tile.widget.dart' show NetworkThumbnailImage;
import 'package:immich_mobile/presentation/widgets/network/network_status.widget.dart' show networkErrorMessage;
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

/// How [_FlakyBridge] fails: each connection cut as it opens, a 503 to every request (what the media bridge answers
/// while the share cannot read the file), or a 404 (the file gone)
enum _Failure { drop, unavailable, notFound }

/// A media bridge that fails as [failure] says, else serves [bytes] by ranges and [whole] (what the engine would make
/// of the file) to a request without a range
class _FlakyBridge {
  _FlakyBridge(this.bytes, {Uint8List? whole}) : whole = whole ?? bytes;

  final Uint8List bytes;
  final Uint8List whole;
  _Failure? failure;

  /// A 503 to the first range that does not start the file, once
  bool failImageRangeOnce = false;
  bool failedOnce = false;
  var requests = 0;
  late final HttpServer _server;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      requests++;
      final response = request.response;
      final range = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
      if (failure == _Failure.drop) {
        (await response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      final start = range == null ? 0 : int.parse(range.group(1)!);
      if (failure == _Failure.notFound) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      if (failure == _Failure.unavailable || (failImageRangeOnce && !failedOnce && start > 0)) {
        failedOnce = failedOnce || start > 0;
        response.statusCode = HttpStatus.serviceUnavailable;
        await response.close();
        return;
      }
      if (range == null) {
        response
          ..contentLength = whole.length
          ..add(whole);
      } else {
        final end = int.parse(range.group(2)!).clamp(0, bytes.length - 1);
        response
          ..statusCode = HttpStatus.partialContent
          ..headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/${bytes.length}')
          ..add(Uint8List.sublistView(bytes, start, end + 1));
      }
      await response.close();
    });
  }

  Uri url(String name) => Uri.parse('http://127.0.0.1:${_server.port}/share/$name');

  Future<void> stop() => _server.close(force: true);
}

/// A PNG of 2 x 2 pixels: what the engine would make of a DNG of sensor data
final _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, //
  0x00, 0x02, 0x00, 0x00, 0x00, 0x02, 0x08, 0x02, 0x00, 0x00, 0x00, 0xFD, 0xD4, 0x9A, 0x73, 0x00, 0x00, 0x00, //
  0x10, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x44, 0x0C, 0x10, 0x0A, 0x00, 0x1F, //
  0xEE, 0x03, 0xFD, 0x8B, 0x5F, 0x14, 0xD4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, //
  0x82,
]);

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

  test('a tile takes the JPEG preview of the DNG, unless the DNG is turned: then its reader', () async {
    // The preview red, the image blue: which one made the tile shows
    final red = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 640, height: 320)..clear(img.ColorRgb8(220, 20, 20)), quality: 95),
    );
    Uint8List blueDng({int orientation = 1}) => buildLinearDng(
      samples: (_, _) => const [819, 1638, 9830],
      colorMatrix: srgbColorMatrix,
      neutral: const [1, 1, 1],
      baselineExposure: 0,
      orientation: orientation,
      previewJpeg: red,
      previewWidth: 640,
      previewHeight: 320,
    );
    Future<List<int>> topLeft(Uint8List dng) async {
      final bridge = _Bridge(dng);
      await bridge.start();
      try {
        final info = await _resolve(
          NetworkLinearDngImage(
            bridge.url('tile.dng'),
            maxSide: 64,
            preferPreview: true,
            fallback: MemoryImage(Uint8List(0)),
          ),
        );
        final rgba = (await info.image.toByteData())!.buffer.asUint8List();
        info.dispose();
        return [rgba[0], rgba[1], rgba[2]];
      } finally {
        await bridge.stop();
      }
    }

    // On the computers, whose engine decodes the preview
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      final fromPreview = await topLeft(blueDng());
      expect(fromPreview[0], greaterThan(180), reason: 'red: the preview, $fromPreview');
      PaintingBinding.instance.imageCache.clear();
      final fromReader = await topLeft(blueDng(orientation: 6));
      expect(fromReader[2], greaterThan(180), reason: 'blue: the reader, $fromReader');
      expect(fromReader[0], lessThan(100), reason: 'blue: the reader, $fromReader');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test(
    'a tile whose JPEG preview does not decode gets the picture of the reader, the preview not read again',
    () async {
      // A preview that starts as a JPEG and holds nothing the engine decodes (probe q35), over a blue image
      final garbage = Uint8List(256 * 1024)
        ..fillRange(0, 256 * 1024, 0xAB)
        ..setAll(0, const [0xFF, 0xD8]);
      final bridge = _Bridge(
        buildLinearDng(
          samples: (_, _) => const [819, 1638, 9830],
          colorMatrix: srgbColorMatrix,
          neutral: const [1, 1, 1],
          baselineExposure: 0,
          previewJpeg: garbage,
          previewWidth: 640,
          previewHeight: 320,
        ),
      );
      await bridge.start();
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        final provider = NetworkLinearDngImage(
          bridge.url('broken_preview.dng'),
          maxSide: 64,
          preferPreview: true,
          fallback: MemoryImage(_png),
        );
        for (final time in ['first', 'second']) {
          bridge.sent = 0;
          final info = await _resolve(provider).timeout(const Duration(seconds: 10));
          final rgba = (await info.image.toByteData())!.buffer.asUint8List();
          info.dispose();
          expect(rgba[2], greaterThan(180), reason: 'blue, the reader, the $time time: ${rgba.take(3).toList()}');
          if (time == 'second') {
            expect(bridge.sent, lessThan(garbage.length), reason: 'the preview not read again');
          }
          // As when the image cache lets the tile go, scrolled far
          PaintingBinding.instance.imageCache.clear();
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
        await bridge.stop();
      }
    },
  );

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

  group('an error status of the share says its status, as for any photo of a share, never the address', () {
    final dng = buildLinearDng(width: 256, height: 128, samples: (x, y) => [x * 50, y * 100, 3000]);

    Future<Object> errorOf(_FlakyBridge bridge) async {
      final url = bridge.url('IMG_PureShot.dng');
      try {
        final info = await _resolve(
          NetworkLinearDngImage(url, maxSide: 64, fallback: MemoryImage(_png)),
        ).timeout(const Duration(seconds: 10));
        info.dispose();
      } catch (error) {
        return error;
      }
      fail('a picture');
    }

    void expectStatus(Object error, int status) {
      expect(networkErrorMessage(error), 'HTTP $status', reason: 'what build 38 showed: $error');
      // The address of the bridge holds its session token: never on the screen, never in the logs
      for (final part in ['127.0.0.1', '/share/', 'IMG_PureShot']) {
        expect('$error', isNot(contains(part)));
      }
    }

    for (final (failure, status) in [(_Failure.unavailable, 503), (_Failure.notFound, 404)]) {
      test('$status to the head', () async {
        final bridge = _FlakyBridge(dng)..failure = failure;
        await bridge.start();
        try {
          expectStatus(await errorOf(bridge), status);
        } finally {
          await bridge.stop();
        }
      });
    }

    test('503 during the decode', () async {
      final bridge = _FlakyBridge(dng)..failImageRangeOnce = true;
      await bridge.start();
      try {
        expectStatus(await errorOf(bridge), 503);
        expect(bridge.failedOnce, isTrue);
      } finally {
        await bridge.stop();
      }
    });
  });

  group('reads by ranges, or gives up at once', () {
    // A server answering every request as [answer] says, which counts the bytes it was asked to send
    Future<(HttpServer, List<int>)> serve(Future<void> Function(HttpRequest request, List<int> pulled) answer) async {
      final pulled = [0];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) => answer(request, pulled));
      return (server, pulled);
    }

    test('a share that ignores the range is left at once, never downloaded to the end', () async {
      const total = 64 * 1024 * 1024;
      final (server, pulled) = await serve((request, pulled) async {
        final response = request.response..contentLength = total;
        Stream<List<int>> body() async* {
          final chunk = Uint8List(64 * 1024);
          for (var sent = 0; sent < total; sent += chunk.length) {
            pulled[0] += chunk.length;
            yield chunk;
          }
        }

        try {
          await response.addStream(body());
          await response.close();
        } catch (_) {
          // The client went away
        }
      });
      final client = HttpClient();
      try {
        final url = Uri.parse('http://127.0.0.1:${server.port}/share/big.dng');
        await expectLater(httpByteRanges(client, url), throwsA(isA<LinearDngException>()));
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(pulled[0], lessThan(16 * 1024 * 1024), reason: 'not drained');
      } finally {
        client.close(force: true);
        await server.close(force: true);
      }
    });

    for (final (name, contentRange) in [
      ('another start than the one asked for', 'bytes 100-65635/1000000'),
      ('no Content-Range', null),
      ('no length', 'bytes 0-65535/*'),
    ]) {
      test('a partial answer with $name is refused', () async {
        final (server, _) = await serve((request, _) async {
          final response = request.response..statusCode = HttpStatus.partialContent;
          if (contentRange != null) {
            response.headers.set(HttpHeaders.contentRangeHeader, contentRange);
          }
          response.add(Uint8List(65536));
          await response.close();
        });
        final client = HttpClient();
        try {
          final url = Uri.parse('http://127.0.0.1:${server.port}/share/odd.dng');
          await expectLater(httpByteRanges(client, url), throwsA(isA<LinearDngException>()));
        } finally {
          client.close(force: true);
          await server.close(force: true);
        }
      });
    }
  });

  group('a share that fails, then comes back: the DNG is read again, as any other photo of a share', () {
    // A LinearRaw DNG larger than the first range: its decode asks for more
    final linear = buildLinearDng(width: 256, height: 128, samples: (x, y) => [x * 50, y * 100, 3000]);
    final mosaic = buildLinearDng(width: 64, height: 32, samples: (_, _) => const [1, 2, 3], photometric: 32803);

    for (final (kind, dng) in [('a LinearRaw DNG', linear), ('a DNG of sensor data', mosaic)]) {
      for (final failure in [_Failure.drop, _Failure.unavailable]) {
        for (final tile in [false, true]) {
          test('$kind, ${tile ? 'a tile' : 'the viewer'}, ${failure.name}', () async {
            final bridge = _FlakyBridge(dng, whole: _png)..failure = failure;
            await bridge.start();
            debugDefaultTargetPlatformOverride = TargetPlatform.linux;
            try {
              final url = bridge.url('IMG_PureShot.dng');
              ImageProvider provider() => tile
                  ? NetworkThumbnailImage(url, width: 16)
                  : NetworkLinearDngImage(url, maxSide: 32, fallback: NetworkImage(url.toString()));
              await expectLater(_resolve(provider()).timeout(const Duration(seconds: 10)), throwsA(anything));
              expect(
                UndecodablePhotos.instance.failureOf(undecodableShareKey(url)),
                isNull,
                reason: 'not a damaged file',
              );

              bridge
                ..failure = null
                ..requests = 0;
              Object? again;
              try {
                final info = await _resolve(provider()).timeout(const Duration(seconds: 10));
                expect(info.image.width, greaterThan(0));
                info.dispose();
              } catch (error) {
                again = error;
              }
              expect(again, isNull, reason: 'the share asked again ${bridge.requests} times');
              expect(bridge.requests, greaterThan(0), reason: 'asked the share again');
            } finally {
              debugDefaultTargetPlatformOverride = null;
              await bridge.stop();
            }
          });
        }
      }
    }

    test('a share that cannot read the file for a moment during the decode: not marked undecodable', () async {
      // The head read, then a 503 to the first range of the image
      final bridge = _FlakyBridge(linear)..failImageRangeOnce = true;
      await bridge.start();
      try {
        final url = bridge.url('IMG_PureShot.dng');
        NetworkLinearDngImage provider() => NetworkLinearDngImage(url, maxSide: 64, fallback: MemoryImage(_png));
        await expectLater(_resolve(provider()).timeout(const Duration(seconds: 10)), throwsA(anything));
        expect(bridge.failedOnce, isTrue);
        expect(UndecodablePhotos.instance.failureOf(undecodableShareKey(url)), isNull, reason: 'not a damaged file');

        final info = await _resolve(provider()).timeout(const Duration(seconds: 10));
        expect((info.image.width, info.image.height), (64, 32));
        info.dispose();
      } finally {
        await bridge.stop();
      }
    });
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
