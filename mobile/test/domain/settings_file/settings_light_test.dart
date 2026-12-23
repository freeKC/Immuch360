// Settings by light (lot VQ6-SETTINGS-LIGHT; plan of 17 December 2026, D8, D20, D21): the code the receiving device
// makes and how a typed code is read; both levels sealed with it in the existing format (no new field); the level read
// from the content; a wrong code, a clear file, a file changed on the way and a recording replayed to another device
// refused; the life of the child session (first use, an older server, the clean up after 24 h).

import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/domain/services/pairing/pairing_protocol.dart';
import 'package:immich_mobile/domain/services/pairing/phone_pairing.service.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';

const _origin = SettingsFileOrigin(appVersion: '3.4.11', build: '62', platform: 'windows');

final _created = DateTime.utc(2026, 12, 24, 9);

const _content = SettingsFileContent(
  server: SettingsFileServer(url: 'https://photos.example.org', accessToken: 'child-token'),
  settings: {'themeMode': 'dark', 'networkCustomHeaders': '{"X-Proxy":"secret"}'},
  sources: [
    {'id': 'a1', 'type': 'smb', 'name': 'NAS photos', 'host': '192.168.1.10'},
  ],
  sourceSecrets: {'a1': SettingsFileSourceSecrets(password: 'smb-pass')},
  pairing: {'pairingSignedInBy': 'Office PC'},
);

/// A small derivation, so that the tests run fast; the app's files use the default one
final _kdf = SettingsFileKdf(salt: List.filled(16, 3), memoryKiB: 64, iterations: 1);

Future<String> _seal(SettingsFileLevel level, String code) =>
    sealSettingsForLight(content: _content, level: level, code: code, origin: _origin, createdAt: _created, kdf: _kdf);

class _Sessions implements PairingSessions {
  final listed = <({String id, DateTime? createdAt, DateTime? updatedAt})>[];
  var asked = 0;
  bool offline = false;

  @override
  Future<({String id, String token})> create({required String deviceType, required String deviceOS}) =>
      throw UnimplementedError();

  @override
  Future<void> delete(String id) async {}

  @override
  Future<List<({String id, DateTime? createdAt, DateTime? updatedAt})>> list() async {
    asked++;
    if (offline) {
      throw const PairingSessionsException(PairingSessionsFailure.phoneOffline);
    }
    return listed;
  }
}

void main() {
  group('the code of the receiving device', () {
    test('ten symbols of the pairing alphabet, a new one each time', () {
      final random = Random(7);
      final codes = {for (var i = 0; i < 200; i++) newSettingsLightCode(random)};
      expect(codes, hasLength(200));
      for (final code in codes) {
        expect(code, hasLength(10));
        expect(code.split('').every(pairingCodeAlphabet.contains), isTrue, reason: code);
      }
    });

    test('typed in small letters, with spaces or a dash, it reads as shown; a 0, an O, a 1 or an I is refused', () {
      expect(formatSettingsLightCode('K7M2Q9XRTH'), 'K7M2Q 9XRTH');
      expect(normalizeSettingsLightCode('k7m2q 9xrth'), 'K7M2Q9XRTH');
      expect(normalizeSettingsLightCode(' K7M2Q-9XRTH '), 'K7M2Q9XRTH');
      expect(normalizeSettingsLightCode('K7M2Q9XRT'), isNull, reason: 'nine symbols');
      expect(normalizeSettingsLightCode('K7M2Q9XRT0'), isNull);
      expect(normalizeSettingsLightCode('K7M2Q9XRTO'), isNull);
      expect(normalizeSettingsLightCode('K7M2Q9XRT1'), isNull);
      expect(normalizeSettingsLightCode('K7M2Q9XRTI'), isNull);
    });
  });

  group('sealed with the code', () {
    test('the accounts level opens with the code, typed in any way, and keeps every secret', () async {
      final text = await _seal(SettingsFileLevel.accounts, 'K7M2Q9XRTH');
      final opened = await openSettingsFromLight(text, 'k7m2q 9xrth');
      expect(opened.level, SettingsFileLevel.accounts);
      expect(opened.content.server?.accessToken, 'child-token');
      expect(opened.content.sourceSecrets['a1']?.password, 'smb-pass');
      expect(opened.content.settings['networkCustomHeaders'], isNotNull);
      expect(opened.content.pairing['pairingSignedInBy'], 'Office PC');
    });

    test('the settings level is sealed too, without any secret, and its level is read from the content', () async {
      final text = await _seal(SettingsFileLevel.settings, 'K7M2Q9XRTH');
      final file = SettingsFile.parse(text);
      expect(file.isEncrypted, isTrue);
      expect(file.level, SettingsFileLevel.accounts, reason: 'the sealed header always says accounts');
      expect(text, isNot(contains('child-token')));
      expect(text, isNot(contains('NAS photos')), reason: 'nothing of the content in clear');
      final opened = await openSettingsFromLight(text, 'K7M2Q9XRTH');
      expect(opened.level, SettingsFileLevel.settings);
      expect(opened.content.server?.url, 'https://photos.example.org');
      expect(opened.content.server?.accessToken, isNull);
      expect(opened.content.sourceSecrets, isEmpty);
      expect(opened.content.settings.containsKey('networkCustomHeaders'), isFalse);
      expect(opened.content.pairing, isEmpty);
      expect(opened.content.settings['themeMode'], 'dark');
    });

    test('the existing format, with no new field: the header and encryption of any sealed file', () async {
      final json = jsonDecode(await _seal(SettingsFileLevel.accounts, 'K7M2Q9XRTH')) as Map<String, Object?>;
      expect(json.keys.toSet(), {'format', 'version', 'app', 'createdAt', 'level', 'encryption', 'payload'});
      expect(json['version'], SettingsFile.currentVersion);
      final encryption = json['encryption']! as Map;
      expect(encryption.keys.toSet(), {'kdf', 'cipher', 'nonce'});
      expect(encryption['cipher'], 'aes-256-gcm');
    });

    test('the app seals with the default derivation of the format (Argon2id, 19 MiB, two passes)', () async {
      final text = await sealSettingsForLight(
        content: _content,
        level: SettingsFileLevel.settings,
        code: 'K7M2Q9XRTH',
        origin: _origin,
        createdAt: _created,
      );
      final kdf = SettingsFile.parse(text).sealed!.kdf;
      expect(kdf.memoryKiB, SettingsFileKdf.defaultMemoryKiB);
      expect(kdf.iterations, SettingsFileKdf.defaultIterations);
      expect(kdf.salt, hasLength(16));
    });

    test('a code that is not one is refused before anything is sealed', () async {
      await expectLater(_seal(SettingsFileLevel.accounts, 'correct horse'), throwsArgumentError);
    });
  });

  group('refused in settings mode', () {
    Future<SettingsLightError?> errorOf(String text, String code) async {
      try {
        await openSettingsFromLight(text, code);
        return null;
      } on SettingsLightException catch (error) {
        return error.error;
      }
    }

    test('another code: refused as such, and the same text opens with the right code', () async {
      final text = await _seal(SettingsFileLevel.accounts, 'K7M2Q9XRTH');
      expect(await errorOf(text, 'K7M2Q9XRTJ'), SettingsLightError.wrongCode);
      expect(await errorOf(text, 'not a code'), SettingsLightError.wrongCode);
      expect(await errorOf(text, 'K7M2Q9XRTH'), isNull);
    });

    test('a recording replayed to another device, which shows its own code: nothing opens', () async {
      final text = await _seal(SettingsFileLevel.accounts, 'K7M2Q9XRTH');
      final otherDevice = newSettingsLightCode(Random(1));
      expect(otherDevice, isNot('K7M2Q9XRTH'));
      expect(await errorOf(text, otherDevice), SettingsLightError.wrongCode);
    });

    test('a clear settings file, even a real one, is refused', () async {
      final clear = SettingsFile(
        origin: _origin,
        createdAt: _created,
        level: SettingsFileLevel.settings,
        content: _content.withoutSecrets(),
      ).encode();
      expect(await errorOf(clear, 'K7M2Q9XRTH'), SettingsLightError.clearFile);
    });

    test('a file changed on the way: one byte of the payload, or its header', () async {
      final text = await _seal(SettingsFileLevel.accounts, 'K7M2Q9XRTH');
      final json = jsonDecode(text) as Map<String, Object?>;
      final payload = base64.decode(json['payload']! as String);
      payload[payload.length ~/ 2] ^= 0x01;
      final flipped = jsonEncode({...json, 'payload': base64.encode(payload)});
      expect(await errorOf(flipped, 'K7M2Q9XRTH'), SettingsLightError.wrongCode);
      final redated = jsonEncode({...json, 'createdAt': DateTime.utc(2026, 12, 25).toIso8601String()});
      expect(await errorOf(redated, 'K7M2Q9XRTH'), SettingsLightError.wrongCode);
      final cut = text.substring(0, text.length ~/ 2);
      expect(await errorOf(cut, 'K7M2Q9XRTH'), SettingsLightError.notASettingsFile);
    });

    test('something else than a settings file', () async {
      expect(await errorOf('{"hello": 1}', 'K7M2Q9XRTH'), SettingsLightError.notASettingsFile);
      expect(await errorOf('not json', 'K7M2Q9XRTH'), SettingsLightError.notASettingsFile);
    });
  });

  test('the level of a content: accounts when it holds a secret', () {
    expect(settingsLevelOfContent(_content), SettingsFileLevel.accounts);
    expect(settingsLevelOfContent(_content.withoutSecrets()), SettingsFileLevel.settings);
  });

  group('the life of the child session', () {
    final made = DateTime.utc(2026, 12, 24, 9);

    test('Immich v2.2.0 and later tell first use; older ones do not', () {
      expect(settingsLightServerTellsFirstUse(2, 2), isTrue);
      expect(settingsLightServerTellsFirstUse(2, 7), isTrue);
      expect(settingsLightServerTellsFirstUse(3, 0), isTrue);
      expect(settingsLightServerTellsFirstUse(2, 1), isFalse);
      expect(settingsLightServerTellsFirstUse(1, 140), isFalse);
    });

    test('used once updatedAt is later than createdAt by more than a few seconds', () {
      expect(settingsLightUsed(made, made), isFalse);
      expect(settingsLightUsed(made, made.add(const Duration(seconds: 2))), isFalse);
      expect(settingsLightUsed(made, made.add(const Duration(seconds: 30))), isTrue);
      expect(settingsLightUsed(null, made), isFalse);
      expect(settingsLightUsed(made, null), isFalse);
    });

    test('the watch completes at the first look that finds the child used, and goes on while offline', () async {
      final sessions = _Sessions();
      final watch = SettingsLightWatch(sessions, 'child-1');
      sessions.listed.add((id: 'child-1', createdAt: made, updatedAt: made));
      expect(await watch.look(), isFalse);
      sessions.offline = true;
      expect(await watch.look(), isFalse);
      sessions.offline = false;
      sessions.listed
        ..clear()
        ..add((id: 'other', createdAt: made, updatedAt: made.add(const Duration(minutes: 1))))
        ..add((id: 'child-1', createdAt: made, updatedAt: made.add(const Duration(seconds: 40))));
      expect(await watch.look(), isTrue);
      expect(watch.isUsed, isTrue);
      await expectLater(watch.used, completes);
      expect(sessions.asked, 3);
      expect(await watch.look(), isTrue);
      expect(sessions.asked, 3, reason: 'not asked again once used');
    });

    test('the clean up: gone forgotten, used marked, unused deleted after 24 h on a recent server only', () {
      final now = made.add(const Duration(hours: 25));
      final children = [
        SettingsLightChild(id: 'gone', at: made, firstUseKnown: true),
        SettingsLightChild(id: 'used', at: made, firstUseKnown: true),
        SettingsLightChild(id: 'unused-recent', at: made, firstUseKnown: true),
        SettingsLightChild(id: 'unused-old-server', at: made, firstUseKnown: false),
        SettingsLightChild(id: 'young', at: now.subtract(const Duration(hours: 2)), firstUseKnown: true),
      ];
      final listed = [
        (id: 'used', createdAt: made, updatedAt: made.add(const Duration(minutes: 1))),
        (id: 'unused-recent', createdAt: made, updatedAt: made),
        // An older server writes updatedAt for another reason (an hour later): never taken as first use
        (id: 'unused-old-server', createdAt: made, updatedAt: made.add(const Duration(hours: 2))),
        (id: 'young', createdAt: made, updatedAt: made),
      ];
      final plan = settingsLightCleanUp(children, listed, now);
      expect(plan.delete, ['unused-recent']);
      expect([for (final child in plan.keep) child.id], ['used', 'unused-old-server', 'young']);
      expect(plan.keep.first.used, isTrue);
      expect(plan.keep[1].used, isFalse);
      expect(plan.keep[2].used, isFalse);
    });

    test('a used child is never deleted, even after a day', () {
      final now = made.add(const Duration(days: 3));
      final plan = settingsLightCleanUp(
        [SettingsLightChild(id: 'c', at: made, firstUseKnown: true, used: true)],
        [(id: 'c', createdAt: made, updatedAt: made)],
        now,
      );
      expect(plan.delete, isEmpty);
      expect(plan.keep.single.used, isTrue);
    });

    test('kept as JSON without any token', () {
      final children = [SettingsLightChild(id: 'c', at: made, firstUseKnown: true)];
      final stored = SettingsLightChild.encodeList(children);
      expect(stored, isNot(contains('token')));
      final back = SettingsLightChild.listOf(stored);
      expect(back.single.id, 'c');
      expect(back.single.at, made);
      expect(back.single.firstUseKnown, isTrue);
      expect(SettingsLightChild.listOf('not json'), isEmpty);
      expect(SettingsLightChild.listOf(null), isEmpty);
    });
  });
}
