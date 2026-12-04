// The 360° player of a computer starts where the viewer was (queue of desktop build 39: it started again from 0:00).
// The viewer posts the position for the URL it opens; the open of that URL takes it, once.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/platform/desktop_spherical_video_api.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/spherical_player_route.dart';
import 'package:immich_mobile/desktop/video/spherical_start.dart';
import 'package:immich_mobile/platform/spherical_video_api.g.dart';

void main() {
  test('a start is taken once, and only for its URL', () {
    final starts = SphericalStarts()..post('file:///a.mp4', const Duration(seconds: 7));
    expect(starts.take('file:///b.mp4'), isNull);
    starts.post('file:///a.mp4', const Duration(seconds: 7));
    expect(starts.take('file:///a.mp4'), const Duration(seconds: 7));
    expect(starts.take('file:///a.mp4'), isNull);
  });

  testWidgets('the open of a computer gives the player the start posted for its URL', (tester) async {
    final available = desktopVideoAvailable;
    desktopVideoAvailable = true;
    addTearDown(() => desktopVideoAvailable = available);
    final navigator = GlobalKey<NavigatorState>();
    final opened = <SphericalPlayerArgs>[];
    final starts = SphericalStarts();
    final api = DesktopSphericalVideoApi(
      navigator: () => navigator,
      starts: starts,
      route: (args) {
        opened.add(args);
        return MaterialPageRoute<void>(builder: (_) => const SizedBox());
      },
    );
    await tester.pumpWidget(MaterialApp(navigatorKey: navigator, home: const SizedBox()));

    Future<void> open(String url) =>
        api.open(url, const {}, 'x.mp4', null, null, StereoLayout.mono, const {}, SphereCoverage.full, null, null);
    starts.post('file:///a.mp4', const Duration(seconds: 7));
    await open('file:///a.mp4');
    await open('file:///a.mp4');
    await tester.pumpAndSettle();

    expect(opened.map((args) => args.startAt), [const Duration(seconds: 7), null]);
  });
}
