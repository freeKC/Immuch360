// Receive by light (lot VQ3-ANDROID-RX, plan of 20 December 2026): where it is offered, and what a reception works with.
//
// Offered where all of these hold: the build carries the light transfer (the switch IMMUCH360_LIGHT_LINK, as Send by
// light), VORQALUX's library loaded with the ABI the app was written for (an ABI mismatch hides it), the device has a
// back camera, and it is an Android phone or tablet, an iPhone or an iPad (lot VQ5-IOS-RX: AVFoundation's camera,
// Photos and the "Save to Files" sheet). Never on a TV (no camera to aim, no device class for the light), on the Quest
// (apps get no camera), nor on a computer (receiving with a webcam is its own lot, VQ4).

import 'dart:io';

import 'package:flutter/widgets.dart' show UniqueKey;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/splat/splat_gate.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_choices.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_ios_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_session.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/infrastructure/light_receive/ios_light_receive.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immich_mobile/platform/view_intent_api.g.dart';
import 'package:immich_mobile/providers/asset_viewer/asset_viewer.provider.dart';
import 'package:immich_mobile/providers/splat/splat_viewer.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_handler.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/view_intent_asset_resolver.service.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart' show LightLinkStatus, lightLinkBuilt, lightLinkStatus;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Whether this build carries the light transfer (the GitHub builds); the tests give theirs
final lightReceiveBuiltProvider = Provider<bool>((ref) => lightLinkBuilt);

/// The library of the light transfer in this app: loaded with the ABI the app was written for, or why not
final lightReceiveLibraryProvider = Provider<LightLinkStatus>(
  (ref) => ref.watch(lightReceiveBuiltProvider) ? lightLinkStatus() : LightLinkStatus.notBuilt,
  dependencies: [lightReceiveBuiltProvider],
);

/// Whether this is an iPhone or an iPad, whose camera and landing are their own (the splat viewer's device class stays
/// null there: iOS has no splat viewer); the tests give theirs
final lightReceiveIosProvider = Provider<bool>((ref) => CurrentPlatform.isIOS);

/// The camera of the receive page (Android: the back camera through Camera2; iPhone and iPad: AVFoundation, given the
/// address of the library's vqrx_submit_frame before each start)
final lightCameraApiProvider = Provider<LightCameraApi>(
  (ref) => ref.watch(lightReceiveIosProvider) ? IosLightCamera() : LightCameraApi(),
  dependencies: [lightReceiveIosProvider],
);

/// Whether this device has a back camera; false where the platform does not answer
final lightReceiveHasCameraProvider = FutureProvider<bool>((ref) async {
  try {
    return await ref.watch(lightCameraApiProvider).hasCamera();
  } catch (_) {
    return false;
  }
}, dependencies: [lightCameraApiProvider]);

/// Whether "Receive by light" is offered on this device (see the top of this file)
final lightReceiveOfferedProvider = Provider<bool>(
  (ref) {
    if (!ref.watch(lightReceiveBuiltProvider)) {
      return false;
    }
    if (!ref.watch(lightReceiveIosProvider) && ref.watch(splatDeviceClassProvider) != SplatDeviceClass.phone) {
      return false;
    }
    if (ref.watch(lightReceiveLibraryProvider) != LightLinkStatus.available) {
      return false;
    }
    return ref.watch(lightReceiveHasCameraProvider).valueOrNull ?? false;
  },
  dependencies: [
    lightReceiveBuiltProvider,
    lightReceiveIosProvider,
    splatDeviceClassProvider,
    lightReceiveLibraryProvider,
    lightReceiveHasCameraProvider,
  ],
);

/// Where the library keeps its sessions: the folder vorqalux-rx of the app's support folder
final lightReceiveStoreRootProvider = Provider<Future<String> Function()>(
  (ref) =>
      () async => p.join((await getApplicationSupportDirectory()).path, lightReceiveStoreFolder),
);

/// The landing of iPhone and iPad: Photos, and the files kept under Application Support/light-received
final lightReceiveIosLandingProvider = Provider<Future<IosLightLanding> Function()>(
  (ref) =>
      () async => IosLightLanding(
        photos: PigeonLightPhotos(),
        keptFolder: Directory(p.join((await getApplicationSupportDirectory()).path, lightReceiveKeptFolder)),
        stageFolder: Directory(p.join((await getTemporaryDirectory()).path, 'light-receive-photos')),
        album: lightReceiveAlbumName,
      ),
);

/// A new reception, with this platform's camera, landing and library
final lightReceiveSessionProvider = Provider<Future<LightReceiveSession> Function()>((ref) {
  return () async {
    final storeRoot = await ref.read(lightReceiveStoreRootProvider)();
    if (ref.read(lightReceiveIosProvider)) {
      final landing = await ref.read(lightReceiveIosLandingProvider)();
      // The files kept and never saved go after a week, as the library's sessions do
      await landing.purge(DateTime.now());
      return LightReceiveSession(
        store: const LibraryLightReceiveStore(),
        camera: ref.read(lightCameraApiProvider),
        landing: landing,
        storeRoot: storeRoot,
        freeBytes: iosLightFreeBytes,
      );
    }
    final freeBytes = ref.read(splatFreeBytesProvider);
    return LightReceiveSession(
      store: const LibraryLightReceiveStore(),
      camera: ref.read(lightCameraApiProvider),
      landing: PigeonLightLanding(),
      storeRoot: storeRoot,
      freeBytes: (path) async => freeBytes == null ? null : await freeBytes(Directory(path)),
    );
  };
});

/// What the page offers for a file kept in the app (iPhone and iPad: Save to Files, Share), null elsewhere
final lightReceiveKeptActionsProvider = Provider<LightKeptActions?>(
  (ref) => ref.watch(lightReceiveIosProvider) ? PigeonLightKeptActions() : null,
  dependencies: [lightReceiveIosProvider],
);

/// What the receive page remembers on this device
final lightReceiveChoicesProvider = Provider<LightReceiveChoices>(
  (ref) => LightReceiveChoices(
    () async => File(p.join((await getApplicationSupportDirectory()).path, 'light_receive.json')),
  ),
);

/// The album photos and videos received by light land in
const lightReceiveAlbumName = 'Immuch360';

/// Opens a photo or a video that landed in the gallery in the viewer, where Upload is: on Android the view intent's own
/// path; on iPhone and iPad the photo of the album "Immuch360" by its local identifier, as the view intent opens one
final lightReceiveOpenViewerProvider = Provider<Future<void> Function(LightLanded landed, LightReceivedType type)>((
  ref,
) {
  if (ref.watch(lightReceiveIosProvider)) {
    return (landed, type) => _openOnIos(ref, landed, type);
  }
  return (landed, type) => ref
      .read(viewIntentHandlerProvider)
      .handle(ViewIntentPayload(path: landed.path, mimeType: type.mimeType, localAssetId: landed.assetId));
}, dependencies: [lightReceiveIosProvider]);

Future<void> _openOnIos(Ref ref, LightLanded landed, LightReceivedType type) async {
  final id = landed.assetId;
  if (!lightReceiveOpensViewer(landed) || id == null) {
    return;
  }
  final resolved = await ref
      .read(viewIntentAssetResolverProvider)
      .resolve(ViewIntentPayload(mimeType: type.mimeType, localAssetId: id));
  final viewer = ref.read(assetViewerProvider.notifier)..reset();
  if (resolved.asset.isVideo) {
    viewer.setControls(false);
  }
  viewer.setAsset(resolved.asset);
  await ref.read(appRouterProvider).replaceAll([
    const TabShellRoute(),
    AssetViewerRoute(key: UniqueKey(), initialIndex: 0, timelineService: resolved.timelineService),
  ]);
}
