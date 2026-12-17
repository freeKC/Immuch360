// The photos of a folder of a share on the big screen of the Meta Quest (GitHub issue 19): "View on a big screen" on
// the photo page of a share, then previous, next and the slideshow of the viewer through the other photos of the
// folder, past the videos, the 360° photos and the photos that carry a scene; in relief from an "AI relief" opening,
// each photo with its own key of the relief cache. Against a tiny HTTP server standing in for the media bridge, with
// real HTTP requests, and a recording ImmersiveApi in place of the headset.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/ai_immersive/ai_components_manifest.dart';
import 'package:immich_mobile/domain/models/ai_immersive/relief_strength.dart';
import 'package:immich_mobile/domain/models/config/ai_immersive_config.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/config/slideshow_config.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/ai_immersive/ai_components_service.dart';
import 'package:immich_mobile/domain/services/ai_immersive/quest_relief.dart';
import 'package:immich_mobile/domain/services/network_media.service.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/platform/immersive_api.g.dart';
import 'package:immich_mobile/presentation/pages/network/network_browser.page.dart';
import 'package:immich_mobile/presentation/pages/network/network_photo.page.dart';
import 'package:immich_mobile/presentation/widgets/ai_immersive/relief_button.dart';
import 'package:immich_mobile/providers/ai_immersive/ai_components.provider.dart';
import 'package:immich_mobile/providers/ai_immersive/relief_gate.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/store.provider.dart';

import '../../widgets/ai_immersive/quest_relief_fakes.dart';
import 'network_viewer_fakes.dart';

/// Records what the headset is asked to open and to show in place
class _Headset extends ImmersiveApi {
  final opened = <({String url, String title, String? stereoPair, int slideshowSeconds})>[];
  final openingIds = <int>[];
  final shown = <({String url, String title, String? stereoPair})>[];

  @override
  Future<bool> isHorizonOs() async => true;

  @override
  Future<void> open(
    String url,
    Map<String, String> headers,
    bool isVideo,
    String title,
    ImmersiveStereoLayout stereoLayout,
    Map<String, String> stereoLabels,
    ImmersiveSphereCoverage coverage,
    int startPositionMs,
    int openingId,
    String? fallbackUrl,
    String? rawProjection,
    String? stereoPair,
    bool reverseThumbstickTurn,
    bool sharpFlatScreens, {
    String? kiosk,
    String? sourceNotice,
    String? sourceRefusal,
    bool gaussianSplats = true,
    int watchMinDurationMs = -1,
    String? startNotice,
    int slideshowSeconds = 0,
    String slideshowBackground = 'blurred',
    String slideshowTransition = 'crossFade',
  }) async {
    opened.add((url: url, title: title, stereoPair: stereoPair, slideshowSeconds: slideshowSeconds));
    openingIds.add(openingId);
  }

  @override
  Future<bool> showAdjacent(
    int requestId,
    String url,
    bool isVideo,
    String title,
    ImmersiveStereoLayout stereoLayout,
    ImmersiveSphereCoverage coverage,
    String? fallbackUrl,
    String? rawProjection,
    String? stereoPair, {
    String? sourceNotice,
    String? sourceRefusal,
    int startPositionMs = 0,
    String? startNotice,
  }) async {
    shown.add((url: url, title: title, stereoPair: stereoPair));
    return true;
  }
}

const _source = NetworkSource(id: 'nas', type: NetworkSourceType.smb, name: 'Home NAS', host: 'nas', share: 'media');

/// The kind of the stereoPair JSON [json]
String? _kindOf(String? json) => json == null ? null : (jsonDecode(json) as Map<String, dynamic>)['kind'] as String?;

void main() {
  late Drift db;
  late StoreService store;
  late MemoryShare share;
  late TestMediaServer server;
  HttpOverrides? previousOverrides;
  late Uint8List png;

  setUpAll(() async {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    share = MemoryShare(_source);
    server = await TestMediaServer.start(share);
  });

  tearDownAll(() async {
    await server.close();
    HttpOverrides.global = previousOverrides;
  });

  setUp(() async {
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    store = await StoreService.create(storeRepository: StoreRepository(db), listenUpdates: false);
    await store.put(StoreKey.networkSources, NetworkSource.encodeList(const [_source]));
    share = MemoryShare(_source);
    server.share = share;
    server.requests.clear();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  tearDown(() async {
    await store.dispose();
    await db.close();
  });

  Future<Uint8List> makePng(WidgetTester tester) async {
    final bytes = await tester.runAsync(() async {
      final image = await createTestImage(width: 64, height: 32);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    return bytes!;
  }

  /// A PNG with tags after its end, where the head reads find them and decoders do not look
  Uint8List withXmp(Uint8List image, String xmp) => Uint8List.fromList([...image, ...ascii.encode(xmp)]);

  /// The folder of the photos at [paths], opened on the one at [index]
  NetworkFolderMedia folderOf(List<String> paths, int index) {
    final entries = [for (final path in paths) share.file(path)];
    return NetworkFolderMedia(
      entries: entries,
      urls: {for (final entry in entries) entry.path: server.urlOf(entry.path)},
      index: index,
    );
  }

  Future<void> pumpPhotoPage(
    WidgetTester tester,
    String path, {
    required ImmersiveApi? headset,
    NetworkFolderMedia? folder,
    AppConfig appConfig = const AppConfig(),
    List<Override> extraOverrides = const [],
  }) async {
    await pumpNetworkRouter(
      tester,
      home: NetworkPhotoPage(sourceId: _source.id, path: path, folder: folder),
      settle: false,
      overrides: [
        storeServiceProvider.overrideWithValue(store),
        overrideConnections((ref) => FakeConnections(ref, share, baseUrl: server.baseUrl)),
        isHorizonOsProvider.overrideWith((ref) async => headset != null),
        if (headset != null) immersiveApiProvider.overrideWithValue(headset),
        appConfigProvider.overrideWithValue(appConfig),
        networkMediaServiceProvider.overrideWith((ref) => NetworkMediaService()),
        ...extraOverrides,
      ],
    );
  }

  final bigScreenButton = find.byKey(const Key('network_photo_big_screen'));

  /// Asks the viewer of the page for the photo [step] places away, as its thumbstick does; true when shown
  Future<bool?> step(WidgetTester tester, _Headset headset, int step, int requestId) async {
    final session = ProviderScope.containerOf(
      tester.element(find.byType(NetworkPhotoPage)),
    ).read(immersiveSessionProvider);
    bool? shown;
    unawaited(
      session
          .requestAdjacent(
            headset.openingIds.last,
            requestId,
            step,
            ImmersiveStereoLayout.mono,
            ImmersiveSphereCoverage.full,
          )
          .then((result) => shown = result),
    );
    await pumpRealIo(tester, () => shown != null);
    return shown;
  }

  testWidgets('on a Meta Quest, "View on a big screen" opens the photo of a share whole, at the slideshow pace', (
    tester,
  ) async {
    final headset = _Headset();
    png = await makePng(tester);
    share.files['/Trip/a.png'] = png;
    await pumpPhotoPage(
      tester,
      '/Trip/a.png',
      headset: headset,
      appConfig: const AppConfig(slideshow: SlideshowConfig(duration: 9)),
    );
    await pumpRealIo(tester, () => bigScreenButton.evaluate().isNotEmpty);

    expect(find.byTooltip('View on a big screen'), findsOneWidget);
    await tester.tap(bigScreenButton);
    await pumpRealIo(tester, () => headset.opened.isNotEmpty);

    final opened = headset.opened.single;
    expect(opened.url, server.urlOf('/Trip/a.png').toString());
    expect(opened.title, 'a.png');
    expect(_kindOf(opened.stereoPair), 'bigScreen');
    expect(opened.slideshowSeconds, 9, reason: 'the slideshow of the headset at the pace of the app');

    await endRealIo(tester);
  });

  testWidgets('previous and next go through the photos of the folder, past the video, the 360° photo and the scene', (
    tester,
  ) async {
    final headset = _Headset();
    png = await makePng(tester);
    share.files['/Trip/a.png'] = png;
    share.files['/Trip/clip.mp4'] = Uint8List(64);
    share.files['/Trip/pano.png'] = withXmp(png, equirectangularXmp);
    share.files['/Trip/b.png'] = png;
    final folder = folderOf(['/Trip/a.png', '/Trip/clip.mp4', '/Trip/pano.png', '/Trip/b.png'], 0);
    await pumpPhotoPage(tester, '/Trip/a.png', headset: headset, folder: folder);
    await pumpRealIo(tester, () => bigScreenButton.evaluate().isNotEmpty);
    await tester.tap(bigScreenButton);
    await pumpRealIo(tester, () => headset.opened.isNotEmpty);

    expect(await step(tester, headset, 1, 1), isTrue);
    expect(headset.shown.map((media) => media.title), ['b.png']);
    expect(headset.shown.last.url, server.urlOf('/Trip/b.png').toString());
    expect(_kindOf(headset.shown.last.stereoPair), 'bigScreen');

    expect(await step(tester, headset, 1, 2), isFalse, reason: 'nothing after the last photo');
    expect(await step(tester, headset, -1, 3), isTrue);
    expect(headset.shown.last.title, 'a.png', reason: 'the 360° photo and the video passed over');
    expect(await step(tester, headset, -1, 4), isFalse, reason: 'nothing before the first photo');
    expect(
      server.requests.where((request) => request.path == '/Trip/clip.mp4'),
      isEmpty,
      reason: 'the video never read',
    );

    await endRealIo(tester);
  });

  testWidgets('a photo of a share opened alone has no previous or next', (tester) async {
    final headset = _Headset();
    png = await makePng(tester);
    share.files['/Trip/a.png'] = png;
    await pumpPhotoPage(tester, '/Trip/a.png', headset: headset);
    await pumpRealIo(tester, () => bigScreenButton.evaluate().isNotEmpty);
    await tester.tap(bigScreenButton);
    await pumpRealIo(tester, () => headset.opened.isNotEmpty);

    expect(await step(tester, headset, 1, 1), isFalse);
    expect(headset.shown, isEmpty);

    await endRealIo(tester);
  });

  testWidgets('not on a phone, nor for a 360° photo', (tester) async {
    png = await makePng(tester);
    share.files['/Trip/a.png'] = png;
    await pumpPhotoPage(tester, '/Trip/a.png', headset: null);
    await pumpRealIo(tester, () => find.byKey(const Key('network_photo_rotate')).evaluate().isNotEmpty);
    expect(find.byKey(const Key('network_photo_rotate')), findsOneWidget, reason: 'the file was read');
    expect(bigScreenButton, findsNothing);
    await endRealIo(tester);

    final headset = _Headset();
    share.files['/Trip/pano.png'] = withXmp(png, equirectangularXmp);
    await pumpPhotoPage(tester, '/Trip/pano.png', headset: headset);
    await pumpRealIo(tester, () => find.byTooltip('360°').evaluate().isNotEmpty);
    expect(bigScreenButton, findsNothing);
    await endRealIo(tester);
  });

  group('AI relief', () {
    late InstalledModelService components;

    setUp(() {
      components = InstalledModelService()
        ..setStatus(depthModelTfliteComponent, const AiComponentStatus(AiComponentState.installed));
    });

    List<Override> quest() => [
      appFlavorProvider.overrideWithValue('quest'),
      reliefDeviceFactsProvider.overrideWith((ref) async => const ReliefDeviceFacts(device: 'eureka', memoryMiB: 7600)),
      aiComponentsServiceProvider.overrideWithValue(components),
    ];

    testWidgets('opened with AI relief, the next photo of the folder comes in relief, keyed by its own place', (
      tester,
    ) async {
      final headset = _Headset();
      png = await makePng(tester);
      share.files['/Trip/a.png'] = png;
      share.files['/Trip/clip.mp4'] = Uint8List(64);
      share.files['/Trip/b.png'] = png;
      final folder = folderOf(['/Trip/a.png', '/Trip/clip.mp4', '/Trip/b.png'], 0);
      await pumpPhotoPage(
        tester,
        '/Trip/a.png',
        headset: headset,
        folder: folder,
        appConfig: const AppConfig(aiImmersive: AiImmersiveConfig(questStrength: ReliefStrength.strong)),
        extraOverrides: quest(),
      );
      final reliefButton = find.byKey(aiReliefButtonKey);
      await pumpRealIo(tester, () => reliefButton.evaluate().isNotEmpty);
      await tester.tap(reliefButton);
      await pumpRealIo(tester, () => headset.opened.isNotEmpty);
      expect(_kindOf(headset.opened.single.stereoPair), 'depthRelief');

      expect(await step(tester, headset, 1, 1), isTrue);

      final expected = questReliefRequest(
        modelPath: components.modelPath,
        identity: reliefIdentityOfShareFile(
          sourceId: _source.id,
          path: '/Trip/b.png',
          size: png.length,
          modified: MemoryShare.modified,
        ),
        quarterTurns: 0,
        strength: ReliefStrength.strong,
      );
      expect(headset.shown.single.title, 'b.png');
      expect(jsonDecode(headset.shown.single.stereoPair!), jsonDecode(expected.toJsonString()));

      await endRealIo(tester);
    });
  });
}
