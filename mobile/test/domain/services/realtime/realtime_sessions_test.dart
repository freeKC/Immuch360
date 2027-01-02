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

  test(
    'the app in the background: every stream that takes the place is held, the one it replaces only by it',
    () async {
      final sessions = RealtimeSessions();
      final first = _Holder();
      final second = _Holder();
      await sessions.take(first);
      await sessions.appPaused();
      await sessions.take(second);
      expect(first.said, ['hold background', 'hold otherStream', 'letGo background']);
      expect(second.said, ['hold background']);
      sessions.appResumed();
      expect(second.said, ['hold background', 'letGo background']);
      final third = _Holder();
      await sessions.take(third);
      expect(third.said, isEmpty, reason: 'the app is back');
    },
  );

  test('a stream that opens again waits for the end of its own session, two seconds at most', () {
    fakeAsync((time) {
      final sessions = RealtimeSessions();
      final stream = _Holder();
      unawaited(sessions.take(stream));
      final own = Completer<void>();
      var taken = 0;
      unawaited(sessions.take(stream, after: own.future).then((_) => taken++));
      time.elapse(const Duration(milliseconds: 500));
      expect(taken, 0);
      own.complete();
      time.flushMicrotasks();
      expect(taken, 1);
      unawaited(sessions.take(stream, after: Completer<void>().future).then((_) => taken++));
      time.elapse(const Duration(milliseconds: 2100));
      expect(taken, 2);
    });
  });

  testWidgets('the first stream made while the app is off the screen already', (tester) async {
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final sessions = container.read(realtimeSessionsProvider);
    final stream = _Holder();
    await sessions.take(stream);
    expect(stream.said, ['hold background']);
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(stream.said, ['hold background', 'letGo background']);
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
