// "AI relief of the whole folder" on the folder page of a share, on a Meta Quest (GitHub issue 19): the folder action,
// the dialog with n of N and Cancel, the photos sent to the headset with the relief request of their own "AI relief"
// button (the same key of the relief cache), the 360° photos and the TIFFs passed over, and the action greyed or
// absent where the headset makes no relief. Against a tiny HTTP server standing in for the media bridge, with a
// recording ImmersiveApi in place of the headset.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/ai_immersive/ai_components_manifest.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/ai_immersive/ai_components_service.dart';
import 'package:immich_mobile/domain/services/ai_immersive/quest_relief.dart';
import 'package:immich_mobile/domain/services/network_media.service.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/domain/services/upload_record_store.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/platform/immersive_api.g.dart';
import 'package:immich_mobile/presentation/pages/network/network_browser.page.dart';
import 'package:immich_mobile/presentation/pages/network/share_relief_batch.dart';
import 'package:immich_mobile/presentation/widgets/network/network_media_tile.widget.dart';
import 'package:immich_mobile/providers/ai_immersive/ai_components.provider.dart';
import 'package:immich_mobile/providers/ai_immersive/relief_gate.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/store.provider.dart';
import 'package:immich_mobile/providers/network/network_upload.provider.dart';

import '../../widgets/ai_immersive/quest_relief_fakes.dart';
import 'network_viewer_fakes.dart';

/// A thumbnail that never loads: the tiles are not what these tests look at
class _PendingImage extends ImageProvider<_PendingImage> {
  const _PendingImage(this.url);

  final Uri url;

  @override
  Future<_PendingImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_PendingImage key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(Completer<ImageInfo>().future);

  @override
  bool operator ==(Object other) => other is _PendingImage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

/// The headset of the test: answers each map with [answers] for its URL ("made" otherwise), the next answer held
/// while [hold] is set
class _Headset extends ImmersiveApi {
  final asked = <({String url, String depthRelief})>[];
  final Map<String, String> answers = {};
  Completer<void>? hold;
  var ends = 0;

  @override
  Future<bool> isHorizonOs() async => true;

  @override
  Future<String> makeReliefMap(String url, String depthRelief) async {
    asked.add((url: url, depthRelief: depthRelief));
    await hold?.future;
    return answers[url] ?? 'made';
  }

  @override
  Future<void> endReliefMaps() async => ends++;
}

const _source = NetworkSource(id: 'nas', type: NetworkSourceType.smb, name: 'Home NAS', host: 'nas', share: 'media');

void main() {
  late Drift db;
  late StoreService store;
  late MemoryShare share;
  late TestMediaServer server;
  late InstalledModelService components;
  HttpOverrides? previousOverrides;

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
    components = InstalledModelService()
      ..setStatus(depthModelTfliteComponent, const AiComponentStatus(AiComponentState.installed));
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

  /// The folder /Trip: two photos, a 360° photo, a TIFF and a video
  Future<Uint8List> fillTrip(WidgetTester tester) async {
    final png = await makePng(tester);
    share.files['/Trip/a.png'] = png;
    share.files['/Trip/pano.png'] = Uint8List.fromList([...png, ...ascii.encode(equirectangularXmp)]);
    share.files['/Trip/scan.tif'] = Uint8List(64);
    share.files['/Trip/b.png'] = png;
    share.folders['/Trip'] = [
      for (final path in ['/Trip/a.png', '/Trip/pano.png', '/Trip/scan.tif', '/Trip/b.png']) share.file(path),
    ];
    return png;
  }

  Future<void> pumpFolder(WidgetTester tester, {ImmersiveApi? headset, String flavor = 'quest'}) async {
    await pumpNetworkRouter(
      tester,
      home: const NetworkBrowserPage(sourceId: 'nas', path: '/Trip'),
      settle: false,
      overrides: [
        storeServiceProvider.overrideWithValue(store),
        overrideConnections((ref) => FakeConnections(ref, share, baseUrl: server.baseUrl)),
        networkThumbnailImageProvider.overrideWithValue(_PendingImage.new),
        // No server: nothing was sent from this share
        uploadRecordStoreProvider.overrideWithValue(UploadRecordStore(() async => null)),
        isHorizonOsProvider.overrideWith((ref) async => headset != null),
        if (headset != null) immersiveApiProvider.overrideWithValue(headset),
        appConfigProvider.overrideWithValue(const AppConfig()),
        networkMediaServiceProvider.overrideWith((ref) => NetworkMediaService()),
        appFlavorProvider.overrideWithValue(flavor),
        reliefDeviceFactsProvider.overrideWith(
          (ref) async => const ReliefDeviceFacts(device: 'eureka', memoryMiB: 7600),
        ),
        aiComponentsServiceProvider.overrideWithValue(components),
      ],
    );
  }

  final action = find.byKey(shareReliefFolderButtonKey);
  final progress = find.byKey(const Key('share_relief_batch_progress'));
  final text = find.byKey(const Key('share_relief_batch_text'));

  String textOf(WidgetTester tester, Finder finder) => tester.widget<Text>(finder).data!;

  test('a batch takes the photos of the folder, never its videos nor its TIFFs', () {
    final entries = [
      for (final path in ['/a.jpg', '/b.heic', '/clip.mp4', '/scan.tif', '/c.png']) share.file(path),
    ];
    expect(shareReliefCandidates(entries).map((entry) => entry.path), ['/a.jpg', '/b.heic', '/c.png']);
  });

  testWidgets(
    'on a Meta Quest, converts every photo of the folder in one go, with n of N, the 360° photo passed over',
    (tester) async {
      final headset = _Headset();
      final png = await fillTrip(tester);
      await pumpFolder(tester, headset: headset);
      await pumpRealIo(
        tester,
        () => action.evaluate().isNotEmpty && tester.widget<IconButton>(action).onPressed != null,
      );

      expect(find.byTooltip('AI relief of the whole folder'), findsOneWidget);
      await tester.tap(action);
      await pumpRealIo(tester, () => find.byKey(const Key('share_relief_batch_start')).evaluate().isNotEmpty);
      expect(find.text('AI relief of the whole folder'), findsOneWidget);
      expect(textOf(tester, text), startsWith('Photos in this folder: 3.'), reason: 'the TIFF left out');

      headset.hold = Completer<void>();
      await tester.tap(find.byKey(const Key('share_relief_batch_start')));
      await pumpRealIo(tester, () => headset.asked.isNotEmpty && progress.evaluate().isNotEmpty);
      expect(textOf(tester, progress), '0 of 3');
      expect(textOf(tester, text), 'a.png');
      headset.hold!.complete();
      headset.hold = null;
      await pumpRealIo(tester, () => find.byKey(const Key('share_relief_batch_close')).evaluate().isNotEmpty);

      expect(headset.asked.map((map) => map.url), [
        server.urlOf('/Trip/a.png').toString(),
        server.urlOf('/Trip/b.png').toString(),
      ]);
      for (final (index, path) in ['/Trip/a.png', '/Trip/b.png'].indexed) {
        final expected = questReliefRequest(
          modelPath: components.modelPath,
          identity: reliefIdentityOfShareFile(
            sourceId: _source.id,
            path: path,
            size: png.length,
            modified: MemoryShare.modified,
          ),
          quarterTurns: 0,
        );
        expect(jsonDecode(headset.asked[index].depthRelief), jsonDecode(expected.toJsonString()), reason: path);
      }
      expect(textOf(tester, progress), '3 of 3');
      expect(textOf(tester, text), 'Done. New reliefs: 2. Already made: 0. Left as they were: 1.');
      expect(headset.ends, greaterThanOrEqualTo(1), reason: 'the model of the batch closed at the end');

      await tester.tap(find.byKey(const Key('share_relief_batch_close')));
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);
      await endRealIo(tester);
    },
  );

  testWidgets('Cancel stops after the photo under way, which stays made', (tester) async {
    final headset = _Headset();
    await fillTrip(tester);
    await pumpFolder(tester, headset: headset);
    await pumpRealIo(tester, () => action.evaluate().isNotEmpty && tester.widget<IconButton>(action).onPressed != null);
    await tester.tap(action);
    await pumpRealIo(tester, () => find.byKey(const Key('share_relief_batch_start')).evaluate().isNotEmpty);
    headset.hold = Completer<void>();
    await tester.tap(find.byKey(const Key('share_relief_batch_start')));
    await pumpRealIo(
      tester,
      () => headset.asked.isNotEmpty && find.byKey(const Key('share_relief_batch_cancel')).evaluate().isNotEmpty,
    );

    await tester.tap(find.byKey(const Key('share_relief_batch_cancel')));
    headset.hold!.complete();
    await pumpRealIo(tester, () => find.byKey(const Key('share_relief_batch_close')).evaluate().isNotEmpty);

    expect(headset.asked.length, 1);
    expect(textOf(tester, text), 'Cancelled at 1 of 3. The reliefs made so far are kept.');
    await endRealIo(tester);
  });

  testWidgets('a headset too warm stops the batch and says why', (tester) async {
    final headset = _Headset();
    await fillTrip(tester);
    headset.answers[server.urlOf('/Trip/a.png').toString()] = 'tooWarm';
    await pumpFolder(tester, headset: headset);
    await pumpRealIo(tester, () => action.evaluate().isNotEmpty && tester.widget<IconButton>(action).onPressed != null);
    await tester.tap(action);
    await pumpRealIo(tester, () => find.byKey(const Key('share_relief_batch_start')).evaluate().isNotEmpty);
    await tester.tap(find.byKey(const Key('share_relief_batch_start')));
    await pumpRealIo(tester, () => find.byKey(const Key('share_relief_batch_close')).evaluate().isNotEmpty);

    expect(headset.asked.length, 1);
    expect(textOf(tester, text), 'Stopped at 0 of 3: Headset too warm. The reliefs made so far are kept.');
    await endRealIo(tester);
  });

  testWidgets('greyed with its reason in the APK of the phone flavour, absent on a phone', (tester) async {
    await fillTrip(tester);
    await pumpFolder(tester, headset: _Headset(), flavor: 'phone');
    await pumpRealIo(tester, () => action.evaluate().isNotEmpty);
    expect(tester.widget<IconButton>(action).onPressed, isNull);
    expect(find.byTooltip('Not in this version of the app'), findsOneWidget);
    await endRealIo(tester);

    await pumpFolder(tester);
    await pumpRealIo(tester, () => find.byIcon(Icons.checklist_rounded).evaluate().isNotEmpty);
    expect(find.byIcon(Icons.checklist_rounded), findsOneWidget, reason: 'the folder was read');
    expect(action, findsNothing);
    await endRealIo(tester);
  });
}
