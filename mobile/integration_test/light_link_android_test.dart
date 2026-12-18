// The first proof of the light transfer's receiving core on Android (lot VQ2): the library Dart opens through dart:ffi
// and the one Kotlin loads with System.loadLibrary are one instance, so a receiver Dart opened takes the frames Kotlin
// hands it by its handle through com.vorqalux.sdk.internal.RxNative.nativeSubmitFrame, from a direct ByteBuffer, as
// the camera thread of a later lot will; the file is rebuilt and its SHA-256 is the source's. On an emulator only (never
// on a device of the owner), in a debug build with the light transfer on (light_link: true under hooks: of
// pubspec.yaml). The states come from the host: a folder <case>/ of PGM states written by VORQALUX's send_states example
// at the pin and the file <case>.bin they carry, for each case, served over HTTP on the host's loopback, which the
// emulator reaches at 10.0.2.2:
//
//   python3 -m http.server 8971 --bind 127.0.0.1 --directory <folder of the cases>
//   flutter test integration_test/light_link_android_test.dart -d <emulator> --flavor phone \
//     --dart-define=IMMUCH360_LIGHT_LINK=true --dart-define=IMMUCH360_LIGHT_LINK_CASES=f20k,f1m,settings \
//     --dart-define=IMMUCH360_LIGHT_LINK_STATES=http://10.0.2.2:8971
//
// The test copies them into the app's own files first (flutter test installs the app again, which empties them).
// Without the cases the test is skipped.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

/// [name].bin and the states of [name]/ from the host into [folder]: state_000000.pgm and on, until the first missing
Future<void> _fetchCase(HttpClient client, String name, Directory folder) async {
  Future<bool> fetch(String path, File to) async {
    final request = await client.getUrl(Uri.parse('$_states/$path'));
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      return false;
    }
    await response.pipe(to.openWrite());
    return true;
  }

  expect(await fetch('$name.bin', File('${folder.path}/$name.bin')), isTrue, reason: '$_states/$name.bin');
  final states = Directory('${folder.path}/$name')..createSync(recursive: true);
  var count = 0;
  while (await fetch(
    '$name/state_${'$count'.padLeft(6, '0')}.pgm',
    File('${states.path}/state_${'$count'.padLeft(6, '0')}.pgm'),
  )) {
    count++;
  }
  expect(count, greaterThan(0), reason: 'no state under $_states/$name/');
}

/// The cases to replay, and where the host serves them
const _cases = String.fromEnvironment('IMMUCH360_LIGHT_LINK_CASES');
const _states = String.fromEnvironment('IMMUCH360_LIGHT_LINK_STATES');

/// Laps of the states, as a sender's carousel loops: the first lap may pass before the consent
const _maxLaps = 4;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final skip = !Platform.isAndroid || _cases.isEmpty || _states.isEmpty
      ? 'Android with IMMUCH360_LIGHT_LINK_CASES and IMMUCH360_LIGHT_LINK_STATES only'
      : null;
  late Directory folder;

  setUpAll(() async {
    if (skip != null) {
      return;
    }
    folder = Directory('${(await getApplicationSupportDirectory()).path}/light_link')..createSync(recursive: true);
    final client = HttpClient();
    try {
      for (final name in _cases.split(',').where((name) => name.isNotEmpty)) {
        await _fetchCase(client, name, folder);
      }
    } finally {
      client.close();
    }
  });

  test('Dart and Kotlin open the same library', () async {
    expect(lightLinkBuilt, isTrue, reason: 'built with --dart-define=IMMUCH360_LIGHT_LINK=true');
    expect(lightLinkStatus(), LightLinkStatus.available);
    final kotlinAbi = await LightLinkAndroid.kotlinAbiVersion();
    expect(kotlinAbi, (lightLinkAbiMajor << 16) | lightLinkAbiMinor);
  }, skip: skip);

  for (final name in _cases.split(',').where((name) => name.isNotEmpty)) {
    for (final dropEvery in [0, 10]) {
      test(
        '$name${dropEvery > 0 ? ', one state in $dropEvery dropped' : ''}: Kotlin feeds the receiver Dart opened '
        'and the file is rebuilt',
        () async {
          final source = File('${folder.path}/$name.bin');
          final states = Directory('${folder.path}/$name');
          expect(source.existsSync() && states.existsSync(), isTrue, reason: 'fetched: $source, $states');
          final store = await Directory.systemTemp.createTemp('light_link_store_');
          final receiver = await LightReceiver.open(storeRoot: store.path);
          try {
            var confirmed = false;
            var laps = 0;
            while (laps < _maxLaps && !receiver.progress().complete) {
              laps++;
              // One state in ten missed at each lap, not the same ones: the sender's states repeat, a camera misses others
              final replay = LightLinkAndroid.submitStates(
                receiver.handle,
                states.path,
                dropEvery: dropEvery,
                dropOffset: laps - 1,
              );
              // The consent as a user gives it, while the frames come
              while (!confirmed) {
                final offer = receiver.pendingOffer();
                if (offer != null) {
                  expect(offer.name, '$name.bin');
                  expect(offer.fileSize, source.lengthSync());
                  receiver.confirm(offer.sessionId);
                  confirmed = true;
                  break;
                }
                final done = await Future.any([
                  replay.then((_) => true),
                  Future.delayed(const Duration(milliseconds: 20), () => false),
                ]);
                if (done) {
                  break;
                }
              }
              final result = await replay;
              expect(result, isNotNull);
              expect(result!.accepted, greaterThan(0));
              // The library's threads take the queue in: until every frame is processed, the file is complete, or the
              // count stands still for a second (the library leaves some frames aside)
              var progress = receiver.progress();
              var still = 0;
              while (still < 20 && !progress.complete && progress.framesProcessed < progress.framesAccepted) {
                await Future<void>.delayed(const Duration(milliseconds: 50));
                final next = receiver.progress();
                still = next.framesProcessed == progress.framesProcessed ? still + 1 : 0;
                progress = next;
              }
              // ignore: avoid_print
              print(
                'light link $name drop $dropEvery lap $laps: replay $result, frames ${progress.framesSubmitted} '
                'submitted ${progress.framesAccepted} accepted ${progress.framesProcessed} processed, '
                'symbols ${progress.symbolsUseful}/${progress.symbolsNeeded}, state ${progress.state}',
              );
            }
            expect(confirmed, isTrue);
            final progress = receiver.progress();
            // The frames Kotlin submitted are counted by the receiver Dart opened: one library, one table of handles
            expect(progress.framesSubmitted, greaterThan(0));
            final result = await receiver.finalize();
            expect(result.passed, isTrue, reason: 'result ${result.status} after $laps laps');
            final path = receiver.finalPath();
            expect(path, isNotNull);
            final expected = sha256.convert(await source.readAsBytes()).bytes;
            expect(sha256.convert(await File(path!).readAsBytes()).bytes, expected);
            expect(result.sha256, expected);
            // ignore: avoid_print
            print('light link $name drop $dropEvery: rebuilt in $laps laps, SHA-256 equal');
          } finally {
            await receiver.destroy();
            store.deleteSync(recursive: true);
          }
        },
        skip: skip,
        timeout: const Timeout(Duration(minutes: 5)),
      );
    }
  }
}
