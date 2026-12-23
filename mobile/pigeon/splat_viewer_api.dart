import 'package:pigeon/pigeon.dart';

// The splat viewer of the Android phones and tablets (lot SV6 of the splat viewer): SplatViewerActivity, a WebView that
// shows the page the app serves on its media bridge (http://127.0.0.1:<port>/<token>/<session>/index.html). The page
// talks to the app over HTTP, so this API only opens, closes and tells how the viewer closed. The computers show the
// page through desktop_webview_window and never call it (pigeon-not-on-desktop.json); iOS comes with its own lot.
@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/platform/splat_viewer_api.g.dart',
    kotlinOut: 'android/app/src/main/kotlin/app/alextran/immich/splatviewer/SplatViewer.g.kt',
    kotlinOptions: KotlinOptions(package: 'app.alextran.immich.splatviewer'),
    dartOptions: DartOptions(),
    dartPackageName: 'immich_mobile',
  ),
)
@HostApi()
abstract class SplatViewerApi {
  /// Shows [pageUrl] full screen, titled [title], as the viewing number [viewing]; only the URLs of its folder load in
  /// it
  void open(String pageUrl, String title, int viewing);

  /// Shows [pageUrl], the page of a sending by light (lot VQ1), with the light purpose: full screen, bars hidden,
  /// the screen kept on, the window's brightness raised to full when [raiseBrightness]; it needs Android System
  /// WebView 97 (the page's CSP keyword 'wasm-unsafe-eval'), else it closes with "noWebView". Back closes it.
  void openLight(String pageUrl, String title, int viewing, bool raiseBrightness);

  /// Closes the viewer when it is open
  void close();

  /// The major version of the Android System WebView the app would use, 0 when there is none
  int webViewMajorVersion();

  /// The bytes free for the app on the drive of [folder] (StatFs.availableBytes), -1 when they cannot be read: the
  /// splat viewer checks the room for a copy and a reduction before it starts
  int freeBytes(String folder);

  /// What the default display says (Display.getMode and Display.getSupportedModes), in one line for the log of a
  /// sending by light on a TV (lot VQ-TV-SEND): "mode 3840x2160 at 60.0 Hz (id 1); offers 3840x2160 at 60.0, 50.0 Hz,
  /// ...". Read only: no mode is ever asked for.
  String displayModes();
}

@FlutterApi()
abstract class SplatViewerEvents {
  /// The viewer of the viewing number [viewing] closed: "user", "rendererGone", "noWebView" or "error". A late
  /// closing of an earlier viewing never ends the current one.
  void closed(String reason, int viewing);
}
