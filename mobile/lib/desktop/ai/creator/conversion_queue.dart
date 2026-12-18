// The queue of the AI conversions of a computer (design-final 2026-10-26, section 2.6; design-final 2026-10-27,
// sections 2.5 and 4.5), on the model of NetworkUploadNotifier: one queue for the whole app. Each job has its own state
// and result, and the failure of one never stops the others (spec 5.4). A job is cancelled, retried, or cleared once
// it ended; "Retry failed" and "Cancel all" act on the whole queue.
//
// Each kind of job (ConversionKind) runs on the engine of its kind (ConversionEngine), given the spec of its kind only.
// Two lanes, one job at a time on each: the processor (3D photos, 3D scenes, 360° 3D panoramas), where one photo
// already takes every core but two, and the graphics card (360° panoramas), so that a generation of several minutes
// never holds the 3D photos back. A job starts beside the one of the other lane only when the memory free holds both
// (memory_probe.dart), counting what that job may still take: all its need until its models run, a panorama that reads
// its photo having taken nothing yet. It waits otherwise, looked at again every few seconds, and starts at the latest
// when the other ends.
//
// The 3D version of a panorama is chained after it: it waits for the panorama, is made from the file the panorama job
// wrote (or the version with the same settings it found), as a version of the photo, and is skipped with its reason
// when the panorama was not made; Retry of the panorama runs it again too. A panorama the app generated, chosen by
// itself later ("Make the 3D version"), gives a version of its photo the same way, from the packet it carries.
//
// A disk full fails its job (its .part deleted) and pauses the queue, both lanes: nothing new starts until the user
// frees some space and Resume runs that photo again. A photo that already has a version of the kind with the same
// settings is skipped by default; the batch may make a new version instead (a panorama then draws a new seed), or
// replace that version when it is in the destination folder. The original is never opened for writing: the engine
// writes a .part, and the writer of the versions renames it at the end (lot A5b). The writer alone decides whether a
// file may be replaced, by reading it again just before the rename: the queue has no rule of its own for that.
//
// A job tells "step 12 of 28" when its engine does, and its time left: the time the step tells (a generation), else
// the times of the steps on this computer (AiTimings), which each job done keeps up to date in desktop_ai.json. A
// panorama whose generator runs in segments, the card being short of memory, tells how many (ConversionJob.segments).
//
// Before a job of the graphics card starts, the card is asked again for the memory it has free (lot C6,
// gpu_budget.dart): short, the job waits with the figures, the lane of the graphics card with it (a second panorama
// would only wait the same), the processor lane going on; the card is asked again a little later, or at once when the
// user asks (checkGraphicsCardAgain), and a card gone fails the job. Since issue #13, the app first lets go of what it
// holds of the card (its paused videos, its cached pictures: graphics_release.dart), once per job, and when it closed
// video players, asks the card again every few seconds while their memory comes back, until the generator would run
// whole (one segment, twice as fast as near the floor: GpuBudgetReady.whole) or the time is up; on Windows, the free
// memory of its last answer less the reserve of sd-cli is the budget its generator is given (panoramaGeneratorBudget:
// sd-cli's own reading there leaves other programs out), and on Linux sd-cli reads the card itself. A wait that
// cannot end does not last: 30 s after the lane first showed the figures of the wait, the job leaves the queue with
// them (gpuMemoryShort), and the panoramas waiting behind it at their first answer, without a release nor a settle,
// unless the user asked a job to keep waiting (keepWaiting).
//
// The queue does not survive the window: closing it asks first (close_guard.dart, reasons "conversions" and
// "generation"), and the journal of the .part files cleans up what a quit left.
//
// A splat scene (plan 2026-11-01, lot SP6) is one job for a whole selection, photos or one video (addSplat): on the lane
// of the graphics card, since its training holds the card, its poses running on the processor meanwhile; its card asked
// with its own need (2.5 GiB free on a dedicated card, gpuNeedOf); its spec given its photos or its video, its settings
// and the times of its steps on this computer, from which its engine tells the time left of the whole job. Its .spz is
// the file of the job (the copy for the headset for Headset, the whole scene for Detailed and Maximum); "Also save a
// .ply for other 3D apps" adds a second .part, and Detailed and Maximum a third for the copy for the headset
// ("salon_splat.headset.spz", lot Q1), each put beside the .spz under the same name by a writer that writes companions
// (ConversionCompanionOutput), and dropped with it. Its engine
// keeps its work folder until the file is saved (ImmersiveResult.afterSaved): a destination that refuses the file
// leaves the poses and the training for Retry.
//
// A 3D video (release 49, store/m2/release-49/lots/video3d-plan.md, sections 2 and 4.5) is a job of the processor lane
// run by its own engine (ConversionTools.video): hours of work in segments of about 30 s, its work folder beside its
// MP4. Its progress is its frames, its segments and its pace; Pause stops it with its work kept (the state paused) and
// Resume goes on from there, as Retry of one that failed does; Cancel, or Discard of one paused, deletes its work. While
// it runs, a 3D photo asked meanwhile does not wait hours: between two windows of the model the video lets the photos of
// the processor lane go first, its session kept, when the memory free holds them beside it. Each video not finished is
// kept in video_jobs.json of the support folder, so that the next start offers to resume it (restoreVideoJobs); a quit
// loses at most the segment under way. A video that cannot be made 3D (a 360° video, interlaced...) is skipped with its
// reason, its work deleted. Cancel all pauses a video with work done rather than deleting it. A video whose original or
// destination folder is not there (moved, renamed, a drive or a share of the NAS not connected) is paused with its work
// and its record kept, and says what it waits for. A video of the server or of a share is queued as any other: its
// first step downloads its original beside its work folder (video_original_copy.dart), its bytes told in its row, Pause
// and Resume going on with the download, the free space read first; the copy is deleted with its work once the 3D
// video is made, stopped, refused or discarded, and the next start makes its source again (ConversionTools
// .remoteVideoSource) to go on with a download a quit stopped.
//
// An enhanced photo of "Enhance (AI)" (release 51) is a job of one of three kinds, by its level: Sharpen and Rebuild
// details on the lane of the graphics card (each asking the card with its own need, enhance_gpu.dart), Natural on the
// processor (its memory told by its level, enhance_plan.dart). Its settings (level and strength) go with the job. It
// always makes a new version beside the others. Pause stops one under way at its next check (a tile of its model) or
// keeps one waiting out of the queue: the state paused, Resume running the photo again from its start, as Retry does.
// On a Mac with an Apple chip (release 53, ConversionTools.unifiedMemory) the GPU shares the memory of the computer and
// macOS gives no figure of the memory free: the levels of the graphics ask no card (the gate checked the memory of the
// Mac, enhance_plan.dart), and an enhanced photo runs beside a job of the other lane only when the memory of the Mac
// holds both whole, macOS and the app apart (enhanceFitsBesideOnUnifiedMemory); otherwise it waits for that job.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/desktop/ai/creator/collisions.dart';
import 'package:immich_mobile/desktop/ai/creator/conversion_job.dart';
import 'package:immich_mobile/desktop/ai/creator/existing_version_finder.dart';
import 'package:immich_mobile/desktop/ai/creator/original_bytes.dart';
import 'package:immich_mobile/desktop/ai/engine/immersive_engine.dart';
import 'package:immich_mobile/desktop/ai/enhance/enhance_gpu.dart';
import 'package:immich_mobile/desktop/ai/enhance/enhance_levels.dart';
import 'package:immich_mobile/desktop/ai/enhance/enhance_plan.dart';
import 'package:immich_mobile/desktop/ai/gpu/gpu_budget.dart';
import 'package:immich_mobile/desktop/ai/gpu/graphics_release.dart';
import 'package:immich_mobile/desktop/ai/hardware_gate.dart';
import 'package:immich_mobile/desktop/ai/memory_probe.dart';
import 'package:immich_mobile/desktop/ai/settings/desktop_ai_settings.dart';
import 'package:immich_mobile/desktop/ai/splat/splat_quality.dart';
import 'package:immich_mobile/desktop/ai/splat/splat_scene_photo.dart';
import 'package:immich_mobile/desktop/ai/video3d/video_engine.dart';
import 'package:immich_mobile/desktop/ai/video3d/video_estimates.dart' show sphereJobMemoryBytes, videoPaceKey;
import 'package:immich_mobile/desktop/ai/video3d/video_jobs.dart';
import 'package:immich_mobile/desktop/ai/video3d/video_original_copy.dart';
import 'package:immich_mobile/desktop/library/isolate_cancel.dart';
import 'package:immich_mobile/domain/models/ai_immersive/derived_file_rule.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_format.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_xmp.dart';
import 'package:immich_mobile/domain/models/ai_immersive/relief_strength.dart';
import 'package:immich_mobile/domain/models/ai_immersive/stereo_photo_xmp.dart';
import 'package:immich_mobile/domain/services/ai_immersive/ai_components_service.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _log = Logger('ConversionQueue');

/// What became of a version at the end of its job, as the writer tells it (SaveOutcome of the writer of lot A5b)
enum ConversionSaveOutcome {
  /// Under its name, or the first free "name (n)" of it
  saved,

  /// In place of an earlier 3D photo of ours
  replaced,

  /// Not kept: the name was taken and the user chose to skip such files
  skipped,
}

/// The file a job ended with
class ConversionSaved {
  const ConversionSaved({required this.path, required this.outcome});

  /// The 3D photo; for a skipped one, the file that was already there
  final String path;
  final ConversionSaveOutcome outcome;
}

/// Where the 3D photos are written (lot A5b): a .part with a dot name in the destination folder, kept in the journal
/// of partial files while it is written, then renamed onto the final name, reserved only at the end
abstract interface class ConversionOutput {
  /// The .part of [job] in the folder of its target (the check of the dialog may have made it already). Throws a
  /// [ConversionException]: readOnly, diskFull or writeFailed.
  Future<String> begin(ConversionJob job);

  /// Puts [partPath] under the final name of [job], in the folder of its target and nowhere else, as [whenExists] says
  /// when that name is taken, and tells what it did: keepBoth takes the first free "name (n)"; replace takes the place
  /// of [replaceName] (a file of that folder, the final name when null) only when it is a 3D photo of ours made from
  /// [original] (its sum, else its name and size) with its DerivativeId, read again just before, and keeps both
  /// otherwise; skip leaves the file there and deletes the .part. [original] itself is never replaced. This is
  /// SafeWriter.commit of lot A5b, with the same rule for a file that may be replaced.
  ///
  /// Throws a [ConversionException] as [begin], and the queue discards the .part then. The writer of A5b throws
  /// CreatorWriteException: its adapter gives failure.errorCode in a ConversionException, or a disk full at the rename
  /// would end as writeFailed and no longer pause the queue.
  Future<ConversionSaved> finish(
    ConversionJob job,
    String partPath, {
    required ImmersiveSource original,
    required AiWhenExists whenExists,
    String? replaceName,
  });

  /// Deletes [partPath] and forgets it; nothing when it is gone already
  Future<void> discard(String partPath);
}

/// A writer that also writes the companion of a version: a file of another extension beside it, under the same name
/// (the .ply of a splat scene beside its .spz, and the copy for the headset of a scene of Detailed or Maximum,
/// "salon_splat.headset.spz": [companionNameBeside])
abstract interface class ConversionCompanionOutput {
  /// The .part of the companion of [job] named [fileName], in the folder of its target. Throws a ConversionException as
  /// ConversionOutput.begin.
  Future<String> beginCompanion(ConversionJob job, String fileName);

  /// Puts [partPath] beside [versionPath], the version of [job] just saved, under its name with the end of the name of
  /// the companion ([companionNameBeside]), or the first free "name (n)" of it; returns where it went. Throws a ConversionException; the caller then
  /// discards the .part with ConversionOutput.discard.
  Future<String> finishCompanion(
    ConversionJob job,
    String partPath, {
    required String versionPath,
    required ImmersiveSource original,
  });
}

/// The name of a companion begun as [companionName] for the target [targetName], beside the version saved as
/// [versionName]: the name of the version without its extension, then what follows the stem of the target in the name
/// of the companion ("salon_splat (1).headset.spz" for "salon_splat.headset.spz" beside "salon_splat (1).spz"), or its
/// extension alone when the companion is named otherwise ("salon_splat (1).ply")
String companionNameBeside(String versionName, {required String companionName, required String targetName}) {
  final stem = p.basenameWithoutExtension(targetName);
  final end = companionName.startsWith(stem) && companionName.length > stem.length
      ? companionName.substring(stem.length)
      : p.extension(companionName);
  return '${p.basenameWithoutExtension(versionName)}$end';
}

/// The engine of one kind of job and what the queue asks before it runs one: the key of the settings the file would
/// carry, to find a version made with the same settings, and for a panorama the generator and its steps. The 3D photo
/// has its own (ConversionTools.engine); desktop_conversion_tools.dart registers the others, the tests the fakes.
class ConversionEngine {
  const ConversionEngine({
    required this.engine,
    required this.settingsKey,
    this.reliefSettingsKey,
    this.generator,
    this.steps,
  });

  /// Runs the specs of this kind only
  final ImmersiveEngine engine;

  /// The settingsKey the XMP of the file of a job would carry, the job reading [source] (the original, or the panorama
  /// of a chained job) with [quarterTurns]; null when it cannot be told before the run: no version is looked for then
  final FutureOr<String?> Function(ImmersiveSource source, int quarterTurns) settingsKey;

  /// The settingsKey of a 3D photo made with the relief [strength] of its job; null for the kinds that have no relief
  /// strength, whose key is [settingsKey]
  final FutureOr<String?> Function(ImmersiveSource source, int quarterTurns, ReliefStrength strength)?
  reliefSettingsKey;

  /// The settingsKey the file of [job] would carry, the job reading [source]
  FutureOr<String?> settingsKeyOf(ConversionJob job, ImmersiveSource source) {
    final relief = reliefSettingsKey;
    return relief == null
        ? settingsKey(source, job.quarterTurns)
        : relief(source, job.quarterTurns, job.reliefStrength);
  }

  /// A panorama: the transformer by its catalogue id (the variant the gate chose) and the steps of the generation
  final String? generator;
  final int? steps;
}

/// What the queue runs with, given by the AI screens (lot A5c): the engine of the 3D photos (A4b) and those of the
/// other kinds, the writer of the versions (A5b), the finder of the versions with the library index (A6a), the memory
/// of the computer and the settings that keep the times of the steps. The tests give fakes.
class ConversionTools {
  ConversionTools({
    required this.engine,
    required this.output,
    required this.finder,
    required this.creatorTool,
    this.software,
    this.depthModelSha256 = depthModelOnnxSha256,
    this.engines = const {},
    this.memory = const SystemMemoryProbe(),
    this.memoryRecheck = const Duration(seconds: 5),
    this.gpuBudget,
    this.gpuRecheck = const Duration(seconds: 15),
    this.releaseGraphics,
    this.gpuSettle = const Duration(seconds: 10),
    this.gpuSettlePoll = const Duration(seconds: 2),
    this.gpuGiveUp = const Duration(seconds: 30),
    this.settings,
    this.processors,
    this.video,
    this.videoJobs,
    this.appVersion = '',
    this.freeSpace,
    this.remoteVideoSource,
    this.unifiedMemory = false,
    this.splatPhoto,
    DateTime Function()? now,
    String Function()? newDerivativeId,
    int Function()? newSeed,
  }) : now = now ?? DateTime.now,
       newDerivativeId = newDerivativeId ?? StereoPhotoXmp.newDerivativeId,
       newSeed = newSeed ?? _randomSeed;

  /// The engine of the 3D photos
  final ImmersiveEngine engine;

  /// The engines of the other kinds; one given for the 3D photo takes the place of [engine]
  final Map<ConversionKind, ConversionEngine> engines;
  final ConversionOutput output;
  final ExistingVersionFinder finder;

  /// xmp:CreatorTool, "Immuch360 Desktop 3.3.0 (windows)", and the EXIF Software, "Immuch360 Desktop 3.3.0"
  final String creatorTool;
  final String? software;

  /// The model the engine of the 3D photos runs, part of the settings a 3D photo is compared on
  final String depthModelSha256;

  /// The memory of the computer, read before a job starts beside one of the other lane, and how often a job that
  /// waits for it reads it again
  final MemoryProbe memory;
  final Duration memoryRecheck;

  /// Asked before each job of the graphics card whether the card has the memory free for it now, and how often a job
  /// that waits for it asks again; null in the tests and builds that give none: such a job starts as any other
  final GpuBudget? gpuBudget;
  final Duration gpuRecheck;

  /// Lets go of what the app holds of the graphics card before a job of it (graphics_release.dart); null: nothing is
  /// let go. When players were closed, the card is asked again every [gpuSettlePoll] for [gpuSettle] at most while
  /// their memory comes back, until it has enough free for the preferred way. A release that takes longer than
  /// [gpuSettle] is not waited for.
  final Future<GraphicsRelease> Function()? releaseGraphics;
  final Duration gpuSettle;
  final Duration gpuSettlePoll;

  /// How long the lane of the graphics card waits for its memory, from the first answer whose figures are shown,
  /// before the job leaves the queue (unless the user asked it to keep waiting)
  final Duration gpuGiveUp;

  /// Where the times of the steps are kept (desktop_ai.json); null: the timings of the design only, nothing kept
  final DesktopAiSettingsStore? settings;

  /// The processors of the computer, which the default times of a splat scene follow (AiTimings); null for the defaults
  /// as measured
  final int? processors;
  final DateTime Function() now;
  final String Function() newDerivativeId;

  /// The seed of a panorama, drawn for each job: "Make a new version" gives another panorama
  final int Function() newSeed;

  /// The engine of the 3D videos; null in the builds and tests that make none
  final VideoJobEngine? video;

  /// video_jobs.json, the 3D videos not finished; null: nothing kept for the next start
  final VideoJobsStore? videoJobs;

  /// The version of the app, written into each 3D video
  final String appVersion;

  /// Reads the free space of a drive, before the original of a 3D video is downloaded; null: not read
  final AiFreeSpaceReader? freeSpace;

  /// Makes again the source of a 3D video of the server or of a share from what video_jobs.json kept of it
  /// (DownloadableOriginal.descriptor), at the next start; null, or null for it: its download cannot go on
  final DownloadableOriginal? Function(Map<String, Object?> descriptor)? remoteVideoSource;

  /// Whether the graphics share the memory of the computer, which says no figure of its memory free: a Mac with an
  /// Apple chip (see the top of this file)
  final bool unifiedMemory;

  /// Writes the photo of a splat scene beside its .spz, which shows the scene in the Photos grid
  /// (splat_scene_photo.dart); null in the tests and builds that write none
  final SplatScenePhotoMaker? splatPhoto;

  late final _sbs = ConversionEngine(
    engine: engine,
    settingsKey: (source, quarterTurns) async => versionSettingsKey(
      depthModelSha256: depthModelSha256,
      quarterTurns: quarterTurns,
      relief: await reliefVersion(),
    ),
    // A 3D photo: the relief pipeline of "Relief quality" and the parallax of the job's relief strength both go into
    // its key, so a version is skipped only when one with the same pipeline and strength exists
    reliefSettingsKey: (source, quarterTurns, strength) async => versionSettingsKey(
      depthModelSha256: depthModelSha256,
      parallax: strength.parallax,
      quarterTurns: quarterTurns,
      relief: await reliefVersion(),
    ),
  );

  /// "Relief quality" of the 3D photos now (desktop_ai.json); relief-v1 without a store of settings (the tests, the
  /// builds that keep none) and when it cannot be read
  Future<ReliefVersion> reliefVersion() async {
    final store = settings;
    if (store == null) {
      return ReliefVersion.v1;
    }
    try {
      return (await store.read()).reliefVersion;
    } catch (error) {
      _log.warning('The relief quality could not be read: $error');
      return ReliefVersion.v1;
    }
  }

  /// The engine of the jobs of [kind], null when this build has none
  ConversionEngine? engineFor(ConversionKind kind) =>
      engines[kind] ?? (kind == ConversionKind.sbsFromPhoto ? _sbs : null);

  /// Whether this build makes the files of [kind]
  bool supports(ConversionKind kind) => kind.isVideo ? video != null : engineFor(kind) != null;
}

final _seeds = math.Random.secure();

/// A seed of a generation, positive and within 31 bits for every generator
int _randomSeed() => _seeds.nextInt(0x7fffffff);

final conversionToolsProvider = Provider<ConversionTools>(
  (ref) => throw UnimplementedError('The AI screens give the tools of the conversions'),
);

/// The jobs of the queue, in the order they came
class ConversionQueueState {
  const ConversionQueueState({this.jobs = const [], this.isPaused = false});

  final List<ConversionJob> jobs;

  /// Stopped after a disk full: nothing starts on either lane until Resume
  final bool isPaused;

  /// The jobs waiting or under way: what quitting would stop, and the number the button of the bar shows
  int get pending => jobs.where((job) => !job.state.isEnded).length;

  bool get hasWork => pending > 0;

  /// A job under way, if any: the first one
  ConversionJob? get current => jobs.where((job) => job.state.isActive).firstOrNull;

  /// The jobs under way, one per lane at most
  List<ConversionJob> get running => [
    for (final job in jobs)
      if (job.state.isActive) job,
  ];

  /// The job under way on [lane], if any
  ConversionJob? onLane(ConversionLane lane) =>
      jobs.where((job) => job.state.isActive && job.kind.lane == lane).firstOrNull;

  /// The panorama being generated, once its generation tells its steps: what closing the window would stop
  ConversionJob? get generating => jobs
      .where(
        (job) =>
            job.kind == ConversionKind.panoramaFromPhoto &&
            job.state == ConversionState.generating &&
            job.steps != null,
      )
      .firstOrNull;

  /// The splat scene under way, if any: what closing the window would stop, with its step
  ConversionJob? get splatting =>
      jobs.where((job) => job.kind == ConversionKind.splatScene && job.state.isActive).firstOrNull;

  /// The 3D video under way, if any: what closing the window would stop (it resumes at the next start)
  ConversionJob? get videoMaking => jobs.where((job) => job.kind.isVideo && job.state.isActive).firstOrNull;

  /// A job failed that a Retry may mend: not a splat scene of too few images placed, which would place the same ones
  bool get hasFailed => jobs.any((job) => job.state == ConversionState.failed && !job.retryGivesTheSame);

  /// Enhanced photos waiting or under way, which Pause all stops
  bool get hasEnhanceToPause =>
      jobs.any((job) => job.kind.isEnhance && (job.state == ConversionState.waiting || job.state.isActive));

  /// Enhanced photos paused, which Resume all runs again
  bool get hasEnhancePaused => jobs.any((job) => job.kind.isEnhance && job.state == ConversionState.paused);

  /// A job Clear finished would forget: a 3D video paused stays, its work kept for Resume
  bool get hasEnded => jobs.any((job) => job.state.isEnded && job.state != ConversionState.paused);

  ConversionJob? byId(String id) => jobs.where((job) => job.id == id).firstOrNull;

  ConversionQueueState copyWith({List<ConversionJob>? jobs, bool? isPaused}) =>
      ConversionQueueState(jobs: jobs ?? this.jobs, isPaused: isPaused ?? this.isPaused);
}

class ConversionQueueNotifier extends Notifier<ConversionQueueState> {
  /// The stop flag of each job under way, read by the engine between two steps
  final _flags = <String, NativeCancelFlag>{};

  /// The job under way on each lane
  final _lanes = <ConversionLane, String>{};

  /// The jobs a disk full failed since the queue paused: Resume runs them again
  final _diskFull = <String>{};

  // The 3D videos of the server or of a share restored without their source (VideoMissing.source): what describes
  // their original, to make the source again at Resume (the user signed in or reconnected the share since)
  final _unbuiltSources = <String, Map<String, Object?>>{};

  /// The control of each 3D video under way: Pause and Cancel
  final _videoControls = <String, VideoJobControl>{};

  /// The enhanced photos under way asked to pause: their stop ends them paused, not cancelled
  final _pausing = <String>{};

  /// When the step shown of each job under way started, for its time left
  final _stepStarted = <String, DateTime>{};

  /// The 3D versions waiting for their panorama when Cancel all was asked: skipped with their reason once it ends
  /// without its file, cancelled when it was written all the same (its rename was under way)
  final _stoppedWithParent = <String>{};

  /// The times of the steps this computer measured, read once from the settings then kept up to date
  Map<String, Map<String, int>>? _measured;
  Timer? _recheck;

  /// A job of the graphics card waits for its memory: no job starts on that lane until [_gpuRecheck] asks again
  var _gpuWaits = false;
  Timer? _gpuRecheck;

  /// Runs since the lane of the graphics card first showed the figures of a wait for its memory (the first answer that
  /// found it short, after the release and its settle), while jobs of it wait; null otherwise. Past
  /// ConversionTools.gpuGiveUp, a job that finds it short leaves the queue, and those behind it ask the card once.
  Stopwatch? _gpuShort;

  /// The jobs that let go of the app's share of the card already in this wait
  final _gpuReleased = <String>{};

  /// The free memory of the card each panorama about to run was given (the last answer of its check): on Windows its
  /// generator is given it less the reserve of sd-cli (panoramaGeneratorBudget)
  final _graphicsFree = <String, int>{};
  var _disposed = false;
  var _lastId = 0;

  @override
  ConversionQueueState build() {
    ref.onDispose(() {
      _disposed = true;
      _recheck?.cancel();
      _gpuRecheck?.cancel();
      // The jobs under way stop at their next check; their own end frees the flag, which the engine may still read
      for (final flag in _flags.values) {
        flag.cancel();
      }
      // A 3D video keeps its work: the next start offers to resume it
      for (final control in _videoControls.values) {
        control.pause();
      }
    });
    return const ConversionQueueState();
  }

  /// Adds a batch of [kind], "1 of n" to "n of n", each photo with what to do when a version with the same settings
  /// exists and when the name of its file is taken; a request with a reason to skip is added skipped. With
  /// [alsoStereo], each panorama that runs is followed by its 3D version, chained after it, in the same folder. With
  /// [fromVideo], a splat scene is made from a video (ConversionJob.fromVideo). A 3D photo is made with
  /// [reliefStrength]; the other kinds do not read it. Gives the ids of the jobs, each chained job right after its
  /// panorama.
  List<String> add(
    List<ConversionRequest> requests, {
    ConversionKind kind = ConversionKind.sbsFromPhoto,
    ExistingVersionChoice existing = ExistingVersionChoice.skip,
    AiWhenExists whenExists = AiWhenExists.keepBoth,
    bool alsoStereo = false,
    bool fromVideo = false,
    ReliefStrength reliefStrength = ReliefStrength.normal,
    EnhanceSettings? enhance,
  }) {
    if (requests.isEmpty) {
      return const [];
    }
    final chained = alsoStereo && kind == ConversionKind.panoramaFromPhoto;
    final jobs = <ConversionJob>[];
    for (final (index, request) in requests.indexed) {
      final job = ConversionJob(
        id: 'conversion-${++_lastId}',
        source: request.source,
        kind: kind,
        batchIndex: index + 1,
        batchSize: requests.length,
        target: request.target,
        quarterTurns: request.quarterTurns & 3,
        reliefStrength: kind == ConversionKind.sbsFromPhoto ? reliefStrength : ReliefStrength.normal,
        existing: existing,
        whenExists: whenExists,
        state: request.skip == null ? ConversionState.waiting : ConversionState.skipped,
        skipReason: request.skip,
        fromVideo: fromVideo && kind == ConversionKind.splatScene,
        enhance: switch (kind.enhanceLevel) {
          final level? => (enhance?.level == level ? enhance! : EnhanceSettings.of(level)).forPhoto(
            pixels: request.pixels,
            layout: request.enhanceLayout,
          ),
          null => null,
        },
      );
      jobs.add(job);
      final target = request.target;
      if (chained && request.skip == null && target != null) {
        jobs.add(
          ConversionJob(
            id: 'conversion-${++_lastId}',
            source: request.source,
            kind: ConversionKind.stereoPanoramaFromPanorama,
            parentId: job.id,
            batchIndex: index + 1,
            batchSize: requests.length,
            target: ConversionTarget.inFolder(
              target.folder,
              request.source.name,
              kind: ConversionKind.stereoPanoramaFromPanorama,
            ),
            quarterTurns: request.quarterTurns & 3,
            existing: existing,
            whenExists: whenExists,
          ),
        );
      }
    }
    state = state.copyWith(jobs: [...state.jobs, ...jobs]);
    _pump();
    return [for (final job in jobs) job.id];
  }

  /// Adds a splat scene of [selection] (its photos, or [video] alone, and its settings): one job, "1 of 1", whose
  /// source is [lead] (the first photo in time, or the video: its name and its folder, prepared as the original the
  /// file is made from, a source of its own beside those of the members) and whose file is [target]
  /// (`<name>_splat.spz`). Gives the id of the job.
  String addSplat({
    required ConversionSource lead,
    required SplatSelection selection,
    required ConversionTarget target,
    bool video = false,
  }) {
    final job = ConversionJob(
      id: 'conversion-${++_lastId}',
      source: lead,
      kind: ConversionKind.splatScene,
      batchIndex: 1,
      batchSize: 1,
      target: target,
      existing: ExistingVersionChoice.newVersion,
      fromVideo: video,
      splat: selection,
    );
    state = state.copyWith(jobs: [...state.jobs, job]);
    _pump();
    return job.id;
  }

  /// Adds the 3D videos of [requests], "1 of n" to "n of n", each with its settings and its own work folder
  /// ([settingsOf] of its index); a request with a reason to skip is added skipped. Gives the ids of the jobs.
  List<String> addVideos(List<ConversionRequest> requests, {required VideoJobSettings Function(int index) settingsOf}) {
    final jobs = <ConversionJob>[];
    for (final (index, request) in requests.indexed) {
      jobs.add(
        ConversionJob(
          id: 'conversion-${++_lastId}',
          source: request.source,
          kind: ConversionKind.stereoVideo,
          batchIndex: index + 1,
          batchSize: requests.length,
          target: request.target,
          existing: ExistingVersionChoice.newVersion,
          state: request.skip == null ? ConversionState.waiting : ConversionState.skipped,
          skipReason: request.skip,
          video: request.skip == null ? settingsOf(index) : null,
        ),
      );
    }
    state = state.copyWith(jobs: [...state.jobs, ...jobs]);
    _pump();
    return [for (final job in jobs) job.id];
  }

  /// The 3D videos a quit or a crash stopped, from video_jobs.json: each put in the queue paused, where it was, unless
  /// the queue has it already. A record is forgotten only when its destination folder is there with neither its work
  /// folder nor its MP4 in it; one whose folder is not reachable (a drive or a share not connected yet) or whose
  /// original is not found comes back paused with what it lacks, its record kept. Gives the jobs added, for the offer
  /// to resume them.
  Future<List<ConversionJob>> restoreVideoJobs() async {
    final ConversionTools tools;
    try {
      tools = ref.read(conversionToolsProvider);
    } catch (_) {
      return const [];
    }
    final store = tools.videoJobs;
    if (store == null || tools.video == null) {
      return const [];
    }
    final List<VideoJobRecord> records;
    try {
      records = await store.read();
    } catch (error) {
      _log.warning('The 3D videos not finished could not be read: $error');
      return const [];
    }
    final added = <ConversionJob>[];
    for (final record in records) {
      if (_disposed) {
        break;
      }
      if (state.jobs.any((job) => job.video?.recordId == record.id)) {
        continue;
      }
      final work = record.settings.workFolder;
      // A video of the server or of a share: its source made again, so that its download goes on
      final original = record.original;
      DownloadableOriginal? remote;
      if (original != null) {
        try {
          remote = tools.remoteVideoSource?.call(original);
        } catch (error) {
          _log.warning('The source of the 3D video ${record.fileName} cannot be made again: $error');
        }
      }
      final copied = File(record.sourcePath).existsSync();
      final part = File('${record.sourcePath}.part');
      final downloaded = original != null && Directory(videoOriginalCopyFolderOf(work)).existsSync();
      final ({VideoMissing missing, String path})? missing;
      if (original == null) {
        missing = videoMissingOf(record.sourcePath, record.folder);
      } else if (!Directory(record.folder).existsSync()) {
        missing = (missing: VideoMissing.folder, path: record.folder);
      } else if (remote == null && !copied) {
        // Neither its copy whole nor a way to download the rest (signed out of the server, the share gone): Resume
        // makes the source again
        missing = (missing: VideoMissing.source, path: record.sourcePath);
      } else {
        missing = null;
      }
      if (missing?.missing != VideoMissing.folder &&
          !Directory(work).existsSync() &&
          !File(videoMadePathOf(work)).existsSync() &&
          !downloaded) {
        await store.remove(record.id);
        continue;
      }
      final job = ConversionJob(
        id: 'conversion-${++_lastId}',
        source: remote ?? LocalFileSource(record.sourcePath),
        kind: ConversionKind.stereoVideo,
        batchIndex: 1,
        batchSize: 1,
        target: ConversionTarget(folder: record.folder, fileName: record.fileName),
        existing: ExistingVersionChoice.newVersion,
        state: ConversionState.paused,
        perMille: record.perMille,
        video: record.settings,
        videoMissing: missing?.missing,
        videoDownload: !copied && part.existsSync() ? (copied: part.lengthSync(), total: null) : null,
      );
      if (missing?.missing == VideoMissing.source) {
        _unbuiltSources[job.id] = original!;
      }
      added.add(job);
      state = state.copyWith(jobs: [...state.jobs, job]);
    }
    return added;
  }

  /// Makes again the source of a 3D video restored without it (VideoMissing.source), true when it is made; false
  /// leaves the job paused with that reason
  bool _rebuildSource(String id) {
    final descriptor = _unbuiltSources[id];
    if (descriptor == null) {
      return true;
    }
    DownloadableOriginal? remote;
    try {
      remote = ref.read(conversionToolsProvider).remoteVideoSource?.call(descriptor);
    } catch (error) {
      _log.warning('The source of the 3D video $id cannot be made again: $error');
    }
    if (remote == null) {
      _log.info('The server or the share of the 3D video $id is still out of reach: it stays paused');
      return false;
    }
    _unbuiltSources.remove(id);
    _set(id, (job) => job.copyWith(source: remote, videoMissing: () => null));
    return true;
  }

  /// Pauses a 3D video: the one under way stops at its next frame (the model's run in progress within a second) with
  /// its work kept, one waiting stays out of the queue until Resume. An enhanced photo under way stops at its next
  /// check and runs again from its start at Resume. Nothing for the other kinds.
  void pause(String id) {
    final job = state.byId(id);
    if (job == null || !(job.kind.isVideo || job.kind.isEnhance)) {
      return;
    }
    if (job.kind.isEnhance && job.state.isActive) {
      _pausing.add(id);
      _flags[id]?.cancel();
      return;
    }
    if (job.state == ConversionState.waiting) {
      _set(id, (job) => job.copyWith(state: ConversionState.paused, waitingFor: () => null));
      _pump();
    } else if (job.state.isActive) {
      _videoControls[id]?.pause();
    }
  }

  /// Pauses every enhanced photo waiting or under way (a batch of "Enhance (AI)"): see [pause]
  void pauseEnhance() {
    for (final job in state.jobs) {
      if (job.kind.isEnhance && (job.state == ConversionState.waiting || job.state.isActive)) {
        pause(job.id);
      }
    }
  }

  /// Runs every enhanced photo paused again, from its start, in the order they came; ends a pause of the queue as
  /// Retry does
  void resumeEnhance() {
    final ids = {
      for (final job in state.jobs)
        if (job.kind.isEnhance && job.state == ConversionState.paused) job.id,
    };
    if (ids.isEmpty) {
      return;
    }
    _gpuShort = null;
    state = ConversionQueueState(jobs: _restarted(ids), isPaused: state.isPaused);
    _pump();
  }

  /// Cancels a job: one waiting never runs (nor the 3D version chained after it), the one under way stops at its next
  /// check and leaves no file
  void cancel(String id) {
    final job = state.byId(id);
    if (job == null) {
      return;
    }
    if (job.state == ConversionState.paused || (job.kind.isVideo && job.state == ConversionState.failed)) {
      // Discard: the work of a 3D video goes
      unawaited(_discardVideo(job));
      // Its work gone: a Retry starts from the first frame
      _set(id, (job) => job.copyWith(state: ConversionState.cancelled, perMille: 0, videoProgress: () => null));
      return;
    }
    if (job.state == ConversionState.waiting) {
      _stoppedWithParent.remove(id);
      _gpuReleased.remove(id);
      _set(id, (job) => job.copyWith(state: ConversionState.cancelled, waitingFor: () => null));
      // The job the lane of the graphics card waited for is gone: the next one asks the card at once
      if (job.waitingFor == ConversionWait.graphicsMemory) {
        checkGraphicsCardAgain();
      } else {
        _pump();
      }
    } else if (job.state.isActive) {
      _flags[id]?.cancel();
      _videoControls[id]?.cancel();
    }
  }

  /// Deletes the work of the 3D video [job] and forgets its record
  Future<void> _discardVideo(ConversionJob job) async {
    final settings = job.video;
    if (settings == null) {
      return;
    }
    try {
      final tools = ref.read(conversionToolsProvider);
      await tools.video?.discard(settings);
      // The copy of an original of the server or of a share, whatever the engine deletes
      await deleteVideoOriginalCopy(settings.workFolder);
      await tools.videoJobs?.remove(settings.recordId);
    } catch (error) {
      _log.warning('The work of the 3D video ${job.source.name} could not be deleted: $error');
    }
  }

  /// Cancels every job waiting and those under way; a pause has nothing left to hold. A 3D version waiting for its
  /// panorama is skipped with its reason once the panorama ends cancelled (at once for one that waited), as after
  /// Cancel of the panorama: Retry of the panorama runs it again. Nothing starts after it: one whose panorama was
  /// written all the same is cancelled. A 3D video with work done is paused, under way or waiting (a Resume waiting for
  /// its turn): its work stays, Discard alone deletes it. Removing the components in Settings stops the queue this way
  /// too.
  void cancelAll() {
    _diskFull.clear();
    bool waitsForParent(ConversionJob job) =>
        job.state == ConversionState.waiting && job.parentId != null && job.inputPath == null;
    _stoppedWithParent.addAll([
      for (final job in state.jobs)
        if (waitsForParent(job)) job.id,
    ]);
    state = ConversionQueueState(
      jobs: [
        for (final job in state.jobs)
          if (job.state == ConversionState.waiting && job.kind.isVideo && _videoWorkDone(job))
            job.copyWith(state: ConversionState.paused, waitingFor: () => null)
          else if (job.state == ConversionState.waiting && !waitsForParent(job))
            job.copyWith(state: ConversionState.cancelled, waitingFor: () => null)
          else
            job,
      ],
    );
    for (final flag in _flags.values) {
      flag.cancel();
    }
    for (final MapEntry(key: id, value: control) in _videoControls.entries) {
      // Nothing done yet, nothing to keep: cancelled as the other jobs are
      if (state.byId(id) case final job? when _videoWorkDone(job)) {
        control.pause();
      } else {
        control.cancel();
      }
    }
    // Nothing waits for the graphics card any more: the next job of it asks the card at once
    _gpuRecheck?.cancel();
    _gpuRecheck = null;
    _gpuWaits = false;
    _gpuShort = null;
    _gpuReleased.clear();
    _settleChained();
  }

  /// Runs a failed or cancelled job again, and the 3D version chained after it. Asking for it is asking the queue to
  /// go on: a pause ends too.
  void retry(String id) {
    final job = state.byId(id);
    if (job == null || !_retriable(job)) {
      return;
    }
    if (!_rebuildSource(id)) {
      return;
    }
    _diskFull.remove(id);
    _gpuShort = null;
    state = ConversionQueueState(jobs: _restarted({id}));
    _pump();
  }

  /// Puts back a job that left the queue for the memory of the graphics card, or whose generator ran out of it
  /// (ConversionJob.canKeepWaiting), or marks one that waits for it, to wait as long as it takes: asked again a little
  /// later each time, or at once when the user asks. Putting one back ends a pause, as Retry does.
  void keepWaiting(String id) {
    final job = state.byId(id);
    if (job == null || job.kind.lane != ConversionLane.gpu) {
      return;
    }
    if (job.state == ConversionState.waiting) {
      _set(id, (job) => job.copyWith(keepsWaiting: true));
      return;
    }
    if (!job.canKeepWaiting) {
      return;
    }
    _diskFull.remove(id);
    _gpuShort = null;
    state = ConversionQueueState(jobs: _restarted({id}, keepsWaiting: true));
    _pump();
  }

  /// Runs every failed job again, and the 3D versions chained after them; ends a pause
  void retryFailed() {
    if (!state.hasFailed) {
      return;
    }
    _diskFull.clear();
    _gpuShort = null;
    state = ConversionQueueState(
      jobs: _restarted({
        for (final job in state.jobs)
          if (job.state == ConversionState.failed && !job.retryGivesTheSame) job.id,
      }),
    );
    _pump();
  }

  /// Forgets the jobs that ended: done, skipped, cancelled and failed. A pause with nothing left waiting ends. A 3D
  /// video paused stays, its work kept for Resume.
  void clearFinished() {
    _settleChained();
    final jobs = [
      for (final job in state.jobs)
        if (!job.state.isEnded || job.state == ConversionState.paused) job,
    ];
    _diskFull.removeWhere((id) => !jobs.any((job) => job.id == id));
    state = ConversionQueueState(jobs: jobs, isPaused: state.isPaused && jobs.isNotEmpty);
  }

  /// Forgets a job that ended, as Clear finished does for all of them: a version deleted from the panel. Nothing for a
  /// job waiting or under way.
  void remove(String id) {
    _settleChained();
    final job = state.byId(id);
    if (job == null || !job.state.isEnded) {
      return;
    }
    _diskFull.remove(id);
    final jobs = [
      for (final other in state.jobs)
        if (other.id != id) other,
    ];
    state = ConversionQueueState(jobs: jobs, isPaused: state.isPaused && jobs.any((job) => !job.state.isEnded));
  }

  /// Asks the graphics card again now for the memory the job waiting for it needs, instead of a little later: the app
  /// lets go of its share again first (a video paused meanwhile), and the wait counts from now
  void checkGraphicsCardAgain() {
    _gpuRecheck?.cancel();
    _gpuRecheck = null;
    _gpuWaits = false;
    _gpuShort = null;
    _gpuReleased.clear();
    _pump();
  }

  /// Goes on after a disk full, the photos it failed first
  void resume() {
    if (!state.isPaused) {
      return;
    }
    state = ConversionQueueState(
      jobs: _restarted({
        for (final job in state.jobs)
          if (_diskFull.contains(job.id) && job.state == ConversionState.failed) job.id,
      }),
    );
    _diskFull.clear();
    _pump();
  }

  /// Whether the 3D video [job] has work to keep: frames made, or part of its original downloaded
  static bool _videoWorkDone(ConversionJob job) => job.perMille > 0 || (job.videoDownload?.copied ?? 0) > 0;

  /// A job failed or cancelled; a 3D video paused too, Resume being its Retry
  bool _retriable(ConversionJob job) =>
      job.target != null &&
      (job.state == ConversionState.failed ||
          job.state == ConversionState.cancelled ||
          ((job.kind.isVideo || job.kind.isEnhance) && job.state == ConversionState.paused));

  /// The jobs with [ids] as they were added, and the jobs chained after them that were skipped for them; those of the
  /// graphics card let go of the app's share again when they are asked
  List<ConversionJob> _restarted(Set<String> ids, {bool keepsWaiting = false}) {
    _gpuReleased.removeAll(ids);
    return [
      for (final job in state.jobs)
        if (ids.contains(job.id))
          job.restarted(keepsWaiting: keepsWaiting)
        else if (job.skipReason == ConversionSkipReason.parentNotMade && ids.contains(job.parentId))
          job.restarted()
        else
          job,
    ];
  }

  /// Gives each chained job waiting the file its parent made, or skips it when the parent ended without one; cancels it
  /// when Cancel all stopped its parent
  void _settleChained() {
    for (final job in state.jobs) {
      final parentId = job.parentId;
      if (parentId == null || job.state != ConversionState.waiting || job.inputPath != null) {
        continue;
      }
      final parent = state.byId(parentId);
      if (parent != null && !parent.state.isEnded) {
        continue;
      }
      final stopped = _stoppedWithParent.remove(job.id);
      final made = switch (parent) {
        ConversionJob(state: ConversionState.done, :final writtenPath) => writtenPath,
        ConversionJob(
          state: ConversionState.skipped,
          skipReason: ConversionSkipReason.sameSettingsExists,
          :final existingVersionPath,
        ) =>
          existingVersionPath,
        _ => null,
      };
      _set(
        job.id,
        (job) => switch (made) {
          null => job.copyWith(
            state: ConversionState.skipped,
            skipReason: ConversionSkipReason.parentNotMade,
            waitingFor: () => null,
          ),
          _ when stopped => job.copyWith(state: ConversionState.cancelled, waitingFor: () => null),
          _ => job.copyWith(inputPath: () => made),
        },
      );
    }
  }

  /// Starts on each free lane the first job waiting that may run: its parent made, if it has one; beside a job of the
  /// other lane, only when the memory free holds both, that job counted with what it may still take (one started a
  /// moment before in this same pass included). Nothing starts while the queue is paused.
  void _pump() {
    if (_disposed) {
      return;
    }
    _settleChained();
    // The wait of the lane of the graphics card ends with its last job waiting
    if (!state.jobs.any((job) => job.kind.lane == ConversionLane.gpu && job.state == ConversionState.waiting)) {
      _gpuShort = null;
    }
    if (state.isPaused) {
      return;
    }
    ConversionTools? tools;
    try {
      tools = ref.read(conversionToolsProvider);
    } catch (_) {
      // Each job then fails and says why (_run)
    }
    // The first job that may run on each free lane, in the order they came: a panorama added before the scenes starts
    // before them, and a lane never keeps the other one waiting for ever
    final order = {for (final (index, job) in state.jobs.indexed) job.id: index};
    final candidates = [
      for (final lane in ConversionLane.values)
        if (!_lanes.containsKey(lane) && !(lane == ConversionLane.gpu && _gpuWaits))
          ?state.jobs
              .where(
                (job) =>
                    job.state == ConversionState.waiting &&
                    job.kind.lane == lane &&
                    (job.parentId == null || job.inputPath != null),
              )
              .firstOrNull,
    ]..sort((a, b) => order[a.id]!.compareTo(order[b.id]!));
    for (final next in candidates) {
      // The job under way on the other lane, one started a moment before in this pass included
      final beside = [for (final id in _lanes.values) state.byId(id)].nonNulls.firstOrNull;
      if (tools != null &&
          tools.unifiedMemory &&
          beside != null &&
          !beside.state.isEnded &&
          (next.kind.isEnhance || beside.kind.isEnhance) &&
          !enhanceFitsBesideOnUnifiedMemory(
            _unifiedNeedOf(next),
            _unifiedNeedOf(beside),
            tools.memory.read().physical,
          )) {
        // Waits for the job beside it, whose end runs the queue again
        if (next.waitingFor != ConversionWait.memory) {
          _set(next.id, (job) => job.copyWith(waitingFor: () => ConversionWait.memory));
        }
        continue;
      }
      if (tools != null &&
          _lanes.isNotEmpty &&
          !fitsBeside(
            _memoryNeedOf(next),
            tools.memory.read(),
            besideNeeds: beside == null || beside.state.isEnded ? 0 : _memoryStillNeeded(beside),
          )) {
        if (next.waitingFor != ConversionWait.memory) {
          _set(next.id, (job) => job.copyWith(waitingFor: () => ConversionWait.memory));
        }
        _recheck ??= Timer(tools.memoryRecheck, () {
          _recheck = null;
          _pump();
        });
        continue;
      }
      final lane = next.kind.lane;
      _lanes[lane] = next.id;
      unawaited(
        _run(next).whenComplete(() {
          _lanes.remove(lane);
          _pump();
        }),
      );
    }
  }

  /// What a job may take of the memory: that of its kind, that of its quality for a 3D video (one pass of the model
  /// and the frames it holds, VideoDepthQuality.jobMemoryBytes)
  static int _memoryNeedOf(ConversionJob job) => switch (job.video) {
    final video? when video.sphereEyeWidth != null => sphereJobMemoryBytes(video.quality, video.sphereEyeWidth!),
    final video? => video.quality.jobMemoryBytes,
    null => switch (job.kind.enhanceLevel) {
      final level? => enhanceJobMemoryOf(level, pixels: job.enhance?.pixels),
      null => jobMemoryNeedOf(job.kind.output),
    },
  };

  /// What a job may take of the memory of a Mac: an enhanced photo its need on the computer and on the GPU together
  /// (enhanceUnifiedJobMemoryOf), another job that of its kind
  static int _unifiedNeedOf(ConversionJob job) => switch (job.kind.enhanceLevel) {
    final level? when job.video == null => enhanceUnifiedJobMemoryOf(level, pixels: job.enhance?.pixels),
    _ => _memoryNeedOf(job),
  };

  /// What a job under way may still take: a 3D video holds its need once its frames run
  static int _memoryStillNeeded(ConversionJob job) => job.kind.isVideo
      ? (job.state.index >= ConversionState.depth.index ? 0 : _memoryNeedOf(job))
      // Rebuild details asks the memory again before every tile of its DiT (stable-diffusion.cpp keeps 1 GiB back and
      // wants its graph, and sd-cli grows when it reads the DiT, again at each of its runs): while its tiles run, the
      // job beside it leaves it the need it started with (release 54)
      : job.kind == ConversionKind.enhanceRebuild && job.state == ConversionState.generating
      ? rebuildFreeMemoryOf(job.enhance?.pixels)
      // An enhanced photo holds the need of its level once its model runs
      : job.kind.isEnhance
      ? (job.state.index >= ConversionState.generating.index ? 0 : _memoryNeedOf(job))
      : jobMemoryStillNeeded(job.kind.output, job.state.stage);

  Future<void> _run(ConversionJob job) async {
    final id = job.id;
    final ConversionTools tools;
    try {
      tools = ref.read(conversionToolsProvider);
    } catch (error, stack) {
      _log.severe('The tools of the conversions are missing', error, stack);
      _end(id, ImmersiveErrorCode.modelFailed, '$error', null, true);
      return;
    }
    if (job.kind.isVideo) {
      return _runVideo(job, tools);
    }
    final kindEngine = tools.engineFor(job.kind);
    if (kindEngine == null) {
      _end(id, ImmersiveErrorCode.modelFailed, 'This build has no engine for ${job.kind.name}');
      return;
    }
    if (job.kind.lane == ConversionLane.gpu && !await _graphicsCardReady(id, tools, job.kind)) {
      return;
    }
    final cancel = NativeCancelFlag();
    _flags[id] = cancel;
    _stepStarted[id] = tools.now();
    _set(
      id,
      (job) => job.copyWith(
        state: ConversionState.reading,
        perMille: 0,
        waitingFor: () => null,
        gpuShortfall: () => null,
        step: () => null,
        steps: () => null,
        remaining: () => null,
      ),
    );
    String? part;
    // The .ply of a splat scene, beside its .spz
    String? companion;
    // The copy for the headset of a splat scene of Detailed or Maximum, beside its .spz
    String? headsetCopy;
    // What an unexpected error means at each step
    var failure = ImmersiveErrorCode.sourceLost;
    try {
      final timings = AiTimings(await _measuredTimings(tools), tools.processors);
      // The relief of a 3D photo, as the key of its versions reads it too
      final relief = job.kind == ConversionKind.sbsFromPhoto ? await tools.reliefVersion() : ReliefVersion.v1;
      final target = job.target!;
      final input = job.inputPath;
      final ImmersiveSource source;
      final ImmersiveSource original;
      PanoramaXmp? parent;
      if (input == null) {
        // A LinearRaw DNG comes as the picture of its reader (pictureForAi)
        final prepared = await pictureForAi(await job.source.prepare(cancel));
        // A panorama the app generated, chosen by itself ("Make the 3D version"): its 3D version is a version of the
        // photo it was generated from, as when it is chained after it
        final generated = job.kind == ConversionKind.stereoPanoramaFromPanorama
            ? await _generatedPanoramaIn(prepared)
            : null;
        if (generated == null) {
          source = original = prepared;
        } else {
          parent = generated;
          source = ImmersiveSource(
            name: prepared.name,
            size: prepared.size,
            sha1: '',
            path: prepared.path,
            bytes: prepared.bytes,
          );
          original = _photoNamedBy(generated);
        }
      } else {
        // The panorama its parent made: the 3D version is a version of the photo the panorama names
        (source, parent) = await _panoramaAt(input);
        original = _photoOf(job.source, parent);
      }
      if (cancel.isCancelled) {
        _end(id, ImmersiveErrorCode.cancelled);
        return;
      }

      ExistingVersion? same;
      if (job.existing != ExistingVersionChoice.newVersion) {
        // Skip looks wherever the index knows a version; Replace only in the destination folder, where the new file
        // goes and was checked: a version elsewhere stays, and the new one is written beside the others
        same = await _sameSettings(tools, kindEngine, job, source, original, target, parent: parent);
        if (same != null && job.existing == ExistingVersionChoice.skip) {
          final path = same.path;
          _set(
            id,
            (job) => job.copyWith(
              state: ConversionState.skipped,
              skipReason: ConversionSkipReason.sameSettingsExists,
              existingVersionPath: path,
              remaining: () => null,
            ),
          );
          return;
        }
      }
      if (cancel.isCancelled) {
        _end(id, ImmersiveErrorCode.cancelled);
        return;
      }

      failure = ImmersiveErrorCode.writeFailed;
      part = await tools.output.begin(state.byId(id) ?? job);
      final companions = switch (tools.output) {
        final ConversionCompanionOutput writer => writer,
        _ => null,
      };
      if (job.splat?.settings.keepPly ?? false) {
        if (companions != null) {
          companion = await companions.beginCompanion(
            state.byId(id) ?? job,
            '${p.basenameWithoutExtension(target.fileName)}.ply',
          );
        } else {
          _log.warning('The writer of this build writes no .ply beside a splat scene');
        }
      }
      if (job.splat?.settings.quality.hasHeadsetCopy ?? false) {
        if (companions != null) {
          headsetCopy = await companions.beginCompanion(state.byId(id) ?? job, splatHeadsetCopyNameOf(target.fileName));
        } else {
          // The engine then writes the copy for the headset as the .spz
          _log.warning('The writer of this build writes no copy for the headset beside a splat scene');
        }
      }

      failure = ImmersiveErrorCode.modelFailed;
      final spec = _specOf(
        job,
        tools,
        kindEngine,
        source: source,
        original: original,
        parent: parent,
        part: part,
        companion: companion,
        headsetCopy: headsetCopy,
        timings: timings,
        relief: relief,
      );
      if (spec == null) {
        _end(id, ImmersiveErrorCode.componentsMissing, 'No generator for ${job.kind.name} in this build');
        return;
      }
      assert(spec.kind == job.kind.output, 'The spec of ${job.kind.name} is a ${spec.kind.name}');
      final ImmersiveResult result;
      try {
        result = await kindEngine.engine.run(
          spec,
          cancel: cancel,
          onProgress: (progress) => _progress(id, progress, timings, tools.now),
        );
      } on TypeError catch (error) {
        // The parameter of ImmersiveEngine.run is covariant: an engine registered for another kind refuses this spec
        _end(id, ImmersiveErrorCode.modelFailed, 'The engine of ${job.kind.name} cannot run it: $error');
        return;
      }
      if (cancel.isCancelled) {
        _end(id, ImmersiveErrorCode.cancelled);
        return;
      }
      final error = result.error;
      if (error != null) {
        _end(id, error, result.message, result.keptFolder);
        return;
      }

      failure = ImmersiveErrorCode.writeFailed;
      _set(id, (job) => job.copyWith(state: ConversionState.writing, step: () => null, steps: () => null));
      // The version of the destination folder with the same settings for Replace; never a replace for a new version,
      // whatever the choice for a name taken says; otherwise that choice. Whether the file may be replaced is read by
      // the writer just before the rename.
      final (AiWhenExists whenExists, String? replaceName) = switch (job.existing) {
        ExistingVersionChoice.replace when same != null => (AiWhenExists.replace, p.basename(same.path)),
        ExistingVersionChoice.newVersion => (AiWhenExists.keepBoth, null),
        _ => (job.whenExists, null),
      };
      final saved = await tools.output.finish(
        state.byId(id) ?? job,
        part,
        original: original,
        whenExists: whenExists,
        replaceName: replaceName,
      );
      // Renamed, or deleted for a name taken: the writer took it
      part = null;
      // What the engine kept until then (the work folder of a splat scene) goes now
      await _afterSaved(id, result);
      var details = result.details;
      String? companionMessage;
      final ply = companion;
      final copy = headsetCopy;
      // The scene the headset opens: the .spz of Headset, or the copy for the headset beside the .spz of Detailed and
      // Maximum once saved (the photo of the scene carries it)
      String? headsetScene = copy == null ? saved.path : null;
      if (copy != null && saved.outcome != ConversionSaveOutcome.skipped && companions != null) {
        try {
          headsetScene = await companions.finishCompanion(
            state.byId(id) ?? job,
            copy,
            versionPath: saved.path,
            original: original,
          );
          headsetCopy = null;
        } on ConversionException catch (error) {
          // The scene is there all the same: the job is done, the copy for the headset said missing
          _log.warning('The copy for the headset of $id could not be saved: $error');
          companionMessage = 'The copy for the headset could not be saved: ${error.message ?? error.code.name}';
          if (details is SplatResultDetails) {
            details = details.withoutHeadsetCopy();
          }
        }
      }
      if (ply != null && saved.outcome != ConversionSaveOutcome.skipped && companions != null) {
        try {
          await companions.finishCompanion(state.byId(id) ?? job, ply, versionPath: saved.path, original: original);
          companion = null;
        } on ConversionException catch (error) {
          // The scene is there all the same: the job is done, the .ply said missing
          _log.warning('The .ply of $id could not be saved: $error');
          final said = 'The .ply could not be saved: ${error.message ?? error.code.name}';
          companionMessage = companionMessage == null ? said : '$companionMessage. $said';
          if (details is SplatResultDetails) {
            details = details.withoutPly();
          }
        }
      }
      if (saved.outcome != ConversionSaveOutcome.skipped && companions != null && details is SplatResultDetails) {
        await _writeScenePhoto(id, job, tools, companions, saved.path, headsetScene, original);
      }
      if (saved.outcome == ConversionSaveOutcome.skipped) {
        _set(
          id,
          (job) => job.copyWith(
            state: ConversionState.skipped,
            skipReason: ConversionSkipReason.nameTaken,
            remaining: () => null,
          ),
        );
        return;
      }
      // Kept before the job is told done: nothing of it is still written once it shows done. A splat scene keeps the
      // gaussians it kept too, from which the next dialog tells the size of a scene of its line (SplatSizes)
      await _keepTimings(
        tools,
        job.kind.timingsKey(fromVideo: job.fromVideo),
        result.stageTimes,
        splat: details is SplatResultDetails ? details : null,
      );
      // What the writer did, not what was asked: it keeps both when the version is no longer ours at the rename
      final replaced = saved.outcome == ConversionSaveOutcome.replaced;
      _set(
        id,
        (job) => job.copyWith(
          state: ConversionState.done,
          perMille: 1000,
          writtenPath: saved.path,
          replaced: replaced,
          existingVersionPath: replaced ? saved.path : null,
          eyeWidth: result.eyeWidth,
          eyeHeight: result.eyeHeight,
          reduced: result.reduced,
          qualityFlags: result.qualityFlags,
          details: details,
          message: companionMessage,
          remaining: () => null,
        ),
      );
    } on ConversionException catch (error) {
      _end(id, error.code, error.message);
    } catch (error, stack) {
      _log.warning('Conversion $id failed', error, stack);
      _end(id, failure, '$error', null, true);
    } finally {
      for (final partPath in [part, companion, headsetCopy]) {
        if (partPath == null) {
          continue;
        }
        try {
          await tools.output.discard(partPath);
        } catch (error) {
          _log.warning('The partial file of $id could not be deleted', error);
        }
      }
      try {
        await job.source.release();
      } catch (error) {
        _log.warning('The temporary copy of $id could not be deleted', error);
      }
      _flags.remove(id);
      _stepStarted.remove(id);
      _graphicsFree.remove(id);
      _pausing.remove(id);
      cancel.free();
    }
  }

  /// Runs the 3D video [job], or goes on from its work folder (see the top of this file)
  Future<void> _runVideo(ConversionJob job, ConversionTools tools) async {
    final id = job.id;
    final engine = tools.video;
    final settings = job.video;
    final target = job.target;
    final source = job.source;
    if (engine == null || settings == null || target == null) {
      _end(id, ImmersiveErrorCode.componentsMissing, 'This build makes no 3D video');
      return;
    }
    final remote = source is DownloadableOriginal ? source : null;
    if (source is! LocalFileSource && remote == null) {
      _set(id, (job) => job.copyWith(state: ConversionState.skipped, skipReason: ConversionSkipReason.videoNotLocal));
      return;
    }
    final control = VideoJobControl()..betweenWindows = () => _videoYield(id, tools);
    _videoControls[id] = control;
    _set(id, (job) => job.copyWith(state: ConversionState.reading, waitingFor: () => null, remaining: () => null));
    final record = VideoJobRecord(
      sourcePath: remote == null
          ? (source as LocalFileSource).path
          : videoOriginalCopyPathOf(settings.workFolder, remote.name),
      folder: target.folder,
      fileName: target.fileName,
      settings: settings,
      perMille: job.perMille,
      original: remote?.descriptor,
    );
    var keptSegments = -1;
    Future<void> keep(int perMille) async {
      try {
        await tools.videoJobs?.put(record.withPerMille(perMille));
      } catch (error) {
        _log.warning('video_jobs.json could not be written: $error');
      }
    }

    Future<void> forget() async {
      try {
        await tools.videoJobs?.remove(settings.recordId);
      } catch (error) {
        _log.warning('video_jobs.json could not be written: $error');
      }
    }

    await keep(job.perMille);
    if (remote != null) {
      // Its first step: the original downloaded beside the work folder, or the rest of it
      if (!Directory(target.folder).existsSync()) {
        // A drive or a share not connected: paused with what it waits for, as the engine does
        _videoControls.remove(id);
        _set(
          id,
          (job) => job.copyWith(
            state: ConversionState.paused,
            remaining: () => null,
            videoMissing: () => VideoMissing.folder,
          ),
        );
        return;
      }
      try {
        await downloadVideoOriginal(
          remote,
          settings.workFolder,
          isStopping: () => control.isStopping,
          freeSpace: tools.freeSpace,
          onProgress: (progress) =>
              _set(id, (job) => job.state.isActive ? job.copyWith(videoDownload: () => progress) : job),
        );
      } on ConversionException catch (error) {
        _videoControls.remove(id);
        if (control.isCancelled) {
          await deleteVideoOriginalCopy(settings.workFolder);
          await forget();
          _set(id, (job) => job.copyWith(state: ConversionState.cancelled, perMille: 0, videoDownload: () => null));
        } else if (control.isStopping) {
          // Paused: its part stays, Resume asks for the rest
          _set(id, (job) => job.copyWith(state: ConversionState.paused, remaining: () => null));
        } else {
          _end(id, error.code, error.message);
        }
        return;
      } catch (error, stack) {
        _videoControls.remove(id);
        _log.warning('The original of the 3D video $id could not be downloaded', error, stack);
        _end(id, ImmersiveErrorCode.sourceLost, '$error', null, true);
        return;
      }
      _set(id, (job) => job.copyWith(videoDownload: () => null));
    }
    try {
      final done = await engine.run(
        VideoJobSpec(
          sourcePath: record.sourcePath,
          folder: target.folder,
          fileName: target.fileName,
          settings: settings,
          appVersion: tools.appVersion,
        ),
        control,
        onProgress: (progress) {
          final perMille = _videoProgress(id, progress);
          if (progress.segmentsDone != keptSegments && perMille != null) {
            keptSegments = progress.segmentsDone;
            unawaited(keep(perMille));
          }
        },
      );
      await forget();
      // The copy of an original of the server or of a share is no longer needed
      await deleteVideoOriginalCopy(settings.workFolder);
      if (done.millisPerFrame case final millis?) {
        await _keepVideoPace(tools, videoPaceKey(settings.quality, sphereEyeWidth: settings.sphereEyeWidth), millis);
      }
      _set(
        id,
        (job) => job.copyWith(
          state: ConversionState.done,
          perMille: 1000,
          writtenPath: done.path,
          videoDone: done.result,
          remaining: () => null,
          yielding: false,
        ),
      );
    } on VideoJobStopped catch (stopped) {
      if (stopped.cancelled || control.isCancelled) {
        await forget();
        _set(
          id,
          (job) => job.copyWith(
            state: ConversionState.cancelled,
            perMille: 0,
            videoProgress: () => null,
            remaining: () => null,
            yielding: false,
          ),
        );
      } else {
        _set(id, (job) => job.copyWith(state: ConversionState.paused, remaining: () => null, yielding: false));
      }
    } on VideoJobUnreachable catch (error) {
      // Its original or its folder is not there now: paused with its work and its record, Resume once it is back
      _log.warning('The 3D video $id waits for its ${error.missing.name}: ${error.path}');
      _set(
        id,
        (job) => job.copyWith(
          state: ConversionState.paused,
          remaining: () => null,
          yielding: false,
          videoMissing: () => error.missing,
        ),
      );
    } on VideoJobException catch (error) {
      if (error.refusal case final refusal?) {
        await forget();
        _set(
          id,
          (job) => job.copyWith(state: ConversionState.skipped, skipReason: videoSkipReason(refusal), yielding: false),
        );
      } else {
        _end(id, videoFailureCode(error.message), error.message, await _videoLogOf(engine, settings));
      }
    } on ConversionException catch (error) {
      _end(id, error.code, error.message, await _videoLogOf(engine, settings));
    } on FileSystemException catch (error) {
      final message = error.osError?.message ?? error.message;
      _end(
        id,
        isDiskFullError(error) ? ImmersiveErrorCode.diskFull : ImmersiveErrorCode.writeFailed,
        '${error.path ?? ''}: $message',
        await _videoLogOf(engine, settings),
      );
    } catch (error, stack) {
      _log.warning('The 3D video $id failed', error, stack);
      _end(id, ImmersiveErrorCode.modelFailed, '$error', await _videoLogOf(engine, settings), true);
    } finally {
      _videoControls.remove(id);
      _set(id, (job) => job.copyWith(yielding: false));
    }
  }

  /// The log of the 3D video of [settings], named in the panel once it failed; null when there is none
  Future<String?> _videoLogOf(VideoJobEngine engine, VideoJobSettings settings) async {
    try {
      return await engine.logPathOf(settings);
    } catch (error) {
      _log.fine('The log of the 3D video is not known: $error');
      return null;
    }
  }

  /// What the engine of 3D video [id] tells, never going back: its frames, its pace, its time left; the final mux
  /// once every frame is in a segment. The thousandths shown, null when the job no longer runs.
  int? _videoProgress(String id, VideoJobProgress progress) {
    int? shown;
    _set(id, (job) {
      if (!job.state.isActive) {
        return job;
      }
      final reported = progress.muxing ? ConversionState.writing : ConversionState.depth;
      final perMille = math.max(job.perMille, progress.muxing ? 990 : (progress.fraction * 990).round());
      shown = perMille;
      return job.copyWith(
        state: reported.index > job.state.index ? reported : job.state,
        perMille: perMille,
        videoProgress: () => progress,
        remaining: () => progress.timeLeft,
      );
    });
    return shown;
  }

  /// Between two windows of the 3D video [videoId]: the 3D photos of the processor lane that came meanwhile run, one
  /// after the other, when the memory free holds each one beside the video (whose memory is in what is free); then the
  /// video goes on
  Future<void> _videoYield(String videoId, ConversionTools tools) async {
    while (!_disposed && !state.isPaused) {
      final guest = state.jobs
          .where(
            (job) =>
                job.state == ConversionState.waiting &&
                job.kind.lane == ConversionLane.cpu &&
                !job.kind.isVideo &&
                // Natural of "Enhance (AI)" takes minutes a photo, a batch hours: it waits for the end of the video
                !job.kind.isEnhance &&
                (job.parentId == null || job.inputPath != null),
          )
          .firstOrNull;
      if (guest == null || (_videoControls[videoId]?.isStopping ?? true)) {
        return;
      }
      if (!fitsBeside(_memoryNeedOf(guest), tools.memory.read())) {
        if (guest.waitingFor != ConversionWait.memory) {
          _set(guest.id, (job) => job.copyWith(waitingFor: () => ConversionWait.memory));
        }
        return;
      }
      _set(videoId, (job) => job.copyWith(yielding: true));
      try {
        await _run(guest);
      } finally {
        _set(videoId, (job) => job.copyWith(yielding: false));
      }
    }
  }

  /// Keeps the pace of a 3D video under [key] (videoPaceKey: its quality, and the eye of a 360° one) on this computer,
  /// the first guess of the next one (videoFrameMillis)
  Future<void> _keepVideoPace(ConversionTools tools, String key, int millis) async {
    final store = tools.settings;
    if (store == null) {
      return;
    }
    try {
      await store.update(
        (settings) => settings.copyWith(videoFrameMillis: {...settings.videoFrameMillis, key: millis}),
      );
    } catch (error) {
      _log.warning('The pace of the 3D video could not be kept: $error');
    }
  }

  /// Whether the job [id] of the graphics card may start now: the card has the memory free that a job of [kind] needs
  /// (gpuNeedOf: 3.5 GiB for a panorama; 2.5 GiB on a dedicated card for a splat scene), or nothing is asked of it
  /// (tools without a budget). First, once per job, the app lets go of its share of the card and the card is asked
  /// again while that memory comes back, until the job would run whole (a panorama in one segment). Short, the job
  /// waits with the figures and the lane with it, asked again after ConversionTools.gpuRecheck; past
  /// ConversionTools.gpuGiveUp of the lane's wait (counted from its first figures shown), it leaves the queue with
  /// them, unless it keeps waiting, and a job behind it asks the card once, without a release; it fails when no card
  /// can take it. False too when it was cancelled meanwhile.
  Future<bool> _graphicsCardReady(String id, ConversionTools tools, ConversionKind kind) async {
    final budget = tools.gpuBudget;
    // An enhanced photo on a Mac asks no card: Metal gives no figure of the memory free (see the top of this file)
    if (budget == null || (tools.unifiedMemory && kind.isEnhance)) {
      return true;
    }
    // Behind a job that left the queue for the memory, a job of the card asks it once and goes the same way unless the
    // memory came free: the app's share was let go already, and the wait was shown for the whole time
    final behindGiveUp =
        !(state.byId(id)?.keepsWaiting ?? false) && (_gpuShort?.elapsed ?? Duration.zero) >= tools.gpuGiveUp;
    var released = false;
    final release = tools.releaseGraphics;
    if (!behindGiveUp && release != null && _gpuReleased.add(id)) {
      _set(id, (job) => job.copyWith(waitingFor: () => ConversionWait.graphicsRelease));
      try {
        final what = await release().timeout(tools.gpuSettle);
        released = what.settles;
        _log.info('Before the graphics card job $id: $what');
      } on TimeoutException {
        // A turn of the player pool holds it (libmpv held one for 71 s on 1 November 2026): its players go later, and
        // the card is asked meanwhile, then again while their memory comes back
        released = true;
        _log.warning('The app did not let go of its share of the graphics card within ${tools.gpuSettle.inSeconds} s');
      } catch (error, stack) {
        _log.warning('The app could not let go of its share of the graphics card for $id', error, stack);
      }
      if (!_stillWaiting(id)) {
        return false;
      }
    }
    var check = await _askCard(id, budget, kind);
    // The memory of the players closed comes back within seconds: asked again until the generator would run whole, or
    // the time is up (it may start in segments with less, slower)
    final polls = released && tools.gpuSettlePoll > Duration.zero
        ? (tools.gpuSettle.inMicroseconds / tools.gpuSettlePoll.inMicroseconds).ceil()
        : 0;
    for (var poll = 0; poll < polls; poll++) {
      if (check is GpuBudgetUnavailable || (check is GpuBudgetReady && check.whole) || !_stillWaiting(id)) {
        break;
      }
      await Future<void>.delayed(tools.gpuSettlePoll);
      if (!_stillWaiting(id)) {
        return false;
      }
      check = await _askCard(id, budget, kind);
    }
    if (!_stillWaiting(id)) {
      return false;
    }
    final job = state.byId(id)!;
    switch (check) {
      case GpuBudgetReady(:final free, :final appHolds, :final whole):
        _gpuShort = null;
        _gpuReleased.remove(id);
        _graphicsFree[id] = free;
        _log.info(
          'The graphics card has $free bytes free for $id (the app holds ${appHolds ?? 'an unknown share'})'
          '${whole ? '' : ': the generation will run in segments, slower'}',
        );
        return true;
      case GpuBudgetWait(:final free, :final need, :final appHolds):
        final shortfall = GpuShortfall(need: need, free: free, appHolds: appHolds);
        // The time counts from the first answer whose figures are shown, after the release and its settle
        final waited = (_gpuShort ??= Stopwatch()..start()).elapsed;
        final held = appHolds == null ? 'an unknown share' : '$appHolds bytes';
        _log.info('The graphics card has $free bytes free for $id, $need needed, the app holding $held');
        if (!job.keepsWaiting && waited >= tools.gpuGiveUp) {
          _gpuReleased.remove(id);
          _set(id, (job) => job.copyWith(waitingFor: () => null, gpuShortfall: () => shortfall));
          _end(
            id,
            ImmersiveErrorCode.gpuMemoryShort,
            '$free bytes free of the $need needed after ${waited.inSeconds} s, the app holding $held',
          );
          return false;
        }
        _set(id, (job) => job.copyWith(waitingFor: () => ConversionWait.graphicsMemory, gpuShortfall: () => shortfall));
        _gpuWaits = true;
        _gpuRecheck?.cancel();
        final left = tools.gpuGiveUp - waited;
        _gpuRecheck = Timer(job.keepsWaiting || left > tools.gpuRecheck ? tools.gpuRecheck : left, () {
          _gpuRecheck = null;
          _gpuWaits = false;
          _pump();
        });
        return false;
      case GpuBudgetUnavailable(:final reason):
        _gpuReleased.remove(id);
        _end(id, ImmersiveErrorCode.gpuUnavailable, reason.name);
        return false;
    }
  }

  /// Whether the job [id] still waits for its turn, the queue not disposed meanwhile (a wait for the card awaits)
  bool _stillWaiting(String id) => !_disposed && state.byId(id)?.state == ConversionState.waiting;

  /// The answer of the card for the job [id], asked with the need of its [kind] (gpuNeedOf); a question that fails is
  /// a card that did not answer
  Future<GpuBudgetCheck> _askCard(String id, GpuBudget budget, ConversionKind kind) async {
    try {
      return await budget.check(
        need: switch (kind.enhanceLevel) {
          final level? => enhanceGpuNeedOf(level),
          null => gpuNeedOf(kind.output),
        },
      );
    } catch (error, stack) {
      _log.warning('The graphics card could not be asked for $id', error, stack);
      return const GpuBudgetUnavailable(AiGateReason.gpuNoAnswer);
    }
  }

  /// The spec of [job] for its engine; null for a panorama whose engine names no generator, and for a splat scene
  /// without its photos. A splat scene is given its .ply ([companion]), its copy for the headset ([headsetCopy], Detailed
  /// and Maximum) and the times of its steps on this computer
  /// ([timings], those of a job of 150 images, ConversionKind.timingsKey).
  ImmersiveJobSpec? _specOf(
    ConversionJob job,
    ConversionTools tools,
    ConversionEngine kindEngine, {
    required ImmersiveSource source,
    required ImmersiveSource original,
    required PanoramaXmp? parent,
    required String part,
    required AiTimings timings,
    String? companion,
    String? headsetCopy,
    ReliefVersion relief = ReliefVersion.v1,
  }) {
    final derivativeId = tools.newDerivativeId();
    final created = StereoPhotoXmp.xmpDateTime(tools.now());
    final exif = _withSoftware(job.source.exif, tools.software);
    switch (job.kind) {
      case ConversionKind.sbsFromPhoto:
        return ImmersiveJob(
          id: job.id,
          source: source,
          partPath: part,
          quarterTurns: job.quarterTurns,
          parallax: job.reliefStrength.parallax,
          derivativeId: derivativeId,
          creatorTool: tools.creatorTool,
          created: created,
          relief: relief,
          exif: exif,
        );
      case ConversionKind.sceneFromPhoto:
        return SceneJob(
          id: job.id,
          sources: [source],
          partPath: part,
          quarterTurns: job.quarterTurns,
          derivativeId: derivativeId,
          creatorTool: tools.creatorTool,
          created: created,
          exif: exif,
        );
      case ConversionKind.panoramaFromPhoto:
        final generator = kindEngine.generator;
        final steps = kindEngine.steps;
        if (generator == null || steps == null) {
          return null;
        }
        return PanoramaJob(
          id: job.id,
          source: source,
          partPath: part,
          quarterTurns: job.quarterTurns,
          derivativeId: derivativeId,
          creatorTool: tools.creatorTool,
          created: created,
          exif: exif,
          generator: generator,
          steps: steps,
          seed: tools.newSeed(),
          graphicsBudget: switch ((_graphicsFree[job.id], tools.gpuBudget)) {
            (final free?, final budget?) => panoramaGeneratorBudget(free, windows: budget.windows),
            _ => null,
          },
        );
      case ConversionKind.splatScene:
        final splat = job.splat;
        if (splat == null || splat.members.isEmpty) {
          return null;
        }
        final key = job.kind.timingsKey(fromVideo: job.fromVideo);
        return SplatJob(
          id: job.id,
          lead: source,
          members: splat.members,
          isVideo: job.fromVideo,
          settings: splat.settings,
          partPath: part,
          plyPartPath: companion,
          headsetPartPath: headsetCopy,
          derivativeId: derivativeId,
          creatorTool: tools.creatorTool,
          created: created,
          exif: exif,
          timings: {
            for (final stage in job.kind.stagesOf(fromVideo: job.fromVideo))
              if (timings.of(key, stage.name) case final millis?) stage: Duration(milliseconds: millis),
          },
          plannedImages: splat.images,
        );
      case ConversionKind.stereoVideo:
        // Run by its own engine (_runVideo)
        return null;
      case ConversionKind.enhanceSharpen || ConversionKind.enhanceRebuild || ConversionKind.enhanceNatural:
        final settings = job.enhance ?? EnhanceSettings.of(job.kind.enhanceLevel!);
        return EnhanceJob(
          id: job.id,
          source: source,
          partPath: part,
          derivativeId: derivativeId,
          creatorTool: tools.creatorTool,
          created: created,
          level: settings.level,
          strength: settings.strength,
          layout: settings.layout,
          exif: exif,
        );
      case ConversionKind.stereoPanoramaFromPanorama:
        return StereoPanoramaJob(
          id: job.id,
          source: source,
          photo: parent == null ? null : original,
          parent: parent,
          partPath: part,
          quarterTurns: job.quarterTurns,
          derivativeId: derivativeId,
          creatorTool: tools.creatorTool,
          created: created,
          exif: exif,
        );
    }
  }

  /// The panorama at [path] a chained job reads, and its packet. Throws a [ConversionException]: sourceLost when it
  /// is gone or names no photo.
  Future<(ImmersiveSource, PanoramaXmp)> _panoramaAt(String path) async {
    final head = await readFileHead(path);
    final xmp = head == null ? null : ImmersiveXmp.findIn(head);
    if (xmp is! PanoramaXmp || xmp.sourceName == null || xmp.sourceSize == null || xmp.sourceSha1 == null) {
      throw ConversionException(
        ImmersiveErrorCode.sourceLost,
        head == null ? 'The 360° panorama is gone' : 'The 360° panorama does not name its photo',
      );
    }
    try {
      final size = await File(path).length();
      // Its own sum is never written: the 3D version is a version of the photo
      return (ImmersiveSource(name: p.basename(path), size: size, sha1: '', path: path), xmp);
    } on FileSystemException catch (error) {
      throw ConversionException(ImmersiveErrorCode.sourceLost, error.osError?.message ?? error.message);
    }
  }

  /// The packet of [source] when it is a panorama the app generated that names its photo, null for any other picture
  /// (a 360° photo of the user)
  Future<PanoramaXmp?> _generatedPanoramaIn(ImmersiveSource source) async {
    final path = source.path;
    final bytes = source.bytes;
    final head = path != null
        ? await readFileHead(path)
        : bytes == null
        ? null
        : Uint8List.sublistView(bytes, 0, math.min(bytes.length, versionHeadLength));
    final xmp = head == null ? null : ImmersiveXmp.findIn(head);
    return xmp is PanoramaXmp && xmp.sourceName != null && xmp.sourceSize != null && xmp.sourceSha1 != null
        ? xmp
        : null;
  }

  /// The photo [panorama] names, for a panorama chosen by itself: where its file is, the queue does not know
  ImmersiveSource _photoNamedBy(PanoramaXmp panorama) => ImmersiveSource(
    name: panorama.sourceName!,
    size: panorama.sourceSize!,
    sha1: panorama.sourceSha1!,
    bytes: Uint8List(0),
  );

  /// The photo a panorama was made from, as its packet names it: its file on this computer when the job came from one,
  /// so that the writer never takes its place
  ImmersiveSource _photoOf(ConversionSource photo, PanoramaXmp panorama) {
    final folder = photo.folder;
    return ImmersiveSource(
      name: panorama.sourceName!,
      size: panorama.sourceSize!,
      sha1: panorama.sourceSha1!,
      path: folder == null ? null : p.join(folder, photo.name),
      bytes: folder == null ? Uint8List(0) : null,
    );
  }

  /// The version of the original of [job] of its kind with its settings, null when there is none or the engine cannot
  /// tell its key before the run. A search that fails (the index closed, a drive gone to sleep) finds none: the
  /// original is fine, so the photo is converted, never failed for it.
  ///
  /// A 3D version chained after its panorama ([parent], the packet of the panorama it reads) is the same only when it
  /// was made from that panorama: its key names the depth model and the turns, not the panorama, and the 3D version of
  /// another panorama of the photo would otherwise skip this one, or be replaced while its panorama stays.
  Future<ExistingVersion?> _sameSettings(
    ConversionTools tools,
    ConversionEngine kindEngine,
    ConversionJob job,
    ImmersiveSource source,
    ImmersiveSource original,
    ConversionTarget target, {
    PanoramaXmp? parent,
  }) async {
    try {
      final key = await kindEngine.settingsKeyOf(job, source);
      final panoramaId = parent?.derivativeId;
      if (key == null || (parent != null && panoramaId == null)) {
        return null;
      }
      final rule = DerivedRuleOriginal(
        name: original.name,
        size: original.size,
        folder: job.source.folder,
        sha1: original.sha1,
      );
      bool Function(ExistingVersion version)? where;
      if (parent != null) {
        where = (version) => switch (version.xmp) {
          StereoPanoramaXmp(:final parentDerivativeId) => parentDerivativeId == panoramaId,
          _ => false,
        };
      }
      final found = await tools.finder.withSettings(
        rule,
        key,
        folder: target.folder,
        onlyInFolder: job.existing == ExistingVersionChoice.replace,
        kind: job.kind.output,
        where: where,
      );
      if (found != null) {
        return found;
      }
      // The folder of the original on a share, for Skip: a 3D version waiting to be made from this panorama reads its
      // file on this computer, so a panorama followed by one is made again rather than skipped for one on the share
      final chained = state.jobs.any((other) => other.parentId == job.id);
      if (job.source case final RemoteVersionLookup photo when job.existing == ExistingVersionChoice.skip && !chained) {
        return await photo.versionWithSettings(rule, key, kind: job.kind.output, where: where);
      }
      return null;
    } catch (error, stack) {
      _log.warning('The versions of ${job.source.name} could not be looked up', error, stack);
      return null;
    }
  }

  /// The times of the steps this computer measured, read once
  Future<Map<String, Map<String, int>>> _measuredTimings(ConversionTools tools) async {
    final kept = _measured;
    if (kept != null) {
      return kept;
    }
    try {
      return _measured = (await tools.settings?.read())?.timings ?? const {};
    } catch (error) {
      _log.warning('The times of the steps could not be read: $error');
      return _measured = const {};
    }
  }

  /// Lets the engine of job [id] drop what it kept until its file was saved (ImmersiveResult.afterSaved)
  Future<void> _afterSaved(String id, ImmersiveResult result) async {
    try {
      await result.afterSaved?.call();
    } catch (error) {
      _log.warning('What the engine of $id kept could not be let go', error);
    }
  }

  /// Takes in the times of the steps of a job that ended well, kept under [key] (ConversionKind.timingsKey)
  /// Writes the photo of the splat scene of [job] saved at [spzPath] beside it, "moped_splat.jpg" beside
  /// "moped_splat.spz", carrying [scene] (the .spz of Headset, the copy for the headset of Detailed and Maximum): the
  /// scene shows in the Photos grid through it (splat_scene_photo.dart). Nothing when the tools write no photo or the
  /// copy for the headset was not saved; a photo that cannot be made is dropped, the scene done all the same.
  Future<void> _writeScenePhoto(
    String id,
    ConversionJob job,
    ConversionTools tools,
    ConversionCompanionOutput companions,
    String spzPath,
    String? scene,
    ImmersiveSource original,
  ) async {
    final maker = tools.splatPhoto;
    final details = job.splat;
    final target = job.target;
    if (maker == null || scene == null || details == null || target == null) {
      return;
    }
    String? part;
    try {
      part = await companions.beginCompanion(state.byId(id) ?? job, splatScenePhotoNameOf(target.fileName));
      await maker(
        SplatScenePhotoRequest(
          scene: File(scene),
          sceneName: p.basename(scene),
          out: File(part),
          date: splatScenePhotoDateOf(details.members.map((member) => member.taken), tools.now()),
          quality: details.settings.quality,
          software: tools.software ?? tools.creatorTool,
          creatorTool: tools.creatorTool,
        ),
      );
      final written = await companions.finishCompanion(
        state.byId(id) ?? job,
        part,
        versionPath: spzPath,
        original: original,
      );
      part = null;
      _log.info('The photo of the splat scene $id, for the Photos grid: $written');
    } catch (error) {
      _log.warning('The photo of the splat scene $id could not be saved: $error');
      final left = part;
      if (left != null) {
        await tools.output.discard(left).catchError((Object _) {});
      }
    }
  }

  Future<void> _keepTimings(
    ConversionTools tools,
    String key,
    Map<ImmersiveStage, Duration> stageTimes, {
    SplatResultDetails? splat,
  }) async {
    final store = tools.settings;
    if (store == null || (stageTimes.isEmpty && splat == null)) {
      return;
    }
    final times = {for (final MapEntry(key: stage, value: time) in stageTimes.entries) stage.name: time.inMilliseconds};
    try {
      final kept = await store.update(
        (settings) => settings.copyWith(
          timings: times.isEmpty ? null : AiTimings.merged(settings.timings, key, times),
          splatGaussians: splat == null
              ? null
              : SplatSizes.merged(
                  settings.splatGaussians,
                  splat.quality,
                  splat.subject,
                  spz: splat.gaussians,
                  scene: splat.sceneGaussians,
                ),
        ),
      );
      _measured = kept.timings;
    } catch (error) {
      _log.warning('The times of the steps could not be kept: $error');
    }
  }

  /// Ends a job that made no file: cancelled, or failed with [code]; a disk full pauses the queue. A failure writes one
  /// warning (since release 44: an engine tells its failures in its result, which nothing wrote before): the job, its
  /// kind, its code and the first line of [message], the engine of a panorama writing the whole message with the end of
  /// sd-cli's output; none when the caller [logged] it already, with its stack
  void _end(String id, ImmersiveErrorCode code, [String? message, String? keptFolder, bool logged = false]) {
    // An enhanced photo asked to pause ends paused whatever stopped it, and runs again from its start at Resume
    if (_pausing.remove(id) && (code == ImmersiveErrorCode.cancelled || code == ImmersiveErrorCode.modelFailed)) {
      _set(id, (job) => job.copyWith(state: ConversionState.paused, remaining: () => null));
      return;
    }
    if (code == ImmersiveErrorCode.cancelled) {
      _set(id, (job) => job.copyWith(state: ConversionState.cancelled, remaining: () => null));
      return;
    }
    if (!logged) {
      final kind = (_disposed ? null : state.byId(id))?.kind.name ?? 'unknown kind';
      final said = message == null ? '' : ': ${_firstLineOf(message)}';
      _log.warning('Conversion $id ($kind) failed: ${code.name}$said');
    }
    _set(
      id,
      (job) => job.copyWith(
        state: ConversionState.failed,
        error: code,
        message: message,
        remaining: () => null,
        keptFolder: keptFolder,
      ),
    );
    if (code == ImmersiveErrorCode.diskFull && !_disposed) {
      _diskFull.add(id);
      state = state.copyWith(isPaused: true);
    }
  }

  /// What the engine reports, never going back: the root isolate and the worker of the real engine may both tell the
  /// reading of a photo that is not a JPEG, and a step or a percentage shown again lower would look like a restart.
  /// The step of a long step and the time left come with it.
  void _progress(String id, ImmersiveProgress progress, AiTimings timings, DateTime Function() now) => _set(id, (job) {
    if (!job.state.isActive) {
      return job;
    }
    final reported = ConversionState.of(progress.stage);
    final moved = reported.index > job.state.index;
    final shown = moved ? reported : job.state;
    final at = now();
    if (moved) {
      _stepStarted[id] = at;
    }
    // Only the step shown tells its own count
    final current = reported == shown;
    final started = _stepStarted[id] ?? at;
    final stage = shown.stage!;
    return job.copyWith(
      state: shown,
      perMille: math.max(job.perMille, progress.perMille.clamp(0, 1000)),
      step: current ? () => progress.step : null,
      steps: current ? () => progress.steps : null,
      placed: progress.placed,
      leftOut: progress.leftOut,
      // Each step of the generation says it (null: whole, also when sd-cli goes back to one); kept after it
      segments: reported == ConversionState.generating ? () => progress.segments : null,
      tilePhase: current ? () => progress.tilePhase : null,
      remaining: () => conversionTimeLeft(
        job.kind,
        stage,
        timings: timings,
        inStage: at.difference(started),
        stageLeft: current ? progress.remaining : null,
      ),
    );
  });

  void _set(String id, ConversionJob Function(ConversionJob job) change) {
    if (_disposed) {
      return;
    }
    state = state.copyWith(jobs: [for (final job in state.jobs) job.id == id ? change(job) : job]);
  }
}

/// The code a failure of the engine of the 3D videos ends with: a disk full where the words of FFmpeg or of the system
/// say so (the queue pauses then, and Resume goes on from the work folder), else the failure of the engine
ImmersiveErrorCode videoFailureCode(String message) {
  final lower = message.toLowerCase();
  return lower.contains('no space left') || lower.contains('not enough space') || lower.contains('disk full')
      ? ImmersiveErrorCode.diskFull
      : ImmersiveErrorCode.modelFailed;
}

/// Whether [error] says the drive is full: ENOSPC (28) elsewhere, ERROR_DISK_FULL (112) or ERROR_HANDLE_DISK_FULL (39)
/// on Windows
bool isDiskFullError(FileSystemException error) {
  final code = error.osError?.errorCode;
  return (Platform.isWindows ? code == 112 || code == 39 : code == 28) ||
      videoFailureCode(error.osError?.message ?? error.message) == ImmersiveErrorCode.diskFull;
}

/// The first line of [message], at most 300 characters: the rest of a failure of sd-cli is the end of its output, which
/// the engine of the panoramas writes once
String _firstLineOf(String message) {
  final line = message.split('\n').first.trim();
  return line.length > 300 ? '${line.substring(0, 300)}...' : line;
}

/// The fields of the original with the Software of the app: the file is made by it, whatever made the original
/// ("Adobe Lightroom" would be wrong on it)
ImmersiveExif _withSoftware(ImmersiveExif exif, String? software) => software == null
    ? exif
    : ImmersiveExif(
        dateTimeOriginal: exif.dateTimeOriginal,
        offsetTimeOriginal: exif.offsetTimeOriginal,
        latitude: exif.latitude,
        longitude: exif.longitude,
        altitude: exif.altitude,
        software: software,
      );

final conversionQueueProvider = NotifierProvider<ConversionQueueNotifier, ConversionQueueState>(
  ConversionQueueNotifier.new,
);
