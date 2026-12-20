import 'package:pigeon/pigeon.dart';

// The page of a sending by light on iPhone and iPad (lot VQ5-IOS-SEND, plan of 20 December 2026, M5): a WKWebView full
// screen (LightPageViewController) that shows the page the app serves on its media bridge
// (http://127.0.0.1:<port>/<token>/<session>/index.html), as SplatViewerActivity does with its light purpose on Android.
// The page talks to the app over HTTP, so this API only opens it, closes it, reads the screen and tells how it closed.
// iOS only: Android has SplatViewerApi, the computers their window (pigeon-not-on-desktop.json).
@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/platform/light_page_api.g.dart',
    swiftOut: 'ios/Runner/Core/LightPage.g.swift',
    // PigeonError is already declared by Messages.g.swift in the same Runner target
    swiftOptions: SwiftOptions(includeErrorClass: false),
    dartOptions: DartOptions(),
    dartPackageName: 'immich_mobile',
  ),
)
/// What iOS says of the screen and of itself before the page opens
class LightPageScreen {
  const LightPageScreen({
    required this.scale,
    required this.nativeScale,
    required this.nativeWidth,
    required this.nativeHeight,
    required this.systemVersion,
  });

  /// UIScreen.scale: the points of the app's drawing to its pixels
  final double scale;

  /// UIScreen.nativeScale: the points to the panel's own pixels; it differs from [scale] when the screen resamples
  /// what it shows (Display Zoom, the Plus models)
  final double nativeScale;

  /// UIScreen.nativeBounds, in the panel's pixels
  final int nativeWidth;
  final int nativeHeight;

  /// The version of iOS (or iPadOS), "18.6", whose WebKit shows the page
  final String systemVersion;
}

@HostApi()
abstract class LightPageHostApi {
  /// Shows [pageUrl] full screen as the viewing number [viewing]: the status bar and the home indicator hidden, the
  /// screen kept on, its brightness at full while it shows when [raiseBrightness] (given back at the close); only the
  /// URLs of its folder load in it. "Choose another file" of the element and a file dropped on it are answered by the
  /// page script of the host (window.immuchChooserRefused()), never by the system's picker.
  void open(String pageUrl, int viewing, bool raiseBrightness);

  /// Closes the page when it is open
  void close();

  /// The screen and the system, read on the main thread
  LightPageScreen screen();
}

@FlutterApi()
abstract class LightPageEvents {
  /// The page of the viewing number [viewing] closed: "user" (swiped down, or closed by the app), "background" (the
  /// app left the screen: a suspended page never resumes by itself), "rendererGone" (WebKit's process ended), or
  /// "error" (the page did not load, or another page was being shown). A late closing of an earlier viewing never ends
  /// the current one.
  void closed(String reason, int viewing);
}
