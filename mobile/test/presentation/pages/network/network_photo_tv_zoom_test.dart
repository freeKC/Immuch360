// The zoom of a photo of a share with the remote of a TV, which has no pinch, with the gestures of the library's
// viewer: the zoom and channel keys zoom the photo by a step around the middle, Zoom in and Zoom out beside Rotate in
// the app bar do the same for a remote without those keys; zoomed in, the arrows move the photo rather than go to
// another file, Back shows it whole before it leaves the page, and the first zoom says so once. Another photo starts
// whole, the one-key rotation still turns it. Phones keep their pinch and computers their own zoom.

import 'dart:async';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/desktop/window/desktop_photo_zoom.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/network_media.service.dart';
import 'package:immich_mobile/domain/services/spherical_probe.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/presentation/pages/network/network_browser.page.dart';
import 'package:immich_mobile/presentation/pages/network/network_photo.page.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/store.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/routing/router.dart';

import 'network_viewer_fakes.dart';

/// A flat photo of 4000 x 3000 pixels, as its file declares
class _FlatPhoto extends NetworkMediaService {
  _FlatPhoto({this.info = const NetworkMediaInfo(frameWidth: 4000, frameHeight: 3000)});

  final NetworkMediaInfo info;

  @override
  Future<NetworkMediaInfo?> detect(
    NetworkEntry entry,
    ByteRangeReader read, {
    bool thorough = false,
    bool Function()? isWanted,
  }) async => info;
}

const _source = NetworkSource(id: 'nas', type: NetworkSourceType.smb, name: 'Home NAS', host: 'nas', share: 'media');

const _hint = 'Zoomed in: the arrows move the photo, Back shows it whole';

void main() {
  late Drift db;
  late StoreService store;
  late MemoryShare share;

  setUp(() async {
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    store = await StoreService.create(storeRepository: StoreRepository(db), listenUpdates: false);
    await store.put(StoreKey.networkSources, NetworkSource.encodeList(const [_source]));
    share = MemoryShare(_source, files: {'/a.jpg': fakePhoto(), '/b.jpg': fakePhoto()});
    share.folders['/'] = [share.file('/a.jpg'), share.file('/b.jpg')];
  });

  tearDown(() async {
    await store.dispose();
    await db.close();
  });

  /// The page of /a.jpg opened from its folder (a.jpg, b.jpg), or on its own without [inFolder], with the remote
  /// control layout when [tvMode]
  Future<void> pumpPhoto(
    WidgetTester tester, {
    bool tvMode = true,
    bool inFolder = true,
    NetworkMediaService? detection,
  }) async {
    final entries = share.folders['/']!;
    final folder = inFolder
        ? NetworkFolderMedia(
            entries: entries,
            urls: {for (final entry in entries) entry.path: Uri.parse('http://127.0.0.1:1234/token/nas${entry.path}')},
            index: 0,
          )
        : null;
    final router = await pumpNetworkRouter(
      tester,
      home: const Scaffold(body: Text('folder')),
      pages: {
        NetworkPhotoRoute.name: (data) {
          final args = data.argsAs<NetworkPhotoRouteArgs>();
          return NetworkPhotoPage(key: args.key, sourceId: args.sourceId, path: args.path, folder: args.folder);
        },
      },
      settle: false,
      overrides: [
        tvModeProvider.overrideWithValue(tvMode),
        storeServiceProvider.overrideWithValue(store),
        overrideConnections((ref) => FakeConnections(ref, share)),
        isHorizonOsProvider.overrideWith((ref) async => false),
        networkMediaServiceProvider.overrideWith((ref) => detection ?? _FlatPhoto()),
      ],
    );
    unawaited(router.push(NetworkPhotoRoute(sourceId: 'nas', path: '/a.jpg', folder: folder)));
    await pumpFrames(tester);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  String shownPath(WidgetTester tester) => tester.widget<NetworkPhotoPage>(find.byType(NetworkPhotoPage)).path;

  Matrix4 view(WidgetTester tester) => tester
      .widget<InteractiveViewer>(
        find.descendant(of: find.byType(NetworkPhotoPage), matching: find.byType(InteractiveViewer)),
      )
      .transformationController!
      .value;

  double zoomOf(WidgetTester tester) => view(tester).getMaxScaleOnAxis();

  Offset translationOf(WidgetTester tester) {
    final translation = view(tester).getTranslation();
    return Offset(translation.x, translation.y);
  }

  int turnsOnScreen(WidgetTester tester) => tester
      .widget<RotatedBox>(find.descendant(of: find.byType(NetworkPhotoPage), matching: find.byType(RotatedBox)))
      .quarterTurns;

  /// Whether the button of [key] has the focus, through its icon
  bool buttonHasFocus(WidgetTester tester, String key) {
    final icon = find.descendant(of: find.byKey(Key(key)), matching: find.byType(Icon));
    return icon.evaluate().isNotEmpty && Focus.of(tester.element(icon)).hasPrimaryFocus;
  }

  testWidgets('on a TV channel up zooms in, channel down zooms out to the whole photo and no further', (tester) async {
    await pumpPhoto(tester);
    expect(zoomOf(tester), 1);

    await press(tester, LogicalKeyboardKey.channelUp);
    expect(zoomOf(tester), closeTo(1.25, 1e-9));
    await press(tester, LogicalKeyboardKey.channelUp);
    expect(zoomOf(tester), closeTo(1.5625, 1e-9));
    expect(shownPath(tester), '/a.jpg');

    await press(tester, LogicalKeyboardKey.channelDown);
    expect(zoomOf(tester), closeTo(1.25, 1e-9));
    await press(tester, LogicalKeyboardKey.channelDown);
    expect(zoomOf(tester), closeTo(1, 1e-9));
    expect(translationOf(tester), Offset.zero, reason: 'whole again, centred');
    await press(tester, LogicalKeyboardKey.channelDown);
    expect(zoomOf(tester), closeTo(1, 1e-9), reason: 'never below the whole photo');
    expect(find.byType(NetworkPhotoPage), findsOneWidget);
  });

  testWidgets('on a TV a held zoom key goes on zooming', (tester) async {
    await pumpPhoto(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.channelUp);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.channelUp);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.channelUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.channelUp);
    await tester.pump();

    expect(zoomOf(tester), closeTo(1.953125, 1e-9));
  });

  testWidgets('on a TV the arrows move a zoomed photo, and go to another photo once it is whole', (tester) async {
    await pumpPhoto(tester);
    await press(tester, LogicalKeyboardKey.channelUp);
    final middle = translationOf(tester);

    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(shownPath(tester), '/a.jpg', reason: 'a zoomed photo stays on screen');
    expect(translationOf(tester).dx, lessThan(middle.dx), reason: 'more of its right side comes into view');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(shownPath(tester), '/a.jpg');
    expect(translationOf(tester).dx, greaterThan(middle.dx));
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(translationOf(tester).dy, lessThan(middle.dy), reason: 'Down moves the photo');
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(translationOf(tester).dy, greaterThan(middle.dy), reason: 'Up moves it too, rather than reach the app bar');
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Network photo');

    // Held, an arrow goes on moving it, within its edges
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 10; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final size = tester.getSize(find.byType(InteractiveViewer));
    expect(translationOf(tester).dx, closeTo(size.width - size.width * 1.25, 1e-6), reason: 'its right edge');
    expect(shownPath(tester), '/a.jpg');

    await press(tester, LogicalKeyboardKey.channelDown);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await pumpFrames(tester);
    expect(shownPath(tester), '/b.jpg', reason: 'whole again, the arrows go through the photos');
  });

  testWidgets('on a TV Back shows a zoomed photo whole, then leaves the page', (tester) async {
    await pumpPhoto(tester);
    await press(tester, LogicalKeyboardKey.channelUp);
    await press(tester, LogicalKeyboardKey.arrowRight);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(NetworkPhotoPage), findsOneWidget, reason: 'Back shows the photo whole first');
    expect(shownPath(tester), '/a.jpg', reason: 'the same photo, moved rather than changed by the arrow');
    expect(zoomOf(tester), closeTo(1, 1e-9));
    expect(translationOf(tester), Offset.zero);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(NetworkPhotoPage), findsNothing);
    expect(find.text('folder'), findsOneWidget);
  });

  testWidgets('on a TV Zoom in and Zoom out, right of Rotate, are reached with the arrows and zoom on OK', (
    tester,
  ) async {
    await pumpPhoto(tester);
    expect(find.byKey(const Key('network_photo_zoom_in')), findsOneWidget);
    expect(find.byKey(const Key('network_photo_zoom_out')), findsOneWidget);
    expect(find.byTooltip('Zoom in'), findsOneWidget);
    expect(find.byTooltip('Zoom out'), findsOneWidget);

    // OK from the photo lands on Rotate, as before, never on a zoom button
    await press(tester, LogicalKeyboardKey.select);
    expect(buttonHasFocus(tester, 'network_photo_rotate'), isTrue);
    expect(zoomOf(tester), 1);

    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(buttonHasFocus(tester, 'network_photo_zoom_in'), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(zoomOf(tester), closeTo(1.25, 1e-9));
    await press(tester, LogicalKeyboardKey.select);
    expect(zoomOf(tester), closeTo(1.5625, 1e-9));
    expect(buttonHasFocus(tester, 'network_photo_zoom_in'), isTrue, reason: 'each OK zooms again');

    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(buttonHasFocus(tester, 'network_photo_zoom_out'), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(zoomOf(tester), closeTo(1.25, 1e-9));

    // Down goes back to the photo, where the arrows move it
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Network photo');
    final before = translationOf(tester);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(translationOf(tester).dx, lessThan(before.dx));
    expect(shownPath(tester), '/a.jpg');

    // Back from a button returns to the photo, then shows it whole, then leaves
    await press(tester, LogicalKeyboardKey.select);
    expect(buttonHasFocus(tester, 'network_photo_rotate'), isTrue, reason: 'OK still reaches the actions');
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Network photo');
    expect(zoomOf(tester), closeTo(1.25, 1e-9));
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(zoomOf(tester), closeTo(1, 1e-9));
    expect(find.byType(NetworkPhotoPage), findsOneWidget);
  });

  testWidgets('on a TV OK lands on an action other than the zoom buttons for a photo that does not turn', (
    tester,
  ) async {
    await pumpPhoto(tester, detection: _FlatPhoto(info: const NetworkMediaInfo(cameraEquirect: true)));
    expect(find.byKey(const Key('network_photo_rotate')), findsNothing);
    expect(find.byKey(const Key('network_photo_zoom_in')), findsOneWidget);

    await press(tester, LogicalKeyboardKey.select);
    expect(buttonHasFocus(tester, 'network_photo_zoom_in'), isFalse);
    expect(buttonHasFocus(tester, 'network_photo_zoom_out'), isFalse);
    expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('Network photo'), reason: 'an action has the focus');
    expect(zoomOf(tester), 1);
  });

  testWidgets('on a TV the first zoom of the page says how to move the photo, once', (tester) async {
    await pumpPhoto(tester, inFolder: false);

    await press(tester, LogicalKeyboardKey.channelUp);
    expect(find.text(_hint), findsOneWidget);
    // Its entrance, its 4 seconds, its exit
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text(_hint), findsNothing);

    await press(tester, LogicalKeyboardKey.channelDown);
    await press(tester, LogicalKeyboardKey.channelUp);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(_hint), findsNothing, reason: 'once per page');
  });

  testWidgets('on a TV the hint shows once while the arrows go through the photos of the folder', (tester) async {
    await pumpPhoto(tester);
    await press(tester, LogicalKeyboardKey.channelUp);
    expect(find.text(_hint), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pump();
    await press(tester, LogicalKeyboardKey.arrowRight);
    await pumpFrames(tester);
    expect(shownPath(tester), '/b.jpg');

    await press(tester, LogicalKeyboardKey.channelUp);
    expect(zoomOf(tester), closeTo(1.25, 1e-9));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(_hint), findsNothing, reason: 'the library viewer says it once per viewer, not per photo');
  });

  testWidgets('on a TV the next photo starts whole', (tester) async {
    await pumpPhoto(tester);
    await press(tester, LogicalKeyboardKey.channelUp);
    await press(tester, LogicalKeyboardKey.channelUp);

    await press(tester, LogicalKeyboardKey.mediaTrackNext);
    await pumpFrames(tester);

    expect(shownPath(tester), '/b.jpg');
    expect(zoomOf(tester), closeTo(1, 1e-9));
    expect(translationOf(tester), Offset.zero);
  });

  testWidgets('on a TV the one-key rotation turns a zoomed photo, keeps its zoom and centres it, as the library does', (
    tester,
  ) async {
    await pumpPhoto(tester);
    await press(tester, LogicalKeyboardKey.channelUp);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(zoomOf(tester), closeTo(1.25, 1e-9));

    await press(tester, LogicalKeyboardKey.keyR);

    expect(turnsOnScreen(tester), 1);
    expect(zoomOf(tester), closeTo(1.25, 1e-9), reason: 'the zoom stays, as in the library viewer');
    final size = tester.getSize(find.byType(InteractiveViewer));
    expect(translationOf(tester).dx, closeTo((size.width - size.width * 1.25) / 2, 1e-6), reason: 'centred again');
    expect(translationOf(tester).dy, closeTo((size.height - size.height * 1.25) / 2, 1e-6));

    // Still zoomed: the arrows move it, Back shows it whole, then the arrows go through the photos again
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(shownPath(tester), '/a.jpg');
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Network photo');
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(zoomOf(tester), closeTo(1, 1e-9));
    await press(tester, LogicalKeyboardKey.arrowRight);
    await pumpFrames(tester);
    expect(shownPath(tester), '/b.jpg');
  });

  testWidgets('on a TV Rotate of the app bar keeps the zoom too; a whole photo stays whole', (tester) async {
    await pumpPhoto(tester);
    await press(tester, LogicalKeyboardKey.select);
    expect(buttonHasFocus(tester, 'network_photo_rotate'), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(turnsOnScreen(tester), 1);
    expect(zoomOf(tester), closeTo(1, 1e-9));
    expect(translationOf(tester), Offset.zero);

    await press(tester, LogicalKeyboardKey.channelUp);
    await press(tester, LogicalKeyboardKey.select);
    expect(turnsOnScreen(tester), 2);
    expect(zoomOf(tester), closeTo(1.25, 1e-9));
  });

  testWidgets('a phone: the rotation still shows a zoomed photo whole', (tester) async {
    await pumpPhoto(tester, tvMode: false);
    final viewer = find.byType(InteractiveViewer);
    await tester.tap(viewer);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(viewer);
    await tester.pump(const Duration(milliseconds: 400));
    expect(zoomOf(tester), greaterThan(1.01), reason: 'the double tap zooms in');

    await tester.tap(find.byKey(const Key('network_photo_rotate')));
    await tester.pump();
    expect(turnsOnScreen(tester), 1);
    expect(zoomOf(tester), closeTo(1, 1e-9));
    expect(translationOf(tester), Offset.zero);
  });

  testWidgets('a phone keeps its pinch: no zoom buttons, the zoom keys change nothing, the arrows change photo', (
    tester,
  ) async {
    await pumpPhoto(tester, tvMode: false);

    expect(find.byKey(const Key('network_photo_zoom_in')), findsNothing);
    expect(find.byKey(const Key('network_photo_zoom_out')), findsNothing);
    await press(tester, LogicalKeyboardKey.channelUp);
    expect(zoomOf(tester), 1);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await pumpFrames(tester);
    expect(shownPath(tester), '/b.jpg');
  });

  testWidgets('a computer keeps its own zoom, the remote control layout on too: no zoom buttons of a TV, + zooms', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      // As the test of its keys opens it: on its own, the remote control layout on (the AI entries of a computer, off
      // with that layout, read settings this test does not load)
      await pumpPhoto(tester, inFolder: false);
      expect(find.byKey(const Key('network_photo_zoom_in')), findsNothing);
      expect(find.byKey(const Key('network_photo_zoom_out')), findsNothing);
      expect(find.byType(InteractiveViewer), findsNothing);
      final zoom = tester.widget<DesktopZoomView>(find.byType(DesktopZoomView)).controller;

      await press(tester, LogicalKeyboardKey.numpadAdd);
      await tester.pump(desktopZoomAnimation);
      expect(desktopZoomed(zoom), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  // Seen on the TV emulator with a debug build: a photo opened a second time comes from the image cache at once, while
  // the page builds, and the size of the photo it then sets failed the debug check of a rebuild during a build; the
  // page showed "Could not open this file" in place of the photo
  for (final tvMode in [true, false]) {
    testWidgets('a photo already decoded shows at once, without an error (${tvMode ? 'TV' : 'phone'})', (tester) async {
      final decoded = await tester.runAsync(() => createTestImage(width: 40, height: 30));
      final image = networkPhotoImage(Uri.parse('http://127.0.0.1:1234/token/nas/a.jpg'));
      imageCache.putIfAbsent(image, () => OneFrameImageStreamCompleter(SynchronousFuture(ImageInfo(image: decoded!))));
      addTearDown(imageCache.clear);

      await pumpPhoto(
        tester,
        tvMode: tvMode,
        detection: _FlatPhoto(info: const NetworkMediaInfo()),
      );
      await tester.pump();

      expect(find.textContaining('Could not open this file'), findsNothing);
      expect(find.textContaining('setState'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}

/// The page reads its file and lays out
Future<void> pumpFrames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}
