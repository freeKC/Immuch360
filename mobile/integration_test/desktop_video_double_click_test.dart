// A double click on a video in a built app (29 November 2026): two clicks of the left button by SendInput over the
// picture, through the real Windows engine and window_manager, make the window really full screen, then leave it, the
// window coming back as it was (video_double_click.dart, full_screen.dart). Read back from Windows each time:
// - full screen: the client area of the window covers the whole monitor the window is on (no title bar, no border,
//   the taskbar under it), its frame not resizable, the app's full screen state on;
// - out of it: a title bar again (the client area inside the window), the window's rectangle as before, maximised
//   again when it was maximised before.
// The two players of the app's kinds are checked: the layer of the share and media server page, and PhotoView as the
// asset viewer gives it a video. If no click reaches the app (a runner whose session takes no input) the check says
// so and is skipped, never passed.
// Run in the Windows build job of the desktop workflow:
//   flutter test integration_test/desktop_video_double_click_test.dart -d windows

import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/desktop/window/full_screen.dart';
import 'package:immich_mobile/desktop/window/video_double_click.dart';
import 'package:immich_mobile/widgets/photo_view/photo_view.dart';
import 'package:integration_test/integration_test.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // The real input of the system goes to the widgets, not only to the pointer drawn by the test binding
  binding.shouldPropagateDevicePointerEvents = true;

  late ProviderContainer container;
  var downs = 0;
  var taps = 0;

  Future<void> waitFor(WidgetTester tester, bool Function() done, {Duration limit = const Duration(seconds: 5)}) async {
    final watch = Stopwatch()..start();
    while (!done() && watch.elapsed < limit) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();
    }
  }

  /// The share page's layer over a picture, or PhotoView as the asset viewer gives it a video
  Future<void> pumpPlayer(WidgetTester tester, {required bool photoView}) async {
    await windowManager.ensureInitialized();
    container = ProviderContainer();
    downs = 0;
    taps = 0;
    const picture = ColoredBox(color: Color(0xFF223344), child: SizedBox.expand());
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Listener(
            onPointerDown: (_) => downs++,
            child: Scaffold(
              body: photoView
                  ? Consumer(
                      builder: (context, ref, _) => PhotoView.customChild(
                        childSize: const Size(1920, 1080),
                        onTapUp: (_, _, _) => taps++,
                        onDoubleTap: desktopVideoDoubleTapOf(context, ref, isVideo: true),
                        child: picture,
                      ),
                    )
                  : Stack(
                      children: [
                        Positioned.fill(
                          child: DesktopVideoDoubleClick(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => taps++,
                              child: picture,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Two clicks of the left button by SendInput at the middle of the Flutter view
  Future<void> doubleClick(WidgetTester tester, _Window window) async {
    final client = _clientRect(window.view);
    _user32.setForeground(window.top);
    _user32.setCursorPos((client.left + client.right) ~/ 2, (client.top + client.bottom) ~/ 2);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await tester.pump();
    _sendButton(down: true);
    _sendButton(down: false);
    await Future<void>.delayed(const Duration(milliseconds: 70));
    _sendButton(down: true);
    _sendButton(down: false);
  }

  bool fullScreenState() => container.read(desktopFullScreenProvider);

  /// What Windows says of the window now
  String describe(_Window window) {
    final placement = _windowRect(window.top);
    final client = _clientRect(window.top);
    final monitor = _monitorRect(window.top);
    return 'window $placement, client $client, monitor $monitor, maximised ${_user32.isZoomed(window.top) != 0}, '
        'style 0x${_user32.getWindowLongPtr(window.top, _gwlStyle).toRadixString(16)}';
  }

  bool coversMonitor(_Window window) => _clientRect(window.top) == _monitorRect(window.top);

  Future<void> checkRoundTrip(WidgetTester tester, {required bool photoView, required bool maximised}) async {
    await pumpPlayer(tester, photoView: photoView);
    final window = _flutterWindow();
    if (window == null) {
      markTestSkipped('the window of the app was not found');
      return;
    }
    try {
      if (maximised) {
        await windowManager.maximize();
        await waitFor(tester, () => _user32.isZoomed(window.top) != 0);
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await tester.pump();
      final before = _windowRect(window.top);
      final wasZoomed = _user32.isZoomed(window.top) != 0;
      // ignore: avoid_print
      print('DOUBLE CLICK ${photoView ? 'PhotoView' : 'share layer'} before: ${describe(window)}');
      expect(coversMonitor(window), isFalse, reason: 'a window with its title bar to begin with');

      await doubleClick(tester, window);
      await waitFor(tester, () => fullScreenState() && coversMonitor(window));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await tester.pump();
      // ignore: avoid_print
      print(
        'DOUBLE CLICK ${photoView ? 'PhotoView' : 'share layer'} full screen: ${describe(window)}, pointer downs '
        '$downs, taps $taps',
      );
      if (downs == 0) {
        markTestSkipped('SendInput reached nothing: this session takes no input');
        return;
      }
      expect(downs, 2, reason: 'two clicks reached the app');
      expect(fullScreenState(), isTrue, reason: 'the app asked for full screen');
      expect(
        coversMonitor(window),
        isTrue,
        reason: 'the client area covers the whole monitor: no title bar, no taskbar',
      );
      expect(_user32.getWindowLongPtr(window.top, _gwlStyle) & _wsThickFrame, 0, reason: 'no resizable frame');
      expect(taps, 0, reason: 'the single click of the player did not fire');

      await doubleClick(tester, window);
      await waitFor(
        tester,
        () =>
            !fullScreenState() &&
            !coversMonitor(window) &&
            _user32.isZoomed(window.top) == (wasZoomed ? 1 : 0) &&
            (wasZoomed || _windowRect(window.top) == before),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await tester.pump();
      // ignore: avoid_print
      print('DOUBLE CLICK ${photoView ? 'PhotoView' : 'share layer'} after: ${describe(window)}, taps $taps');
      expect(fullScreenState(), isFalse);
      expect(coversMonitor(window), isFalse, reason: 'the title bar is back');
      expect(_user32.isZoomed(window.top) != 0, wasZoomed, reason: 'maximised again only if it was');
      expect(_windowRect(window.top), before, reason: 'the window where and as large as it was');
      expect(taps, 0);
    } finally {
      if (fullScreenState()) {
        await container.read(desktopFullScreenProvider.notifier).leave();
      }
      if (maximised) {
        await windowManager.unmaximize();
      }
      await tester.pump(const Duration(milliseconds: 300));
      container.dispose();
    }
  }

  testWidgets('the share page: a double click makes the window full screen, again gives it back', (tester) async {
    await checkRoundTrip(tester, photoView: false, maximised: false);
  }, skip: !Platform.isWindows);

  testWidgets('the asset viewer\'s PhotoView, from a maximised window: full screen, then maximised again', (
    tester,
  ) async {
    await checkRoundTrip(tester, photoView: true, maximised: true);
  }, skip: !Platform.isWindows);

  testWidgets('the asset viewer\'s PhotoView, from a window that is not maximised', (tester) async {
    await checkRoundTrip(tester, photoView: true, maximised: false);
  }, skip: !Platform.isWindows);
}

// user32 by FFI, x64: the window of the app, its rectangles, the monitor, SendInput

const _gwlStyle = -16;
const _wsThickFrame = 0x00040000;
const _monitorDefaultToNearest = 2;

typedef _Window = ({int top, int view});

class _User32 {
  _User32() : _library = DynamicLibrary.open('user32.dll');

  final DynamicLibrary _library;

  late final findWindow = _library
      .lookupFunction<IntPtr Function(Pointer<Utf16>, Pointer<Utf16>), int Function(Pointer<Utf16>, Pointer<Utf16>)>(
        'FindWindowW',
      );
  late final findWindowEx = _library
      .lookupFunction<
        IntPtr Function(IntPtr, IntPtr, Pointer<Utf16>, Pointer<Utf16>),
        int Function(int, int, Pointer<Utf16>, Pointer<Utf16>)
      >('FindWindowExW');
  late final getForegroundWindow = _library.lookupFunction<IntPtr Function(), int Function()>('GetForegroundWindow');
  late final setForeground = _library.lookupFunction<Int32 Function(IntPtr), int Function(int)>('SetForegroundWindow');
  late final setCursorPos = _library.lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
    'SetCursorPos',
  );
  late final clientToScreen = _library
      .lookupFunction<Int32 Function(IntPtr, Pointer<Int32>), int Function(int, Pointer<Int32>)>('ClientToScreen');
  late final getClientRect = _library
      .lookupFunction<Int32 Function(IntPtr, Pointer<Int32>), int Function(int, Pointer<Int32>)>('GetClientRect');
  late final getWindowRect = _library
      .lookupFunction<Int32 Function(IntPtr, Pointer<Int32>), int Function(int, Pointer<Int32>)>('GetWindowRect');
  late final isZoomed = _library.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsZoomed');
  late final getWindowLongPtr = _library.lookupFunction<IntPtr Function(IntPtr, Int32), int Function(int, int)>(
    'GetWindowLongPtrW',
  );
  late final monitorFromWindow = _library.lookupFunction<IntPtr Function(IntPtr, Uint32), int Function(int, int)>(
    'MonitorFromWindow',
  );
  late final getMonitorInfo = _library
      .lookupFunction<Int32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('GetMonitorInfoW');
  late final sendInput = _library
      .lookupFunction<Uint32 Function(Uint32, Pointer<Uint8>, Int32), int Function(int, Pointer<Uint8>, int)>(
        'SendInput',
      );
}

final _user32 = _User32();

/// A rectangle of the screen, in physical pixels
typedef _Rect = ({int left, int top, int right, int bottom});

_Rect _readRect(Pointer<Int32> rect) => (left: rect[0], top: rect[1], right: rect[2], bottom: rect[3]);

_Rect _windowRect(int window) {
  final rect = calloc<Int32>(4);
  try {
    _user32.getWindowRect(window, rect);
    return _readRect(rect);
  } finally {
    calloc.free(rect);
  }
}

/// The client area of [window], on the screen
_Rect _clientRect(int window) {
  final rect = calloc<Int32>(4);
  try {
    _user32.getClientRect(window, rect);
    // Its top left corner, then its bottom right one, to the screen
    _user32.clientToScreen(window, rect);
    _user32.clientToScreen(window, rect + 2);
    return _readRect(rect);
  } finally {
    calloc.free(rect);
  }
}

/// The whole monitor [window] is on (rcMonitor of MONITORINFO: cbSize, then the rectangle)
_Rect _monitorRect(int window) {
  final info = calloc<Uint32>(10);
  try {
    info[0] = 40;
    _user32.getMonitorInfo(_user32.monitorFromWindow(window, _monitorDefaultToNearest), info);
    final rect = (info + 1).cast<Int32>();
    return _readRect(rect);
  } finally {
    calloc.free(info);
  }
}

/// The top window of the app (its debug class, then its release one, then the one in front) and the Flutter view in it
_Window? _flutterWindow() {
  int find(String name) {
    final className = name.toNativeUtf16();
    try {
      return _user32.findWindow(className, nullptr);
    } finally {
      malloc.free(className);
    }
  }

  var top = find('IMMUCH360_DESKTOP_DEBUG_WINDOW');
  if (top == 0) {
    top = find('IMMUCH360_DESKTOP_WINDOW');
  }
  if (top == 0) {
    top = _user32.getForegroundWindow();
  }
  if (top == 0) {
    return null;
  }
  final viewClass = 'FLUTTERVIEW'.toNativeUtf16();
  try {
    final view = _user32.findWindowEx(top, 0, viewClass, nullptr);
    return (top: top, view: view == 0 ? top : view);
  } finally {
    malloc.free(viewClass);
  }
}

/// The left button down or up where the pointer is: one INPUT of 40 bytes, its MOUSEINPUT from byte 8
int _sendButton({required bool down}) {
  const size = 40;
  final input = calloc<Uint8>(size);
  try {
    final words = input.cast<Int32>();
    words[0] = 0; // INPUT_MOUSE
    words[5] = down ? 0x0002 : 0x0004; // MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP, byte 20
    return _user32.sendInput(1, input, size);
  } finally {
    calloc.free(input);
  }
}
