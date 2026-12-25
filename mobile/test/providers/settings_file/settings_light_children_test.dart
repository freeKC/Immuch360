// The children of Settings by light as the sender keeps them (lot VQ6-SETTINGS-LIGHT; plan of 17 December 2026, D20):
// SettingsLightChildrenNotifier over the real Store, its clean up against a fake server: a child the server no longer
// lists forgotten, a used one kept and marked, an unused one over a day old deleted, and one whose deletion failed kept
// for the next clean up; a server that does not answer changes nothing; and a device that never sent its settings by
// light asks the server nothing (every install that never used it starts and comes back as before). Every sign out
// forgets the list with the session, not only the app bar's (the start screen's for a refused token, the change of
// password, the sync settings' reset): the next account never counts the children of the one before.

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/pairing/phone_pairing.service.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/network/network_upload.provider.dart';
import 'package:immich_mobile/providers/pairing/phone_pairing.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_light.provider.dart';
import 'package:immich_mobile/services/background_upload.service.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:mocktail/mocktail.dart';

import '../../service.mocks.dart';

class _Server implements PairingSessions {
  final listed = <({String id, DateTime? createdAt, DateTime? updatedAt})>[];
  var lists = 0;
  final deleted = <String>[];
  final refuse = <String>{};
  bool offline = false;

  @override
  Future<({String id, String token})> create({required String deviceType, required String deviceOS}) =>
      throw UnimplementedError();

  @override
  Future<void> delete(String id) async {
    if (refuse.contains(id)) {
      throw const PairingSessionsException(PairingSessionsFailure.refused);
    }
    deleted.add(id);
  }

  @override
  Future<List<({String id, DateTime? createdAt, DateTime? updatedAt})>> list() async {
    lists++;
    if (offline) {
      throw const PairingSessionsException(PairingSessionsFailure.phoneOffline);
    }
    return listed;
  }
}

/// No upload under way: the sign out stops nothing
class _NoUpload extends NetworkUploadNotifier {
  @override
  NetworkUploadState build() => const NetworkUploadState();

  @override
  void stop() {}
}

void main() {
  late Drift db;
  late _Server server;
  late ProviderContainer container;
  final now = DateTime.utc(2026, 12, 24, 12);
  final dayAgo = now.subtract(const Duration(hours: 25));

  setUpAll(() async {
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    await StoreService.init(storeRepository: StoreRepository(db));
  });

  tearDownAll(() async {
    await db.close();
  });

  setUp(() async {
    await Store.delete(StoreKey.settingsLightChildren);
    server = _Server();
    container = ProviderContainer(overrides: [pairingSessionsProvider.overrideWithValue(server)]);
  });

  tearDown(() => container.dispose());

  ({String id, DateTime? createdAt, DateTime? updatedAt}) unused(String id) =>
      (id: id, createdAt: dayAgo, updatedAt: dayAgo);
  ({String id, DateTime? createdAt, DateTime? updatedAt}) used(String id) =>
      (id: id, createdAt: dayAgo, updatedAt: dayAgo.add(const Duration(minutes: 1)));

  Future<SettingsLightChildrenNotifier> withChildren(List<String> ids) async {
    final notifier = container.read(settingsLightChildrenProvider.notifier);
    for (final id in ids.reversed) {
      await notifier.add(SettingsLightChild(id: id, at: dayAgo, firstUseKnown: true));
    }
    return notifier;
  }

  test('gone forgotten, used kept and marked, unused deleted, a failed deletion kept for the next time', () async {
    final notifier = await withChildren(['gone', 'used', 'unused', 'stuck']);
    server.listed.addAll([used('used'), unused('unused'), unused('stuck')]);
    server.refuse.add('stuck');

    await notifier.cleanUp(now: now);

    expect(server.deleted, ['unused']);
    final state = container.read(settingsLightChildrenProvider);
    expect([for (final child in state) child.id], ['used', 'stuck']);
    expect(state.first.used, isTrue);
    expect(state.last.used, isFalse);
    // Kept in the Store, which a new start of the app reads
    final stored = SettingsLightChild.listOf(Store.tryGet(StoreKey.settingsLightChildren));
    expect([for (final child in stored) child.id], ['used', 'stuck']);

    // The next clean up tries the stuck one again
    server.refuse.clear();
    await notifier.cleanUp(now: now);
    expect(server.deleted, ['unused', 'stuck']);
    expect([for (final child in container.read(settingsLightChildrenProvider)) child.id], ['used']);
  });

  test('a server that does not answer changes nothing', () async {
    final notifier = await withChildren(['a', 'b']);
    server.offline = true;
    await notifier.cleanUp(now: now);
    expect(server.deleted, isEmpty);
    expect([for (final child in container.read(settingsLightChildrenProvider)) child.id], ['a', 'b']);
  });

  test('no child: the clean up asks the server nothing', () async {
    final notifier = container.read(settingsLightChildrenProvider.notifier);
    await notifier.cleanUp(now: now);
    expect(server.lists, 0, reason: 'no GET /sessions at each start or return of an install that never sent by light');
    expect(server.deleted, isEmpty);
    expect(Store.tryGet(StoreKey.settingsLightChildren), isNull, reason: 'nothing written either');
  });

  test('a sign out other than the app bar\'s forgets the children with the session', () async {
    await withChildren(['a', 'b']);
    expect(container.read(settingsLightChildrenProvider), hasLength(2));
    // The Store's cache follows the database through a stream too: its pending events first
    await pumpEventQueue();
    final authService = MockAuthService();
    final secureStorage = MockSecureStorageService();
    final widgets = MockWidgetService();
    final background = MockBackgroundUploadService();
    // The service's sign out clears the local session, the Store key of the children with it (clearLocalData)
    when(authService.logout).thenAnswer((_) => Store.delete(StoreKey.settingsLightChildren));
    when(() => secureStorage.delete(any())).thenAnswer((_) async {});
    when(widgets.clearCredentials).thenAnswer((_) async {});
    when(background.cancel).thenAnswer((_) async => 0);
    final signOut = ProviderContainer(
      overrides: [
        pairingSessionsProvider.overrideWithValue(server),
        authProvider.overrideWith(
          (ref) => AuthNotifier(authService, MockApiService(), MockUserService(), secureStorage, widgets, ref),
        ),
        backgroundUploadServiceProvider.overrideWithValue(background),
        foregroundUploadServiceProvider.overrideWithValue(MockForegroundUploadService()),
        networkUploadProvider.overrideWith(_NoUpload.new),
      ],
    );
    addTearDown(signOut.dispose);
    expect(signOut.read(settingsLightChildrenProvider), hasLength(2), reason: 'read from the Store');

    // As the start screen, the change of password and the sync settings sign out: AuthNotifier.logout alone
    await signOut.read(authProvider.notifier).logout();
    await pumpEventQueue();

    expect(Store.tryGet(StoreKey.settingsLightChildren), isNull);
    expect(signOut.read(settingsLightChildrenProvider), isEmpty, reason: 'the next account counts none of them');
  });
}
