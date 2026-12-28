// Where an asset opens in 360°, shared by the 360° button of the viewer and its "View as 360°" action. Whether an
// asset is 360° at all is another rule, see isEquirectangularProvider and rawMediaKindProvider.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/sphere_coverage.dart';
import 'package:immich_mobile/domain/services/raw/raw_video_plan.dart';
import 'package:immich_mobile/domain/services/tiff_photos.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/immersive_open_error.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/immersive_tiff.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/immersive_viewer.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/panorama_viewer.widget.dart';
import 'package:immich_mobile/presentation/widgets/images/file_tiff_image.dart';
import 'package:immich_mobile/presentation/widgets/images/guarded_image.dart';
import 'package:immich_mobile/providers/asset_viewer/video_source.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/raw/raw_video.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_file_path.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:logging/logging.dart';

final _log = Logger('View360');

/// Whether this device has a 360° view for [asset], whatever its projection: the panorama viewer for a photo, and
/// for a video the native 360° player where the platform has one. On a Meta Quest, the immersive viewer for both,
/// from the server or from the file on the headset (see [openImmersiveViewer]).
final can360ViewProvider = Provider.autoDispose.family<bool, BaseAsset>((ref, asset) {
  final isHorizonOs = ref.watch(isHorizonOsProvider).valueOrNull ?? false;
  return switch (asset.type) {
    AssetType.image => true,
    AssetType.video => isHorizonOs || ref.watch(panorama360VideoSupportedProvider),
    _ => false,
  };
});

/// Opens [asset] in 360°, as the 360° button of the viewer does: in the immersive viewer on a Meta Quest, else a
/// photo in the panorama viewer and a video in the native 360° player (see [openPanoramaVideo]). Returns once the
/// view is open, or could not open; a photo returns right away.
///
/// A raw video whose layout does not open (the other file of a split pair missing, a layout the players do not play)
/// opens nowhere: a message says why (see [rawVideoUnsupportedMessage]).
Future<void> open360View(BuildContext context, WidgetRef ref, BaseAsset asset) async {
  if (ref.read(isHorizonOsProvider).valueOrNull ?? false) {
    return _openImmersive(context, ref, asset);
  }
  switch (asset.type) {
    case AssetType.image:
      final openedFile = viewIntentFileOf(ref);
      if (openedFile != null) {
        await _openPanoramaFile(context, ref, asset, openedFile);
        return;
      }
      unawaited(context.router.push(PanoramaViewerRoute(asset: asset)));
    case AssetType.video when ref.read(panorama360VideoSupportedProvider):
      await openPanoramaVideo(context, ref, asset);
    default:
      _log.warning('No 360° view for ${asset.name} on this device');
  }
}

/// Immuch360: a photo another app handed over ("Open with") in the panorama viewer straight from its file, as a photo
/// of a share opens: it is no asset of the device the viewer could find by its id, and a viewer above the welcome page
/// has no session for a route of the app. At most the texture of the sphere on this device.
Future<void> _openPanoramaFile(BuildContext context, WidgetRef ref, BaseAsset asset, String path) async {
  final navigator = Navigator.of(context);
  final texture = SphereTexture.of(ref.read(tvDeviceProvider));
  final file = File(path);
  final int length;
  try {
    length = await file.length();
  } on FileSystemException catch (error) {
    _log.warning('No file for the 360° view of ${asset.name}: $error');
    return;
  }
  final PanoramaSource source = (
    image: photoDecodePath(path, fromServer: false) == PhotoDecodePath.dartTiff
        ? FileTiffImage(path, maxSide: math.min(texture.maxDecodeWidth, TiffBudget.current.maxViewerSide))
        : GuardedFileImage(
            path,
            source: 'openWith360',
            maxWidth: texture.maxDecodeWidth,
            maxHeight: texture.maxDecodeHeight,
            undecodableKey: 'open:$path',
          ),
    name: asset.name,
    length: length,
    read: (offset, count) async {
      final handle = await file.open();
      try {
        await handle.setPosition(offset);
        return await handle.read(count);
      } finally {
        await handle.close();
      }
    },
  );
  await navigator.push(MaterialPageRoute<void>(builder: (_) => PanoramaViewerPage.source(source: source)));
}

/// Tells the user why the raw video of [error] does not open in 360° (see [rawVideoUnsupportedMessage])
void showRawVideoUnsupported(ScaffoldMessengerState? messenger, Translations t, RawVideoUnsupportedException error) =>
    messenger?.showSnackBar(SnackBar(content: Text(rawVideoUnsupportedMessage(t, error))));

Future<void> _openImmersive(BuildContext context, WidgetRef ref, BaseAsset asset) async {
  // Read before the first await: the viewer may be gone by then
  final messenger = ScaffoldMessenger.maybeOf(context);
  final t = context.t;
  final stereoLabels = sphereViewerLabels(context.t);
  try {
    await openImmersiveViewer(
      ref,
      asset,
      stereoLabels: stereoLabels,
      // Comes once the file is chosen, after the slow steps: the static translations do not need the viewer then
      onSourceNotice: (notice) =>
          messenger?.showSnackBar(SnackBar(content: Text(notice.message(StaticTranslations.instance)))),
      // A TIFF of the headset: its JPEG is made first, said until the viewer has it
      onTiffDecoding: (done) => showTiffDecodingLine(messenger, t.tiff_decoding, done),
    );
  } on RawVideoUnsupportedException catch (error) {
    // Found out from the tracks the file declares, when the viewer was about to open it
    _log.info('${asset.name} does not open in the immersive viewer: $error');
    showRawVideoUnsupported(messenger, t, error);
  } catch (error) {
    _log.warning('Could not open the immersive viewer: $error');
    // A TIFF of the headset that does not decode says so (see ImmersiveAssetResolver.resolve)
    // A headset too old for the viewer is asked to update (see immersiveOpenFailedMessage)
    messenger?.showSnackBar(SnackBar(content: Text(immersiveOpenFailedMessage(t, error))));
  }
}
