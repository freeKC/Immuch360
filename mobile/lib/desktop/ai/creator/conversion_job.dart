// One photo in the queue of 3D conversions of a computer (design-final 2026-10-26, section 2.6): its source, the kind
// of conversion, its state in the words of the spec (5.3 and 5.4: preparing, computing, finishing, done or failed,
// and skipped or cancelled for a batch), its progress, its destination planned then real, the quality flags of its
// result and "3 of 12" for its batch. The queue (conversion_queue.dart) changes jobs, the screens only show them.
//
// Phases 2 and 3 (design-final 2026-10-27, sections 4.5 and 9.1) add the kind of each job and its lane, the job a 360°
// 3D panorama is chained after (the panorama it is made from), "step 12 of 28" and the time left, and why a job still
// waits when the other lane runs. The splat scene (plan 2026-11-01, lot SP0) adds a kind of the graphics card whose
// engine tells the time left of the whole job, its steps between COLMAP and Brush being counted in images and steps.
//
// The 3D video (release 49, store/m2/release-49/lots/video3d-plan.md) is a kind of the processor lane run by an engine
// of its own (VideoJobEngine of video3d/video_jobs.dart) rather than ImmersiveEngine: hours of work in segments, a
// work folder beside its MP4, Pause that keeps it (the state paused, Resume going on from it), its frames, segment and
// pace while it runs (ConversionJob.videoProgress).
//
// A source says how to get the bytes the engine reads: a file of this computer is read in place, a server original or
// a file of a share is copied to a temporary folder first (by the screens, lot A5c). Either way the original is never
// opened for writing.

import 'dart:io';
import 'dart:isolate';

import 'package:immich_mobile/desktop/ai/creator/collisions.dart';
import 'package:immich_mobile/desktop/ai/creator/existing_version_finder.dart';
import 'package:immich_mobile/desktop/ai/engine/immersive_engine.dart';
import 'package:immich_mobile/desktop/ai/enhance/enhance_layout.dart';
import 'package:immich_mobile/desktop/ai/enhance/enhance_levels.dart';
import 'package:immich_mobile/desktop/ai/settings/desktop_ai_settings.dart';
import 'package:immich_mobile/desktop/ai/video3d/video_engine.dart';
import 'package:immich_mobile/desktop/ai/video3d/video_jobs.dart';
import 'package:immich_mobile/desktop/library/isolate_cancel.dart';
import 'package:immich_mobile/desktop/library/native_sha1.dart';
import 'package:immich_mobile/domain/models/ai_immersive/derived_file_rule.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_format.dart';
import 'package:immich_mobile/domain/models/ai_immersive/relief_strength.dart';
import 'package:immich_mobile/domain/services/linear_dng.dart';
import 'package:path/path.dart' as p;

/// The two lanes of the queue (design-final 2026-10-27, section 4.5), one job at a time on each: the processor, and
/// the graphics card for a generation
enum ConversionLane { cpu, gpu }

/// What a job makes: "2D to 3D SBS" (phase 1), "2D to 3D scene", "2D to 360° panorama", "360° to 3D 360°", and
/// "Photos to splat scene" from a whole selection of photos or one video, on the lane of the graphics card (its poses
/// run on the processor, but the training holds the card); and "2D video to 3D" (release 49), on the processor, whose
/// MP4 holds two eyes side by side as a 3D photo does (its [output]), but carries no XMP and is made by its own engine
enum ConversionKind {
  sbsFromPhoto(ImmersiveKind.stereoPhoto, ConversionLane.cpu),
  sceneFromPhoto(ImmersiveKind.volumetricScene, ConversionLane.cpu),
  panoramaFromPhoto(ImmersiveKind.panorama360, ConversionLane.gpu),
  stereoPanoramaFromPanorama(ImmersiveKind.stereoPanorama360, ConversionLane.cpu),
  splatScene(ImmersiveKind.gaussianSplat, ConversionLane.gpu),
  stereoVideo(ImmersiveKind.stereoPhoto, ConversionLane.cpu),

  /// "Enhance (AI)" (release 51), one kind per level: Sharpen and Rebuild details on the lane of the graphics card,
  /// Natural on the processor; each writes `<name>_enhanced.jpg`
  enhanceSharpen(ImmersiveKind.enhancedPhoto, ConversionLane.gpu),
  enhanceRebuild(ImmersiveKind.enhancedPhoto, ConversionLane.gpu),
  enhanceNatural(ImmersiveKind.enhancedPhoto, ConversionLane.cpu);

  const ConversionKind(this.output, this.lane);

  /// The kind of the jobs of "Enhance (AI)" at [level]
  static ConversionKind enhanceAt(EnhanceLevel level) => switch (level) {
    EnhanceLevel.sharpen => enhanceSharpen,
    EnhanceLevel.rebuild => enhanceRebuild,
    EnhanceLevel.natural => enhanceNatural,
  };

  /// The level of an enhanced photo, null for the other kinds
  EnhanceLevel? get enhanceLevel => switch (this) {
    enhanceSharpen => EnhanceLevel.sharpen,
    enhanceRebuild => EnhanceLevel.rebuild,
    enhanceNatural => EnhanceLevel.natural,
    _ => null,
  };

  /// An enhanced photo: Pause and Resume, a new version each time, Compare once done
  bool get isEnhance => enhanceLevel != null;

  /// The kind of file it writes
  final ImmersiveKind output;

  /// The lane it runs on
  final ConversionLane lane;

  /// A 3D video: its own engine, its own panel line, Pause and Resume
  bool get isVideo => this == stereoVideo;

  /// The steps of a 3D video as the queue shows them: the video read and its encoder tested, the frames (depth, right
  /// eye, encoding, segment after segment), the final mux
  static const videoStages = [ImmersiveStage.reading, ImmersiveStage.depth, ImmersiveStage.writing];

  /// The steps of its engine, in their order
  List<ImmersiveStage> get stages => isVideo ? videoStages : ImmersiveStage.of(output);

  /// Whether its engine tells the time left of the whole job (ImmersiveProgress.remaining), which the time left then
  /// is, rather than what the timings of the steps leave: the time of a splat scene follows its images, its pairs and
  /// its pixels, not a time per step; that of Rebuild details its tiles, which its backend times as they run, and
  /// none while it loads its models (the panel said "1 s left" there for minutes on 27 November 2026, release 54)
  bool get tellsWholeTimeLeft => this == splatScene || this == enhanceRebuild;

  /// The steps of a job of this kind, made from a video ([fromVideo]) or not: a splat scene of photos has no frames
  /// to take, one of a video no photos to prepare (ImmersiveStage.splatOf); the other kinds have their [stages]
  List<ImmersiveStage> stagesOf({bool fromVideo = false}) =>
      this == splatScene ? ImmersiveStage.splatOf(video: fromVideo) : stages;

  /// The name the times of the steps of a job of this kind are kept under (AiTimings, desktop_ai.json): its name, but
  /// "splatSceneVideo" for a splat scene of a video, whose matching, mapping and training take their own times (108 s,
  /// 270 s and 306 s in the measures, against 195 s, 50 s and some 7.5 min for 150 photos)
  String timingsKey({bool fromVideo = false}) => this == splatScene && fromVideo ? 'splatSceneVideo' : name;

  /// How long a job of this kind takes on this computer, as [timings] tell its steps; a splat scene of a video
  /// ([fromVideo]) by the steps and the times of a video
  Duration expectedDuration(AiTimings timings, {bool fromVideo = false}) {
    final key = timingsKey(fromVideo: fromVideo);
    return Duration(
      milliseconds: stagesOf(fromVideo: fromVideo).fold(0, (sum, stage) => sum + (timings.of(key, stage.name) ?? 0)),
    );
  }
}

/// The time left of a job of [kind] at [stage], which has taken [inStage] so far: the time the step itself tells
/// ([stageLeft], the steps of a generation), else what its timing leaves of it, then the timings of the steps after it;
/// null when nothing tells any of them. For a kind whose engine tells the time left of the whole job
/// ([ConversionKind.tellsWholeTimeLeft]), [stageLeft] is that time, taken as it is.
Duration? conversionTimeLeft(
  ConversionKind kind,
  ImmersiveStage stage, {
  required AiTimings timings,
  Duration inStage = Duration.zero,
  Duration? stageLeft,
}) {
  if (kind.tellsWholeTimeLeft) {
    return stageLeft;
  }
  final stages = kind.stages;
  final at = stages.indexOf(stage);
  if (at < 0) {
    return null;
  }
  var known = stageLeft != null;
  var left = stageLeft ?? Duration.zero;
  if (stageLeft == null) {
    final expected = timings.of(kind.name, stage.name);
    if (expected != null) {
      known = true;
      final rest = Duration(milliseconds: expected) - inStage;
      left += rest.isNegative ? Duration.zero : rest;
    }
  }
  for (final later in stages.skip(at + 1)) {
    final expected = timings.of(kind.name, later.name);
    if (expected != null) {
      known = true;
      left += Duration(milliseconds: expected);
    }
  }
  return known ? left : null;
}

/// Why a job still waits while its lane is free
enum ConversionWait {
  /// The other lane runs and the memory free cannot hold both jobs (memory_probe.dart): the job starts when it can,
  /// at the latest when the other one ends
  memory,

  /// The app lets go of what it holds of the graphics card (its paused videos, its cached pictures) and, when it closed
  /// video players, waits a few seconds for their memory to come back before it decides (graphics_release.dart)
  graphicsRelease,

  /// The memory free on the graphics card is short (gpu_budget.dart): the job starts once enough is free, asked again
  /// a little later or when the user asks for it; the figures go with it (ConversionJob.gpuShortfall). Unless the user
  /// asked it to keep waiting, it leaves the queue 30 s after its figures were first shown
  /// (ImmersiveErrorCode.gpuMemoryShort).
  graphicsMemory,
}

/// The memory of the graphics card when a job of it was last asked: what it needs free, what was free, and what this
/// app itself held of the card (null when it could not be read), in bytes
class GpuShortfall {
  const GpuShortfall({required this.need, required this.free, this.appHolds});

  final int need;
  final int free;
  final int? appHolds;

  @override
  bool operator ==(Object other) =>
      other is GpuShortfall && other.need == need && other.free == free && other.appHolds == appHolds;

  @override
  int get hashCode => Object.hash(need, free, appHolds);

  @override
  String toString() => 'GpuShortfall(need $need, free $free, app ${appHolds ?? '?'})';
}

/// Where a job is: the steps of the engines between waiting and the four ends, in the order of ImmersiveStage, so
/// that a state reported never goes back
enum ConversionState {
  waiting,
  reading,
  decoding,
  fieldOfView,
  projection,
  loadingModels,
  generating,
  seam,
  upscale,
  pasteBack,
  geometry,
  layers,
  inpaint,
  mesh,
  textures,
  depth,
  panoramaDepth,
  rightEye,
  photos,
  frames,
  features,
  matching,
  mapping,
  training,
  splatCopy,
  encoding,
  writing,
  done,
  skipped,
  cancelled,
  failed,

  /// A 3D video stopped with its work kept: Resume goes on where it stopped, at once or at a later start
  paused;

  /// The step of the engine it stands for, null for waiting and the ends
  ImmersiveStage? get stage => isActive ? ImmersiveStage.values.byName(name) : null;

  /// What the screens show for it
  ConversionPhase get phase => switch (this) {
    waiting => ConversionPhase.waiting,
    done => ConversionPhase.done,
    skipped => ConversionPhase.skipped,
    cancelled => ConversionPhase.cancelled,
    failed => ConversionPhase.failed,
    paused => ConversionPhase.paused,
    _ => switch (stage!.phase) {
      ImmersivePhase.preparing => ConversionPhase.preparing,
      ImmersivePhase.computing => ConversionPhase.computing,
      ImmersivePhase.finishing => ConversionPhase.finishing,
    },
  };

  /// Done, skipped, cancelled, failed or paused: nothing more happens to the job unless it is retried or resumed
  bool get isEnded => index >= done.index;

  /// Between waiting and its end
  bool get isActive => this != waiting && !isEnded;

  static ConversionState of(ImmersiveStage stage) => switch (stage) {
    ImmersiveStage.reading => reading,
    ImmersiveStage.decoding => decoding,
    ImmersiveStage.fieldOfView => fieldOfView,
    ImmersiveStage.projection => projection,
    ImmersiveStage.loadingModels => loadingModels,
    ImmersiveStage.generating => generating,
    ImmersiveStage.seam => seam,
    ImmersiveStage.upscale => upscale,
    ImmersiveStage.pasteBack => pasteBack,
    ImmersiveStage.geometry => geometry,
    ImmersiveStage.layers => layers,
    ImmersiveStage.inpaint => inpaint,
    ImmersiveStage.mesh => mesh,
    ImmersiveStage.textures => textures,
    ImmersiveStage.depth => depth,
    ImmersiveStage.panoramaDepth => panoramaDepth,
    ImmersiveStage.rightEye => rightEye,
    ImmersiveStage.photos => photos,
    ImmersiveStage.frames => frames,
    ImmersiveStage.features => features,
    ImmersiveStage.matching => matching,
    ImmersiveStage.mapping => mapping,
    ImmersiveStage.training => training,
    ImmersiveStage.splatCopy => splatCopy,
    ImmersiveStage.encoding => encoding,
    ImmersiveStage.writing => writing,
  };
}

/// The states as the spec words them (5.3 and 5.4): the texts are the ai_immersive_state_ keys
enum ConversionPhase { waiting, preparing, computing, finishing, done, skipped, cancelled, failed, paused }

/// Why a job was skipped
enum ConversionSkipReason {
  video,
  sphere360,
  vr180,
  spatial,

  /// Already a side by side photo, ours or of another tool
  alreadyStereo,

  /// Already a version the app made from a photo (a 3D scene, a 360° panorama for a kind made from a flat photo)
  alreadyVersion,

  /// Not a 360° photo of a full sphere, for the 3D version of a 360° photo
  notSphere,

  /// A raw photo of a 360° camera (an Insta360 .insp), its two lenses not stitched: the app shows it as a sphere, but
  /// it holds no equirectangular picture to make a 3D version of
  raw360,

  /// A format this computer cannot read (HEIC on Linux)
  unreadableFormat,

  /// A version with the same settings exists and the batch skips such photos (the default)
  sameSettingsExists,

  /// The name of the 3D photo is taken and the user chose Skip for such files
  nameTaken,

  /// The original cannot be reached from this computer: a file gone since the last scan, a photo of a server the app
  /// is not signed in to
  unreachable,

  /// No room left on this computer for the copy of a photo of a share
  diskFull,

  /// A 360° 3D panorama chained after a panorama that was not made: failed, cancelled, or skipped without a file
  parentNotMade,

  /// A 3D video: an interlaced video (its fields would tear once a depth is estimated on each frame)
  interlaced,

  /// A 3D video: Dolby Vision without a standard picture beside it (profile 5), whose colours only a Dolby Vision
  /// decoder turns right; profiles 8.1 and 8.4 go through their base layer
  dolbyVisionProfile5,

  /// A 3D video: a rotation that is not a quarter turn
  oddRotation,

  /// A 3D video: no video stream, or a file the FFmpeg program cannot open
  unreadableVideo,

  /// A photo, for the 3D video type, which takes videos only
  photo,

  /// A 3D video: a video this computer has no file of and cannot download either (a source that gives no bytes); the
  /// videos of the server and of a share are downloaded by their job first (video_original_copy.dart)
  videoNotLocal,

  /// A 3D video: the raw file of a 360° camera (its two fisheye lenses not stitched yet: .insv, .360, .osv)
  raw360Video,

  /// A 3D video: a 360° video that is not one 2:1 equirectangular frame (a cube map, a cropped sphere)
  sphereLayout,

  /// An enhanced photo: a photo above 50 megapixels (enhance_plan.dart, enhanceMaxPixels)
  tooLarge,

  /// An enhanced photo at Rebuild details: a 3D photo, whose two eyes would get other invented details
  /// (enhance_layout.dart)
  enhanceStereoInvents,
}

/// What a batch does with a photo that already has a version with the same settings. A name taken by another file is
/// the other choice of the batch, AiWhenExists, which this one goes before.
enum ExistingVersionChoice {
  /// The default, see DesktopAiSettings.skipExisting
  skip,

  /// Another version beside it, with its own DerivativeId: nothing is replaced then, whatever the choice for a name
  /// taken says
  newVersion,

  /// The new 3D photo takes the place of that version when it is in the destination folder and still ours with its
  /// DerivativeId
  replace,
}

/// Failures a source or the writer of the 3D photos report, with the code of the engine that tells them apart
class ConversionException implements Exception {
  const ConversionException(this.code, [this.message]);

  final ImmersiveErrorCode code;
  final String? message;

  @override
  String toString() => 'ConversionException(${code.name}${message == null ? '' : ': $message'})';
}

/// The original of a job
abstract interface class ConversionSource {
  /// The name of the original, "salon.jpg"
  String get name;

  /// Its folder on this computer, null for a server original or a file of a share
  String? get folder;

  /// The fields the 3D photo keeps from it (dates, place)
  ImmersiveExif get exif;

  /// Reads, or copies, the original and gives what the engine reads, with its size and its SHA-1 in base64. Throws a
  /// [ConversionException]: sourceLost when it cannot be reached, diskFull when its temporary copy has no room,
  /// cancelled when [cancel] stopped a long read.
  Future<ImmersiveSource> prepare(NativeCancelFlag cancel);

  /// Deletes what [prepare] copied; nothing for a file read in place
  Future<void> release();
}

/// [source] as the engines read it: a LinearRaw DNG (the PureShot DNG of an Insta360 X3, see linear_dng.dart), which no
/// decoder of theirs takes and which is never read whole, comes as the picture of the reader, a JPEG of at most 8192
/// pixels on its long side carrying the XMP of the DNG (its GPano projection and crop, which the engines read), its
/// path, size and sum still those of the original; any other source as it is. Throws a
/// [ConversionException] (decodeFailed) when its image does not decode.
Future<ImmersiveSource> pictureForAi(ImmersiveSource source) async {
  final path = source.path;
  if (path == null || source.bytes != null || !isDngName(source.name)) {
    return source;
  }
  final DngHead? head;
  try {
    head = await readDngHeadOfFile(path);
  } on LinearDngException {
    return source;
  } on FileSystemException catch (error) {
    throw ConversionException(ImmersiveErrorCode.sourceLost, error.osError?.message ?? error.message);
  }
  if (head == null || head.refusal != null) {
    return source;
  }
  try {
    final jpeg = jpegWithXmp(await linearDngJpegOfFile(path), head.xmp);
    return ImmersiveSource(name: source.name, size: source.size, sha1: source.sha1, path: path, bytes: jpeg);
  } on LinearDngException catch (error) {
    throw ConversionException(ImmersiveErrorCode.decodeFailed, error.reason);
  }
}

/// An original that is not a file of this computer (a photo of the Immich server, a file of a share), of which a copy
/// of its own can be made again once its job ended and deleted its copy: "Compare" of an enhanced photo reads it
abstract interface class RecopiableOriginal {
  /// A new source of the same original, whose copy is its own
  ConversionSource recopy();
}

/// A source whose versions may be where neither the index of this computer nor the folder of its job sees them: the
/// folder of its original on a share opened in the app. The queue asks it for a version of [original] of [kind] made
/// with [settingsKey] (for which [where] holds when given) when they have none, so that a batch that skips such photos
/// skips it too. Null when there is none, or when it cannot be told.
abstract interface class RemoteVersionLookup {
  Future<ExistingVersion?> versionWithSettings(
    DerivedRuleOriginal original,
    String settingsKey, {
    required ImmersiveKind kind,
    bool Function(ExistingVersion version)? where,
  });
}

/// A file of this computer, read in place: the folders of the library and the files opened with the program.
///
/// Its sum is computed on its bytes at each run, never taken from the library index (design 2.3.1): an edit that keeps
/// the size, a turn written in the EXIF before the next scan, would give the 3D photo the sum of a photo that is gone
/// for good, and would find the version of that old photo with the same settings. It costs some 60 ms for 10 MB.
class LocalFileSource implements ConversionSource {
  LocalFileSource(
    this.path, {
    this.exif = const ImmersiveExif(),
    Future<String> Function(String path, NativeCancelFlag cancel)? hash,
  }) : _hash = hash ?? sha1InIsolate;

  final String path;
  @override
  final ImmersiveExif exif;
  final Future<String> Function(String path, NativeCancelFlag cancel) _hash;

  @override
  String get name => p.basename(path);

  @override
  String get folder => p.dirname(path);

  @override
  Future<ImmersiveSource> prepare(NativeCancelFlag cancel) async {
    try {
      final length = await File(path).length();
      return ImmersiveSource(name: name, size: length, sha1: await _hash(path, cancel), path: path);
    } on FileSystemException catch (error) {
      throw ConversionException(ImmersiveErrorCode.sourceLost, error.osError?.message ?? error.message);
    } on Sha1Cancelled {
      throw const ConversionException(ImmersiveErrorCode.cancelled);
    }
  }

  @override
  Future<void> release() async {}
}

/// The SHA-1 of the file at [path] in base64, computed by the system's library in an isolate of its own (as the
/// library hashes its files), stopped by [cancel] between two chunks with [Sha1Cancelled]
Future<String> sha1InIsolate(String path, NativeCancelFlag cancel) {
  final address = cancel.address;
  return Isolate.run(() {
    final engine = Sha1Engine.open();
    try {
      return sha1OfFile(path, engine: engine, isCancelled: NativeCancelFlag.readerOf(address));
    } finally {
      engine.close();
    }
  }, debugName: 'ai-source-sha1');
}

/// Where the file of a job is planned: its folder and the name it would get there
class ConversionTarget {
  const ConversionTarget({required this.folder, required this.fileName});

  /// The version of [kind] of the original named [originalName] in [folder], the 3D photo by default: its name made
  /// safe for Windows (design 4.1), its end kept whole, as versionTargetName gives it. A name from a server or a share
  /// may hold a character Windows refuses.
  factory ConversionTarget.inFolder(
    String folder,
    String originalName, {
    ConversionKind kind = ConversionKind.sbsFromPhoto,
  }) => ConversionTarget(folder: folder, fileName: versionTargetName(kind.output, originalName));

  /// Next to the original, in its folder
  factory ConversionTarget.nextTo(String originalPath, {ConversionKind kind = ConversionKind.sbsFromPhoto}) =>
      ConversionTarget.inFolder(p.dirname(originalPath), p.basename(originalPath), kind: kind);

  final String folder;
  final String fileName;

  String get path => p.join(folder, fileName);
}

/// The photos, or the video, of a splat scene and its settings (lot SP6): [members] in the order the dialog gives them
/// (the engine plans them in time, 200 photos at most), the video alone for a video
class SplatSelection {
  const SplatSelection({required this.members, this.settings = const SplatSettings(), this.images});

  final List<SplatMember> members;
  final SplatSettings settings;

  /// The images the dialog counted and told the time of: the photos used, or the frames of the video by its length
  /// (161 for a video of 128.5 s); null when not counted, the engine then plans its own (splatPlannedImages)
  final int? images;
}

/// One photo to convert, as the dialog hands it to the queue
class ConversionRequest {
  const ConversionRequest({
    required this.source,
    this.target,
    this.quarterTurns = 0,
    this.skip,
    this.pixels,
    this.enhanceLayout,
  }) : assert(target != null || skip != null, 'A job that runs has a destination');

  final ConversionSource source;

  /// Null for a photo skipped from the start
  final ConversionTarget? target;

  /// The quarter turns clockwise the user sees the photo with
  final int quarterTurns;

  /// Known before anything runs: a video, a 360° photo, a 3D photo already, a format this system cannot read
  final ConversionSkipReason? skip;

  /// The pixels of the photo as the library knows them, for the memory an enhanced photo holds (EnhanceSettings.pixels);
  /// null when not known, and for the other kinds
  final int? pixels;

  /// What an enhanced photo is: flat, 360°, 3D (EnhanceSettings.layout); null for a flat one, and for the other kinds
  final EnhanceLayout? enhanceLayout;
}

/// A job of the queue, unchanged once made: the queue replaces it with a copy at each change
class ConversionJob {
  const ConversionJob({
    required this.id,
    required this.source,
    required this.batchIndex,
    required this.batchSize,
    this.target,
    this.kind = ConversionKind.sbsFromPhoto,
    this.parentId,
    this.inputPath,
    this.quarterTurns = 0,
    this.reliefStrength = ReliefStrength.normal,
    this.existing = ExistingVersionChoice.skip,
    this.whenExists = AiWhenExists.keepBoth,
    this.state = ConversionState.waiting,
    this.perMille = 0,
    this.writtenPath,
    this.replaced = false,
    this.existingVersionPath,
    this.eyeWidth,
    this.eyeHeight,
    this.reduced = false,
    this.qualityFlags = const [],
    this.details,
    this.error,
    this.message,
    this.skipReason,
    this.step,
    this.steps,
    this.remaining,
    this.waitingFor,
    this.gpuShortfall,
    this.keepsWaiting = false,
    this.fromVideo = false,
    this.splat,
    this.placed,
    this.leftOut,
    this.keptFolder,
    this.segments,
    this.tilePhase,
    this.video,
    this.videoProgress,
    this.videoDone,
    this.yielding = false,
    this.videoMissing,
    this.videoDownload,
    this.enhance,
  });

  final String id;

  /// An enhanced photo: the level and the strength the dialog chose; null for the other kinds
  final EnhanceSettings? enhance;

  /// A 3D video: what the dialog chose, its work folder and its record; null for the other kinds
  final VideoJobSettings? video;

  /// A 3D video under way, or stopped: its frames, its segments and its pace as the engine last told them
  final VideoJobProgress? videoProgress;

  /// A 3D video made: what its engine tells of it
  final VideoJobResult? videoDone;

  /// A 3D video that lets the 3D photos asked meanwhile run between two of its windows
  final bool yielding;

  /// A 3D video paused because its original or its destination folder is not there now, its work kept: "put it back,
  /// then Resume"; null once it runs again
  final VideoMissing? videoMissing;

  /// A 3D video of an original that is not on this computer: the bytes of its copy downloaded so far and their total
  /// when told, while its first step downloads it and once paused there; null before, and once it is whole
  final ({int copied, int? total})? videoDownload;

  /// A splat scene: its photos or its video, and its settings; null for the other kinds
  final SplatSelection? splat;

  /// A splat scene made from one video rather than from photos: its kind is said "Video to splat scene", its frames
  /// are matched one after the other rather than in blocks, and its times are kept apart (ConversionKind.timingsKey)
  final bool fromVideo;

  /// The original: the photo, also for a 360° 3D panorama chained after the panorama made from it
  final ConversionSource source;
  final ConversionKind kind;

  /// The job whose file this one is made from: the panorama of a 360° 3D panorama chained after it
  final String? parentId;

  /// The file the job reads instead of its source, once its parent made it (or found it with the same settings)
  final String? inputPath;

  /// Its place in the batch it came with, from 1: "3 of 12"
  final int batchIndex;
  final int batchSize;

  /// The destination planned; null for a photo skipped from the start
  final ConversionTarget? target;
  final int quarterTurns;

  /// The relief strength of a 3D photo, its parallax in its file and in the key of its settings (versionSettingsKey);
  /// Normal for the other kinds, which do not read it
  final ReliefStrength reliefStrength;
  final ExistingVersionChoice existing;

  /// What the writer does when the name of the 3D photo is taken (desktop_ai.json, spec 6.4)
  final AiWhenExists whenExists;
  final ConversionState state;

  /// How far the job is, in thousandths of the whole job
  final int perMille;

  /// The destination for real, once done: the name may differ from the one planned ("name (1)")
  final String? writtenPath;

  /// The 3D photo took the place of an existing version, at [writtenPath], as the writer did it
  final bool replaced;

  /// The version with the same settings found before the run, the reason of a skip; or the file replaced
  final String? existingVersionPath;

  /// The size of one eye of the 3D photo, and whether the original was wider than the cap and reduced
  final int? eyeWidth;
  final int? eyeHeight;
  final bool reduced;
  final List<ReliefQualityFlag> qualityFlags;

  /// What the file written tells of itself, per kind (the size of an eye, the meshes of a scene, the seed of a
  /// panorama)
  final ImmersiveResultDetails? details;

  /// Why it failed, and the words of the system or of the model
  final ImmersiveErrorCode? error;
  final String? message;
  final ConversionSkipReason? skipReason;

  /// The step of a long step of the engine under way, "step 12 of 28"; null when it tells none
  final int? step;
  final int? steps;

  /// The time left of the whole job, while it runs; null when nothing tells it
  final Duration? remaining;

  /// Why it still waits; null for a job that waits for its turn
  final ConversionWait? waitingFor;

  /// The memory of the graphics card when it was last asked, for [ConversionWait.graphicsMemory] and for a job that
  /// left the queue for it (ImmersiveErrorCode.gpuMemoryShort)
  final GpuShortfall? gpuShortfall;

  /// The user asked this job to keep waiting for the memory of the graphics card: it never leaves the queue for it
  final bool keepsWaiting;

  /// A splat scene: the images COLMAP placed, once it placed them (ImmersiveProgress.placed); "68 of 139 images placed
  /// in 3D: the scene may be incomplete" while it trains
  final SplatPlaced? placed;

  /// A splat scene: the photos or frames left out as blurred, once prepared (ImmersiveProgress.leftOut), named in the
  /// panel while the scene is made
  final SplatLeftOut? leftOut;

  /// The work folder a failure left until the next scene or a day (ImmersiveResult.keptFolder), named in the panel
  final String? keptFolder;

  /// A panorama: the pieces its generator runs in, the graphics card being short of memory
  /// (ImmersiveProgress.segments); "The graphics card is short of memory, so the generation runs in 27 pieces: slower,
  /// same result" while it generates. Null while it runs whole, and again when sd-cli goes back to one segment.
  final int? segments;

  /// An enhanced photo through Rebuild details: the phase of its tiles while it runs (ImmersiveProgress.tilePhase),
  /// [step] the tile under way and [steps] the tiles of the photo
  final ImmersiveTilePhase? tilePhase;

  /// Whether the job ended for the memory of the graphics card in a way Keep waiting answers: it left the queue after
  /// waiting for it (gpuMemoryShort), or its generator ran out of it and said what it read (gpuOutOfMemory with a
  /// GeneratorMemoryRead, lot 13c). Keep waiting puts it back to wait as long as it takes, in place of Retry.
  bool get canKeepWaiting =>
      state == ConversionState.failed &&
      kind.lane == ConversionLane.gpu &&
      (error == ImmersiveErrorCode.gpuMemoryShort ||
          (error == ImmersiveErrorCode.gpuOutOfMemory && GeneratorMemoryRead.of(message) != null));

  /// Whether a Retry would end the same way: a splat scene of too few images placed, whose images the mapper places
  /// the same way every time (69 and 69, 129 and 129 in the diagnosis of 3 November); the panel offers none (lot SPF2)
  bool get retryGivesTheSame => kind == ConversionKind.splatScene && error == ImmersiveErrorCode.notEnoughOverlap;

  ConversionPhase get phase => state.phase;

  /// From 0 to 1
  double get progress => perMille / 1000;

  /// A copy with the values given; [inputPath], [step], [steps], [remaining], [waitingFor], [gpuShortfall],
  /// [segments], [videoProgress], [videoMissing] and [videoDownload] are given as functions, so that they may go back
  /// to null; [placed], [leftOut] and [keptFolder] go back to null with [restarted] only. [source]: a 3D video of the
  /// server or of a share whose source was made again at Resume
  ConversionJob copyWith({
    ConversionSource? source,
    ConversionState? state,
    int? perMille,
    String? writtenPath,
    bool? replaced,
    String? existingVersionPath,
    int? eyeWidth,
    int? eyeHeight,
    bool? reduced,
    List<ReliefQualityFlag>? qualityFlags,
    ImmersiveResultDetails? details,
    ImmersiveErrorCode? error,
    String? message,
    ConversionSkipReason? skipReason,
    String? Function()? inputPath,
    int? Function()? step,
    int? Function()? steps,
    Duration? Function()? remaining,
    ConversionWait? Function()? waitingFor,
    GpuShortfall? Function()? gpuShortfall,
    bool? keepsWaiting,
    SplatPlaced? placed,
    SplatLeftOut? leftOut,
    String? keptFolder,
    int? Function()? segments,
    ImmersiveTilePhase? Function()? tilePhase,
    VideoJobProgress? Function()? videoProgress,
    VideoJobResult? videoDone,
    bool? yielding,
    VideoMissing? Function()? videoMissing,
    ({int copied, int? total})? Function()? videoDownload,
  }) => ConversionJob(
    id: id,
    source: source ?? this.source,
    batchIndex: batchIndex,
    batchSize: batchSize,
    target: target,
    kind: kind,
    parentId: parentId,
    inputPath: inputPath == null ? this.inputPath : inputPath(),
    quarterTurns: quarterTurns,
    reliefStrength: reliefStrength,
    existing: existing,
    whenExists: whenExists,
    state: state ?? this.state,
    perMille: perMille ?? this.perMille,
    writtenPath: writtenPath ?? this.writtenPath,
    replaced: replaced ?? this.replaced,
    existingVersionPath: existingVersionPath ?? this.existingVersionPath,
    eyeWidth: eyeWidth ?? this.eyeWidth,
    eyeHeight: eyeHeight ?? this.eyeHeight,
    reduced: reduced ?? this.reduced,
    qualityFlags: qualityFlags ?? this.qualityFlags,
    details: details ?? this.details,
    error: error ?? this.error,
    message: message ?? this.message,
    skipReason: skipReason ?? this.skipReason,
    step: step == null ? this.step : step(),
    steps: steps == null ? this.steps : steps(),
    remaining: remaining == null ? this.remaining : remaining(),
    waitingFor: waitingFor == null ? this.waitingFor : waitingFor(),
    gpuShortfall: gpuShortfall == null ? this.gpuShortfall : gpuShortfall(),
    keepsWaiting: keepsWaiting ?? this.keepsWaiting,
    fromVideo: fromVideo,
    splat: splat,
    placed: placed ?? this.placed,
    leftOut: leftOut ?? this.leftOut,
    keptFolder: keptFolder ?? this.keptFolder,
    segments: segments == null ? this.segments : segments(),
    tilePhase: tilePhase == null ? this.tilePhase : tilePhase(),
    video: video,
    videoProgress: videoProgress == null ? this.videoProgress : videoProgress(),
    videoDone: videoDone ?? this.videoDone,
    yielding: yielding ?? this.yielding,
    videoMissing: videoMissing == null ? this.videoMissing : videoMissing(),
    videoDownload: videoDownload == null ? this.videoDownload : videoDownload(),
    enhance: enhance,
  );

  /// The job as it was added, to run again; a chained job reads again what its parent makes then. [keepsWaiting]: it
  /// waits for the memory of the graphics card as long as it takes. A 3D video keeps where it stopped: Resume goes on
  /// from its work folder
  ConversionJob restarted({bool keepsWaiting = false}) => ConversionJob(
    id: id,
    source: source,
    batchIndex: batchIndex,
    batchSize: batchSize,
    target: target,
    kind: kind,
    parentId: parentId,
    inputPath: parentId == null ? inputPath : null,
    quarterTurns: quarterTurns,
    reliefStrength: reliefStrength,
    existing: existing,
    whenExists: whenExists,
    keepsWaiting: keepsWaiting,
    fromVideo: fromVideo,
    splat: splat,
    video: video,
    // A 3D video goes on from its work folder: where it stopped stays shown until its engine tells more
    perMille: video == null ? 0 : perMille,
    videoProgress: videoProgress,
    videoDownload: videoDownload,
    enhance: enhance,
  );

  @override
  String toString() => 'ConversionJob($id, ${kind.name}, ${source.name}, ${state.name})';
}
