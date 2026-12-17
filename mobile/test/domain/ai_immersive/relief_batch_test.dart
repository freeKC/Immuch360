// The queue of a folder converted to AI relief in one go on the Meta Quest (GitHub issue 19): n of N, one photo at a
// time, the photos the cache knows counted as ready, the ones passed over, Cancel, a pause while the viewer shows a
// photo, a stop when the headset refuses every photo, the most photos the relief cache keeps, and the names of the
// outcomes the headset answers with (ReliefMapOutcome in relief/ReliefJob.kt).

import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/ai_immersive/stereo_pair_requests.dart';
import 'package:immich_mobile/domain/services/ai_immersive/relief_batch.dart';

/// The request of the photo [name], its key made of its name
DepthReliefRequest _request(String name) => DepthReliefRequest(
  model: '/data/model.tflite',
  modelSize: 4096,
  modelId: 'depth-anything-v2-small@651415f1',
  cacheKey: name.codeUnits.first.toRadixString(16).padLeft(2, '0') * 32,
);

/// The headset of the test: answers each photo with what [answers] says for its URL ("made" otherwise), and records
/// what it was asked
class _Headset {
  _Headset([this.answers = const {}]);

  final Map<String, String> answers;
  final asked = <String>[];
  final requests = <Map<String, Object?>>[];
  var ends = 0;

  /// Set: the answer of the next photo waits for it
  Completer<void>? hold;

  Future<String> makeMap(String url, String depthRelief) async {
    asked.add(url);
    requests.add(jsonDecode(depthRelief) as Map<String, Object?>);
    final wait = hold;
    if (wait != null) {
      await wait.future;
    }
    return answers[url] ?? 'made';
  }

  Future<void> endMaps() async => ends++;
}

ReliefBatch<String> _batch(
  _Headset headset,
  List<String> names, {
  Set<String> passOver = const {},
  bool Function()? viewerOpen,
  List<ReliefBatchProgress>? seen,
}) => ReliefBatch<String>(
  items: names,
  nameOf: (name) => name,
  prepare: (name) async =>
      passOver.contains(name) ? null : ReliefBatchPhoto(url: 'http://bridge/$name', request: _request(name)),
  makeMap: headset.makeMap,
  endMaps: headset.endMaps,
  viewerOpen: viewerOpen ?? () => false,
  onProgress: seen?.add,
  viewerPoll: const Duration(seconds: 2),
);

/// Lets the futures of the batch run
Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('ReliefMapOutcome', () {
    test('reads the names the headset answers with, and the message after them', () {
      expect(ReliefMapOutcome.values.map((outcome) => outcome.name), [
        'made',
        'cached',
        'stopped',
        'tooWarm',
        'notEnoughMemory',
        'notInThisVersion',
        'modelMissing',
        'modelDamaged',
        'failed',
        'unreadable',
      ]);
      expect(ReliefMapOutcome.parse('tooWarm'), (outcome: ReliefMapOutcome.tooWarm, detail: ''));
      expect(ReliefMapOutcome.parse('unreadable: HTTP 404'), (
        outcome: ReliefMapOutcome.unreadable,
        detail: 'HTTP 404',
      ));
      expect(ReliefMapOutcome.parse('a newer answer'), (outcome: ReliefMapOutcome.failed, detail: 'a newer answer'));
    });

    test('the refusals of the headset stop the batch, the failures of one photo do not', () {
      expect(
        [
          for (final outcome in ReliefMapOutcome.values)
            if (outcome.stopsBatch) outcome,
        ],
        [
          ReliefMapOutcome.tooWarm,
          ReliefMapOutcome.notEnoughMemory,
          ReliefMapOutcome.notInThisVersion,
          ReliefMapOutcome.modelMissing,
          ReliefMapOutcome.modelDamaged,
        ],
      );
    });
  });

  test('every photo goes to the headset one after the other, with n of N as it goes', () async {
    final headset = _Headset({'http://bridge/b.jpg': 'cached'});
    final seen = <ReliefBatchProgress>[];
    final batch = _batch(headset, ['a.jpg', 'b.jpg', 'c.jpg'], seen: seen);

    final end = await batch.run();

    expect(headset.asked, ['http://bridge/a.jpg', 'http://bridge/b.jpg', 'http://bridge/c.jpg']);
    expect(headset.requests.first, jsonDecode(_request('a.jpg').toJsonString()));
    expect(end.state, ReliefBatchState.finished);
    expect((end.done, end.total, end.made, end.kept, end.passed), (3, 3, 2, 1, 0));
    // n of N as each photo is done, and the photo under way
    expect(
      {
        for (final p in seen)
          if (p.current != null) '${p.done} of ${p.total} ${p.current}',
      },
      {'0 of 3 a.jpg', '1 of 3 a.jpg', '1 of 3 b.jpg', '2 of 3 b.jpg', '2 of 3 c.jpg', '3 of 3 c.jpg'},
    );
    expect(headset.ends, 1, reason: 'the model closed at the end');
  });

  test('a photo passed over, unreadable or failed is counted and the batch goes on', () async {
    final headset = _Headset({'http://bridge/b.jpg': 'unreadable: HTTP 404', 'http://bridge/c.jpg': 'failed: oops'});
    final batch = _batch(headset, ['pano.jpg', 'b.jpg', 'c.jpg', 'd.jpg'], passOver: {'pano.jpg'});

    final end = await batch.run();

    expect(headset.asked, ['http://bridge/b.jpg', 'http://bridge/c.jpg', 'http://bridge/d.jpg']);
    expect((end.done, end.made, end.kept, end.passed, end.state), (4, 1, 0, 3, ReliefBatchState.finished));
  });

  test('a photo that cannot be prepared, or a channel that throws, does not stop the batch', () async {
    final headset = _Headset();
    var calls = 0;
    final batch = ReliefBatch<String>(
      items: ['a.jpg', 'b.jpg', 'c.jpg'],
      nameOf: (name) => name,
      prepare: (name) async {
        if (name == 'a.jpg') {
          throw const FormatException('no head');
        }
        return ReliefBatchPhoto(url: 'http://bridge/$name', request: _request(name));
      },
      makeMap: (url, request) async {
        if (calls++ == 0) {
          throw Exception('channel');
        }
        return headset.makeMap(url, request);
      },
      endMaps: headset.endMaps,
      viewerOpen: () => false,
    );

    final end = await batch.run();

    expect((end.done, end.made, end.passed, end.state), (3, 1, 2, ReliefBatchState.finished));
  });

  test('the headset too warm stops the batch where it is, with its reason', () async {
    final headset = _Headset({'http://bridge/b.jpg': 'tooWarm'});
    final batch = _batch(headset, ['a.jpg', 'b.jpg', 'c.jpg']);

    final end = await batch.run();

    expect(headset.asked, ['http://bridge/a.jpg', 'http://bridge/b.jpg']);
    expect(end.state, ReliefBatchState.stopped);
    expect(end.stopReason, ReliefMapOutcome.tooWarm);
    expect((end.done, end.total, end.made), (1, 3, 1));
    expect(headset.ends, 1);
  });

  test('Cancel lets the photo under way end, keeps its count, and asks nothing more', () async {
    final headset = _Headset()..hold = Completer<void>();
    final batch = _batch(headset, ['a.jpg', 'b.jpg', 'c.jpg']);

    final running = batch.run();
    await _settle();
    expect(headset.asked, ['http://bridge/a.jpg']);
    batch.cancel();
    expect(headset.ends, 1, reason: 'the headset is told at once');
    headset.hold!.complete();
    final end = await running;

    expect(headset.asked, ['http://bridge/a.jpg']);
    expect(end.state, ReliefBatchState.cancelled);
    expect((end.done, end.made), (1, 1));
    batch.cancel();
    expect(end.isOver, isTrue);
  });

  test('waits while the viewer shows a photo, its model given back first, and goes on once it closed', () {
    fakeAsync((async) {
      final headset = _Headset();
      var open = false;
      final seen = <ReliefBatchProgress>[];
      final batch = _batch(headset, ['a.jpg', 'b.jpg'], viewerOpen: () => open, seen: seen);
      ReliefBatchProgress? end;
      headset.hold = Completer<void>();
      unawaited(batch.run().then((progress) => end = progress));
      async.flushMicrotasks();
      expect(headset.asked, ['http://bridge/a.jpg']);

      // The viewer opens during the first photo: the second waits
      open = true;
      headset.hold!.complete();
      headset.hold = null;
      async.flushMicrotasks();
      expect(batch.progress.state, ReliefBatchState.paused);
      expect(headset.ends, 1, reason: 'the model of the batch closed while the viewer has its own');
      async.elapse(const Duration(seconds: 30));
      expect(headset.asked, ['http://bridge/a.jpg'], reason: 'nothing asked while the viewer is open');

      open = false;
      async.elapse(const Duration(seconds: 2));
      expect(headset.asked, ['http://bridge/a.jpg', 'http://bridge/b.jpg']);
      async.flushMicrotasks();
      expect(end?.state, ReliefBatchState.finished);
      expect(seen.map((p) => p.state).toSet(), containsAll([ReliefBatchState.paused, ReliefBatchState.running]));
    });
  });

  test('Cancel while paused for the viewer ends the batch at once', () {
    fakeAsync((async) {
      final headset = _Headset();
      final batch = _batch(headset, ['a.jpg'], viewerOpen: () => true);
      ReliefBatchProgress? end;
      unawaited(batch.run().then((progress) => end = progress));
      async.flushMicrotasks();
      expect(batch.progress.state, ReliefBatchState.paused);

      batch.cancel();
      async.elapse(const Duration(seconds: 2));

      expect(end?.state, ReliefBatchState.cancelled);
      expect(headset.asked, isEmpty);
    });
  });

  test('takes the first photos the relief cache keeps, never more', () async {
    final headset = _Headset();
    final names = [for (var i = 0; i < reliefBatchMaxPhotos + 20; i++) 'p$i.jpg'];
    final batch = _batch(headset, names);
    expect(batch.progress.total, reliefBatchMaxPhotos);

    final end = await batch.run();

    expect(headset.asked.length, reliefBatchMaxPhotos);
    expect(headset.asked.last, 'http://bridge/p${reliefBatchMaxPhotos - 1}.jpg');
    expect(end.done, reliefBatchMaxPhotos);
    expect(reliefBatchMaxPhotos, lessThan(280), reason: 'under the maps the cache of the headset keeps');
  });

  test('runs once', () async {
    final batch = _batch(_Headset(), ['a.jpg']);
    await batch.run();
    await expectLater(batch.run(), throwsStateError);
  });
}
