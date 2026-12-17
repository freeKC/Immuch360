import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:mocktail/mocktail.dart';

import '../infrastructure/repository.mock.dart';

// Upstream pull request 33442: Store reads the instance of StoreService on each access, so that a store made again
// after a dispose (a worker isolate used again) is the one the app reads
void main() {
  StoreRepository repository(String token) {
    final repository = MockStoreRepository();
    when(() => repository.getAll()).thenAnswer((_) async => [StoreDto(StoreKey.accessToken, token)]);
    when(() => repository.watchAll()).thenAnswer((_) => const Stream.empty());
    return repository;
  }

  test('Store is the instance of the last init, after a dispose', () async {
    final first = await StoreService.init(storeRepository: repository('first'), listenUpdates: false);
    expect(identical(Store, first), isTrue);
    expect(Store.tryGet(StoreKey.accessToken), 'first');

    await first.dispose();
    final second = await StoreService.init(storeRepository: repository('second'), listenUpdates: false);
    addTearDown(second.dispose);

    expect(identical(Store, second), isTrue);
    expect(Store.tryGet(StoreKey.accessToken), 'second');
  });
}
