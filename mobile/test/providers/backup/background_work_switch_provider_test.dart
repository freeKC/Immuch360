// The background work of the system: always on, but on a television only while backup is on.

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/services/background_worker.service.dart';
import 'package:immich_mobile/platform/tv_api.g.dart';
import 'package:immich_mobile/providers/backup/background_work_switch.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';

class _Service extends Fake implements BackgroundWorkerFgService {
  final calls = <String>[];

  @override
  Future<void> enable() async => calls.add('enable');

  @override
  Future<void> disable() async => calls.add('disable');
}

final _backup = StateProvider<bool>((_) => false);

void main() {
  late _Service service;

  ProviderContainer start({required bool television, required bool backup}) {
    service = _Service();
    final container = ProviderContainer(
      overrides: [
        backgroundWorkerFgServiceProvider.overrideWithValue(service),
        tvDeviceProvider.overrideWithValue(TvDeviceInfo(isTelevision: television, isLowRamDevice: false)),
        _backup.overrideWith((_) => backup),
        appConfigProvider.overrideWith((ref) {
          const config = AppConfig();
          return config.copyWith(backup: config.backup.copyWith(enabled: ref.watch(_backup)));
        }),
      ],
    );
    addTearDown(container.dispose);
    container.listen(backgroundWorkSwitchProvider, (_, _) {}, fireImmediately: true);
    return container;
  }

  Future<void> turnBackup(ProviderContainer container, bool on) async {
    container.read(_backup.notifier).state = on;
    await container.pump();
  }

  test('a television with backup off: no background work, until backup is turned on', () async {
    final container = start(television: true, backup: false);
    expect(service.calls, ['disable']);
    await turnBackup(container, true);
    expect(service.calls, ['disable', 'enable']);
    await turnBackup(container, false);
    expect(service.calls, ['disable', 'enable', 'disable']);
  });

  test('a television with backup on works as a phone', () {
    start(television: true, backup: true);
    expect(service.calls, ['enable']);
  });

  test('a phone: on once, whatever backup is', () async {
    final container = start(television: false, backup: false);
    await turnBackup(container, true);
    await turnBackup(container, false);
    expect(service.calls, ['enable']);
  });
}
