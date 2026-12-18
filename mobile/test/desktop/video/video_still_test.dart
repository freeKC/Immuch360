// The last frame of a flat video of a computer, kept while the 360° player opens its own (video_still.dart; the black
// second of the Windows session of 1 Dec 2026): the video view on screen lends what it shows to the owner of its
// player, the opener takes it before that player stops, a view that went is no longer asked, a view without a frame
// of a player gives nothing, and a grab that does not end in time gives nothing either.

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/desktop/video/desktop_video_view.dart';
import 'package:immich_mobile/desktop/video/video_still.dart';
import 'package:immich_mobile/desktop/video/xr/headset_view.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';

import 'fake_playback_engine.dart';

void main() {
  testWidgets('a view lends its frame to the owner of its player; the one taken back is no longer asked', (
    tester,
  ) async {
    final stills = DesktopVideoStills();
    final owner = Object();
    final image = (await tester.runAsync(() => createTestImage(width: 16, height: 9, cache: false)))!;
    Future<ui.Image?> first() async => image;
    Future<ui.Image?> second() async => null;

    expect(await stills.grab(owner), isNull, reason: 'no view lends anything');
    expect(await stills.grab(null), isNull, reason: 'an opener without a player of its own');
    stills.lend(owner, first);
    expect(await stills.grab(owner), same(image));
    expect(await stills.grab(Object()), isNull, reason: 'another page');
    // The next page's view lends for the same owner, then the first view goes: the second stays
    stills.lend(owner, second);
    stills.takeBack(owner, first);
    expect(await stills.grab(owner), isNull);
    stills.takeBack(owner, second);
    stills.lend(owner, () async => throw StateError('the texture went'));
    expect(await stills.grab(owner), isNull, reason: 'a grab that fails is no picture, and no failure of the open');
    image.dispose();
  });

  // The opener awaits the grab before it stops the viewer's player: a picture readback that never ended on a driver
  // would keep the 360° view from opening at all, where it opened after a black second before
  testWidgets('a grab that does not end within 500 ms gives nothing, and the picture that comes later is disposed', (
    tester,
  ) async {
    final stills = DesktopVideoStills();
    final owner = Object();
    final image = (await tester.runAsync(() => createTestImage(width: 16, height: 9, cache: false)))!;
    final readback = Completer<ui.Image?>();
    stills.lend(owner, () => readback.future);

    var done = false;
    ui.Image? grabbed;
    unawaited(
      stills.grab(owner).then((value) {
        done = true;
        grabbed = value;
      }),
    );
    await tester.pump(const Duration(milliseconds: 499));
    expect(done, isFalse, reason: 'the picture may still come');
    await tester.pump(const Duration(milliseconds: 1));
    expect(done, isTrue, reason: 'the 360° view opens black, as before');
    expect(grabbed, isNull);

    readback.complete(image);
    await tester.pump();
    expect(image.debugDisposed, isTrue, reason: 'too late: never shown, never kept');
  });

  testWidgets('a repaint boundary as the window shows it, at its pixels', (tester) async {
    final key = GlobalKey();
    expect(await grabRepaintBoundary(key, pixelRatio: 1), isNull, reason: 'not laid out');
    await tester.pumpWidget(
      Center(
        child: RepaintBoundary(
          key: key,
          child: const SizedBox(width: 40, height: 20, child: ColoredBox(color: Color(0xFF2050A0))),
        ),
      ),
    );
    final image = (await tester.runAsync(() => grabRepaintBoundary(key, pixelRatio: 2)))!;
    expect((image.width, image.height), (80, 40));
    final bytes = (await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
    final pixel = bytes.buffer.asUint8List(bytes.offsetInBytes + 4 * (20 * 80 + 40), 4);
    expect(pixel, Uint8List.fromList([0x20, 0x50, 0xA0, 0xFF]));
    image.dispose();
  });

  testWidgets('the video view on screen lends to the owner of its player, and takes it back when it goes', (
    tester,
  ) async {
    final players = (await tester.runAsync(() async => FakePlayers()))!;
    final container = ProviderContainer();
    // Kept alive while the test reads it, as the viewer's page does by watching it
    container.listen(videoPlayerProvider('asset-1'), (_, _) {});
    final owner = container.read(videoPlayerProvider('asset-1').notifier);
    final instance = DesktopVideoStills.instance;

    Widget view({required bool onScreen}) => UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: DesktopVideoView(
          pool: players.pool,
          resolve: (source) async => source.path,
          onViewReady: (_) {},
          headset: onScreen
              ? HeadsetFlatPage(playerKey: 'asset-1', source: () => HeadsetSourceKind.local, title: () => 'a.mp4')
              : null,
        ),
      ),
    );

    await tester.pumpWidget(view(onScreen: false));
    await tester.pump();
    expect(await tester.runAsync(() => instance.grab(owner)), isNull, reason: 'a neighbour page lends nothing');

    await tester.pumpWidget(view(onScreen: true));
    await tester.pump();
    // A fake player has no texture: the view says it shows no frame rather than a picture of nothing
    expect(await tester.runAsync(() => instance.grab(owner)), isNull);
    expect(instance.lends(owner), isTrue);

    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(instance.lends(owner), isFalse, reason: 'the view went');
    container.dispose();
    await tester.pump();
  });
}
