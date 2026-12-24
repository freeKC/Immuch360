// The children of Settings by light as the sender keeps them (lot VQ6-SETTINGS-LIGHT; plan of 17 December 2026, D20):
// SettingsLightChildrenNotifier over the real Store, its clean up against a fake server: a child the server no longer
// lists forgotten, a used one kept and marked, an unused one over a day old deleted, and one whose deletion failed kept
// for the next clean up; a server that does not answer changes nothing.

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
import 'package:immich_mobile/providers/pairing/phone_pairing.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_light.provider.dart';

class _Server implements PairingSessions {
  final listed = <({String id, DateTime? createdAt, DateTime? updatedAt})>[];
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
    if (offline) {
      throw const PairingSessionsException(PairingSessionsFailure.phoneOffline);
    }
    return listed;
  }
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
}
