// What the app itself builds for a reception on iPhone and iPad (lot VQ5-IOS-RX; plan of 17 December 2026, D10): the
// landing's folders as its provider chooses them, kept files under Application Support/light-received and never under
// Documents (the app's database is there on phones and is never shared), the copy for Photos under the temporary folder,
// Photos through LightReceiveIosApi and the album Immuch360; and the session of iPhone and iPad, which deletes the kept
// files older than a week before it starts and reads the free space through Swift (splatFreeBytesProvider has no iOS
// answer). The folders come from path_provider's own channel, as on a device.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_ios_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_session.dart' show lightReceiveStoreFolder;
import 'package:immich_mobile/infrastructure/light_receive/ios_light_receive.dart';
import 'package:immich_mobile/platform/light_receive_ios_api.g.dart';
import 'package:immich_mobile/providers/light_receive/light_receive.provider.dart';
import 'package:path/path.dart' as p;

const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');
const _freeBytes = 'dev.flutter.pigeon.immich_mobile.LightReceiveIosApi.freeBytes';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory temp;
  late String support;
  late String documents;
  late String temporary;
  late List<String> freeAsked;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('light-receive-ios-provider');
    // The folders of an iPhone app's container
    support = p.join(temp.path, 'Library', 'Application Support');
    documents = p.join(temp.path, 'Documents');
    temporary = p.join(temp.path, 'tmp');
    messenger.setMockMethodCallHandler(_pathProvider, (call) async {
      return switch (call.method) {
        'getApplicationSupportDirectory' => support,
        'getApplicationDocumentsDirectory' => documents,
        'getTemporaryDirectory' => temporary,
        _ => p.join(temp.path, 'other', call.method),
      };
    });
    freeAsked = [];
    messenger.setMockMessageHandler(_freeBytes, (message) async {
      final arguments = LightReceiveIosApi.pigeonChannelCodec.decodeMessage(message)! as List<Object?>;
      freeAsked.add(arguments.single! as String);
      return LightReceiveIosApi.pigeonChannelCodec.encodeMessage(<Object?>[123456789]);
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(_pathProvider, null);
    messenger.setMockMessageHandler(_freeBytes, null);
    temp.deleteSync(recursive: true);
  });

  ProviderContainer container({required bool ios}) {
    final container = ProviderContainer(overrides: [lightReceiveIosProvider.overrideWithValue(ios)]);
    addTearDown(container.dispose);
    return container;
  }

  test(
    'the landing of iPhone and iPad: kept files under Application Support, never Documents; Photos, the album',
    () async {
      final landing = await container(ios: true).read(lightReceiveIosLandingProvider)();
      expect(landing.keptFolder.path, p.join(support, lightReceiveKeptFolder));
      expect(p.isWithin(documents, landing.keptFolder.path), isFalse);
      expect(landing.stageFolder.path, p.join(temporary, 'light-receive-photos'));
      expect(landing.photos, isA<PigeonLightPhotos>());
      expect(landing.album, 'Immuch360');
    },
  );

  test(
    'the session of iPhone and iPad: kept files older than a week deleted first, the free space read by Swift',
    () async {
      final kept = Directory(p.join(support, lightReceiveKeptFolder))..createSync(recursive: true);
      final now = DateTime.now();
      final old = File(p.join(kept.path, 'old.txt'))
        ..writeAsStringSync('old')
        ..setLastModifiedSync(now.subtract(const Duration(days: 8)));
      final recent = File(p.join(kept.path, 'recent.txt'))
        ..writeAsStringSync('recent')
        ..setLastModifiedSync(now.subtract(const Duration(days: 6)));

      final session = await container(ios: true).read(lightReceiveSessionProvider)();
      expect(old.existsSync(), isFalse, reason: 'a kept file nobody saved goes after a week');
      expect(recent.existsSync(), isTrue);
      expect(session.storeRoot, p.join(support, lightReceiveStoreFolder));
      final landing = session.landing;
      expect(landing, isA<IosLightLanding>());
      expect((landing as IosLightLanding).keptFolder.path, kept.path);

      expect(await session.freeBytes(session.storeRoot), 123456789);
      expect(freeAsked, [session.storeRoot], reason: 'the free space of the store, asked to Swift');
    },
  );
}
