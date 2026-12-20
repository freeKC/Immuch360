// A reception by light with VORQALUX's library on the computer that runs the tests (lot VQ3-ANDROID-RX): the session
// of the receive page with the real receiver, fed the states that VORQALUX's send_states example writes at the pin, as
// a camera gives them (each state held over two frames, 50 ms apart, the next frame once the receiver took the one
// before in, see states-not-rebuilt.md of lot VQ2). Before Receive, nothing of the file is on disk (the store holds no
// session, the landing folders are empty); after it, the file lands by its content with the SHA-256 of the source: a
// JPEG named .txt in the album folder as .jpg, a text named .jpg and a settings .json in the files folder; the same name
// twice gets a free name; the session is deleted from the store.
//
// It needs the library and the example, as test/light_link/light_link_states_test.dart:
//
//   light_link: true under hooks: of pubspec.yaml
//   IMMUCH360_VQ_SEND_STATES=<target>/release/examples/send_states \
//     flutter test test/light_receive/light_receive_states_test.dart --dart-define=IMMUCH360_LIGHT_LINK=true
//
// Without them the tests are skipped with the reason, unless IMMUCH360_REQUIRE_LIGHT_LINK is 1.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_session.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';
import 'package:path/path.dart' as p;

const _settingsFixture = 'test/fixtures/settings_file/accounts_from_python.json';

typedef _State = ({int width, int height, Uint8List luma});

_State _readPgm(File file) {
  final bytes = file.readAsBytesSync();
  final fields = <String>[];
  var at = 0;
  bool space(int byte) => byte == 0x20 || byte == 0x0a || byte == 0x0d || byte == 0x09;
  while (fields.length < 4) {
    while (at < bytes.length && space(bytes[at])) {
      at++;
    }
    final start = at;
    while (at < bytes.length && !space(bytes[at])) {
      at++;
    }
    fields.add(String.fromCharCodes(bytes.sublist(start, at)));
  }
  final width = int.parse(fields[1]);
  final height = int.parse(fields[2]);
  return (width: width, height: height, luma: Uint8List.sublistView(bytes, at + 1, at + 1 + width * height));
}

/// The library's store, keeping the receiver it opened for the camera of the test
class _Library implements LightReceiveStore {
  LightReceiver? receiver;
  final _real = const LibraryLightReceiveStore();

  @override
  Future<LightReceiverPort> open(String storeRoot) async {
    final port = await _real.open(storeRoot) as LibraryLightReceiver;
    receiver = port.receiver;
    return port;
  }

  @override
  Future<List<LightStoredSession>> sessions(String storeRoot) => _real.sessions(storeRoot);

  @override
  Future<void> deleteSession(String storeRoot, Uint8List sessionId) => _real.deleteSession(storeRoot, sessionId);
}

/// A camera that shows the states of a sender's carousel, lap after lap, until stopped: each state over two frames
/// 50 ms apart on the frame clock, the next frame once the receiver took the one before in
class _StatesCamera extends LightCameraApi {
  _StatesCamera(this.library, this.states);

  final _Library library;
  final List<_State> states;
  bool _stop = false;
  Future<void>? _feeding;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<LightCameraStart> start(int handle) async {
    _stop = false;
    _feeding = _feed();
    return LightCameraStart(
      status: LightCameraStatus.started,
      textureId: null,
      width: states.first.width,
      height: states.first.height,
      fps: 20,
      previewWidth: 0,
      previewHeight: 0,
      sensorOrientation: 0,
      slow: false,
      manualExposure: true,
    );
  }

  Future<void> _feed() async {
    var frame = 0;
    while (!_stop) {
      for (final state in states) {
        for (var hold = 0; hold < 2 && !_stop; hold++) {
          final receiver = library.receiver;
          if (receiver == null) {
            return;
          }
          try {
            receiver.submitLuma(
              state.luma,
              width: state.width,
              height: state.height,
              timestampNs: frame * 50000000,
              frameNumber: frame,
            );
          } on StateError {
            return;
          }
          frame++;
          final watch = Stopwatch()..start();
          while (!_stop && watch.elapsed < const Duration(seconds: 2)) {
            final progress = receiver.progress();
            if (progress.complete || progress.framesAccepted - progress.framesProcessed <= 1) {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 2));
          }
          await Future<void>.delayed(Duration.zero);
        }
        if (_stop) {
          return;
        }
      }
    }
  }

  @override
  Future<void> stop() async {
    _stop = true;
    await _feeding;
  }

  @override
  Future<LightCameraStatus?> lost() async => null;

  @override
  Future<int> thermalStatus() async => -1;
}

void main() {
  final sendStates = Platform.environment['IMMUCH360_VQ_SEND_STATES'] ?? '';
  final required = Platform.environment['IMMUCH360_REQUIRE_LIGHT_LINK'] == '1';
  final missing = <String>[
    if (!lightLinkBuilt) 'built without --dart-define=IMMUCH360_LIGHT_LINK=true',
    if (lightLinkBuilt && lightLinkStatus() != LightLinkStatus.available)
      'the library is ${lightLinkStatus().name} (light_link: true under hooks: of pubspec.yaml builds it)',
    if (sendStates.isEmpty || !File(sendStates).existsSync()) 'no send_states example (IMMUCH360_VQ_SEND_STATES)',
  ];
  final skip = missing.isEmpty || required ? null : missing.join('; ');

  late Directory work;
  final sources = <String, Uint8List>{};
  final states = <String, List<_State>>{};

  setUpAll(() async {
    if (skip != null) {
      return;
    }
    expect(missing, isEmpty, reason: 'IMMUCH360_REQUIRE_LIGHT_LINK is 1');
    work = await Directory.systemTemp.createTemp('light_receive_states_');
    final random = Random(20261220);
    // A JPEG by its first bytes, under a name that says text; a text under a name that says JPEG; a settings file
    sources['holiday.txt'] = Uint8List.fromList([
      0xFF,
      0xD8,
      0xFF,
      0xE0,
      0x00,
      0x10,
      ...'JFIF'.codeUnits,
      ...List.generate(20 * 1024, (_) => random.nextInt(256)),
    ]);
    sources['notes.jpg'] = Uint8List.fromList(List.generate(8 * 1024, (i) => 0x61 + i % 26));
    sources['immuch360-settings.json'] = File(_settingsFixture).readAsBytesSync();
    for (final MapEntry(key: name, value: bytes) in sources.entries) {
      final file = File(p.join(work.path, 'sources', name))
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      final folder = p.join(work.path, 'states-$name');
      final run = await Process.run(sendStates, [file.path, folder]);
      expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
      final files = Directory(folder).listSync().whereType<File>().toList()..sort((a, b) => a.path.compareTo(b.path));
      states[name] = [for (final file in files) _readPgm(file)];
      // ignore: avoid_print
      print('$name: ${states[name]!.length} states');
    }
  });

  tearDownAll(() {
    if (skip == null) {
      work.deleteSync(recursive: true);
    }
  });

  /// Every file under [folder], none when it does not exist
  List<String> filesUnder(Directory folder) =>
      folder.existsSync() ? folder.listSync(recursive: true).whereType<File>().map((file) => file.path).toList() : [];

  Future<void> until(bool Function() condition, String what, {Duration limit = const Duration(seconds: 90)}) async {
    final watch = Stopwatch()..start();
    while (!condition() && watch.elapsed < limit) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(condition(), isTrue, reason: 'waited ${watch.elapsed} for $what');
  }

  /// One reception of [name] into [album] and [files]
  Future<LightReceiveSession> receive(String name, Directory store, Directory album, Directory files) async {
    final library = _Library();
    final reception = LightReceiveSession(
      store: library,
      camera: _StatesCamera(library, states[name]!),
      landing: LightFolderLanding(mediaFolder: album, fileFolder: files),
      storeRoot: store.path,
      freeBytes: (_) async => null,
      tick: const Duration(milliseconds: 20),
    );
    addTearDown(reception.close);
    await reception.start();
    return reception;
  }

  for (final (name, media, landedAs) in [
    ('holiday.txt', true, 'holiday.jpg'),
    ('notes.jpg', false, 'notes.jpg'),
    ('immuch360-settings.json', false, 'immuch360-settings.json'),
  ]) {
    test(
      '$name: nothing on disk before Receive, then it lands by its content with the SHA-256 of the source',
      () async {
        final store = Directory(p.join(work.path, 'store-$name'));
        final album = Directory(p.join(work.path, 'album-$name'));
        final files = Directory(p.join(work.path, 'files-$name'));
        final reception = await receive(name, store, album, files);
        expect(reception.phase, LightReceivePhase.searching);
        await until(() => reception.phase == LightReceivePhase.offer, 'the offer of $name');
        expect(reception.offer!.name, name);
        expect(reception.offer!.size, sources[name]!.length);
        expect(reception.offer!.offer.fileSha256, sha256.convert(sources[name]!).bytes);
        // The offer waits: no session in the store, nothing landed, for as long as the user has not said Receive
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(filesUnder(store).where((path) => path.contains('${p.separator}sessions${p.separator}')), isEmpty);
        expect(filesUnder(album), isEmpty);
        expect(filesUnder(files), isEmpty);
        expect(((await LightReceiver.sessions(store.path))! as Map)['sessions'], isEmpty);

        await reception.receive();
        await until(
          () => reception.phase == LightReceivePhase.landed || reception.phase == LightReceivePhase.failed,
          'the end of $name',
        );
        expect(reception.phase, LightReceivePhase.landed, reason: '${reception.failure}');
        expect(reception.landed!.name, landedAs);
        expect(reception.landedType!.isMedia, media);
        final landed = File(p.join((media ? album : files).path, landedAs));
        expect(sha256.convert(landed.readAsBytesSync()), sha256.convert(sources[name]!));
        expect(filesUnder(media ? files : album), isEmpty);
        expect(
          ((await LightReceiver.sessions(store.path))! as Map)['sessions'],
          isEmpty,
          reason: 'the session is deleted',
        );
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 4)),
    );
  }

  test(
    'the same file twice: the second gets a free name, the first is untouched',
    () async {
      final store = Directory(p.join(work.path, 'store-twice'));
      final album = Directory(p.join(work.path, 'album-twice'));
      final files = Directory(p.join(work.path, 'files-twice'));
      for (final expected in ['holiday.jpg', 'holiday (1).jpg']) {
        final reception = await receive('holiday.txt', store, album, files);
        await until(() => reception.phase == LightReceivePhase.offer, 'the offer');
        await reception.receive();
        await until(() => reception.phase == LightReceivePhase.landed, 'the landing of $expected');
        expect(reception.landed!.name, expected);
        await reception.close();
      }
      for (final name in ['holiday.jpg', 'holiday (1).jpg']) {
        expect(File(p.join(album.path, name)).readAsBytesSync(), sources['holiday.txt'], reason: name);
      }
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
