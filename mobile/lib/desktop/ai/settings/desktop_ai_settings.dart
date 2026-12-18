// The settings of the AI features that only a computer has (design-final 2026-10-26, section 4.4): where the 3D photos
// go, what to do when one exists, the network folders the user allowed to receive them, and whether the virtual album
// of the generated photos was excluded from the backup once. Phases 2 and 3 add (design-final 2026-10-27, sections
// 7.4 and 9): the type last chosen in the dialog, the 3D version made after a panorama, the .glb copy of a scene, the
// folder the AI components were moved to, the integrated graphics allowed, the times measured per step, and the
// address of the ComfyUI of the user. The times of the steps start from the measures of the design (AiTimings) and follow
// the jobs this computer finished. The splat scenes (plan 2026-11-01, lot SP0) add their switch "Splat scenes
// (experimental)", on by default as every experimental feature of the app, what the user said they filmed last, and
// "Also save a .ply for other 3D apps", off by default. Release 46 adds the relief strength the dialog chose last for a
// 3D photo (Normal by default, the parallax of every earlier version) and "Relief quality" of the 3D photos (relief-v1
// or relief-v2, lot I3), its default [defaultReliefVersion]. Kept in desktop_ai.json of the support folder, beside
// desktop_files.json and written the same way: a whole new file renamed over the old one, so a crash never leaves half
// a setting. Keys this build does not know (a newer version) are kept as they are. Release 52 adds "Update AI
// components automatically" (issue 21), on by default. Desktop build 42 adds the gaussians the splat scenes kept
// (splatGaussians, the size the dialog tells: SplatSizes of splat_quality.dart) and the version of the times kept
// (timingsVersion, [aiTimingsVersion]): a file without it was written by build 41 or before, whose matching of a video
// may be that of every pair of build 38, so it is read without it once (see DesktopAiSettings.fromJson).
//
// The shared switches (the AI features on or off, the older headsets) are SettingsKey entries, see AiImmersiveConfig.

import 'dart:convert';
import 'dart:io';

import 'package:immich_mobile/desktop/ai/splat/splat_time.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_format.dart';
import 'package:immich_mobile/domain/models/ai_immersive/relief_strength.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Where a 3D photo goes by default
enum AiDestination { nextToOriginal, folder }

/// What happens when the name of the 3D photo is taken
enum AiWhenExists {
  /// "name (1)", the default
  keepBoth,

  /// Only a file that carries our XMP and a DerivativeId, read again just before; any other file is kept, with both
  replace,
  skip,
}

/// Whether the virtual album "Immuch360 AI versions" was put in the excluded albums of the backup. Until it was, no
/// conversion writes into a folder of the library (design 4.3).
enum AiGeneratedAlbumState { pending, excluded }

/// "Relief quality" of a computer where the user never chose it (lot I3 of release 46, see its measure)
const defaultReliefVersion = ReliefVersion.v2;

/// The version of the times kept in desktop_ai.json ("timingsVersion"), written with every file since desktop build 42.
/// 1: the matching of a splat scene of a video is that of the list of its pairs (2 887 for 150 frames), as every build
/// since 39 matches a video. A file without it may hold the time build 38 took to match every pair (11 175 for 150
/// frames: 630 s on the RTX 4060 Laptop of take B4 of 2 December, where the list takes some 110), which builds 39 to 41
/// read as the time of the list and told a first video scene some 22 min for 14 (F1 of the review of 4 December); the
/// times of builds 39 to 41 cannot be told from it, so the matching of a video is read as missing (its default) until
/// the next scene measures it
const aiTimingsVersion = 1;

/// The settings in desktop_ai.json
class DesktopAiSettings {
  const DesktopAiSettings({
    this.destination = AiDestination.nextToOriginal,
    this.folder,
    this.whenExists = AiWhenExists.keepBoth,
    this.skipExisting = true,
    this.networkRootsAllowed = const [],
    this.rootFallbacks = const {},
    this.generatedAlbumState = AiGeneratedAlbumState.pending,
    this.lastType,
    this.alsoStereoPanorama = true,
    this.exportGlb = false,
    this.componentsFolder,
    this.integratedGpuAllowed = false,
    this.timings = const {},
    this.comfyUiUrl,
    this.splatScenes = true,
    this.splatSubject = SplatSubject.place,
    this.splatKeepPly = false,
    this.reliefStrength = ReliefStrength.normal,
    this.videoReliefStrength = ReliefStrength.subtle,
    this.videoQuality = 'standard',
    this.videoHalfSbs = false,
    this.videoFrameMillis = const {},
    this.reliefVersion = defaultReliefVersion,
    this.videoDepthDevice = 'auto',
    this.autoUpdateComponents = true,
    this.splatGaussians = const {},
  });

  final AiDestination destination;

  /// The folder chosen for [AiDestination.folder]; null for the download folder
  final String? folder;
  final AiWhenExists whenExists;

  /// Skip a photo that already has a version with the same settings
  final bool skipExisting;

  /// The roots or volumes of network folders where the user allowed the 3D photos next to the originals
  final List<String> networkRootsAllowed;

  /// The folder used instead, per root of the library whose folders refused a new file
  final Map<String, String> rootFallbacks;
  final AiGeneratedAlbumState generatedAlbumState;

  /// The type the dialog chose last, by the name of its ConversionKind ("sceneFromPhoto"); kept by name so that a
  /// type of a later version reads as none here; null for the 3D photo, the first type
  final String? lastType;

  /// "Also make the 3D version" of a panorama, checked by default
  final bool alsoStereoPanorama;

  /// "Also save a .glb copy" of a scene, off by default
  final bool exportGlb;

  /// The folder the AI components were moved to ("Move the AI components"); null for the folder of the app
  final String? componentsFolder;

  /// "Try on integrated graphics (untested)", off by default
  final bool integratedGpuAllowed;

  /// The milliseconds each step took on this computer, by kind and by step (ConversionKind and ImmersiveStage names),
  /// which weigh the progress and give the time shown in the dialog
  final Map<String, Map<String, int>> timings;

  /// The address of the ComfyUI of the user, local only; null for the default, http://127.0.0.1:8188
  final String? comfyUiUrl;

  /// "Splat scenes (experimental)" under "AI features": on by default; off, no "Make a splat scene (AI)" anywhere
  final bool splatScenes;

  /// What the user said they filmed in the last splat scene ("What did you film?"), the choice of the next one
  final SplatSubject splatSubject;

  /// "Also save a .ply for other 3D apps" of a splat scene, off by default
  final bool splatKeepPly;

  /// The relief strength the dialog chose last for a 3D photo, the choice of the next one; kept by name, so a strength
  /// of a later version reads as Normal here
  final ReliefStrength reliefStrength;

  /// "Relief quality" of the 3D photos: relief-v1 (fast) or relief-v2 (better edges)
  final ReliefVersion reliefVersion;

  /// The relief strength of the 3D videos, a setting of its own: Subtle by default (nothing was looked at in a headset
  /// yet, video3d-plan.md section 0)
  final ReliefStrength videoReliefStrength;

  /// The quality of the depth of the 3D videos the dialog chose last, by the name of VideoDepthQuality (fast,
  /// standard, fine)
  final String videoQuality;

  /// Whether the 3D videos are written Half SBS rather than Full SBS
  final bool videoHalfSbs;

  /// The milliseconds a new frame of a 3D video took on this computer in its last job, by quality: the first guess of
  /// the next one
  final Map<String, int> videoFrameMillis;

  /// Where the depth model of the 3D videos runs (lot ai-360-3d-51, ort/depth_provider.dart): "auto" (the high
  /// performance card of the system, checked against the processor), "processor", or "card:" and the name of a card
  final String videoDepthDevice;

  /// "Update AI components automatically" (issue 21): on by default, the app being a lab; never on a metered
  /// connection, and never above aiUpdateConfirmBytes without asking (ai_components_updater.dart)
  final bool autoUpdateComponents;

  /// The gaussians the splat scenes of this computer kept, by quality and subject ("headset.object"), "spz" and
  /// "scene": the size the dialog tells (SplatSizes of splat_quality.dart)
  final Map<String, Map<String, int>> splatGaussians;

  DesktopAiSettings copyWith({
    AiDestination? destination,
    String? Function()? folder,
    AiWhenExists? whenExists,
    bool? skipExisting,
    List<String>? networkRootsAllowed,
    Map<String, String>? rootFallbacks,
    AiGeneratedAlbumState? generatedAlbumState,
    String? Function()? lastType,
    bool? alsoStereoPanorama,
    bool? exportGlb,
    String? Function()? componentsFolder,
    bool? integratedGpuAllowed,
    Map<String, Map<String, int>>? timings,
    String? Function()? comfyUiUrl,
    bool? splatScenes,
    SplatSubject? splatSubject,
    bool? splatKeepPly,
    ReliefStrength? reliefStrength,
    ReliefVersion? reliefVersion,
    ReliefStrength? videoReliefStrength,
    String? videoQuality,
    bool? videoHalfSbs,
    Map<String, int>? videoFrameMillis,
    String? videoDepthDevice,
    bool? autoUpdateComponents,
    Map<String, Map<String, int>>? splatGaussians,
  }) => DesktopAiSettings(
    destination: destination ?? this.destination,
    folder: folder == null ? this.folder : folder(),
    whenExists: whenExists ?? this.whenExists,
    skipExisting: skipExisting ?? this.skipExisting,
    networkRootsAllowed: networkRootsAllowed ?? this.networkRootsAllowed,
    rootFallbacks: rootFallbacks ?? this.rootFallbacks,
    generatedAlbumState: generatedAlbumState ?? this.generatedAlbumState,
    lastType: lastType == null ? this.lastType : lastType(),
    alsoStereoPanorama: alsoStereoPanorama ?? this.alsoStereoPanorama,
    exportGlb: exportGlb ?? this.exportGlb,
    componentsFolder: componentsFolder == null ? this.componentsFolder : componentsFolder(),
    integratedGpuAllowed: integratedGpuAllowed ?? this.integratedGpuAllowed,
    timings: timings ?? this.timings,
    comfyUiUrl: comfyUiUrl == null ? this.comfyUiUrl : comfyUiUrl(),
    splatScenes: splatScenes ?? this.splatScenes,
    splatSubject: splatSubject ?? this.splatSubject,
    splatKeepPly: splatKeepPly ?? this.splatKeepPly,
    reliefStrength: reliefStrength ?? this.reliefStrength,
    reliefVersion: reliefVersion ?? this.reliefVersion,
    videoReliefStrength: videoReliefStrength ?? this.videoReliefStrength,
    videoQuality: videoQuality ?? this.videoQuality,
    videoHalfSbs: videoHalfSbs ?? this.videoHalfSbs,
    videoFrameMillis: videoFrameMillis ?? this.videoFrameMillis,
    videoDepthDevice: videoDepthDevice ?? this.videoDepthDevice,
    autoUpdateComponents: autoUpdateComponents ?? this.autoUpdateComponents,
    splatGaussians: splatGaussians ?? this.splatGaussians,
  );

  Map<String, Object?> toJson() => {
    'destination': destination.name,
    'folder': folder,
    'whenExists': whenExists.name,
    'skipExisting': skipExisting,
    'networkRootsAllowed': networkRootsAllowed,
    'rootFallbacks': rootFallbacks,
    'generatedAlbumState': generatedAlbumState.name,
    'lastType': lastType,
    'alsoStereoPanorama': alsoStereoPanorama,
    'exportGlb': exportGlb,
    'componentsFolder': componentsFolder,
    'integratedGpuAllowed': integratedGpuAllowed,
    'timings': timings,
    'timingsVersion': aiTimingsVersion,
    'comfyUiUrl': comfyUiUrl,
    'splatScenes': splatScenes,
    'splatSubject': splatSubject.name,
    'splatKeepPly': splatKeepPly,
    'reliefStrength': reliefStrength.name,
    'reliefVersion': reliefVersion.name,
    'videoReliefStrength': videoReliefStrength.name,
    'videoQuality': videoQuality,
    'videoHalfSbs': videoHalfSbs,
    'videoFrameMillis': videoFrameMillis,
    'videoDepthDevice': videoDepthDevice,
    'autoUpdateComponents': autoUpdateComponents,
    'splatGaussians': splatGaussians,
  };

  /// The settings of [json], a default for each value that is missing or not understood
  factory DesktopAiSettings.fromJson(Map<String, Object?> json) {
    T named<T extends Enum>(List<T> values, Object? value, T fallback) =>
        values.where((candidate) => candidate.name == value).firstOrNull ?? fallback;
    const defaults = DesktopAiSettings();
    final folder = json['folder'];
    final roots = json['networkRootsAllowed'];
    final fallbacks = json['rootFallbacks'];
    final skip = json['skipExisting'];
    String? text(String key) => switch (json[key]) {
      final String value when value.isNotEmpty => value,
      _ => null,
    };
    bool flag(String key, bool fallback) => switch (json[key]) {
      final bool value => value,
      _ => fallback,
    };
    final timings = json['timings'];
    // A file of build 41 or before: the matching of a video it kept may be that of every pair (see aiTimingsVersion)
    final timingsVersion = json['timingsVersion'];
    final oldTimings = timingsVersion is! int || timingsVersion < aiTimingsVersion;
    Map<String, Map<String, int>> countsOf(Object? value, {required bool Function(int count) keeps}) => value is Map
        ? Map.unmodifiable({
            for (final MapEntry(:key, :value) in value.entries)
              if (key is String && value is Map)
                key: Map<String, int>.unmodifiable({
                  for (final MapEntry(key: step, value: count) in value.entries)
                    if (step is String && count is int && keeps(count)) step: count,
                }),
          })
        : const {};
    final readTimings = countsOf(timings, keeps: (millis) => millis >= 0);
    final videoTimings = readTimings['splatSceneVideo'];
    return DesktopAiSettings(
      destination: named(AiDestination.values, json['destination'], defaults.destination),
      folder: folder is String && folder.isNotEmpty ? folder : null,
      whenExists: named(AiWhenExists.values, json['whenExists'], defaults.whenExists),
      skipExisting: skip is bool ? skip : defaults.skipExisting,
      networkRootsAllowed: roots is List ? List.unmodifiable(roots.whereType<String>()) : const [],
      rootFallbacks: fallbacks is Map
          ? Map.unmodifiable({
              for (final MapEntry(:key, :value) in fallbacks.entries)
                if (key is String && value is String) key: value,
            })
          : const {},
      generatedAlbumState: named(
        AiGeneratedAlbumState.values,
        json['generatedAlbumState'],
        defaults.generatedAlbumState,
      ),
      lastType: text('lastType'),
      alsoStereoPanorama: flag('alsoStereoPanorama', defaults.alsoStereoPanorama),
      exportGlb: flag('exportGlb', defaults.exportGlb),
      componentsFolder: text('componentsFolder'),
      integratedGpuAllowed: flag('integratedGpuAllowed', defaults.integratedGpuAllowed),
      timings: oldTimings && videoTimings != null && videoTimings.containsKey('matching')
          ? Map.unmodifiable({
              ...readTimings,
              'splatSceneVideo': Map<String, int>.unmodifiable({...videoTimings}..remove('matching')),
            })
          : readTimings,
      comfyUiUrl: text('comfyUiUrl'),
      splatScenes: flag('splatScenes', defaults.splatScenes),
      splatSubject: named(SplatSubject.values, json['splatSubject'], defaults.splatSubject),
      splatKeepPly: flag('splatKeepPly', defaults.splatKeepPly),
      reliefStrength: ReliefStrength.named(json['reliefStrength']),
      reliefVersion: named(ReliefVersion.values, json['reliefVersion'], defaults.reliefVersion),
      videoReliefStrength: json['videoReliefStrength'] is String
          ? ReliefStrength.named(json['videoReliefStrength'])
          : defaults.videoReliefStrength,
      videoQuality: const {'fast', 'standard', 'fine'}.contains(json['videoQuality'])
          ? json['videoQuality']! as String
          : defaults.videoQuality,
      videoHalfSbs: flag('videoHalfSbs', defaults.videoHalfSbs),
      autoUpdateComponents: flag('autoUpdateComponents', defaults.autoUpdateComponents),
      videoDepthDevice: switch (json['videoDepthDevice']) {
        final String kept when kept == 'auto' || kept == 'processor' || (kept.startsWith('card:') && kept.length > 5) =>
          kept,
        _ => defaults.videoDepthDevice,
      },
      splatGaussians: countsOf(json['splatGaussians'], keeps: (count) => count > 0),
      videoFrameMillis: switch (json['videoFrameMillis']) {
        final Map<Object?, Object?> kept => Map.unmodifiable({
          for (final MapEntry(:key, :value) in kept.entries)
            if (key is String && value is int && value > 0) key: value,
        }),
        _ => const {},
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DesktopAiSettings &&
      other.destination == destination &&
      other.folder == folder &&
      other.whenExists == whenExists &&
      other.skipExisting == skipExisting &&
      _sameList(other.networkRootsAllowed, networkRootsAllowed) &&
      _sameMap(other.rootFallbacks, rootFallbacks) &&
      other.generatedAlbumState == generatedAlbumState &&
      other.lastType == lastType &&
      other.alsoStereoPanorama == alsoStereoPanorama &&
      other.exportGlb == exportGlb &&
      other.componentsFolder == componentsFolder &&
      other.integratedGpuAllowed == integratedGpuAllowed &&
      _sameTimings(other.timings, timings) &&
      other.comfyUiUrl == comfyUiUrl &&
      other.splatScenes == splatScenes &&
      other.splatSubject == splatSubject &&
      other.splatKeepPly == splatKeepPly &&
      other.reliefStrength == reliefStrength &&
      other.reliefVersion == reliefVersion &&
      other.videoReliefStrength == videoReliefStrength &&
      other.videoQuality == videoQuality &&
      other.videoHalfSbs == videoHalfSbs &&
      other.videoDepthDevice == videoDepthDevice &&
      other.autoUpdateComponents == autoUpdateComponents &&
      _sameTimings(other.splatGaussians, splatGaussians) &&
      _sameMap(
        other.videoFrameMillis.map((k, v) => MapEntry(k, '$v')),
        videoFrameMillis.map((k, v) => MapEntry(k, '$v')),
      );

  @override
  int get hashCode => Object.hashAll([
    destination,
    folder,
    whenExists,
    skipExisting,
    Object.hashAll(networkRootsAllowed),
    Object.hashAllUnordered(rootFallbacks.entries.map((entry) => Object.hash(entry.key, entry.value))),
    generatedAlbumState,
    lastType,
    alsoStereoPanorama,
    exportGlb,
    componentsFolder,
    integratedGpuAllowed,
    Object.hashAllUnordered(timings.keys),
    comfyUiUrl,
    splatScenes,
    splatSubject,
    splatKeepPly,
    reliefStrength,
    reliefVersion,
    videoReliefStrength,
    videoQuality,
    videoHalfSbs,
    Object.hashAllUnordered(videoFrameMillis.keys),
    videoDepthDevice,
    autoUpdateComponents,
    Object.hashAllUnordered(splatGaussians.keys),
  ]);
}

/// The milliseconds each step of each kind of job takes before this computer finished one, by the names of
/// ConversionKind and ImmersiveStage: the 3D photo as phase 1 runs it (a few seconds a photo), the 3D scene as M2
/// measured it on ai1 (some 25 s, MoGe-2 4.1 s, LaMa 8.4 s to load and 3.1 s a region), the 360° panorama as M3
/// measured it on the RTX 4060 Laptop (at most 250 s, the generation some 200 s, the upscale 41 s, the photo pasted
/// back and the JPEG 3 s), the 360° 3D panorama as the design estimates it (some 10 s), the splat scene of 150 photos at
/// the settings of the first test build as the plan of 1 November estimates it from its measure (some 13 min: the photos
/// 45 s, the poses 260 s measured with SIFT at 1 024 pixels, the training 7.5 min, what the measure M1 gives for photos
/// of 4:3 at 1 024 x 768, those of a phone, beside its 366 s measured on photos of 3:2 at 1 024 x 683), and the splat
/// scene of a video of two minutes, kept apart ("splatSceneVideo", ConversionKind.timingsKey: some 13 min, the frames
/// 40 to 90 s as the plan estimates them, the list of the pairs of its frames matched in 108 s and the mapping in
/// 270 s as the RTX 4060 Laptop took them on 2 December (splatSceneVideoDefaultTimings), the training 306 s measured by
/// M1 at 1 024 x 576). Its engine tells the time
/// left of the whole job
/// (ConversionKind.tellsWholeTimeLeft): these only give the time of the dialog until the first scene.
const aiDefaultTimings = <String, Map<String, int>>{
  'sbsFromPhoto': {'reading': 100, 'decoding': 500, 'depth': 1000, 'rightEye': 500, 'encoding': 600, 'writing': 100},
  'sceneFromPhoto': {
    'reading': 200,
    'decoding': 1500,
    'geometry': 4500,
    'layers': 1000,
    'inpaint': 12000,
    'mesh': 1000,
    'textures': 2500,
    'writing': 300,
  },
  'panoramaFromPhoto': {
    'reading': 100,
    'decoding': 1000,
    'fieldOfView': 3000,
    'projection': 500,
    'loadingModels': 10000,
    'generating': 195000,
    'seam': 1000,
    'upscale': 41000,
    'pasteBack': 2000,
    'encoding': 1000,
    'writing': 300,
  },
  'stereoPanoramaFromPanorama': {
    'reading': 200,
    'decoding': 2000,
    'panoramaDepth': 5000,
    'rightEye': 2000,
    'encoding': 1500,
    'writing': 300,
  },
  'splatScene': splatSceneDefaultTimings,
  'splatSceneVideo': splatSceneVideoDefaultTimings,
  // "Enhance (AI)" of release 51, a photo of 3 MP as the probe of 23 November 2026 measured it on the RTX 4060 Laptop
  // and the i9 of 24 threads (probe-e0.md, section 4): Sharpen 28 s, Rebuild details 35 s, Natural 340 s (9 s of
  // loading, 16 s a tile)
  'enhanceSharpen': {
    'reading': 100,
    'decoding': 400,
    'loadingModels': 1000,
    'generating': 25000,
    'pasteBack': 500,
    'encoding': 600,
    'writing': 100,
  },
  'enhanceRebuild': {
    'reading': 100,
    'decoding': 400,
    'loadingModels': 2000,
    'generating': 30000,
    'pasteBack': 1500,
    'encoding': 600,
    'writing': 100,
  },
  'enhanceNatural': {
    'reading': 100,
    'decoding': 400,
    'loadingModels': 9000,
    'generating': 330000,
    'pasteBack': 1500,
    'encoding': 600,
    'writing': 100,
  },
};

/// The time the steps of the jobs take on this computer: those it measured (DesktopAiSettings.timings), else
/// [aiDefaultTimings], those of the steps of COLMAP of a splat scene by the [processors] of the computer when given
/// (splatDefaultOn, lot SPF2; as measured on 24 processors without). They give the time left of a job and the time a
/// photo takes in the dialog.
class AiTimings {
  const AiTimings([this.measured = const {}, this.processors]);

  final Map<String, Map<String, int>> measured;

  /// The processors of the computer, Platform.numberOfProcessors in the app; null for the defaults as measured
  final int? processors;

  /// The milliseconds the step [stage] of a job of [kind] takes, null when nothing tells it
  int? of(String kind, String stage) {
    final kept = measured[kind]?[stage];
    if (kept != null) {
      return kept;
    }
    final byDefault = aiDefaultTimings[kind]?[stage];
    final count = processors;
    return byDefault == null || count == null ? byDefault : splatDefaultOn(kind, stage, byDefault, processors: count);
  }

  /// [measured] with the steps of a job of [kind] that just ended well: each step the mean of what it was and what it
  /// took this time (the first time, what it took), so that one slow job weighs but half and a faster computer is
  /// soon told. The other kinds stay as they were.
  static Map<String, Map<String, int>> merged(
    Map<String, Map<String, int>> measured,
    String kind,
    Map<String, int> stepTimes,
  ) {
    final kept = measured[kind] ?? const {};
    return {
      ...measured,
      kind: {
        ...kept,
        for (final MapEntry(key: stage, value: millis) in stepTimes.entries)
          if (millis >= 0) stage: kept[stage] == null ? millis : (kept[stage]! + millis + 1) ~/ 2,
      },
    };
  }
}

/// Reads and writes desktop_ai.json
class DesktopAiSettingsStore {
  DesktopAiSettingsStore({Future<Directory> Function()? settingsDirectory})
    : _settingsDirectory = settingsDirectory ?? getApplicationSupportDirectory;

  /// The one the app uses
  static final instance = DesktopAiSettingsStore();

  /// The name of the file in the support folder
  static const fileName = 'desktop_ai.json';
  static final _log = Logger('DesktopAiSettings');

  final Future<Directory> Function() _settingsDirectory;
  Future<void> _writing = Future.value();

  /// The settings kept, the defaults when there are none or the file cannot be read. In turn with the writes: on
  /// Windows a file being renamed over cannot be opened, and a file open for reading cannot be renamed over.
  Future<DesktopAiSettings> read() async {
    late DesktopAiSettings settings;
    await _queue(() async {
      settings = await _readSettings();
    });
    return settings;
  }

  Future<DesktopAiSettings> _readSettings() async => DesktopAiSettings.fromJson(await _readMap(await _file()));

  /// Keeps [settings], the keys of the file this build does not know left as they are
  Future<void> write(DesktopAiSettings settings) => _queue(() => _save(settings));

  /// Reads, changes with [change] and writes, one change after the other; the settings kept
  Future<DesktopAiSettings> update(DesktopAiSettings Function(DesktopAiSettings settings) change) async {
    late DesktopAiSettings changed;
    await _queue(() async {
      changed = change(await _readSettings());
      await _save(changed);
    });
    return changed;
  }

  Future<void> _save(DesktopAiSettings settings) async {
    final file = await _file();
    final map = await _readMap(file)
      ..addAll(settings.toJson());
    await file.parent.create(recursive: true);
    // A whole new file renamed over the old one: a crash while writing never leaves half a setting
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(const JsonEncoder.withIndent('  ').convert(map), flush: true);
    await temporary.rename(file.path);
  }

  Future<void> _queue(Future<void> Function() step) {
    final next = _writing.then((_) => step());
    _writing = next.catchError((Object _) {});
    return next;
  }

  Future<File> _file() async => File(p.join((await _settingsDirectory()).path, fileName));

  Future<Map<String, Object?>> _readMap(File file) async {
    try {
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, Object?> ? Map.of(decoded) : {};
    } on PathNotFoundException {
      return {};
    } on FormatException catch (error) {
      _log.warning('The AI settings cannot be read, the defaults are used: ${error.message}');
      return {};
    }
  }
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

bool _sameMap(Map<String, String> a, Map<String, String> b) =>
    a.length == b.length && a.entries.every((entry) => b[entry.key] == entry.value);

bool _sameTimings(Map<String, Map<String, int>> a, Map<String, Map<String, int>> b) =>
    a.length == b.length &&
    a.entries.every((entry) {
      final other = b[entry.key];
      return other != null &&
          other.length == entry.value.length &&
          entry.value.entries.every((step) => other[step.key] == step.value);
    });
