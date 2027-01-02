import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/services/realtime/realtime_sessions.dart';
import 'package:immich_mobile/providers/infrastructure/realtime_sessions.provider.dart';

class _Holder implements RealtimeSessionHolder {
  final said = <String>[];
  Completer<void>? ending;

  @override
  Future<void> hold(RealtimeHold why) {
    said.add('hold ${why.name}');
    return ending?.future ?? Future.value();
  }

  @override
  void letGo(RealtimeHold why) => said.add('letGo ${why.name}');
}

void main() {
  test('the next stream waits for the end of the one before, two seconds at most', () {
    fakeAsync((time) {
      final sessions = RealtimeSessions();
      final first = _Holder()..ending = Completer<void>();
      unawaited(sessions.take(first));
      var taken = false;
      unawaited(sessions.take(_Holder()).then((_) => taken = true));
      time.elapse(const Duration(milliseconds: 1900));
      expect(first.said, ['hold otherStream']);
      expect(taken, isFalse);
      time.elapse(const Duration(milliseconds: 200));
      expect(taken, isTrue, reason: 'a server that does not answer keeps no video waiting');
    });
  });

  test('a third stream waits for the first too', () {
    fakeAsync((time) {
      final sessions = RealtimeSessions();
      final first = _Holder()..ending = Completer<void>();
      unawaited(sessions.take(first));
      unawaited(sessions.take(_Holder()));
      var taken = false;
      unawaited(sessions.take(_Holder()).then((_) => taken = true));
      time.elapse(const Duration(milliseconds: 500));
      expect(taken, isFalse);
      first.ending!.complete();
      time.flushMicrotasks();
      expect(taken, isTrue);
    });
  });

  test('a stream that is closed is no longer told anything', () async {
    final sessions = RealtimeSessions();
    final stream = _Holder();
    await sessions.take(stream);
    await sessions.take(stream);
    expect(stream.said, isEmpty);
    await sessions.end();
    sessions.release(stream);
    await sessions.end();
    await sessions.appPaused();
    expect(stream.said, ['hold viewer']);
  });

  testWidgets('the app that leaves the screen and comes back', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final sessions = container.read(realtimeSessionsProvider);
    final stream = _Holder();
    await sessions.take(stream);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(
      stream.said,
      isNot(contains('hold background')),
      reason: 'a window that lost the focus, the shade of the notifications',
    );
    stream.said.clear();
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(stream.said, ['hold background']);
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(stream.said, ['hold background', 'letGo background']);
  });
}
