// A double click on a video, on a computer (video_double_click.dart, 29 November 2026): full screen on, again off, the
// same full screen as F11 and the button (full_screen.dart); a single click still does what it did, once, once the time
// of a second click is over; the buttons over the picture answer at once and a double click on them is two clicks; a
// drag is no click; the touch screen of a computer does the same; a phone keeps its two taps. The page counts as a
// viewer: closing it leaves full screen. A page with a full screen of its own (a camera) takes the window with it.

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/desktop/window/full_screen.dart';
import 'package:immich_mobile/desktop/window/video_double_click.dart';
import 'package:immich_mobile/widgets/photo_view/photo_view.dart';

import 'full_screen_fakes.dart';

void main() {
  late FakeFullScreenWindow window;
  late int taps;
  late int presses;
  late int pans;

  setUp(() {
    window = FakeFullScreenWindow();
    taps = 0;
    presses = 0;
    pans = 0;
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  /// The picture of a player, a tap of its own (the bars) and a pan (the turn of a 360° view), a button over it
  Widget player({VoidCallback? instead}) => Stack(
    children: [
      Positioned.fill(
        child: DesktopVideoDoubleClick(
          onDoubleClick: instead,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            onPanUpdate: (_) => pans++,
            child: const SizedBox.expand(),
          ),
        ),
      ),
      Positioned(
        left: 0,
        bottom: 0,
        child: IconButton(key: const Key('play'), onPressed: () => presses++, icon: const Icon(Icons.play_arrow)),
      ),
    ],
  );

  Future<ProviderContainer> pumpPlayer(WidgetTester tester, {VoidCallback? instead}) async {
    final container = ProviderContainer(overrides: [desktopWindowProvider.overrideWithValue(window)]);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(body: player(instead: instead)),
        ),
      ),
    );
    return container;
  }

  const middle = Offset(400, 300);

  for (final platform in const [TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS]) {
    testWidgets('${platform.name}: a double click goes full screen, again leaves it; no single click fires', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      final container = await pumpPlayer(tester);

      await doubleClickAt(tester, middle);
      await tester.pump(kDoubleTapTimeout);
      expect(window.calls, [true], reason: 'full screen asked once');
      expect(container.read(desktopFullScreenProvider), isTrue);
      expect(taps, 0, reason: 'the single click of the player did not fire');

      await doubleClickAt(tester, middle);
      await tester.pump(kDoubleTapTimeout);
      expect(window.calls, [true, false]);
      expect(container.read(desktopFullScreenProvider), isFalse);
      expect(taps, 0);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a single click does what it did, once, after the time of a second click', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpPlayer(tester);

    await tester.tapAt(middle, kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(taps, 0, reason: 'a second click may still come');
    await tester.pump(kDoubleTapTimeout);
    expect(taps, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(taps, 1, reason: 'once');
    expect(window.calls, isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a button over the picture answers at once; a double click on it is two clicks', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpPlayer(tester);
    final button = tester.getCenter(find.byKey(const Key('play')));

    await tester.tapAt(button, kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(presses, 1, reason: 'no wait for a second click');

    await doubleClickAt(tester, button);
    await tester.pump(kDoubleTapTimeout);
    expect(presses, 3);
    expect(window.calls, isEmpty);
    expect(taps, 0);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a drag is no click: it turns the view, then a double click still goes full screen', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpPlayer(tester);

    await tester.dragFrom(middle, const Offset(-150, 20), kind: PointerDeviceKind.mouse);
    await tester.pump(kDoubleTapTimeout);
    expect(pans, greaterThan(0));
    expect(window.calls, isEmpty);
    expect(taps, 0);

    await doubleClickAt(tester, middle);
    await tester.pump(kDoubleTapTimeout);
    expect(window.calls, [true]);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a double tap on the touch screen of a computer does what a double click does', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await pumpPlayer(tester);

    await doubleClickAt(tester, middle, kind: PointerDeviceKind.touch);
    await tester.pump(kDoubleTapTimeout);
    expect(window.calls, [true]);
    expect(taps, 0);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a phone keeps its two taps and has no full screen', (tester) async {
    await pumpPlayer(tester);

    await doubleClickAt(tester, middle, kind: PointerDeviceKind.touch);
    await tester.pump(kDoubleTapTimeout);
    expect(taps, 2);
    expect(window.calls, isEmpty);
  });

  testWidgets('onDoubleClick replaces the full screen of the window', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    var instead = 0;
    await pumpPlayer(tester, instead: () => instead++);

    await doubleClickAt(tester, middle);
    await tester.pump(kDoubleTapTimeout);
    expect(instead, 1);
    expect(window.calls, isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the page counts as a viewer: closing it leaves full screen', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final container = ProviderContainer(overrides: [desktopWindowProvider.overrideWithValue(window)]);
    addTearDown(container.dispose);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('grid')),
        ),
      ),
    );
    navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => Scaffold(body: player())));
    await tester.pumpAndSettle();

    await doubleClickAt(tester, middle);
    await tester.pump(kDoubleTapTimeout);
    expect(window.calls, [true]);

    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(window.calls, [true, false], reason: 'the grid never stays full screen');
    expect(container.read(desktopFullScreenProvider), isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  // Review of 29 November: the live view of a camera builds its layer elsewhere as it enters or leaves its own full
  // screen; the new layer counted the route before the old one, going, took it away
  testWidgets('a layer rebuilt elsewhere on the page keeps the page a viewer', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final container = ProviderContainer(overrides: [desktopWindowProvider.overrideWithValue(window)]);
    addTearDown(container.dispose);
    final navigator = GlobalKey<NavigatorState>();
    final moved = ValueNotifier(false);
    addTearDown(moved.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('grid')),
        ),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: moved,
            builder: (_, value, _) => value ? Padding(padding: EdgeInsets.zero, child: player()) : player(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final route = ModalRoute.of(tester.element(find.byType(DesktopVideoDoubleClick)))!;
    final fullScreen = container.read(desktopFullScreenProvider.notifier);
    expect(fullScreen.isViewer(route), isTrue);

    moved.value = true;
    await tester.pump();
    moved.value = false;
    await tester.pump();
    expect(fullScreen.isViewer(route), isTrue, reason: 'the page is still a viewer');

    // As the full screen button of the live view does: F and the closing of the page then follow it
    await fullScreen.enter(from: route);
    await tester.pump();
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(window.calls, [true, false], reason: 'the grid never stays full screen');
    expect(fullScreen.isViewer(route), isFalse, reason: 'a page gone is no viewer');
    debugDefaultTargetPlatformOverride = null;
  });

  group('PhotoView.onDoubleTap', () {
    late List<PhotoViewScaleState> states;
    late int doubleTaps;

    Future<void> pumpView(WidgetTester tester, {required bool fullScreen, bool disableScaleGestures = false}) async {
      states = [];
      doubleTaps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: PhotoView.customChild(
            childSize: const Size(1600, 900),
            onTapUp: (_, _, _) => taps++,
            scaleStateChangedCallback: states.add,
            disableScaleGestures: disableScaleGestures,
            onDoubleTap: fullScreen ? () => doubleTaps++ : null,
            child: const ColoredBox(color: Colors.teal),
          ),
        ),
      );
    }

    testWidgets('a video: the double tap calls it once and zooms nothing; a tap still fires once', (tester) async {
      await pumpView(tester, fullScreen: true);

      await doubleClickAt(tester, middle);
      await tester.pumpAndSettle();
      expect(doubleTaps, 1);
      expect(states, isEmpty, reason: 'no zoom');
      expect(taps, 0);

      await tester.tapAt(middle, kind: PointerDeviceKind.mouse);
      await tester.pump(kDoubleTapTimeout);
      expect(taps, 1);
      expect(doubleTaps, 1);
    });

    testWidgets('a view without scale gestures (the slideshow) still calls it', (tester) async {
      await pumpView(tester, fullScreen: true, disableScaleGestures: true);

      await doubleClickAt(tester, middle);
      await tester.pumpAndSettle();
      expect(doubleTaps, 1);
      expect(states, isEmpty);
    });

    testWidgets('without it, the double tap zooms as it always did', (tester) async {
      await pumpView(tester, fullScreen: false);

      await doubleClickAt(tester, middle, kind: PointerDeviceKind.touch);
      await tester.pumpAndSettle();
      expect(states, isNotEmpty, reason: 'the scale state moved on');
      expect(states.first, isNot(PhotoViewScaleState.initial));
    });
  });

  group('DesktopPageFullScreen', () {
    testWidgets('the window follows the page, and the page hears the window leave', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final container = ProviderContainer(overrides: [desktopWindowProvider.overrideWithValue(window)]);
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: _OwnFullScreenPage()),
        ),
      );
      final page = tester.state<_OwnFullScreenPageState>(find.byType(_OwnFullScreenPage));

      page.set(true);
      await tester.pump();
      expect(window.calls, [true]);
      expect(page.fullScreen, isTrue);

      // Escape, as DesktopShell does it
      await container.read(desktopFullScreenProvider.notifier).leave();
      await tester.pump();
      expect(window.calls, [true, false]);
      expect(page.fullScreen, isFalse, reason: 'the page left its own full screen with the window');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a phone: the window is never asked', (tester) async {
      final container = ProviderContainer(overrides: [desktopWindowProvider.overrideWithValue(window)]);
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: _OwnFullScreenPage()),
        ),
      );
      tester.state<_OwnFullScreenPageState>(find.byType(_OwnFullScreenPage)).set(true);
      await tester.pump();
      expect(window.calls, isEmpty);
    });
  });
}

/// A page with a full screen of its own, as the live view of a camera
class _OwnFullScreenPage extends ConsumerStatefulWidget {
  const _OwnFullScreenPage();

  @override
  ConsumerState<_OwnFullScreenPage> createState() => _OwnFullScreenPageState();
}

class _OwnFullScreenPageState extends ConsumerState<_OwnFullScreenPage> with DesktopPageFullScreen {
  bool fullScreen = false;

  void set(bool value) {
    setState(() => fullScreen = value);
    followDesktopFullScreen(value);
  }

  @override
  Widget build(BuildContext context) {
    listenDesktopFullScreen(() {
      if (fullScreen) {
        set(false);
      }
    });
    return Text(fullScreen ? 'full' : 'page');
  }
}
