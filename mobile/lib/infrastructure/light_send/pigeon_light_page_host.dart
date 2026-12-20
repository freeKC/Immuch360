// The page of a sending by light on iPhone and iPad (lot VQ5-IOS-SEND, plan of 20 December 2026, M5):
// LightPageViewController, a WKWebView full screen opened through pigeon (pigeon/light_page_api.dart), as
// SplatViewerActivity with its light purpose on Android. The page talks to the app over HTTP through the media bridge;
// the view controller only says how it closed, and what the screen is (D19: Display Zoom resamples the page).

import 'dart:async';

import 'package:immich_mobile/domain/services/light_send/light_send_service.dart';
import 'package:immich_mobile/domain/services/splat_viewer_host.dart';
import 'package:immich_mobile/platform/light_page_api.g.dart';
import 'package:logging/logging.dart';

final _log = Logger('LightPageViewController');

/// The oldest iOS whose WebKit shows the page (its CSP keyword 'wasm-unsafe-eval', VORQALUX's module Worker): the
/// lowest simulator runtime of the free CI runners where the page ran (immuch360-ios-light-sim.yml, run 50676218457 of
/// 20 December 2026: iOS 18.5, 18.6, 26.0.1 to 26.2 and 27; nothing older on the runners' images). Below it, "This device
/// has no web view recent enough to send by light."
const lightSendMinIos = (major: 18, minor: 5);

/// Whether iOS [version] ("18.6", "26.2.1") is [lightSendMinIos] or later; a version that cannot be read is not
bool lightPageSystemShows(String version) {
  final parts = version.split('.').map(int.tryParse).toList();
  final major = parts.isEmpty ? null : parts[0];
  if (major == null) {
    return false;
  }
  final minor = parts.length > 1 ? parts[1] ?? 0 : 0;
  return major > lightSendMinIos.major || (major == lightSendMinIos.major && minor >= lightSendMinIos.minor);
}

/// The reading of the screen the sheet's rule takes (lightScaleOf, system "ios")
Map<Object?, Object?> lightPageScaleReading(LightPageScreen screen) => {
  'system': 'ios',
  'scale': screen.scale,
  'nativeScale': screen.nativeScale,
  'nativeWidth': screen.nativeWidth,
  'nativeHeight': screen.nativeHeight,
};

/// How a closing told by the view controller ends the sending
SplatHostClosed lightPageClosedOf(String reason) => switch (reason) {
  // The user swiped the page down, or the app closed it; the app left the screen: the page closed with it, as asked
  'user' || 'background' => SplatHostClosed.user,
  'rendererGone' => SplatHostClosed.rendererGone,
  'noWebView' => SplatHostClosed.noWebView,
  _ => SplatHostClosed.error,
};

/// See the top of this file
class PigeonLightPageHost implements LightSendHost {
  /// [listen] false leaves the events of the view controller to the tests, which call [onPageClosed]
  PigeonLightPageHost({LightPageHostApi? api, bool listen = true}) : _api = api ?? LightPageHostApi() {
    if (listen) {
      LightPageEvents.setUp(_PageEvents(this));
    }
  }

  final LightPageHostApi _api;

  /// The number of the last viewing opened, and its end
  int _viewing = 0;
  Completer<SplatHostClosed>? _ended;

  /// Whether this iPhone or iPad shows the page: its iOS is [lightSendMinIos] or later
  Future<bool> showsPage() async {
    try {
      final screen = await _api.screen();
      final shows = lightPageSystemShows(screen.systemVersion);
      if (!shows) {
        _log.info('iOS ${screen.systemVersion} is older than the page needs');
      }
      return shows;
    } catch (error) {
      _log.warning('Could not read the version of iOS: $error');
      return false;
    }
  }

  @override
  Future<SplatHostClosed> openLight(Uri pageUrl, {required String title, required bool raiseBrightness}) async {
    // A page still open ends now, as the user's: the view controller shows the new one instead
    _end(SplatHostClosed.user);
    final viewing = ++_viewing;
    final ended = Completer<SplatHostClosed>();
    _ended = ended;
    try {
      await _api.open(pageUrl.toString(), viewing, raiseBrightness);
    } catch (error) {
      _log.warning('The light page did not open: $error');
      _end(SplatHostClosed.error);
    }
    return ended.future;
  }

  @override
  Future<void> close() async {
    try {
      await _api.close();
    } catch (error) {
      _log.fine('The light page did not close: $error');
    }
  }

  /// UIScreen's scale and native scale (D19 of the plan: Display Zoom and the Plus models resample the page)
  @override
  Future<Map<Object?, Object?>?> displayScale() async {
    try {
      return lightPageScaleReading(await _api.screen());
    } catch (error) {
      _log.warning('Could not read the screen: $error');
      return null;
    }
  }

  /// The page of the viewing [viewing] closed for [reason]; the closing of an earlier viewing, told late, is only
  /// logged
  void onPageClosed(String reason, int viewing) {
    _log.info('The light page closed: $reason');
    if (viewing != _viewing) {
      _log.fine('That was the viewing $viewing; the viewing $_viewing goes on');
      return;
    }
    _end(lightPageClosedOf(reason));
  }

  void _end(SplatHostClosed how) {
    final ended = _ended;
    _ended = null;
    if (ended != null && !ended.isCompleted) {
      ended.complete(how);
    }
  }
}

class _PageEvents implements LightPageEvents {
  const _PageEvents(this._host);

  final PigeonLightPageHost _host;

  @override
  void closed(String reason, int viewing) => _host.onPageClosed(reason, viewing);
}
