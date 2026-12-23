// The splat viewer of the Android phones and tablets (lot SV6): SplatViewerActivity opened and closed through pigeon,
// how it closed told back; the same activity with its light purpose for the page of a sending by light (lot VQ1), and
// what the display of a TV says for the log of a sending (lot VQ-TV-SEND).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/rate_app.dart';
import 'package:immich_mobile/domain/services/rate_app.service.dart';
import 'package:immich_mobile/domain/services/splat_viewer_host.dart';
import 'package:immich_mobile/infrastructure/splat/pigeon_splat_viewer_host.dart';
import 'package:immich_mobile/platform/splat_viewer_api.g.dart';

class _Api extends SplatViewerApi {
  _Api({this.fails = false, this.major = 133});

  final bool fails;
  final int major;
  final opened = <(String, String, int)>[];
  final light = <(String, String, int, bool)>[];
  int closes = 0;

  @override
  Future<void> openLight(String pageUrl, String title, int viewing, bool raiseBrightness) async {
    if (fails) {
      throw Exception('no activity');
    }
    light.add((pageUrl, title, viewing, raiseBrightness));
  }

  @override
  Future<void> open(String pageUrl, String title, int viewing) async {
    if (fails) {
      throw Exception('no activity');
    }
    opened.add((pageUrl, title, viewing));
  }

  @override
  Future<void> close() async => closes++;

  @override
  Future<int> webViewMajorVersion() async => fails ? throw Exception('no WebView') : major;

  @override
  Future<String> displayModes() async =>
      fails ? throw Exception('no display') : 'mode 3840x2160 at 60.0 Hz (id 1); offers 3840x2160 at 60.0 Hz';
}

/// What the rating invitation is told of the viewings
class _Rate implements RateAppService {
  final told = <String>[];

  @override
  void viewingOpened(RateAppViewing kind) => told.add('opened ${kind.name}');

  @override
  void viewingClosed(RateAppViewing kind, {bool normal = true}) => told.add('closed ${kind.name}');

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  final page = Uri.parse('http://127.0.0.1:41000/token/0123456789abcdef0123456789abcdef/index.html');

  group('the page of a sending by light', () {
    test('the activity with its light purpose and the brightness switch; how it closed ends it', () async {
      final api = _Api();
      final host = PigeonSplatViewerHost(api: api, listen: false);
      var ended = host.openLight(page, title: 'Send by light', raiseBrightness: false);
      await pumpEventQueue();
      expect(api.light, [(page.toString(), 'Send by light', 1, false)]);
      expect(api.opened, isEmpty, reason: 'not the splat viewer');
      host.onActivityClosed('user', 1);
      expect(await ended, SplatHostClosed.user);

      ended = host.openLight(page, title: 'Send by light', raiseBrightness: true);
      await pumpEventQueue();
      host.onActivityClosed('noWebView', 2);
      expect(await ended, SplatHostClosed.noWebView, reason: 'a WebView older than 97');
      expect(api.light.last.$4, isTrue);
    });

    test("what the TV's display says, for the log; nothing when it cannot be asked", () async {
      expect(
        await PigeonSplatViewerHost(api: _Api(), listen: false).displayModes(),
        'mode 3840x2160 at 60.0 Hz (id 1); offers 3840x2160 at 60.0 Hz',
      );
      expect(await PigeonSplatViewerHost(api: _Api(fails: true), listen: false).displayModes(), isNull);
    });

    test('a page of light is no splat viewing for the rating invitation', () async {
      final rate = _Rate();
      RateAppSignals.register(rate);
      addTearDown(() => RateAppSignals.register(null));
      final host = PigeonSplatViewerHost(api: _Api(), listen: false);
      final ended = host.openLight(page, title: 'Send by light', raiseBrightness: true);
      await pumpEventQueue();
      host.onActivityClosed('user', 1);
      expect(await ended, SplatHostClosed.user);
      expect(rate.told, isEmpty);

      final viewing = host.open(page, title: 'cactus.spz');
      await pumpEventQueue();
      host.onActivityClosed('user', 2);
      await viewing;
      expect(rate.told, ['opened splat', 'closed splat']);
    });

    test('an activity that does not open ends the sending as an error; nothing to read of the scale', () async {
      final host = PigeonSplatViewerHost(api: _Api(fails: true), listen: false);
      expect(await host.openLight(page, title: 'Send by light', raiseBrightness: true), SplatHostClosed.error);
      expect(await host.displayScale(), isNull);
    });
  });

  test('opens the activity on the page with the name of the file and the number of the viewing', () async {
    final api = _Api();
    final host = PigeonSplatViewerHost(api: api, listen: false);
    final ended = host.open(page, title: 'cactus.spz');
    await pumpEventQueue();
    await host.close();
    host.onActivityClosed('user', 1);

    expect(await ended, SplatHostClosed.user);
    expect(api.opened, [(page.toString(), 'cactus.spz', 1)]);
    expect(api.closes, 1);
  });

  test('how the activity closed ends its viewing', () async {
    final host = PigeonSplatViewerHost(api: _Api(), listen: false);
    final ends = <SplatHostClosed>[];
    var viewing = 0;
    for (final reason in ['user', 'rendererGone', 'noWebView', 'error', 'something new']) {
      final ended = host.open(page, title: 'a.spz');
      await pumpEventQueue();
      host.onActivityClosed(reason, ++viewing);
      ends.add(await ended);
    }

    expect(ends, [
      SplatHostClosed.user,
      SplatHostClosed.rendererGone,
      SplatHostClosed.noWebView,
      SplatHostClosed.error,
      SplatHostClosed.user,
    ]);
  });

  test('a new viewing ends the one still open; a late closing of an earlier viewing never ends the new one', () async {
    final host = PigeonSplatViewerHost(api: _Api(), listen: false);
    final first = host.open(page, title: 'a.spz');
    await pumpEventQueue();
    var secondEnded = false;
    final second = host.open(page, title: 'b.spz');
    unawaited(second.then((_) => secondEnded = true));
    await pumpEventQueue();
    expect(await first, SplatHostClosed.user);

    // The first activity's onDestroy, told after the second opened
    host.onActivityClosed('rendererGone', 1);
    await pumpEventQueue();
    expect(secondEnded, isFalse);

    host.onActivityClosed('user', 2);
    expect(await second, SplatHostClosed.user);
  });

  test('an activity that does not open says error; a WebView that cannot be asked counts as none', () async {
    final host = PigeonSplatViewerHost(api: _Api(fails: true), listen: false);
    expect(await host.open(page, title: 'a.spz'), SplatHostClosed.error);
    expect(await host.webViewMajorVersion(), 0);
    expect(await PigeonSplatViewerHost(api: _Api(major: 91), listen: false).webViewMajorVersion(), 91);
  });
}
