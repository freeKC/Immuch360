// The dialog of "Enhance (AI)" and its comparison view, with the facts of a computer given by the test.

import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/desktop/ai/codec/sbs_codec.dart';
import 'package:immich_mobile/desktop/ai/creator/conversion_job.dart';
import 'package:immich_mobile/desktop/ai/creator/conversion_queue.dart';
import 'package:immich_mobile/desktop/ai/creator/desktop_conversion_tools.dart';
import 'package:immich_mobile/desktop/ai/creator/destination.dart';
import 'package:immich_mobile/desktop/ai/creator/existing_version_finder.dart';
import 'package:immich_mobile/desktop/ai/creator/safe_writer.dart';
import 'package:immich_mobile/desktop/ai/enhance/enhance_compare.dart';
import 'package:immich_mobile/desktop/ai/enhance/enhance_dialog.dart';
import 'package:immich_mobile/desktop/ai/enhance/enhance_files.dart';
import 'package:immich_mobile/desktop/ai/enhance/enhance_layout.dart';
import 'package:immich_mobile/desktop/ai/enhance/enhance_levels.dart';
import 'package:immich_mobile/desktop/ai/enhance/enhance_plan.dart';
import 'package:immich_mobile/desktop/ai/enhance/natural_backend.dart';
import 'package:immich_mobile/desktop/ai/enhance/rebuild_backend.dart';
import 'package:immich_mobile/desktop/ai/gpu/metal_probe.dart';
import 'package:immich_mobile/desktop/ai/hardware_gate.dart' show AiComponentFiles;
import 'package:immich_mobile/desktop/ai/panorama/control_image.dart' show encodePngPicture;
import 'package:immich_mobile/desktop/ai/settings/desktop_ai_settings.dart';
import 'package:immich_mobile/desktop/ai/ui/conversion_dialog.dart';
import 'package:immich_mobile/desktop/library/folder_roots.dart';
import 'package:immich_mobile/desktop/library/library_index.dart' show IndexedOrigin;
import 'package:immich_mobile/desktop/window/desktop_photo_zoom.dart';
import 'package:immich_mobile/domain/models/ai_immersive/ai_components_manifest.dart';
import 'package:immich_mobile/domain/models/ai_immersive/ai_enhance_manifest.dart';
import 'package:immich_mobile/domain/models/ai_immersive/immersive_format.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/sphere_coverage.dart';
import 'package:immich_mobile/domain/services/ai_immersive/ai_components_service.dart' show AiComponentState;
import 'package:immich_mobile/domain/services/local_panorama.service.dart' show LocalPanoramaProbe;
import 'package:immich_mobile/presentation/actions/action.dart';
import 'package:immich_mobile/providers/ai_immersive/ai_components.provider.dart';
import 'package:immich_mobile/utils/asset_filter.dart';
import 'package:path/path.dart' as p;

import '../../../presentation/widgets/ai_immersive/fake_ai_components_service.dart';
import '../../../widget_tester_extensions.dart';
import '../fakes/fake_immersive_engine.dart';
import '../fakes/recording_creator_files.dart';
import '../ui/settle_still.dart';

const _gib = 1 << 30;

LocalAsset _photo(String name, {int width = 4000, int height = 3000, AssetType type = AssetType.image}) => LocalAsset(
  id: 'id-$name',
  name: name,
  type: type,
  createdAt: DateTime(2026, 11, 23, 9),
  updatedAt: DateTime(2026, 11, 23, 9),
  width: width,
  height: height,
  playbackStyle: type == AssetType.video ? AssetPlaybackStyle.video : AssetPlaybackStyle.image,
  isEdited: false,
);

class _Originals implements ConversionAssetFiles {
  final byName = <String, LibraryOriginal>{};
  final servers = <String, String>{};

  @override
  Future<({OriginalLocation location, ConversionSource source})?> locate(BaseAsset asset) async {
    if (servers[asset.name] case final copy?) {
      return (location: ServerOriginal(name: asset.name), source: LocalFileSource(copy));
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

/// The computer of the test and the files of its levels
class _Facts implements EnhanceDialogFacts {
  _Facts(this.machineNow);

  EnhanceMachine machineNow;
  final files = <EnhanceLevel, EnhanceComponentsFound>{};

  @override
  Future<EnhanceMachine> machine() async => machineNow;

  @override
  Future<EnhanceComponentsFound> filesOf(EnhanceLevel level, AiPlatform platform) async =>
      files[level] ?? (files: _ready(level), missing: const <AiComponent>[], notInThisVersion: false);
}

/// No component installed
class _NoFiles implements AiComponentFiles {
  @override
  Future<File?> verifiedFile(AiComponent component) async => null;

  @override
  AiComponentState stateOf(AiComponent component) => AiComponentState.notInstalled;
}

EnhanceFiles _ready(EnhanceLevel level) => switch (level) {
  EnhanceLevel.sharpen => const EnhanceFiles(
    sharpen: SharpenFiles(sdCli: 'sd-cli', upscaler: 'x4plus.pth'),
  ),
  EnhanceLevel.rebuild => const EnhanceFiles(
    rebuild: RebuildFiles(sdCli: 'sd-cli', dit: 'dit', vae: 'vae'),
  ),
  EnhanceLevel.natural => const EnhanceFiles(
    natural: VosrFiles(library: 'ort', imageEncoder: 'a', vaeEncoder: 'b', transformer: 'c', vaeDecoder: 'd'),
  ),
};

const _pc = EnhanceMachine(
  platform: AiPlatform.windowsX64,
  physicalMemory: 16 * _gib,
  freeMemory: 8 * _gib,
  processors: 24,
  card: EnhanceCard(name: 'NVIDIA GeForce RTX 4060 Laptop GPU', dedicated: true, localMemory: 8 * _gib),
);

void main() {
  late Directory root;
  late String photos;
  late String chosen;
  late SafeWriter writer;
  late DesktopAiSettingsStore store;
  late _Originals originals;
  late _Facts facts;
  late Map<String, ConversionPhotoFacts> photoFacts;
  late Map<String, LocalPanoramaProbe> probes;

  setUp(() {
    root = Directory.systemTemp.createTempSync('enhance_dialog');
    photos = p.join(root.path, 'Photos');
    chosen = p.join(root.path, 'Downloads', 'Immuch360');
    Directory(photos).createSync();
    final support = Directory(p.join(root.path, 'support'))..createSync();
    writer = SafeWriter(
      files: RecordingCreatorFiles(),
      journal: InflightJournal(settingsDirectory: () async => support),
      processId: 4242,
    );
    store = DesktopAiSettingsStore(settingsDirectory: () async => support);
    originals = _Originals();
    facts = _Facts(_pc);
    photoFacts = {};
    probes = {};
  });

  tearDown(() => root.deleteSync(recursive: true));

  void original(String name) {
    final path = p.join(photos, name);
    File(path).writeAsBytesSync(List.generate(200, (i) => i & 0xff));
    originals.byName[name] = LibraryOriginal(
      name: name,
      path: path,
      rootId: 'local:$photos',
      rootPath: photos,
      rootIsNetwork: false,
    );
  }

  List<Override> overrides({List<BaseAsset> selected = const []}) {
    final output = SafeWriterOutput(writer: writer);
    return [
      aiFeaturesEnabledProvider.overrideWith((ref) => true),
      aiComponentsServiceProvider.overrideWithValue(FakeAiComponentsService()),
      conversionAssetFilesProvider.overrideWithValue(originals),
      destinationSessionFactoryProvider.overrideWithValue(
        (jobs, settings) => DestinationSession(
          jobs,
          store: settings,
          writer: writer,
          volumes: _LocalVolumes(),
          downloadFolder: () async => chosen,
          rules: LibraryPathRules(context: p.context, caseFold: false),
        ),
      ),
      desktopAiSettingsStoreProvider.overrideWithValue(store),
      safeWriterOutputProvider.overrideWithValue(output),
      aiAppVersionProvider.overrideWith((ref) async => '3.4.6'),
      enhanceDialogFactsProvider.overrideWithValue(facts),
      conversionFactsReaderProvider.overrideWith(
        (ref) =>
            (asset) async => photoFacts[asset.name] ?? const ConversionPhotoFacts(),
      ),
      conversionFileProbeProvider.overrideWithValue((source, asset) async => probes[asset.name]),
      conversionToolsProvider.overrideWithValue(
        ConversionTools(
          engine: FakeImmersiveEngine(),
          // No engine for the enhanced photos: each job fails at once and nothing runs
          output: output,
          finder: ExistingVersionFinder(),
          creatorTool: 'Immuch360 Desktop 3.4.6 (windows)',
        ),
      ),
      assetsActionProvider.overrideWith((ref, source) => AssetFilter(selected)),
    ];
  }

  /// A page whose button opens the dialog for [assets]; the dialog's answer goes to [answer]
  Future<ProviderContainer> open(
    WidgetTester tester,
    List<BaseAsset> assets, {
    List<bool?>? answer,
    Size window = const Size(1600, 1400),
    double pixelRatio = 1,
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = pixelRatio;
    addTearDown(tester.view.reset);
    await tester.pumpConsumerWidget(
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            key: const Key('open'),
            onPressed: () async {
              final result = await showDialog<bool>(
                context: context,
                builder: (_) => EnhanceDialog(assets: assets),
              );
              answer?.add(result);
            },
            child: const Text('open'),
          ),
        ),
      ),
      overrides: overrides(),
    );
    await tester.tap(find.byKey(const Key('open')));
    // Until the dialog read the photos and this computer: a loaded Windows runner may pause longer than the still time
    await settleStill(tester, until: () => find.byKey(const Key('ai_enhance_start')).evaluate().isNotEmpty);
    return ProviderScope.containerOf(tester.element(find.byKey(const Key('ai_enhance_dialog'))));
  }

  Finder start() => find.byKey(const Key('ai_enhance_start'));

  bool startEnabled(WidgetTester tester) => tester.widget<FilledButton>(start()).onPressed != null;

  Future<void> choose(WidgetTester tester, EnhanceLevel level) async {
    final tile = find.byKey(Key('ai_enhance_level_${level.name}'));
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await settleStill(tester);
  }

  testWidgets('offers the three levels, Sharpen first at 60 %, with its time and the honesty lines', (tester) async {
    original('salon.jpg');
    await open(tester, [_photo('salon.jpg')]);
    for (final level in EnhanceLevel.values) {
      expect(find.byKey(Key('ai_enhance_level_${level.name}')), findsOneWidget);
    }
    expect(tester.widget<ListTile>(find.byKey(const Key('ai_enhance_level_sharpen'))).selected, isTrue);
    expect(find.text('Strength: 60 %'), findsOneWidget);
    expect(find.text('About 2 min for this photo on this computer'), findsOneWidget);
    expect(find.byKey(const Key('ai_enhance_invented')), findsOneWidget);
    expect(find.byKey(const Key('ai_enhance_rebuild_faces')), findsNothing);
    expect(find.text('Strong camera shake is not repaired.'), findsOneWidget);
    expect(find.byKey(const Key('ai_enhance_saved_beside')), findsOneWidget);
    expect(startEnabled(tester), isTrue);

    await choose(tester, EnhanceLevel.rebuild);
    expect(find.text('Strength: 70 %'), findsOneWidget);
    expect(find.byKey(const Key('ai_enhance_rebuild_faces')), findsOneWidget);
    await choose(tester, EnhanceLevel.natural);
    expect(find.text('Strength: 100 %'), findsOneWidget);
  });

  testWidgets(
    'a box taller than the window shows its scroll bar, so that the line cut at its bottom reads as more below',
    (tester) async {
      // The Windows session of 1 Dec 2026: a 2560 x 1440 screen at 150 %, Rebuild details
      original('salon.jpg');
      await open(tester, [_photo('salon.jpg')], window: const Size(2560, 1440), pixelRatio: 1.5);
      await choose(tester, EnhanceLevel.rebuild);

      final content = find
          .descendant(of: find.byKey(const Key('ai_enhance_dialog')), matching: find.byType(Scrollable))
          .first;
      expect(tester.state<ScrollableState>(content).position.maxScrollExtent, greaterThan(0));
      expect(
        find.ancestor(
          of: content,
          matching: find.byWidgetPredicate((w) => w is RawScrollbar && w.thumbVisibility == true),
        ),
        findsOneWidget,
        reason: 'build 38 showed its scroll bar only while the mouse was over it or the box scrolled',
      );
    },
  );

  testWidgets('Enhance hands every photo to the queue at the level and strength chosen', (tester) async {
    original('salon.jpg');
    original('jardin.png');
    final answers = <bool?>[];
    final container = await open(tester, [_photo('salon.jpg'), _photo('jardin.png')], answer: answers);
    expect(find.text('About 4 min for 2 photos on this computer'), findsOneWidget);
    await choose(tester, EnhanceLevel.rebuild);
    final slider = find.byKey(const Key('ai_enhance_strength'));
    await tester.ensureVisible(slider);
    await tester.drag(slider, const Offset(-2000, 0));
    await settleStill(tester);
    expect(find.text('Strength: 0 %'), findsOneWidget);
    await tester.ensureVisible(start());
    await tester.tap(start());
    await settleStill(tester);
    expect(answers, [true]);
    final jobs = container.read(conversionQueueProvider).jobs;
    expect(jobs.map((job) => job.kind).toSet(), {ConversionKind.enhanceRebuild});
    expect(jobs.map((job) => job.enhance).toSet(), {
      const EnhanceSettings(level: EnhanceLevel.rebuild, strength: 0, pixels: 12000000),
    });
    expect(jobs.map((job) => job.target!.fileName), ['salon_enhanced.jpg', 'jardin_enhanced.jpg']);
    expect(jobs.map((job) => job.target!.folder).toSet(), {photos});
    expect(jobs.map((job) => job.existing).toSet(), {ExistingVersionChoice.newVersion});
  });

  testWidgets('a photo of the server goes to the folder of my choice, said with its reason', (tester) async {
    final copy = p.join(root.path, 'copy.jpg');
    File(copy).writeAsBytesSync(List.generate(100, (i) => i));
    originals.servers['server.jpg'] = copy;
    await open(tester, [_photo('server.jpg')]);
    expect(find.byKey(const Key('ai_enhance_saved_folder')), findsOneWidget);
    expect(find.text('Photos of a server or of a share go to this folder.'), findsOneWidget);
    expect(find.byKey(const Key('ai_enhance_change_folder')), findsOneWidget);
  });

  testWidgets(
    'on a Mac with an Apple chip: Sharpen and Natural, Rebuild details held, and the plain fact that none was '
    'tried on a Mac',
    (tester) async {
      facts.machineNow = const EnhanceMachine(
        platform: AiPlatform.macosArm64,
        physicalMemory: 16 * _gib,
        processors: 10,
        metal: MetalFacts(name: 'Apple M1', workingSet: 10 * _gib, unifiedMemory: true, apple7: true),
      );
      original('salon.jpg');
      await open(tester, [_photo('salon.jpg')]);
      expect(tester.widget<ListTile>(find.byKey(const Key('ai_enhance_level_sharpen'))).selected, isTrue);
      for (final level in [EnhanceLevel.sharpen, EnhanceLevel.natural]) {
        expect(tester.widget<ListTile>(find.byKey(Key('ai_enhance_level_${level.name}'))).enabled, isTrue);
      }
      // Rebuild details failed on the only Metal GPU tried (the runner's): held until a real Apple chip ran it
      expect(tester.widget<ListTile>(find.byKey(const Key('ai_enhance_level_rebuild'))).enabled, isFalse);
      expect(
        find.textContaining('Not on a Mac in this version yet: it has not run on an Apple chip so far.'),
        findsOneWidget,
      );
      // Natural opens with Core ML there, not "on the processor"
      expect(find.textContaining('Runs through Core ML, the processor taking what Core ML cannot.'), findsOneWidget);
      expect(find.textContaining('Runs on the processor, slowly.'), findsNothing);
      expect(find.text('Not tried on a Mac yet: these times were measured on a Windows laptop.'), findsOneWidget);
      expect(find.text('Times measured on an RTX 4060 Laptop; other graphics cards were not measured.'), findsNothing);
      await choose(tester, EnhanceLevel.natural);
      expect(find.byKey(const Key('ai_enhance_measured_on')), findsOneWidget);
      expect(find.textContaining('Not tried on a Mac yet'), findsOneWidget);
    },
  );

  testWidgets('on a Mac of 8 GB: Sharpen only, the others say why', (tester) async {
    facts.machineNow = const EnhanceMachine(
      platform: AiPlatform.macosArm64,
      physicalMemory: 8 * _gib,
      processors: 8,
      metal: MetalFacts(name: 'Apple M1', workingSet: 5 * _gib, unifiedMemory: true, apple7: true),
    );
    original('salon.jpg');
    await open(tester, [_photo('salon.jpg')]);
    expect(tester.widget<ListTile>(find.byKey(const Key('ai_enhance_level_sharpen'))).enabled, isTrue);
    expect(tester.widget<ListTile>(find.byKey(const Key('ai_enhance_level_rebuild'))).enabled, isFalse);
    expect(tester.widget<ListTile>(find.byKey(const Key('ai_enhance_level_natural'))).enabled, isFalse);
    // Natural for its memory; Rebuild details is held on every Mac first (aiEnhanceMacRebuildOffered)
    expect(find.textContaining('Needs a computer with 16 GB of memory.'), findsOneWidget);
    expect(find.textContaining('Not on a Mac in this version yet'), findsOneWidget);
  });

  testWidgets('on an Intel Mac: no level, and why', (tester) async {
    facts.machineNow = const EnhanceMachine(platform: AiPlatform.macosX64, physicalMemory: 32 * _gib, processors: 12);
    original('salon.jpg');
    await open(tester, [_photo('salon.jpg')]);
    for (final level in EnhanceLevel.values) {
      expect(tester.widget<ListTile>(find.byKey(Key('ai_enhance_level_${level.name}'))).enabled, isFalse);
    }
    expect(find.textContaining('Needs a Mac with an Apple chip (M1 or later).'), findsNWidgets(2));
  });

  testWidgets('says to close other programs, and waits for an engine not published yet', (tester) async {
    facts.machineNow = const EnhanceMachine(
      platform: AiPlatform.windowsX64,
      physicalMemory: 16 * _gib,
      freeMemory: 2 * _gib,
      processors: 24,
      card: EnhanceCard(name: 'RTX', dedicated: true, localMemory: 8 * _gib),
    );
    facts.files[EnhanceLevel.rebuild] = (files: null, missing: const <AiComponent>[], notInThisVersion: true);
    original('salon.jpg');
    await open(tester, [_photo('salon.jpg')]);
    await choose(tester, EnhanceLevel.rebuild);
    expect(find.textContaining('Close other programs first: 2'), findsOneWidget);
    expect(find.byKey(const Key('ai_enhance_not_yet')), findsOneWidget);
    expect(startEnabled(tester), isFalse);
  });

  testWidgets('names the folder of the developer override when its files are used', (tester) async {
    facts.files[EnhanceLevel.sharpen] = (
      files: const EnhanceFiles(
        sharpen: SharpenFiles(sdCli: 'a', upscaler: 'b'),
        fromProbe: true,
      ),
      missing: const <AiComponent>[],
      notInThisVersion: false,
    );
    original('salon.jpg');
    await open(tester, [_photo('salon.jpg')]);
    expect(find.byKey(const Key('ai_enhance_override')), findsOneWidget);
  });

  testWidgets('lists the components to download, and a video is skipped', (tester) async {
    facts.files[EnhanceLevel.natural] = (files: null, missing: vosrComponents, notInThisVersion: false);
    original('salon.jpg');
    await open(tester, [_photo('salon.jpg'), _photo('clip.mp4', type: AssetType.video)]);
    await choose(tester, EnhanceLevel.natural);
    expect(find.byKey(const Key('ai_enhance_install_natural')), findsOneWidget);
    expect(startEnabled(tester), isFalse);
    expect(find.textContaining('1 skipped'), findsOneWidget);
  });

  testWidgets('360° and 3D photos are enhanced as such; VR180, spatial photos and versions of the app are skipped', (
    tester,
  ) async {
    for (final name in [
      'theta.jpg',
      'salon_3D_LRF_Full_SBS.jpg',
      'pano.jpg',
      'salon.jpg',
      'spatial.heic',
      'trip_vr180.jpg',
      'castle_TB.jpg',
      'salon_3D.jpg',
    ]) {
      original(name);
    }
    photoFacts['theta.jpg'] = const ConversionPhotoFacts(isPanorama: true);
    photoFacts['salon_3D_LRF_Full_SBS.jpg'] = const ConversionPhotoFacts(isStereo: true);
    photoFacts['spatial.heic'] = const ConversionPhotoFacts(isSpatial: true);
    photoFacts['trip_vr180.jpg'] = const ConversionPhotoFacts(isPanorama: true, coverage: SphereCoverage.half);
    photoFacts['salon_3D.jpg'] = const ConversionPhotoFacts(
      isStereo: true,
      version: (origin: IndexedOrigin.estimated, kind: ImmersiveKind.stereoPhoto),
    );
    // A whole sphere by its frame, which only its file tells 360°
    probes['pano.jpg'] = (isPanorama: true, halfSphere: false, raw360: false);
    final answers = <bool?>[];
    final container = await open(tester, [
      _photo('theta.jpg', width: 6720, height: 3360),
      _photo('salon_3D_LRF_Full_SBS.jpg', width: 8000, height: 3000),
      _photo('pano.jpg', width: 4096, height: 2048),
      _photo('salon.jpg'),
      _photo('spatial.heic'),
      _photo('trip_vr180.jpg', width: 5760, height: 2880),
      _photo('castle_TB.jpg', width: 3000, height: 4000),
      _photo('salon_3D.jpg', width: 8000, height: 3000),
    ], answer: answers);
    expect(
      find.text(
        '3 skipped: VR180, Apple spatial and raw 360° photos are not enhanced yet, nor the 3D and 360° versions this '
        'app made (enhance their original)',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('ai_enhance_layout_sphere')), findsOneWidget);
    expect(find.byKey(const Key('ai_enhance_layout_stereo')), findsOneWidget);
    await tester.ensureVisible(start());
    await tester.tap(start());
    await settleStill(tester);
    expect(answers, [true]);
    final jobs = container.read(conversionQueueProvider).jobs;
    expect(jobs.map((job) => job.skipReason), [
      null,
      null,
      null,
      null,
      ConversionSkipReason.spatial,
      ConversionSkipReason.vr180,
      null,
      ConversionSkipReason.alreadyVersion,
    ]);
    expect(jobs.where((job) => job.skipReason == null).map((job) => job.enhance?.layout), [
      const EnhanceLayout(sphere: true),
      const EnhanceLayout(eyes: EnhanceEyes.sideBySide),
      const EnhanceLayout(sphere: true),
      EnhanceLayout.flat,
      const EnhanceLayout(eyes: EnhanceEyes.topBottom),
    ]);
    expect(jobs.where((job) => job.skipReason == null).map((job) => job.target!.fileName), [
      'theta_enhanced.jpg',
      'salon_3D_LRF_Full_SBS_enhanced.jpg',
      'pano_enhanced.jpg',
      'salon_enhanced.jpg',
      'castle_TB_enhanced.jpg',
    ]);
  });

  testWidgets('Rebuild details leaves the 3D photos out, and says why when only 3D photos are chosen', (tester) async {
    original('salon_3D_LRF_Full_SBS.jpg');
    original('salon.jpg');
    photoFacts['salon_3D_LRF_Full_SBS.jpg'] = const ConversionPhotoFacts(isStereo: true);
    final answers = <bool?>[];
    final container = await open(tester, [
      _photo('salon_3D_LRF_Full_SBS.jpg', width: 8000, height: 3000),
      _photo('salon.jpg'),
    ], answer: answers);
    expect(find.byKey(const Key('ai_enhance_skipped_rebuild_3d')), findsNothing);
    await choose(tester, EnhanceLevel.rebuild);
    expect(find.text('1 3D photo left out: Rebuild details would invent other details in each eye'), findsOneWidget);
    expect(find.textContaining('for this photo on this computer'), findsOneWidget);
    await tester.ensureVisible(start());
    await tester.tap(start());
    await settleStill(tester);
    expect(answers, [true]);
    final jobs = container.read(conversionQueueProvider).jobs;
    expect(jobs.map((job) => job.skipReason), [ConversionSkipReason.enhanceStereoInvents, null]);
  });

  testWidgets('a 3D photo alone: Rebuild details is greyed with its reason, Sharpen and Natural run', (tester) async {
    original('salon_3D_LRF_Full_SBS.jpg');
    photoFacts['salon_3D_LRF_Full_SBS.jpg'] = const ConversionPhotoFacts(isStereo: true);
    await open(tester, [_photo('salon_3D_LRF_Full_SBS.jpg', width: 8000, height: 3000)]);
    expect(tester.widget<ListTile>(find.byKey(const Key('ai_enhance_level_rebuild'))).enabled, isFalse);
    expect(find.textContaining('Not on 3D photos: it would invent other details in each eye'), findsOneWidget);
    expect(tester.widget<ListTile>(find.byKey(const Key('ai_enhance_level_sharpen'))).enabled, isTrue);
    expect(tester.widget<ListTile>(find.byKey(const Key('ai_enhance_level_natural'))).enabled, isTrue);
    expect(startEnabled(tester), isTrue);
  });

  testWidgets('a photo that is only a version of the app leaves nothing to start', (tester) async {
    original('pano.jpg');
    photoFacts['pano.jpg'] = const ConversionPhotoFacts(
      version: (origin: IndexedOrigin.generated, kind: ImmersiveKind.panorama360),
    );
    await open(tester, [_photo('pano.jpg', width: 4096, height: 2048)]);
    expect(find.byKey(const Key('ai_enhance_skipped_kinds')), findsOneWidget);
    expect(startEnabled(tester), isFalse);
  });

  testWidgets('a photo above 50 MP is skipped and the levels are judged on the others', (tester) async {
    original('insta.jpg');
    original('salon.jpg');
    final answers = <bool?>[];
    final container = await open(tester, [
      _photo('insta.jpg', width: 12000, height: 6000),
      _photo('salon.jpg'),
    ], answer: answers);
    expect(tester.widget<ListTile>(find.byKey(const Key('ai_enhance_level_sharpen'))).enabled, isTrue);
    expect(find.text('1 skipped: above 50 megapixels, reduce it first'), findsOneWidget);
    expect(startEnabled(tester), isTrue);
    await tester.ensureVisible(start());
    await tester.tap(start());
    await settleStill(tester);
    final jobs = container.read(conversionQueueProvider).jobs;
    expect(jobs.map((job) => job.skipReason), [ConversionSkipReason.tooLarge, null]);
  });

  testWidgets('a single photo above 50 MP: every level says why', (tester) async {
    original('insta.jpg');
    await open(tester, [_photo('insta.jpg', width: 12000, height: 6000)]);
    for (final level in EnhanceLevel.values) {
      expect(tester.widget<ListTile>(find.byKey(Key('ai_enhance_level_${level.name}'))).enabled, isFalse);
    }
    expect(find.textContaining('Photos above 50 megapixels are not enhanced'), findsNWidgets(3));
    expect(startEnabled(tester), isFalse);
  });

  test('what Enhance (AI) skips before anything runs, and what it makes of the others', () {
    final flat = _photo('salon.jpg');
    expect(enhanceSkipOf(flat, const ConversionPhotoFacts()), isNull);
    expect(
      enhanceSkipOf(_photo('clip.mp4', type: AssetType.video), const ConversionPhotoFacts()),
      ConversionSkipReason.video,
    );
    expect(enhanceSkipOf(flat, const ConversionPhotoFacts(isRaw360: true)), ConversionSkipReason.raw360);
    expect(enhanceSkipOf(flat, const ConversionPhotoFacts(isPanorama: true)), isNull);
    expect(
      enhanceSkipOf(
        _photo('trip_vr180.jpg'),
        const ConversionPhotoFacts(isPanorama: true, coverage: SphereCoverage.half),
      ),
      ConversionSkipReason.vr180,
    );
    expect(enhanceSkipOf(flat, const ConversionPhotoFacts(isStereo: true)), isNull);
    expect(enhanceSkipOf(flat, const ConversionPhotoFacts(isSpatial: true)), ConversionSkipReason.spatial);
    // The versions of the app: their original is the one to enhance; an enhanced photo may be enhanced again
    for (final kind in [ImmersiveKind.stereoPhoto, ImmersiveKind.volumetricScene, ImmersiveKind.panorama360, null]) {
      expect(
        enhanceSkipOf(flat, ConversionPhotoFacts(version: (origin: IndexedOrigin.estimated, kind: kind))),
        ConversionSkipReason.alreadyVersion,
        reason: '$kind',
      );
    }
    expect(
      enhanceSkipOf(
        flat,
        const ConversionPhotoFacts(version: (origin: IndexedOrigin.other, kind: ImmersiveKind.enhancedPhoto)),
      ),
      isNull,
    );
    expect(
      enhanceSkipOf(_photo('big.jpg', width: 10000, height: 5001), const ConversionPhotoFacts()),
      ConversionSkipReason.tooLarge,
    );
    expect(enhanceSkipOf(_photo('fifty.jpg', width: 10000, height: 5000), const ConversionPhotoFacts()), isNull);

    expect(enhanceLayoutOf(flat, const ConversionPhotoFacts()), EnhanceLayout.flat);
    expect(
      enhanceLayoutOf(_photo('theta.jpg', width: 6720, height: 3360), const ConversionPhotoFacts(isPanorama: true)),
      const EnhanceLayout(sphere: true),
    );
    // Two spheres stacked in a square frame, side by side in a 4:1 one, as the 360° viewers tell them
    expect(
      enhanceLayoutOf(_photo('vr.jpg', width: 4096, height: 4096), const ConversionPhotoFacts(isPanorama: true)),
      const EnhanceLayout(eyes: EnhanceEyes.topBottom, sphere: true),
    );
    expect(
      enhanceLayoutOf(_photo('vr.jpg', width: 8192, height: 2048), const ConversionPhotoFacts(isPanorama: true)),
      const EnhanceLayout(eyes: EnhanceEyes.sideBySide, sphere: true),
    );
    // A phone panorama that leaves part of the sphere out, whatever its frame
    expect(
      enhanceLayoutOf(
        _photo('phone.jpg', width: 4096, height: 4096),
        const ConversionPhotoFacts(isPanorama: true, partialSphere: true),
      ),
      const EnhanceLayout(sphere: true),
    );
    expect(
      enhanceLayoutOf(_photo('beach_HSBS.jpg', width: 1920, height: 1080), const ConversionPhotoFacts(isStereo: true)),
      const EnhanceLayout(eyes: EnhanceEyes.sideBySide, halfEyes: true),
    );
    expect(
      enhanceLayoutOf(_photo('beach_RLF.jpg', width: 7680, height: 2160), const ConversionPhotoFacts(isStereo: true)),
      const EnhanceLayout(eyes: EnhanceEyes.sideBySide, rightFirst: true),
    );
    expect(
      enhanceLayoutOf(_photo('castle_TB.jpg', width: 3000, height: 4000), const ConversionPhotoFacts()),
      const EnhanceLayout(eyes: EnhanceEyes.topBottom),
    );
  });

  test('top and bottom eyes need a name that says so and a frame that agrees; a French "ou" is no 3D mark', () {
    EnhanceLayout of(String name, int width, int height) =>
        enhanceLayoutOf(_photo(name, width: width, height: height), const ConversionPhotoFacts());
    const stacked = EnhanceLayout(eyes: EnhanceEyes.topBottom);
    // "or" in French, "crazy", a table: ordinary words written in small letters, in a landscape or a portrait frame
    expect(of('Paris ou Lyon.jpg', 4000, 3000), EnhanceLayout.flat);
    expect(of('Paris ou Lyon.jpg', 3000, 4000), EnhanceLayout.flat);
    expect(of('chien_fou.jpg', 3000, 4000), EnhanceLayout.flat);
    expect(of('my tab.jpg', 3000, 4000), EnhanceLayout.flat);
    // The marks of the rippers and the players, in capitals, or the words no title uses, in any case
    expect(of('Paris_OU.jpg', 3000, 4000), stacked);
    expect(of('castle-3D-TB.jpg', 1920, 2160), stacked);
    expect(of('castle_overunder.jpg', 2000, 2000), stacked);
    expect(of('castle.ftb.jpg', 4000, 4000), stacked);
    // Two full eyes stacked make a frame 1:1 to 1:2; a landscape frame is a flat photo whatever its name...
    expect(of('castle_TB.jpg', 4000, 3000), EnhanceLayout.flat);
    expect(of('castle_TB.jpg', 1000, 3000), EnhanceLayout.flat);
    // ...unless the name says the eyes are squeezed to half their height
    expect(of('castle_HTB.jpg', 1920, 1080), stacked);
    expect(of('castle_htab.jpg', 1920, 1080), stacked);
    expect(of('castle_HTB.jpg', 6000, 1000), EnhanceLayout.flat);
    // Rebuild details is offered again on such a flat photo
    expect(enhanceTakesStereo(EnhanceLevel.rebuild), isFalse);
    expect(of('Paris ou Lyon.jpg', 3000, 4000).isStereo, isFalse);
  });

  test('the components of ai-components-7 are offered since it is published, never while it is not', () async {
    final files = _NoFiles();
    // Published on 24 November 2026 (release 51)
    expect(aiEnhanceComponentsPublished, isTrue);
    for (final platform in [AiPlatform.windowsX64, AiPlatform.linuxX64, AiPlatform.macosArm64]) {
      final natural = await enhanceComponentFiles(EnhanceLevel.natural, platform, files, published: false);
      expect(natural.notInThisVersion, isTrue, reason: '$platform');
      expect(natural.missing, isEmpty);
    }
    expect(
      (await enhanceComponentFiles(
        EnhanceLevel.rebuild,
        AiPlatform.windowsX64,
        files,
        published: false,
      )).notInThisVersion,
      isTrue,
    );
    final rebuild = await enhanceComponentFiles(EnhanceLevel.rebuild, AiPlatform.windowsX64, files);
    expect(rebuild.notInThisVersion, isFalse);
    expect(rebuild.missing, [sdCppSeedVr2WindowsComponent, seedVr2DitComponent, seedVr2VaeComponent]);
    // Sharpen takes the components of ai-components-3: offered, to download
    final sharpen = await enhanceComponentFiles(EnhanceLevel.sharpen, AiPlatform.windowsX64, files);
    expect(sharpen.notInThisVersion, isFalse);
    expect(sharpen.missing, [sdCppWindowsComponent, upscalerComponent]);
    // Once published, Natural lists its files to download
    final published = await enhanceComponentFiles(EnhanceLevel.natural, AiPlatform.windowsX64, files, published: true);
    expect(published.notInThisVersion, isFalse);
    expect(published.missing, [onnxRuntimeWindowsComponent, ...vosrComponents]);
  });

  testWidgets('Escape closes the dialog without handing anything to the queue', (tester) async {
    original('salon.jpg');
    final answers = <bool?>[];
    final container = await open(tester, [_photo('salon.jpg')], answer: answers);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleStill(tester);
    expect(find.byKey(const Key('ai_enhance_dialog')), findsNothing);
    expect(answers, [null]);
    expect(container.read(conversionQueueProvider).jobs, isEmpty);
  });

  testWidgets('the entry shows for photos when the AI features are on', (tester) async {
    await tester.pumpConsumerWidget(
      const Scaffold(body: DesktopEnhanceButton(source: ActionSource.timeline)),
      overrides: overrides(selected: [_photo('salon.jpg')]),
    );
    expect(find.byKey(const Key('ai_enhance')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpConsumerWidget(
      const Scaffold(body: DesktopEnhanceButton(source: ActionSource.timeline)),
      overrides: overrides(selected: [_photo('clip.mp4', type: AssetType.video)]),
    );
    expect(find.byKey(const Key('ai_enhance')), findsNothing);
  });

  testWidgets('the comparison moves its divider with the keys, zooms, and closes with Escape once whole', (
    tester,
  ) async {
    // Larger than the dialog: "100 %" shows more than the whole picture
    String png(String name, int value) {
      final rgba = Uint8List(800 * 600 * 4);
      for (var i = 0; i < rgba.length; i += 4) {
        rgba.fillRange(i, i + 3, value);
        rgba[i + 3] = 255;
      }
      final path = p.join(root.path, name);
      File(path).writeAsBytesSync(encodePngPicture(SbsDecoded(width: 800, height: 600, rgba: rgba)));
      return path;
    }

    final before = png('before.png', 40);
    final after = png('after.png', 200);
    tester.view.physicalSize = const Size(640, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpConsumerWidget(
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            key: const Key('open'),
            onPressed: () => unawaited(showEnhanceCompare(context, originalPath: before, enhancedPath: after)),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open')));
    await settleStill(tester);
    expect(find.byKey(const Key('ai_enhance_compare')), findsOneWidget);
    // The pictures decode outside the fake clock: their pixels give "100 %" its scale
    bool sizeReady() => tester.widget<TextButton>(find.byKey(const Key('ai_enhance_compare_size'))).onPressed != null;
    for (var i = 0; i < 50 && !sizeReady(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(sizeReady(), isTrue);
    double divider() => tester.widget<Slider>(find.byKey(const Key('ai_enhance_compare_slider'))).value;
    expect(divider(), 0.5);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(divider(), closeTo(0.45, 1e-9));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(divider(), closeTo(0.55, 1e-9));
    // The zoom takes desktopZoomAnimation of the fake clock
    Future<void> zoomed(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(desktopZoomAnimation + const Duration(milliseconds: 20));
    }

    await tester.tap(find.byKey(const Key('ai_enhance_compare_size')));
    await zoomed(tester);
    expect(find.text('Fit'), findsOneWidget);
    // Zoomed in, a drag moves the picture, not the divider
    await tester.dragFrom(
      tester.getCenter(find.byKey(const Key('ai_enhance_compare_area'))),
      const Offset(-80, 0),
      kind: PointerDeviceKind.mouse,
    );
    await zoomed(tester);
    expect(divider(), closeTo(0.55, 1e-9));
    // Escape shows the picture whole first, then closes the comparison
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await zoomed(tester);
    expect(find.byKey(const Key('ai_enhance_compare')), findsOneWidget);
    expect(find.text('100 %'), findsOneWidget);
    // At fit the wheel zooms again, around the pointer
    final mouse = TestPointer(71, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(tester.getCenter(find.byKey(const Key('ai_enhance_compare_area')))));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -300)));
    await zoomed(tester);
    expect(find.text('Fit'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0, character: '0');
    await zoomed(tester);
    expect(find.text('100 %'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settleStill(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byKey(const Key('ai_enhance_compare')), findsNothing);
  });

  test('the Metal engine of the Mac is held until it is published; Natural on a Mac never waits for it', () async {
    final files = _NoFiles();
    // Published in ai-components-7 on 26 November 2026 (release 53): Sharpen on an Apple chip downloads it with x4plus,
    // Rebuild details stays held on a Mac and downloads nothing
    expect(aiEnhanceMacEnginePublished, isTrue);
    expect(sdCppSeedVr2MacArmComponent.isComplete, isTrue);
    final sharpen = await enhanceComponentFiles(EnhanceLevel.sharpen, AiPlatform.macosArm64, files);
    expect(sharpen.notInThisVersion, isFalse);
    expect(sharpen.missing, [sdCppSeedVr2MacArmComponent, upscalerComponent]);
    final rebuild = await enhanceComponentFiles(EnhanceLevel.rebuild, AiPlatform.macosArm64, files);
    expect(rebuild.notInThisVersion, isTrue);
    expect(rebuild.missing, isEmpty);
    for (final level in [EnhanceLevel.sharpen, EnhanceLevel.rebuild]) {
      final found = await enhanceComponentFiles(level, AiPlatform.macosArm64, files, macPublished: false);
      expect(found.notInThisVersion, isTrue, reason: level.name);
    }
    final natural = await enhanceComponentFiles(
      EnhanceLevel.natural,
      AiPlatform.macosArm64,
      files,
      macPublished: false,
    );
    expect(natural.notInThisVersion, isFalse);
    expect(natural.missing, isNotEmpty);
    // Windows and Linux never wait for it
    final windows = await enhanceComponentFiles(
      EnhanceLevel.sharpen,
      AiPlatform.windowsX64,
      files,
      macPublished: false,
    );
    expect(windows.notInThisVersion, isFalse);
    // Its entry: the archive of the Metal build, for Apple chips, in ai-components-7, MIT
    expect(sdCppSeedVr2MacArmComponent.platforms, {AiPlatform.macosArm64});
    expect(sdCppSeedVr2MacArmComponent.releaseTag, aiComponentsEnhanceReleaseTag);
    expect(sdCppSeedVr2MacArmComponent.licence, 'MIT');
    expect(sdCppSeedVr2MacArmComponent.isArchive, isTrue);
  });

  test('the levels the components serve on each system', () {
    expect(enhanceComponentsOf(EnhanceLevel.sharpen, AiPlatform.windowsX64), [
      sdCppWindowsComponent,
      upscalerComponent,
    ]);
    expect(enhanceComponentsOf(EnhanceLevel.rebuild, AiPlatform.linuxX64), [
      sdCppSeedVr2LinuxComponent,
      seedVr2DitComponent,
      seedVr2VaeComponent,
    ]);
    expect(enhanceComponentsOf(EnhanceLevel.natural, AiPlatform.macosArm64).first, onnxRuntimeMacArmComponent);
    // On Apple chips both levels of the graphics take the Metal build of the sd-cli of Rebuild details
    expect(enhanceComponentsOf(EnhanceLevel.sharpen, AiPlatform.macosArm64), [
      sdCppSeedVr2MacArmComponent,
      upscalerComponent,
    ]);
    expect(enhanceComponentsOf(EnhanceLevel.rebuild, AiPlatform.macosArm64), [
      sdCppSeedVr2MacArmComponent,
      seedVr2DitComponent,
      seedVr2VaeComponent,
    ]);
    expect(enhanceComponentsOf(EnhanceLevel.sharpen, AiPlatform.macosX64), isEmpty);
    expect(enhanceComponentsOf(EnhanceLevel.natural, AiPlatform.macosX64), isEmpty);
    // The engines of Rebuild details, from the run of the release workflow that signed the Windows one
    expect(sdCppSeedVr2WindowsComponent.isComplete, isTrue);
    expect(sdCppSeedVr2LinuxComponent.isComplete, isTrue);
    expect(sdCppSeedVr2WindowsComponent.archiveFiles.map((file) => file.path), contains('sd-cli.exe'));
    expect(seedVr2DitComponent.parts.fold<int>(0, (sum, part) => sum + part.size), seedVr2DitComponent.size);
    expect(seedVr2DitComponent.parts.every((part) => part.size < aiReleaseAssetLimit), isTrue);
    expect(vosrComponents.every((component) => component.size! < aiReleaseAssetLimit), isTrue);
    expect(naturalPhysicalMemory, lessThan(16 * _gib));
  });

  test(
    'the folder of the developer override: off by default, Windows only, each level when all its files are there',
    () {
      expect(enhanceProbeFolder(environment: const {}, windows: true), isNull);
      final folder = Directory(p.join(root.path, 'probe'))..createSync();
      expect(enhanceProbeFolder(environment: {enhanceProbeVariable: folder.path}, windows: false), isNull);
      expect(enhanceProbeFolder(environment: {enhanceProbeVariable: folder.path}, windows: true), folder.path);
      expect(enhanceProbeFiles(EnhanceLevel.sharpen, folder.path), isNull);
      for (final path in [
        ['engines', 'shipped', 'sd-cpp-vulkan-win-x64', 'sd-cli.exe'],
        ['engines', 'shipped', 'models', 'RealESRGAN_x4plus.pth'],
      ]) {
        File(p.joinAll([folder.path, ...path]))
          ..createSync(recursive: true)
          ..writeAsStringSync('x');
      }
      final files = enhanceProbeFiles(EnhanceLevel.sharpen, folder.path)!;
      expect(files.fromProbe, isTrue);
      expect(files.sharpen!.sdCli, endsWith('sd-cli.exe'));
      expect(enhanceProbeFiles(EnhanceLevel.rebuild, folder.path), isNull);
      expect(enhanceProbeFiles(EnhanceLevel.natural, folder.path), isNull);
    },
  );
}
