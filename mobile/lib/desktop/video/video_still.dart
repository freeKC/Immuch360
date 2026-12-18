// The last frame of a flat video of a computer, kept as a picture while the 360° player opens its own (the black second
// of the Windows session of 1 Dec 2026, store/m2/release-57/video-viewer.md item 2): the viewer's player stops before
// the 360° page opens the file in a player of the pool, and that page had nothing to show until its first frame. The
// video view on screen (desktop_video_view.dart) lends what it draws to the page that owns its player; the openers
// (openPanoramaVideo, openSphericalVideoUrl) take the picture before they stop that player, hand it to the 360° player
// with its start (spherical_start.dart), and the 360° page shows it until its own first frame
// (spherical_player_route.dart).

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';

final _log = Logger('VideoStill');

/// Draws what a video view shows now into a picture, null when it shows no frame
typedef VideoStillGrab = Future<ui.Image?> Function();

/// The video views that lend what they show, by the owner of their player (the page's VideoPlayerNotifier)
class DesktopVideoStills {
  DesktopVideoStills();

  static final instance = DesktopVideoStills();

  final _grabs = Map<Object, VideoStillGrab>.identity();

  /// The view of [owner]'s player shows its frames through [grab] until [takeBack]
  void lend(Object owner, VideoStillGrab grab) => _grabs[owner] = grab;

  /// The view of [owner]'s player is gone: [grab] is no longer lent (another view's is kept)
  void takeBack(Object owner, VideoStillGrab grab) {
    // A tear off of the same method of the same view is equal, not always identical
    if (_grabs[owner] == grab) {
      _grabs.remove(owner);
    }
  }

  /// Whether a view lends to [owner], for the tests
  @visibleForTesting
  bool lends(Object owner) => _grabs.containsKey(owner);

  /// The longest wait for the picture: the opener awaits it before it stops the viewer's player, so a readback that
  /// never ended would keep the 360° view from opening. Past it the view opens black, as before the still.
  static const grabLimit = Duration(milliseconds: 500);

  /// What the view of [owner]'s player shows now, null when no view of it is on screen, it shows no frame, or the
  /// picture did not come within [grabLimit] (one that comes later is disposed)
  Future<ui.Image?> grab(Object? owner) async {
    final grab = owner == null ? null : _grabs[owner];
    if (grab == null) {
      return null;
    }
    final watch = Stopwatch()..start();
    // A Completer and a Timer rather than Future.timeout, which in the tests left the error of a grab that failed at
    // once unhandled
    final result = Completer<ui.Image?>();
    var tooLate = false;
    final limit = Timer(grabLimit, () {
      tooLate = true;
      result.complete(null);
    });
    unawaited(
      Future.sync(grab).then(
        (image) {
          if (tooLate) {
            image?.dispose();
          } else {
            limit.cancel();
            result.complete(image);
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!tooLate) {
            limit.cancel();
            result.completeError(error, stackTrace);
          }
        },
      ),
    );
    try {
      final image = await result.future;
      if (tooLate) {
        _log.fine('The flat frame did not come within ${grabLimit.inMilliseconds} ms: none kept');
        return null;
      }
      _log.fine(
        image == null
            ? 'No flat frame to keep (${watch.elapsedMilliseconds} ms)'
            : 'The flat frame kept, ${image.width} x ${image.height}, in ${watch.elapsedMilliseconds} ms',
      );
      return image;
    } catch (error) {
      _log.fine('The flat frame could not be kept: $error');
      return null;
    }
  }
}

/// What the RepaintBoundary of [key] shows now, at [pixelRatio] pixels a logical pixel (the window's: the picture is
/// as sharp as the window showed it); null when it is not laid out. A texture of a player is drawn into it as the
/// window draws it.
Future<ui.Image?> grabRepaintBoundary(GlobalKey key, {required double pixelRatio}) async {
  final boundary = key.currentContext?.findRenderObject();
  if (boundary is! RenderRepaintBoundary || !boundary.attached || !boundary.hasSize || boundary.size.isEmpty) {
    return null;
  }
  return boundary.toImage(pixelRatio: pixelRatio);
}
