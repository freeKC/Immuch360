// The page "Receive by light" (lot VQ3-ANDROID-RX; plan of 20 December 2026, M12): the camera's view blurred and
// darkened by default; "Sharp camera view" shows the warning before the sharp view (the long paragraph the first time on
// this device, its one line every time), Cancel keeps the blurred view; the offer card with Receive and Refuse, a
// program said as such, the free space refusal with Receive disabled; the album line follows the backup's selection;
// a photo that landed opens in the viewer; the camera stopped in the background and started again at the return, a
// camera lost said with Retry, a page opened again while the camera still stops.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_choices.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_session.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immich_mobile/presentation/pages/light_receive/light_receive.page.dart';
import 'package:immich_mobile/providers/light_receive/light_receive.provider.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';
import 'package:path/path.dart' as p;

import '../widget_tester_extensions.dart';
import 'light_receive_session_test.dart' show FakeCamera, FakeReceiver, FakeStore;

/// A landing that keeps nothing on disk: the page's own part is what is tested
class _Landing implements LightLandingTarget {
  @override
  Future<LightLanded> land(File file, {required String name, required LightReceivedType type}) async => LightLanded(
    status: LightLandStatus.landed,
    name: name,
    path: '/storage/emulated/0/DCIM/Immuch360/$name',
    assetId: '77',
  );
}

void main() {
  late Directory temp;
  late FakeReceiver receiver;
  late FakeCamera camera;
  late LightReceiveChoices choices;
  late List<(LightLanded, LightReceivedType)> opened;
  late List<LightStoredSession> stored;
  int? free;
  final t = StaticTranslations.instance;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('light-receive-page-test');
    receiver = FakeReceiver(Directory(p.join(temp.path, 'store')));
    camera = FakeCamera();
    choices = LightReceiveChoices(() async => File(p.join(temp.path, 'light_receive.json')));
    opened = [];
    stored = [];
    free = 64 << 30;
  });

  tearDown(() => temp.deleteSync(recursive: true));

  List<Override> overrides({bool backupTakesAlbum = false}) => [
    lightReceiveSessionProvider.overrideWithValue(
      () async => LightReceiveSession(
        store: FakeStore(receiver)..stored = stored,
        camera: camera,
        landing: _Landing(),
        storeRoot: p.join(temp.path, 'store'),
        freeBytes: (_) async => free,
        tick: const Duration(milliseconds: 100),
      ),
    ),
    lightReceiveChoicesProvider.overrideWithValue(choices),
    lightReceiveBackupTakesAlbumProvider.overrideWithValue(backupTakesAlbum),
    lightReceiveOpenViewerProvider.overrideWithValue((landed, type) async => opened.add((landed, type))),
  ];

  Finder key(String name) => find.byKey(Key(name));

  /// Lets the real file system go on (the choices file) until [finder] shows
  Future<void> untilShown(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 50 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(finder, findsOneWidget);
  }

  LightOffer offerOf(String name, int size, {bool resumable = false}) => LightOffer(
    sessionId: Uint8List.fromList(List.generate(32, (i) => i)),
    fileSha256: Uint8List(32),
    fileSize: size,
    chunkCount: 1,
    name: name,
    resumable: resumable,
  );

  Future<void> pumpPage(WidgetTester tester, {bool backupTakesAlbum = false}) async {
    // A phone held upright
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpConsumerWidget(const LightReceivePage(), overrides: overrides(backupTakesAlbum: backupTakesAlbum));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('blurred by default; the sharp view only after its warning, the long paragraph the first time only', (
    tester,
  ) async {
    await pumpPage(tester);
    expect(find.text(t.light_receive_looking), findsOneWidget);
    expect(key('light_receive_preview_blurred'), findsOneWidget);
    expect(key('light_receive_frame'), findsOneWidget);

    // The first time: the line and the long paragraph; Cancel keeps the blurred view
    await tester.tap(key('light_receive_sharp'));
    await tester.pumpAndSettle();
    expect(key('light_receive_sharp_warning'), findsOneWidget);
    expect(find.text(t.light_receive_sharp_warning), findsOneWidget);
    expect(find.text(t.light_receive_sharp_warning_long), findsOneWidget);
    expect(key('light_receive_preview_sharp'), findsNothing, reason: 'nothing sharp before the warning is accepted');
    await tester.tap(find.text(t.cancel));
    await tester.pumpAndSettle();
    expect(key('light_receive_preview_blurred'), findsOneWidget);
    expect(await tester.runAsync(choices.sharpWarningRead), isFalse);

    // Accepted: the sharp view, and the long paragraph is read
    await tester.tap(key('light_receive_sharp'));
    await tester.pumpAndSettle();
    expect(find.text(t.light_receive_sharp_warning_long), findsOneWidget);
    await tester.tap(key('light_receive_sharp_show'));
    await untilShown(tester, key('light_receive_preview_sharp'));
    expect(await tester.runAsync(choices.sharpWarningRead), isTrue);

    // Off, then on again: the one line again, without the long paragraph
    await tester.tap(key('light_receive_sharp'));
    await tester.pumpAndSettle();
    expect(key('light_receive_preview_blurred'), findsOneWidget);
    await tester.tap(key('light_receive_sharp'));
    await untilShown(tester, key('light_receive_sharp_warning'));
    await tester.pumpAndSettle();
    expect(find.text(t.light_receive_sharp_warning), findsOneWidget);
    expect(find.text(t.light_receive_sharp_warning_long), findsNothing);
    expect(key('light_receive_preview_sharp'), findsNothing);
    await tester.tap(key('light_receive_sharp_show'));
    await tester.pumpAndSettle();
    expect(key('light_receive_preview_sharp'), findsOneWidget);
  });

  testWidgets('the offer: name and size, anyone can offer, a program said as such, Receive and Refuse', (tester) async {
    receiver.offer = offerOf('setup.exe', 2048);
    await pumpPage(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(key('light_receive_offer'), findsOneWidget);
    expect(find.text(t.light_receive_offer_title), findsOneWidget);
    expect(find.text(t.light_receive_offer_file(name: 'setup.exe', fileSize: '2.0 KiB')), findsOneWidget);
    expect(find.text(t.light_receive_offer_anyone), findsOneWidget);
    expect(key('light_receive_program'), findsOneWidget);
    expect(key('light_receive_block'), findsNothing);
    await tester.tap(key('light_receive_refuse'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(key('light_receive_offer'), findsNothing);
    expect(find.text(t.light_receive_looking), findsOneWidget);
    expect(receiver.confirmed, isNull);
  });

  testWidgets('not enough space: said with what is needed, Receive disabled', (tester) async {
    receiver.offer = offerOf('film.mp4', 100 * 1024 * 1024);
    free = lightReceiveDiskNeeded(100 * 1024 * 1024) - 1;
    await pumpPage(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(key('light_receive_block'), findsOneWidget);
    expect(find.textContaining('314'), findsOneWidget);
    final button = tester.widget<FilledButton>(key('light_receive_receive'));
    expect(button.onPressed, isNull);
    expect(key('light_receive_program'), findsNothing);
  });

  testWidgets('Receive, the progress in checked bytes, then the photo opens in the viewer', (tester) async {
    final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(4092, 1)]);
    receiver
      ..offer = offerOf('photo.jpg', jpeg.length)
      ..content = jpeg;
    await pumpPage(tester);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(key('light_receive_receive'));
    receiver.verified = 2048;
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(t.light_receive_receiving(name: 'photo.jpg')), findsOneWidget);
    expect(find.textContaining(t.light_receive_progress(done: '2.0 KiB', fileSize: '4.0 KiB')), findsOneWidget);
    receiver
      ..verified = jpeg.length
      ..complete = true;
    for (var i = 0; i < 20 && opened.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(opened, hasLength(1));
    expect(opened.single.$1.assetId, '77');
    expect(opened.single.$2.mimeType, 'image/jpeg');
  });

  testWidgets('the album line: where photos go and Upload in the viewer, or that the backup takes the album', (
    tester,
  ) async {
    await pumpPage(tester);
    expect(find.text(t.light_receive_album_help), findsOneWidget);
    await pumpPage(tester, backupTakesAlbum: true);
    expect(find.text(t.light_receive_backup_takes_album), findsOneWidget);
  });

  testWidgets('a resumable offer says how far it went, without a percentage while nothing is checked yet', (
    tester,
  ) async {
    for (final (verified, title) in [
      (0, t.light_receive_offer_resume_name(name: 'film.mp4')),
      (430, t.light_receive_offer_resume(name: 'film.mp4', percent: '43')),
    ]) {
      receiver.offer = offerOf('film.mp4', 1000, resumable: true);
      stored = [
        LightStoredSession(
          id: receiver.offer!.sessionId,
          name: 'film.mp4',
          fileSize: 1000,
          verifiedBytes: verified,
          finalized: false,
          modified: DateTime.now(),
        ),
      ];
      await pumpPage(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(title), findsOneWidget, reason: '$verified bytes checked');
      expect(find.textContaining('(0 %)'), findsNothing);
      // The next case on a new page, with its own reception
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('closed then opened again while the camera still stops: no error, the camera films once it has stopped', (
    tester,
  ) async {
    await pumpPage(tester);
    expect(find.text(t.light_receive_looking), findsOneWidget);
    final closing = Completer<void>();
    camera.closing = closing;
    await tester.pumpWidget(const SizedBox());
    await pumpPage(tester);
    expect(find.text(t.light_receive_camera_failed), findsNothing);
    expect(find.text(t.light_receive_starting), findsOneWidget);
    closing.complete();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(t.light_receive_camera_failed), findsNothing);
    expect(find.text(t.light_receive_looking), findsOneWidget);
  });

  testWidgets('the app in the background stops the camera; back in the foreground the page films again by itself', (
    tester,
  ) async {
    await pumpPage(tester);
    expect(find.text(t.light_receive_looking), findsOneWidget);
    // Home: Flutter goes through inactive and hidden to paused
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(camera.stops, 1, reason: 'no camera held in the background');
    expect(camera.starts, 1);
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(camera.starts, 2, reason: 'started again without a tap');
    expect(find.text(t.light_receive_looking), findsOneWidget);
    expect(find.text(t.light_receive_camera_failed), findsNothing);
  });

  testWidgets('the camera lost while the page is open: the line and Retry, and Retry films again', (tester) async {
    await pumpPage(tester);
    camera.lostStatus = LightCameraStatus.busy;
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(t.light_receive_camera_failed), findsOneWidget);
    expect(find.text(t.retry), findsOneWidget);
    await tester.tap(key('light_receive_retry'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(camera.starts, 2);
    expect(find.text(t.light_receive_looking), findsOneWidget);
    expect(key('light_receive_retry'), findsNothing);
  });
}
