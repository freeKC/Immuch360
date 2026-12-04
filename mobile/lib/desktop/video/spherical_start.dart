// Where the 360° player of a computer starts a video: where the viewer's player was when the user switched to the 360°
// view (openPanoramaVideo), kept until the player of that URL opens (DesktopSphericalVideoApi.open). The phones'
// native players have no such argument in their API; nothing takes it there, and one URL only is kept.

/// The start of the next 360° player, for one URL
class SphericalStarts {
  SphericalStarts();

  static final instance = SphericalStarts();

  ({String url, Duration position})? _next;

  /// The 360° player of [url] about to open starts at [position]
  void post(String url, Duration position) => _next = (url: url, position: position);

  /// Where the player of [url] starts, once: null when nothing was posted for it. A start posted for another URL is
  /// dropped, never given to a later open.
  Duration? take(String url) {
    final next = _next;
    _next = null;
    return next != null && next.url == url ? next.position : null;
  }
}
