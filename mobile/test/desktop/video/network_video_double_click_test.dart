// The video page of the shares and of the media servers (SMB, WebDAV, DLNA, local folders, Plex, Jellyfin, Emby, the
// recordings of the cameras) on a computer: a double click on the film goes full screen, again leaves it
// (video_double_click.dart, 29 November 2026); a single click still shows or hides the controls, once; a double click
// on the bar of the controls or on its buttons does nothing new. The phones have no such layer.

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/desktop/video/desktop_player.dart';
import 'package:immich_mobile/desktop/video/desktop_video_setup.dart';
import 'package:immich_mobile/desktop/video/desktop_video_view.dart';
import 'package:immich_mobile/desktop/video/media_kit_controller_adapter.dart';
import 'package:immich_mobile/desktop/video/player_pool.dart';
import 'package:immich_mobile/desktop/window/full_screen.dart';
import 'package:immich_mobile/desktop/window/video_double_click.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/network_source.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/network_media.service.dart';
import 'package:immich_mobile/domain/services/spherical_probe.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/presentation/pages/network/network_video.page.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/panorama_viewer.widget.dart';
import 'package:immich_mobile/presentation/widgets/network/network_video_controls.widget.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/store.provider.dart';

import '../../domain/services/spherical_probe_fixtures.dart';
import '../../presentation/pages/network/network_viewer_fakes.dart';
import '../window/full_screen_fakes.dart';
import 'fake_playback_engine.dart';

/// Reads nothing from the file: the page plays it as a flat video
class _NoDetection extends NetworkMediaService {
  @override
  Future<NetworkMediaInfo?> detect(
    NetworkEntry entry,
    ByteRangeReader read, {
    bool thorough = false,
    bool Function()? isWanted,
  }) async => null;
}

/// Records what the page asks of its player, paused at 30 s
class _RecordingPlayer extends VideoPlayerNotifier {
  _RecordingPlayer(this.calls) {
    state = state.copyWith(
      position: const Duration(seconds: 30),
      duration: const Duration(minutes: 2),
      status: VideoPlaybackStatus.paused,
    );
  }

  final List<String> calls;

  @override
  Future<void> play() async => calls.add('play');

  @override
  Future<void> pause() async => calls.add('pause');
}

const _source = NetworkSource(id: 'nas', type: NetworkSourceType.smb, name: 'Home NAS', host: 'nas', share: 'media');

void main() {
  late Drift db;
  late StoreService store;
  late MemoryShare share;
  late List<String> calls;
  late FakeFullScreenWindow window;
  final missing = MediaKitVideoPlayerController.missingAudioCodecs;

  // The app's resolver of a video on a computer reads the Store of the app
  setUpAll(() async {
    final appDb = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    await StoreService.init(storeRepository: StoreRepository(appDb), listenUpdates: false);
  });

  setUp(() async {
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    store = await StoreService.create(storeRepository: StoreRepository(db), listenUpdates: false);
    await store.put(StoreKey.networkSources, NetworkSource.encodeList(const [_source]));
    share = MemoryShare(
      _source,
      files: {
        '/film.mkv': mp4File(mp4Moov([mp4VideoTrack(const [])])),
      },
    );
    calls = [];
    window = FakeFullScreenWindow();
    // A libmpv without TrueHD (the Quest's)
    MediaKitVideoPlayerController.missingAudioCodecs = const {'truehd', 'mlp'};
    MediaKitVideoPlayerController.preferredAudioLanguage = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (call) async => switch (call.method) {
        'create' => 0,
        'resize' => {'width': (call.arguments as Map)['width'], 'height': (call.arguments as Map)['height']},
        _ => null,
      },
    );
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    desktopPlayerPool = null;
    desktopVideoAvailable = false;
    MediaKitVideoPlayerController.missingAudioCodecs = missing;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      null,
    );
    await store.dispose();
    await db.close();
  });

  /// The page of a film on a computer, with libmpv as its player, and the player
  Future<FakePlaybackEngine> pumpFilm(WidgetTester tester, {TargetPlatform platform = TargetPlatform.windows}) async {
    // A computer, its players those of the test
    debugDefaultTargetPlatformOverride = platform;
    final players = FakePlayers(onCreate: (engine) => engine.autoLoad = const Duration(minutes: 90));
    desktopPlayerPool = players.pool;
    desktopVideoAvailable = true;
    await pumpNetworkRouter(
      tester,
      home: NetworkVideoPage(sourceId: _source.id, path: '/film.mkv'),
      settle: false,
      overrides: [
        storeServiceProvider.overrideWithValue(store),
        overrideConnections((ref) => FakeConnections(ref, share)),
        appConfigProvider.overrideWithValue(const AppConfig()),
        isHorizonOsProvider.overrideWith((ref) async => false),
        panorama360VideoSupportedProvider.overrideWithValue(false),
        networkMediaServiceProvider.overrideWith((ref) => _NoDetection()),
        videoPlayerProvider('network:nas:/film.mkv').overrideWith((ref) => _RecordingPlayer(calls)),
        desktopWindowProvider.overrideWithValue(window),
      ],
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    for (var i = 0; i < 20 && players.made.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return players.made.single;
  }

  Finder controls() => find.byType(NetworkVideoControls);

  /// The middle of the picture, above the bar of the controls
  Offset picture(WidgetTester tester) => tester.getCenter(find.byType(NetworkVideoPage)) - const Offset(0, 80);

  Future<void> settle(WidgetTester tester) async {
    await tester.pump(kDoubleTapTimeout);
    await tester.pump(const Duration(milliseconds: 300));
  }

  for (final platform in const [TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS]) {
    testWidgets('${platform.name}: a double click on the film goes full screen, again leaves it; the controls stay', (
      tester,
    ) async {
      await pumpFilm(tester, platform: platform);
      expect(find.byType(DesktopVideoDoubleClick), findsOneWidget);
      expect(controls(), findsOneWidget);
      // The film started on its own as it opened
      final before = calls.length;

      await doubleClickAt(tester, picture(tester));
      await settle(tester);
      expect(window.calls, [true], reason: 'full screen asked once');
      expect(controls(), findsOneWidget, reason: 'the single click did not hide the controls');

      await doubleClickAt(tester, picture(tester));
      await settle(tester);
      expect(window.calls, [true, false]);
      expect(controls(), findsOneWidget);
      expect(calls.skip(before), isEmpty, reason: 'no play nor pause');
      await tester.pump(const Duration(seconds: 10));
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a single click on the film still hides the controls, once, and another shows them', (tester) async {
    await pumpFilm(tester);

    await tester.tapAt(picture(tester), kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(controls(), findsNothing);
    await tester.tapAt(picture(tester), kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(controls(), findsOneWidget);
    expect(window.calls, isEmpty);
    await tester.pump(const Duration(seconds: 10));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a double click on the bar of the controls, between its buttons, or on Play is no full screen', (
    tester,
  ) async {
    await pumpFilm(tester);
    final bar = tester.getRect(controls());

    // The left margin of the bar, under no button
    await doubleClickAt(tester, Offset(bar.left + 4, bar.bottom - 4));
    await settle(tester);
    expect(window.calls, isEmpty);
    expect(controls(), findsOneWidget, reason: 'two clicks there show and hide the controls, as they did');

    final play = tester.getCenter(find.byKey(const Key('network_video_play_pause')));
    await doubleClickAt(tester, play);
    await settle(tester);
    expect(window.calls, isEmpty);
    expect(controls(), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    debugDefaultTargetPlatformOverride = null;
  });

  // Review of 29 November: the layer used to leave the Stack on an error, which moved the player's view to another
  // place in it; Flutter rebuilt that view, the page kept the controller of the old one, and Retry opened nothing
  testWidgets('a film that failed keeps its player: Retry opens it again, and the double click comes back', (
    tester,
  ) async {
    final engine = await pumpFilm(tester);
    final view = tester.state(find.byType(DesktopVideoView));
    final opens = engine.calls.where((call) => call.startsWith('open ')).length;
    expect(opens, 1);

    engine.emit(PlayerEventKind.failed, 'libmpv: loading failed');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('network_error_retry')), findsOneWidget);
    expect(view.mounted, isTrue, reason: 'the view of the player stays as it was');

    // No full screen over the error
    await doubleClickAt(tester, tester.getTopLeft(find.byType(NetworkVideoPage)) + const Offset(20, 200));
    await settle(tester);
    expect(window.calls, isEmpty);

    await tester.tap(find.byKey(const Key('network_error_retry')));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(engine.calls.where((call) => call.startsWith('open ')).length, 2, reason: 'Retry opened the film again');
    expect(identical(tester.state(find.byType(DesktopVideoView)), view), isTrue);

    await doubleClickAt(tester, picture(tester));
    await settle(tester);
    expect(window.calls, [true]);
    await tester.pump(const Duration(seconds: 10));
    debugDefaultTargetPlatformOverride = null;
  });
}
