// The light transfer's receiving core without its library: the build switch off by default, the status a missing or
// foreign library gives (never a crash), the configuration every receiver is opened with (the maximum file size always
// passed, 100 MiB at most; the disk budget of what VORQALUX's receiver checks), the bindings against the header of the
// pin, and the licence page entry against the pin and the app's start.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';
import 'package:immuch_vorqalux/src/light_link.dart' show lightLinkStatusOf, lightReceiverConfig;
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
