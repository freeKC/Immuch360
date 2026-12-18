// Where the 360° player of a computer starts a video: where the viewer's player was when the user switched to the 360°
// view (openPanoramaVideo), kept until the player of that URL opens (DesktopSphericalVideoApi.open). The phones'
// native players have no such argument in their API; nothing takes it there, and one URL only is kept. With it, the
// last frame the viewer showed (video_still.dart), which the 360° player shows until its own first frame.

import 'dart:async';
import 'dart:ui' as ui;

/// The start of the next 360° player, for one URL
class SphericalStarts {
  SphericalStarts();

  static final instance = SphericalStarts();

  ({String url, Duration position})? _next;

  ({String url, ui.Image image})? _still;
  Timer? _stillTimer;

  /// How long a picture posted waits for the open of its URL, which takes it a few milliseconds later: one that no
  /// 360° player took by then (its open failed after the post) is disposed rather than kept until the next post
  static const stillKept = Duration(seconds: 10);

  /// The 360° player of [url] about to open shows [image] until its first frame; null keeps nothing. A picture not
  /// taken is disposed when another one is posted, or [stillKept] after it was.
  void postStill(String url, ui.Image? image) {
    dropStill();
    if (image != null) {
      _still = (url: url, image: image);
      _stillTimer = Timer(stillKept, dropStill);
    }
  }

  /// The picture posted for [url], once; null when nothing was posted for it. One posted for another URL is disposed,
  /// never given to a later open. The caller disposes what it took.
  ui.Image? takeStill(String url) {
    _stillTimer?.cancel();
    _stillTimer = null;
    final still = _still;
    _still = null;
    if (still == null) {
      return null;
    }
    if (still.url == url) {
      return still.image;
    }
    still.image.dispose();
    return null;
  }

  /// The 360° player did not open: the picture posted goes
  void dropStill() {
    _stillTimer?.cancel();
    _stillTimer = null;
    final still = _still;
    _still = null;
    still?.image.dispose();
  }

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
