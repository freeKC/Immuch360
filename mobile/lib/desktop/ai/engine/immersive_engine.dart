// The seam of one whole job of the AI features on a computer: a photo in, a file written to its .part file out
// (design-final 2026-10-26, section 2.7). The queue and the screens only know this interface, so they are built and
// tested with fakes (test/desktop/ai/fakes) before the real engines exist, and the native codec, then the engines of
// the later phases, plug in behind it without touching them.
//
// One sealed spec per kind of job (design-final 2026-10-27, sections 2.5 and 4.5): the 3D photo of phase 1
// (ImmersiveJob, also named SbsJob), the 3D scene (SceneJob, a list of sources for the day a scene is made from several
// photos, one today), the 360° panorama (PanoramaJob) and the 360° 3D panorama (StereoPanoramaJob). The engine of a
// kind runs the spec of that kind; its steps, each with the phase the screens show, are those of ImmersiveStage.of.
// A job ends with a result whose details are sealed per kind too.
//
// DartImmersiveEngine (lot A4b) chains the decoding, DepthBackend (ONNX Runtime), relief-v1 and SbsCodec in a worker
// isolate. No engine opens the original for writing or touches the final name: the caller renames the .part.
//
// The splat scene (store/m2/splat-maker-2026-11-01/plan-2026-11-01.md, lot SP0) is the first kind made from many
// sources: SplatJob names the photos, or the video, as members the engine reads one after the other, never all copied
// at once; its steps are those of the photos (or of the frames of the video), of COLMAP, of Brush and of the copy for
// the headset, its failures those of placing the photos and of the training, and its result the counts the panel tells.
//
// The enhanced photo of release 51 (EnhanceJob, enhance/enhance_engine.dart) reads one photo and writes the same
// picture sharper: its steps are the reading and the decoding, the loading of its models, the tiles of its model
// ("step 12 of 63"), the colour fix and the strength (pasteBack), the encoding and the writing.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:immich_mobile/desktop/ai/enhance/enhance_layout.dart';
import 'package:immich_mobile/desktop/ai/enhance/enhance_levels.dart';
import 'package:immich_mobile/desktop/library/isolate_cancel.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_format.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_xmp.dart';

/// The parts of a job the screens show: "Preparing", "Computing" with its percentage, "Finishing"
enum ImmersivePhase { preparing, computing, finishing }

/// The steps of a job, each with its phase. A job of one kind goes through those of [ImmersiveStage.of], in that
/// order, which is the order of this list: what a job reports never goes back.
enum ImmersiveStage {
  /// Every kind: the original read, then decoded (orientation and quarter turns applied)
  reading(ImmersivePhase.preparing),
  decoding(ImmersivePhase.preparing),

  /// A panorama: the field of view of the photo (EXIF, else the model of the geometry), the photo projected on the
  /// control frame, the models loaded, the generation, the seam joined, the upscale, the photo pasted back
  fieldOfView(ImmersivePhase.preparing),
  projection(ImmersivePhase.preparing),
  loadingModels(ImmersivePhase.computing),
  generating(ImmersivePhase.computing),
  seam(ImmersivePhase.computing),
  upscale(ImmersivePhase.computing),
  pasteBack(ImmersivePhase.finishing),

  /// A scene: the geometry, the layers cut at the breaks, the hidden bands filled in (region after region), the
  /// meshes, then the textures
  geometry(ImmersivePhase.computing),
  layers(ImmersivePhase.computing),
  inpaint(ImmersivePhase.computing),
  mesh(ImmersivePhase.computing),
  textures(ImmersivePhase.finishing),

  /// A 3D photo: the depth of the photo; a 360° 3D panorama: the depth of its tangent views, merged
  depth(ImmersivePhase.computing),
  panoramaDepth(ImmersivePhase.computing),

  /// A 3D photo and a 360° 3D panorama: the right eye (the percentage comes from its rows)
  rightEye(ImmersivePhase.computing),

  /// A splat scene: the photos prepared (turned, reduced, the blurred ones left out) or the frames taken from the
  /// video, each counted; then COLMAP on the processor, the points of each image, the matching (blocks of an exhaustive
  /// matching, images of a sequential one) and the mapping (the cameras placed); then Brush on the graphics card, its
  /// steps; then the copy for the headset, scaled and written as SPZ version 2 (and the .ply when asked)
  photos(ImmersivePhase.preparing),
  frames(ImmersivePhase.preparing),
  features(ImmersivePhase.computing),
  matching(ImmersivePhase.computing),
  mapping(ImmersivePhase.computing),
  training(ImmersivePhase.computing),
  splatCopy(ImmersivePhase.finishing),

  /// Every kind but the scene: the JPEG encoded; then every kind: the file written
  encoding(ImmersivePhase.finishing),
  writing(ImmersivePhase.finishing);

  const ImmersiveStage(this.phase);

  /// What the screens show for it
  final ImmersivePhase phase;

  /// The steps of the 3D photo of phase 1
  static const sbs = [reading, decoding, depth, rightEye, encoding, writing];

  /// The steps of a 3D scene
  static const scene = [reading, decoding, geometry, layers, inpaint, mesh, textures, writing];

  /// The steps of a 360° panorama
  static const panorama = [
    reading,
    decoding,
    fieldOfView,
    projection,
    loadingModels,
    generating,
    seam,
    upscale,
    pasteBack,
    encoding,
    writing,
  ];

  /// The steps of a 360° 3D panorama
  static const stereoPanorama = [reading, decoding, panoramaDepth, rightEye, encoding, writing];

  /// The steps of an enhanced photo: its model runs in [generating], tile after tile; the colour fix and the strength
  /// are [pasteBack]
  static const enhance = [reading, decoding, loadingModels, generating, pasteBack, encoding, writing];

  /// The steps of a splat scene: the sources read (a photo of the server copied, the sums of the photos), then the
  /// photos, or the frames of a video (SplatJob.stages keeps the one of its job, [splatOf]), COLMAP, Brush, the copy
  /// for the headset and the file written
  static const splat = [reading, photos, frames, features, matching, mapping, training, splatCopy, writing];

  /// The steps of a splat scene made from a video ([video]) or from photos: those of [splat] without the frames of a
  /// video for photos, without the photos for a video
  static List<ImmersiveStage> splatOf({required bool video}) => [
    for (final stage in splat)
      if (stage != (video ? photos : frames)) stage,
  ];

  /// The steps of a job that makes a file of [kind], in their order
  static List<ImmersiveStage> of(ImmersiveKind kind) => switch (kind) {
    ImmersiveKind.stereoPhoto => sbs,
    ImmersiveKind.volumetricScene => scene,
    ImmersiveKind.panorama360 => panorama,
    ImmersiveKind.stereoPanorama360 => stereoPanorama,
    ImmersiveKind.gaussianSplat => splat,
    ImmersiveKind.enhancedPhoto => enhance,
  };
}

/// Why a job did not end with a file
enum ImmersiveErrorCode {
  /// Asked to stop; nothing is left under the final name, the caller deletes the .part
  cancelled,

  /// The file could not be decoded (damaged, truncated)
  decodeFailed,

  /// A format this computer cannot read (HEIC on Linux, for example)
  unsupportedFormat,
  outOfMemory,

  /// The .part could not be written for a reason other than the two below
  writeFailed,

  /// No space left (ENOSPC 28, ERROR_DISK_FULL 112, ERROR_HANDLE_DISK_FULL 39): the queue pauses
  diskFull,

  /// The destination refuses new files
  readOnly,

  /// The original went away while it was read (a drive unplugged, a share gone)
  sourceLost,

  /// The depth model failed to load or to run; the message of ONNX Runtime goes with it
  modelFailed,

  /// A component is missing or damaged
  componentsMissing,

  /// No graphics card this job can run on (none found, too small, integrated and not allowed)
  gpuUnavailable,

  /// Other programs hold the memory of the graphics card ("Other apps use the graphics card memory: close games or 3D
  /// apps"). No engine of this version raises it: it was a generation that sd-cli cut into segments, which goes on
  /// since lot 13c (the same image, slower, measure of 5 November 2026); a job that finds the memory short waits, then
  /// ends as gpuMemoryShort, and a generation short of it even in segments as gpuOutOfMemory
  gpuBusy,

  /// The graphics card ran out of memory during the generation (told by the error output of the generator); for a
  /// panorama, even in segments: its message then starts with what sd-cli read of the card (GeneratorMemoryRead)
  gpuOutOfMemory,

  /// The memory free on the graphics card stayed below what the job needs for 30 s, after the app let go of what it
  /// could: the job left the queue rather than wait for ever, and the user may put it back to keep waiting
  gpuMemoryShort,

  /// The generator ended with an error; the end of its error output goes with it
  generatorFailed,

  /// The generator wrote nothing for 180 s and was stopped
  generatorStalled,

  /// The generated image was refused: grey, green left, wrong size
  outputRejected,

  /// The photo or the result is larger than the kind allows
  tooLarge,

  /// The 360° panorama has too little relief, or too much would be filled in: no 3D version is written
  notEnoughRelief,

  /// A splat scene: fewer usable photos or frames than SplatV1.minImages once the unreadable and the blurred ones are
  /// left out; the message is splatCountsMessage(usable, all)
  tooFewImages,

  /// COLMAP ended with an error (not a crash for want of memory, which is [outOfMemory]); the end of its error output
  /// goes with it
  posesFailed,

  /// COLMAP wrote nothing for SplatV1.colmapSilence and was stopped
  posesStalled,

  /// Too few images placed in 3D: fewer than SplatV1.minPlacedShare of them or than SplatV1.minPlaced, none when no
  /// two photos could be matched; the message is splatCountsMessage(placed, all)
  notEnoughOverlap,

  /// Brush ended with an error; the end of its error output goes with it
  trainingFailed,

  /// Brush wrote nothing for SplatV1.brushSilence and was stopped
  trainingStalled,
}

/// The counts a failure of a splat scene carries as its message: "12/150", the images it could use or place of those
/// it was given
String splatCountsMessage(int count, int all) => '$count/$all';

/// The counts of [message] (see [splatCountsMessage]), null when it holds none
(int count, int all)? splatCountsOf(String? message) {
  final match = RegExp(r'^(\d+)/(\d+)$').firstMatch(message ?? '');
  return match == null ? null : (int.parse(match.group(1)!), int.parse(match.group(2)!));
}

/// What the generator of a panorama read of the memory of its card when that memory ran short (lot 13c): the bytes
/// [free] on the card when it started and the [budget] it planned with (the auto-fit plan of sd-cli), and how many it
/// was [short] of for the part it could not place (its model manager, the line before the segment that failed), each
/// null when it did not say. A failure gpuOutOfMemory of the generator carries it as the first line of its message
/// ([message]), the generator's own lines after it, so that the panel says it and offers to keep waiting.
class GeneratorMemoryRead {
  const GeneratorMemoryRead({this.free, this.budget, this.short});

  final int? free;
  final int? budget;
  final int? short;

  static const _head = 'Generator memory read:';
  static const _mib = 1024 * 1024;

  /// What sd-cli keeps in reserve of the free memory it reads when it is given no budget (gpu_budget.dart,
  /// panoramaGeneratorReserve)
  static const reserve = 512 * _mib;

  /// The free memory the panel says: [free], or [budget] and sd-cli's [reserve] when they are less. sd-cli is given a
  /// budget on Windows only, the free memory the app read less the reserve, and its own [free] is Vulkan's figure there,
  /// which leaves other programs out: the panel would say "the generator read 7.0 GiB free" of a card short of
  /// memory. Without a budget given, sd-cli's budget is its free memory less the reserve, and this is [free] itself.
  int? get shownFree => switch ((free, budget)) {
    (final free?, final budget?) => math.min(free, budget + reserve),
    (final free, _) => free,
  };

  /// "Generator memory read: free 3584 MiB, budget 3072 MiB, short 15 MiB", the figures it has
  String get message => [
    _head,
    [
      if (free case final value?) 'free ${value ~/ _mib} MiB',
      if (budget case final value?) 'budget ${value ~/ _mib} MiB',
      if (short case final value?) 'short ${(value + _mib - 1) ~/ _mib} MiB',
    ].join(', '),
  ].join(' ');

  /// The figures at the head of [message] (see [message]), null when it carries none or not the free memory
  static GeneratorMemoryRead? of(String? message) {
    final head = message?.split('\n').first;
    if (head == null || !head.startsWith(_head)) {
      return null;
    }
    int? figure(String name) => switch (RegExp('\\b$name (\\d+) MiB').firstMatch(head)) {
      final match? => int.parse(match.group(1)!) * _mib,
      null => null,
    };
    final read = GeneratorMemoryRead(free: figure('free'), budget: figure('budget'), short: figure('short'));
    return read.free == null ? null : read;
  }

  @override
  bool operator ==(Object other) =>
      other is GeneratorMemoryRead && other.free == free && other.budget == budget && other.short == short;

  @override
  int get hashCode => Object.hash(free, budget, short);

  @override
  String toString() => message;
}

/// The original of a job: a file read in place, or bytes already copied (a server original, a file of a share)
class ImmersiveSource {
  const ImmersiveSource({required this.name, required this.size, required this.sha1, this.path, this.bytes})
    : assert(path != null || bytes != null, 'A source is a path or bytes');

  /// The name of the original, "salon.jpg"
  final String name;

  /// Its size in bytes
  final int size;

  /// The SHA-1 of its bytes in base64, written as SourceSha1
  final String sha1;

  /// The file to read, never opened for writing
  final String? path;

  /// Or its bytes
  final Uint8List? bytes;
}

/// The EXIF fields the 3D photo keeps: no make, no model, no thumbnail (a 2:1 picture with the make of a 360° camera
/// or of a DJI drone would be taken for a sphere), the orientation always 1
class ImmersiveExif {
  const ImmersiveExif({
    this.dateTimeOriginal,
    this.offsetTimeOriginal,
    this.latitude,
    this.longitude,
    this.altitude,
    this.software,
  });

  /// "2026:10:27 10:12:00", as the original wrote it
  final String? dateTimeOriginal;

  /// "+01:00"
  final String? offsetTimeOriginal;
  final double? latitude;
  final double? longitude;
  final double? altitude;

  /// "Immuch360 Desktop 3.3.0"
  final String? software;
}

/// What a job makes, one spec per kind: the queue builds the spec of the kind of a job, the engine of that kind runs
/// it. What every kind shares is here.
sealed class ImmersiveJobSpec {
  const ImmersiveJobSpec({
    required this.id,
    required this.partPath,
    required this.derivativeId,
    required this.creatorTool,
    required this.created,
    this.quarterTurns = 0,
    this.exif = const ImmersiveExif(),
  });

  /// The id of the job in the queue
  final String id;

  /// The quarter turns clockwise the user sees the photo with, applied after its EXIF orientation
  final int quarterTurns;

  /// Where the file goes: `.<final name>.<pid>-<n>.immuch360.part`, renamed by the caller
  final String partPath;
  final ImmersiveExif exif;

  /// The XMP fields the caller decides: DerivativeId, CreatorTool and Created
  final String derivativeId;
  final String creatorTool;
  final String created;

  /// The kind of file the job makes
  ImmersiveKind get kind;

  /// The files the job reads
  List<ImmersiveSource> get sources;

  /// The original the file made is a version of: its SourceName, SourceSize and SourceSha1
  ImmersiveSource get original => sources.first;

  /// The steps of the job, in their order
  List<ImmersiveStage> get stages => ImmersiveStage.of(kind);
}

/// One photo to make into a full side by side 3D photo (the name of phase 1; [SbsJob] in the specs of phases 2 and 3)
final class ImmersiveJob extends ImmersiveJobSpec {
  const ImmersiveJob({
    required super.id,
    required this.source,
    required super.partPath,
    required super.derivativeId,
    required super.creatorTool,
    required super.created,
    super.quarterTurns = 0,
    this.maxEyeWidth = ReliefV1.maxEyeWidth,
    this.parallax = ReliefV1.parallax,
    this.convergence = ReliefV1.convergence,
    this.relief = ReliefVersion.v1,
    super.exif = const ImmersiveExif(),
  });

  final ImmersiveSource source;

  /// A wider photo is reduced so that one eye is this wide at most, and the job says so
  final int maxEyeWidth;

  /// The settings of relief-v1, which relief-v2 keeps
  final double parallax;
  final double convergence;

  /// The right eye made: relief-v1, or relief-v2 ("Relief quality" in the settings)
  final ReliefVersion relief;

  @override
  ImmersiveKind get kind => ImmersiveKind.stereoPhoto;

  @override
  List<ImmersiveSource> get sources => [source];
}

/// The spec of a 3D photo, by the name of the specs of phases 2 and 3
typedef SbsJob = ImmersiveJob;

/// One photo, or the video, a splat scene is made from. The engine reads the members one after the other while it
/// prepares them ([load], then [release] once its own copy is made), so that 200 photos of a server are never copied at
/// once. The queue makes them from the sources of the dialog (lot SP6): a file of this computer read in place, an
/// original of the server downloaded to the work folder.
abstract interface class SplatMember {
  /// The name of the original, "DSCF4667.JPG"
  String get name;

  /// When it was taken, which orders the photos in time (the sequential matching of a video, 200 of 512 photos spread
  /// evenly); null when nothing tells it, the name then orders it
  DateTime? get taken;

  /// The camera that took it, "Canon EOS REBEL T3 18 mm 4272x2848": the photos of one camera share their intrinsics
  /// (one folder per camera for COLMAP); null when nothing tells it
  String? get camera;

  /// Reads, or copies, the original; throws a ConversionException as a source of the queue does
  Future<ImmersiveSource> load(NativeCancelFlag cancel);

  /// Deletes what [load] copied; nothing for a file read in place
  Future<void> release();
}

/// A member that says the SHA-1 of its original without reading it, in base64 as ImmersiveSource.sha1: an asset of the
/// server, whose checksum Immich gives. A Retry from the poses compares it with the sum kept instead of downloading the
/// original again; a member without one is read for its sum.
abstract interface class SplatMemberSum {
  /// Null when it is not known
  String? get knownSha1;
}

/// The settings of one splat scene, those of SplatV1 unless the measure M1 or the user says otherwise: the quality
/// chosen in the dialog (lot Q1, [SplatSettings.of]) sets the steps, the cap of the training, its definition and the
/// size the photos or the frames are prepared at ([photoLongSide])
class SplatSettings {
  const SplatSettings({
    this.subject = SplatSubject.place,
    this.quality = SplatQuality.headset,
    this.steps = SplatV1.steps,
    this.maxGaussians = SplatV1.maxGaussians,
    this.shDegree = SplatV1.shDegree,
    this.trainingResolution = SplatV1.trainingResolution,
    this.siftMaxImageSize = SplatV1.siftMaxImageSize,
    this.photoLongSide = SplatV1.photoLongSide,
    this.keepPly = false,
    this.headsetGaussians = SplatV1.headsetGaussians,
  });

  /// The settings of [quality]: Headset those of SplatV1; Detailed 30 000 steps, at most a million gaussians, the
  /// images prepared and trained at 1 920 pixels; Maximum the same at [maximumResolution] pixels (what the memory
  /// model gave for the source, splatMaximumResolution; 1 920 when null or less), with Brush's own ceiling
  factory SplatSettings.of(
    SplatQuality quality, {
    SplatSubject subject = SplatSubject.place,
    bool keepPly = false,
    int? maximumResolution,
  }) => switch (quality) {
    SplatQuality.headset => SplatSettings(subject: subject, keepPly: keepPly),
    SplatQuality.detailed => SplatSettings(
      subject: subject,
      quality: quality,
      steps: SplatV1.detailedSteps,
      maxGaussians: SplatV1.detailedMaxGaussians,
      trainingResolution: SplatV1.detailedResolution,
      photoLongSide: SplatV1.detailedResolution,
      keepPly: keepPly,
    ),
    SplatQuality.maximum => SplatSettings(
      subject: subject,
      quality: quality,
      steps: SplatV1.detailedSteps,
      maxGaussians: SplatV1.maximumMaxGaussians,
      trainingResolution: math.max(SplatV1.detailedResolution, maximumResolution ?? 0),
      photoLongSide: math.max(SplatV1.detailedResolution, maximumResolution ?? 0),
      keepPly: keepPly,
    ),
  };

  /// "What did you film?": a place or an object, which sets the scale
  final SplatSubject subject;

  /// "Quality": Headset, Detailed or Maximum
  final SplatQuality quality;
  final int steps;
  final int maxGaussians;
  final int shDegree;
  final int trainingResolution;
  final int siftMaxImageSize;

  /// The longest side of the photos and the frames prepared for COLMAP and Brush
  final int photoLongSide;

  /// "Also save a .ply for other 3D apps": the whole scene, at full precision, in the order of 3D Gaussian Splatting
  final bool keepPly;

  /// The most gaussians of the copy for the headset: the .spz itself for Headset, the copy beside it otherwise. Not in
  /// the key: the training is the same
  final int headsetGaussians;

  /// What makes two scenes of the same photos the same, with the sums of the photos: the key of a work folder kept for
  /// Retry (SplatV1.workKept). The quality and the size of the images prepared are in it: a folder of Headset holds
  /// images of 1 600 pixels, which Detailed would not train at 1 920
  String get key =>
      '${SplatV1.pipeline};${subject.name};$steps;$maxGaussians;$shDegree;$trainingResolution;'
      '$siftMaxImageSize;${quality.name};$photoLongSide';

  @override
  bool operator ==(Object other) =>
      other is SplatSettings &&
      other.subject == subject &&
      other.quality == quality &&
      other.steps == steps &&
      other.maxGaussians == maxGaussians &&
      other.shDegree == shDegree &&
      other.trainingResolution == trainingResolution &&
      other.siftMaxImageSize == siftMaxImageSize &&
      other.photoLongSide == photoLongSide &&
      other.keepPly == keepPly &&
      other.headsetGaussians == headsetGaussians;

  @override
  int get hashCode => Object.hash(
    subject,
    quality,
    steps,
    maxGaussians,
    shDegree,
    trainingResolution,
    siftMaxImageSize,
    photoLongSide,
    keepPly,
    headsetGaussians,
  );
}

/// One photo to make into a 3D scene, `<name>_scene3D.jpg` (scene-v1). [sources] holds one photo in version 1, never
/// none; a scene made from several, one day, comes through SceneBackend with the same spec. With [glbPartPath], the
/// engine also writes the scene as a .glb there. The app leaves it null: "Also save a .glb copy" copies the scene the
/// file carries once it is written, checked by its length and its SHA-256, outside the queue (SceneGlbCopies in
/// scene_glb_export.dart); only the tests of the engine give it.
final class SceneJob extends ImmersiveJobSpec {
  const SceneJob({
    required super.id,
    required this.sources,
    required super.partPath,
    required super.derivativeId,
    required super.creatorTool,
    required super.created,
    super.quarterTurns = 0,
    super.exif = const ImmersiveExif(),
    this.glbPartPath,
  });

  @override
  final List<ImmersiveSource> sources;
  final String? glbPartPath;

  @override
  ImmersiveKind get kind => ImmersiveKind.volumetricScene;
}

/// Photos or a video to make into a splat scene, `<name>_splat.spz` (splat-v1): [members] in the order of the time they
/// were taken, at most SplatV1.maxPhotos photos, or the video alone ([isVideo]). [lead] is the source the scene names
/// as its original, the first photo in time or the video, which the queue prepares as the source of every job; the
/// engine reads the others through [members]. With [plyPartPath], the engine also writes the same gaussians as a .ply
/// there ("Also save a .ply for other 3D apps"), renamed by the caller with the .spz; with [headsetPartPath], a scene of
/// Detailed or Maximum, the .spz holds the whole scene and the copy for the headset goes there (at most
/// SplatV1.headsetGaussians, the strongest ones, an object cropped first), renamed the same way. [timings] are the times of the
/// steps of a job of 150 images on this computer (AiTimings, lot SP6), from which the engine tells the time left of the
/// whole job; the defaults of the plan when the queue gives none.
final class SplatJob extends ImmersiveJobSpec {
  const SplatJob({
    required super.id,
    required this.lead,
    required this.members,
    required super.partPath,
    required super.derivativeId,
    required super.creatorTool,
    required super.created,
    this.isVideo = false,
    this.settings = const SplatSettings(),
    this.plyPartPath,
    this.headsetPartPath,
    this.timings = const {},
    this.plannedImages,
    super.exif = const ImmersiveExif(),
  });

  final ImmersiveSource lead;

  /// Never empty; the video alone for a video
  final List<SplatMember> members;
  final bool isVideo;
  final SplatSettings settings;
  final String? plyPartPath;

  /// The .part of the copy for the headset of a scene of Detailed or Maximum; null for Headset, whose .spz is that copy
  final String? headsetPartPath;

  /// The times of the steps of a job of 150 images, as this computer measured them
  final Map<ImmersiveStage, Duration> timings;

  /// The images the dialog counted and told the time of (SplatSelection.images): the engine starts its time from them,
  /// so that the panel says at first what the dialog said; null: splatPlannedImages
  final int? plannedImages;

  @override
  ImmersiveKind get kind => ImmersiveKind.gaussianSplat;

  @override
  List<ImmersiveSource> get sources => [lead];

  /// The steps of the splat scene without those of the other source: the frames of a video, or the photos
  @override
  List<ImmersiveStage> get stages => ImmersiveStage.splatOf(video: isVideo);
}

/// One photo to make into a 360° panorama generated beyond its edges, `<name>_360.jpg` (pano-v1): the transformer
/// [generator] (its catalogue id, the variant the gate chose), [steps] and the [seed] drawn for this job, and the
/// [graphicsBudget] of its generator on Windows, from the free memory of the card read just before it (gpu_budget.dart)
final class PanoramaJob extends ImmersiveJobSpec {
  const PanoramaJob({
    required super.id,
    required this.source,
    required super.partPath,
    required super.derivativeId,
    required super.creatorTool,
    required super.created,
    required this.generator,
    required this.steps,
    required this.seed,
    super.quarterTurns = 0,
    super.exif = const ImmersiveExif(),
    this.graphicsBudget,
  });

  final ImmersiveSource source;
  final String generator;
  final int steps;
  final int seed;

  /// The bytes of the card the generator is given on Windows (GeneratorRequest.graphicsBudget); null for what it
  /// reads itself
  final int? graphicsBudget;

  @override
  ImmersiveKind get kind => ImmersiveKind.panorama360;

  @override
  List<ImmersiveSource> get sources => [source];
}

/// A 360° panorama to make into its 3D version (relief-360-v1): [source] the equirectangular file read, a 360° photo
/// of the user or a panorama the app generated. For the latter, [photo] is the photo it was generated from, whose
/// version the 3D panorama is too, and [parent] the packet of the panorama (its region, its DerivativeId).
final class StereoPanoramaJob extends ImmersiveJobSpec {
  const StereoPanoramaJob({
    required super.id,
    required this.source,
    required super.partPath,
    required super.derivativeId,
    required super.creatorTool,
    required super.created,
    this.photo,
    this.parent,
    super.quarterTurns = 0,
    super.exif = const ImmersiveExif(),
  });

  final ImmersiveSource source;
  final ImmersiveSource? photo;
  final PanoramaXmp? parent;

  @override
  ImmersiveKind get kind => ImmersiveKind.stereoPanorama360;

  @override
  List<ImmersiveSource> get sources => [source];

  @override
  ImmersiveSource get original => photo ?? source;
}

/// One photo to make sharper by "Enhance (AI)" (release 51): [source] read, the same picture written at [level] with
/// [strength] percent of the model's result (0 to 100), the tiles of SeedVR2 and VOSR drawn with [seed]
final class EnhanceJob extends ImmersiveJobSpec {
  const EnhanceJob({
    required super.id,
    required this.source,
    required super.partPath,
    required super.derivativeId,
    required super.creatorTool,
    required super.created,
    required this.level,
    required this.strength,
    this.seed = 42,
    this.layout = EnhanceLayout.flat,
    super.quarterTurns = 0,
    super.exif = const ImmersiveExif(),
  });

  final ImmersiveSource source;
  final EnhanceLevel level;
  final int strength;
  final int seed;

  /// A 360° photo, a 3D photo, or a flat one (enhance_layout.dart, release 53)
  final EnhanceLayout layout;

  @override
  ImmersiveKind get kind => ImmersiveKind.enhancedPhoto;

  @override
  List<ImmersiveSource> get sources => [source];
}

/// How a splat scene was set upright (lot SPF2): an object on the plane it stands on, found under its cameras
/// (splat_scale.dart), or as COLMAP turned it (model_orientation_aligner by IMAGE-ORIENTATION, the median "down" of the
/// images: FreeKC's repeater of 3 November, filmed from above and with the phone turned, lay on its side)
enum SplatUpright {
  /// The plane the object stands on, level, the object on it
  supportPlane,

  /// The upright of COLMAP, kept: a place, or an object with nothing found under it
  imageOrientation,
}

/// The images of a splat scene COLMAP [placed] in 3D, of the [images] it was given
class SplatPlaced {
  const SplatPlaced(this.placed, this.images);

  final int placed;
  final int images;

  /// Fewer than SplatV1.incompleteShare of them: the scene is made all the same, said maybe incomplete
  bool get isIncomplete => images > 0 && placed < images * SplatV1.incompleteShare;

  @override
  bool operator ==(Object other) => other is SplatPlaced && other.placed == placed && other.images == images;

  @override
  int get hashCode => Object.hash(placed, images);

  /// Fewer than SplatV1.partialShare of them: the scene says which share it could not place
  bool get isPartial => images > 0 && placed < images * SplatV1.partialShare;

  @override
  String toString() => 'SplatPlaced($placed of $images)';
}

/// The photos or frames of a splat scene left out as blurred while they were prepared, and the [images] kept: told
/// with every progress from then on, so that the panel names them while the scene is made, not only at its end (the
/// Windows take of 2 December)
class SplatLeftOut {
  const SplatLeftOut(this.blurred, this.images);

  final int blurred;
  final int images;

  @override
  bool operator ==(Object other) => other is SplatLeftOut && other.blurred == blurred && other.images == images;

  @override
  int get hashCode => Object.hash(blurred, images);

  @override
  String toString() => 'SplatLeftOut($blurred blurred, $images kept)';
}

/// Where a job is: its step and how far, in thousandths of the whole job. A long step may also count what it goes
/// through, [step] of [steps] (the steps of a generation, the regions filled in), with the [remaining] time when the
/// engine can tell it: "step 12 of 28, about 3 min left". A splat scene tells the images COLMAP [placed] with every
/// progress once they are known, so that the panel warns of a scene that may be incomplete while it trains. The
/// generation of a panorama tells the [segments] its generator cut its work into, the card being short of memory
/// (GeneratorProgress.segments), so that the panel says why it runs slower.
/// The phase of the tiles of an enhanced photo through Rebuild details (seedvr2_dgl.dart): each tile read by the VAE,
/// its details made by the DiT, then written back
enum ImmersiveTilePhase { encode, sample, decode }

class ImmersiveProgress {
  const ImmersiveProgress(
    this.stage,
    this.perMille, {
    this.step,
    this.steps,
    this.remaining,
    this.placed,
    this.leftOut,
    this.segments,
    this.tilePhase,
  });

  final ImmersiveStage stage;

  /// 0 to 1000
  final int perMille;
  final int? step;
  final int? steps;
  final Duration? remaining;
  final SplatPlaced? placed;

  /// A splat scene: the photos or frames left out as blurred, once they were prepared
  final SplatLeftOut? leftOut;

  /// The pieces the generator runs in, null when it runs its work whole
  final int? segments;

  /// An enhanced photo through Rebuild details: the phase of its tiles, [step] the tile of the photo under way and
  /// [steps] its tiles; null for the other kinds and levels
  final ImmersiveTilePhase? tilePhase;

  @override
  bool operator ==(Object other) =>
      other is ImmersiveProgress &&
      other.stage == stage &&
      other.perMille == perMille &&
      other.step == step &&
      other.steps == steps &&
      other.remaining == remaining &&
      other.placed == placed &&
      other.leftOut == leftOut &&
      other.segments == segments &&
      other.tilePhase == tilePhase;

  @override
  int get hashCode => Object.hash(stage, perMille, step, steps, remaining, placed, leftOut, segments, tilePhase);

  @override
  String toString() => 'ImmersiveProgress($stage, $perMille${steps == null ? '' : ', $step of $steps'})';
}

/// What a finished job tells of the file it wrote, one kind per kind of job
sealed class ImmersiveResultDetails {
  const ImmersiveResultDetails();
}

/// A 3D photo: the size of one eye, and whether the photo was reduced to the cap of an eye
final class SbsResultDetails extends ImmersiveResultDetails {
  const SbsResultDetails({required this.eyeWidth, required this.eyeHeight, this.reduced = false});

  final int eyeWidth;
  final int eyeHeight;
  final bool reduced;
}

/// A 3D scene: its meshes, vertices and triangles, its zone, its comfort scale, the part of the photo filled in and
/// its field of view
final class SceneResultDetails extends ImmersiveResultDetails {
  const SceneResultDetails({
    required this.meshes,
    required this.vertices,
    required this.triangles,
    required this.safe,
    required this.scale,
    required this.hiddenFraction,
    required this.fieldOfView,
  });

  final int meshes;
  final int vertices;
  final int triangles;
  final SceneSafeZone safe;
  final double scale;
  final double hiddenFraction;
  final double fieldOfView;
}

/// A 360° panorama: its size, the seed and the steps of its generation, the part of the sphere the photo covers
final class PanoramaResultDetails extends ImmersiveResultDetails {
  const PanoramaResultDetails({
    required this.width,
    required this.height,
    required this.seed,
    required this.steps,
    required this.sourceCoverage,
  });

  final int width;
  final int height;
  final int seed;
  final int steps;
  final double sourceCoverage;
}

/// A 360° 3D panorama: the size of its frame (both eyes) and the part of the right eye filled in
final class StereoPanoramaResultDetails extends ImmersiveResultDetails {
  const StereoPanoramaResultDetails({required this.width, required this.height, required this.filledFraction});

  final int width;
  final int height;
  final double filledFraction;
}

/// An enhanced photo: its size (that of its original), its level and strength, the model, and what the run noticed
/// that the panel says: [fellBack] when the engine said part of its work fell back to the processor
final class EnhanceResultDetails extends ImmersiveResultDetails {
  const EnhanceResultDetails({
    required this.width,
    required this.height,
    required this.level,
    required this.strength,
    required this.model,
    this.fellBack = false,
  });

  final int width;
  final int height;
  final EnhanceLevel level;
  final int strength;
  final String model;
  final bool fellBack;
}

/// A splat scene: its [gaussians] in the .spz (whose bytes are those of ImmersiveResult.bytesWritten), the [images] it
/// was trained from and how many of them COLMAP [placed] ("Done: 150,000 gaussians, 3.6 MB, from 150 of 150 photos";
/// "24 of 150 photos could not be placed"), photos or frames of a video ([fromVideo]), the frames left out as
/// [blurred], the scale written ([scale], metres a unit of COLMAP) for what was filmed ([subject]), how it was set
/// [upright], the gaussians of an object's scene the copy for the headset left out around it ([cropped]), and the size
/// of the .ply when one was written (the whole scene). A scene of Detailed or Maximum ([quality]) has its copy for the
/// headset beside the .spz: [headsetGaussians] and [headsetBytes] (the .spz then holds the whole scene, [gaussians])
final class SplatResultDetails extends ImmersiveResultDetails {
  const SplatResultDetails({
    required this.gaussians,
    required this.images,
    required this.placed,
    required this.subject,
    required this.scale,
    this.fromVideo = false,
    this.blurred = 0,
    this.shDegree = SplatV1.shDegree,
    this.plyBytes,
    this.upright = SplatUpright.imageOrientation,
    this.cropped = 0,
    this.quality = SplatQuality.headset,
    this.headsetGaussians,
    this.headsetBytes,
  });

  final int gaussians;
  final int images;
  final int placed;
  final SplatSubject subject;
  final double scale;
  final bool fromVideo;
  final int blurred;
  final int shDegree;
  final int? plyBytes;

  /// How the scene was set upright: an object on the plane under it, or as COLMAP turned it
  final SplatUpright upright;

  /// The gaussians of the scene of an object the copy for the headset left out, so that the headset opens it as an
  /// object in front of the user (review of lot SPF2); 0 when that copy holds the whole scene
  final int cropped;

  /// The quality chosen in the dialog
  final SplatQuality quality;

  /// The gaussians and the bytes of the copy for the headset beside the .spz; null when the .spz is that copy
  final int? headsetGaussians;
  final int? headsetBytes;

  /// Whether the copy for the headset is a file of its own beside the .spz
  bool get hasHeadsetCopy => headsetGaussians != null;

  /// The gaussians of the whole scene, those of the .ply when one was written: those of the .spz when it holds the
  /// whole scene, else the copy for the headset and what the crop left out
  int get sceneGaussians => hasHeadsetCopy ? gaussians : gaussians + cropped;

  /// The gaussians of the copy for the headset, the .spz or the file beside it
  int get headsetCount => headsetGaussians ?? gaussians;

  /// The same details without the .ply, which could not be saved
  SplatResultDetails withoutPly() => SplatResultDetails(
    gaussians: gaussians,
    images: images,
    placed: placed,
    subject: subject,
    scale: scale,
    fromVideo: fromVideo,
    blurred: blurred,
    shDegree: shDegree,
    upright: upright,
    cropped: cropped,
    quality: quality,
    headsetGaussians: headsetGaussians,
    headsetBytes: headsetBytes,
  );

  /// The same details without the copy for the headset, which could not be saved
  SplatResultDetails withoutHeadsetCopy() => SplatResultDetails(
    gaussians: gaussians,
    images: images,
    placed: placed,
    subject: subject,
    scale: scale,
    fromVideo: fromVideo,
    blurred: blurred,
    shDegree: shDegree,
    plyBytes: plyBytes,
    upright: upright,
    quality: quality,
  );

  /// The images COLMAP could not place, left out of the scene
  int get leftOut => images - placed;

  /// Whether enough of them were left out to say so (fewer than SplatV1.partialShare placed)
  bool get isPartial => images > 0 && placed < images * SplatV1.partialShare;

  /// Whether so few were placed that the scene may be incomplete (fewer than SplatV1.incompleteShare)
  bool get isIncomplete => SplatPlaced(placed, images).isIncomplete;
}

/// How a job ended
class ImmersiveResult {
  /// A 3D photo written
  const ImmersiveResult.done({
    required int this.eyeWidth,
    required int this.eyeHeight,
    required int this.bytesWritten,
    this.reduced = false,
    this.qualityFlags = const [],
    this.stageTimes = const {},
  }) : error = null,
       message = null,
       _made = null,
       afterSaved = null,
       keptFolder = null;

  /// A file of another kind written, with what it tells of itself
  const ImmersiveResult.made({
    required ImmersiveResultDetails details,
    required int this.bytesWritten,
    this.qualityFlags = const [],
    this.stageTimes = const {},
    this.afterSaved,
  }) : _made = details,
       error = null,
       message = null,
       eyeWidth = null,
       eyeHeight = null,
       reduced = false,
       keptFolder = null;

  const ImmersiveResult.failed(
    ImmersiveErrorCode this.error, {
    this.message,
    this.stageTimes = const {},
    this.keptFolder,
  }) : eyeWidth = null,
       eyeHeight = null,
       bytesWritten = null,
       reduced = false,
       qualityFlags = const [],
       _made = null,
       afterSaved = null;

  final ImmersiveResultDetails? _made;

  /// What the file written tells of itself; null for a failure
  ImmersiveResultDetails? get details {
    final width = eyeWidth;
    final height = eyeHeight;
    if (width != null && height != null) {
      return SbsResultDetails(eyeWidth: width, eyeHeight: height, reduced: reduced);
    }
    return _made;
  }

  /// Null when the .part holds the 3D photo
  final ImmersiveErrorCode? error;

  /// What went wrong, in the words of the system, of ONNX Runtime or of the generator (the end of its error output),
  /// for the logs and the details of the job
  final String? message;

  /// The size of one eye of the 3D photo written; null for another kind
  final int? eyeWidth;
  final int? eyeHeight;
  final int? bytesWritten;

  /// The photo was wider than the cap of one eye and was reduced
  final bool reduced;
  final List<ReliefQualityFlag> qualityFlags;

  /// How long each step took
  final Map<ImmersiveStage, Duration> stageTimes;

  /// The work folder a failure leaves for a day, for Retry and for a diagnosis (a splat scene: its images, and the
  /// database and the models of COLMAP); null when none stays
  final String? keptFolder;

  /// What the engine keeps for this job until its file is saved, let go once the queue saved it (renamed, or dropped
  /// for a name taken): the work folder of a splat scene, which a Retry starts again from when the file could not be
  /// written. Null when the engine keeps nothing; never throws.
  final Future<void> Function()? afterSaved;

  bool get isDone => error == null;
}

/// Runs whole jobs of one kind, one at a time
abstract interface class ImmersiveEngine {
  /// Makes the file of [job] into [ImmersiveJobSpec.partPath]. Each engine runs the spec of its kind (the parameter is
  /// covariant: the queue gives each engine the jobs of its kind only). [cancel] is read between two steps and inside
  /// the long ones (every 64 rows of the right eye, between two regions filled in, between two steps of a
  /// generation); a run of ONNX Runtime is stopped by its RunOptions (lot C1). [onProgress] hears each step and the
  /// progress inside the long ones. Never throws: a failure is a [ImmersiveResult.failed].
  Future<ImmersiveResult> run(
    covariant ImmersiveJobSpec job, {
    required NativeCancelFlag cancel,
    void Function(ImmersiveProgress progress)? onProgress,
  });

  /// Frees the model and the worker; the engine is not used after
  Future<void> dispose();
}
