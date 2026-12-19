// The light transfer's receiving core through dart:ffi, on the computer that runs the tests: VORQALUX's send_states
// example, built at the pin, writes the states of a 20 KiB file, a 1 MiB file and a sealed settings file (the fixture
// of the settings tests) as PGM images, which the test hands to a LightReceiver as camera frames 50 ms apart (one at a
// time: the next once the receiver has taken the one before in), gives the consent and finalizes: the file comes out
// with the SHA-256 of the source. Again with one state in ten dropped (more laps of the carousel, as a sender loops),
// and with each state scaled to 0.7 and blurred, whose outcome is printed as a regression signal, never a failure.
// Nothing of a file is in the store before the consent; a file above the maximum size is never offered. The receiver's
// snapshot is read after every frame, while the library changes it. A clean case is rebuilt in one lap: a second lap on
// states that all came means states were lost. Each reception prints its progress after each lap with the receiver's
// drop counters, and each states folder its digest (the same bytes at every run: the sources come from a fixed seed
// and send_states uses a fixed first counter). With IMMUCH360_LIGHT_STATES_KEEP set (the CI), the states and the
// receiver's snapshot after each lap are written under that folder and stay there when a reception test does not
// reach its end.
//
// It needs the library, built by the package's hook when the light transfer is on, and the example:
//
//   light_link: true under hooks: of pubspec.yaml
//   cargo build --release -p vorqalux-tx --example send_states (in packages/immuch_vorqalux/third_party/vorqalux,
//     CARGO_TARGET_DIR outside it)
//   IMMUCH360_VQ_SEND_STATES=<target>/release/examples/send_states \
//     flutter test test/light_link/light_link_states_test.dart --dart-define=IMMUCH360_LIGHT_LINK=true
//
// Without them the tests are skipped with the reason, unless IMMUCH360_REQUIRE_LIGHT_LINK is 1 (the CI jobs that build
// the library), where a missing piece fails.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_file_crypto.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';

const _submodule = 'packages/immuch_vorqalux/third_party/vorqalux';
const _settingsFixture = 'test/fixtures/settings_file/accounts_from_python.json';

/// A PGM state: its size and its luminance, one byte a pixel
typedef _State = ({int width, int height, Uint8List luma});

_State _readPgm(File file) {
  final bytes = file.readAsBytesSync();
  final fields = <String>[];
  var at = 0;
  while (fields.length < 4) {
    while (at < bytes.length && _isSpace(bytes[at])) {
      at++;
    }
    final start = at;
    while (at < bytes.length && !_isSpace(bytes[at])) {
      at++;
    }
    fields.add(String.fromCharCodes(bytes.sublist(start, at)));
  }
  expect(fields[0], 'P5', reason: file.path);
  final width = int.parse(fields[1]);
  final height = int.parse(fields[2]);
  return (width: width, height: height, luma: Uint8List.sublistView(bytes, at + 1, at + 1 + width * height));
}

bool _isSpace(int byte) => byte == 0x20 || byte == 0x0a || byte == 0x0d || byte == 0x09;

/// [state] scaled by [factor] (bilinear), then blurred by a 3 x 3 box: a camera's softer, smaller picture
_State _scaledAndBlurred(_State state, double factor) {
  final width = (state.width * factor).round();
  final height = (state.height * factor).round();
  final scaled = Uint8List(width * height);
  for (var y = 0; y < height; y++) {
    final sy = (y + 0.5) / factor - 0.5;
    final y0 = sy.floor().clamp(0, state.height - 1);
    final y1 = (y0 + 1).clamp(0, state.height - 1);
    final fy = (sy - y0).clamp(0.0, 1.0);
    for (var x = 0; x < width; x++) {
      final sx = (x + 0.5) / factor - 0.5;
      final x0 = sx.floor().clamp(0, state.width - 1);
      final x1 = (x0 + 1).clamp(0, state.width - 1);
      final fx = (sx - x0).clamp(0.0, 1.0);
      final top = state.luma[y0 * state.width + x0] * (1 - fx) + state.luma[y0 * state.width + x1] * fx;
      final bottom = state.luma[y1 * state.width + x0] * (1 - fx) + state.luma[y1 * state.width + x1] * fx;
      scaled[y * width + x] = (top * (1 - fy) + bottom * fy).round();
    }
  }
  final blurred = Uint8List(width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      var sum = 0;
      var count = 0;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          final yy = y + dy;
          final xx = x + dx;
          if (yy >= 0 && yy < height && xx >= 0 && xx < width) {
            sum += scaled[yy * width + xx];
            count++;
          }
        }
      }
      blurred[y * width + x] = sum ~/ count;
    }
  }
  return (width: width, height: height, luma: blurred);
}

/// Every file under [folder], with its size
Map<String, int> _filesUnder(Directory folder) => {
  for (final entity in folder.listSync(recursive: true))
    if (entity is File) entity.path.substring(folder.path.length): entity.lengthSync(),
};

/// The digest of a states folder of sorted [files]: the SHA-256 of each file's name and SHA-256, first 16 digits
String _statesDigest(List<File> files) {
  final listing = StringBuffer();
  for (final file in files) {
    listing.write('${file.uri.pathSegments.last}:${sha256.convert(file.readAsBytesSync())}\n');
  }
  return sha256.convert(utf8.encode(listing.toString())).toString().substring(0, 16);
}

/// The receiver's drop counters in [snapshot] (its pipeline's counters, refreshed about once a second)
String _dropCounters(Map<String, Object?> snapshot) {
  final pipeline = snapshot['pipeline'];
  final counters = pipeline is Map ? pipeline['counters'] : null;
  if (pipeline is! Map || counters is! Map) {
    return 'no counters';
  }
  return 'evicted ${counters['evicted_predicted_covered']}, refused ${counters['refused_queue_full']}, abandoned by '
      'an epoch ${counters['abandoned_epoch']}, lost ${counters['states_lost']}, never seen '
      '${counters['states_never_seen']} (counters ${pipeline['stats_age_ms']} ms old)';
}

/// The folder the CI gives for the states and the snapshots (IMMUCH360_LIGHT_STATES_KEEP), empty for none
final _keep = Platform.environment['IMMUCH360_LIGHT_STATES_KEEP'] ?? '';

/// The snapshots read after each frame a receiver is given (a live snapshot changes between the two calls of a read)
const _snapshotReads = 4;

/// Waits until [receiver] has processed every frame it accepted but the last one (it keeps the last frame of a state
/// until the next frame comes), for [limit] at most: one frame at a time, as a camera that holds each state for
/// several frames. Faster, the receiver's real time pipeline drops queued frames when its queue of 3 is full (rule (1)
/// of ff1/realtime.rs, which takes each state as seen by two consecutive frames), and a state of the lap is lost
Future<void> _settle(LightReceiver receiver, {Duration limit = const Duration(seconds: 2)}) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed < limit) {
    final progress = receiver.progress();
    if (progress.complete || progress.framesAccepted - progress.framesProcessed <= 1) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

/// What a reception did: the result, the laps it took, and whether the offer came
typedef _Outcome = ({LightResult result, int laps, LightOffer? offer, Uint8List? bytes});

/// Hands [states] to a receiver on [store] lap after lap (at most [maxLaps]), one in [dropEvery] left out of each lap
/// at another place each time, consents to the offer as soon as it comes ([onOffer] sees the store first), then finalizes
Future<_Outcome> _receive(
  List<_State> states,
  Directory store, {
  int dropEvery = 0,
  int maxLaps = 4,
  int maxFileSize = lightReceiveMaxFileSize,
  void Function(LightOffer offer)? onOffer,
}) async {
  final label = store.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty);
  final snapshots = <Map<String, Object?>>[];
  var queueFull = 0;
  final receiver = await LightReceiver.open(storeRoot: store.path, maxFileSize: maxFileSize);
  try {
    LightOffer? offer;
    var frame = 0;
    var laps = 0;
    while (laps < maxLaps && !receiver.progress().complete) {
      laps++;
      for (var i = 0; i < states.length; i++) {
        // One state in [dropEvery] missed at each lap, not the same ones: the sender's states repeat, a camera misses
        // others
        if (dropEvery > 0 && i % dropEvery == (dropEvery - 1 + laps - 1) % dropEvery) {
          continue;
        }
        final state = states[i];
        while (receiver.submitLuma(
              state.luma,
              width: state.width,
              height: state.height,
              timestampNs: frame * 50000000,
              frameNumber: frame,
            ) ==
            -9) {
          // VQ_E_QUEUE_FULL: the library's queue is full, the frame is offered again once it drains
          queueFull++;
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        frame++;
        // The snapshot is read while the library's threads change it, as a later lot shows it during a reception: it
        // may be shorter or longer between the two calls of each read, and always decodes
        for (var read = 0; read < _snapshotReads; read++) {
          expect(receiver.snapshot(), isA<Map<String, Object?>>(), reason: 'frame $frame, read $read');
        }
        if (offer == null) {
          offer = receiver.pendingOffer();
          if (offer != null) {
            onOffer?.call(offer);
            receiver.confirm(offer.sessionId);
          }
        }
        await _settle(receiver);
      }
      // The library's threads take the queue in before the next lap is decided: until every frame is processed, the
      // file is complete, or the count stands still for half a second (the receiver keeps the last frame until the
      // next one comes)
      var processed = -1;
      var still = 0;
      while (still < 25) {
        final progress = receiver.progress();
        if (progress.complete || progress.framesProcessed >= progress.framesAccepted) {
          break;
        }
        still = progress.framesProcessed == processed ? still + 1 : 0;
        processed = progress.framesProcessed;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final after = receiver.progress();
      final snapshot = receiver.snapshot();
      snapshots.add(snapshot);
      // ignore: avoid_print
      print(
        '$label, lap $laps: symbols ${after.symbolsUseful} of ${after.symbolsNeeded}, frames processed '
        '${after.framesProcessed}, accepted ${after.framesAccepted}, submitted ${after.framesSubmitted}, queue full '
        'answers $queueFull; ${_dropCounters(snapshot)}',
      );
    }
    final result = await receiver.finalize();
    snapshots.add(receiver.snapshot());
    // ignore: avoid_print
    print('$label: result ${result.status} after $laps laps');
    final path = receiver.finalPath();
    return (result: result, laps: laps, offer: offer, bytes: path == null ? null : File(path).readAsBytesSync());
  } finally {
    if (_keep.isNotEmpty) {
      File('${store.path}-snapshots.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(snapshots));
    }
    await receiver.destroy();
  }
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
  // The reception tests begun and not ended: their states and snapshots stay in IMMUCH360_LIGHT_STATES_KEEP
  var unfinished = 0;

  setUpAll(() async {
    if (skip != null) {
      return;
    }
    expect(missing, isEmpty, reason: 'IMMUCH360_REQUIRE_LIGHT_LINK is 1');
    final parent = _keep.isEmpty ? Directory.systemTemp : await Directory(_keep).create(recursive: true);
    work = await parent.createTemp('light_link_states_');
    final random = Random(20261217);
    sources['f20k.bin'] = Uint8List.fromList(List.generate(20 * 1024, (_) => random.nextInt(256)));
    sources['f1m.bin'] = Uint8List.fromList(List.generate(1024 * 1024, (_) => random.nextInt(256)));
    sources['settings.json'] = File(_settingsFixture).readAsBytesSync();
    for (final MapEntry(key: name, value: bytes) in sources.entries) {
      final file = File('${work.path}/$name')..writeAsBytesSync(bytes);
      final folder = '${work.path}/states-$name';
      final run = await Process.run(sendStates, [file.path, folder]);
      expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
      final files = Directory(folder).listSync().whereType<File>().toList()..sort((a, b) => a.path.compareTo(b.path));
      states[name] = [for (final file in files) _readPgm(file)];
      // ignore: avoid_print
      print('$name: ${states[name]!.length} states, digest ${_statesDigest(files)} (${run.stdout.toString().trim()})');
    }
  });

  tearDownAll(() {
    if (skip == null && (_keep.isEmpty || unfinished == 0)) {
      work.deleteSync(recursive: true);
    }
  });

  for (final name in ['f20k.bin', 'f1m.bin', 'settings.json']) {
    test(
      '$name: rebuilt from its states, SHA-256 equal',
      () async {
        unfinished++;
        final store = Directory('${work.path}/store-$name');
        Map<String, int>? beforeConsent;
        final outcome = await _receive(
          states[name]!,
          store,
          onOffer: (offer) {
            expect(offer.name, name);
            expect(offer.fileSize, sources[name]!.length);
            expect(offer.fileSha256, sha256.convert(sources[name]!).bytes);
            beforeConsent = _filesUnder(store);
          },
        );
        expect(outcome.offer, isNotNull);
        // Nothing of the offered file is on disk before the consent: no session folder, no part of the file
        expect(beforeConsent!.keys.where((path) => path.contains('sessions')), isEmpty, reason: '$beforeConsent');
        expect(outcome.result.passed, isTrue, reason: 'result ${outcome.result.status} after ${outcome.laps} laps');
        expect(outcome.bytes, sources[name]);
        expect(outcome.result.sha256, sha256.convert(sources[name]!).bytes);
        // ignore: avoid_print
        print('$name: rebuilt in ${outcome.laps} laps');
        // Every state of a clean lap came: one lap is enough, a second one means the receiver lost states
        expect(outcome.laps, 1, reason: 'a clean lap of $name was not enough');
        if (name == 'settings.json') {
          // The sealed settings file opens with its passphrase once received
          final content = await openSettingsFile(
            SettingsFile.parse(String.fromCharCodes(outcome.bytes!)),
            passphrase: 'café passphrase',
          );
          expect(content.server!.accessToken, 'token-from-python');
        }
        unfinished--;
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 5)),
    );

    test(
      '$name: rebuilt with one state in ten dropped',
      () async {
        unfinished++;
        // A state in ten left out of each lap: the first lap may lack states, the next laps bring others (at most 4)
        final outcome = await _receive(states[name]!, Directory('${work.path}/store-drop-$name'), dropEvery: 10);
        expect(outcome.result.passed, isTrue, reason: 'result ${outcome.result.status} after ${outcome.laps} laps');
        expect(outcome.bytes, sources[name]);
        // ignore: avoid_print
        print('$name, one state in ten dropped: rebuilt in ${outcome.laps} laps');
        unfinished--;
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }

  test(
    'a 20 KiB file whose states are scaled to 0.7 and blurred: the outcome is printed, a regression signal',
    () async {
      final soft = [for (final state in states['f20k.bin']!) _scaledAndBlurred(state, 0.7)];
      final outcome = await _receive(soft, Directory('${work.path}/store-soft'), maxLaps: 2);
      // ignore: avoid_print
      print(
        'signal, states at 0.7 and blurred: result ${outcome.result.status} '
        '(${outcome.result.passed ? 'rebuilt' : 'not rebuilt'}) after ${outcome.laps} laps, offer '
        '${outcome.offer == null ? 'never seen' : 'seen'}',
      );
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'a file above the maximum size is never offered, and nothing of it is stored',
    () async {
      final store = Directory('${work.path}/store-too-large');
      final outcome = await _receive(states['f20k.bin']!, store, maxLaps: 2, maxFileSize: 10 * 1024);
      expect(outcome.offer, isNull);
      expect(outcome.result.passed, isFalse);
      expect(outcome.bytes, isNull);
      expect(_filesUnder(store).keys.where((path) => path.contains('sessions')), isEmpty);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'a library that is not there or has another ABI: no receiver opens, an UnsupportedError, nothing in the store',
    () async {
      for (final status in [LightLinkStatus.notLoaded, LightLinkStatus.abiMismatch]) {
        final store = Directory('${work.path}/store-${status.name}');
        await expectLater(
          LightReceiver.open(storeRoot: store.path, status: () => status),
          throwsA(isA<UnsupportedError>().having((error) => error.message, 'message', contains(status.name))),
        );
        expect(store.existsSync(), isFalse);
      }
    },
    skip: skip,
  );

  test('the sources of VORQALUX are as the pin has them after the builds', () {
    final status = Process.runSync('git', ['-C', _submodule, 'status', '--porcelain']);
    expect(status.exitCode, 0, reason: '${status.stderr}');
    expect('${status.stdout}'.trim(), isEmpty);
  }, skip: skip);
}
