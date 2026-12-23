// Send by light (lot VQ1): where it is offered, the web view that shows its page, its service and what it keeps.
//
// It ships with the switch of the light transfer (IMMUCH360_LIGHT_LINK, the same as the receiving core of lot VQ2):
// on in the builds published on GitHub; the store builds take it as their own lot turns it on (plan of 20 December
// 2026, M1). Where it is built, it is offered on the computers, on Android phones and tablets, on iPhone and iPad
// (lot VQ5-IOS-SEND: a WKWebView of its own, LightPageViewController), and on Android TV and Google TV (lot
// VQ-TV-SEND: the same SplatViewerActivity, driven by the remote; a TV sends only, it has no camera to receive); never
// on the Quest (no device can film inside the headset).

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/splat/splat_gate.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_service.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_session.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_store.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/infrastructure/light_send/pigeon_light_page_host.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/media_bridge.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/splat/splat_viewer.provider.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart' show lightLinkBuilt;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Whether this build carries the light transfer (the GitHub builds); the tests give theirs
final lightSendBuiltProvider = Provider<bool>((ref) => lightLinkBuilt);

/// Whether this is an iPhone or an iPad, whose light page is its own (the splat viewer's device class stays null there:
/// iOS has no splat viewer); the tests give theirs
final lightSendIosProvider = Provider<bool>((ref) => CurrentPlatform.isIOS);

/// Whether this is an Android TV or a Google TV, told by the platform before the first frame (TvApi), never the Quest:
/// the splat viewer gives a TV no device class, and this lot does not change that; the tests give theirs
final lightSendTvProvider = Provider<bool>((ref) {
  if (!CurrentPlatform.isAndroid || !ref.watch(tvDeviceProvider).isTelevision) {
    return false;
  }
  return ref.watch(isHorizonOsProvider).valueOrNull != true;
}, dependencies: [tvDeviceProvider, isHorizonOsProvider]);

/// Whether "Send by light" is offered on this device: built in, on a computer, an Android phone or tablet, an iPhone,
/// an iPad, an Android TV or a Google TV
final lightSendOfferedProvider = Provider<bool>((ref) {
  if (!ref.watch(lightSendBuiltProvider)) {
    return false;
  }
  if (ref.watch(lightSendIosProvider) || ref.watch(lightSendTvProvider)) {
    return true;
  }
  final device = ref.watch(splatDeviceClassProvider);
  return device == SplatDeviceClass.computer || device == SplatDeviceClass.phone;
}, dependencies: [lightSendBuiltProvider, lightSendIosProvider, lightSendTvProvider, splatDeviceClassProvider]);

/// The light page of iPhone and iPad (LightPageViewController, a WKWebView), null elsewhere
final lightPageHostProvider = Provider<PigeonLightPageHost?>((ref) {
  if (!CurrentPlatform.isIOS) {
    return null;
  }
  return PigeonLightPageHost();
});

/// The web view that shows the page: the window host of the computers, SplatViewerActivity on Android, the light page
/// on iPhone and iPad
final lightSendHostProvider = Provider<LightSendHost?>((ref) {
  final Object? host = ref.watch(splatViewerHostProvider);
  return host is LightSendHost ? host : ref.watch(lightPageHostProvider);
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
