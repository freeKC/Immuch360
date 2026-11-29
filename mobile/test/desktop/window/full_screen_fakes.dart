// What the tests of the double click on a video share (video_double_click.dart)

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/window/full_screen.dart';

/// window_manager needs the runner: this one records what the app asks of the window
class FakeFullScreenWindow extends DesktopWindow {
  final calls = <bool>[];

  @override
  Future<void> setFullScreen(bool fullScreen) async => calls.add(fullScreen);
}

/// Two clicks of [kind] at [at], as a user double clicks
Future<void> doubleClickAt(WidgetTester tester, Offset at, {PointerDeviceKind kind = PointerDeviceKind.mouse}) async {
  await tester.tapAt(at, kind: kind);
  await tester.pump(const Duration(milliseconds: 90));
  await tester.tapAt(at, kind: kind);
  await tester.pump();
}

/// The mouse of [doubleClickAt] taken away, for a test that adds a mouse of its own after it
Future<void> removeTestMouse(WidgetTester tester) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.removePointer();
  await tester.pump();
}
