// The light transfer's receiving core without its library: the build switch off by default, the status a missing or
// foreign library gives (never a crash), the configuration every receiver is opened with (the maximum file size always
// passed, 100 MiB at most; the disk budget of what VORQALUX's receiver checks), the bindings against the header of the
// pin, the output strings read in two calls as the header says, the errors of the worker isolate by their type, and the
// licence page entry against the pin and the app's start.

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';
import 'package:immuch_vorqalux/src/light_link.dart'
    show lightLinkOnWorker, lightLinkReadString, lightLinkStatusOf, lightReceiverConfig;
import 'package:immuch_vorqalux/src/vorqalux_licenses.dart' show vorqaluxLicensesPin;

const _package = 'packages/immuch_vorqalux';
const _header = '$_package/third_party/vorqalux/crates/capi/include/vorqalux.h';

void main() {
  group('a build without the switch', () {
    const switchedOn = lightLinkBuilt ? 'this run has --dart-define=IMMUCH360_LIGHT_LINK=true' : null;

    test('is off by default: the status says not built', () {
      expect(lightLinkBuilt, isFalse);
      expect(lightLinkStatus(), LightLinkStatus.notBuilt);
      // The library is never asked: the check of a build without it is never called
      expect(lightLinkStatus(checkAbi: (_, _) => throw StateError('called')), LightLinkStatus.notBuilt);
    }, skip: switchedOn);

    test('opens no receiver and reads no store', () async {
      await expectLater(LightReceiver.open(storeRoot: Directory.systemTemp.path), throwsUnsupportedError);
      await expectLater(LightReceiver.sessions(Directory.systemTemp.path), throwsUnsupportedError);
      expect(await LightLinkAndroid.kotlinAbiVersion(), isNull);
    }, skip: switchedOn);

    // The iPhone's camera calls vqrx_submit_frame through the address Dart gives (lot VQ5-IOS-RX): none without it
    test('gives no address of vqrx_submit_frame', () {
      expect(lightSubmitFrameAddress, throwsUnsupportedError);
      expect(() => lightSubmitFrameAddress(status: () => LightLinkStatus.available), throwsUnsupportedError);
    }, skip: switchedOn);
  });

  test('with the switch, a library that is not there gives no address either, never a crash', () {
    if (!lightLinkBuilt) {
      return;
    }
    for (final status in [LightLinkStatus.notLoaded, LightLinkStatus.abiMismatch]) {
      expect(() => lightSubmitFrameAddress(status: () => status), throwsUnsupportedError, reason: '$status');
    }
  });

  group('the status of a build with the switch', () {
    test('the ABI of this file is asked: 3.0', () {
      final asked = <(int, int)>[];
      expect(
        lightLinkStatusOf((major, minor) {
          asked.add((major, minor));
          return 0;
        }),
        LightLinkStatus.available,
      );
      expect(asked, [(3, 0)]);
    });

    test('another ABI: abiMismatch, hidden later, never a crash', () {
      expect(lightLinkStatusOf((_, _) => -21), LightLinkStatus.abiMismatch);
    });

    test('a library that is missing or cannot load: notLoaded', () {
      expect(
        lightLinkStatusOf((_, _) => throw ArgumentError("Couldn't resolve native function")),
        LightLinkStatus.notLoaded,
      );
      expect(lightLinkStatusOf((_, _) => throw StateError('dlopen failed')), LightLinkStatus.notLoaded);
    });
  });

  group('the configuration of a receiver', () {
    test('manual consent, 100 MiB at most, always passed', () {
      final config = lightReceiverConfig();
      expect(config.consent, 0);
      expect(config.maxFileSize, 100 * 1024 * 1024);
      expect(lightReceiveMaxFileSize, 100 * 1024 * 1024);
    });

    test("0 (the engine's own 100 GiB) and anything above 100 MiB are refused", () {
      expect(() => lightReceiverConfig(maxFileSize: 0), throwsArgumentError);
      expect(() => lightReceiverConfig(maxFileSize: lightReceiveMaxFileSize + 1), throwsArgumentError);
      expect(lightReceiverConfig(maxFileSize: 10 * 1024).maxFileSize, 10 * 1024);
    });

    test('the disk budget covers what VORQALUX checks at the consent: the file, 1.5 times it and 64 MiB', () {
      const mib = 1024 * 1024;
      expect(lightReceiveDiskNeeded(100 * mib), 314 * mib);
      expect(lightReceiverConfig().diskBudget, 314 * mib);
      expect(lightReceiverConfig(maxFileSize: 10 * mib).diskBudget, 89 * mib);
      expect(lightReceiverConfig(diskBudget: 500 * mib).diskBudget, 500 * mib);
      expect(() => lightReceiverConfig(diskBudget: 0), throwsArgumentError);
    });
  });

  group('an output string of the library, read in two calls', () {
    // VQ_OK and VQ_E_BUFFER_TOO_SMALL of vorqalux.h
    const ok = 0;
    const bufferTooSmall = -3;

    // A library whose text is [texts] in turn, one per call, as a live snapshot changes between two calls: `*needed`
    // always gets the size of the text of this call, NUL included, and the text is written when it fits
    int Function(Pointer<Char>, int, Pointer<Size>) changing(List<String> texts, {List<int>? capacities}) {
      var at = 0;
      return (buffer, capacity, needed) {
        final bytes = utf8.encode(texts[at < texts.length - 1 ? at++ : at]);
        capacities?.add(capacity);
        needed.value = bytes.length + 1;
        if (capacity < bytes.length + 1) {
          return bufferTooSmall;
        }
        final out = buffer.cast<Uint8>().asTypedList(capacity);
        out.setAll(0, bytes);
        out[bytes.length] = 0;
        return ok;
      };
    }

    test('a text that got shorter between the two calls is the shorter text, without its NUL', () {
      final first = jsonEncode({'frames': 123456, 'rate': 29.97, 'queue': 18});
      final second = jsonEncode({'frames': 7, 'rate': 30, 'queue': 0});
      final text = lightLinkReadString('vqrx_snapshot_json', changing([first, second]));
      expect(text, second);
      expect(jsonDecode(text), {'frames': 7, 'rate': 30, 'queue': 0});
    });

    test('a text that grew between the two calls is asked again with the larger size', () {
      final capacities = <int>[];
      final text = lightLinkReadString('vqrx_snapshot_json', changing(['{}', '{"queue":18}'], capacities: capacities));
      expect(text, '{"queue":18}');
      expect(capacities, [0, 3, 13]);
    });

    test('an empty text and a text in UTF-8', () {
      expect(lightLinkReadString('vqrx_final_path', changing([''])), '');
      expect(lightLinkReadString('vqrx_final_path', changing(['/réception été/ü.jpg'])), '/réception été/ü.jpg');
    });

    test('a size above the buffer on success is never read past the buffer', () {
      final text = lightLinkReadString('vqrx_final_path', (buffer, capacity, needed) {
        needed.value = capacity == 0 ? 4 : 64;
        if (capacity > 0) {
          buffer.cast<Uint8>().asTypedList(capacity).setAll(0, [0x61, 0x62, 0x63, 0]);
        }
        return capacity == 0 ? bufferTooSmall : ok;
      });
      expect(text, 'abc');
    });
  });

  group('the worker isolate of the blocking calls', () {
    test('gives the result of a job back', () async {
      expect(await lightLinkOnWorker(() => 6 * 7), 42);
    });

    test('gives an error back by its type, so that a caller catches it by its type', () async {
      await expectLater(lightLinkOnWorker<void>(() => throw ArgumentError('a bad id')), throwsArgumentError);
      await expectLater(lightLinkOnWorker<void>(() => throw RangeError.range(40, 0, 32)), throwsRangeError);
      await expectLater(
        lightLinkOnWorker<void>(() => throw const LightLinkException('vqrx_open', -11, 'store in use')),
        throwsA(isA<LightLinkException>().having((error) => error.code, 'code', -11)),
      );
    });

    test('gives an error that cannot cross isolates back as its text', () async {
      await expectLater(
        lightLinkOnWorker<void>(() {
          final port = RawReceivePort()..close();
          throw _Holding(port);
        }),
        throwsA(isA<String>().having((text) => text, 'text', contains('holding a port'))),
      );
    });
  });

  test('deleting a session refuses an id that is not 32 bytes, before anything else', () async {
    final store = Directory.systemTemp.path;
    await expectLater(LightReceiver.deleteSession(store, Uint8List(40)), throwsArgumentError);
    await expectLater(LightReceiver.deleteSession(store, Uint8List(5)), throwsArgumentError);
  });

  test('the bindings declare every vqrx_ function of the header of the pin, and nothing of the sending half', () {
    final header = File(_header);
    if (!header.existsSync()) {
      markTestSkipped('the submodule is not fetched');
      return;
    }
    final declared = RegExp(
      r'^(?:uint32_t|vq_status)\s+(vqrx_\w+)\(',
      multiLine: true,
    ).allMatches(header.readAsStringSync()).map((match) => match.group(1)!).toSet();
    final bound = RegExp(
      r'^external int (vq\w+)\(',
      multiLine: true,
    ).allMatches(File('$_package/lib/src/bindings.g.dart').readAsStringSync()).map((match) => match.group(1)!).toSet();
    expect(declared, hasLength(18));
    expect(bound, declared);
  });

  group('the licence page entry', () {
    test('is written from the pin of the submodule', () {
      final gitlink = Process.runSync('git', ['rev-parse', 'HEAD:mobile/$_package/third_party/vorqalux']);
      expect(gitlink.exitCode, 0, reason: '${gitlink.stderr}');
      expect(vorqaluxLicensesPin, '${gitlink.stdout}'.trim());
    });

    test("VORQALUX first, with its NOTICE and the Apache License, then each crate with its texts", () async {
      final entries = await vorqaluxLicenseEntries().toList();
      final first = entries.first.paragraphs.map((paragraph) => paragraph.text).join('\n');
      expect(entries.first.packages, ['VORQALUX']);
      expect(first, contains('Copyright 2026 APROGSYS'));
      expect(first, contains('Apache License'));
      final names = [for (final entry in entries.skip(1)) entry.packages.single];
      expect(names, containsAll(['raptorq', 'jni', 'serde_json', 'unicode-normalization', 'png']));
      final texts = entries.map((entry) => entry.paragraphs.map((paragraph) => paragraph.text).join('\n')).join('\n');
      expect(texts, contains('UNICODE LICENSE V3'));
    });

    test("is added at the app's start only in a build with the switch", () {
      final main = File('lib/main.dart').readAsStringSync();
      expect(main, contains('if (lightLinkBuilt) {\r\n    LicenseRegistry.addLicense(vorqaluxLicenseEntries);'));
    });
  });
}

/// An error that holds a port, which no message between isolates may carry
class _Holding implements Exception {
  const _Holding(this.port);

  final RawReceivePort port;

  @override
  String toString() => 'an error holding a port';
}
