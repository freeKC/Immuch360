// Opening the scene of a splat photo (plan of 3 November 2026, lots L3 and L4): taken out of the original on the
// server into the splat viewer's cache, then the splat viewer of a phone opens the cache file under the name of its SPZ,
// or the immersive viewer of a Meta Quest gets it in the unchanged gaussianSplat request with its up; nothing
// downloaded at the second opening; a large scene over a metered network is asked first. On a computer the chip is
// read under the splat viewer's spinner, and a scene that stopped the viewer last time offers its reduced copy first,
// as a splat file of a share does (integration 41). Where the photo is, told by the asset (lot SPLAT-LOCAL): a photo of
// this device only is read out of its copy ("Preparing the splat", nothing downloaded) and says "In your photos on this
// device", with or without a server and with no Save (the photo's own backup puts it on the server); a photo on the
// server says "On your Immich server" as before.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:immich_mobile/domain/models/ai_immersive/stereo_pair_requests.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/splat/splat_computer.dart';
import 'package:immich_mobile/domain/models/splat/splat_gate.dart';
import 'package:immich_mobile/domain/models/splat/splat_header.dart';
import 'package:immich_mobile/domain/models/splat/splat_photo_xmp.dart';
import 'package:immich_mobile/domain/services/splat_photo/splat_photo_scenes.dart';
import 'package:immich_mobile/domain/services/splat_photo/splat_tail_fetch.dart';
import 'package:immich_mobile/domain/services/splat_viewer_files.dart';
import 'package:immich_mobile/domain/services/splat_viewer_service.dart';
import 'package:immich_mobile/domain/services/splat_viewer_session.dart';
import 'package:immich_mobile/platform/immersive_api.g.dart';
import 'package:immich_mobile/presentation/widgets/splat/splat_button.dart';
import 'package:immich_mobile/presentation/widgets/splat/splat_photo_launch.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/storage.provider.dart';
import 'package:immich_mobile/providers/splat/splat_save.provider.dart';
import 'package:immich_mobile/providers/splat/splat_viewer.provider.dart';
import 'package:mocktail/mocktail.dart';

import '../../../domain/splat_photo/splat_photo_fixtures.dart';
import '../../../domain/splat_photo/splat_save_fakes.dart';
import '../../../infrastructure/repository.mock.dart';
import '../../../unit/factories/local_asset_factory.dart';
import '../../../unit/factories/remote_asset_factory.dart';
import '../../../widget_tester_extensions.dart';

class _Viewings implements SplatViewerService {
  final shown = <({SplatViewerSource source, SplatHead head, int fileBytes, int cap, bool watch, String? gpu})>[];

  /// Save to Immich of each viewing: what the page gets in its session
  final savings = <SplatViewerSaving?>[];

  @override
  Future<SplatViewerOutcome> show({
    required SplatViewerSource source,
    required SplatHead head,
    required int fileBytes,
    required int cap,
    required SplatViewerLook look,
    void Function(SplatPrepareStep step, double done)? progress,
    SplatPrepareCancel? cancel,
    void Function()? onOpening,
    bool watchFrames = false,
    SplatViewerSaving? saving,
  }) async {
    shown.add((source: source, head: head, fileBytes: fileBytes, cap: cap, watch: watchFrames, gpu: look.gpu));
    savings.add(saving);
    onOpening?.call();
    return const SplatViewerOutcome(SplatViewerEnd.closed);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The copy of a photo on the device whose reading waits for [_held]: the dialog is seen while that copy is read
class _HeldFile extends Fake implements File {
  _HeldFile(this._real, this._held);

  final File _real;
  final Future<void> _held;

  @override
  String get path => _real.path;

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async {
    await _held;
    return _real.open(mode: mode);
  }
}

class _RecordingImmersiveApi extends ImmersiveApi {
  final opened = <({String url, String title, String? stereoPair})>[];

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
    opened.add((url: url, title: title, stereoPair: stereoPair));
  }
}

void main() {
  late Directory dir;
  late List<http.BaseRequest> requests;
  late Uint8List served;
  late _Viewings viewings;
  late _RecordingImmersiveApi immersiveApi;
  late MockStorageRepository storage;
  var metered = false;
  // The server answers once it completes, when a test holds it
  Completer<void>? serverHeld;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('splat_photo_launch');
    requests = [];
    served = splatPhotoFixture('ok_v2.jpg');
    viewings = _Viewings();
    immersiveApi = _RecordingImmersiveApi();
    storage = MockStorageRepository();
    metered = false;
    serverHeld = null;
  });

  tearDown(() => dir.deleteSync(recursive: true));

  // The server answers the suffix range with 206
  http.Client server() => MockClient((request) async {
    requests.add(request);
    await serverHeld?.future;
    final range = request.headers['range'];
    final suffix = int.tryParse(RegExp(r'bytes=-(\d+)').firstMatch(range ?? '')?.group(1) ?? '');
    if (suffix == null) {
      return http.Response.bytes(served, 200);
    }
    final start = served.length - suffix;
    return http.Response.bytes(
      served.sublist(start),
      206,
      headers: {'content-range': 'bytes $start-${served.length - 1}/${served.length}'},
    );
  });

  List<Override> overrides({SplatDeviceClass device = SplatDeviceClass.phone}) => [
    appConfigProvider.overrideWithValue(const AppConfig()),
    splatDeviceClassProvider.overrideWithValue(device),
    splatViewerServiceProvider.overrideWithValue(viewings),
    immersiveApiProvider.overrideWithValue(immersiveApi),
    storageRepositoryProvider.overrideWithValue(storage),
    splatFreeBytesProvider.overrideWithValue(null),
    splatPhotoScenesProvider.overrideWithValue(SplatPhotoScenes(SplatViewerCache(() async => dir))),
    splatPhotoServerSourceProvider.overrideWithValue(
      (remoteId) =>
          SplatTailFromServer(client: server(), url: Uri.parse('https://media.example/api/assets/$remoteId/original')),
    ),
    splatPhotoMeteredProvider.overrideWithValue(() async => metered),
  ];

  /// A button that opens the scene of [asset] told by [xmp] with [request]
  Widget opener(BaseAsset asset, SplatPhotoXmp xmp, GaussianSplatRequest request) => Scaffold(
    body: Consumer(
      builder: (context, ref, _) =>
          TextButton(onPressed: () => openSplatPhoto(context, ref, asset, xmp, request), child: const Text('open')),
    ),
  );

  /// Lets the opening go on with the real files and the fake server, a frame at a time, until [done] holds: 20 s of the
  /// wall clock at most. A fixed 300 ms was too short for the first test of the file on a loaded host (the build host
  /// at load 20 to 28: the scene not shown yet, and the opening then closed its dialog after the end of the test)
  Future<void> until(WidgetTester tester, bool Function() done) async {
    final watch = Stopwatch()..start();
    while (!done() && watch.elapsed < const Duration(seconds: 20)) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
  }

  /// A tap on the button, the opening in real time, until [done] holds
  Future<void> open(WidgetTester tester, bool Function() done) async {
    await tester.runAsync(() => tester.tap(find.text('open')));
    await until(tester, done);
    await tester.pumpAndSettle();
  }

  GaussianSplatRequest requestOf(SplatPhotoXmp xmp, {int cap = 150000}) => GaussianSplatRequest(
    format: 'spz',
    formatVersion: xmp.splatVersion!,
    gaussians: xmp.splatGaussians!,
    shDegree: xmp.splatShDegree!,
    fileBytes: xmp.splatLength!,
    maxGaussians: cap,
    name: xmp.splatName!,
  );

  testWidgets('a phone downloads the scene once, then opens the cache file under the name of its SPZ', (tester) async {
    final asset = RemoteAssetFactory.create(name: 'axes_splat.jpg', width: 48, height: 32);
    final xmp = SplatPhotoXmp.findIn(served)!;
    await tester.pumpConsumerWidget(opener(asset, xmp, requestOf(xmp)), overrides: overrides());

    await open(tester, () => viewings.shown.isNotEmpty);

    expect(requests, hasLength(1));
    expect(requests.single.url.toString(), 'https://media.example/api/assets/${asset.id}/original');
    expect(requests.single.headers['range'], 'bytes=-913');
    expect(viewings.shown, hasLength(1));
    final shown = viewings.shown.single;
    expect(shown.source.name, 'axes_v2.spz');
    expect(shown.source.sourceId, isNull);
    expect(File(shown.source.path).readAsBytesSync(), splatFixture('axes_v2.spz'));
    expect(shown.fileBytes, 913);
    expect(shown.head.gaussians, 686);
    expect(shown.cap, 150000);

    // The second opening reads nothing of the server
    await open(tester, () => viewings.shown.length == 2);
    expect(requests, hasLength(1));
    expect(viewings.shown, hasLength(2));
    expect(viewings.shown.last.source.path, shown.source.path);
  });

  testWidgets('the orientation chosen before the save goes with the scene', (tester) async {
    served = splatPhotoFixture('ok_v4.jpg');
    final asset = RemoteAssetFactory.create(name: 'axes_splat.jpg', width: 48, height: 32);
    final xmp = SplatPhotoXmp.findIn(served)!;
    await tester.pumpConsumerWidget(opener(asset, xmp, requestOf(xmp)), overrides: overrides());

    await open(tester, () => viewings.shown.isNotEmpty);
    expect(viewings.shown.single.source.up, 'yUp');
    expect(viewings.shown.single.source.name, 'axes_v4.spz');
  });

  testWidgets('a Meta Quest gets the cache file in the request of version 1, with its name, size and up', (
    tester,
  ) async {
    served = splatPhotoFixture('ok_v4.jpg');
    final asset = RemoteAssetFactory.create(name: 'axes_splat.jpg', width: 48, height: 32);
    final xmp = SplatPhotoXmp.findIn(served)!;
    await tester.pumpConsumerWidget(
      opener(asset, xmp, requestOf(xmp, cap: 50000)),
      overrides: overrides(device: SplatDeviceClass.quest),
    );

    await open(tester, () => immersiveApi.opened.isNotEmpty);

    expect(viewings.shown, isEmpty);
    final opened = immersiveApi.opened.single;
    expect(opened.url, startsWith('file://'));
    expect(opened.url, endsWith('.spz'));
    expect(File(Uri.parse(opened.url).toFilePath()).readAsBytesSync(), splatFixture('axes_v4.spz'));
    expect(jsonDecode(opened.stereoPair!), {
      'kind': 'gaussianSplat',
      'version': 1,
      'format': 'spz',
      'formatVersion': 4,
      'gaussians': 686,
      'shDegree': 0,
      'fileBytes': 954,
      'maxGaussians': 50000,
      'tool': null,
      'name': 'axes_v4.spz',
      'up': 'yUp',
    });
  });

  testWidgets('a large scene over a metered network is asked first; Cancel downloads nothing', (tester) async {
    metered = true;
    final asset = RemoteAssetFactory.create(name: 'big_splat.jpg', width: 48, height: 32);
    final real = SplatPhotoXmp.findIn(served)!;
    final xmp = SplatPhotoXmp(
      splatVersion: real.splatVersion,
      splatGaussians: real.splatGaussians,
      splatShDegree: real.splatShDegree,
      splatLength: 20 * 1000 * 1000,
      splatSha256: real.splatSha256,
      splatName: 'big.spz',
    );
    await tester.pumpConsumerWidget(opener(asset, xmp, requestOf(xmp)), overrides: overrides());

    // The kept scenes are looked for on the disk first: real time for it
    await open(tester, () => find.text('Download 19.1 MiB over mobile data?').evaluate().isNotEmpty);
    expect(find.text('Download 19.1 MiB over mobile data?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    expect(viewings.shown, isEmpty);
  });

  testWidgets('a copy on the device that lost its scene gives way to the server', (tester) async {
    final copy = File('${dir.path}/../trailer_${DateTime.now().microsecondsSinceEpoch}.jpg')
      ..writeAsBytesSync(splatPhotoFixture('trailer.jpg'));
    addTearDown(() => copy.deleteSync());
    when(() => storage.getFileForAsset('local-1')).thenAnswer((_) async => copy);
    final asset = RemoteAssetFactory.create(name: 'axes_splat.jpg', localId: 'local-1', width: 48, height: 32);
    final xmp = SplatPhotoXmp.findIn(served)!;
    await tester.pumpConsumerWidget(opener(asset, xmp, requestOf(xmp)), overrides: overrides());

    await open(tester, () => viewings.shown.isNotEmpty);
    expect(requests, hasLength(1), reason: 'the server, once the copy failed');
    expect(File(viewings.shown.single.source.path).readAsBytesSync(), splatFixture('axes_v2.spz'));
  });
  group('on a computer, as a splat file opens (integration 41)', () {
    const rtx = SplatComputer(
      gpu: SplatGpu(SplatGpuKind.dedicated, name: 'NVIDIA GeForce RTX 4060 Laptop GPU', memory: 8188 << 20),
      physicalMemory: 16013 << 20,
    );
    // The app's store, its file out of reach in a widget test: the answers stay in its memory
    late SplatAnswerStore answers;

    setUp(() => answers = SplatAnswerStore(() async => throw const FileSystemException('no support folder')));

    List<Override> computer(Future<SplatComputer> Function() read) => [
      ...overrides(device: SplatDeviceClass.computer),
      splatComputerReaderProvider.overrideWithValue(read),
      splatAnswerStoreProvider.overrideWithValue(answers),
    ];

    testWidgets('the chip and the memory are read under the splat viewer\'s spinner', (tester) async {
      // Made by the reader, in the zone of the opening, and completed in real time below
      Completer<SplatComputer>? reading;
      final asset = RemoteAssetFactory.create(name: 'axes_splat.jpg', width: 48, height: 32);
      final xmp = SplatPhotoXmp.findIn(served)!;
      await tester.pumpConsumerWidget(
        opener(asset, xmp, requestOf(xmp)),
        overrides: computer(() => (reading = Completer<SplatComputer>()).future),
      );

      await tester.runAsync(() async {
        await tester.tap(find.text('open'));
        for (var i = 0; i < 100 && reading == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      expect(reading, isNotNull, reason: 'the scene is had, then the computer read');
      await tester.pump();
      expect(find.byKey(splatComputerReadingKey), findsOneWidget);
      expect(viewings.shown, isEmpty);

      await tester.runAsync(() async => reading!.complete(rtx));
      await until(tester, () => viewings.shown.isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.byKey(splatComputerReadingKey), findsNothing);
      expect(viewings.shown.single.source.name, 'axes_v2.spz');
      expect(viewings.shown.single.cap, greaterThanOrEqualTo(686));
      // The chip the gate read, for the page's info sheet where WebKit masks the renderer, read once
      expect(viewings.shown.single.gpu, 'NVIDIA GeForce RTX 4060 Laptop GPU');
    });

    testWidgets('a scene that stopped the viewer last time offers its reduced copy before it opens', (tester) async {
      // The death the service keeps under the name and the length of the scene, as for a splat file
      await tester.runAsync(
        () => answers.writeAnswer('axes_v2.spz', 913, const SplatFrameAnswer.died(300, SplatDeath.memory)),
      );
      final asset = RemoteAssetFactory.create(name: 'axes_splat.jpg', width: 48, height: 32);
      final xmp = SplatPhotoXmp.findIn(served)!;
      await tester.pumpConsumerWidget(opener(asset, xmp, requestOf(xmp)), overrides: computer(() async => rtx));

      await open(
        tester,
        () => find.text('This splat needed more memory than this device gives it').evaluate().isNotEmpty,
      );
      expect(viewings.shown, isEmpty, reason: 'the offer comes first');
      expect(find.text('This splat needed more memory than this device gives it'), findsOneWidget);

      await tester.tap(find.byKey(const Key('splat_died_reduce')));
      await until(tester, () => viewings.shown.isNotEmpty);
      await tester.pumpAndSettle();
      expect(viewings.shown.map((viewing) => (viewing.cap, viewing.watch)), [(300, false)]);
      expect(await tester.runAsync(() => answers.answer('axes_v2.spz', 913)), const SplatFrameAnswer.reduce(300));
    });
  });

  group('where the photo is, told by the asset (SPLAT-LOCAL)', () {
    late Directory photos;
    late Completer<void> copyHeld;

    setUp(() {
      photos = Directory.systemTemp.createTempSync('splat_photo_copies');
      copyHeld = Completer<void>();
    });

    tearDown(() => photos.deleteSync(recursive: true));

    /// The copy of the photo on this device, of [fixture], read once [copyHeld] completes
    void copyOnDevice(String localId, {String fixture = 'ok_v2.jpg'}) {
      final copy = File('${photos.path}/$localId.jpg')..writeAsBytesSync(splatPhotoFixture(fixture));
      when(() => storage.getFileForAsset(localId)).thenAnswer((_) async => _HeldFile(copy, copyHeld.future));
    }

    List<Override> withServer({required bool connected}) => [
      ...overrides(),
      splatSaveServerProvider.overrideWithValue(() => connected ? FakeSplatSaveServer() : null),
    ];

    /// The line of the dialog shown while the scene is taken out of its photo
    String prepareLine(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('splat_prepare_line'))).data!;

    Map<String, Object?> sessionOf(int viewing) => viewings.savings[viewing]!.session;

    Map<String, Object?> textsOf(int viewing) => (sessionOf(viewing)['texts']! as Map).cast<String, Object?>();

    testWidgets('a photo of this device only, no server: its copy is read, then its own line in place of Save', (
      tester,
    ) async {
      final asset = LocalAssetFactory.create(id: 'photo-1', name: 'axes_splat.jpg');
      copyOnDevice('photo-1');
      final xmp = SplatPhotoXmp.findIn(served)!;
      await tester.pumpConsumerWidget(opener(asset, xmp, requestOf(xmp)), overrides: withServer(connected: false));

      await tester.runAsync(() => tester.tap(find.text('open')));
      await until(tester, () => find.byKey(const Key('splat_prepare_line')).evaluate().isNotEmpty);
      expect(prepareLine(tester), startsWith('Preparing the splat: '), reason: 'nothing is downloaded');
      expect(find.textContaining('Downloading'), findsNothing);

      await tester.runAsync(() async => copyHeld.complete());
      await until(tester, () => viewings.shown.isNotEmpty);
      await tester.pumpAndSettle();
      expect(requests, isEmpty);
      expect(File(viewings.shown.single.source.path).readAsBytesSync(), splatFixture('axes_v2.spz'));
      expect(sessionOf(0)['offered'], isFalse);
      expect(sessionOf(0)['onServer'], isTrue, reason: 'the page shows its line in place of Save');
      expect(textsOf(0)['onServer'], 'In your photos on this device');
    });

    testWidgets('a photo of this device only, a server connected: its own line, no Save (its backup uploads it)', (
      tester,
    ) async {
      final asset = LocalAssetFactory.create(id: 'photo-2', name: 'axes_splat.jpg');
      copyOnDevice('photo-2');
      copyHeld.complete();
      final xmp = SplatPhotoXmp.findIn(served)!;
      await tester.pumpConsumerWidget(opener(asset, xmp, requestOf(xmp)), overrides: withServer(connected: true));

      await open(tester, () => viewings.shown.isNotEmpty);
      expect(requests, isEmpty);
      expect(sessionOf(0)['offered'], isFalse, reason: 'a second photo of the same scene on the server otherwise');
      expect(sessionOf(0)['onServer'], isTrue, reason: 'the page shows its line in place of Save');
      expect(textsOf(0)['onServer'], 'In your photos on this device');
      expect(viewings.savings.single!.takePoster(splatPhotoFixture('poster.jpg')), isFalse);
    });

    testWidgets('a photo both on this device and on the server: its copy is read, then "On your Immich server"', (
      tester,
    ) async {
      final asset = LocalAssetFactory.create(id: 'photo-3', name: 'axes_splat.jpg', remoteId: 'remote-3');
      copyOnDevice('photo-3');
      final xmp = SplatPhotoXmp.findIn(served)!;
      await tester.pumpConsumerWidget(opener(asset, xmp, requestOf(xmp)), overrides: withServer(connected: true));

      await tester.runAsync(() => tester.tap(find.text('open')));
      await until(tester, () => find.byKey(const Key('splat_prepare_line')).evaluate().isNotEmpty);
      expect(prepareLine(tester), startsWith('Preparing the splat: '), reason: 'the copy on the device comes first');

      await tester.runAsync(() async => copyHeld.complete());
      await until(tester, () => viewings.shown.isNotEmpty);
      await tester.pumpAndSettle();
      expect(requests, isEmpty, reason: 'nothing downloaded');
      expect(sessionOf(0)['offered'], isFalse);
      expect(sessionOf(0)['onServer'], isTrue);
      expect(textsOf(0)['onServer'], 'On your Immich server');
    });

    testWidgets('a copy on the device that lost its scene: the dialog says Downloading once the server is asked', (
      tester,
    ) async {
      final asset = LocalAssetFactory.create(id: 'photo-4', name: 'axes_splat.jpg', remoteId: 'remote-4');
      copyOnDevice('photo-4', fixture: 'trailer.jpg');
      copyHeld.complete();
      serverHeld = Completer<void>();
      final xmp = SplatPhotoXmp.findIn(served)!;
      await tester.pumpConsumerWidget(opener(asset, xmp, requestOf(xmp)), overrides: withServer(connected: true));

      await tester.runAsync(() => tester.tap(find.text('open')));
      await until(tester, () => requests.isNotEmpty);
      await tester.pump();
      expect(prepareLine(tester), 'Downloading the splat scene: 0 B of 913 B');

      await tester.runAsync(() async => serverHeld!.complete());
      await until(tester, () => viewings.shown.isNotEmpty);
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));
      expect(textsOf(0)['onServer'], 'On your Immich server');
    });

    testWidgets('a photo on the server only, as on the phones before: downloaded, then "On your Immich server"', (
      tester,
    ) async {
      serverHeld = Completer<void>();
      final asset = RemoteAssetFactory.create(name: 'axes_splat.jpg', width: 48, height: 32);
      final xmp = SplatPhotoXmp.findIn(served)!;
      await tester.pumpConsumerWidget(opener(asset, xmp, requestOf(xmp)), overrides: withServer(connected: true));

      await tester.runAsync(() => tester.tap(find.text('open')));
      await until(tester, () => requests.isNotEmpty);
      await tester.pump();
      expect(prepareLine(tester), 'Downloading the splat scene: 0 B of 913 B');

      await tester.runAsync(() async => serverHeld!.complete());
      await until(tester, () => viewings.shown.isNotEmpty);
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));
      expect(sessionOf(0)['offered'], isFalse);
      expect(sessionOf(0)['onServer'], isTrue);
      expect(textsOf(0)['onServer'], 'On your Immich server');
      expect(viewings.savings.single!.takePoster(splatPhotoFixture('poster.jpg')), isFalse);
    });

    testWidgets('a scene kept by an earlier build as server-local-<id>-<sum>.spz is still found, and said local', (
      tester,
    ) async {
      final xmp = SplatPhotoXmp.findIn(served)!;
      // The name builds 53 and desktop 41 gave the scene of a photo of the device
      final kept = File('${dir.path}/server-local-photo-5-${xmp.splatSha256!.substring(0, 16)}.spz')
        ..writeAsBytesSync(splatFixture('axes_v2.spz'));
      final asset = LocalAssetFactory.create(id: 'photo-5', name: 'axes_splat.jpg');
      await tester.pumpConsumerWidget(opener(asset, xmp, requestOf(xmp)), overrides: withServer(connected: false));

      await open(tester, () => viewings.shown.isNotEmpty);
      verifyNever(() => storage.getFileForAsset(any()));
      expect(requests, isEmpty);
      expect(viewings.shown.single.source.path, kept.path);
      expect(textsOf(0)['onServer'], 'In your photos on this device');
    });

    testWidgets('on a computer, a photo of a library folder with no server: "In your photos on this device"', (
      tester,
    ) async {
      const computer = SplatComputer(
        gpu: SplatGpu(SplatGpuKind.dedicated, name: 'NVIDIA GeForce RTX 4060 Laptop GPU', memory: 8188 << 20),
        physicalMemory: 16013 << 20,
      );
      final asset = LocalAssetFactory.create(id: 'photo-6', name: 'moped_splat.jpg');
      copyOnDevice('photo-6');
      copyHeld.complete();
      final xmp = SplatPhotoXmp.findIn(served)!;
      await tester.pumpConsumerWidget(
        opener(asset, xmp, requestOf(xmp)),
        overrides: [
          ...overrides(device: SplatDeviceClass.computer),
          splatComputerReaderProvider.overrideWithValue(() async => computer),
          splatAnswerStoreProvider.overrideWithValue(
            SplatAnswerStore(() async => throw const FileSystemException('no support folder')),
          ),
          splatSaveServerProvider.overrideWithValue(() => null),
        ],
      );

      await open(tester, () => viewings.shown.isNotEmpty);
      expect(requests, isEmpty);
      expect(sessionOf(0)['offered'], isFalse);
      expect(textsOf(0)['onServer'], 'In your photos on this device');
    });
  });
}
