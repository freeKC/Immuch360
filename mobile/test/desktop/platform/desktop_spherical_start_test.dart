// The 360° player of a computer starts where the viewer was (queue of desktop build 39: it started again from 0:00).
// The viewer posts the position for the URL it opens; the open of that URL takes it, once. With it, the last frame the
// viewer showed (the black second of the Windows session of 1 Dec 2026), which the player shows until its own first
// frame: taken once, for its URL; one not taken is disposed, at the next post or after a few seconds.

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

  testWidgets('a still is taken once and only for its URL; one not taken is disposed', (tester) async {
    final images = (await tester.runAsync(() async {
      return [for (var i = 0; i < 3; i++) await createTestImage(width: 16, height: 9, cache: false)];
    }))!;
    final starts = SphericalStarts()..postStill('file:///a.mp4', images[0]);
    expect(starts.takeStill('file:///b.mp4'), isNull);
    expect(images[0].debugDisposed, isTrue, reason: 'never given to a later open');
    starts.postStill('file:///a.mp4', images[1]);
    expect(starts.takeStill('file:///a.mp4'), same(images[1]));
    expect(starts.takeStill('file:///a.mp4'), isNull);
    expect(images[1].debugDisposed, isFalse, reason: 'the player that took it disposes it');
    starts.postStill('file:///a.mp4', images[2]);
    starts.postStill('file:///a.mp4', null);
    expect(images[2].debugDisposed, isTrue, reason: 'replaced by nothing');
    expect(starts.takeStill('file:///a.mp4'), isNull);
    images[1].dispose();
  });

  // A still the 360° player never took (its open failed somewhere after the post, or the page went) would hold a
  // window sized picture, up to about 33 MB at 4K, until the next post
  testWidgets('a still nobody takes is disposed 10 s after it was posted', (tester) async {
    final image = (await tester.runAsync(() => createTestImage(width: 16, height: 9, cache: false)))!;
    final starts = SphericalStarts()..postStill('file:///a.mp4', image);
    await tester.pump(const Duration(milliseconds: 9999));
    expect(image.debugDisposed, isFalse, reason: 'the open may still take it');
    await tester.pump(const Duration(milliseconds: 1));
    expect(image.debugDisposed, isTrue);
    expect(starts.takeStill('file:///a.mp4'), isNull, reason: 'the 360° player then opens black, as before');
  });

  testWidgets('the open of a computer gives the player the still posted for its URL', (tester) async {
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
    final still = (await tester.runAsync(() => createTestImage(width: 16, height: 9, cache: false)))!;

    Future<void> open(String url) =>
        api.open(url, const {}, 'x.mp4', null, null, StereoLayout.mono, const {}, SphereCoverage.full, null, null);
    starts.postStill('file:///a.mp4', still);
    await open('file:///a.mp4');
    await open('file:///a.mp4');
    await tester.pumpAndSettle();

    expect(opened.map((args) => args.still), [same(still), null]);
    still.dispose();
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
