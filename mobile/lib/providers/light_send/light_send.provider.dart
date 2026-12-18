// Send by light (lot VQ1): where it is offered, the web view that shows its page, its service and what it keeps.
//
// It ships in the builds published on GitHub only, with the switch of the light transfer (IMMUCH360_LIGHT_LINK, the
// same as the receiving core of lot VQ2): the store builds (Google Play, the Meta Horizon Store, the App Store) leave
// it out until VORQALUX has answered on the RaptorQ IPR disclosures (decision of 17 December 2026). Where it is built,
// it is offered on the computers and on Android phones and tablets: never on a TV, nor on the Quest (no device can
// film inside the headset), nor on iPhone and iPad (lot VQ5).

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/splat/splat_gate.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_service.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_session.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_store.dart';
import 'package:immich_mobile/providers/infrastructure/media_bridge.provider.dart';
import 'package:immich_mobile/providers/splat/splat_viewer.provider.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart' show lightLinkBuilt;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Whether this build carries the light transfer (the GitHub builds); the tests give theirs
final lightSendBuiltProvider = Provider<bool>((ref) => lightLinkBuilt);

/// Whether "Send by light" is offered on this device: built in, on a computer or an Android phone or tablet
final lightSendOfferedProvider = Provider<bool>((ref) {
  if (!ref.watch(lightSendBuiltProvider)) {
    return false;
  }
  final device = ref.watch(splatDeviceClassProvider);
  return device == SplatDeviceClass.computer || device == SplatDeviceClass.phone;
}, dependencies: [lightSendBuiltProvider, splatDeviceClassProvider]);

/// The web view that shows the page: the window host of the computers, SplatViewerActivity on Android
final lightSendHostProvider = Provider<LightSendHost?>((ref) {
  final Object? host = ref.watch(splatViewerHostProvider);
  return host is LightSendHost ? host : null;
});

/// The sendings, null where no web view shows the page
final lightSendServiceProvider = Provider<LightSendService?>((ref) {
  final host = ref.watch(lightSendHostProvider);
  if (host == null) {
    return null;
  }
  return LightSendService(
    bridge: ref.read(mediaBridgeProvider),
    host: host,
    loadPage: () => loadLightSendPage(rootBundle),
  );
});

/// What Send by light keeps, in the support folder of the app
final lightSendStoreProvider = Provider<LightSendStore>(
  (ref) => LightSendStore(() async => File(p.join((await getApplicationSupportDirectory()).path, 'light_send.json'))),
);
