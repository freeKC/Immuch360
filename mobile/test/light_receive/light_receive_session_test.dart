// One reception by light (lot VQ3-ANDROID-RX; plan of 17 December 2026, D6, D9, D10, D21), with a receiver that plays
// the library: nothing is written before Receive (checked on disk), the free space is checked first against
// lightReceiveDiskNeeded of the offer (one byte under refuses, exactly enough receives: 314 MiB for 100 MiB), an offer
// over 100 MiB is refused, a resumable offer says how far it went, sessions older than 7 days are purged, Refuse hides
// the offer, the hints come after 15 s with nothing read, the warm line from the thermal status, and the file lands by
// its content (a JPEG named .txt to the album as .jpg, a text named .jpg and a settings .json to Downloads) before its
// session is deleted. Receive confirms only the offer the library still holds; a start waits for the camera's stop in
// progress; a camera lost (another app, the system, the app in the background) stops the camera and the timer, keeps
// what was checked, and films again at Retry or at the return to the foreground, once by itself.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_session.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';
import 'package:path/path.dart' as p;

const _mib = 1024 * 1024;

Uint8List _id(int seed) => Uint8List.fromList(List.generate(32, (i) => (seed + i) & 0xff));

String _hex(Uint8List bytes) => bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

/// The library, played: one offer, a reception that completes when the test says, a file written at finalize only
class FakeReceiver implements LightReceiverPort {
  FakeReceiver(this.store);

  final Directory store;
  LightOffer? offer;
  Uint8List content = Uint8List(0);
  Uint8List? confirmed;
  int symbols = 0;
  int verified = 0;
  bool complete = false;
  bool passes = true;
  bool destroyed = false;
  String? published;

  @override
  int get handle => 42;

  @override
  LightOffer? pendingOffer() => confirmed == null ? offer : null;

  int confirms = 0;

  @override
  void confirm(Uint8List sessionId) {
    confirms++;
    confirmed = sessionId;
  }

  /// How many times the session looked at the library (one look a tick while the camera films)
  int looks = 0;

  @override
  LightProgress progress() {
    looks++;
    return LightProgress(
      state: complete ? 6 : (confirmed != null ? 4 : 1),
      flags: 0,
      chunkCount: 1,
      chunksVerified: complete ? 1 : 0,
      fileSize: offer?.fileSize ?? 0,
      verifiedBytes: verified,
      symbolsNeeded: 100,
      symbolsUseful: symbols,
      framesSubmitted: 0,
      framesAccepted: 0,
      framesProcessed: 0,
    );
  }

  @override
  Future<LightResult> finalize() async {
    if (passes) {
      final file = File(p.join(store.path, 'sessions', _hex(offer!.sessionId), 'final', offer!.name))
        ..createSync(recursive: true)
        ..writeAsBytesSync(content);
      published = file.path;
    }
    return LightResult(
      status: passes ? 1 : 2,
      fileSize: content.length,
      sha256: Uint8List(32),
      sessionId: offer!.sessionId,
    );
  }

  @override
  String? finalPath() => published;

  @override
  Future<void> destroy() async => destroyed = true;
}

class FakeStore implements LightReceiveStore {
  FakeStore(this.receiver);

  final FakeReceiver receiver;
  List<LightStoredSession> stored = [];
  final deleted = <String>[];
  var opened = 0;

  @override
  Future<LightReceiverPort> open(String storeRoot) async {
    opened++;
    Directory(storeRoot).createSync(recursive: true);
    return receiver;
  }

  @override
  Future<List<LightStoredSession>> sessions(String storeRoot) async => stored;

  @override
  Future<void> deleteSession(String storeRoot, Uint8List sessionId) async {
    deleted.add(_hex(sessionId));
    final folder = Directory(p.join(storeRoot, 'sessions', _hex(sessionId)));
    if (folder.existsSync()) {
      folder.deleteSync(recursive: true);
    }
  }
}

class FakeCamera extends LightCameraApi {
  bool permission = true;
  bool grant = true;
  LightCameraStatus status = LightCameraStatus.started;
  bool slow = false;
  int thermal = 0;
  int? startedWith;
  int starts = 0;
  int stops = 0;

  /// Set by the test: the camera stopped filming by itself (as LightCapture tells through lost()), until the next start
  LightCameraStatus? lostStatus;

  /// When set, start answers only once it completes, as Camera2 takes a moment to open
  Completer<void>? opening;

  /// When set, stop ends only once it completes, as Camera2 takes up to about 3 s to close (off the main thread)
  Completer<void>? closing;
  bool _stopping = false;

  @override
  Future<bool> hasCamera() async => true;

  @override
  Future<bool> hasPermission() async => permission;

  @override
  Future<bool> requestPermission() async => grant;

  @override
  Future<LightCameraStart> start(int handle) async {
    startedWith = handle;
    starts++;
    lostStatus = null;
    // As LightCameraApiImpl: the capture of the camera is released only once its stop has ended
    final answer = _stopping ? LightCameraStatus.busy : status;
    await opening?.future;
    return LightCameraStart(
      status: answer,
      textureId: null,
      width: slow ? 1920 : 3840,
      height: slow ? 1080 : 2160,
      fps: 30,
      previewWidth: 1920,
      previewHeight: 1080,
      sensorOrientation: 90,
      slow: slow,
      manualExposure: true,
    );
  }

  @override
  Future<void> stop() async {
    stops++;
    _stopping = true;
    try {
      await closing?.future;
    } finally {
      _stopping = false;
    }
  }

  @override
  Future<LightCameraStatus?> lost() async => lostStatus;

  @override
  Future<LightCameraCounts> counts() async => LightCameraCounts(frames: 0, accepted: 0, queueFull: 0, refused: 0);

  @override
  Future<int> thermalStatus() async => thermal;
}

/// A landing that refuses, as Android 8 and 9 do when the storage permission is refused
class RefusingLanding implements LightLandingTarget {
  @override
  Future<LightLanded> land(File file, {required String name, required LightReceivedType type}) async =>
      LightLanded(status: LightLandStatus.permissionDenied, name: name);
}

void main() {
  late Directory temp;
  late Directory store;
  late Directory album;
  late Directory downloads;
  late FakeReceiver receiver;
  late FakeStore library;
  late FakeCamera camera;
  late DateTime now;
  int? free;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('light-receive-session-test');
    store = Directory(p.join(temp.path, 'support', lightReceiveStoreFolder));
    album = Directory(p.join(temp.path, 'DCIM', 'Immuch360'));
    downloads = Directory(p.join(temp.path, 'Download', 'Immuch360'));
    receiver = FakeReceiver(store);
    library = FakeStore(receiver);
    camera = FakeCamera();
    now = DateTime.utc(2026, 12, 20, 14);
    free = 64 * 1024 * _mib;
  });

  tearDown(() => temp.deleteSync(recursive: true));

  LightReceiveSession session({LightLandingTarget? landing}) {
    final made = LightReceiveSession(
      store: library,
      camera: camera,
      landing: landing ?? LightFolderLanding(mediaFolder: album, fileFolder: downloads),
      storeRoot: store.path,
      freeBytes: (_) async => free,
      now: () => now,
      tick: const Duration(milliseconds: 1),
    );
    addTearDown(made.close);
    return made;
  }

  Future<void> until(bool Function() condition, [String reason = '']) async {
    for (var i = 0; i < 500 && !condition(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(condition(), isTrue, reason: 'waited for $reason');
  }

  LightOffer offerOf(String name, int size, {int seed = 1, bool resumable = false}) => LightOffer(
    sessionId: _id(seed),
    fileSha256: Uint8List(32),
    fileSize: size,
    chunkCount: 1,
    name: name,
    resumable: resumable,
  );

  /// Every file under [folder], none when it does not exist
  List<String> filesUnder(Directory folder) =>
      folder.existsSync() ? folder.listSync(recursive: true).whereType<File>().map((file) => file.path).toList() : [];

  test(
    'nothing is written before Receive; then the photo is checked, lands in the album and its session goes',
    () async {
      final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(5000, 7)]);
      receiver
        ..offer = offerOf('holiday.txt', jpeg.length)
        ..content = jpeg;
      final reception = session();
      await reception.start();
      expect(camera.startedWith, receiver.handle, reason: 'the camera feeds the receiver Dart opened');
      await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
      final offer = reception.offer!;
      expect(offer.name, 'holiday.txt');
      expect(offer.size, jpeg.length);
      expect(offer.canReceive, isTrue);
      expect(offer.executable, isFalse);
      // Before Receive: no consent given, no file anywhere
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(receiver.confirmed, isNull);
      expect(filesUnder(store), isEmpty);
      expect(filesUnder(album), isEmpty);
      expect(filesUnder(downloads), isEmpty);
      expect(reception.phase, LightReceivePhase.offer);

      await reception.receive();
      expect(receiver.confirmed, offer.offer.sessionId);
      expect(reception.phase, LightReceivePhase.receiving);
      receiver.verified = 2500;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      receiver
        ..verified = jpeg.length
        ..complete = true;
      await until(() => reception.phase == LightReceivePhase.landed, 'the landing');
      expect(reception.landed!.name, 'holiday.jpg', reason: 'a JPEG named .txt lands as a photo');
      expect(reception.landedType!.kind, LightReceivedKind.photo);
      expect(File(p.join(album.path, 'holiday.jpg')).readAsBytesSync(), jpeg);
      expect(filesUnder(downloads), isEmpty);
      expect(library.deleted, [_hex(offer.offer.sessionId)], reason: 'the session is deleted once the file is out');
      expect(filesUnder(store), isEmpty);
      expect(camera.stops, 1);
      expect(receiver.destroyed, isTrue);
    },
  );

  test('a text named .jpg and a settings .json land in Downloads as plain files, never in the album', () async {
    final settings = File('test/fixtures/settings_file/accounts_from_python.json').readAsBytesSync();
    for (final (name, bytes, seed) in [
      ('notes.jpg', Uint8List.fromList('Not a photo at all'.codeUnits), 2),
      ('immuch360-settings.json', settings, 3),
    ]) {
      receiver = FakeReceiver(store)
        ..offer = offerOf(name, bytes.length, seed: seed)
        ..content = bytes;
      library = FakeStore(receiver);
      final reception = session();
      await reception.start();
      await until(() => reception.phase == LightReceivePhase.offer, 'the offer of $name');
      await reception.receive();
      receiver.complete = true;
      await until(() => reception.phase == LightReceivePhase.landed, 'the landing of $name');
      expect(reception.landedType!.isMedia, isFalse, reason: name);
      expect(File(p.join(downloads.path, name)).readAsBytesSync(), bytes, reason: name);
      expect(filesUnder(album), isEmpty, reason: name);
      await reception.close();
    }
  });

  test(
    'the free space is checked first: one byte under lightReceiveDiskNeeded refuses, exactly enough receives',
    () async {
      const size = 100 * _mib;
      expect(lightReceiveDiskNeeded(size), 314 * _mib, reason: '2.5 times the size and 64 MiB');
      receiver.offer = offerOf('film.mp4', size);
      free = lightReceiveDiskNeeded(size) - 1;
      final reception = session();
      await reception.start();
      await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
      expect(reception.offer!.block, LightOfferBlock.noSpace);
      expect(reception.offer!.needed, 314 * _mib);
      expect(reception.offer!.free, 314 * _mib - 1);
      expect(reception.offer!.canReceive, isFalse);
      await reception.receive();
      expect(receiver.confirmed, isNull, reason: 'no consent without the room');
      expect(reception.phase, LightReceivePhase.offer);
      await reception.close();

      free = lightReceiveDiskNeeded(size);
      receiver = FakeReceiver(store)..offer = offerOf('film.mp4', size);
      library = FakeStore(receiver);
      final again = session();
      await again.start();
      await until(() => again.phase == LightReceivePhase.offer, 'the offer');
      expect(again.offer!.block, isNull);
      await again.receive();
      expect(receiver.confirmed, isNotNull, reason: 'exactly the room needed is enough');
    },
  );

  test('the free space is read again at Receive: room gone meanwhile refuses', () async {
    receiver.offer = offerOf('film.mp4', 10 * _mib);
    final reception = session();
    await reception.start();
    await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
    expect(reception.offer!.canReceive, isTrue);
    free = 10 * _mib;
    await reception.receive();
    expect(receiver.confirmed, isNull);
    expect(reception.offer!.block, LightOfferBlock.noSpace);
  });

  test('an offer over 100 MiB is refused, whatever the free space', () async {
    receiver.offer = offerOf('big.mov', lightReceiveMaxFileSize + 1);
    final reception = session();
    await reception.start();
    await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
    expect(reception.offer!.block, LightOfferBlock.tooLarge);
    await reception.receive();
    expect(receiver.confirmed, isNull);
    expect(lightOfferBlockOf(lightReceiveMaxFileSize, null), isNull, reason: '100 MiB itself is received');
  });

  test('a program is said as such on the offer, and still received by hand', () async {
    receiver.offer = offerOf('setup.exe', 1000);
    final reception = session();
    await reception.start();
    await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
    expect(reception.offer!.executable, isTrue);
    expect(reception.offer!.canReceive, isTrue);
  });

  test('a resumable offer says how far the interrupted reception went', () async {
    receiver.offer = offerOf('photo.jpg', 1000, seed: 9, resumable: true);
    library.stored = [
      LightStoredSession(
        id: _id(9),
        name: 'photo.jpg',
        fileSize: 1000,
        verifiedBytes: 430,
        finalized: false,
        modified: now.subtract(const Duration(hours: 2)),
      ),
    ];
    final reception = session();
    await reception.start();
    await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
    expect(reception.offer!.resumable, isTrue);
    expect(reception.offer!.resumedBytes, 430);
    expect(library.deleted, isEmpty);
  });

  test('sessions older than 7 days are deleted when a reception starts, the others kept', () async {
    LightStoredSession stored(int seed, Duration age) => LightStoredSession(
      id: _id(seed),
      name: 'f$seed',
      fileSize: 10,
      verifiedBytes: 1,
      finalized: false,
      modified: now.subtract(age),
    );
    library.stored = [
      stored(1, const Duration(days: 8)),
      stored(2, const Duration(days: 6, hours: 23)),
      stored(3, const Duration(days: 30)),
      LightStoredSession(id: _id(4), name: 'f4', fileSize: 10, verifiedBytes: 1, finalized: false),
    ];
    final reception = session();
    await reception.start();
    expect(library.deleted, [_hex(_id(1)), _hex(_id(3))]);
  });

  test('the listing of the library is read: ids, sizes, progress and dates', () {
    final sessions = LightStoredSession.listOf({
      'abi': 196608,
      'store_open': false,
      'sessions': [
        {
          'manifest_id': _hex(_id(5)),
          'safe_name': 'photo.jpg',
          'file_size': 1000,
          'verified_bytes': 250,
          'finalized': false,
          'last_modified_unix_ms': 1766239200000,
        },
        {'manifest_id': 'not hex', 'safe_name': 'x'},
      ],
    });
    expect(sessions, hasLength(1));
    expect(sessions.single.id, _id(5));
    expect(sessions.single.verifiedBytes, 250);
    expect(sessions.single.modified, DateTime.fromMillisecondsSinceEpoch(1766239200000, isUtc: true));
    expect(LightStoredSession.listOf(null), isEmpty);
  });

  test('Refuse hides the offer for this reception: the camera goes on looking', () async {
    receiver.offer = offerOf('stranger.zip', 1000);
    final reception = session();
    await reception.start();
    await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
    reception.refuse();
    expect(reception.phase, LightReceivePhase.searching);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(reception.phase, LightReceivePhase.searching, reason: 'the same offer is not shown again');
    expect(receiver.confirmed, isNull);
  });

  test('the hints after 15 s with nothing read; the warm line from the thermal status; the slow camera', () async {
    camera
      ..thermal = 2
      ..slow = true;
    final reception = session();
    await reception.start();
    expect(reception.cameraStart!.slow, isTrue);
    await until(() => reception.warm, 'the warm line');
    expect(reception.showHints, isFalse);
    now = now.add(const Duration(seconds: 15));
    await until(() => reception.showHints, 'the hints');
    receiver.symbols = 3;
    await until(() => !reception.showHints, 'the hints gone once something is read');
  });

  test('no warm line where the system does not say (Android before 10) or the phone is cool', () async {
    for (final thermal in [-1, 0, 1]) {
      camera.thermal = thermal;
      final reception = session();
      await reception.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(reception.warm, isFalse, reason: 'thermal $thermal');
      await reception.close();
    }
  });

  test('a file that does not pass its check fails; a refused landing keeps the session for later', () async {
    receiver
      ..offer = offerOf('photo.jpg', 4)
      ..content = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])
      ..passes = false;
    final reception = session();
    await reception.start();
    await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
    await reception.receive();
    receiver.complete = true;
    await until(() => reception.phase == LightReceivePhase.failed, 'the failure');
    expect(reception.failure, LightReceiveFailure.notVerified);
    expect(filesUnder(album), isEmpty);
    await reception.close();

    receiver = FakeReceiver(store)
      ..offer = offerOf('photo.jpg', 4, seed: 7)
      ..content = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]);
    library = FakeStore(receiver);
    final refused = session(landing: RefusingLanding());
    await refused.start();
    await until(() => refused.phase == LightReceivePhase.offer, 'the offer');
    await refused.receive();
    receiver.complete = true;
    await until(() => refused.phase == LightReceivePhase.failed, 'the refused landing');
    expect(refused.failure, LightReceiveFailure.landingRefused);
    expect(library.deleted, isEmpty, reason: 'the checked file stays in the store');
  });

  test('the camera permission refused, or no camera: nothing is opened or the receiver is closed again', () async {
    camera
      ..permission = false
      ..grant = false;
    final denied = session();
    await denied.start();
    expect(denied.phase, LightReceivePhase.permissionDenied);
    expect(library.opened, 0);

    camera
      ..permission = true
      ..status = LightCameraStatus.noCamera;
    final none = session();
    await none.start();
    expect(none.phase, LightReceivePhase.noCamera);
    expect(receiver.destroyed, isTrue);

    camera.status = LightCameraStatus.busy;
    final busy = session();
    await busy.start();
    expect(busy.phase, LightReceivePhase.cameraFailed);
    expect(busy.cameraStatus, LightCameraStatus.busy);
  });

  test('closing stops the camera and closes the receiver: an unfinished reception resumes next time', () async {
    receiver.offer = offerOf('photo.jpg', 1000);
    final reception = session();
    await reception.start();
    await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
    await reception.receive();
    await reception.close();
    expect(camera.stops, 1);
    expect(receiver.destroyed, isTrue);
    expect(library.deleted, isEmpty);
    unawaited(reception.close());
  });

  test('the page left while the camera opens: the camera that opens afterwards is stopped at once', () async {
    final opening = Completer<void>();
    camera.opening = opening;
    final reception = session();
    final starting = reception.start();
    await until(() => camera.startedWith != null, 'the camera asked to start');
    // The user goes back while Camera2 opens
    await reception.close();
    expect(receiver.destroyed, isTrue);
    expect(camera.stops, 0);
    opening.complete();
    await starting;
    expect(camera.stops, 1, reason: 'a camera that answers after the page is gone is stopped');
    expect(reception.phase, isNot(LightReceivePhase.searching));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(camera.stops, 1);
  });

  test('two quick taps on Receive confirm the offer once', () async {
    receiver.offer = offerOf('photo.jpg', 1000);
    final reception = session();
    await reception.start();
    await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
    await Future.wait([reception.receive(), reception.receive()]);
    expect(receiver.confirms, 1);
    expect(reception.phase, LightReceivePhase.receiving);
  });

  /// A reception whose free space answers only once [held] completes, when the test sets it
  LightReceiveSession heldSpace(Completer<void>? Function() held) {
    final made = LightReceiveSession(
      store: library,
      camera: camera,
      landing: LightFolderLanding(mediaFolder: album, fileFolder: downloads),
      storeRoot: store.path,
      freeBytes: (_) async {
        await held()?.future;
        return free;
      },
      now: () => now,
      tick: const Duration(milliseconds: 1),
    );
    addTearDown(made.close);
    return made;
  }

  test('the page closed while Receive reads the free space: nothing is confirmed', () async {
    receiver.offer = offerOf('photo.jpg', 1000);
    Completer<void>? held;
    final reception = heldSpace(() => held);
    await reception.start();
    await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
    final gate = Completer<void>();
    held = gate;
    final receiving = reception.receive();
    await reception.close();
    gate.complete();
    await receiving;
    expect(receiver.confirms, 0);
  });

  test('Refuse while Receive reads the free space: nothing is confirmed, the camera goes on looking', () async {
    receiver.offer = offerOf('photo.jpg', 1000);
    Completer<void>? held;
    final reception = heldSpace(() => held);
    await reception.start();
    await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
    final gate = Completer<void>();
    held = gate;
    final receiving = reception.receive();
    reception.refuse();
    gate.complete();
    await receiving;
    expect(receiver.confirms, 0);
    expect(reception.phase, LightReceivePhase.searching);
  });

  test('the offer gone from the library while Receive reads the free space: nothing is confirmed for it', () async {
    receiver.offer = offerOf('photo.jpg', 1000);
    Completer<void>? held;
    final reception = heldSpace(() => held);
    await reception.start();
    await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
    final gate = Completer<void>();
    held = gate;
    final receiving = reception.receive();
    // The sender stopped: the library drops its offer by itself
    receiver.offer = null;
    gate.complete();
    await receiving;
    expect(receiver.confirms, 0, reason: 'never a consent for an offer the library no longer holds');
    expect(reception.phase, LightReceivePhase.searching);
    expect(reception.offer, isNull);
  });

  test('the page opened again while the camera still stops: the camera starts once the stop has ended', () async {
    final first = session();
    await first.start();
    expect(first.phase, LightReceivePhase.searching);
    final closing = Completer<void>();
    camera.closing = closing;
    // Back, as the page's dispose does (not awaited), then the page opened again at once
    unawaited(first.close());
    final again = session();
    final starting = again.start();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(again.phase, LightReceivePhase.starting, reason: 'the start waits for the stop in progress');
    closing.complete();
    await starting;
    expect(again.cameraStatus, LightCameraStatus.started);
    expect(again.phase, LightReceivePhase.searching);
  });

  test('a stop that does not end: the start goes on after about 4 s, and a camera still held says so', () async {
    final first = session();
    await first.start();
    camera.closing = Completer<void>();
    unawaited(first.close());
    final again = session();
    final watch = Stopwatch()..start();
    await again.start();
    expect(watch.elapsed, greaterThanOrEqualTo(const Duration(seconds: 3)));
    expect(watch.elapsed, lessThan(const Duration(seconds: 8)));
    expect(again.cameraStatus, LightCameraStatus.busy);
    expect(again.phase, LightReceivePhase.cameraFailed);
  });

  /// The looks at the library stop: no timer runs
  Future<void> expectNoLooks(String reason) async {
    final before = receiver.looks;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(receiver.looks, before, reason: reason);
  }

  test(
    'the camera lost while it looks for a signal: said with Retry, the camera and the timer stop, Retry films again',
    () async {
      final reception = session();
      await reception.start();
      expect(reception.phase, LightReceivePhase.searching);
      // Another app takes the camera (Camera2's onDisconnected)
      camera.lostStatus = LightCameraStatus.busy;
      await until(() => reception.phase == LightReceivePhase.cameraFailed, 'the loss told');
      expect(reception.cameraStatus, LightCameraStatus.busy);
      expect(reception.canRetry, isTrue);
      expect(camera.stops, 1, reason: 'the camera released, so that the next start is not busy');
      expect(receiver.destroyed, isFalse, reason: 'the receiver is kept');
      await expectNoLooks('no timer while the camera is lost');
      await reception.retry();
      expect(camera.starts, 2);
      expect(camera.startedWith, receiver.handle);
      expect(reception.phase, LightReceivePhase.searching);
      receiver.offer = offerOf('photo.jpg', 1000);
      await until(() => reception.phase == LightReceivePhase.offer, 'the offer after Retry');
    },
  );

  test(
    'the camera lost during a reception: what was checked is kept, and the reception goes on once it films again',
    () async {
      final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(5000, 7)]);
      receiver
        ..offer = offerOf('holiday.jpg', jpeg.length)
        ..content = jpeg;
      final reception = session();
      await reception.start();
      await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
      await reception.receive();
      receiver.verified = 2500;
      await until(() => reception.progress?.verifiedBytes == 2500, 'chunks checked');
      // The camera service fails (Camera2's onError)
      camera.lostStatus = LightCameraStatus.failed;
      await until(() => reception.phase == LightReceivePhase.cameraFailed, 'the loss told');
      expect(camera.stops, 1);
      expect(receiver.destroyed, isFalse);
      expect(reception.offer!.name, 'holiday.jpg');
      expect(reception.progress!.verifiedBytes, 2500, reason: 'what the receiver checked stays');
      await reception.retry();
      expect(reception.phase, LightReceivePhase.receiving, reason: 'no new consent asked: the reception resumes');
      expect(receiver.confirms, 1);
      receiver
        ..verified = jpeg.length
        ..complete = true;
      await until(() => reception.phase == LightReceivePhase.landed, 'the landing');
      expect(File(p.join(album.path, 'holiday.jpg')).readAsBytesSync(), jpeg);
    },
  );

  test(
    'the app in the background: the camera and the timer stop; back in the foreground, it films again by itself, once',
    () async {
      final reception = session();
      await reception.start();
      await reception.pause();
      expect(camera.stops, 1, reason: 'no camera held in the background');
      await expectNoLooks('no timer in the background');
      // Android cut the camera meanwhile, or not: either way it starts again
      await reception.resume();
      expect(camera.starts, 2, reason: 'started again without a tap');
      expect(reception.phase, LightReceivePhase.searching);
      await reception.resume();
      expect(camera.starts, 2, reason: 'once');
      receiver.offer = offerOf('photo.jpg', 1000);
      await until(() => reception.phase == LightReceivePhase.offer, 'the offer once back');
    },
  );

  test('the app in the background during a reception: back in the foreground, the reception goes on', () async {
    receiver.offer = offerOf('photo.jpg', 1000);
    final reception = session();
    await reception.start();
    await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
    await reception.receive();
    receiver.verified = 500;
    await until(() => reception.progress?.verifiedBytes == 500, 'chunks checked');
    await reception.pause();
    expect(receiver.destroyed, isFalse);
    await reception.resume();
    expect(reception.phase, LightReceivePhase.receiving);
    expect(receiver.confirms, 1);
    expect(reception.progress!.verifiedBytes, 500);
  });

  test('the camera lost just before the app went to the background: it starts again when the app comes back', () async {
    final reception = session();
    await reception.start();
    camera.lostStatus = LightCameraStatus.busy;
    await until(() => reception.phase == LightReceivePhase.cameraFailed, 'the loss told');
    await reception.pause();
    await reception.resume();
    expect(camera.starts, 2);
    expect(reception.phase, LightReceivePhase.searching);
  });

  test('back in the foreground, the camera does not start: the line with Retry, and no second try by itself', () async {
    final reception = session();
    await reception.start();
    await reception.pause();
    camera.status = LightCameraStatus.busy;
    await reception.resume();
    expect(camera.starts, 2);
    expect(reception.phase, LightReceivePhase.cameraFailed);
    expect(reception.cameraStatus, LightCameraStatus.busy);
    expect(reception.canRetry, isTrue);
    await expectNoLooks('no timer while the camera does not film');
    expect(camera.starts, 2, reason: 'one start by itself, then the user decides');
    camera.status = LightCameraStatus.started;
    await reception.retry();
    expect(reception.phase, LightReceivePhase.searching);
  });

  test(
    'the app sent to the background while the camera opens: the camera that opens is stopped, and starts at the return',
    () async {
      final opening = Completer<void>();
      camera.opening = opening;
      final reception = session();
      final starting = reception.start();
      await until(() => camera.startedWith != null, 'the camera asked to start');
      await reception.pause();
      opening.complete();
      await starting;
      expect(camera.stops, 1, reason: 'no camera held in the background');
      await expectNoLooks('no timer in the background');
      camera.opening = null;
      await reception.resume();
      expect(camera.starts, 2);
      expect(reception.phase, LightReceivePhase.searching);
    },
  );

  test(
    'the app sent to the background while the camera opens, back while its stop still runs: the camera films again',
    () async {
      final opening = Completer<void>();
      camera.opening = opening;
      final reception = session();
      final starting = reception.start();
      await until(() => camera.startedWith != null, 'the camera asked to start');
      await reception.pause();
      final closing = Completer<void>();
      camera.closing = closing;
      opening.complete();
      await until(() => camera.stops == 1, 'the camera that opened in the background is being stopped');
      // Back in the foreground while Kotlin still stops it
      final resuming = reception.resume();
      closing.complete();
      await resuming;
      await starting;
      await until(() => reception.phase != LightReceivePhase.starting, 'the page leaves starting');
      expect(reception.phase, LightReceivePhase.searching);
      expect(camera.starts, 2);
    },
  );
}
