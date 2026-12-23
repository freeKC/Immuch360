// The page "Receive by light" (lot VQ3-ANDROID-RX; plan of 20 December 2026, M12): the camera's view blurred and
// darkened by default; "Sharp camera view" shows the warning before the sharp view (the long paragraph the first time on
// this device, its one line every time), Cancel keeps the blurred view; the offer card with Receive and Refuse, a
// program said as such, the free space refusal with Receive disabled; the album line follows the backup's selection;
// a photo that landed opens in the viewer; the camera stopped in the background and started again at the return, a
// camera lost said with Retry, a page opened again while the camera still stops. On iPhone and iPad (lot VQ5-IOS-RX):
// the page says where Photos put a photo (in the album, or without an album, not opened then), and a kept file is
// offered to Save to Files and to the share sheet; a photo or a video Photos did not take while the access is there is
// said kept, never "no access to Photos" (the landing of iPhone and iPad itself, with Photos refusing).

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_choices.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_ios_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_session.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immich_mobile/platform/light_receive_ios_api.g.dart';
import 'package:immich_mobile/presentation/pages/light_receive/light_receive.page.dart';
import 'package:immich_mobile/providers/light_receive/light_receive.provider.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';
import 'package:path/path.dart' as p;

import '../widget_tester_extensions.dart';
import 'light_receive_ios_landing_test.dart' show FakePhotos;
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

/// The landing of iPhone and iPad as the page sees it: the place of every file, a kept one at [keptPath]
class _IosLanding implements LightLandingTarget {
  _IosLanding(this.place, this.keptPath);

  final LightLandPlace place;
  final String keptPath;

  @override
  Future<LightLanded> land(File file, {required String name, required LightReceivedType type}) async => LightLanded(
    status: LightLandStatus.landed,
    name: name,
    path: place == LightLandPlace.kept ? keptPath : null,
    assetId: place == LightLandPlace.kept ? null : 'ABCD/L0/001',
    place: place,
  );
}

class _Kept implements LightKeptActions {
  _Kept({this.saves = true});

  final bool saves;
  final calls = <String>[];

  @override
  Future<bool> saveToFiles(String path) async {
    calls.add('files $path');
    return saves;
  }

  @override
  Future<bool> share(String path) async {
    calls.add('share $path');
    return true;
  }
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

  List<Override> overrides({
    bool backupTakesAlbum = false,
    bool ios = false,
    LightLandingTarget? landing,
    LightKeptActions? kept,
  }) => [
    lightReceiveIosProvider.overrideWithValue(ios),
    lightReceiveKeptActionsProvider.overrideWithValue(kept),
    lightReceiveSessionProvider.overrideWithValue(
      () async => LightReceiveSession(
        store: FakeStore(receiver)..stored = stored,
        camera: camera,
        landing: landing ?? _Landing(),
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

  Future<void> pumpPage(
    WidgetTester tester, {
    bool backupTakesAlbum = false,
    bool ios = false,
    LightLandingTarget? landing,
    LightKeptActions? kept,
  }) async {
    // A phone held upright
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpConsumerWidget(
      const LightReceivePage(),
      overrides: overrides(backupTakesAlbum: backupTakesAlbum, ios: ios, landing: landing, kept: kept),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// The offer of [name] ([bytes]) received to its end, then the page once it says where the file went
  Future<void> receiveToTheEnd(
    WidgetTester tester,
    String name,
    Uint8List bytes, {
    required LightLandingTarget landing,
    LightKeptActions? kept,
  }) async {
    receiver
      ..offer = offerOf(name, bytes.length)
      ..content = bytes;
    await pumpPage(tester, ios: true, landing: landing, kept: kept);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(key('light_receive_receive'));
    receiver
      ..verified = bytes.length
      ..complete = true;
    await untilShown(tester, key('light_receive_landed'));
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

  testWidgets('iPhone and iPad, full access: in the album Immuch360 and opened in the viewer', (tester) async {
    final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(4092, 1)]);
    await receiveToTheEnd(tester, 'photo.jpg', jpeg, landing: _IosLanding(LightLandPlace.album, ''));
    expect(find.text(t.light_receive_landed_media(name: 'photo.jpg')), findsOneWidget);
    for (var i = 0; i < 20 && opened.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(opened.single.$1.assetId, 'ABCD/L0/001');
    expect(key('light_receive_save_to_files'), findsNothing);
  });

  testWidgets('iPhone and iPad, limited or add-only access: in Photos without an album, said, not opened', (
    tester,
  ) async {
    final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(4092, 1)]);
    await receiveToTheEnd(tester, 'photo.jpg', jpeg, landing: _IosLanding(LightLandPlace.photos, ''));
    expect(find.text(t.light_receive_landed_photos(name: 'photo.jpg')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened, isEmpty, reason: 'add-only cannot read it back; limited is said in words');
    expect(key('light_receive_save_to_files'), findsNothing);
  });

  testWidgets('iPhone and iPad, a plain file kept in the app: Save to Files, then said saved; Share', (tester) async {
    final kept = _Kept();
    final path = p.join(temp.path, 'Application Support', 'light-received', 'notes.txt');
    await receiveToTheEnd(
      tester,
      'notes.txt',
      Uint8List.fromList('my notes'.codeUnits),
      landing: _IosLanding(LightLandPlace.kept, path),
      kept: kept,
    );
    expect(find.text(t.light_receive_landed_kept(name: 'notes.txt')), findsOneWidget);
    expect(opened, isEmpty, reason: 'the app never opens a file that is not a photo or a video');
    await tester.tap(key('light_receive_share'));
    await tester.pump();
    expect(kept.calls, ['share $path']);
    await tester.tap(key('light_receive_save_to_files'));
    await untilShown(tester, key('light_receive_saved_to_files'));
    expect(kept.calls, ['share $path', 'files $path']);
    expect(find.text(t.light_receive_saved_to_files), findsOneWidget);
    expect(key('light_receive_save_to_files'), findsNothing, reason: 'the kept copy went with the save');
  });

  testWidgets('iPhone and iPad, a photo without access to Photos: kept, said so, offered to Save to Files', (
    tester,
  ) async {
    final kept = _Kept(saves: false);
    final path = p.join(temp.path, 'Application Support', 'light-received', 'photo.jpg');
    final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(4092, 1)]);
    await receiveToTheEnd(tester, 'photo.jpg', jpeg, landing: _IosLanding(LightLandPlace.kept, path), kept: kept);
    expect(find.text(t.light_receive_landed_kept_no_photos(name: 'photo.jpg')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened, isEmpty);
    // Cancelled: the buttons stay
    await tester.tap(key('light_receive_save_to_files'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(kept.calls, ['files $path']);
    expect(key('light_receive_save_to_files'), findsOneWidget);
    expect(key('light_receive_saved_to_files'), findsNothing);
  });

  /// The landing of iPhone and iPad as the app makes it, with [photos], its folders under [temp]
  IosLightLanding iosLanding(FakePhotos photos) => IosLightLanding(
    photos: photos,
    keptFolder: Directory(p.join(temp.path, 'Application Support', lightReceiveKeptFolder)),
    stageFolder: Directory(p.join(temp.path, 'tmp', 'light-receive-photos')),
    album: lightReceiveAlbumName,
  );

  /// [name] received with [photos], which has the access and does not take it: kept, said kept, offered to Save to Files
  Future<void> notTaken(WidgetTester tester, String name, Uint8List bytes, FakePhotos photos) async {
    final kept = _Kept(saves: false);
    await receiveToTheEnd(tester, name, bytes, landing: iosLanding(photos), kept: kept);
    expect(find.text(t.light_receive_landed_kept(name: name)), findsOneWidget);
    expect(
      find.text(t.light_receive_landed_kept_no_photos(name: name)),
      findsNothing,
      reason: 'the access to Photos is there: allowing it again would change nothing',
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened, isEmpty);
    await tester.tap(key('light_receive_save_to_files'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(kept.calls, ['files ${p.join(temp.path, 'Application Support', lightReceiveKeptFolder, name)}']);
  }

  testWidgets('iPhone and iPad, full access but Photos refuses the photo: kept, said kept, not "no access"', (
    tester,
  ) async {
    final photos = FakePhotos(LightPhotosAccess.full, refuses: true);
    await notTaken(tester, 'photo.jpg', Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(4092, 1)]), photos);
    expect(photos.tried, 1);
  });

  testWidgets('iPhone and iPad, a WebM video with full access: kept without Photos, said kept, not "no access"', (
    tester,
  ) async {
    final photos = FakePhotos(LightPhotosAccess.full);
    await notTaken(tester, 'clip.webm', Uint8List.fromList([0x1A, 0x45, 0xDF, 0xA3, ...List.filled(4092, 2)]), photos);
    expect(photos.tried, 0, reason: 'Photos does not import WebM');
  });

  testWidgets('iPhone and iPad: the help line says where photos and other files go', (tester) async {
    await pumpPage(tester, ios: true);
    expect(find.text(t.light_receive_album_help_ios), findsOneWidget);
    await pumpPage(tester, ios: true, backupTakesAlbum: true);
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
