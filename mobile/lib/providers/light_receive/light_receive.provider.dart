// Receive by light (lot VQ3-ANDROID-RX, plan of 20 December 2026): where it is offered, and what a reception works with.
//
// Offered where all of these hold: the build carries the light transfer (the switch IMMUCH360_LIGHT_LINK, as Send by
// light), VORQALUX's library loaded with the ABI the app was written for (an ABI mismatch hides it), the device has a
// back camera, and it is an Android phone or tablet. Never on a TV (no camera to aim, no device class for the light), on
// the Quest (apps get no camera), on a computer (receiving with a webcam is its own lot, VQ4), nor yet on iPhone and
// iPad (VQ5-IOS-RX).

import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/splat/splat_gate.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_choices.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_session.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immich_mobile/platform/view_intent_api.g.dart';
import 'package:immich_mobile/providers/splat/splat_viewer.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_handler.provider.dart';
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

/// The camera of the receive page (Android: the back camera through Camera2)
final lightCameraApiProvider = Provider<LightCameraApi>((ref) => LightCameraApi());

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
    if (ref.watch(splatDeviceClassProvider) != SplatDeviceClass.phone) {
      return false;
    }
    if (ref.watch(lightReceiveLibraryProvider) != LightLinkStatus.available) {
      return false;
    }
    return ref.watch(lightReceiveHasCameraProvider).valueOrNull ?? false;
  },
  dependencies: [
    lightReceiveBuiltProvider,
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

/// A new reception, with this platform's camera, landing and library
final lightReceiveSessionProvider = Provider<Future<LightReceiveSession> Function()>((ref) {
  return () async {
    final freeBytes = ref.read(splatFreeBytesProvider);
    return LightReceiveSession(
      store: const LibraryLightReceiveStore(),
      camera: ref.read(lightCameraApiProvider),
      landing: PigeonLightLanding(),
      storeRoot: await ref.read(lightReceiveStoreRootProvider)(),
      freeBytes: (path) async => freeBytes == null ? null : await freeBytes(Directory(path)),
    );
  };
});

/// What the receive page remembers on this device
final lightReceiveChoicesProvider = Provider<LightReceiveChoices>(
  (ref) => LightReceiveChoices(
    () async => File(p.join((await getApplicationSupportDirectory()).path, 'light_receive.json')),
  ),
);

/// Opens a photo or a video that landed in the gallery in the viewer, where Upload is (the view intent's own path)
final lightReceiveOpenViewerProvider = Provider<Future<void> Function(LightLanded landed, LightReceivedType type)>((
  ref,
) {
  return (landed, type) => ref
      .read(viewIntentHandlerProvider)
      .handle(ViewIntentPayload(path: landed.path, mimeType: type.mimeType, localAssetId: landed.assetId));
});
