// The page of a sending by light on iPhone and iPad (lot VQ5-IOS-SEND): LightPageViewController opened and closed
// through pigeon, how it closed told back (swiped down or closed by the app, the app in the background, WebKit's
// process gone, a page that did not load), the screen read for D19, and the oldest iOS whose WebKit shows the page.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_rules.dart';
import 'package:immich_mobile/domain/services/splat_viewer_host.dart';
import 'package:immich_mobile/infrastructure/light_send/pigeon_light_page_host.dart';
import 'package:immich_mobile/platform/light_page_api.g.dart';

class _Api extends LightPageHostApi {
  _Api({this.fails = false, this.version = '26.2', this.scale = 3, this.nativeScale = 3});

  final bool fails;
  final String version;
  final double scale;
  final double nativeScale;
  final opened = <(String, int, bool)>[];
  int closes = 0;

  @override
  Future<void> open(String pageUrl, int viewing, bool raiseBrightness) async {
    if (fails) {
      throw Exception('no view controller');
    }
    opened.add((pageUrl, viewing, raiseBrightness));
  }

  @override
  Future<void> close() async => closes++;

  @override
  Future<LightPageScreen> screen() async => fails
      ? throw Exception('no screen')
      : LightPageScreen(
          scale: scale,
          nativeScale: nativeScale,
          nativeWidth: 1170,
          nativeHeight: 2532,
          systemVersion: version,
        );
}

void main() {
  final page = Uri.parse('http://127.0.0.1:41000/token/0123456789abcdef0123456789abcdef/index.html');

  test('the page full screen with the brightness switch; swiped down, it ends as the user closed it', () async {
    final api = _Api();
    final host = PigeonLightPageHost(api: api, listen: false);
    var ended = host.openLight(page, title: 'Send by light', raiseBrightness: false);
    await pumpEventQueue();
    expect(api.opened, [(page.toString(), 1, false)]);
    host.onPageClosed('user', 1);
    expect(await ended, SplatHostClosed.user);

    ended = host.openLight(page, title: 'Send by light', raiseBrightness: true);
    await pumpEventQueue();
    expect(api.opened.last, (page.toString(), 2, true));
    await host.close();
    expect(api.closes, 1);
    host.onPageClosed('user', 2);
    expect(await ended, SplatHostClosed.user);
  });

  test('the app in the background closes the page, as the user would: no error is said', () async {
    final host = PigeonLightPageHost(api: _Api(), listen: false);
    final ended = host.openLight(page, title: 'Send by light', raiseBrightness: true);
    await pumpEventQueue();
    host.onPageClosed('background', 1);
    expect(await ended, SplatHostClosed.user);
  });

  test("WebKit's process gone, a page that did not load, a reason not known: the sending failed", () async {
    expect(lightPageClosedOf('rendererGone'), SplatHostClosed.rendererGone);
    expect(lightPageClosedOf('error'), SplatHostClosed.error);
    expect(lightPageClosedOf('noWebView'), SplatHostClosed.noWebView);
    expect(lightPageClosedOf('something new'), SplatHostClosed.error);
    final host = PigeonLightPageHost(api: _Api(), listen: false);
    final ended = host.openLight(page, title: 'Send by light', raiseBrightness: true);
    await pumpEventQueue();
    host.onPageClosed('rendererGone', 1);
    expect(await ended, SplatHostClosed.rendererGone);
  });

  test('a page that cannot be shown ends at once as an error', () async {
    final host = PigeonLightPageHost(api: _Api(fails: true), listen: false);
    expect(await host.openLight(page, title: 'Send by light', raiseBrightness: true), SplatHostClosed.error);
  });

  test('the closing of an earlier page, told late, never ends the next one', () async {
    final host = PigeonLightPageHost(api: _Api(), listen: false);
    final first = host.openLight(page, title: 'Send by light', raiseBrightness: true);
    await pumpEventQueue();
    final second = host.openLight(page, title: 'Send by light', raiseBrightness: true);
    expect(await first, SplatHostClosed.user, reason: 'the first ends when the second opens');
    host.onPageClosed('user', 1);
    var done = false;
    unawaited(second.then((_) => done = true));
    await pumpEventQueue();
    expect(done, isFalse);
    host.onPageClosed('user', 2);
    expect(await second, SplatHostClosed.user);
  });

  test("the screen for D19: UIScreen's scale and native scale, as the sheet's rule reads them", () async {
    expect(lightScaleOf(await PigeonLightPageHost(api: _Api(), listen: false).displayScale()), LightScale.exact);
    final zoomed = PigeonLightPageHost(api: _Api(nativeScale: 3.65625), listen: false);
    expect(lightScaleOf(await zoomed.displayScale()), LightScale.resamples);
    expect(await zoomed.displayScale(), {
      'system': 'ios',
      'scale': 3.0,
      'nativeScale': 3.65625,
      'nativeWidth': 1170,
      'nativeHeight': 2532,
    });
    expect(await PigeonLightPageHost(api: _Api(fails: true), listen: false).displayScale(), isNull);
  });

  test('the oldest iOS that shows the page, and the versions below it', () async {
    final floor = '${lightSendMinIos.major}.${lightSendMinIos.minor}';
    expect(lightPageSystemShows(floor), isTrue);
    expect(lightPageSystemShows('${lightSendMinIos.major}.${lightSendMinIos.minor}.1'), isTrue);
    expect(lightPageSystemShows('${lightSendMinIos.major + 8}.0'), isTrue);
    expect(lightPageSystemShows('${lightSendMinIos.major - 1}.7'), isFalse);
    expect(lightPageSystemShows('15.0'), isFalse, reason: 'the lowest iOS of the app: no WebKit for the page');
    expect(lightPageSystemShows(''), isFalse);
    expect(lightPageSystemShows('x'), isFalse);
    expect(await PigeonLightPageHost(api: _Api(version: floor), listen: false).showsPage(), isTrue);
    expect(await PigeonLightPageHost(api: _Api(version: '15.8'), listen: false).showsPage(), isFalse);
    expect(await PigeonLightPageHost(api: _Api(fails: true), listen: false).showsPage(), isFalse);
  });
}
