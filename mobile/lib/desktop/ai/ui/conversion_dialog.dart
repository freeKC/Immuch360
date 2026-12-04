// "Make 3D (AI)" on a computer (design-final 2026-10-26, section 5, points 1 to 3): the entry in the menu of the viewer
// and in the bottom sheet of a selection, and the dialog that launches the conversions.
//
// The entry is absent while the AI features are off (Settings, This computer, AI and 3D). It is greyed with its reason
// when this computer cannot run them (the hardware gate: system, processor, memory, ONNX Runtime that does not load);
// missing components do not grey it, the dialog offers to install them. In the viewer it is offered for a flat photo
// and, since the 3D version of a 360° photo has its type in the dialog (lot P1), for a 360° photo too. What each type
// of version takes is told by type, by aiSourceProvider and conversionSkipOf (design-final 2026-10-27, section 9.1,
// point 1): a flat photo for a 3D photo, a 3D scene or a 360° panorama; a 360° photo of a full sphere that holds one
// eye, of the user or a panorama the app generated, for its 3D version. Whether a 2:1 frame is a full sphere is told
// by its GPano crop too, which the dialog reads from a file of this computer (a phone panorama of 180° x 90° is
// skipped, "Not a 360° photo", before its job would refuse it). A photo the 360° rules leave flat (no GPano tag, no
// 360° camera in its exif, not viewed as 360° by the user) is taken by the 3D version of a 360° photo when its frame
// is 2:1 within 1 %: many 360° photos carry no tag, and the user chose that type for it (30 October 2026, the
// rooftop_night.jpg of FreeKC). The frame alone cannot tell such a photo from an 18:9 phone photo or two square eyes
// side by side, so the plan names each one taken so, "No 360° tag, 2:1 frame only: check that each is a 360° photo";
// two eyes still refuse it when our XMP in its head or its name tells them (as the viewer reads them), a half sphere
// when the user picked one for it in a 360° viewer, a raw photo when the trailer of its file, or else the make of an
// Insta360 camera the server gives, tells one.
//
// The dialog says what the conversion is ("Relief estimated by AI from a single photo") and that a finished one does
// not guarantee a good result; installs the missing components (their name, size and licence, Download, a bar,
// Cancel); lists the photos that will be skipped and why (a video, a 360° or VR180 photo, a spatial photo, a 3D photo
// already, a format this system cannot read); says where the 3D photos go (next to the original, or a folder of my
// choice with its path and Change, with the reason when the original cannot receive a file), asks the question of a
// network folder when one is involved, and what to do when a 3D version exists; tells that the rotation the user chose
// is applied. A 3D photo has its relief strength, Subtle, Normal or Strong (release 46), the one chosen last by default:
// each strength is a version of its own, so a photo is skipped only for a version with the same strength. Convert
// hands the photos to the queue and shows the panel of the conversions.
//
// The folders are checked as the dialog opens, by the partial file of the first job of each folder (lot A5b): its job
// takes it over at the launch, and those no job takes are deleted when the dialog closes. A folder of the library is
// neither checked nor written into before the album of the generated photos is out of the backup (lot A6a): until then
// the 3D photos go to the folder of my choice, with the reason.
//
// Phases 2 and 3 (design-final 2026-10-27, section 9.1, point 2): the dialog starts with the type of version, among the
// types registered in conversionDialogKinds that this build makes (the 3D photo, the 3D scene, the 360° panorama and
// the 3D version of a 360° photo), the one chosen last kept in desktop_ai.json (lastType). A type the gate refuses
// stays listed, greyed with its reason; a type whose group this version holds back (aiHeldFeatureGroups, empty since
// the release of the components of the 360° panoramas) is not listed, being no feature of this version. Under the
// choice, what the type is (its honesty sentence), the components of its feature that are missing with the free space
// of their drive, its gate, and the time a photo takes on this computer; then the destination, the question of a
// network folder, "If a version exists", and for a mixed selection the plan of each photo: those the type makes, and
// those skipped and why. Changing the type plans the selection again for it (the photos it takes, the names of their
// files), with what the user chose in this dialog. While the AI components are moved to another folder ("Move the AI
// components"), they read as missing: the dialog says Convert waits for the end of the copy instead of offering to
// download them.
//
// The 360° panorama (lot U3; design-final 2026-10-27, sections 4.7 and 9.1, point 2): the part of it the AI invents
// ("About 92% of this panorama will be invented by AI", from the field of view the EXIF of the photo tells, or that of
// the main camera of a phone), "Also make the 3D version", checked by default and kept (alsoStereoPanorama), which
// chains the 3D version after each panorama and asks for its components too, what a generation does to the computer
// ("The graphics card stays busy for several minutes; games and videos may stutter"), and, on battery, a question
// before Convert. "360° 3D panorama" is the 360° panorama with that box checked: two types and a box would say the
// same thing twice.
// The entry of the viewer is offered when one of the types takes the photo (aiSourceProvider): a flat photo, and a
// 360° photo of a whole sphere that holds one eye for its 3D version, by the rule of the plan (conversionSkipOf), a
// photo of 2:1 nothing flags 360° among them. With "Also save a .glb copy", each scene made gets its .glb next to it
// (scene_glb_export.dart).
//
// The 3D video (release 49, store/m2/release-49/lots/video3d-plan.md, sections 4.2 and 4.3) is a type of this dialog
// too, "3D video (experimental)", for the flat videos of the selection, the entry offered in the viewer of a flat video
// (aiFlatVideoProvider): what it does in plain words ("Relief estimated by AI from a single camera, 32 frames at a
// time") and that it is experimental and was not checked on a 3D screen or in a headset; Quality (Fast, Standard by
// default, Fine with 16 GB of memory or more), the relief strength of the videos (Subtle by default) and Full or Half
// side by side, each kept for the next dialog; the components of the feature with their sizes and licences, downloaded
// on Download only. Once the FFmpeg program is there, each video is read (its ffprobe and the app's probe of its st3d
// and sv3d boxes): a 360° or VR180 video, one already 3D, interlaced, Dolby Vision without a standard picture (profile
// 5), turned by an angle that is not a quarter turn, or unreadable, is skipped with its reason; what the job does to the
// others is said (HDR tone mapped, 10 bit made 8 bit, a variable rate kept, slow motion made 30 fps, the sound kept or
// what of it cannot be, subtitles and data not kept, a night or more for a long one). Then the encoder this computer
// passes its one second test with (H.264, or AV1 that a Quest 2 cannot play), the time of the work as a range marked a
// first guess (this computer's last 3D video at that quality, else an estimate from the measures of the study), the
// memory it takes, the free space it needs on the drive of its destination (Convert waits for room), and where the MP4
// goes, `<name>_3D_LRF_Full_SBS.mp4` by the rules of the photos (next to the original or a folder of my choice). A video
// of the server or of a share is downloaded by its job first (lot ai3d-remote-51).
//
// A 360° video of one eye (lot ai-360-3d-51: its side data, sv3d or V1 box, name, or the app's mark) is made a 360° 3D
// video top and bottom, `<name>_360_3D.mp4`: the dialog says so under "360° 3D video", offers the eye sizes its frame
// allows (2048, 3072 by default, 4096) and tests the encoder at that square frame; Full or Half applies to the flat
// ones only. A 2:1 video with no mark is asked ("360° or flat?") and Convert waits for the answer. A VR180 video, one
// in two eyes already, the raw file of a 360° camera and a cube map are skipped with their reason.
//
// "Spatial 2.5D" on a plain photo (lib/desktop/spatial/spatial_conversion.dart) opens this dialog on the 3D photo
// alone (kindOnly, no choice of the type, the type chosen last left as it was) and is told the id of its job
// (onQueued) to follow it, in place of the panel of the conversions.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/desktop/ai/codec/exif_minimal.dart';
import 'package:immich_mobile/desktop/ai/codec/jpeg_segments.dart';
import 'package:immich_mobile/desktop/ai/creator/collisions.dart';
import 'package:immich_mobile/desktop/ai/creator/conversion_job.dart';
import 'package:immich_mobile/desktop/ai/creator/conversion_queue.dart';
import 'package:immich_mobile/desktop/ai/creator/desktop_conversion_tools.dart';
import 'package:immich_mobile/desktop/ai/creator/destination.dart';
import 'package:immich_mobile/desktop/ai/creator/existing_version_finder.dart';
import 'package:immich_mobile/desktop/ai/creator/original_bytes.dart';
import 'package:immich_mobile/desktop/ai/creator/remote_video_sources.dart';
import 'package:immich_mobile/desktop/ai/creator/share_file_source.dart';
import 'package:immich_mobile/desktop/ai/creator/share_publisher.dart';
import 'package:immich_mobile/desktop/ai/creator/write_probe.dart';
import 'package:immich_mobile/desktop/ai/engine/immersive_engine.dart';
import 'package:immich_mobile/desktop/ai/hardware_gate.dart';
import 'package:immich_mobile/desktop/ai/library/scene_glb_export.dart';
import 'package:immich_mobile/desktop/ai/library/stereo_badge.dart';
import 'package:immich_mobile/desktop/ai/power_probe.dart';
import 'package:immich_mobile/desktop/ai/scene/focal_shift.dart' show halfDiagonal35mm;
import 'package:immich_mobile/desktop/ai/settings/desktop_ai_settings.dart';
import 'package:immich_mobile/desktop/ai/ui/conversion_parts.dart';
import 'package:immich_mobile/desktop/ai/ui/conversions_panel.dart';
import 'package:immich_mobile/desktop/ai/ui/dialog_scroll_area.dart';
import 'package:immich_mobile/desktop/ai/ui/share_conversion.dart';
import 'package:immich_mobile/desktop/ai/video3d/ffmpeg_commands.dart';
import 'package:immich_mobile/desktop/ai/video3d/video_engine.dart';
import 'package:immich_mobile/desktop/ai/video3d/video_estimates.dart';
import 'package:immich_mobile/desktop/ai/video3d/video_jobs.dart';
import 'package:immich_mobile/desktop/ai/video3d/video_source.dart';
import 'package:immich_mobile/desktop/files/file_pickers.dart';
import 'package:immich_mobile/desktop/files/opened_files.dart';
import 'package:immich_mobile/desktop/library/folder_library.dart';
import 'package:immich_mobile/desktop/library/library_index.dart';
import 'package:immich_mobile/desktop/network/share_writer.dart';
import 'package:immich_mobile/domain/models/ai_immersive/ai_components_manifest.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_format.dart';
import 'package:immich_mobile/domain/models/ai_immersive/relief_strength.dart';
import 'package:immich_mobile/domain/models/apple_spatial.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/flat_stereo.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/models/sphere_coverage.dart';
import 'package:immich_mobile/domain/models/stereo_layout.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/models/view_rotation.dart';
import 'package:immich_mobile/domain/services/ai_immersive/ai_component_downloader.dart';
import 'package:immich_mobile/domain/services/ai_immersive/ai_components_service.dart';
import 'package:immich_mobile/domain/services/ai_immersive/stereo_photo_probe.dart';
import 'package:immich_mobile/domain/services/local_panorama.service.dart';
import 'package:immich_mobile/domain/services/raw/raw_360_detection.dart' show isSideBySideFrame;
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/actions/action.dart';
import 'package:immich_mobile/presentation/widgets/ai_immersive/install_sheet.dart';
import 'package:immich_mobile/presentation/widgets/ai_immersive/relief_strength_choice.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/panorama_viewer.widget.dart' show readGPanoFile;
import 'package:immich_mobile/providers/ai_immersive/ai_components.provider.dart';
import 'package:immich_mobile/providers/ai_immersive/flat_stereo.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/apple_spatial.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/local_panorama.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/panorama.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/sphere_coverage.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/view_rotation.provider.dart';
import 'package:immich_mobile/providers/infrastructure/asset_viewer/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/splat/splat_photo.provider.dart';
import 'package:immich_mobile/utils/bytes_units.dart';
import 'package:immich_mobile/utils/editor.utils.dart';
import 'package:immich_ui/immich_ui.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('ConversionDialog');

/// The AI features, on or off (Settings, This computer, AI and 3D): off, no AI button anywhere
final aiFeaturesEnabledProvider = Provider.autoDispose<bool>(
  (ref) => ref.watch(appConfigProvider.select((config) => config.aiImmersive.enabled)),
);

/// What the hardware gate says now of [AiFeature]; asked again when a component is installed or removed, and when the
/// components start or end a move to another folder (C5-review point 1: they read as missing meanwhile)
final aiGateResultForProvider = FutureProvider.autoDispose.family<AiGateResult, AiFeature>((ref, feature) async {
  final service = ref.watch(aiComponentsServiceProvider);
  final gate = ref.watch(desktopAiGateProvider);
  String states() =>
      [service.isMoving, for (final component in aiComponents) service.statusOf(component).state.name].join(',');
  var known = states();
  void changed() {
    final now = states();
    if (now != known) {
      known = now;
      ref.invalidateSelf();
    }
  }

  service.addListener(changed);
  ref.onDispose(() => service.removeListener(changed));
  try {
    await service.load();
  } catch (error) {
    _log.warning('The folder of the AI components could not be read: $error');
  }
  known = states();
  return gate.evaluate(feature: feature);
});

/// What the hardware gate says now of the 3D photo, the feature of phase 1
final aiGateResultProvider = aiGateResultForProvider(AiFeature.stereoPhoto);

/// The types of version the dialog offers, in their order (design-final 2026-10-27, section 9.1, point 2): the 3D photo
/// of phase 1, the 3D scene of phase 2, the 360° panorama of phase 3 (lot U3) and the 3D version of a 360° photo (lot
/// P1). Not the splat scene, made from a whole selection by a button and a dialog of its own (plan 2026-11-01, lot
/// SP7)
const conversionDialogKinds = [
  ConversionKind.sbsFromPhoto,
  ConversionKind.sceneFromPhoto,
  ConversionKind.panoramaFromPhoto,
  ConversionKind.stereoPanoramaFromPanorama,
  ConversionKind.stereoVideo,
];

/// The types of [conversionDialogKinds] this build makes: the 3D photo always, another one once its lot registered its
/// engine in conversionEnginesProvider, the registry the tools of the queue are given (ConversionTools.supports), and
/// its group is not held back by this version (HardwareGate.heldGroups)
final offeredConversionKindsProvider = Provider.autoDispose<List<ConversionKind>>((ref) {
  final engines = ref.watch(conversionEnginesProvider);
  final video = ref.watch(videoJobEngineProvider) != null;
  final held = ref.watch(desktopAiGateProvider).heldGroups;
  bool isHeld(ConversionKind kind) => held.any((group) => group.features.contains(aiFeatureOf(kind)));
  bool made(ConversionKind kind) => kind.isVideo ? video : engines.containsKey(kind);
  return [
    for (final kind in conversionDialogKinds)
      if (kind == ConversionKind.sbsFromPhoto || (made(kind) && !isHeld(kind))) kind,
  ];
});

/// The feature of the AI a type of version needs: its components and its gate
AiFeature aiFeatureOf(ConversionKind kind) => switch (kind) {
  ConversionKind.sbsFromPhoto => AiFeature.stereoPhoto,
  ConversionKind.sceneFromPhoto => AiFeature.scene,
  ConversionKind.panoramaFromPhoto => AiFeature.panorama,
  ConversionKind.stereoPanoramaFromPanorama => AiFeature.stereoPanorama,
  ConversionKind.splatScene => AiFeature.splatScene,
  ConversionKind.stereoVideo => AiFeature.stereoVideo,
  // Never asked here: "Enhance (AI)" has a dialog and gates of its own (enhance_dialog.dart, enhance_plan.dart). Its
  // levels of the card take the sd-cli of the panoramas, Natural the ONNX Runtime of the 3D photos.
  ConversionKind.enhanceSharpen || ConversionKind.enhanceRebuild => AiFeature.panorama,
  ConversionKind.enhanceNatural => AiFeature.stereoPhoto,
};

/// The name of a type of version in the dialog: "3D photo", "3D scene"
String conversionKindName(Translations t, ConversionKind kind) => switch (kind) {
  ConversionKind.sbsFromPhoto => t.ai_immersive_3d_photo,
  ConversionKind.sceneFromPhoto => t.ai_immersive_type_scene,
  ConversionKind.panoramaFromPhoto => t.ai_immersive_type_panorama,
  ConversionKind.stereoPanoramaFromPanorama => t.ai_immersive_type_stereo_360,
  ConversionKind.splatScene => t.ai_immersive_type_splat,
  ConversionKind.stereoVideo => t.ai_immersive_type_video,
  ConversionKind.enhanceSharpen => t.ai_enhance_level_sharpen,
  ConversionKind.enhanceRebuild => t.ai_enhance_level_rebuild,
  ConversionKind.enhanceNatural => t.ai_enhance_level_natural,
};

/// What a type of version is, in the words of its honesty label; the 3D version of a panorama the app [generated] is
/// said as generated, as its file, the panel and "Versions" say it
String conversionKindHonesty(Translations t, ConversionKind kind, {bool generated = false}) => switch (kind) {
  ConversionKind.sbsFromPhoto => t.ai_immersive_dialog_title,
  ConversionKind.sceneFromPhoto => t.ai_immersive_scene_honesty,
  ConversionKind.panoramaFromPhoto => t.ai_immersive_panorama_honesty,
  ConversionKind.stereoPanoramaFromPanorama when generated => t.ai_immersive_panorama_honesty,
  ConversionKind.stereoPanoramaFromPanorama => t.ai_immersive_relief_estimated,
  ConversionKind.splatScene => t.ai_immersive_splat_honesty,
  ConversionKind.stereoVideo => t.ai_immersive_video_line,
  ConversionKind.enhanceSharpen ||
  ConversionKind.enhanceRebuild ||
  ConversionKind.enhanceNatural => t.ai_enhance_invented,
};

/// "6 s", "4 min": a time of the conversions, the seconds rounded up under a minute, the minutes rounded above
String aiDurationText(Translations t, Duration duration) {
  var seconds = (duration.inMilliseconds / 1000).ceil();
  if (seconds < 1) {
    seconds = 1;
  }
  return seconds < 60
      ? t.ai_immersive_duration_seconds(seconds: seconds)
      : t.ai_immersive_duration_minutes(minutes: (seconds / 60).round());
}

/// "About 6 s per photo", from the times of the steps on this computer (AiTimings); "on this graphics card" for a type
/// of the graphics card; null when nothing tells it
String? conversionTimeText(Translations t, ConversionKind kind, AiTimings timings) {
  final expected = kind.expectedDuration(timings);
  if (expected <= Duration.zero) {
    return null;
  }
  final time = aiDurationText(t, expected);
  return kind.lane == ConversionLane.gpu
      ? t.ai_immersive_time_per_photo_gpu(time: time)
      : t.ai_immersive_time_per_photo(time: time);
}

/// The focal length equivalent to 35 mm the dialog takes for a photo whose EXIF does not tell it: the main camera of a
/// phone. The engine finds the field of view of such a photo by its model of the geometry; the dialog only estimates.
const panoramaDefaultFocal35 = 26;

/// The part of a 360° panorama the AI invents around a photo of [width] x [height] taken at [focal35] millimetres
/// equivalent to 35 mm ([panoramaDefaultFocal35] when not known), from 0 to 1. The field of view comes from the focal
/// length on the diagonal of 43.27 mm, then across the width and the height of the frame (design-final 2026-10-27,
/// section 4.3, point 2); the photo projected at the centre covers the solid angle of its rectangle, 4 asin(sin(h / 2)
/// sin(v / 2)) of the 4 pi of the sphere, what the engine writes as SourceCoverage. A frame not known is taken as 4:3.
double panoramaInventedShare({int? width, int? height, int? focal35}) {
  final known = width != null && height != null && width > 0 && height > 0;
  final w = known ? width.toDouble() : 4.0;
  final h = known ? height.toDouble() : 3.0;
  final focal = focal35 != null && focal35 > 0 ? focal35 : panoramaDefaultFocal35;
  // tan of half the diagonal field of view, spread over the width and the height
  final tanHalf = halfDiagonal35mm / focal / math.sqrt(w * w + h * h);
  final halfWidth = math.atan(tanHalf * w);
  final halfHeight = math.atan(tanHalf * h);
  return 1 - math.asin(math.sin(halfWidth) * math.sin(halfHeight)) / math.pi;
}

/// The focal length equivalent to 35 mm the EXIF of a photo tells (FocalLengthIn35mmFilm), for the part of a panorama
/// invented; null when it does not tell it
typedef ConversionFocalReader = Future<int?> Function(ConversionSource source);

/// Reads it from the head of a JPEG of this computer, or of the copy the dialog made of a photo of a share; null for a
/// photo of the server, which would have to be copied first, and for another format
final conversionFocalReaderProvider = Provider<ConversionFocalReader>(
  (ref) => (source) async {
    final path = switch (source) {
      LocalFileSource(:final path) => path,
      ShareFileSource(:final copyPath) => copyPath,
      _ => null,
    };
    if (path == null) {
      return null;
    }
    final head = await readFileHead(path);
    if (head == null) {
      return null;
    }
    try {
      return exifFocalLength35mm(JpegHeader.read(head).exif);
    } on Object {
      // Not a JPEG, or one whose head is cut before its image: the main camera of a phone is taken
      return null;
    }
  },
);

/// Whether the GPano crop of a 360° photo leaves part of the sphere out, read from the head or the tail of a file of
/// this computer as the viewers read it (P1-review m3: the engine refuses such a photo, the dialog skips it before);
/// false for a photo of the server or of a share, which the engine checks once copied
typedef ConversionPartialSphereReader = Future<bool> Function(ConversionSource source);

final conversionPartialSphereReaderProvider = Provider<ConversionPartialSphereReader>(
  (ref) => (source) async {
    if (source is! LocalFileSource) {
      return false;
    }
    try {
      final crop = (await readGPanoFile(File(source.path)))?.crop;
      return crop != null && isPartialSphere(crop);
    } on Object {
      // Unreadable now: the engine reads it again
      return false;
    }
  },
);

/// What reading the file of a photo of this computer tells of it as a 360° photo, the way the scan of the device reads
/// it (see probeLocalPanoramaFile): its GPano projection, the trailer of an Insta360 camera that tells a raw photo
/// renamed .jpg from one the camera stitched, the exif of a 360° camera. Null for a photo of the server or of a share,
/// and for a file that cannot be read now. The dialog reads it for a photo taken by its 2:1 frame alone, whose file the
/// scan may not have reached yet (fix-stereo-360-pc review, m3).
typedef ConversionFileProbe = Future<LocalPanoramaProbe?> Function(ConversionSource source, BaseAsset asset);

final conversionFileProbeProvider = Provider<ConversionFileProbe>(
  (ref) => (source, asset) async {
    if (source is! LocalFileSource) {
      return null;
    }
    try {
      return await probeLocalPanoramaFile(source.path, isVideo: false, width: asset.width, height: asset.height);
    } on Object catch (error) {
      _log.fine('${asset.name} could not be read for a 360° projection: $error');
      return null;
    }
  },
);

/// The features a choice of the dialog needs: that of [kind], and that of the 3D version of a panorama chained after it
typedef AiChoiceFeatures = ({AiFeature feature, AiFeature? chained});

/// The free space of the drive of the AI components, and what installing the components a choice lacks takes there
typedef AiInstallSpace = ({AiFreeSpace? space, AiSpaceShortage? shortage});

/// See [AiInstallSpace]; null while nothing is missing, or where the free space is not read
final aiInstallSpaceProvider = FutureProvider.autoDispose.family<AiInstallSpace?, AiChoiceFeatures>((
  ref,
  choice,
) async {
  final reader = ref.watch(aiFreeSpaceProvider);
  final chained = choice.chained;
  final lacking = [
    ...(await ref.watch(aiGateResultForProvider(choice.feature).future)).missing,
    if (chained != null) ...(await ref.watch(aiGateResultForProvider(chained).future)).missing,
  ];
  // A component two features share counts once
  final missing = [
    for (final (index, component) in lacking.indexed)
      if (lacking.indexWhere((other) => other.id == component.id) == index) component,
  ];
  if (reader == null || missing.isEmpty) {
    return null;
  }
  final shortage = await ref.watch(aiComponentsServiceProvider).spaceShortage(missing);
  final space = await reader(await ref.watch(aiComponentsFolderProvider)());
  return (space: space, shortage: shortage);
});

/// The folder the AI components were moved to when its drive cannot be reached now (unplugged): the components then
/// read as not installed and a download would fail to write, so the screens say why; null otherwise
final aiComponentsFolderMissingProvider = FutureProvider.autoDispose<String?>((ref) async {
  final moved = (await ref.watch(desktopAiSettingsStoreProvider).read()).componentsFolder;
  if (moved == null) {
    return null;
  }
  // Only the folder gone with its parent: a folder deleted by hand on a drive still there is made again by a download
  return Directory(moved).existsSync() || Directory(p.dirname(moved)).existsSync() ? null : moved;
});

/// Whether the gate refuses for a reason the dialog cannot mend: anything but components to install
bool aiGateRefuses(AiGateResult? gate) =>
    gate != null &&
    !gate.isAvailable &&
    gate.reason != AiGateReason.componentsMissing &&
    gate.reason != AiGateReason.componentsDamaged;

/// The words of a refusal of the gate
String aiGateReasonText(Translations t, AiGateResult gate) => switch (gate.reason) {
  null => '',
  AiGateReason.system => t.ai_immersive_unavailable_system,
  AiGateReason.processor => t.ai_immersive_unavailable_arm,
  AiGateReason.memory => t.ai_immersive_unavailable_memory,
  AiGateReason.componentsMissing => t.ai_immersive_unavailable_missing,
  AiGateReason.componentsDamaged => t.ai_immersive_unavailable_damaged,
  AiGateReason.runtimeFailed => t.ai_immersive_failed_model(message: gate.message ?? ''),
  AiGateReason.notHere => t.ai_immersive_unavailable_system,
  AiGateReason.notInThisVersion => t.ai_immersive_unavailable_build,
  AiGateReason.notYetOnMac => t.ai_immersive_gpu_not_on_mac,
  AiGateReason.panoramaMemory => t.ai_immersive_gpu_memory(
    needed: formatBytes(gate.memoryNeeded ?? 0),
    memory: formatBytes(gate.physicalMemory ?? 0),
  ),
  AiGateReason.gpuNone => t.ai_immersive_gpu_none,
  AiGateReason.gpuNoAnswer => t.ai_immersive_gpu_no_answer,
  AiGateReason.gpuIntegrated => t.ai_immersive_gpu_integrated,
  AiGateReason.gpuTooSmall => t.ai_immersive_gpu_too_small(
    memory: formatBytes(gate.graphicsMemory ?? 0),
    needed: formatBytes(gate.graphicsMemoryNeeded ?? 0),
  ),
  AiGateReason.splatMemory => t.ai_immersive_gpu_memory(
    needed: formatBytes(gate.memoryNeeded ?? 0),
    memory: formatBytes(gate.physicalMemory ?? 0),
  ),
  AiGateReason.splatGpuIntegrated => t.ai_immersive_splat_gpu_integrated,
  AiGateReason.splatGpuTooSmall => t.ai_immersive_splat_gpu_too_small(
    memory: formatBytes(gate.graphicsMemory ?? 0),
    needed: formatBytes(gate.graphicsMemoryNeeded ?? 0),
  ),
};

/// The words of a reason to skip a photo, or a video when [video] (a 3D video)
String conversionSkipText(Translations t, ConversionSkipReason reason, {String? name, bool video = false}) =>
    switch (reason) {
      ConversionSkipReason.video => t.ai_immersive_skipped_video,
      // A 3D video: a 360° one is refused only when it was said flat, VR180 is a later lot
      ConversionSkipReason.sphere360 => video ? t.ai_immersive_skipped_360_video_as_flat : t.ai_immersive_skipped_360,
      ConversionSkipReason.vr180 => video ? t.ai_immersive_skipped_vr180_video_later : t.ai_immersive_skipped_vr180,
      ConversionSkipReason.spatial => t.ai_immersive_skipped_spatial,
      ConversionSkipReason.alreadyStereo => video ? t.ai_immersive_skipped_3d_video : t.ai_immersive_skipped_3d,
      ConversionSkipReason.alreadyVersion => t.ai_immersive_skipped_ai_version,
      ConversionSkipReason.notSphere => t.ai_immersive_skipped_not_360,
      ConversionSkipReason.raw360 => t.ai_immersive_skipped_raw_360,
      ConversionSkipReason.unreadableFormat => t.ai_immersive_unavailable_format,
      ConversionSkipReason.sameSettingsExists => t.ai_immersive_skipped_same_settings,
      ConversionSkipReason.nameTaken => t.ai_immersive_exists(name: name ?? ''),
      ConversionSkipReason.unreachable => t.ai_immersive_failed_source,
      ConversionSkipReason.diskFull => t.ai_immersive_failed_disk_full,
      ConversionSkipReason.parentNotMade => t.ai_immersive_skipped_parent,
      ConversionSkipReason.interlaced => t.ai_immersive_skipped_interlaced,
      ConversionSkipReason.dolbyVisionProfile5 => t.ai_immersive_skipped_dolby_vision,
      ConversionSkipReason.oddRotation => t.ai_immersive_skipped_rotation,
      ConversionSkipReason.unreadableVideo => t.ai_immersive_skipped_unreadable_video,
      ConversionSkipReason.photo => t.ai_immersive_skipped_photo,
      ConversionSkipReason.videoNotLocal => t.ai_immersive_skipped_video_not_local,
      ConversionSkipReason.raw360Video => t.ai_immersive_skipped_raw_360_video,
      ConversionSkipReason.sphereLayout => t.ai_immersive_skipped_sphere_layout,
      ConversionSkipReason.tooLarge => t.ai_enhance_refused_too_large,
      ConversionSkipReason.enhanceStereoInvents => t.ai_enhance_skipped_rebuild_3d_job,
    };

/// What the dialog needs to know of a photo before anything runs: whether it is shown as a sphere (a raw one of a 360°
/// camera, its lenses not stitched, among them), holds two eyes already, is one of the versions the app made and of
/// which kind, is an Apple spatial photo, how many quarter turns the user sees it with, whether Immich holds edits of
/// it that its original lacks, and the coverage of the sphere the user picked for it in a 360° viewer
class ConversionPhotoFacts {
  const ConversionPhotoFacts({
    this.isPanorama = false,
    this.isRaw360 = false,
    this.isStereo = false,
    this.version,
    this.isSpatial = false,
    this.quarterTurns = 0,
    this.serverEdits = false,
    this.partialSphere = false,
    this.coverage,
  });

  final bool isPanorama;

  /// A raw photo of a 360° camera (an Insta360 .insp), its two lenses not stitched: a sphere for the viewers, no
  /// equirectangular picture for a conversion
  final bool isRaw360;

  /// Two eyes: side by side by its name and frame, by our XMP in its head (see flatStereoProvider), or a version of
  /// ours that holds two (see versionHoldsTwoEyes)
  final bool isStereo;

  /// What the library knows of it when the app made it, null for any other photo
  final IndexedVersion? version;
  final bool isSpatial;

  /// The turns the viewer draws, plus those of the rotation saved in the edits of Immich: the original is unedited
  final int quarterTurns;

  /// Edited in Immich: what the viewer shows is the edited picture, the 3D photo is made from the unedited original
  /// (a file of the library or the original of the server), the rotation alone applied
  final bool serverEdits;

  /// A 360° photo whose GPano crop leaves part of the sphere out (a phone panorama of 180° x 90° in a 2:1 frame): it
  /// has no sphere to go around for its 3D version. Read by the dialog from the file, once it knows where it is.
  final bool partialSphere;

  /// The coverage of the sphere the user picked for it in a 360° viewer (sphereCoverageOverrideProvider), which wins
  /// over the guess from its name as it does in the viewers; null when the user never picked one
  final SphereCoverage? coverage;

  /// The same facts, of a photo whose GPano crop leaves part of the sphere out or not
  ConversionPhotoFacts withPartialSphere(bool partial) => _copy(partialSphere: partial);

  /// The same facts, with what reading its file told the way the scan of the device reads it (see
  /// conversionFileProbeProvider): a 360° projection, or the trailer of a raw Insta360 photo
  ConversionPhotoFacts withFileRead({required bool isPanorama, required bool isRaw360}) =>
      _copy(isPanorama: isPanorama, isRaw360: isRaw360);

  ConversionPhotoFacts _copy({bool? isPanorama, bool? isRaw360, bool? partialSphere}) => ConversionPhotoFacts(
    isPanorama: isPanorama ?? this.isPanorama,
    isRaw360: isRaw360 ?? this.isRaw360,
    isStereo: isStereo,
    version: version,
    isSpatial: isSpatial,
    quarterTurns: quarterTurns,
    serverEdits: serverEdits,
    partialSphere: partialSphere ?? this.partialSphere,
    coverage: coverage,
  );
}

/// Reads the facts of a photo
typedef ConversionFactsReader = Future<ConversionPhotoFacts> Function(BaseAsset asset);

/// How long the facts of a photo may wait for its exif or its stereo check
const _factsWait = Duration(seconds: 10);

/// The facts as the viewers know them: the 360° rules, the index of the library and the rule of the name and frame
/// for two eyes side by side, our XMP in the head of a photo those rules leave flat (as the viewer of a computer reads
/// it to show it in 3D), the Apple spatial probe for a HEIF photo, the turns the viewer draws and the rotation of the
/// edits of Immich, and the coverage of the sphere the user picked. The providers that read a file are listened to
/// while they do, so that they live until they answer. Outside the viewer nothing else keeps the turns and the 360° rules: read at once they would say "no turn"
/// and "flat" while the exif of a photo of the server, or the stereo check of a HEIF one, still loads; so they are
/// listened to from the start and read once those answered.
final conversionFactsReaderProvider = Provider<ConversionFactsReader>((ref) {
  Future<T> answer<T>(ProviderListenable<Future<T>> provider) async {
    final subscription = ref.listen(provider, (_, _) {});
    try {
      return await subscription.read();
    } finally {
      subscription.close();
    }
  }

  return (asset) async {
    final turns = ref.listen(displayQuarterTurnsProvider(asset), (_, _) {});
    final panorama = ref.listen(isPanoramaProvider(asset), (_, _) {});
    final video360 = ref.listen(aiVideo360Provider(asset), (_, _) {});
    final raw = ref.listen(rawMediaKindProvider(asset), (_, _) {});
    try {
      final localId = asset.localId;
      var versions = const <String, IndexedVersion>{};
      try {
        versions = await answer(generatedVersionsProvider.future);
      } catch (error) {
        _log.fine('The versions of the library are not known: $error');
      }
      final version = localId == null ? null : versions[localId];
      var isStereo =
          (version != null && versionHoldsTwoEyes(version)) ||
          decideStereoPhoto(name: asset.name, width: asset.width, height: asset.height) != null;
      String? make;
      if (asset.hasRemote) {
        try {
          make = (await answer(assetExifProvider(asset).future).timeout(_factsWait))?.make;
        } catch (error) {
          _log.fine('The exif of ${asset.name} is not known: $error');
        }
      }
      var isSpatial = false;
      if (asset.isImage && isHeifName(asset.name) && !Platform.isLinux) {
        try {
          isSpatial = (await answer(appleSpatialInfoProvider(asset).future).timeout(_factsWait))?.photo != null;
        } catch (error) {
          _log.fine('${asset.name} could not be read for a spatial photo: $error');
        }
      }
      // A video by the rules of its players (isPanoramaProvider takes photos only), read once its exif answered
      final isPanorama = asset.isVideo ? video360.read() : panorama.read();
      // One of our 3D photos renamed, which only our XMP tells: its head is read as the viewer reads it
      if (!isStereo && !isPanorama && FlatStereoService.isCandidate(asset)) {
        try {
          isStereo = await answer(flatStereoProvider(asset).future).timeout(_factsWait) != null;
        } catch (error) {
          _log.fine('${asset.name} could not be read for two eyes side by side: $error');
        }
      }
      final remoteId = asset.remoteId;
      final serverEdits = asset.isEdited && remoteId != null;
      var editTurns = 0;
      if (serverEdits) {
        try {
          editTurns = quarterTurnsOfEdits(await ref.read(viewRotationServerProvider).edits(remoteId));
        } catch (error) {
          _log.warning('The edits of ${asset.name} could not be read: $error');
        }
      }
      final scanned = fileReadByScan(
        asset,
        library: ref.read(localPanoramaAssetsProvider),
        opened: ref.read(openedFilePanoramasProvider),
      );
      return ConversionPhotoFacts(
        isPanorama: isPanorama,
        isRaw360: raw.read() != null || (!isPanorama && !scanned && mayBeRawInsta360(make)),
        isStereo: isStereo,
        version: version,
        isSpatial: isSpatial,
        quarterTurns: normalizeQuarterTurns(turns.read() + editTurns),
        serverEdits: serverEdits,
        coverage: ref.read(sphereCoverageOverridesProvider.notifier).get(asset),
      );
    } finally {
      turns.close();
      panorama.close();
      video360.close();
      raw.close();
    }
  };
});

/// Where the original of a photo of the app is for a conversion; the tests give their own
abstract interface class ConversionAssetFiles {
  /// The original of [asset] and the source its job reads, null when this computer cannot reach it
  Future<({OriginalLocation location, ConversionSource source})?> locate(BaseAsset asset);
}

/// A file opened with the program, a file of the folder library, or the original of a photo of the server.
/// [library], [endpoint] and [opened] are the folder library of the window, the address of the server signed in, and
/// the files opened with the program; the tests give theirs.
class DesktopConversionAssetFiles implements ConversionAssetFiles {
  const DesktopConversionAssetFiles({
    this.library = FolderLibrary.shared,
    this.endpoint = _serverEndpoint,
    this.opened = OpenedFiles.file,
  });

  final Future<FolderLibrary> Function() library;
  final String? Function() endpoint;
  final LibraryFile? Function(String assetId) opened;

  static String? _serverEndpoint() => Store.tryGet(StoreKey.serverEndpoint);

  @override
  Future<({OriginalLocation location, ConversionSource source})?> locate(BaseAsset asset) async {
    final localId = asset.localId;
    if (localId != null) {
      final opened = this.opened(localId);
      if (opened != null) {
        return (
          location: OpenedOriginal(name: opened.name, path: opened.path),
          source: LocalFileSource(opened.path, exif: _exifOf(asset)),
        );
      }
      try {
        final library = await this.library();
        final original = LibraryOriginal.of(library, localId);
        if (original != null && (library.file(localId)?.available ?? false)) {
          return (location: original, source: LocalFileSource(original.path, exif: _exifOf(asset)));
        }
      } catch (error, stack) {
        _log.warning('The file of ${asset.name} is not found in the library', error, stack);
      }
    }
    final remoteId = asset.remoteId;
    final endpoint = this.endpoint();
    if (remoteId == null || endpoint == null) {
      return null;
    }
    return (
      location: ServerOriginal(name: asset.name),
      source: desktopServerOriginalSource(
        name: asset.name,
        remoteId: remoteId,
        endpoint: endpoint,
        exif: _exifOf(asset),
      ),
    );
  }
}

/// The date of a photo that is not a JPEG for its 3D photo: the engine reads the EXIF of a JPEG itself, nothing reads
/// that of a HEIC or a PNG in phase 1
ImmersiveExif _exifOf(BaseAsset asset) => conversionExifOf(asset.name, asset.createdAt);

/// The fields a version keeps from the photo named [name], taken at [date]: none for a JPEG, whose EXIF the engine
/// reads itself; its date, in the time of this computer, for another format
ImmersiveExif conversionExifOf(String name, DateTime date) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
    return const ImmersiveExif();
  }
  final local = date.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return ImmersiveExif(
    dateTimeOriginal:
        '${local.year}:${two(local.month)}:${two(local.day)} ${two(local.hour)}:${two(local.minute)}:'
        '${two(local.second)}',
  );
}

final conversionAssetFilesProvider = Provider<ConversionAssetFiles>((ref) => const DesktopConversionAssetFiles());

/// The DestinationSession of a dialog (lot A5b); the tests give theirs
typedef DestinationSessionFactory =
    DestinationSession Function(List<DestinationJob> jobs, DesktopAiSettingsStore store);

final destinationSessionFactoryProvider = Provider<DestinationSessionFactory>((ref) {
  // The folders of a share opened in the app are checked through its writer (share_writer.dart)
  final shares = ref.watch(shareFolderProbeProvider);
  return (jobs, store) => DestinationSession(jobs, store: store, shareProbe: shares);
});

/// A photo of the selection as the dialog sees it
class ConversionCandidate {
  const ConversionCandidate({
    required this.asset,
    required this.source,
    this.location,
    this.skip,
    this.quarterTurns = 0,
    this.serverEdits = false,
    this.id,
    this.generated = false,
    this.byFrame = false,
    this.marked360 = false,
  });

  final BaseAsset asset;
  final ConversionSource source;
  final OriginalLocation? location;
  final ConversionSkipReason? skip;
  final int quarterTurns;

  /// A panorama the app generated: its 3D version is said as generated too
  final bool generated;

  /// Taken for the 3D version of a 360° photo by its 2:1 frame alone, nothing in it flagging 360° (see
  /// isEquirectFrame): the plan names it, to be checked
  final bool byFrame;

  /// Edited in Immich: its edits, the rotation aside, are not in its 3D photo
  final bool serverEdits;

  /// Its id in the destination session of the dialog, null for a photo skipped
  final String? id;

  /// A video the app takes for a 360° one (aiVideo360Provider): made 360° 3D
  final bool marked360;

  bool get runs => skip == null;
}

/// Whether a version of ours holds two eyes: a 3D photo, a 360° 3D panorama, and a version whose kind this build does
/// not know (or not read again since the index learnt the kinds), which is never made into another version either. The
/// picture that will carry a splat scene is one flat image, as that of a 3D scene.
bool versionHoldsTwoEyes(IndexedVersion version) => switch (version.kind) {
  ImmersiveKind.volumetricScene ||
  ImmersiveKind.panorama360 ||
  ImmersiveKind.gaussianSplat ||
  ImmersiveKind.enhancedPhoto => false,
  ImmersiveKind.stereoPhoto || ImmersiveKind.stereoPanorama360 || null => true,
};

/// The reason to skip [asset] for a version of [kind] known before anything runs, from its [facts], null when it is
/// converted. A 3D photo, a 3D scene and a 360° panorama are made from a flat photo; the 3D version of a 360° photo from
/// a 360° photo of a full sphere that holds one eye, a photo of the user or a panorama the app generated. A photo the
/// 360° rules leave flat is one for that type when its frame is that of a whole sphere (see [isEquirectFrame]): many
/// 360° photos carry no GPano tag (a stitcher, an editor, a download), and the user chose the type for it; the plan
/// says so under the type (see [ConversionCandidate.byFrame]). The coverage of the sphere is the one the user picked in a
/// 360° viewer, else the guess from the name and frame, as the viewers take it. [linux]: no decoder for HEIF and AVIF
/// there.
ConversionSkipReason? conversionSkipOf(
  BaseAsset asset,
  ConversionPhotoFacts facts, {
  ConversionKind kind = ConversionKind.sbsFromPhoto,
  bool? linux,
}) {
  if (kind.isVideo) {
    return videoSkipOf(asset, facts);
  }
  if (asset.isVideo || !asset.isImage) {
    return ConversionSkipReason.video;
  }
  final halfSphere =
      (facts.coverage ?? guessSphereCoverage(fileName: asset.name, width: asset.width, height: asset.height)) ==
      SphereCoverage.half;
  if (kind == ConversionKind.stereoPanoramaFromPanorama) {
    if (!facts.isPanorama && !isEquirectFrame(asset.width, asset.height)) {
      return ConversionSkipReason.notSphere;
    }
    if (halfSphere) {
      return ConversionSkipReason.vr180;
    }
    if (facts.isRaw360) {
      // Two fisheye circles, no equirectangular picture to make a relief of
      return ConversionSkipReason.raw360;
    }
    if (facts.isStereo || guessStereoLayout(width: asset.width, height: asset.height) != StereoLayout.mono) {
      return ConversionSkipReason.alreadyStereo;
    }
    if (facts.version case final version? when version.kind != ImmersiveKind.panorama360) {
      return ConversionSkipReason.alreadyVersion;
    }
    if (!_fullSphereFrame(asset.width, asset.height) || facts.partialSphere) {
      // A partial panorama: its frame or its crop leaves no sphere to go around
      return ConversionSkipReason.notSphere;
    }
  } else {
    if (facts.isPanorama) {
      return halfSphere ? ConversionSkipReason.vr180 : ConversionSkipReason.sphere360;
    }
    if (facts.isStereo) {
      return ConversionSkipReason.alreadyStereo;
    }
    if (facts.version != null) {
      return ConversionSkipReason.alreadyVersion;
    }
  }
  if (facts.isSpatial) {
    return ConversionSkipReason.spatial;
  }
  if (isUnreadableHere(asset.name, linux: linux)) {
    return ConversionSkipReason.unreadableFormat;
  }
  return null;
}

/// The reason to skip [asset] for a 3D video known before its file is read, from its [facts]: a photo; a video the
/// 360° rules take that this version does not make 360° 3D (the raw file of a 360° camera, a VR180 one by its
/// coverage, one holding two eyes by its frame or its name); one already 3D, by the index of the versions, its name
/// words (SBS, OU...) or its frame (two eyes side by side or stacked). A 360° video of one eye runs: made 360° 3D (lot
/// ai-360-3d-51). The ffprobe of the file tells the rest (checkVideoSource).
ConversionSkipReason? videoSkipOf(BaseAsset asset, ConversionPhotoFacts facts) {
  if (!asset.isVideo) {
    return ConversionSkipReason.photo;
  }
  if (facts.isPanorama) {
    if (facts.isRaw360) {
      return ConversionSkipReason.raw360Video;
    }
    final half =
        (facts.coverage ?? guessSphereCoverage(fileName: asset.name, width: asset.width, height: asset.height)) ==
        SphereCoverage.half;
    if (half) {
      return ConversionSkipReason.vr180;
    }
    if (facts.isStereo || isStereoSphereVideoByLook(asset)) {
      return ConversionSkipReason.alreadyStereo;
    }
    return null;
  }
  if (facts.isStereo || isStereoVideoByLook(asset)) {
    return ConversionSkipReason.alreadyStereo;
  }
  return null;
}

/// Whether a 360° video [asset] shows two eyes by its frame (square or 4:1, as the 360° viewers read it) or its name
/// words
bool isStereoSphereVideoByLook(BaseAsset asset) =>
    guessFlatStereoFormat(fileName: asset.name, isVideo: true) != null ||
    guessStereoLayout(width: asset.width, height: asset.height) != StereoLayout.mono;

/// Whether [asset] shows two eyes by its name words or its frame alone, as the players read a video
bool isStereoVideoByLook(BaseAsset asset) =>
    guessFlatStereoFormat(fileName: asset.name, isVideo: true) != null ||
    isStereoFrameShape(asset.width ?? 0, asset.height ?? 0);

/// Whether a photo the 360° rules leave flat, of the camera [make] its exif names, may be the raw photo of an Insta360
/// camera renamed .jpg: its stitched photos have the same make and the same 2:1 frame, and only the trailer of the
/// file, which the exif of the server does not hold, tells them apart (see hasEquirectCameraExifProvider). Its 3D
/// version is refused as a raw photo, two fisheye circles giving no relief, until the user views it as 360°. Asked
/// only while the scan of this computer has not read its file (see [fileReadByScan]): once it has, its trailer told.
bool mayBeRawInsta360(String? make) => make?.trim().toLowerCase() == 'arashi vision';

/// Whether the scan of this computer read the file of [asset]: a file of the library ([library], the records of
/// localPanoramaAssetsProvider) or one opened with the program ([opened]). What it found, a raw photo by the trailer
/// of an Insta360 camera included, is then in the 360° rules.
bool fileReadByScan(
  BaseAsset asset, {
  required Map<String, LocalPanoramaRecord> library,
  required Map<String, LocalPanoramaRecord> opened,
}) {
  final localId = asset.localId;
  return localId != null && (library.containsKey(localId) || opened.containsKey(localId));
}

/// Whether a photo of [width] x [height] that nothing flags 360° has the frame of a whole sphere: 2:1 within 1 %, as
/// a stitcher writes it, the rule the viewers take for the equirect photo of a 360° camera (isEquirectCameraPhoto);
/// false when the size is not known. A landscape screenshot of 19.5:9 or a 16:9 photo is none; an 18:9 phone photo or
/// screenshot, or two square eyes side by side under a plain name, has that frame too: the plan names each photo taken
/// so, to be checked (see [ConversionCandidate.byFrame]).
bool isEquirectFrame(int? width, int? height) => isSideBySideFrame(width, height) ?? false;

/// A frame of 2:1 within 10 %, an equirectangular picture of the whole sphere; true when the size is not known (the
/// engine checks the picture it decodes)
bool _fullSphereFrame(int? width, int? height) =>
    width == null || height == null || height <= 0 || (width / height - 2).abs() <= 0.2;

/// Whether a photo named [name] cannot be decoded on this system: HEIF and AVIF on Linux ([linux]), which has no
/// decoder for them
bool isUnreadableHere(String name, {bool? linux}) {
  final lower = name.toLowerCase();
  return (linux ?? Platform.isLinux) && (isHeifName(lower) || lower.endsWith('.avif'));
}

/// A source with a name only, for a photo skipped before it runs
class _SkippedSource implements ConversionSource {
  const _SkippedSource(this.name);

  @override
  final String name;

  @override
  String? get folder => null;

  @override
  ImmersiveExif get exif => const ImmersiveExif();

  @override
  Future<ImmersiveSource> prepare(_) => throw const ConversionException(ImmersiveErrorCode.sourceLost);

  @override
  Future<void> release() async {}
}

/// What the library knows of [asset] when the app made it, null for any other photo
IndexedVersion? _versionOf(Ref ref, BaseAsset asset) {
  final localId = asset.localId;
  return localId == null
      ? null
      : ref.watch(generatedVersionsProvider.select((versions) => versions.valueOrNull?[localId]));
}

/// Whether the viewer may offer "Make 3D (AI)" for [asset] to make a version of [kind]: a flat photo for a 3D photo, a
/// 3D scene and a 360° panorama ([aiFlatPhotoProvider]), a 360° photo that holds one eye for its 3D version
/// ([aiMonoPanoramaProvider]); never for a splat scene, made from a whole selection by its own button (lot SP7)
final aiSourceProvider = Provider.autoDispose.family<bool, ({BaseAsset asset, ConversionKind kind})>(
  // A splat photo is ours, never a source (plan of 3 November 2026, section 4)
  (ref, source) => ref.watch(splatPhotoHoldsProvider(source.asset))
      ? false
      : switch (source.kind) {
          ConversionKind.sbsFromPhoto ||
          ConversionKind.sceneFromPhoto ||
          ConversionKind.panoramaFromPhoto => ref.watch(aiFlatPhotoProvider(source.asset)),
          ConversionKind.stereoPanoramaFromPanorama => ref.watch(aiMonoPanoramaProvider(source.asset)),
          ConversionKind.splatScene => false,
          ConversionKind.stereoVideo => ref.watch(aiFlatVideoProvider(source.asset)),
          // Offered by its own button (enhance_dialog.dart)
          ConversionKind.enhanceSharpen || ConversionKind.enhanceRebuild || ConversionKind.enhanceNatural => false,
        },
);

/// Whether the viewer offers "Make 3D (AI)" for [asset] as a 3D video: a flat video, neither two eyes by its name or
/// its frame, nor a version the app made; or a 360° video of one eye of a whole sphere (made 360° 3D, lot
/// ai-360-3d-51), not the raw file of a 360° camera, not a VR180 one, not two eyes already. Its file tells the rest in
/// the dialog.
final aiFlatVideoProvider = Provider.autoDispose.family<bool, BaseAsset>((ref, asset) {
  if (!asset.isVideo || _versionOf(ref, asset) != null) {
    return false;
  }
  if (ref.watch(aiVideo360Provider(asset))) {
    if (ref.watch(rawMediaKindProvider(asset)) != null || isStereoSphereVideoByLook(asset)) {
      return false;
    }
    final coverage =
        ref.watch(sphereCoverageOverrideProvider(asset)) ??
        guessSphereCoverage(fileName: asset.name, width: asset.width, height: asset.height);
    return coverage == SphereCoverage.full;
  }
  return !isStereoVideoByLook(asset);
});

/// Whether [asset] is a 360° video by the rules of its players, as the splat scenes read it (splatVideo360Reader): the
/// raw file of a 360° camera (.insv, .360, .osv), flagged equirectangular by the server, found so on this computer, or
/// viewed as 360° by the user. isPanoramaProvider takes photos only, so a 360° video was offered "Make 3D (AI)" as a flat
/// one before (lot ai3d-remote-51); since lot ai-360-3d-51 such a video is made 360° 3D.
final aiVideo360Provider = Provider.autoDispose.family<bool, BaseAsset>(
  (ref, asset) =>
      asset.isVideo && (ref.watch(isEquirectangularProvider(asset)) || ref.watch(rawMediaKindProvider(asset)) != null),
);

/// Whether the viewer offers "Make 3D (AI)" for [asset]: a flat photo this system can read, neither 360°, nor two eyes
/// side by side, nor a version the app made, nor an Apple spatial photo (hidden until the check of a HEIF photo
/// answered)
final aiFlatPhotoProvider = Provider.autoDispose.family<bool, BaseAsset>((ref, asset) {
  if (!asset.isImage || ref.watch(isPanoramaProvider(asset)) || isUnreadableHere(asset.name)) {
    return false;
  }
  if (_versionOf(ref, asset) != null ||
      decideStereoPhoto(name: asset.name, width: asset.width, height: asset.height) != null) {
    return false;
  }
  // One of our 3D photos renamed, which the viewer shows in 3D by our XMP: the plan skips it too
  if (FlatStereoService.isCandidate(asset) && ref.watch(flatStereoProvider(asset)).valueOrNull != null) {
    return false;
  }
  if (isHeifName(asset.name)) {
    final spatial = ref.watch(appleSpatialInfoProvider(asset));
    // A check that failed tells nothing: the entry stays
    if ((spatial.isLoading && !spatial.hasValue && !spatial.hasError) || spatial.valueOrNull?.photo != null) {
      return false;
    }
  }
  return true;
});

/// Whether [asset] may get its 3D version (design-final 2026-10-27, sections 4.4 and 9.1): a 360° photo of a full
/// sphere that holds one eye, of the user or a panorama the app generated, which this system can read; never a raw
/// photo of a 360° camera, a VR180 or 3D one, nor another version of ours. The rule of the dialog (conversionSkipOf)
/// with the facts the dialog reads (conversionFactsReaderProvider), so that the entry and the plan agree: a photo the
/// 360° rules leave flat whose frame is that of a whole sphere is one too, unless our XMP or its name tells two eyes,
/// or the user picked a half sphere for it in a 360° viewer.
final aiMonoPanoramaProvider = Provider.autoDispose.family<bool, BaseAsset>((ref, asset) {
  if (!asset.isImage) {
    return false;
  }
  final version = _versionOf(ref, asset);
  final isPanorama = ref.watch(isPanoramaProvider(asset));
  final make = ref.watch(assetExifProvider(asset).select((exif) => exif.valueOrNull?.make));
  final localId = asset.localId;
  final scanned =
      localId != null &&
      (ref.watch(localPanoramaAssetsProvider.select((records) => records.containsKey(localId))) ||
          ref.watch(openedFilePanoramasProvider.select((records) => records.containsKey(localId))));
  final ours =
      !isPanorama && FlatStereoService.isCandidate(asset) && ref.watch(flatStereoProvider(asset)).valueOrNull != null;
  final facts = ConversionPhotoFacts(
    isPanorama: isPanorama,
    isRaw360: ref.watch(rawMediaKindProvider(asset)) != null || (!isPanorama && !scanned && mayBeRawInsta360(make)),
    isStereo:
        (version != null && versionHoldsTwoEyes(version)) ||
        decideStereoPhoto(name: asset.name, width: asset.width, height: asset.height) != null ||
        ours,
    version: version,
    coverage: ref.watch(sphereCoverageOverrideProvider(asset)),
  );
  return conversionSkipOf(asset, facts, kind: ConversionKind.stereoPanoramaFromPanorama) == null;
});

/// What the dialog reads of the videos of a 3D video job with the FFmpeg program: each video, and the encoder that
/// passes its test at a size (the command of a segment, as the job runs it)
abstract interface class VideoDialogProbe {
  /// [marked360]: the app takes it for a 360° video already (aiVideo360Provider)
  Future<VideoDialogFacts> read(String path, {bool marked360 = false});

  Future<VideoEncoder?> encoder(int width, int height, VideoRate rate);

  /// The first encoder of this computer that stopped during a 3D video at [width] x [height] although its test passed
  /// (skipped there since), null for none
  Future<VideoEncoder?> stoppedBefore(int width, int height);
}

/// The probe of the programs of [setup]
class SetupVideoDialogProbe implements VideoDialogProbe {
  const SetupVideoDialogProbe(this.setup);

  final VideoJobSetup setup;

  @override
  Future<VideoDialogFacts> read(String path, {bool marked360 = false}) =>
      readVideoDialogFacts(setup, path, marked360: marked360);

  @override
  Future<VideoEncoder?> encoder(int width, int height, VideoRate rate) async {
    final order = VideoEncoder.forThisComputer;
    final stopped = await _stopped(width, height);
    final folder = await Directory.systemTemp.createTemp('immuch360-encoder-test-');
    try {
      // A square frame is a 360° one (top and bottom, not marked); the mark changes nothing for the encoder
      Future<VideoEncoder?> among(Set<VideoEncoder> skip) => chooseVideoEncoder(
        setup.runner,
        setup.ffmpeg,
        setup.ffprobe,
        order,
        width,
        height,
        rate,
        folder: folder,
        markLeftRight: width != height,
        skip: skip,
      );
      final first = await among(stopped);
      return first != null || !order.any(stopped.contains) ? first : await among(const {});
    } finally {
      try {
        await folder.delete(recursive: true);
      } on FileSystemException catch (error) {
        _log.fine('The folder of the encoder test stays: ${error.message}');
      }
    }
  }

  @override
  Future<VideoEncoder?> stoppedBefore(int width, int height) async {
    final stopped = await _stopped(width, height);
    return VideoEncoder.forThisComputer.where(stopped.contains).firstOrNull;
  }

  Future<Set<VideoEncoder>> _stopped(int width, int height) async {
    try {
      return await setup.encoderMemory?.stoppedAt(width, height) ?? const {};
    } catch (error) {
      _log.fine('The encoders that stopped before are not known: $error');
      return const {};
    }
  }
}

/// The probe of the dialog once the components of the 3D videos are there, null before; the tests give theirs
final videoDialogProbeProvider = Provider<Future<VideoDialogProbe?> Function()>((ref) {
  final gate = ref.watch(desktopAiGateProvider);
  return () async {
    try {
      return SetupVideoDialogProbe(await desktopVideoJobSetup(gate, ref.read(aiProcessSessionProvider)));
    } on ConversionException catch (error) {
      _log.fine('The FFmpeg program of the 3D videos is not ready: $error');
      return null;
    }
  };
});

/// "40 min", "3 h 20 min": a time of the work of a 3D video
String videoDurationText(Translations t, Duration duration) {
  if (duration.inMinutes < 60) {
    return aiDurationText(t, duration);
  }
  return t.ai_immersive_duration_hours(hours: duration.inHours, minutes: duration.inMinutes % 60);
}

/// The words of a note of the plan of a 3D video
String videoPlanNoteText(Translations t, VideoPlanNote note) => switch (note) {
  VideoPlanNote.hdrToneMapped => t.ai_immersive_video_note_hdr,
  VideoPlanNote.dolbyVisionBaseLayer => t.ai_immersive_video_note_dolby_vision,
  VideoPlanNote.deepColour => t.ai_immersive_video_note_deep_colour,
  VideoPlanNote.variableRate => t.ai_immersive_video_note_variable_rate,
  VideoPlanNote.slowMotion => t.ai_immersive_video_note_slow_motion,
  VideoPlanNote.allAudioKept => t.ai_immersive_video_note_audio,
  VideoPlanNote.audioNotKept => t.ai_immersive_video_note_audio_not_kept,
  VideoPlanNote.subtitlesNotKept => t.ai_immersive_video_note_subtitles,
  VideoPlanNote.dataNotKept => t.ai_immersive_video_note_data,
  VideoPlanNote.long => t.ai_immersive_video_note_long,
  VideoPlanNote.spatialAudioKept => t.ai_immersive_video_note_spatial_audio_kept,
  VideoPlanNote.spatialAudioPlain => t.ai_immersive_video_note_spatial_audio_plain,
  VideoPlanNote.spatialAudioUnmarked => t.ai_immersive_video_note_spatial_audio_unmarked,
};

/// The name of a quality of the depth of a 3D video
String videoQualityText(Translations t, VideoDepthQuality quality) => switch (quality) {
  VideoDepthQuality.fast => t.ai_immersive_video_quality_fast,
  VideoDepthQuality.standard => t.ai_immersive_video_quality_standard,
  VideoDepthQuality.fine => t.ai_immersive_video_quality_fine,
};

/// "Make 3D (AI)" for the photos of [source]: a menu item of the viewer, or a button of the bottom sheet of a
/// selection
class DesktopMakeImmersiveButton extends ConsumerWidget {
  const DesktopMakeImmersiveButton({super.key, required this.source, this.menuItem = false});

  final ActionSource source;
  final bool menuItem;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(aiFeaturesEnabledProvider)) {
      return const SizedBox.shrink();
    }
    final assets = ref.watch(assetsActionProvider(source)).toList();
    final offered = ref.watch(offeredConversionKindsProvider);
    final videos = offered.contains(ConversionKind.stereoVideo);
    if (!assets.any((asset) => asset.isImage || (videos && asset.isVideo))) {
      return const SizedBox.shrink();
    }
    // In the viewer, the types that take the photo shown; in a selection, every type, the dialog plans each photo
    final kinds = [
      for (final kind in offered)
        if (source != ActionSource.viewer || ref.watch(aiSourceProvider((asset: assets.first, kind: kind)))) kind,
    ];
    if (kinds.isEmpty) {
      return const SizedBox.shrink();
    }
    final t = context.t;
    // Greyed only when the gate refuses every type, with the reason of the first
    final gates = [for (final kind in kinds) ref.watch(aiGateResultForProvider(aiFeatureOf(kind))).valueOrNull];
    final refusal = gates.every(aiGateRefuses) ? aiGateReasonText(t, gates.first!) : null;
    // Not waited for: the menu of the viewer closes at once, the dialog opens over the page
    void open() => unawaited(openConversionDialog(context, ref, assets, source: source));
    final Widget button = menuItem
        ? ImmichMenuItem(
            key: const Key('ai_make_3d'),
            icon: Icons.view_in_ar_outlined,
            label: t.ai_immersive_make_3d,
            onPressed: open,
            disabled: refusal != null,
          )
        : ImmichColumnButton(
            key: const Key('ai_make_3d'),
            icon: Icons.view_in_ar_outlined,
            label: t.ai_immersive_make_3d,
            onPressed: open,
            disabled: refusal != null,
          );
    return refusal == null ? button : Tooltip(key: const Key('ai_make_3d_refused'), message: refusal, child: button);
  }
}

/// Opens the conversion dialog for [assets], on the type [kind] when it takes one of them ("Make the 3D version" of a
/// panorama); once photos were handed to the queue, the panel of the conversions shows and the selection ends
Future<void> openConversionDialog(
  BuildContext context,
  WidgetRef ref,
  List<BaseAsset> assets, {
  ActionSource source = ActionSource.viewer,
  ConversionKind? kind,
}) async {
  final clearSelection = ref.read(clearSelectionProvider(source));
  // The menu that opened the dialog may be gone when it closes: the panel opens from the navigator
  final navigator = Navigator.of(context, rootNavigator: true);
  final launched = await showDialog<bool>(
    context: context,
    builder: (context) => ConversionDialog(assets: assets, kind: kind),
  );
  if (launched != true) {
    return;
  }
  clearSelection();
  final overlay = navigator.mounted ? navigator.overlay : null;
  if (overlay != null && overlay.mounted) {
    await showConversionsPanel(overlay.context);
  }
}

/// See the top of this file
class ConversionDialog extends ConsumerStatefulWidget {
  const ConversionDialog({
    super.key,
    this.assets = const [],
    this.kind,
    this.shareFiles = const [],
    this.kindOnly = false,
    this.onQueued,
  });

  final List<BaseAsset> assets;

  /// The files of a share opened in the app it is opened on instead of [assets] (share_conversion.dart): each photo is
  /// copied once through the media bridge as the dialog opens, and its facts read from that copy
  final List<NetworkEntry> shareFiles;

  /// The type to start with when this build makes it and it takes a photo, before the one chosen last
  final ConversionKind? kind;

  /// Only [kind] is offered, no choice of the type: the 3D photo of "Spatial 2.5D" on a plain photo
  /// (lib/desktop/spatial/spatial_conversion.dart)
  final bool kindOnly;

  /// Told the ids of the jobs once Convert handed them to the queue, before the dialog closes
  final void Function(List<String> ids)? onQueued;

  @override
  ConsumerState<ConversionDialog> createState() => _ConversionDialogState();
}

/// A photo of the selection as the dialog read it once: what it is, and where its original is (null when this computer
/// cannot reach it, or when no type takes it)
class _Photo {
  const _Photo(this.asset, this.facts, this.found, {this.missing = ConversionSkipReason.unreachable});

  final BaseAsset asset;
  final ConversionPhotoFacts facts;
  final ({OriginalLocation location, ConversionSource source})? found;

  /// Why it is skipped when [found] is null: its original cannot be reached, or there was no room for its copy
  final ConversionSkipReason missing;
}

/// For each job of [ids], the index of the request it came from: a panorama is followed by the 3D version chained
/// after it (its parentId), which comes from the same request
List<int> requestIndexOfJobs(List<String> ids, ConversionQueueState queue) {
  final indexes = <int>[];
  var index = -1;
  for (final id in ids) {
    if (queue.byId(id)?.parentId == null) {
      index++;
    }
    indexes.add(index);
  }
  return indexes;
}

class _ConversionDialogState extends ConsumerState<ConversionDialog> {
  late final DesktopAiSettingsStore _store = ref.read(desktopAiSettingsStoreProvider);
  List<_Photo>? _photos;
  List<ConversionCandidate>? _candidates;
  DestinationSession? _session;
  DesktopAiSettings _settings = const DesktopAiSettings();
  ExistingVersionChoice _existing = ExistingVersionChoice.skip;
  AiDestination _saveTo = AiDestination.nextToOriginal;

  /// The types this build makes, read as the dialog opens, and the one chosen
  List<ConversionKind> _offered = const [ConversionKind.sbsFromPhoto];
  ConversionKind _kind = ConversionKind.sbsFromPhoto;

  /// "Also make the 3D version" of each panorama, as kept in desktop_ai.json
  var _alsoStereo = true;

  /// The relief strength of the 3D photos, the one chosen last as kept in desktop_ai.json
  var _strength = ReliefStrength.normal;

  /// A 3D video: its relief strength (Subtle by default), its quality chosen here (the one kept, else Standard, when
  /// none), Half side by side, as kept in desktop_ai.json
  var _videoStrength = ReliefStrength.subtle;
  VideoDepthQuality? _videoQuality;
  var _videoHalf = false;

  /// What the FFmpeg program read of each video, by the path of its file; the probe once started, its reading under
  /// way, and the encoder its one second test found (tested once)
  final _videoFacts = <String, VideoDialogFacts>{};
  var _videoProbeStarted = false;
  var _videoReading = false;
  var _videoProbed = false;

  /// The FFmpeg program did not start although its components are there (a component damaged, a runner that fails):
  /// said in red with Retry, never a Convert off with no word
  var _videoProbeFailed = false;
  VideoEncoder? _videoEncoder;
  var _videoEncoderTested = false;

  /// A video with a 2:1 frame and no 360° mark: the user's answer, 360° (true) or flat (false), null until answered
  /// (Convert waits for it: never a silent guess)
  bool? _as360;

  /// The width of each eye of the 360° 3D videos chosen here, null for the default (sphereDefaultEyeWidthOf)
  int? _sphereEyeWidth;

  /// The encoder of the 360° 3D videos, tested at the frame of [_sphereEncoderWidth] (square, top and bottom); the
  /// test under way for a width
  VideoEncoder? _sphereEncoder;
  int? _sphereEncoderWidth;
  int? _sphereEncoderTesting;

  /// The encoder that stopped during a 3D video at the frame of [_sphereEncoderWidth] on this computer, skipped since
  VideoEncoder? _sphereStopped;

  /// The same for the flat videos, at the frame [_flatStoppedFrame] ("3840 x 1080")
  VideoEncoder? _flatStopped;
  String? _flatStoppedFrame;

  /// When the encoder at the size chosen is AV1 (which a Quest 2 and many phones cannot play), the one tested at
  /// [sphereFastRateEyeWidth] (2048 x 2048): H.264 there is said as the way to keep H.264
  VideoEncoder? _sphereSmallEncoder;
  var _sphereSmallTested = false;
  var _sphereSmallTesting = false;
  var _flatEncoderTesting = false;
  VideoDialogProbe? _probe;

  /// The free space of the drive of the destination of the 3D videos, read for the folder [_videoFreeFolder]
  AiFreeSpace? _videoFree;
  String? _videoFreeFolder;

  /// The part of the panoramas of the selection the AI invents, in percent, the smallest of them; null until read
  int? _invented;

  /// The question asked on battery is open
  var _asking = false;

  /// What the user changed in this dialog, which holds when the type changes: "Save to", the folder chosen with
  /// Change, the network folders answered No
  var _saveToChosen = false;
  String? _folderChosen;
  final _declined = <String>{};

  /// False while the album of the generated photos is not out of the backup: no folder of the library then
  var _libraryReady = true;
  var _gestures = 0;
  var _plannings = 0;
  var _launched = false;
  var _closed = false;

  /// The copy of the photos of a share under way: which photo, of how many, and its bytes copied of their total
  ({int index, int count, String name, int copied, int? total})? _copying;

  /// The copies of the photos of a share this dialog made; those no job takes are deleted as it closes or launches
  final _shareSources = <ShareFileSource>[];

  /// The photos are being read (or copied from their share): their copies are deleted once that ends
  var _reading = false;

  Iterable<ConversionCandidate> get _runs => _candidates?.where((candidate) => candidate.runs) ?? const [];

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  @override
  void dispose() {
    _close();
    super.dispose();
  }

  void _close() {
    if (_closed) {
      return;
    }
    _closed = true;
    final session = _session;
    if (session != null) {
      unawaited(session.close());
    }
    // A copy under way stops at its next bytes, and its photos are deleted once the reading ends
    if (!_launched && !_reading) {
      _releaseShareSources();
    }
  }

  /// Deletes the copies of the photos of a share no job took
  void _releaseShareSources({Set<ConversionSource> kept = const {}}) {
    for (final source in _shareSources) {
      if (!kept.contains(source)) {
        unawaited(source.release());
      }
    }
    _shareSources.clear();
  }

  int get _count => widget.shareFiles.isNotEmpty ? widget.shareFiles.length : widget.assets.length;

  Future<void> _prepare() async {
    _settings = await _store.read();
    _existing = _settings.skipExisting ? ExistingVersionChoice.skip : ExistingVersionChoice.newVersion;
    _alsoStereo = _settings.alsoStereoPanorama;
    _strength = _settings.reliefStrength;
    _videoStrength = _settings.videoReliefStrength;
    _videoHalf = _settings.videoHalfSbs;
    final only = widget.kindOnly ? widget.kind : null;
    _offered = only != null ? [only] : ref.read(offeredConversionKindsProvider);
    _reading = true;
    List<_Photo>? photos;
    try {
      photos = widget.shareFiles.isEmpty ? await _readAssets() : await _readShareFiles();
    } finally {
      _reading = false;
    }
    if (!mounted || _closed || photos == null) {
      if (!_launched) {
        _releaseShareSources();
      }
      return;
    }
    _photos = photos;
    _kind = _initialKind();
    await _plan();
  }

  /// The photos of the app the dialog was opened on, as it reads them once
  Future<List<_Photo>> _readAssets() async {
    final facts = ref.read(conversionFactsReaderProvider);
    final files = ref.read(conversionAssetFilesProvider);
    final partial = ref.read(conversionPartialSphereReaderProvider);
    final probe = ref.read(conversionFileProbeProvider);
    final photos = <_Photo>[];
    for (final asset in widget.assets) {
      var known = await facts(asset);
      final taken = _offered.any((kind) => conversionSkipOf(asset, known, kind: kind) == null);
      final found = taken ? await files.locate(asset) : null;
      final byFrame = !known.isPanorama && isEquirectFrame(asset.width, asset.height);
      // One taken by its frame for its 3D version, which the scan may not have read yet: its file says what the scan
      // would, a GPano projection or the trailer of a raw Insta360 photo, over the make the server gives
      if (found != null && byFrame) {
        if (await probe(found.source, asset) case final read?) {
          known = known.withFileRead(isPanorama: read.isPanorama, isRaw360: read.raw360);
        }
      }
      // A 360° photo, or one taken by its frame: its GPano crop may leave part of the sphere out
      if (found != null && (known.isPanorama || byFrame)) {
        known = known.withPartialSphere(await partial(found.source));
      }
      photos.add(_Photo(asset, known, found));
    }
    return photos;
  }

  /// The files of a share the dialog was opened on: each photo copied once through the media bridge, its name and its
  /// bytes shown meanwhile, then its facts read from that copy; a video is not copied, the job of its 3D video
  /// downloads it. A photo whose copy fails cannot be reached; once a copy finds no room on this computer, that photo
  /// and the ones after it are skipped with "Disk full", without trying their copies. Null once the dialog closed
  /// meanwhile (Cancel): the copy under way stops.
  Future<List<_Photo>?> _readShareFiles() async {
    final make = ref.read(shareConversionSourceProvider);
    final read = ref.read(shareCopyFactsReaderProvider);
    // A share that takes files has its versions next to their originals (destination.dart); a media server has not
    final folderOf = ref.read(shareFolderOfProvider);
    // The turns the page of a share shows each photo with; none when they cannot be read, as in its viewer
    var rotations = const <String, ViewRotationEntry>{};
    try {
      rotations = ref.read(viewRotationsProvider);
    } catch (error) {
      _log.fine('The turns of the photos of the share are not known: $error');
    }
    final files = widget.shareFiles;
    final photos = <_Photo>[];
    var full = false;
    for (final (index, entry) in files.indexed) {
      if (_closed) {
        return null;
      }
      if (entry.isVideo) {
        // Not copied here: the job of its 3D video downloads it first, and its 3D video goes to a folder of this
        // computer (a 3D video is not written into a share in this version)
        final source = make(entry);
        _shareSources.add(source);
        photos.add(
          _Photo(shareConversionAsset(entry), const ConversionPhotoFacts(), (
            location: ShareOriginal(name: entry.name),
            source: source,
          )),
        );
        continue;
      }
      if (!entry.isImage) {
        photos.add(_Photo(shareConversionAsset(entry), const ConversionPhotoFacts(), null));
        continue;
      }
      if (full) {
        photos.add(
          _Photo(
            shareConversionAsset(entry),
            const ConversionPhotoFacts(),
            null,
            missing: ConversionSkipReason.diskFull,
          ),
        );
        continue;
      }
      final source = make(entry);
      _shareSources.add(source);
      void show(int copied, int? total) {
        if (mounted && !_closed) {
          setState(
            () => _copying = (index: index, count: files.length, name: entry.name, copied: copied, total: total),
          );
        }
      }

      show(0, entry.size);
      try {
        final copy = await source.copy(isCancelled: () => _closed, onProgress: show);
        final turns = viewRotationShareTurnsOf(
          rotations,
          entry.sourceId,
          entry.path,
          size: entry.size,
          modifiedMs: entry.modified?.millisecondsSinceEpoch,
        );
        final known = await read(entry, copy, quarterTurns: turns);
        source.exif = known.exif;
        photos.add(
          _Photo(shareConversionAsset(entry, width: known.width, height: known.height), known.facts, (
            location: ShareOriginal(name: entry.name, folder: folderOf(entry)),
            source: source,
          )),
        );
      } on Object catch (error) {
        if (_closed) {
          return null;
        }
        _log.warning('${entry.name} could not be copied from its share: $error');
        _shareSources.remove(source);
        unawaited(source.release());
        full = error is ConversionException && error.code == ImmersiveErrorCode.diskFull;
        photos.add(
          _Photo(
            shareConversionAsset(entry),
            const ConversionPhotoFacts(),
            null,
            missing: full ? ConversionSkipReason.diskFull : ConversionSkipReason.unreachable,
          ),
        );
      }
    }
    if (mounted && !_closed) {
      setState(() => _copying = null);
    }
    return photos;
  }

  /// The type asked for, then the type chosen last, when this build makes it and it takes a photo of the selection;
  /// else the first that takes one
  ConversionKind _initialKind() {
    final asked = _offered.where((kind) => kind == widget.kind).firstOrNull;
    final kept = _offered.where((kind) => kind.name == _settings.lastType).firstOrNull;
    bool takes(ConversionKind kind) => _photos!.any((photo) => _skipOf(photo, kind) == null);
    return [?asked, ?kept, ..._offered].where(takes).firstOrNull ?? kept ?? _offered.first;
  }

  /// The features the choice needs: those of the type, and those of the 3D version chained after a panorama
  AiChoiceFeatures get _choiceFeatures => (
    feature: aiFeatureOf(_kind),
    chained: _kind == ConversionKind.panoramaFromPhoto && _alsoStereo ? AiFeature.stereoPanorama : null,
  );

  /// Reads the part invented of the panoramas of [candidates], the largest of them, so that the sentence never says
  /// less than a panorama of the selection invents, for the planning [planning]
  Future<void> _readInvented(List<ConversionCandidate> candidates, int planning) async {
    final focal = ref.read(conversionFocalReaderProvider);
    double? most;
    for (final candidate in candidates) {
      if (!candidate.runs) {
        continue;
      }
      int? focal35;
      try {
        focal35 = await focal(candidate.source);
      } catch (error) {
        _log.fine('The focal length of ${candidate.asset.name} is not known: $error');
      }
      final share = panoramaInventedShare(
        width: candidate.asset.width,
        height: candidate.asset.height,
        focal35: focal35,
      );
      most = most == null ? share : math.max(most, share);
    }
    if (most != null && mounted && !_closed && planning == _plannings) {
      setState(() => _invented = (most! * 100).round());
    }
  }

  /// Why [photo] is skipped for a version of [kind], null when it runs. A 3D video of a file of this computer, once the
  /// FFmpeg program read it, its verdict; one of the server or of a share runs, its job downloading it first, and the
  /// engine reads its verdict then.
  ConversionSkipReason? _skipOf(_Photo photo, ConversionKind kind) {
    final known =
        conversionSkipOf(photo.asset, photo.facts, kind: kind) ?? (photo.found == null ? photo.missing : null);
    if (known != null || !kind.isVideo) {
      return known;
    }
    final source = photo.found!.source;
    if (source is DownloadableOriginal) {
      return null;
    }
    if (source is! LocalFileSource) {
      return ConversionSkipReason.videoNotLocal;
    }
    return switch (_videoFacts[source.path]?.checkAs(_as360).skip) {
      final refusal? => videoSkipReason(refusal),
      null => null,
    };
  }

  /// Whether [candidate] is made a 360° 3D video (true) or a flat one (false); null for a 2:1 video with no 360° mark
  /// whose answer is not given yet. A video of the server or of a share, not read before its job, by the app's marks
  /// and its frame
  bool? _sphereOf(ConversionCandidate candidate) {
    final source = candidate.source;
    if (source is LocalFileSource) {
      final facts = _videoFacts[source.path];
      if (facts == null) {
        return candidate.marked360;
      }
      if (facts.check.looksLike360 && _as360 == null) {
        return null;
      }
      return facts.checkAs(_as360).sphere;
    }
    if (candidate.marked360) {
      return true;
    }
    if (_remoteMayBe360(candidate)) {
      return _as360;
    }
    return false;
  }

  /// A video of the server or of a share with no 360° mark of the app whose frame is 2:1, or not known: it may be a
  /// 360° one, its file read only after its download, so the user is asked (never a silent guess)
  bool _remoteMayBe360(ConversionCandidate candidate) {
    final width = candidate.asset.width ?? 0;
    final height = candidate.asset.height ?? 0;
    return !candidate.marked360 && (width <= 0 || height <= 0 || isTwoToOne(width, height));
  }

  /// The videos whose answer, 360° or flat, the user has to give
  bool _asksAs360(ConversionCandidate candidate) {
    final source = candidate.source;
    if (source is LocalFileSource) {
      return _videoFacts[source.path]?.check.looksLike360 ?? false;
    }
    return _remoteMayBe360(candidate);
  }

  /// The eye widths the 360° videos of the selection are offered: those of the smallest one read, all of them when
  /// none was read (videos of the server, their size known only after their download)
  List<int> get _sphereEyeWidths {
    List<int>? offered;
    for (final candidate in _runs) {
      if (_sphereOf(candidate) != true) {
        continue;
      }
      final facts = candidate.source is LocalFileSource
          ? _videoFacts[(candidate.source as LocalFileSource).path]
          : null;
      final video = facts?.check.source;
      final widths = video != null
          ? sphereEyeWidthsFor(video)
          : [
              for (final eye in sphereEyeWidths)
                if ((candidate.asset.width ?? 0) <= 0 || eye <= candidate.asset.width!) eye,
            ];
      if (widths.isNotEmpty && (offered == null || widths.last < offered.last)) {
        offered = widths;
      }
    }
    return offered ?? sphereEyeWidths;
  }

  int get _sphereEyeWidthChosen => sphereDefaultEyeWidthOf(_sphereEyeWidths, _sphereEyeWidth, rate: _sphereRate);

  /// The highest frame rate of the 360° videos read (the grid of their output), null when none was read (videos of
  /// the server, taken as 30 until their download)
  double? get _sphereRate => _videoAccepted
      .where((each) => each.check.sphere)
      .map((each) => each.check.grid?.rate.value)
      .nonNulls
      .fold<double?>(null, (highest, rate) => highest == null || rate > highest ? rate : highest);

  /// What a size of 360° 3D video means for the players, at the frame rate [rate] of the videos
  String _sphereSizeLine(Translations t, int width, double? rate) {
    final fast = rate != null && rate > sphereFastRate;
    if (width > sphereDefaultEyeWidth) {
      return t.ai_immersive_video_sphere_size_large;
    }
    if (width == sphereDefaultEyeWidth) {
      return fast
          ? t.ai_immersive_video_sphere_size_fast_rate(rate: _rateText(rate))
          : t.ai_immersive_video_sphere_size_default;
    }
    return fast && width == sphereFastRateEyeWidth
        ? t.ai_immersive_video_sphere_size_small_fast
        : t.ai_immersive_video_sphere_size_small;
  }

  /// 50, 59.94, 29.97: a frame rate as people read it
  static String _rateText(double rate) {
    final text = rate.toStringAsFixed(2);
    return text.endsWith('.00') ? text.substring(0, text.length - 3) : text.replaceFirst(RegExp(r'0$'), '');
  }

  /// Tests the encoder of this computer at the frame of 2048 x 2048, once, when the size chosen gave AV1
  Future<void> _testSphereSmallEncoder() async {
    final probe = _probe;
    if (probe == null || _sphereSmallTesting || _sphereSmallTested) {
      return;
    }
    _sphereSmallTesting = true;
    VideoEncoder? encoder;
    try {
      final rate = _videoAccepted.map((each) => each.check.grid?.rate).nonNulls.firstOrNull ?? const VideoRate(30, 1);
      encoder = await probe.encoder(sphereFastRateEyeWidth, sphereFastRateEyeWidth, rate);
    } catch (error) {
      _log.warning('The encoders of this computer could not be tested at $sphereFastRateEyeWidth: $error');
    }
    if (mounted && !_closed) {
      setState(() {
        _sphereSmallEncoder = encoder;
        _sphereSmallTested = true;
        _sphereSmallTesting = false;
      });
    }
  }

  /// The name of the MP4 of [candidate]: `<name>_360_3D.mp4` for a 360° one, `<name>_3D_LRF_Full_SBS.mp4` (or Half)
  String _videoNameOf(ConversionCandidate candidate) => _sphereOf(candidate) == true
      ? sphereOutputName(candidate.location!.name)
      : videoOutputName(candidate.location!.name, _videoPacking);

  /// Tests the encoder of this computer at the frame of 360° 3D videos of eyes [width] wide, once per width
  Future<void> _testSphereEncoder(int width) async {
    final probe = _probe;
    if (probe == null || _sphereEncoderTesting == width || _sphereEncoderWidth == width) {
      return;
    }
    _sphereEncoderTesting = width;
    VideoEncoder? encoder;
    VideoEncoder? stopped;
    try {
      final rate = _videoAccepted.map((each) => each.check.grid?.rate).nonNulls.firstOrNull ?? const VideoRate(30, 1);
      encoder = await probe.encoder(width, width, rate);
      stopped = await probe.stoppedBefore(width, width);
    } catch (error) {
      _log.warning('The encoders of this computer could not be tested at $width x $width: $error');
    }
    if (mounted && !_closed && _sphereEncoderTesting == width) {
      setState(() {
        _sphereEncoder = encoder;
        _sphereStopped = stopped == encoder ? null : stopped;
        _sphereEncoderWidth = width;
        _sphereEncoderTesting = null;
      });
    }
  }

  VideoSbsPacking get _videoPacking => _videoHalf ? VideoSbsPacking.half : VideoSbsPacking.full;

  /// The qualities this computer is offered, by its memory as the gate read it (all of them when it is not known)
  List<VideoDepthQuality> _videoQualities(AiGateResult? gate) => switch (gate?.physicalMemory) {
    final memory? => videoQualitiesFor(memory),
    null => VideoDepthQuality.values,
  };

  /// The quality chosen here when this computer is offered it, else the one kept, else Standard
  VideoDepthQuality _videoQualityOf(List<VideoDepthQuality> offered) => switch (_videoQuality) {
    final chosen? when offered.contains(chosen) => chosen,
    _ => videoDefaultQuality(offered, _settings.videoQuality),
  };

  /// Reads each video that runs with the FFmpeg program, once it is there, then plans the selection again without the
  /// videos it refuses, and tests the encoder at the size of the first one. A program that does not start, or any
  /// failure before the videos are read, is said in red with Retry rather than leaving "Reading the videos" or a Convert
  /// off with no word.
  Future<void> _probeVideos() async {
    if (_videoProbeStarted || _photos == null) {
      return;
    }
    _videoProbeStarted = true;
    setState(() {
      _videoReading = true;
      _videoProbeFailed = false;
    });
    try {
      await _readVideos();
    } catch (error, stack) {
      _log.warning('The videos could not be read for a 3D video', error, stack);
      if (mounted && !_closed) {
        setState(() {
          _videoReading = false;
          if (_videoProbed) {
            // Read, but the plan or the encoder test failed: no encoder, said in red with Convert off
            _videoEncoderTested = true;
          } else {
            _videoProbeFailed = true;
          }
        });
      }
    }
  }

  /// Reads the videos again: the probe starts over at the next frame
  void _retryVideoProbe() => setState(() {
    _videoProbeStarted = false;
    _videoProbeFailed = false;
  });

  Future<void> _readVideos() async {
    final probe = await ref.read(videoDialogProbeProvider)();
    if (!mounted || _closed) {
      return;
    }
    if (probe == null) {
      // The gate finds the components, yet the FFmpeg program does not start: a component damaged
      setState(() {
        _videoReading = false;
        _videoProbeFailed = true;
      });
      return;
    }
    _probe = probe;
    for (final candidate in _runs.toList()) {
      final source = candidate.source;
      if (source is! LocalFileSource || _videoFacts.containsKey(source.path)) {
        continue;
      }
      try {
        _videoFacts[source.path] = await probe.read(source.path, marked360: candidate.marked360);
      } catch (error) {
        _log.warning('${candidate.asset.name} could not be read for a 3D video: $error');
        _videoFacts[source.path] = VideoDialogFacts(check: checkVideoSource(null, fileName: candidate.asset.name));
      }
      if (!mounted || _closed) {
        return;
      }
    }
    setState(() {
      _videoReading = false;
      _videoProbed = true;
    });
    if (_kind.isVideo) {
      await _plan();
    }
    await _testFlatEncoder();
  }

  /// Tests the encoder of this computer at the size of Full side by side of the first flat video read, once; a
  /// selection with no flat video read waits (a 2:1 video answered flat later is tested then, from _videoPlan). The 360°
  /// ones are tested at their own size (_testSphereEncoder).
  Future<void> _testFlatEncoder() async {
    final probe = _probe;
    final first = _videoAccepted.where((each) => !each.check.sphere).firstOrNull?.check;
    final video = first?.source;
    final grid = first?.grid;
    if (probe == null || video == null || grid == null || _flatEncoderTesting || _videoEncoderTested) {
      return;
    }
    _flatEncoderTesting = true;
    final eye = videoEyeSize(video);
    VideoEncoder? encoder;
    VideoEncoder? stopped;
    try {
      // At the size of Full side by side, the larger one
      encoder = await probe.encoder(eye.width * 2, eye.height, grid.rate);
      stopped = await probe.stoppedBefore(eye.width * 2, eye.height);
    } catch (error) {
      _log.warning('The encoders of this computer could not be tested: $error');
    }
    _flatEncoderTesting = false;
    if (mounted && !_closed) {
      setState(() {
        _videoEncoder = encoder;
        _flatStopped = stopped == encoder ? null : stopped;
        _flatStoppedFrame = '${eye.width * 2} x ${eye.height}';
        _videoEncoderTested = true;
      });
    }
  }

  /// What the FFmpeg program read of the videos that run, each with its verdict as the user answered for a 2:1 one
  List<({VideoDialogFacts facts, VideoSourceCheck check})> get _videoAccepted => [
    for (final candidate in _runs)
      if (candidate.source case LocalFileSource(:final path))
        if (_videoFacts[path] case final facts?)
          if (facts.checkAs(_as360) case final check when check.accepted) (facts: facts, check: check),
  ];

  /// Reads the free space of the drive of [folder], once per folder
  Future<void> _readVideoFree(String folder) async {
    if (_videoFreeFolder == folder) {
      return;
    }
    _videoFreeFolder = folder;
    final reader = ref.read(aiFreeSpaceProvider);
    if (reader == null) {
      return;
    }
    try {
      final free = await reader(Directory(folder));
      if (mounted && !_closed && _videoFreeFolder == folder) {
        setState(() => _videoFree = free);
      }
    } catch (error) {
      _log.fine('The free space of $folder is not known: $error');
    }
  }

  List<ConversionCandidate> _candidatesFor(ConversionKind kind) => [
    for (final (index, photo) in _photos!.indexed)
      if (_skipOf(photo, kind) case final skip?)
        ConversionCandidate(asset: photo.asset, source: _SkippedSource(photo.asset.name), skip: skip)
      else
        ConversionCandidate(
          asset: photo.asset,
          source: photo.found!.source,
          location: photo.found!.location,
          quarterTurns: photo.facts.quarterTurns,
          serverEdits: photo.facts.serverEdits,
          id: 'photo-$index',
          generated: photo.facts.version?.kind == ImmersiveKind.panorama360,
          byFrame: kind == ConversionKind.stereoPanoramaFromPanorama && !photo.facts.isPanorama,
          marked360: kind.isVideo && photo.facts.isPanorama,
        ),
  ];

  /// Plans the selection for the type chosen: the photos it takes, a destination session for them (the one of the
  /// type before closed, its partial files deleted), its folders checked, then what the user changed in this dialog
  Future<void> _plan() async {
    final planning = ++_plannings;
    final kind = _kind;
    final candidates = _candidatesFor(kind);
    final earlier = _session;
    _session = null;
    if (earlier != null) {
      unawaited(earlier.close());
    }
    setState(() {
      _candidates = candidates;
      _invented = null;
    });
    if (kind == ConversionKind.panoramaFromPhoto) {
      unawaited(_readInvented(candidates, planning));
    }

    // No folder of the library is checked nor written into before the album of the versions is out of the backup
    final guard = ref.read(aiWriteGuardProvider);
    final libraryFolders = {
      for (final candidate in candidates)
        if (candidate.runs)
          if (candidate.location case LibraryOriginal(:final path)) p.dirname(path),
    };
    var libraryReady = true;
    for (final folder in libraryFolders) {
      if (!await guard(folder)) {
        libraryReady = false;
        break;
      }
    }

    final jobs = [
      for (final candidate in candidates)
        if (candidate.runs)
          DestinationJob(
            id: candidate.id!,
            original: candidate.location!,
            kind: kind.output,
            fileName: kind.isVideo ? _videoNameOf(candidate) : null,
          ),
    ];
    final session = jobs.isEmpty
        ? null
        : ref.read(destinationSessionFactoryProvider)(jobs, libraryReady ? _store : _ChosenFolderStore(_store));
    if (!mounted || _closed || planning != _plannings) {
      if (session != null) {
        unawaited(session.close());
      }
      return;
    }
    setState(() {
      _session = session;
      _libraryReady = libraryReady;
      if (!_saveToChosen || !libraryReady) {
        _saveTo = libraryReady ? _settings.destination : AiDestination.folder;
      }
    });
    if (session == null) {
      return;
    }
    await _gesture(() async {
      await session.open();
      if (_saveToChosen) {
        await session.saveTo(_saveTo);
      }
      if (_folderChosen case final folder?) {
        await session.chooseFolder(folder);
      }
      for (final key in _declined) {
        await session.declineNetwork(key);
      }
    });
  }

  /// Another type chosen: the selection planned again for it
  void _choose(ConversionKind kind) {
    if (kind == _kind || _gestures > 0 || _launched || _photos == null) {
      return;
    }
    setState(() => _kind = kind);
    unawaited(_plan());
  }

  /// Runs a gesture of the destination session; Convert waits for it
  Future<void> _gesture(Future<void> Function() gesture) async {
    setState(() => _gestures++);
    try {
      await gesture();
    } catch (error, stack) {
      _log.warning('A gesture of the conversion dialog failed', error, stack);
    } finally {
      if (mounted) {
        setState(() => _gestures--);
      }
    }
  }

  Future<void> _changeFolder() async {
    final session = _session;
    if (session == null) {
      return;
    }
    final String? picked;
    try {
      picked = await filePickers.folder(confirmButtonText: context.t.ai_immersive_save_to);
    } on Exception catch (error) {
      _log.warning('The folder dialog failed: $error');
      return;
    }
    if (picked != null && mounted) {
      _folderChosen = picked;
      await _gesture(() => session.chooseFolder(picked!));
    }
  }

  Future<void> _setSaveTo(AiDestination destination) async {
    final session = _session;
    if (session == null || destination == _saveTo) {
      return;
    }
    setState(() {
      _saveTo = destination;
      _saveToChosen = true;
    });
    await _gesture(() => session.saveTo(destination));
  }

  /// Whether every photo that runs has a folder that may receive its version
  bool _ready(DestinationSession session) {
    if (session.pendingConsents.isNotEmpty) {
      return false;
    }
    for (final candidate in _runs) {
      final check = session.checkOf(candidate.id!);
      if (check == null || !check.accepted) {
        return false;
      }
    }
    return true;
  }

  Future<void> _convert(DestinationSession session) async {
    if (_launched || _asking) {
      return;
    }
    final kind = _kind;
    // A generation keeps the graphics card busy for minutes: on battery, asked first (design-final 2026-10-27, 4.7.5)
    if (kind.lane == ConversionLane.gpu && ref.read(aiPowerProbeProvider).onBattery() == true) {
      setState(() => _asking = true);
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('ai_conversion_battery'),
          content: Text(context.t.ai_immersive_battery_confirm),
          actions: [
            TextButton(
              key: const Key('ai_conversion_battery_cancel'),
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(context.t.cancel),
            ),
            FilledButton(
              key: const Key('ai_conversion_battery_go'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(context.t.ai_immersive_convert),
            ),
          ],
        ),
      );
      if (!mounted || _closed) {
        return;
      }
      setState(() => _asking = false);
      if (go != true || _launched) {
        return;
      }
    }
    _launched = true;
    if (kind.isVideo) {
      await _convertVideos(session);
      return;
    }
    final alsoStereo = kind == ConversionKind.panoramaFromPhoto && _alsoStereo;
    final candidates = _candidates!;
    final settings = await _store.read();
    final requests = <ConversionRequest>[];
    for (final candidate in candidates) {
      final plan = candidate.runs ? session.destinations[candidate.id] : null;
      // A version next to its original on a share is made here first, in a folder of its own, then put there
      var folder = plan?.folder;
      if (plan?.share != null) {
        try {
          folder = await ref.read(shareStagingFolderProvider)();
        } catch (error) {
          _log.warning('No folder to make the version of ${candidate.asset.name} in: $error');
          folder = null;
        }
      }
      requests.add(
        plan == null || folder == null
            ? ConversionRequest(source: candidate.source, skip: candidate.skip ?? ConversionSkipReason.unreachable)
            : ConversionRequest(
                source: candidate.source,
                target: ConversionTarget(
                  folder: folder,
                  fileName: versionTargetName(kind.output, candidate.location!.name),
                ),
                quarterTurns: candidate.quarterTurns,
              ),
      );
    }
    // The version of the app goes into each file
    await ref.read(aiAppVersionProvider.future);
    final output = ref.read(safeWriterOutputProvider);
    final ids = ref
        .read(conversionQueueProvider.notifier)
        .add(
          requests,
          kind: kind,
          existing: _existing,
          whenExists: settings.whenExists,
          alsoStereo: alsoStereo,
          reliefStrength: _strength,
        );
    // The copies of the photos of a share go with their jobs; those of the photos skipped go now
    _releaseShareSources(
      kept: {
        for (final request in requests)
          if (request.skip == null) request.source,
      },
    );
    final infos = <String, ConversionJobInfo>{};
    final shared = <String, ShareVersionTarget>{};
    final queue = ref.read(conversionQueueProvider);
    final requestOf = requestIndexOfJobs(ids, queue);
    for (final (index, id) in ids.indexed) {
      final candidate = candidates[requestOf[index]];
      final plan = candidate.id == null ? null : session.destinations[candidate.id];
      if (plan?.share case final folder?) {
        shared[id] = ShareVersionTarget(
          folder: folder,
          fallbackFolder: session.chosenFolder,
          fallbackIsNetwork: session.chosenFolderIsNetwork,
          skipWhenTaken: settings.whenExists == AiWhenExists.skip,
          withGlb: kind == ConversionKind.sceneFromPhoto && settings.exportGlb,
        );
      }
      // The partial file of the check goes to the job of the photo, never to a version chained after it
      final chained = queue.byId(id)?.parentId != null;
      final part = candidate.id == null || chained ? null : session.takePart(candidate.id!);
      if (part != null) {
        output.adopt(id, part);
      }
      infos[id] = ConversionJobInfo(
        // A photo of a share is no photo of the app: its row shows no thumbnail of the timeline
        asset: candidate.location is ShareOriginal ? null : candidate.asset,
        isNetwork: plan?.isNetwork ?? false,
        serverEdits: candidate.serverEdits,
        generatedSource: candidate.generated,
      );
    }
    ref.read(conversionJobInfoProvider.notifier).addAll(infos);
    ref.read(sharePublisherProvider.notifier).follow(shared);
    if (kind == ConversionKind.sceneFromPhoto && settings.exportGlb) {
      ref.read(sceneGlbCopiesProvider.notifier).follow(ids);
    }
    widget.onQueued?.call(ids);
    _close();
    final skipExisting = _existing == ExistingVersionChoice.skip;
    final stereoKept = kind == ConversionKind.panoramaFromPhoto ? _alsoStereo : settings.alsoStereoPanorama;
    final strengthKept = kind == ConversionKind.sbsFromPhoto ? _strength : settings.reliefStrength;
    // A type the user did not choose (kindOnly) is not kept as the one chosen last
    final typeKept = widget.kindOnly ? settings.lastType : kind.name;
    if (settings.skipExisting != skipExisting ||
        settings.lastType != typeKept ||
        settings.alsoStereoPanorama != stereoKept ||
        settings.reliefStrength != strengthKept) {
      unawaited(
        _store.update(
          (kept) => kept.copyWith(
            skipExisting: skipExisting,
            lastType: () => typeKept,
            alsoStereoPanorama: stereoKept,
            reliefStrength: strengthKept,
          ),
        ),
      );
    }
    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  /// Convert of 3D videos: each video that runs to the queue, in the folder its plan says, its own work folder beside
  /// its MP4; the settings of the videos kept for the next dialog
  Future<void> _convertVideos(DestinationSession session) async {
    final candidates = _candidates!;
    final quality = _videoQualityOf(
      _videoQualities(ref.read(aiGateResultForProvider(AiFeature.stereoVideo)).valueOrNull),
    );
    final packing = _videoPacking;
    final sphereWidth = _sphereEyeWidthChosen;
    final requests = <ConversionRequest>[];
    final spheres = <bool>[];
    for (final candidate in candidates) {
      final plan = candidate.runs ? session.destinations[candidate.id] : null;
      // A folder of a share is not written into by a 3D video in this version
      final folder = plan == null || plan.share != null ? null : plan.folder;
      final sphere = candidate.runs && _sphereOf(candidate) == true;
      spheres.add(sphere);
      requests.add(
        folder == null
            ? ConversionRequest(source: candidate.source, skip: candidate.skip ?? ConversionSkipReason.unreachable)
            : ConversionRequest(
                source: candidate.source,
                target: ConversionTarget(folder: folder, fileName: _videoNameOf(candidate)),
              ),
      );
    }
    await ref.read(aiAppVersionProvider.future);
    final now = DateTime.now();
    final ids = ref
        .read(conversionQueueProvider.notifier)
        .addVideos(
          requests,
          settingsOf: (index) {
            final id = newVideoRecordId(now, index);
            return VideoJobSettings(
              recordId: id,
              workFolder: videoWorkFolderIn(requests[index].target!.folder, id),
              quality: quality,
              strength: _videoStrength,
              packing: packing,
              sphereEyeWidth: spheres[index] ? sphereWidth : null,
            );
          },
        );
    ref.read(conversionJobInfoProvider.notifier).addAll({
      for (final (index, id) in ids.indexed)
        id: ConversionJobInfo(
          asset: candidates[index].asset,
          isNetwork: session.destinations[candidates[index].id]?.isNetwork ?? false,
        ),
    });
    _close();
    unawaited(
      _store.update(
        (kept) => kept.copyWith(
          lastType: () => ConversionKind.stereoVideo.name,
          videoQuality: quality.name,
          videoReliefStrength: _videoStrength,
          videoHalfSbs: _videoHalf,
        ),
      ),
    );
    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final kind = _kind;
    final choice = _choiceFeatures;
    final feature = choice.feature;
    final features = [feature, ?choice.chained];
    final gates = [for (final each in features) ref.watch(aiGateResultForProvider(each))];
    final gate = gates.first;
    final candidates = _candidates;
    final session = _session;
    final found = gate.valueOrNull;
    final results = [for (final each in gates) each.valueOrNull];
    // The refusal of the type, else that of the 3D version chained after it
    final refusal = results.where(aiGateRefuses).firstOrNull;
    final refused = refusal != null;
    final known = results.every((result) => result != null);
    final available = known && results.every((result) => result!.isAvailable);
    final missing = known && !available && !refused;
    // The components being moved read as missing until the copy ends: nothing to download, Convert waits
    final moving = ref.read(aiComponentsServiceProvider).isMoving;
    final busy = _gestures > 0 || candidates == null || _asking;
    final video = kind.isVideo ? _videoPlan(t, found, session) : null;
    if (kind.isVideo && available && !_videoProbeStarted && candidates != null) {
      // The FFmpeg program is there (installed with Download, or before): each video is read once
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closed) {
          unawaited(_probeVideos());
        }
      });
    }
    final canConvert =
        !busy && !moving && available && session != null && _ready(session) && (video == null || video.ready);
    final count = _count;
    // Each type with the refusal of its gate, when it refuses
    final refusals = {
      for (final offered in _offered)
        offered: switch (ref.watch(aiGateResultForProvider(aiFeatureOf(offered))).valueOrNull) {
          final result? when aiGateRefuses(result) => aiGateReasonText(t, result),
          _ => null,
        },
    };
    final time = _runs.isEmpty || kind.isVideo ? null : conversionTimeText(t, kind, AiTimings(_settings.timings));

    return AlertDialog(
      key: const Key('ai_conversion_dialog'),
      title: Text(count > 1 ? t.ai_immersive_make_3d_count(count: count) : t.ai_immersive_make_3d),
      content: SizedBox(
        width: 520,
        child: DialogScrollArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_offered.length > 1) ...[_typeChoice(t, refusals), const SizedBox(height: 8)],
              Text(
                conversionKindHonesty(t, kind, generated: _runs.any((candidate) => candidate.generated)),
                key: const Key('ai_conversion_honesty'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              if (kind == ConversionKind.panoramaFromPhoto && _invented != null)
                ConversionNote(
                  key: const Key('ai_conversion_invented'),
                  text: t.ai_immersive_invented_share(percent: _invented!),
                ),
              const SizedBox(height: 4),
              Text(t.ai_immersive_no_guarantee, style: Theme.of(context).textTheme.bodySmall),
              if (video != null) ...video.choices,
              if (kind == ConversionKind.sbsFromPhoto) ...[
                const SizedBox(height: 12),
                ReliefStrengthChoice(
                  key: const Key('ai_conversion_relief_strength'),
                  value: _strength,
                  onChanged: busy || _launched ? null : (strength) => setState(() => _strength = strength),
                ),
                const SizedBox(height: 4),
              ],
              if (time != null) ConversionNote(key: const Key('ai_conversion_time'), text: time),
              if (kind.lane == ConversionLane.gpu)
                ConversionNote(key: const Key('ai_conversion_gpu_busy'), text: t.ai_immersive_gpu_busy_warning),
              if (kind == ConversionKind.panoramaFromPhoto)
                CheckboxListTile(
                  key: const Key('ai_conversion_also_stereo'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _alsoStereo,
                  title: Text(t.ai_immersive_also_stereo),
                  onChanged: busy || _launched ? null : (on) => setState(() => _alsoStereo = on ?? false),
                ),
              const SizedBox(height: 12),
              if (_copying case final copying?)
                ShareCopyLine(key: const Key('ai_conversion_share_copy'), copying: copying)
              else if (gates.any((each) => each.isLoading) || candidates == null)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (refusal != null)
                ConversionNote(
                  key: const Key('ai_conversion_refused'),
                  text: aiGateReasonText(t, refusal),
                  error: true,
                ),
              if (moving)
                ConversionNote(key: const Key('ai_conversion_moving'), text: t.ai_immersive_components_moving)
              else if (missing && found?.platform != null)
                Card(
                  key: const Key('ai_conversion_install'),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AiInstallPanel(
                          // Another type, other components: the panel reads what is missing again
                          key: ValueKey('ai_conversion_install_${features.map((each) => each.name).join('_')}'),
                          components: _componentsOf(found!.platform!, features, results),
                          onInstalled: () {
                            for (final each in features) {
                              ref.invalidate(aiGateResultForProvider(each));
                            }
                            // The videos are read once the FFmpeg program is there
                            _videoProbeStarted = false;
                          },
                        ),
                        ConversionInstallSpace(choice: choice),
                      ],
                    ),
                  ),
                ),
              if (candidates != null && !refused) ...[
                if (video != null) ...video.facts,
                if (session != null) ..._destination(t, session),
                if (video?.fileName case final name?)
                  ConversionNote(
                    key: const Key('ai_conversion_video_file'),
                    text: t.ai_immersive_video_file_name(name: name),
                  ),
                if (session != null && !kind.isVideo) ..._existingChoice(t, kind),
                if (_runs.any((candidate) => candidate.quarterTurns != 0))
                  ConversionNote(key: const Key('ai_conversion_rotation'), text: t.ai_immersive_rotation_applied),
                if (_runs.any((candidate) => candidate.serverEdits))
                  ConversionNote(
                    key: const Key('ai_conversion_server_edits'),
                    text: t.ai_immersive_server_edits_ignored,
                  ),
                _PlanList(candidates: candidates, kindName: conversionKindName(t, kind), video: kind.isVideo),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('ai_conversion_cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(t.cancel),
        ),
        FilledButton(
          key: const Key('ai_conversion_convert'),
          onPressed: canConvert ? () => unawaited(_convert(session)) : null,
          child: Text(t.ai_immersive_convert),
        ),
      ],
    );
  }

  /// What the dialog shows of a 3D video: its choices (the experimental line, Quality, Strength, Full or Half), what the
  /// FFmpeg program read of the videos (the notes of their plan, the encoder, the time, the memory, the free space),
  /// the name of the MP4 of a single video, and whether Convert may run (each video read, an encoder found, room on
  /// the drive)
  ({List<Widget> choices, List<Widget> facts, String? fileName, bool ready}) _videoPlan(
    Translations t,
    AiGateResult? gate,
    DestinationSession? session,
  ) {
    final busy = _gestures > 0 || _launched || _photos == null;
    final offered = _videoQualities(gate);
    final quality = _videoQualityOf(offered);
    final title = Theme.of(context).textTheme.titleSmall;
    final runs = _runs.toList();
    final asking = runs.where(_asksAs360).toList();
    final spheres = [
      for (final candidate in runs)
        if (_sphereOf(candidate) == true) candidate,
    ];
    final flats = runs.where((candidate) => _sphereOf(candidate) != true).toList();
    final sphereWidths = _sphereEyeWidths;
    final sphereWidth = _sphereEyeWidthChosen;
    final choices = <Widget>[
      ConversionNote(key: const Key('ai_conversion_video_experimental'), text: t.ai_immersive_video_experimental),
      const SizedBox(height: 8),
      // A 2:1 frame with no 360° mark: asked, never guessed
      if (asking.isNotEmpty) ...[
        ConversionNote(
          key: const Key('ai_conversion_video_looks_360'),
          // A video of the server or of a share is asked before its file is read: only its frame, if that
          text: switch ((asking.length, asking.any((candidate) => candidate.source is! LocalFileSource))) {
            (1, false) => t.ai_immersive_video_looks_360(name: asking.single.asset.name),
            (1, true) => t.ai_immersive_video_may_be_360(name: asking.single.asset.name),
            (_, false) => t.ai_immersive_video_looks_360_many(count: asking.length),
            (_, true) => t.ai_immersive_video_may_be_360_many(count: asking.length),
          },
          error: _as360 == null,
        ),
        RadioGroup<bool>(
          groupValue: _as360,
          onChanged: (value) {
            if (value != null && value != _as360 && !busy) {
              setState(() => _as360 = value);
              // The verdict, the name and the destination of each such video change with it
              unawaited(_plan());
            }
          },
          child: Column(
            children: [
              for (final (sphere, label) in [
                (true, t.ai_immersive_video_as_360),
                (false, t.ai_immersive_video_as_flat),
              ])
                RadioListTile<bool>(
                  key: Key('ai_conversion_video_as_${sphere ? '360' : 'flat'}'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: sphere,
                  enabled: !busy,
                  title: Text(label),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
      ],
      Text(t.ai_immersive_video_quality, style: title),
      Text(t.ai_immersive_video_quality_subtitle, style: Theme.of(context).textTheme.bodySmall),
      RadioGroup<VideoDepthQuality>(
        groupValue: quality,
        onChanged: (value) {
          if (value != null && !busy) {
            setState(() => _videoQuality = value);
          }
        },
        child: Column(
          children: [
            for (final each in VideoDepthQuality.values)
              RadioListTile<VideoDepthQuality>(
                key: Key('ai_conversion_video_quality_${each.name}'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: each,
                enabled: offered.contains(each) && !busy,
                title: Text('${videoQualityText(t, each)} (${each.shortSide})'),
                subtitle: each == VideoDepthQuality.fine && !offered.contains(each)
                    ? Text(t.ai_immersive_video_quality_needs_memory)
                    : null,
              ),
          ],
        ),
      ),
      const SizedBox(height: 4),
      ReliefStrengthChoice(
        key: const Key('ai_conversion_video_strength'),
        value: _videoStrength,
        onChanged: busy ? null : (strength) => setState(() => _videoStrength = strength),
      ),
      if (spheres.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(t.ai_immersive_video_sphere_title, style: title),
        Text(t.ai_immersive_video_sphere_line, style: Theme.of(context).textTheme.bodySmall),
        RadioGroup<int>(
          groupValue: sphereWidth,
          onChanged: (value) {
            if (value != null && value != sphereWidth && !busy) {
              setState(() => _sphereEyeWidth = value);
            }
          },
          child: Column(
            children: [
              for (final width in sphereWidths)
                RadioListTile<int>(
                  key: Key('ai_conversion_video_sphere_$width'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: width,
                  enabled: !busy,
                  title: Text(
                    t.ai_immersive_video_sphere_size(frame: '$width x $width', eye: '$width x ${width ~/ 2}'),
                  ),
                  subtitle: Text(_sphereSizeLine(t, width, _sphereRate)),
                ),
            ],
          ),
        ),
      ],
      if (flats.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(t.ai_immersive_video_output, style: title),
        RadioGroup<bool>(
          groupValue: _videoHalf,
          onChanged: (half) {
            if (half != null && half != _videoHalf && !busy) {
              setState(() => _videoHalf = half);
              // The name of each MP4 changes with it
              unawaited(_plan());
            }
          },
          child: Column(
            children: [
              for (final (half, label) in [
                (false, t.ai_immersive_video_packing_full),
                (true, t.ai_immersive_video_packing_half),
              ])
                RadioListTile<bool>(
                  key: Key('ai_conversion_video_packing_${half ? 'half' : 'full'}'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: half,
                  enabled: !busy,
                  title: Text(label),
                ),
            ],
          ),
        ),
      ],
    ];
    final facts = <Widget>[];
    var ready = runs.isNotEmpty && (asking.isEmpty || _as360 != null);
    if (!_videoProbed) {
      ready = false;
      if (_videoReading) {
        facts.add(ConversionNote(key: const Key('ai_conversion_video_reading'), text: t.ai_immersive_video_checking));
      } else if (_videoProbeFailed) {
        facts.addAll([
          ConversionNote(
            key: const Key('ai_conversion_video_probe_failed'),
            text: t.ai_immersive_video_probe_failed,
            error: true,
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const Key('ai_conversion_video_probe_retry'),
              onPressed: busy ? null : _retryVideoProbe,
              child: Text(t.ai_immersive_retry),
            ),
          ),
        ]);
      } else if (gate != null && !gate.isAvailable && !aiGateRefuses(gate)) {
        facts.add(
          ConversionNote(
            key: const Key('ai_conversion_video_after_install'),
            text: t.ai_immersive_video_checked_after_install,
          ),
        );
      }
    } else if (runs.isNotEmpty) {
      final accepted = _videoAccepted;
      // Downloaded by their job first: read by the FFmpeg program then, their encoder tested by the engine
      if (runs.any((candidate) => candidate.source is DownloadableOriginal)) {
        facts.add(
          ConversionNote(key: const Key('ai_conversion_video_download'), text: t.ai_immersive_video_download_first),
        );
      }
      // What the jobs do to the videos, each line once
      final notes = {for (final each in accepted) ...each.check.notes};
      final oneSound = accepted.any((each) => each.check.audio.length == 1);
      for (final note in VideoPlanNote.values) {
        if (notes.contains(note)) {
          facts.add(
            ConversionNote(key: Key('ai_conversion_video_note_${note.name}'), text: videoPlanNoteText(t, note)),
          );
        }
      }
      if (oneSound && !notes.contains(VideoPlanNote.allAudioKept)) {
        facts.add(
          ConversionNote(key: const Key('ai_conversion_video_note_sound'), text: t.ai_immersive_video_note_audio_one),
        );
      }
      // The 360° ones: each eye made at most at the size chosen, the encoder tested at that frame
      // A video of the server or of a share by the width the server gives, its file read after its download
      final largest = [
        ...accepted.where((each) => each.check.sphere).map((each) => each.check.source?.displayWidth ?? 0),
        for (final candidate in spheres)
          if (candidate.source is! LocalFileSource) candidate.asset.width ?? 0,
      ].fold(0, math.max);
      if (largest > sphereWidth) {
        facts.add(
          ConversionNote(
            key: const Key('ai_conversion_video_sphere_downscaled'),
            text: t.ai_immersive_video_sphere_downscaled(source: '$largest', eye: '$sphereWidth'),
          ),
        );
      }
      if (spheres.isNotEmpty) {
        final size = '$sphereWidth x $sphereWidth';
        if (_sphereEncoderWidth != sphereWidth) {
          ready = false;
          if (_sphereEncoderTesting != sphereWidth) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && !_closed) {
                unawaited(_testSphereEncoder(sphereWidth));
              }
            });
          }
          facts.add(
            ConversionNote(
              key: const Key('ai_conversion_video_sphere_encoder'),
              text: t.ai_immersive_video_encoder_testing,
            ),
          );
        } else {
          final encoder = _sphereEncoder;
          if (encoder == null) {
            ready = false;
          }
          facts.add(
            ConversionNote(
              key: const Key('ai_conversion_video_sphere_encoder'),
              text: switch (encoder) {
                null => t.ai_immersive_video_sphere_encoder_none(frame: size),
                VideoEncoder.svtAv1 => t.ai_immersive_video_sphere_encoder_av1(frame: size),
                _ => t.ai_immersive_video_sphere_encoder_h264(frame: size),
              },
              error: encoder == null,
            ),
          );
          if (_sphereStopped case final stopped?) {
            facts.add(
              ConversionNote(
                key: const Key('ai_conversion_video_sphere_encoder_stopped'),
                text: t.ai_immersive_video_encoder_stopped_before(encoder: videoEncoderName(stopped), frame: size),
              ),
            );
          }
          // AV1 at a large frame (an H.264 encoder that stops at 4096 x 2304 or 4096 x 2160): 2048 x 2048 may keep
          // H.264, which the Quest 2 and phones play; tested once and said when it does
          if (encoder == VideoEncoder.svtAv1 &&
              sphereWidth > sphereFastRateEyeWidth &&
              sphereWidths.contains(sphereFastRateEyeWidth)) {
            if (!_sphereSmallTested) {
              if (!_sphereSmallTesting) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && !_closed) {
                    unawaited(_testSphereSmallEncoder());
                  }
                });
              }
            } else if (_sphereSmallEncoder case final small? when small != VideoEncoder.svtAv1) {
              facts.add(
                ConversionNote(
                  key: const Key('ai_conversion_video_sphere_smaller_h264'),
                  text: t.ai_immersive_video_sphere_av1_smaller(
                    frame: '$sphereFastRateEyeWidth x $sphereFastRateEyeWidth',
                  ),
                ),
              );
            }
          }
        }
      }
      final flatAccepted = accepted.where((each) => !each.check.sphere).toList();
      if (flatAccepted.isNotEmpty && !_videoEncoderTested && !_flatEncoderTesting) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_closed) {
            unawaited(_testFlatEncoder());
          }
        });
      }
      // Only videos to download: nothing read here yet, nothing to test before their job
      if (flatAccepted.isNotEmpty && !_videoEncoderTested) {
        ready = false;
        facts.add(
          ConversionNote(key: const Key('ai_conversion_video_encoder'), text: t.ai_immersive_video_encoder_testing),
        );
      } else if (flatAccepted.isNotEmpty) {
        final encoder = _videoEncoder;
        if (encoder == null) {
          ready = false;
        }
        facts.add(
          ConversionNote(
            key: const Key('ai_conversion_video_encoder'),
            text: switch (encoder) {
              null => t.ai_immersive_video_encoder_none,
              VideoEncoder.svtAv1 => t.ai_immersive_video_encoder_av1,
              _ => t.ai_immersive_video_encoder_h264,
            },
            error: encoder == null,
          ),
        );
        if ((_flatStopped, _flatStoppedFrame) case (final stopped?, final frame?)) {
          facts.add(
            ConversionNote(
              key: const Key('ai_conversion_video_encoder_stopped'),
              text: t.ai_immersive_video_encoder_stopped_before(encoder: videoEncoderName(stopped), frame: frame),
            ),
          );
        }
      }
      // The time of the work, the memory and the disk, over every video
      var low = Duration.zero;
      var high = Duration.zero;
      var disk = 0;
      final av1 = _videoEncoder == VideoEncoder.svtAv1;
      var memory = 0;
      for (final (facts: read, :check) in accepted) {
        final source = check.source;
        if (source == null) {
          continue;
        }
        if (check.sphere) {
          final range = videoTimeRange(
            frames: read.frames ?? 0,
            quality: quality,
            logicalProcessors: gate?.processors ?? Platform.numberOfProcessors,
            keptMillisPerFrame: _settings.videoFrameMillis[videoPaceKey(quality, sphereEyeWidth: sphereWidth)],
            sphereEyeWidth: sphereWidth,
          );
          low += range.low;
          high += range.high;
          disk += videoDiskNeed(
            durationSeconds: read.durationSeconds ?? 0,
            av1: _sphereEncoder == VideoEncoder.svtAv1,
            half: false,
            modelWidth: quality.shortSide,
            modelHeight: quality.shortSide,
            outWidth: sphereWidth,
            outHeight: sphereWidth,
            stateBytes: sphereStateBytes(quality),
            sphere: true,
          );
          memory = math.max(memory, sphereJobMemoryBytes(quality, sphereWidth));
          continue;
        }
        memory = math.max(memory, quality.jobMemoryBytes);
        final eye = videoEyeSize(source);
        final model = videoModelSize(eye.width, eye.height, quality);
        final range = videoTimeRange(
          frames: read.frames ?? 0,
          quality: quality,
          logicalProcessors: gate?.processors ?? Platform.numberOfProcessors,
          keptMillisPerFrame: _settings.videoFrameMillis[quality.name],
        );
        low += range.low;
        high += range.high;
        disk += videoDiskNeed(
          durationSeconds: read.durationSeconds ?? 0,
          av1: av1,
          half: _videoHalf,
          modelWidth: model.width,
          modelHeight: model.height,
          outWidth: _videoHalf ? eye.width : eye.width * 2,
          outHeight: eye.height,
        );
      }
      if (high > Duration.zero) {
        facts.add(
          ConversionNote(
            key: const Key('ai_conversion_video_time'),
            text: t.ai_immersive_video_time_guess(low: videoDurationText(t, low), high: videoDurationText(t, high)),
          ),
        );
      }
      facts.add(
        ConversionNote(
          key: const Key('ai_conversion_video_memory'),
          text: t.ai_immersive_video_memory(space: formatBytes(memory > 0 ? memory : quality.jobMemoryBytes)),
        ),
      );
      if (disk > 0) {
        facts.add(
          ConversionNote(
            key: const Key('ai_conversion_video_disk'),
            text: t.ai_immersive_video_disk(space: formatBytes(disk)),
          ),
        );
      }
      final folder = session == null || runs.isEmpty ? null : session.destinations[runs.first.id]?.folder;
      if (folder != null && _videoFreeFolder != folder) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_closed) {
            unawaited(_readVideoFree(folder));
          }
        });
      }
      final free = _videoFree?.free;
      if (free != null && folder == _videoFreeFolder && free < disk) {
        ready = false;
        facts.add(
          ConversionNote(
            key: const Key('ai_conversion_video_disk_short'),
            text: t.ai_immersive_video_disk_short(free: formatBytes(free), space: formatBytes(disk)),
            error: true,
          ),
        );
      }
    }
    final single = runs.length == 1 ? runs.first.location : null;
    return (choices: choices, facts: facts, fileName: single == null ? null : _videoNameOf(runs.first), ready: ready);
  }

  /// The components of [features] on [platform], each once, those of a panorama in the variant its card takes (the
  /// gate of each feature in [results])
  static List<AiComponent> _componentsOf(AiPlatform platform, List<AiFeature> features, List<AiGateResult?> results) {
    final components = <AiComponent>[];
    for (final (index, feature) in features.indexed) {
      for (final component in aiComponentsFor(
        platform,
        feature: feature,
        graphicsMemory: results[index]?.graphicsMemory,
      )) {
        if (!components.any((other) => other.id == component.id)) {
          components.add(component);
        }
      }
    }
    return components;
  }

  /// The types this build makes, each greyed with its reason when the gate refuses it
  Widget _typeChoice(Translations t, Map<ConversionKind, String?> refusals) => RadioGroup<ConversionKind>(
    key: const Key('ai_conversion_types'),
    groupValue: _kind,
    onChanged: (kind) {
      if (kind != null) {
        _choose(kind);
      }
    },
    child: Column(
      children: [
        for (final offered in _offered)
          RadioListTile<ConversionKind>(
            key: Key('ai_conversion_type_${offered.name}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: offered,
            enabled: refusals[offered] == null && _gestures == 0 && _photos != null,
            title: Text(conversionKindName(t, offered)),
            subtitle: refusals[offered] == null ? null : Text(refusals[offered]!),
          ),
      ],
    ),
  );

  List<Widget> _destination(Translations t, DestinationSession session) {
    final plans = session.destinations;
    // The folders the 3D photos go to, each with the reason it is not next to the original and its check
    final groups = <String, ({int count, String? reason, ProbeResult? check, bool shareHint, bool cloud})>{};
    for (final candidate in _runs) {
      final plan = plans[candidate.id];
      if (plan == null || plan.waitsForConsent) {
        continue;
      }
      final reason = destinationReasonText(t, plan.reason, message: plan.message);
      final earlier = groups[plan.folder];
      groups[plan.folder] = (
        count: (earlier?.count ?? 0) + 1,
        reason: earlier?.reason ?? reason,
        check: session.checkOf(candidate.id!),
        shareHint: (earlier?.shareHint ?? false) || plan.shareHint,
        cloud: (earlier?.cloud ?? false) || plan.cloudDownload,
      );
    }
    final hasLibraryOrOpened = _runs.any(
      (candidate) => switch (candidate.location) {
        LibraryOriginal() || OpenedOriginal() => true,
        // A share that takes files
        ShareOriginal(:final folder) => folder != null,
        _ => false,
      },
    );
    return [
      Text(t.ai_immersive_save_to, style: Theme.of(context).textTheme.titleSmall),
      if (hasLibraryOrOpened)
        RadioGroup<AiDestination>(
          groupValue: _saveTo,
          onChanged: (value) {
            if (value != null && _gestures == 0) {
              unawaited(_setSaveTo(value));
            }
          },
          child: Column(
            children: [
              RadioListTile<AiDestination>(
                key: const Key('ai_conversion_next_to_original'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: AiDestination.nextToOriginal,
                enabled: _libraryReady,
                title: Text(t.ai_immersive_next_to_original),
              ),
              RadioListTile<AiDestination>(
                key: const Key('ai_conversion_chosen_folder'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: AiDestination.folder,
                title: Text(t.ai_immersive_chosen_folder),
              ),
            ],
          ),
        ),
      if (!_libraryReady)
        ConversionNote(key: const Key('ai_conversion_library_not_ready'), text: t.ai_immersive_library_not_ready),
      for (final MapEntry(key: folder, value: group) in groups.entries)
        ConversionFolderLine(
          key: ValueKey('ai_conversion_folder_$folder'),
          folder: folder,
          count: _runs.length > 1 ? group.count : null,
          reason: group.reason,
          check: group.check,
          onChange: _gestures == 0 && plans.values.any((plan) => plan.kind == DestinationKind.chosenFolder)
              ? () => unawaited(_changeFolder())
              : null,
          shareHint: group.shareHint,
          cloud: group.cloud,
        ),
      for (final MapEntry(key: key, value: folder) in session.pendingConsents.entries)
        ConversionNetworkQuestion(
          key: ValueKey('ai_conversion_network_$key'),
          folder: folder,
          onYes: _gestures == 0 ? () => unawaited(_gesture(() => session.allowNetwork(key))) : null,
          onNo: _gestures == 0
              ? () {
                  _declined.add(key);
                  unawaited(_gesture(() => session.declineNetwork(key)));
                }
              : null,
        ),
      const SizedBox(height: 8),
    ];
  }

  /// "If a 3D version exists" for a 3D photo, as in phase 1; "If a version exists" for the other types, each looked up
  /// by its own kind
  List<Widget> _existingChoice(Translations t, ConversionKind kind) => [
    Text(
      kind == ConversionKind.sbsFromPhoto ? t.ai_immersive_existing : t.ai_immersive_existing_version,
      style: Theme.of(context).textTheme.titleSmall,
    ),
    RadioGroup<ExistingVersionChoice>(
      groupValue: _existing,
      onChanged: (value) {
        if (value != null) {
          setState(() => _existing = value);
        }
      },
      child: Column(
        children: [
          for (final (choice, label) in [
            (
              ExistingVersionChoice.skip,
              kind == ConversionKind.sbsFromPhoto ? t.ai_immersive_existing_skip : t.ai_immersive_existing_skip_version,
            ),
            (ExistingVersionChoice.newVersion, t.ai_immersive_existing_new),
            (ExistingVersionChoice.replace, t.ai_immersive_existing_replace),
          ])
            RadioListTile<ExistingVersionChoice>(
              key: Key('ai_conversion_existing_${choice.name}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: choice,
              title: Text(label),
            ),
        ],
      ),
    ),
  ];
}

/// The settings of desktop_ai.json with "A folder of my choice" while the folders of the library may not be written
/// into: what is written stays what the user chose
class _ChosenFolderStore extends DesktopAiSettingsStore {
  _ChosenFolderStore(this._inner);

  final DesktopAiSettingsStore _inner;

  DesktopAiSettings _chosen(DesktopAiSettings settings) => settings.copyWith(destination: AiDestination.folder);

  @override
  Future<DesktopAiSettings> read() async => _chosen(await _inner.read());

  @override
  Future<void> write(DesktopAiSettings settings) => _inner.write(settings);

  @override
  Future<DesktopAiSettings> update(DesktopAiSettings Function(DesktopAiSettings settings) change) async =>
      _chosen(await _inner.update(change));
}

/// The copy of a photo of a share under way: "Copying salon.jpg from the share: 4.2 MiB of 12.0 MiB", "2 of 5" for a
/// selection, and its bar
class ShareCopyLine extends StatelessWidget {
  const ShareCopyLine({super.key, required this.copying});

  final ({int index, int count, String name, int copied, int? total}) copying;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final total = copying.total;
    final secondary = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t.ai_immersive_share_copying(
              name: copying.name,
              done: formatBytes(copying.copied),
              all: total == null ? '…' : formatBytes(total),
            ),
          ),
          if (copying.count > 1)
            Text(
              t.ai_immersive_progress_count(index: copying.index + 1, total: copying.count),
              style: secondary,
            ),
          const SizedBox(height: 4),
          LinearProgressIndicator(value: total == null || total <= 0 ? null : (copying.copied / total).clamp(0, 1)),
        ],
      ),
    );
  }
}

/// What will be done with each photo of the selection: for a mixed one, the photos the type makes, under its name;
/// the photos taken for the 3D version of a 360° photo by their 2:1 frame alone, to be checked; then the photos
/// skipped, each with why
class _PlanList extends StatelessWidget {
  const _PlanList({required this.candidates, required this.kindName, this.video = false});

  final List<ConversionCandidate> candidates;
  final String kindName;

  /// The plan of 3D videos: the reasons in the words of a video
  final bool video;

  /// More than this many are counted, not listed
  static const _listed = 20;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final secondary = TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final title = Theme.of(context).textTheme.titleSmall;
    final runs = candidates.where((candidate) => candidate.runs).toList();
    final byFrame = runs.where((candidate) => candidate.byFrame).toList();
    final skipped = candidates.where((candidate) => !candidate.runs).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (runs.isNotEmpty && skipped.isNotEmpty)
          Column(
            key: const Key('ai_conversion_made'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Text('$kindName (${runs.length})', style: title),
              for (final candidate in runs.take(_listed)) Text(candidate.asset.name, style: secondary),
              if (runs.length > _listed) Text('…', style: secondary),
            ],
          ),
        if (byFrame.isNotEmpty)
          Column(
            key: const Key('ai_conversion_by_frame'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Text('${t.ai_immersive_frame_only_360} (${byFrame.length})', style: title),
              for (final candidate in byFrame.take(_listed)) Text(candidate.asset.name, style: secondary),
              if (byFrame.length > _listed) Text('…', style: secondary),
            ],
          ),
        if (skipped.isNotEmpty)
          Column(
            key: const Key('ai_conversion_skipped'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Text('${t.ai_immersive_state_skipped} (${skipped.length})', style: title),
              for (final candidate in skipped.take(_listed))
                Text(
                  '${candidate.asset.name}: ${conversionSkipText(t, candidate.skip!, video: video)}',
                  style: secondary,
                ),
              if (skipped.length > _listed) Text('…', style: secondary),
            ],
          ),
      ],
    );
  }
}
