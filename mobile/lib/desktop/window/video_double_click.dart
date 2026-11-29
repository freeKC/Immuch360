// A double click on a video, on a computer (29 November 2026): the window goes full screen, a double click again
// leaves it. The same full screen as F11, F and the full screen button (full_screen.dart): the window covers the
// screen it is on, without its title bar nor the taskbar, and leaving it gives back the window as it was. A video never
// zooms on a double click; a photo keeps the zoom of desktop_photo_zoom.dart.
//
// Where the players take it:
// - the asset viewer and the slideshow: the double tap of PhotoView (PhotoView.onDoubleTap), in place of its zoom;
// - the share and media server page, the memories and the Spatial 2.5D page: [DesktopVideoDoubleClick] over the
//   picture, never over the controls, so that a button still answers at once;
// - the 360° player: its own gesture layer, with the turn of the view;
// - the live view of a camera: its own full screen, which takes the window with it ([DesktopPageFullScreen]).
// A single click keeps what it did (the bars, play and pause, the next memory), once, after the time Flutter gives a
// second click (kDoubleTapTimeout, as the 360° player and the photos already waited). The touch screen of a computer
// does the same with a double tap. Phones, tablets, the TV and the Quest have none of this.

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/desktop/window/full_screen.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';

/// What a double click on a video does on a computer: full screen on, or off, from the page of [context] (a viewer
/// that leaves takes full screen with it, see full_screen.dart)
void toggleDesktopVideoFullScreen(BuildContext context, WidgetRef ref) =>
    unawaited(ref.read(desktopFullScreenProvider.notifier).toggle(from: ModalRoute.of(context)));

/// The double tap of PhotoView for [isVideo] on a computer (PhotoView.onDoubleTap): full screen, never the zoom; null
/// elsewhere and for a photo, which keep their zoom
VoidCallback? desktopVideoDoubleTapOf(BuildContext context, WidgetRef ref, {required bool isVideo}) =>
    CurrentPlatform.isDesktop && isVideo ? () => toggleDesktopVideoFullScreen(context, ref) : null;

/// Over the picture of a video on a computer: a double click toggles full screen ([onDoubleClick] in its place). The
/// page counts as a viewer while it is there (as with the full screen button): leaving it leaves full screen. [child]
/// alone on the other devices. Put it under the controls, never around them: the buttons would wait for a second click.
class DesktopVideoDoubleClick extends ConsumerStatefulWidget {
  const DesktopVideoDoubleClick({super.key, required this.child, this.enabled = true, this.onDoubleClick});

  final Widget child;

  /// Off: a double click does nothing here (a photo of the memories, a video that failed)
  final bool enabled;

  /// What a double click does in place of the window's full screen
  final VoidCallback? onDoubleClick;

  @override
  ConsumerState<DesktopVideoDoubleClick> createState() => _DesktopVideoDoubleClickState();
}

class _DesktopVideoDoubleClickState extends ConsumerState<DesktopVideoDoubleClick> {
  late final DesktopFullScreen? _fullScreen = CurrentPlatform.isDesktop
      ? ref.read(desktopFullScreenProvider.notifier)
      : null;
  ModalRoute<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final fullScreen = _fullScreen;
    final route = ModalRoute.of(context);
    if (fullScreen == null || route == _route) {
      return;
    }
    final previous = _route;
    if (previous != null) {
      fullScreen.detachViewer(previous);
    }
    _route = route;
    if (route != null) {
      fullScreen.attachViewer(route);
    }
  }

  @override
  void dispose() {
    final route = _route;
    if (route != null) {
      _fullScreen?.detachViewer(route);
    }
    super.dispose();
  }

  void _onDoubleClick() {
    // Again: a page that rebuilt this layer elsewhere (the live view of a camera, in and out of its full screen) had
    // the old one take its route away as it went
    final route = _route;
    if (route != null) {
      _fullScreen?.attachViewer(route);
    }
    final instead = widget.onDoubleClick;
    if (instead != null) {
      instead();
      return;
    }
    toggleDesktopVideoFullScreen(context, ref);
  }

  @override
  Widget build(BuildContext context) {
    if (_fullScreen == null) {
      return widget.child;
    }
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        DoubleTapGestureRecognizer: GestureRecognizerFactoryWithHandlers<DoubleTapGestureRecognizer>(
          () => DoubleTapGestureRecognizer(debugOwner: this),
          (recognizer) => recognizer.onDoubleTap = widget.enabled ? _onDoubleClick : null,
        ),
      },
      child: widget.child,
    );
  }
}

/// A page with a full screen of its own (the live view of a camera): on a computer the window follows it, full screen
/// with it ([follow]), and the page leaves its own when the window leaves (Escape, the back button of the mouse, the
/// green button of macOS), through [onWindowLeft]. Nothing on the other devices.
mixin DesktopPageFullScreen<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  /// The window full screen with the page, or not
  void followDesktopFullScreen(bool fullScreen) {
    if (!CurrentPlatform.isDesktop) {
      return;
    }
    final window = ref.read(desktopFullScreenProvider.notifier);
    unawaited(fullScreen ? window.enter(from: ModalRoute.of(context)) : window.leave());
  }

  /// To call in build: [onWindowLeft] runs when the window leaves full screen by itself
  void listenDesktopFullScreen(VoidCallback onWindowLeft) {
    if (!CurrentPlatform.isDesktop) {
      return;
    }
    ref.listen<bool>(desktopFullScreenProvider, (was, now) {
      if (was == true && !now) {
        onWindowLeft();
      }
    });
  }
}
