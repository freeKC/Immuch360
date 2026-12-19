// The screens of "2D videos to 3D on the computer" (release 49, video3d-plan.md sections 4.2, 4.3 and 4.5), with a fake
// engine of the videos and a fake FFmpeg probe: "Make 3D (AI)" on a flat video in a selection and in the viewer; the
// dialog with its type "3D video", what it does, the experimental line, Quality, Strength and Full or
// Half with their defaults, the components with their sizes and licences before the videos can be read, then each
// refusal and each note of the plan with its words, the encoder of the one second test, the first guess, the memory,
// the free space needed (Convert waits for room), the name of the MP4, and Convert handing the job to the queue with
// those settings, kept for the next dialog. The panel: frames, pace, segment and time left while it runs, the photos let
// go first, Pause, Stop (asked first), Resume and Discard once paused, the error and its log, the MP4 made with Open and
// Show in folder, what a paused video waits for (its original or its folder), Cancel all pausing it. A FFmpeg program
// that does not start said in red with Retry. The close guard of a video being made, and the offer at the start to
// resume a video a quit stopped, with the original not found said. A video of the server (lot ai3d-remote-51): the
// dialog says it is downloaded first and Convert runs it, the panel tells its download, a Pause there keeps its bytes,
// too little room is said with both figures; a 360° video by the rules of its players is not offered as a flat one.

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/desktop/ai/creator/conversion_job.dart';
import 'package:immich_mobile/desktop/ai/creator/conversion_queue.dart';
import 'package:immich_mobile/desktop/ai/creator/desktop_conversion_tools.dart';
import 'package:immich_mobile/desktop/ai/creator/destination.dart';
import 'package:immich_mobile/desktop/ai/creator/existing_version_finder.dart';
import 'package:immich_mobile/desktop/ai/creator/safe_writer.dart';
import 'package:immich_mobile/desktop/ai/engine/immersive_engine.dart';
import 'package:immich_mobile/desktop/ai/hardware_gate.dart';
import 'package:immich_mobile/desktop/ai/library/versions_section.dart';
import 'package:immich_mobile/desktop/ai/memory_probe.dart';
import 'package:immich_mobile/desktop/ai/settings/desktop_ai_settings.dart';
import 'package:immich_mobile/desktop/ai/ui/conversion_dialog.dart';
import 'package:immich_mobile/desktop/ai/ui/conversions_panel.dart';
import 'package:immich_mobile/desktop/ai/ui/path_text.dart';
import 'package:immich_mobile/desktop/ai/ui/video_resume_offer.dart';
import 'package:immich_mobile/desktop/ai/video3d/ffmpeg_commands.dart';
import 'package:immich_mobile/desktop/ai/video3d/video_jobs.dart';
import 'package:immich_mobile/desktop/ai/video3d/video_original_copy.dart';
import 'package:immich_mobile/desktop/ai/video3d/video_source.dart';
import 'package:immich_mobile/desktop/library/folder_roots.dart';
import 'package:immich_mobile/desktop/window/close_guard.dart';
import 'package:immich_mobile/domain/models/ai_immersive/ai_components_manifest.dart';
import 'package:immich_mobile/domain/models/ai_immersive/relief_strength.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/services/ai_immersive/ai_components_service.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/actions/action.dart';
import 'package:immich_mobile/presentation/widgets/ai_immersive/relief_strength_choice.dart';
import 'package:immich_mobile/providers/ai_immersive/ai_components.provider.dart';
import 'package:immich_mobile/utils/asset_filter.dart';
import 'package:path/path.dart' as p;

import '../../../presentation/widgets/ai_immersive/fake_ai_components_service.dart';
import '../../../widget_tester_extensions.dart';
import '../fakes/fake_conversion_output.dart';
import '../fakes/fake_downloadable_original.dart';
import '../fakes/fake_gpu_probe.dart';
import '../fakes/fake_immersive_engine.dart';
import '../fakes/fake_video_job_engine.dart';
import '../fakes/recording_creator_files.dart';
import 'settle_still.dart';

const _gib = 1 << 30;

LocalAsset _asset(String name, {AssetType type = AssetType.video, int width = 1920, int height = 1080}) => LocalAsset(
  id: 'id-$name',
  name: name,
  type: type,
  createdAt: DateTime(2026, 11, 18, 9),
  updatedAt: DateTime(2026, 11, 18, 9),
  width: width,
  height: height,
  playbackStyle: type == AssetType.video ? AssetPlaybackStyle.video : AssetPlaybackStyle.image,
  isEdited: false,
);

/// The ffprobe of the synthetic phone clip of the study (portrait, HEVC 10 bit HLG, variable rate), its video stream
/// changed by [change], with [audio] tracks and [duration] seconds
Map<String, Object?> _phone({
  void Function(Map<String, Object?> video)? change,
  List<String> audio = const ['aac'],
  int subtitles = 0,
  double? duration,
}) {
  final json =
      jsonDecode(File('test/fixtures/video3d/ffprobe_phone_src.json').readAsStringSync()) as Map<String, Object?>;
  final streams = (json['streams']! as List).cast<Map<String, Object?>>();
  change?.call(streams.first);
  for (final (index, codec) in audio.indexed) {
    streams.add({'index': index + 1, 'codec_type': 'audio', 'codec_name': codec, 'channels': 2});
  }
  for (var index = 0; index < subtitles; index++) {
    streams.add({'index': audio.length + index + 1, 'codec_type': 'subtitle', 'codec_name': 'mov_text'});
  }
  if (duration != null) {
    (json['format']! as Map)['duration'] = '$duration';
    streams.first['duration'] = '$duration';
    streams.first['nb_frames'] = '${(duration * 30).round()}';
  }
  return json;
}

VideoDialogFacts _facts(Map<String, Object?> json, String name) {
  final source = VideoSource.fromFfprobe(json);
  final check = checkVideoSource(source, fileName: name);
  return VideoDialogFacts(
    check: check,
    durationSeconds: source?.duration,
    frames: source == null || check.grid == null ? null : source.frameCount,
  );
}

/// The ffprobe of a stitched 360° video of [width] x [height] at 30 fps, its Spherical Mapping side data when [tagged]
Map<String, Object?> _sphereJson({int width = 5760, int height = 2880, bool tagged = true, String rate = '30/1'}) => {
  'streams': [
    {
      'index': 0,
      'codec_type': 'video',
      'codec_name': 'h264',
      'width': width,
      'height': height,
      'pix_fmt': 'yuv420p',
      'r_frame_rate': rate,
      'avg_frame_rate': rate,
      'nb_frames': '${(10 * double.parse(rate.split('/')[0]) / double.parse(rate.split('/')[1])).round()}',
      'duration': '10.0',
      'side_data_list': [
        if (tagged) {'side_data_type': 'Spherical Mapping', 'projection': 'equirectangular'},
      ],
      'disposition': {'attached_pic': 0},
    },
    {'index': 1, 'codec_type': 'audio', 'codec_name': 'aac', 'channels': 2},
  ],
  'format': {'duration': '10.0', 'start_time': '0.000000'},
};

/// The facts the dialog reads of a video as it says (VideoProjectionAsk.auto), kept so that a 2:1 one can be read again
VideoDialogFacts _autoFacts(Map<String, Object?> json, String name) {
  final source = VideoSource.fromFfprobe(json);
  final check = checkVideoSource(source, fileName: name, ask: VideoProjectionAsk.auto);
  return VideoDialogFacts(
    check: check,
    durationSeconds: source?.duration,
    frames: source?.frameCount,
    source: source,
    fileName: name,
  );
}

/// The FFmpeg program as the dialog reads it: the facts of each video by its name, the encoder of the test
class _Probe implements VideoDialogProbe {
  final byName = <String, VideoDialogFacts>{};
  VideoEncoder? encoderFound = VideoEncoder.h264VaapiFull;

  /// The encoder found by the width of the frame tested, when set (else [encoderFound])
  VideoEncoder? Function(int width)? encoderAt;
  final read_ = <String>[];
  final tested = <(int, int)>[];

  @override
  Future<VideoDialogFacts> read(String path, {bool marked360 = false}) async {
    read_.add(p.basename(path));
    return byName[p.basename(path)] ?? _facts(_phone(), p.basename(path));
  }

  @override
  Future<VideoEncoder?> encoder(int width, int height, VideoRate rate) async {
    tested.add((width, height));
    return encoderAt != null ? encoderAt!(width) : encoderFound;
  }

  /// The encoder this computer remembers as stopped during a 3D video, by the frame ("3072x3072")
  final stopped = <String, VideoEncoder>{};

  @override
  Future<VideoEncoder?> stoppedBefore(int width, int height) async => stopped['${width}x$height'];
}

class _GateFiles implements AiComponentFiles {
  _GateFiles(this.service, this.folder);

  final FakeAiComponentsService service;
  final String folder;

  @override
  Future<File?> verifiedFile(AiComponent component) async =>
      stateOf(component) == AiComponentState.installed ? File(p.join(folder, component.id)) : null;

  @override
  AiComponentState stateOf(AiComponent component) => service.statusOf(component).state;
}

class _Originals implements ConversionAssetFiles {
  final byName = <String, LibraryOriginal>{};

  /// The videos of the server, downloaded by their job
  final remote = <String, FakeDownloadableOriginal>{};

  @override
  Future<({OriginalLocation location, ConversionSource source})?> locate(BaseAsset asset) async {
    if (remote[asset.name] case final source?) {
      return (location: ServerOriginal(name: asset.name), source: source);
    }
    final original = byName[asset.name];
    return original == null ? null : (location: original, source: LocalFileSource(original.path));
  }
}

class _LocalVolumes implements FolderVolumes {
  @override
  FolderVolume? of(String folder) =>
      FolderVolume(volumeKey: 'local', folderKey: 'local:$folder', mountPoint: '/', isNetwork: false);

  @override
  bool isNetworkMount(String folder) => false;
}

class _Memory implements MemoryProbe {
  const _Memory();

  @override
  MemoryFacts read() => const MemoryFacts(physical: 64 << 30, available: 48 << 30);
}

void main() {
  late Directory root;
  late String videos;
  late Directory support;
  late RecordingCreatorFiles files;
  late SafeWriter writer;
  late DesktopAiSettingsStore store;
  late VideoJobsStore jobs;
  late FakeAiComponentsService service;
  late _Originals originals;
  late _Probe probe;
  late FakeVideoJobEngine engine;
  late int memory;
  late int? free;
  late List<String> openedFolders;
  late List<String> viewed;
  late bool flatVideo;
  late FakeImmersiveEngine photos;

  /// The videos the app takes for 360° ones (aiVideo360Provider), by name
  late Set<String> marked360;

  /// The FFmpeg program does not start although its components are there: 'null' for no probe, 'throw' for a failure
  late String? probeBroken;

  /// The download folder of the destination session, as the disk gives it
  late Future<String> Function() downloadFolder;

  final videoComponents = aiComponentsFor(AiPlatform.linuxX64, feature: AiFeature.stereoVideo);
  // The 3D photos and the 3D videos
  final linux = {...aiComponentsFor(AiPlatform.linuxX64), ...videoComponents};
  final rules = LibraryPathRules(context: p.context, caseFold: false);

  setUp(() {
    root = Directory.systemTemp.createTempSync('video3d_screens');
    videos = p.join(root.path, 'Videos');
    Directory(videos).createSync();
    support = Directory(p.join(root.path, 'support'))..createSync();
    files = RecordingCreatorFiles();
    writer = SafeWriter(
      files: files,
      journal: InflightJournal(settingsDirectory: () async => support),
      processId: 4242,
    );
    store = DesktopAiSettingsStore(settingsDirectory: () async => support);
    jobs = VideoJobsStore(settingsDirectory: () async => support);
    service = FakeAiComponentsService(states: {for (final component in linux) component: AiComponentState.installed});
    originals = _Originals();
    probe = _Probe();
    engine = FakeVideoJobEngine(logFolder: p.join(root.path, 'logs'));
    memory = 32 * _gib;
    free = 500 * _gib;
    openedFolders = [];
    viewed = [];
    flatVideo = true;
    photos = FakeImmersiveEngine();
    probeBroken = null;
    marked360 = {};
    downloadFolder = () async => p.join(root.path, 'Downloads');
  });

  tearDown(() {
    for (var attempt = 0; attempt < 20; attempt++) {
      try {
        root.deleteSync(recursive: true);
        return;
      } on FileSystemException {
        sleep(const Duration(milliseconds: 100));
      }
    }
  });

  void original(String name) {
    final path = p.join(videos, name);
    File(path).writeAsBytesSync(List.generate(200, (i) => i & 0xff));
    originals.byName[name] = LibraryOriginal(
      name: name,
      path: path,
      rootId: 'local:$videos',
      rootPath: videos,
      rootIsNetwork: false,
    );
  }

  List<Override> overrides({List<BaseAsset> selected = const []}) {
    final output = SafeWriterOutput(writer: writer);
    return [
      aiFeaturesEnabledProvider.overrideWith((ref) => true),
      aiComponentsServiceProvider.overrideWithValue(service),
      desktopAiGateProvider.overrideWithValue(
        HardwareGate(
          components: _GateFiles(service, root.path),
          facts: () => AiHardwareFacts(abi: Abi.linuxX64, processors: 16, physicalMemory: memory),
          loadRuntime: (path) async => (version: '1.31.0', error: null),
          gpu: FakeGpuProbe.of(FakeGpuReports.rtx4060),
        ),
      ),
      conversionEnginesProvider.overrideWithValue(const {}),
      videoJobEngineProvider.overrideWithValue(engine),
      videoDialogProbeProvider.overrideWithValue(() async {
        if (probeBroken == 'throw') {
          throw StateError('The runner of the programs did not start');
        }
        if (probeBroken == 'null') {
          return null;
        }
        final found = videoComponents.every(
          (component) => service.statusOf(component).state == AiComponentState.installed,
        );
        return found ? probe : null;
      }),
      aiFreeSpaceProvider.overrideWithValue(
        (folder) async => free == null ? null : AiFreeSpace(free: free!, volume: '/'),
      ),
      conversionFactsReaderProvider.overrideWith(
        (ref) =>
            (asset) async => ConversionPhotoFacts(isPanorama: marked360.contains(asset.name)),
      ),
      conversionAssetFilesProvider.overrideWithValue(originals),
      destinationSessionFactoryProvider.overrideWithValue(
        (jobs, settings) => DestinationSession(
          jobs,
          store: settings,
          writer: writer,
          volumes: _LocalVolumes(),
          downloadFolder: () => downloadFolder(),
          rules: rules,
        ),
      ),
      desktopAiSettingsStoreProvider.overrideWithValue(store),
      aiWriteGuardProvider.overrideWithValue((folder) async => true),
      safeWriterOutputProvider.overrideWithValue(output),
      aiAppVersionProvider.overrideWith((ref) async => '3.4.4'),
      conversionToolsProvider.overrideWithValue(
        ConversionTools(
          engine: photos,
          output: FakeConversionOutput(),
          finder: ExistingVersionFinder(),
          creatorTool: 'Immuch360 Desktop 3.4.4 (linux)',
          settings: store,
          video: engine,
          videoJobs: jobs,
          memory: const _Memory(),
        ),
      ),
      conversionThumbnailProvider.overrideWithValue((asset) => const ColoredBox(color: Colors.grey)),
      conversionFolderOpenerProvider.overrideWithValue((folder) async => openedFolders.add(folder)),
      versionOpenerProvider.overrideWithValue(viewed.add),
      aiFlatPhotoProvider.overrideWith((ref, asset) => asset.isImage),
      aiFlatVideoProvider.overrideWith((ref, asset) => asset.isVideo && flatVideo),
      assetsActionProvider.overrideWith((ref, source) => AssetFilter(selected)),
    ];
  }

  /// No gesture of the destination session runs: the answers of the dialog that a gesture turns off are on again (the
  /// kinds, `ai_conversion_type_*`, off while `_gestures` is not 0, and the video choices, `ai_conversion_video_*`, off
  /// while `busy`, in conversion_dialog.dart); the "Save to" choices are not read, since no gesture turns them off (the
  /// chosen folder has no `enabled:`); true on a screen without those answers
  bool idle(WidgetTester tester) {
    final answers = RegExp(r'^ai_conversion_(type|video)_');
    bool answer(Widget widget) {
      final key = widget.key;
      return widget is RadioListTile && key is ValueKey<String> && answers.hasMatch(key.value);
    }

    final tiles = tester.widgetList<RadioListTile>(find.byWidgetPredicate(answer));
    return tiles.isEmpty || tiles.any((tile) => tile.enabled ?? true);
  }

  /// Until the screen is still, [until] holds and no gesture of the dialog runs (the folders checked again after an
  /// answer take real time, as the first check: Convert waits for them), then still again: the change [until] waited
  /// for is drawn
  Future<void> settle(WidgetTester tester, {bool Function()? until}) async {
    Object? watched() => '${files.calls.length} ${probe.read_.length}';
    await settleStill(tester, watched: watched, until: () => (until?.call() ?? true) && idle(tester));
    if (until != null) {
      await settleStill(tester, watched: watched);
    }
  }

  Future<DesktopAiSettings> keptSettings(WidgetTester tester) async {
    DesktopAiSettings? read;
    unawaited(store.read().then((settings) => read = settings));
    for (var step = 0; step < 500 && read == null; step++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    return read ?? fail('desktop_ai.json was not read in time');
  }

  Future<void> tapIn(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
  }

  /// Taps [finder], an answer, a size, a quality or a strength of the dialog, once the dialog takes it: they are off
  /// while a gesture of the destination session runs (`busy` of conversion_dialog.dart: the folders checked as the
  /// dialog opens), and a tap then is lost (Desktop CI 50212075390 and 50355991029: the answer 360° never taken)
  Future<void> tapEnabled(WidgetTester tester, Finder finder) async {
    bool enabled() {
      final widget = tester.widget(finder);
      if (widget is RadioListTile) {
        return widget.enabled ?? true;
      }
      final segments = find.ancestor(of: finder, matching: find.byType(SegmentedButton<ReliefStrength>));
      return tester.widget<SegmentedButton<ReliefStrength>>(segments.first).onSelectionChanged != null;
    }

    await settle(tester, until: enabled);
    await tapIn(tester, finder);
  }

  Future<ProviderContainer> openDialog(WidgetTester tester, List<BaseAsset> assets) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpConsumerWidget(
      Scaffold(
        body: Consumer(
          builder: (context, ref, _) => TextButton(
            key: const Key('open'),
            onPressed: () => unawaited(openConversionDialog(context, ref, assets)),
            child: const Text('open'),
          ),
        ),
      ),
      overrides: overrides(),
    );
    await tester.tap(find.byKey(const Key('open')));
    await settle(tester);
    return ProviderScope.containerOf(tester.element(find.byKey(const Key('ai_conversion_dialog'))));
  }

  Finder convert() => find.byKey(const Key('ai_conversion_convert'));
  bool convertEnabled(WidgetTester tester) => tester.widget<FilledButton>(convert()).onPressed != null;
  String note(WidgetTester tester, String key) =>
      tester.widget<Text>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text))).data!;

  testWidgets('idle(): the answers a gesture turns off are read, not the Save to choices', (tester) async {
    Widget answers({required bool busy}) => MaterialApp(
      home: Material(
        child: RadioGroup<int>(
          groupValue: 0,
          onChanged: (_) {},
          child: Column(
            children: [
              RadioListTile<int>(key: const Key('ai_conversion_type_sbs'), value: 0, enabled: !busy),
              RadioListTile<int>(key: const Key('ai_conversion_video_as_360'), value: 1, enabled: !busy),
              const RadioListTile<int>(key: Key('ai_conversion_chosen_folder'), value: 2),
            ],
          ),
        ),
      ),
    );
    await tester.pumpWidget(answers(busy: true));
    expect(idle(tester), isFalse, reason: 'the answers are off while a gesture runs, the chosen folder is always on');
    await tester.pumpWidget(answers(busy: false));
    expect(idle(tester), isTrue);
  });

  group('the entry', () {
    Future<void> pumpEntry(
      WidgetTester tester,
      List<BaseAsset> selected, {
      ActionSource source = ActionSource.timeline,
    }) => tester.pumpConsumerWidget(
      Scaffold(
        body: DesktopMakeImmersiveButton(source: source, menuItem: source == ActionSource.viewer),
      ),
      overrides: overrides(selected: selected),
    );

    testWidgets('a selection of videos has "Make 3D (AI)" once the 3D video type is offered', (tester) async {
      await pumpEntry(tester, [_asset('clip.mp4')]);
      expect(find.byKey(const Key('ai_make_3d')), findsOneWidget);
      expect(find.text('Make 3D (AI)'), findsOneWidget);
    });

    testWidgets('in the viewer, a flat video has it, a video already 3D or 360° has not', (tester) async {
      await pumpEntry(tester, [_asset('clip.mp4')], source: ActionSource.viewer);
      expect(find.byKey(const Key('ai_make_3d')), findsOneWidget);

      flatVideo = false;
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpEntry(tester, [_asset('clip_SBS.mp4')], source: ActionSource.viewer);
      expect(find.byKey(const Key('ai_make_3d')), findsNothing);
    });

    test('a video is flat unless its name words or its frame tell two eyes; a photo is never a 3D video', () {
      expect(videoSkipOf(_asset('clip.mp4'), const ConversionPhotoFacts()), isNull);
      for (final name in ['clip_SBS.mp4', 'clip_3D_LRF_Full_SBS.mp4', 'clip_OU.mp4', 'clip_HSBS.mkv']) {
        expect(
          videoSkipOf(_asset(name), const ConversionPhotoFacts()),
          ConversionSkipReason.alreadyStereo,
          reason: name,
        );
      }
      expect(
        videoSkipOf(_asset('wide.mp4', width: 3840, height: 1080), const ConversionPhotoFacts()),
        ConversionSkipReason.alreadyStereo,
      );
      expect(
        videoSkipOf(_asset('trip.mp4', width: 5760, height: 2880), const ConversionPhotoFacts(isPanorama: true)),
        isNull,
      );
      // A 360° video that is not made 360° 3D in this version: two eyes already, VR180, the raw file of a camera
      expect(
        videoSkipOf(_asset('trip.mp4', width: 5760, height: 5760), const ConversionPhotoFacts(isPanorama: true)),
        ConversionSkipReason.alreadyStereo,
      );
      expect(
        videoSkipOf(_asset('trip_VR180.mp4', width: 5760, height: 2880), const ConversionPhotoFacts(isPanorama: true)),
        ConversionSkipReason.vr180,
      );
      expect(
        videoSkipOf(
          _asset('VID_00_001.insv', width: 5760, height: 2880),
          const ConversionPhotoFacts(isPanorama: true, isRaw360: true),
        ),
        ConversionSkipReason.raw360Video,
      );
      expect(
        videoSkipOf(_asset('photo.jpg', type: AssetType.image), const ConversionPhotoFacts()),
        ConversionSkipReason.photo,
      );
    });
  });

  group('the dialog', () {
    testWidgets('before its components: what it does, experimental, its choices with their defaults, the downloads '
        'with their sizes and licences, nothing read yet, Convert off', (tester) async {
      service = FakeAiComponentsService(
        states: {
          for (final component in linux)
            if (!videoComponents.contains(component) || component.kind == AiComponentKind.runtime)
              component: AiComponentState.installed,
        },
      );
      original('clip.mp4');
      await openDialog(tester, [_asset('clip.mp4')]);

      // The type that takes a video, chosen at once
      expect(
        tester.widget<RadioGroup<ConversionKind>>(find.byKey(const Key('ai_conversion_types'))).groupValue,
        ConversionKind.stereoVideo,
      );
      expect(find.text('3D video'), findsOneWidget);
      expect(find.text('Relief estimated by AI from a single camera, 32 frames at a time'), findsOneWidget);
      expect(find.text('Not checked yet on a 3D screen or in a headset: tell us how it looks.'), findsOneWidget);
      expect(
        tester.widget<RadioGroup<VideoDepthQuality>>(find.byType(RadioGroup<VideoDepthQuality>)).groupValue,
        VideoDepthQuality.standard,
      );
      expect(find.text('Standard (392)'), findsOneWidget);
      expect(find.text('Fast (280)'), findsOneWidget);
      expect(find.text('Fine (518)'), findsOneWidget);
      expect(
        tester.widget<ReliefStrengthChoice>(find.byKey(const Key('ai_conversion_video_strength'))).value,
        ReliefStrength.subtle,
      );
      expect(tester.widget<RadioGroup<bool>>(find.byType(RadioGroup<bool>)).groupValue, isFalse);
      expect(find.text('Full side by side'), findsOneWidget);
      // The components to download, on Download only: the FFmpeg program and the model, with their licences
      expect(find.byKey(const Key('ai_conversion_install')), findsOneWidget);
      expect(find.byKey(const Key('ai_licence_ffmpeg-lgpl-linux-x64')), findsOneWidget);
      expect(find.byKey(const Key('ai_licence_video-depth-anything-small-onnx')), findsOneWidget);
      expect(find.text('Licence: LGPL-2.1-or-later'), findsOneWidget);
      expect(find.text('Licence: Apache-2.0'), findsOneWidget);
      expect(find.text('Each video is checked once the FFmpeg program is installed'), findsOneWidget);
      expect(probe.read_, isEmpty);
      expect(convertEnabled(tester), isFalse);
    });

    testWidgets('a phone clip read: its notes, the encoder, the first guess, the memory, the disk, its name; Convert '
        'hands the job to the queue with the choices, kept for the next dialog', (tester) async {
      original('IMG_1234.MOV');
      probe.byName['IMG_1234.MOV'] = _facts(_phone(audio: ['aac']), 'IMG_1234.MOV');
      final container = await openDialog(tester, [_asset('IMG_1234.MOV', width: 1080, height: 1920)]);

      expect(probe.read_, ['IMG_1234.MOV']);
      expect(probe.tested, [(2160, 1920)], reason: 'the encoder tested at the Full side by side size');
      expect(find.text('HDR is tone mapped to SDR'), findsOneWidget);
      expect(find.text('10 or 12 bit colour is made 8 bit'), findsOneWidget);
      expect(find.text('Variable frame rate: each frame stays at its time on a steady rate'), findsOneWidget);
      expect(find.text('The sound is kept'), findsOneWidget);
      expect(find.text('H.264, by the encoder of this computer'), findsOneWidget);
      expect(note(tester, 'ai_conversion_video_time'), matches(RegExp(r'^About .+ to .+ of work, a first guess$')));
      expect(find.text('Uses about 3.9 GiB of memory while it runs'), findsOneWidget);
      expect(note(tester, 'ai_conversion_video_disk'), startsWith('Needs '));
      expect(find.text('Saved as IMG_1234_3D_LRF_Full_SBS.mp4'), findsOneWidget);
      expect(find.text(videos), findsOneWidget, reason: 'next to the original');
      expect(convertEnabled(tester), isTrue);

      // Strong, Fast and Half chosen: the name follows
      await tapEnabled(tester, find.byKey(reliefStrengthSegmentKey(ReliefStrength.strong)));
      await tapEnabled(tester, find.byKey(const Key('ai_conversion_video_quality_fast')));
      await tapEnabled(tester, find.byKey(const Key('ai_conversion_video_packing_half')));
      await settle(tester);
      expect(find.text('Saved as IMG_1234_3D_LRF_Half_SBS.mp4'), findsOneWidget);
      expect(find.text('Uses about 2.4 GiB of memory while it runs'), findsOneWidget);

      await tapIn(tester, convert());
      await settle(tester, until: () => container.read(conversionQueueProvider).jobs.isNotEmpty);
      final job = container.read(conversionQueueProvider).jobs.single;
      expect(job.kind, ConversionKind.stereoVideo);
      expect(job.target?.folder, videos);
      expect(job.target?.fileName, 'IMG_1234_3D_LRF_Half_SBS.mp4');
      expect(job.video?.quality, VideoDepthQuality.fast);
      expect(job.video?.strength, ReliefStrength.strong);
      expect(job.video?.packing, VideoSbsPacking.half);
      expect(p.dirname(job.video!.workFolder), videos);
      expect(p.basename(job.video!.workFolder), startsWith('.immuch360-work-'));
      final kept = await keptSettings(tester);
      expect(kept.lastType, 'stereoVideo');
      expect(kept.videoQuality, 'fast');
      expect(kept.videoReliefStrength, ReliefStrength.strong);
      expect(kept.videoHalfSbs, isTrue);
      // The partial file of the check of the folder is not left behind
      await settle(tester);
      expect(Directory(videos).listSync().where((entity) => isPartFileName(p.basename(entity.path))), isEmpty);
    });

    testWidgets('an encoder that stopped during a 3D video at this frame on this computer is said, the next one used '
        '(FreeKC\'s PC, 23 Nov 2026)', (tester) async {
      original('VID_20250710_134925_00_082.mp4');
      probe
        ..byName['VID_20250710_134925_00_082.mp4'] = _autoFacts(_sphereJson(), 'VID_20250710_134925_00_082.mp4')
        ..encoderFound = VideoEncoder.h264Mf
        ..stopped['3072x3072'] = VideoEncoder.h264MfHardware;
      await openDialog(tester, [_asset('VID_20250710_134925_00_082.mp4', width: 5760, height: 2880)]);
      expect(find.text('H.264 at 3072 x 3072, by the encoder of this computer'), findsOneWidget);
      expect(
        find.text(
          'The H.264 hardware (Media Foundation) encoder stopped during a 3D video at 3072 x 3072 on this computer: it '
          'is skipped at this size',
        ),
        findsOneWidget,
      );
      expect(convertEnabled(tester), isTrue);

      // At 2048 nothing stopped
      await tapEnabled(tester, find.byKey(const Key('ai_conversion_video_sphere_2048')));
      await settle(tester);
      expect(find.text('H.264 at 2048 x 2048, by the encoder of this computer'), findsOneWidget);
      expect(find.byKey(const Key('ai_conversion_video_sphere_encoder_stopped')), findsNothing);
    });

    testWidgets('a flat video: the encoder that stopped at its Full side by side frame is said too', (tester) async {
      original('IMG_1234.MOV');
      probe
        ..byName['IMG_1234.MOV'] = _facts(_phone(audio: ['aac']), 'IMG_1234.MOV')
        ..encoderFound = VideoEncoder.h264Mf
        ..stopped['2160x1920'] = VideoEncoder.h264MfHardware;
      await openDialog(tester, [_asset('IMG_1234.MOV', width: 1080, height: 1920)]);
      expect(
        find.text(
          'The H.264 hardware (Media Foundation) encoder stopped during a 3D video at 2160 x 1920 on this computer: it '
          'is skipped at this size',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a 360° video (lot ai-360-3d-51): made 360° 3D, top and bottom; the sizes of its frame offered, 3072 '
        'chosen, the encoder tested at that frame; its name; Convert hands a 360° job to the queue', (tester) async {
      original('VID_20261122_101500.mp4');
      probe.byName['VID_20261122_101500.mp4'] = _autoFacts(_sphereJson(), 'VID_20261122_101500.mp4');
      final container = await openDialog(tester, [_asset('VID_20261122_101500.mp4', width: 5760, height: 2880)]);

      expect(find.text('360° 3D video'), findsOneWidget);
      for (final width in sphereEyeWidths) {
        expect(find.byKey(Key('ai_conversion_video_sphere_$width')), findsOneWidget);
      }
      expect(tester.widget<RadioGroup<int>>(find.byType(RadioGroup<int>)).groupValue, 3072);
      expect(find.text('3072 x 3072 (3072 x 1536 for each eye)'), findsOneWidget);
      // Full or Half is a choice of flat videos only
      expect(find.byKey(const Key('ai_conversion_video_packing_half')), findsNothing);
      expect(probe.tested, [(3072, 3072)], reason: 'the encoder tested at the frame of the 360° 3D video');
      expect(find.text('H.264 at 3072 x 3072, by the encoder of this computer'), findsOneWidget);
      expect(
        find.text('This 360° video is 5760 pixels wide: each eye is made 3072 pixels wide, the size chosen above'),
        findsOneWidget,
      );
      expect(find.text('Saved as VID_20261122_101500_360_3D.mp4'), findsOneWidget);
      expect(note(tester, 'ai_conversion_video_time'), matches(RegExp(r'^About .+ to .+ of work, a first guess$')));
      expect(convertEnabled(tester), isTrue);

      // A larger frame: the encoder tested again at that size, Convert waits for it
      await tapEnabled(tester, find.byKey(const Key('ai_conversion_video_sphere_4096')));
      await settle(tester, until: () => probe.tested.length == 2);
      expect(probe.tested.last, (4096, 4096));
      // An encoder of this computer that cannot write it: said, Convert off until a smaller size
      probe.encoderFound = null;
      await tapEnabled(tester, find.byKey(const Key('ai_conversion_video_sphere_2048')));
      await settle(tester, until: () => probe.tested.length == 3);
      expect(
        find.text('No video encoder of this computer passed its test at 2048 x 2048: choose a smaller size'),
        findsOneWidget,
      );
      expect(convertEnabled(tester), isFalse);
      probe.encoderFound = VideoEncoder.h264VaapiFull;
      await tapEnabled(tester, find.byKey(const Key('ai_conversion_video_sphere_3072')));
      await settle(tester);
      expect(convertEnabled(tester), isTrue);

      await tapIn(tester, convert());
      await settle(tester, until: () => container.read(conversionQueueProvider).jobs.isNotEmpty);
      final job = container.read(conversionQueueProvider).jobs.single;
      expect(job.kind, ConversionKind.stereoVideo);
      expect(job.target?.fileName, 'VID_20261122_101500_360_3D.mp4');
      expect(job.video?.sphereEyeWidth, 3072);
      expect(job.video?.strength, ReliefStrength.subtle);
    });

    testWidgets('a 2:1 video with no 360° mark: asked, never guessed; Convert waits for the answer, 360° gives a 360° '
        'job, flat a side by side one', (tester) async {
      original('ride.mp4');
      probe.byName['ride.mp4'] = _autoFacts(_sphereJson(width: 3840, height: 1920, tagged: false), 'ride.mp4');
      final container = await openDialog(tester, [_asset('ride.mp4', width: 3840, height: 1920)]);

      expect(
        note(tester, 'ai_conversion_video_looks_360'),
        'ride.mp4 has a 2:1 frame with no 360° mark: is it a 360° video?',
      );
      expect(
        tester
            .widget<RadioGroup<bool>>(
              find
                  .ancestor(
                    of: find.byKey(const Key('ai_conversion_video_as_360')),
                    matching: find.byType(RadioGroup<bool>),
                  )
                  .first,
            )
            .groupValue,
        isNull,
      );
      expect(convertEnabled(tester), isFalse);

      await tapEnabled(tester, find.byKey(const Key('ai_conversion_video_as_360')));
      await settle(tester, until: () => probe.tested.contains((3072, 3072)));
      expect(find.text('360° 3D video'), findsOneWidget);
      expect(find.text('Saved as ride_360_3D.mp4'), findsOneWidget);
      expect(convertEnabled(tester), isTrue);

      await tapEnabled(tester, find.byKey(const Key('ai_conversion_video_as_flat')));
      await settle(tester);
      expect(find.text('360° 3D video'), findsNothing);
      expect(find.text('Saved as ride_3D_LRF_Full_SBS.mp4'), findsOneWidget);
      expect(convertEnabled(tester), isTrue);

      await tapEnabled(tester, find.byKey(const Key('ai_conversion_video_as_360')));
      await settle(tester);
      await tapIn(tester, convert());
      await settle(tester, until: () => container.read(conversionQueueProvider).jobs.isNotEmpty);
      final job = container.read(conversionQueueProvider).jobs.single;
      expect(job.target?.fileName, 'ride_360_3D.mp4');
      expect(job.video?.sphereEyeWidth, 3072);
    });

    testWidgets('a 360° video of the server: made 360° 3D after its download, its sizes and encoder tested here', (
      tester,
    ) async {
      marked360.add('trip.mp4');
      originals.remote['trip.mp4'] = FakeDownloadableOriginal('trip.mp4', List.filled(400, 7));
      final container = await openDialog(tester, [_asset('trip.mp4', width: 5760, height: 2880)]);
      expect(probe.read_, isEmpty);
      expect(find.text('360° 3D video'), findsOneWidget);
      await settle(tester, until: () => probe.tested.isNotEmpty);
      expect(probe.tested, [(3072, 3072)]);
      expect(convertEnabled(tester), isTrue);
      await tapIn(tester, convert());
      await settle(tester, until: () => container.read(conversionQueueProvider).jobs.isNotEmpty);
      final job = container.read(conversionQueueProvider).jobs.single;
      expect(job.target?.fileName, 'trip_360_3D.mp4');
      expect(job.video?.sphereEyeWidth, 3072);
    });

    testWidgets('a 360° video of the server is 5760 pixels wide by its asset: the dialog says each eye is made 3072 '
        'wide', (tester) async {
      marked360.add('trip.mp4');
      originals.remote['trip.mp4'] = FakeDownloadableOriginal('trip.mp4', List.filled(400, 7));
      await openDialog(tester, [_asset('trip.mp4', width: 5760, height: 2880)]);
      await settle(tester, until: () => probe.tested.isNotEmpty);
      expect(
        note(tester, 'ai_conversion_video_sphere_downscaled'),
        'This 360° video is 5760 pixels wide: each eye is made 3072 pixels wide, the size chosen above',
      );
    });

    testWidgets('a video of the server with no 360° mark, 2:1 or of a size not known: asked before its download in '
        'words that do not claim its file was read; Convert waits for the answer', (tester) async {
      originals.remote['ride.mp4'] = FakeDownloadableOriginal('ride.mp4', List.filled(400, 7));
      await openDialog(tester, [_asset('ride.mp4', width: 3840, height: 1920)]);
      expect(
        note(tester, 'ai_conversion_video_looks_360'),
        'ride.mp4 may be a 360° video (its file is read after the download): is it one?',
      );
      expect(convertEnabled(tester), isFalse);
      await tapEnabled(tester, find.byKey(const Key('ai_conversion_video_as_360')));
      await settle(tester, until: () => probe.tested.isNotEmpty);
      expect(find.text('Saved as ride_360_3D.mp4'), findsOneWidget);
      expect(convertEnabled(tester), isTrue);
    });

    testWidgets('a video of the server on a slow disk: the answer 360° is taken once the folders are checked', (
      tester,
    ) async {
      // The download folder known after 3 s of the wall clock, as a slow disk of a loaded runner may answer: the
      // answers are off while the dialog checks its folders, and the screen is still meanwhile
      downloadFolder = () async {
        await Zone.root.run(() => Future<void>.delayed(const Duration(seconds: 3)));
        return p.join(root.path, 'Downloads');
      };
      originals.remote['ride.mp4'] = FakeDownloadableOriginal('ride.mp4', List.filled(400, 7));
      await openDialog(tester, [_asset('ride.mp4', width: 3840, height: 1920)]);
      expect(convertEnabled(tester), isFalse);
      await tapEnabled(tester, find.byKey(const Key('ai_conversion_video_as_360')));
      await settle(tester, until: () => probe.tested.isNotEmpty);
      expect(find.text('Saved as ride_360_3D.mp4'), findsOneWidget);
      expect(convertEnabled(tester), isTrue);
    });

    testWidgets('a video of the server whose size the server does not give is asked too, never taken as flat', (
      tester,
    ) async {
      originals.remote['clip.mp4'] = FakeDownloadableOriginal('clip.mp4', List.filled(400, 7));
      await openDialog(tester, [_asset('clip.mp4', width: 0, height: 0)]);
      expect(find.byKey(const Key('ai_conversion_video_looks_360')), findsOneWidget);
      expect(convertEnabled(tester), isFalse);
      await tapEnabled(tester, find.byKey(const Key('ai_conversion_video_as_flat')));
      await settle(tester);
      expect(find.text('360° 3D video'), findsNothing);
      expect(convertEnabled(tester), isTrue);
    });

    testWidgets('a 360° video at 60 fps starts at 2048 (H.264 level 5.1), 3072 said to need level 6 at that rate', (
      tester,
    ) async {
      original('VID_60.mp4');
      probe.byName['VID_60.mp4'] = _autoFacts(_sphereJson(rate: '60/1'), 'VID_60.mp4');
      await openDialog(tester, [_asset('VID_60.mp4', width: 5760, height: 2880)]);
      await settle(tester, until: () => probe.tested.isNotEmpty);
      expect(tester.widget<RadioGroup<int>>(find.byType(RadioGroup<int>)).groupValue, 2048);
      expect(probe.tested, [(2048, 2048)]);
      expect(
        find.text('Plays on most headsets, phones and computers up to 60 frames a second (H.264 level 5.1)'),
        findsOneWidget,
      );
      expect(
        find.text('At 60 frames a second this size needs H.264 level 6, which many headsets and phones do not play'),
        findsOneWidget,
      );
    });

    testWidgets('AV1 at 3072 x 3072 (an H.264 encoder that stops at 4096 x 2304): 2048 x 2048 tested as well and said '
        'to keep H.264', (tester) async {
      original('VID_20261122_101500.mp4');
      probe.byName['VID_20261122_101500.mp4'] = _autoFacts(_sphereJson(), 'VID_20261122_101500.mp4');
      probe.encoderAt = (width) => width > 2048 ? VideoEncoder.svtAv1 : VideoEncoder.h264Mf;
      await openDialog(tester, [_asset('VID_20261122_101500.mp4', width: 5760, height: 2880)]);
      await settle(tester, until: () => probe.tested.length == 2);
      expect(probe.tested, [(3072, 3072), (2048, 2048)]);
      expect(find.text('AV1 at 3072 x 3072: plays on computers and on the Quest 3, not on a Quest 2'), findsOneWidget);
      expect(
        note(tester, 'ai_conversion_video_sphere_smaller_h264'),
        '2048 x 2048 keeps H.264 on this computer, which the Quest 2 and phones play',
      );
      // AV1 at 2048 too: nothing to suggest
      probe.encoderAt = (width) => VideoEncoder.svtAv1;
      await tapEnabled(tester, find.byKey(const Key('ai_conversion_video_sphere_2048')));
      await settle(tester, until: () => probe.tested.length == 3);
      expect(find.byKey(const Key('ai_conversion_video_sphere_smaller_h264')), findsNothing);
    });

    testWidgets('a video of the server: no longer skipped, said to be downloaded first; Convert queues it at once and '
        'its job reads the copy', (tester) async {
      final bytes = List.generate(4000, (i) => i % 256);
      originals.remote['VID_server.mp4'] = FakeDownloadableOriginal('VID_server.mp4', bytes);
      final container = await openDialog(tester, [_asset('VID_server.mp4')]);

      // The plan line reads "<name>: <reason>": a part of it, so that the old refusal is caught
      expect(find.textContaining('No file of this video on this computer'), findsNothing);
      expect(
        note(tester, 'ai_conversion_video_download'),
        'This video is not on this computer: it is downloaded first to the destination drive, and the copy is '
        'deleted once the 3D video is made',
      );
      expect(probe.read_, isEmpty, reason: 'nothing of it to read before it is downloaded');
      expect(probe.tested, isEmpty);
      expect(find.byKey(const Key('ai_conversion_video_encoder')), findsNothing);
      expect(find.text('Saved as VID_server_3D_LRF_Full_SBS.mp4'), findsOneWidget);
      expect(convertEnabled(tester), isTrue);

      await tapIn(tester, convert());
      await settle(
        tester,
        until: () => container.read(conversionQueueProvider).jobs.singleOrNull?.state == ConversionState.done,
      );
      final job = container.read(conversionQueueProvider).jobs.single;
      expect((job.state, job.error, job.message, job.skipReason), (ConversionState.done, null, null, null));
      expect(job.source, same(originals.remote['VID_server.mp4']));
      expect(engine.sourceLengths, [4000]);
      expect(Directory('${job.video!.workFolder}-original').existsSync(), isFalse);
    });

    testWidgets('each refusal of a video has its words, and nothing runs', (tester) async {
      final refused = {
        'sphere.mp4': (
          _phone(
            change: (v) => (v['side_data_list']! as List).add({
              'side_data_type': 'Spherical Mapping',
              'projection': 'equirectangular',
            }),
          ),
          '360° video: choose 360° in the dialog to make it a 360° 3D video',
        ),
        'half.mp4': (
          _phone(
            change: (v) => (v['side_data_list']! as List).add({
              'side_data_type': 'Spherical Mapping',
              'projection': 'equirectangular',
              'bound_left': 1073741823,
              'bound_right': 1073741823,
            }),
          ),
          'VR180 video: not made 3D in this version yet',
        ),
        'stereo.mp4': (
          _phone(
            change: (v) => (v['side_data_list']! as List).add({'side_data_type': 'Stereo 3D', 'type': 'side by side'}),
          ),
          'Already a 3D video',
        ),
        'fields.mp4': (_phone(change: (v) => v['field_order'] = 'tt'), 'Interlaced video'),
        'dolby.mp4': (
          _phone(
            change: (v) => (v['side_data_list']! as List).add({
              'side_data_type': 'DOVI configuration record',
              'dv_profile': 5,
              'dv_bl_signal_compatibility_id': 0,
              'bl_present_flag': 1,
            }),
          ),
          'Dolby Vision video without a standard picture (profile 5)',
        ),
        'tilted.mp4': (
          _phone(change: (v) => (v['side_data_list']! as List).first['rotation'] = 45),
          'Video turned by an angle that is not a quarter turn',
        ),
      };
      for (final MapEntry(key: name, value: (json, _)) in refused.entries) {
        original(name);
        probe.byName[name] = _facts(json, name);
      }
      original('broken.mp4');
      probe.byName['broken.mp4'] = VideoDialogFacts(check: checkVideoSource(null, fileName: 'broken.mp4'));
      original('photo.jpg');
      await openDialog(tester, [
        for (final name in refused.keys) _asset(name),
        _asset('broken.mp4'),
        _asset('photo.jpg', type: AssetType.image),
        _asset('clip_SBS.mp4'),
      ]);
      // The photo type of the selection first: the 3D video chosen
      await tapIn(tester, find.byKey(const Key('ai_conversion_type_stereoVideo')));
      await settle(tester);

      for (final MapEntry(key: name, value: (_, words)) in refused.entries) {
        expect(find.text('$name: $words'), findsOneWidget, reason: name);
      }
      expect(find.text('broken.mp4: A video the FFmpeg program cannot read'), findsOneWidget);
      expect(find.text('photo.jpg: A photo: the 3D video type takes videos'), findsOneWidget);
      expect(find.text('clip_SBS.mp4: Already a 3D video'), findsOneWidget, reason: 'by its name, never read');
      expect(probe.read_, isNot(contains('clip_SBS.mp4')));
      expect(convertEnabled(tester), isFalse);
    });

    testWidgets('the notes of a plan: Dolby Vision base layer, slow motion, sound kept or left out, subtitles, data, a '
        'night or more', (tester) async {
      original('dv.mp4');
      probe.byName['dv.mp4'] = _facts(
        _phone(
          change: (v) {
            v['color_transfer'] = 'smpte2084';
            (v['side_data_list']! as List).add({
              'side_data_type': 'DOVI configuration record',
              'dv_profile': 8,
              'dv_bl_signal_compatibility_id': 1,
              'bl_present_flag': 1,
            });
          },
          audio: ['aac', 'ac3', 'wmav2'],
          subtitles: 1,
          duration: 1500,
        ),
        'dv.mp4',
      );
      original('fast.mp4');
      probe.byName['fast.mp4'] = _facts(
        _phone(
          change: (v) {
            v['r_frame_rate'] = '240/1';
            v['avg_frame_rate'] = '240/1';
            v['nb_frames'] = '960';
            v['duration'] = '4.0';
          },
          audio: [],
        ),
        'fast.mp4',
      );
      await openDialog(tester, [_asset('dv.mp4'), _asset('fast.mp4')]);

      expect(find.text('Dolby Vision is read through its standard picture'), findsOneWidget);
      expect(find.text('Slow motion is made 30 frames a second'), findsOneWidget);
      expect(
        find.text(
          'Audio tracks the program cannot read (WMA, AMR, ADPCM) are left out; without any other, the 3D video is silent',
        ),
        findsOneWidget,
      );
      expect(find.text('Subtitles are not kept'), findsOneWidget);
      expect(
        find.text('May take a night or more; the computer stays awake and the job resumes where it stopped'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('ai_conversion_video_file')), findsNothing, reason: 'two videos, two names');
      expect(convertEnabled(tester), isTrue);
    });

    testWidgets('a FFmpeg program that does not start with its components there: said in red, Retry reads the videos', (
      tester,
    ) async {
      for (final broken in ['null', 'throw']) {
        probeBroken = broken;
        original('clip.mp4');
        await openDialog(tester, [_asset('clip.mp4')]);

        expect(find.byKey(const Key('ai_conversion_install')), findsNothing, reason: 'the components are there');
        expect(find.byKey(const Key('ai_conversion_video_reading')), findsNothing, reason: broken);
        expect(
          note(tester, 'ai_conversion_video_probe_failed'),
          'The FFmpeg program could not be started: remove it and download it again in Settings, AI components',
        );
        expect(convertEnabled(tester), isFalse);

        probeBroken = null;
        await tapIn(tester, find.byKey(const Key('ai_conversion_video_probe_retry')));
        await settle(tester, until: () => probe.read_.contains('clip.mp4'));
        expect(find.byKey(const Key('ai_conversion_video_probe_failed')), findsNothing);
        expect(find.text('H.264, by the encoder of this computer'), findsOneWidget);
        expect(convertEnabled(tester), isTrue, reason: broken);

        await tester.pumpWidget(const SizedBox.shrink());
        probe.read_.clear();
      }
    });

    testWidgets('AV1 says what plays it; no encoder, or a drive too full, keeps Convert off', (tester) async {
      original('clip.mp4');
      probe.encoderFound = VideoEncoder.svtAv1;
      await openDialog(tester, [_asset('clip.mp4')]);
      expect(find.text('AV1: plays on computers and on the Quest 3, not on a Quest 2'), findsOneWidget);
      expect(convertEnabled(tester), isTrue);

      await tester.tap(find.byKey(const Key('ai_conversion_cancel')));
      await settle(tester);
      probe.encoderFound = null;
      await openDialog(tester, [_asset('clip.mp4')]);
      expect(find.text('No video encoder of this computer passed its test'), findsOneWidget);
      expect(convertEnabled(tester), isFalse);

      await tester.tap(find.byKey(const Key('ai_conversion_cancel')));
      await settle(tester);
      probe.encoderFound = VideoEncoder.h264VaapiFull;
      free = 1000;
      await openDialog(tester, [_asset('clip.mp4')]);
      expect(note(tester, 'ai_conversion_video_disk_short'), startsWith('Only 1000 B free on that drive'));
      expect(convertEnabled(tester), isFalse);
    });

    testWidgets('Fine needs 16 GB of memory; under 8 GB only Fast; the quality kept comes back', (tester) async {
      memory = 12 * _gib;
      original('clip.mp4');
      await openDialog(tester, [_asset('clip.mp4')]);
      expect(
        tester
            .widget<RadioListTile<VideoDepthQuality>>(find.byKey(const Key('ai_conversion_video_quality_fine')))
            .enabled,
        isFalse,
      );
      expect(find.text('Fine needs 16 GB of memory or more'), findsOneWidget);

      await tester.tap(find.byKey(const Key('ai_conversion_cancel')));
      await settle(tester);
      memory = 6 * _gib;
      await openDialog(tester, [_asset('clip.mp4')]);
      expect(
        tester.widget<RadioGroup<VideoDepthQuality>>(find.byType(RadioGroup<VideoDepthQuality>)).groupValue,
        VideoDepthQuality.fast,
      );
      expect(
        tester
            .widget<RadioListTile<VideoDepthQuality>>(find.byKey(const Key('ai_conversion_video_quality_standard')))
            .enabled,
        isFalse,
      );

      await tester.tap(find.byKey(const Key('ai_conversion_cancel')));
      await settle(tester);
      memory = 32 * _gib;
      await tester.runAsync(
        () => store.update(
          (settings) => settings.copyWith(videoQuality: 'fine', videoReliefStrength: ReliefStrength.normal),
        ),
      );
      await openDialog(tester, [_asset('clip.mp4')]);
      expect(
        tester.widget<RadioGroup<VideoDepthQuality>>(find.byType(RadioGroup<VideoDepthQuality>)).groupValue,
        VideoDepthQuality.fine,
      );
      expect(
        tester.widget<ReliefStrengthChoice>(find.byKey(const Key('ai_conversion_video_strength'))).value,
        ReliefStrength.normal,
      );
    });
  });

  group('the panel', () {
    Future<ProviderContainer> pumpPanel(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpConsumerWidget(const Scaffold(body: ConversionsPanel()), overrides: overrides());
      return ProviderScope.containerOf(tester.element(find.byType(ConversionsPanel)));
    }

    Finder inRow(String id, Finder finder) => find.descendant(of: find.byKey(ValueKey('ai_job_$id')), matching: finder);

    String add(ProviderContainer container, String name) {
      final path = p.join(videos, name);
      File(path).writeAsBytesSync([1, 2, 3]);
      return container.read(conversionQueueProvider.notifier).addVideos(
        [
          ConversionRequest(
            source: LocalFileSource(path),
            target: ConversionTarget(folder: videos, fileName: videoOutputName(name, VideoSbsPacking.full)),
          ),
        ],
        settingsOf: (_) => VideoJobSettings(
          recordId: p.basenameWithoutExtension(name),
          workFolder: videoWorkFolderIn(videos, p.basenameWithoutExtension(name)),
        ),
      ).single;
    }

    testWidgets('while it runs: frames, pace, segment, time left; Pause, then Resume and Discard', (tester) async {
      engine.holdAfter = 1;
      final container = await pumpPanel(tester);
      final id = add(container, 'clip.mp4');
      await settle(tester);

      expect(find.text('Relief estimated by AI from a single camera, 32 frames at a time'), findsOneWidget);
      expect(inRow(id, find.text('2D video to 3D side by side')), findsOneWidget);
      expect(inRow(id, find.textContaining('Computing')), findsOneWidget);
      expect(inRow(id, find.text('22 of 110 frames  •  segment 1')), findsOneWidget);
      expect(inRow(id, find.text('The time left is known after the first two windows of 32 frames')), findsOneWidget);
      expect(inRow(id, find.byKey(const Key('ai_job_video_pause'))), findsOneWidget);
      expect(inRow(id, find.byKey(const Key('ai_job_video_stop'))), findsOneWidget);
      expect(inRow(id, find.byKey(const Key('ai_job_cancel'))), findsNothing);

      engine.holdAfter = 3;
      engine.release();
      await settle(
        tester,
        until: () => container.read(conversionQueueProvider).jobs.single.videoProgress?.windows == 3,
      );
      expect(inRow(id, find.text('66 of 110 frames, 1.3 a second  •  segment 2')), findsOneWidget);
      expect(inRow(id, find.byKey(const Key('ai_job_time_left'))), findsOneWidget);
      expect(tester.widget<Text>(inRow(id, find.byKey(const Key('ai_job_time_left')))).data, startsWith('About '));

      await tester.tap(inRow(id, find.byKey(const Key('ai_job_video_pause'))));
      await settle(tester);
      expect(inRow(id, find.text('Paused')), findsOneWidget);
      expect(inRow(id, find.text('The work done is kept: Resume goes on where it stopped')), findsOneWidget);
      expect(inRow(id, find.text('66 of 110 frames, 1.3 a second')), findsOneWidget);
      expect(inRow(id, find.byKey(const Key('ai_job_video_resume'))), findsOneWidget);
      expect(inRow(id, find.byKey(const Key('ai_job_video_discard'))), findsOneWidget);
      expect(find.byKey(const Key('ai_conversions_clear_finished')), findsNothing, reason: 'a paused video is kept');

      engine.holdAfter = null;
      await tester.tap(inRow(id, find.byKey(const Key('ai_job_video_resume'))));
      await settle(
        tester,
        until: () => container.read(conversionQueueProvider).jobs.single.state == ConversionState.done,
      );
      expect(inRow(id, find.text('Done')), findsOneWidget);
      expect(engine.runs, hasLength(2));
    });

    testWidgets('Stop asks first, Cancel keeps it running, Stop deletes its work', (tester) async {
      engine.holdAfter = 1;
      final container = await pumpPanel(tester);
      final id = add(container, 'clip.mp4');
      await settle(tester);

      await tester.tap(inRow(id, find.byKey(const Key('ai_job_video_stop'))));
      await settle(tester);
      expect(find.text('Stop this 3D video and delete the work done? Pause keeps it.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('ai_video_stop_keep')));
      await settle(tester);
      expect(container.read(conversionQueueProvider).jobs.single.state.isActive, isTrue);

      await tester.tap(inRow(id, find.byKey(const Key('ai_job_video_stop'))));
      await settle(tester);
      await tester.tap(find.byKey(const Key('ai_video_stop_yes')));
      await settle(tester);
      expect(inRow(id, find.text('Cancelled')), findsOneWidget);
      expect(engine.stops, ['cancel']);
      expect(engine.discarded, hasLength(1));
    });

    testWidgets('made: what the engine tells of it, Open the 3D video and Show in folder, no Delete', (tester) async {
      final container = await pumpPanel(tester);
      final id = add(container, 'clip.mp4');
      await settle(
        tester,
        until: () => container.read(conversionQueueProvider).jobs.single.state == ConversionState.done,
      );

      final written = p.join(videos, 'clip_3D_LRF_Full_SBS.mp4');
      expect(inRow(id, find.text('Done')), findsOneWidget);
      expect(inRow(id, find.text('110 frames made 3D, 1 scene cuts found, encoded with AV1')), findsOneWidget);
      expect(inRow(id, find.text(breakablePath(written))), findsOneWidget);
      expect(inRow(id, find.byKey(const Key('ai_job_delete'))), findsNothing);
      expect(inRow(id, find.byKey(const Key('ai_job_view'))), findsNothing);
      await tester.tap(inRow(id, find.byKey(const Key('ai_job_video_folder'))));
      await settle(tester);
      expect(openedFolders, [videos]);
      await tester.tap(inRow(id, find.byKey(const Key('ai_job_video_open'))));
      await settle(tester);
      expect(viewed, [written]);
    });

    testWidgets('failed: the words of the engine, its log to send, Retry and Discard', (tester) async {
      engine.failure = 'The encoder stopped with 1: Invalid argument';
      final container = await pumpPanel(tester);
      final id = add(container, 'clip.mp4');
      await settle(tester, until: () => container.read(conversionQueueProvider).jobs.single.state.isEnded);

      expect(inRow(id, find.text('Failed')), findsOneWidget);
      expect(
        inRow(id, find.text('The 3D video stopped with an error: The encoder stopped with 1: Invalid argument')),
        findsOneWidget,
      );
      expect(
        inRow(id, find.text('Its log, to send with a report: ${p.join(root.path, 'logs', 'video3d-clip.log')}')),
        findsOneWidget,
      );
      expect(inRow(id, find.byKey(const Key('ai_job_retry'))), findsOneWidget);
      await tester.tap(inRow(id, find.byKey(const Key('ai_job_video_discard'))));
      await settle(tester);
      expect(inRow(id, find.text('Cancelled')), findsOneWidget);
      expect(engine.discarded.single.recordId, 'clip');
    });

    testWidgets('a video of the server: its download told, a Pause there keeping its bytes; too little room said with '
        'both figures', (tester) async {
      final container = await pumpPanel(tester);
      final source = FakeDownloadableOriginal('VID_server.mp4', List.filled(3 << 20, 7), chunk: 1 << 20);
      var chunks = 0;
      final hold = Completer<void>();
      source.beforeChunk = () async {
        if (++chunks == 3) {
          await hold.future;
        }
      };
      final id = container.read(conversionQueueProvider.notifier).addVideos(
        [
          ConversionRequest(
            source: source,
            target: ConversionTarget(folder: videos, fileName: 'VID_server_3D_LRF_Full_SBS.mp4'),
          ),
        ],
        settingsOf: (_) => VideoJobSettings(recordId: 'server', workFolder: videoWorkFolderIn(videos, 'server')),
      ).single;
      await settle(tester, until: () => chunks >= 3);
      final running = container.read(conversionQueueProvider).jobs.single;
      expect(
        (running.state, running.videoDownload, running.message),
        (ConversionState.reading, (copied: 2 << 20, total: 3 << 20), null),
      );
      expect(inRow(id, find.text('Downloading the video: 2.0 MiB of 3.0 MiB')), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(inRow(id, find.byType(LinearProgressIndicator)));
      expect(bar.value, closeTo(2 / 3, 0.001));

      await tester.tap(inRow(id, find.byKey(const Key('ai_job_video_pause'))));
      // The download looks for a stop every tenth of a second, on the clock of the test
      await tester.pump(const Duration(milliseconds: 250));
      await settle(
        tester,
        until: () => container.read(conversionQueueProvider).jobs.single.state == ConversionState.paused,
      );
      expect(inRow(id, find.text('2.0 MiB of the video downloaded: Resume goes on from there')), findsOneWidget);
      expect(inRow(id, find.byKey(const Key('ai_job_video_resume'))), findsOneWidget);
      hold.complete();

      expect(
        conversionFailureText(
          tester.element(find.byType(ConversionsPanel)).t,
          ImmersiveErrorCode.diskFull,
          videoDownloadRoomMessage(1 << 30, 3 << 30),
          kind: ConversionKind.stereoVideo,
        ),
        'Not enough room to download the video: 1.0 GiB free on the drive of the destination, 3.0 GiB needed. Free '
        'some space, then Resume',
      );
    });

    testWidgets('its encoder stopped and it went on with the next one: said in its row', (tester) async {
      engine
        ..holdAfter = 1
        ..encoderSwitch = (from: VideoEncoder.h264MfHardware, to: VideoEncoder.h264Mf);
      final container = await pumpPanel(tester);
      final id = add(container, 'clip.mp4');
      await settle(tester);
      expect(
        inRow(
          id,
          find.text(
            'The H.264 hardware (Media Foundation) encoder stopped: continuing with H.264 software (Media Foundation)',
          ),
        ),
        findsOneWidget,
      );
      engine
        ..encoderSwitch = null
        ..release();
      await settle(tester, until: () => container.read(conversionQueueProvider).jobs.single.state.isEnded);
    });

    testWidgets('no encoder of this computer finished it: the encoder, the frame, the smaller size, FFmpeg\'s words', (
      tester,
    ) async {
      engine.failure = videoEncoderDeadEndMessage(
        encoder: VideoEncoder.h264Mf,
        width: 3072,
        height: 3072,
        smaller: 2048,
        said: '[out#0/matroska] Could not write header',
      );
      final container = await pumpPanel(tester);
      final id = add(container, 'clip.mp4');
      await settle(tester, until: () => container.read(conversionQueueProvider).jobs.single.state.isEnded);
      expect(
        inRow(
          id,
          find.text(
            'The H.264 software (Media Foundation) encoder stopped at 3072 x 3072 and no other encoder of this computer '
            'could go on: choose 2048 x 2048 in the dialog and convert again. FFmpeg said: [out#0/matroska] Could not '
            'write header',
          ),
        ),
        findsOneWidget,
      );
      expect(
        conversionFailureText(
          tester.element(find.byType(ConversionsPanel)).t,
          ImmersiveErrorCode.modelFailed,
          videoEncoderDeadEndMessage(encoder: VideoEncoder.svtAv1, width: 3840, height: 1080, said: 'x'),
          kind: ConversionKind.stereoVideo,
        ),
        'The AV1 (SVT-AV1) encoder stopped at 3840 x 1080 and no other encoder of this computer could go on. FFmpeg '
        'said: x',
      );
    });

    testWidgets('skipped by the engine, in the words of a video', (tester) async {
      engine.refusal = VideoRefusal.interlaced;
      final container = await pumpPanel(tester);
      final id = add(container, 'clip.mp4');
      await settle(tester, until: () => container.read(conversionQueueProvider).jobs.single.state.isEnded);
      expect(inRow(id, find.text('Skipped')), findsOneWidget);
      expect(inRow(id, find.text('Interlaced video')), findsOneWidget);
    });

    testWidgets('paused for its original or its folder: what it waits for, in red, with Resume and Discard', (
      tester,
    ) async {
      final container = await pumpPanel(tester);
      final unplugged = p.join(root.path, 'Unplugged');
      await tester.runAsync(() async {
        await jobs.put(
          VideoJobRecord(
            sourcePath: p.join(videos, 'trip.mp4'),
            folder: unplugged,
            fileName: 'trip_3D_LRF_Full_SBS.mp4',
            settings: VideoJobSettings(recordId: 'far', workFolder: videoWorkFolderIn(unplugged, 'far')),
            perMille: 500,
          ),
        );
        await container.read(conversionQueueProvider.notifier).restoreVideoJobs();
      });
      await settle(tester);
      final id = container.read(conversionQueueProvider).jobs.single.id;
      expect(
        inRow(id, find.text('The folder $unplugged is not reachable: connect its drive, then Resume')),
        findsOneWidget,
      );
      expect(inRow(id, find.byKey(const Key('ai_job_video_resume'))), findsOneWidget);
      expect(inRow(id, find.byKey(const Key('ai_job_video_discard'))), findsOneWidget);
    });

    testWidgets('Cancel all pauses a video with work done: no question, its work kept', (tester) async {
      engine.holdAfter = 1;
      final container = await pumpPanel(tester);
      final id = add(container, 'clip.mp4');
      await settle(tester);
      await tester.tap(find.byKey(const Key('ai_conversions_cancel_all')));
      await settle(tester, until: () => container.read(conversionQueueProvider).jobs.single.state.isEnded);
      expect(find.byKey(const Key('ai_video_stop_confirm')), findsNothing);
      expect(inRow(id, find.text('Paused')), findsOneWidget);
      expect(inRow(id, find.byKey(const Key('ai_job_video_resume'))), findsOneWidget);
      expect(engine.stops, ['pause']);
      expect(engine.discarded, isEmpty);
    });

    testWidgets('the 3D photos asked meanwhile go first, said on the row of the video', (tester) async {
      engine.holdAfter = 1;
      final photo = photos = FakeImmersiveEngine(holdStage: .depth);
      final container = await pumpPanel(tester);
      final id = add(container, 'clip.mp4');
      await settle(tester);
      final photoPath = p.join(videos, 'salon.jpg');
      File(photoPath).writeAsBytesSync(List.generate(100, (i) => i));
      container.read(conversionQueueProvider.notifier).add([
        ConversionRequest(source: LocalFileSource(photoPath), target: ConversionTarget.nextTo(photoPath)),
      ]);
      engine.release();
      await settle(tester, until: () => container.read(conversionQueueProvider).jobs.first.yielding);
      expect(inRow(id, find.text('Lets the 3D photos asked meanwhile go first')), findsOneWidget);
      photo.release();
      await settle(tester, until: () => container.read(conversionQueueProvider).jobs.every((job) => job.state.isEnded));
      expect(inRow(id, find.text('Lets the 3D photos asked meanwhile go first')), findsNothing);
    });
  });

  testWidgets('the close guard of a video being made: how far it is, and that it resumes', (tester) async {
    engine.holdAfter = 1;
    tester.view.physicalSize = const Size(1200, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpConsumerWidget(
      Consumer(
        builder: (context, ref, _) => TextButton(
          key: const Key('start'),
          onPressed: () {
            final path = p.join(videos, 'clip.mp4');
            File(path).writeAsBytesSync([1, 2, 3]);
            ref.read(conversionQueueProvider.notifier).addVideos([
              ConversionRequest(
                source: LocalFileSource(path),
                target: ConversionTarget(folder: videos, fileName: 'clip_3D_LRF_Full_SBS.mp4'),
              ),
            ], settingsOf: (_) => VideoJobSettings(recordId: 'c', workFolder: videoWorkFolderIn(videos, 'c')));
          },
          child: const Text('start'),
        ),
      ),
      overrides: overrides(),
    );
    await tester.tap(find.byKey(const Key('start')));
    await settle(tester);
    final container = ProviderScope.containerOf(tester.element(find.byKey(const Key('start'))));
    final reasons = container.read(desktopCloseReasonsProvider)();
    expect(reasons, containsAll({DesktopCloseReason.conversions, DesktopCloseReason.video}));

    unawaited(confirmDesktopClose(tester.element(find.byKey(const Key('start'))), reasons));
    await settle(tester);
    final percent = (container.read(conversionQueueProvider).jobs.single.progress * 100).floor();
    expect(
      find.text(
        'A 3D video is being made ($percent %). Closing stops it. The 3D video resumes where it stopped next time.',
      ),
      findsOneWidget,
    );
    expect(find.text('3D conversions are running: quitting stops them.'), findsNothing, reason: 'the video is all');
    engine.release();
  });

  group('the offer at the start', () {
    Future<ProviderContainer> start(WidgetTester tester, {required String record, bool withOriginal = true}) async {
      final work = videoWorkFolderIn(videos, record);
      Directory(work).createSync();
      if (withOriginal) {
        File(p.join(videos, '$record.mp4')).writeAsBytesSync([1, 2, 3]);
      }
      await tester.runAsync(
        () => jobs.put(
          VideoJobRecord(
            sourcePath: p.join(videos, '$record.mp4'),
            folder: videos,
            fileName: '${record}_3D_LRF_Full_SBS.mp4',
            settings: VideoJobSettings(recordId: record, workFolder: work),
            perMille: 420,
          ),
        ),
      );
      await tester.pumpConsumerWidget(
        Consumer(
          builder: (context, ref, _) => TextButton(
            key: const Key('start'),
            onPressed: () => unawaited(offerStoppedVideoJobs(context, ref)),
            child: const Text('start'),
          ),
        ),
        overrides: overrides(),
      );
      await tester.tap(find.byKey(const Key('start')));
      await settle(tester);
      return ProviderScope.containerOf(tester.element(find.byKey(const Key('start'))));
    }

    testWidgets('"A 3D video stopped at 42 %": Resume goes on from its work', (tester) async {
      final container = await start(tester, record: 'trip');
      expect(find.text('A 3D video was not finished'), findsOneWidget);
      expect(find.text('A 3D video stopped at 42 %'), findsOneWidget);
      expect(find.text('trip.mp4'), findsOneWidget);
      await tester.tap(find.byKey(const Key('ai_video_offer_resume')));
      await settle(
        tester,
        until: () => container.read(conversionQueueProvider).jobs.single.state == ConversionState.done,
      );
      expect(engine.runs.single.settings.recordId, 'trip');
      expect(
        container.read(conversionQueueProvider).jobs.single.writtenPath,
        p.join(videos, 'trip_3D_LRF_Full_SBS.mp4'),
      );
    });

    testWidgets('Discard deletes its work', (tester) async {
      final container = await start(tester, record: 'trip');
      await tester.tap(find.byKey(const Key('ai_video_offer_discard')));
      await settle(tester);
      expect(container.read(conversionQueueProvider).jobs.single.state, ConversionState.cancelled);
      expect(engine.discarded.single.recordId, 'trip');
      expect(await tester.runAsync(jobs.read), isEmpty);
    });

    testWidgets('an original not found is said, its work kept: put it back, then Resume', (tester) async {
      final container = await start(tester, record: 'lost', withOriginal: false);
      final path = p.join(videos, 'lost.mp4');
      expect(
        tester.widget<Text>(find.byKey(const Key('ai_video_offer_missing'))).data,
        'The original video is not found at $path: put it back, then Resume',
      );
      await tester.tap(find.byKey(const Key('ai_video_offer_later')));
      await settle(tester);
      final job = container.read(conversionQueueProvider).jobs.single;
      expect(job.state, ConversionState.paused);
      expect(job.videoMissing, VideoMissing.original);
      expect((await tester.runAsync(jobs.read))!.single.id, 'lost', reason: 'its record stays');
    });

    testWidgets('a download a quit stopped: the bytes kept, and a server out of reach says to sign in, then Resume', (
      tester,
    ) async {
      await tester.pumpConsumerWidget(
        VideoResumeDialog(
          job: ConversionJob(
            id: 'conversion-1',
            source: LocalFileSource(p.join(videos, '.immuch360-work-x-original', 'VID_server.mp4')),
            kind: ConversionKind.stereoVideo,
            batchIndex: 1,
            batchSize: 1,
            target: ConversionTarget(folder: videos, fileName: 'VID_server_3D_LRF_Full_SBS.mp4'),
            existing: ExistingVersionChoice.newVersion,
            state: ConversionState.paused,
            videoMissing: VideoMissing.source,
            videoDownload: (copied: 2 << 20, total: null),
          ),
        ),
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('ai_video_offer_download'))).data,
        '2.0 MiB of the video downloaded: Resume goes on from there',
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('ai_video_offer_missing'))).data,
        'The server or the share of this video cannot be reached: sign in to it or reconnect it, then Resume',
      );
      expect(find.textContaining('.immuch360-work'), findsNothing, reason: 'never the path of the hidden copy');
    });

    testWidgets('Later leaves it paused in the panel', (tester) async {
      final container = await start(tester, record: 'walk');
      await tester.tap(find.byKey(const Key('ai_video_offer_later')));
      await settle(tester);
      expect(container.read(conversionQueueProvider).jobs.single.state, ConversionState.paused);
      expect(engine.runs, isEmpty);
    });
  });
}
