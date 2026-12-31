import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';

/// Turns the background work of the system on (the periodic worker, the observer of new photos), to listen to for the
/// life of the app. Always on, as upstream, but on a television: there only while backup is on, turned on and off with
/// it. A television has no camera roll, and an engine started every hour for the index of the device alone held its
/// main thread until the system called the app "not responding". See mayWorkInBackground (BackgroundWorkRule.kt).
final backgroundWorkSwitchProvider = Provider<void>((ref) {
  final service = ref.watch(backgroundWorkerFgServiceProvider);
  final wanted =
      !ref.watch(tvDeviceProvider).isTelevision ||
      ref.watch(appConfigProvider.select((config) => config.backup.enabled));
  unawaited(wanted ? service.enable() : service.disable());
});
