import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/events.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/asset.service.dart';
import 'package:immich_mobile/domain/services/local_panorama.service.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/domain/services/user.service.dart';
import 'package:immich_mobile/domain/utils/event_stream.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/models/auth/auth_state.model.dart';
import 'package:immich_mobile/platform/view_intent_api.g.dart';
import 'package:immich_mobile/providers/asset_viewer/local_panorama.provider.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/local_session.provider.dart';
import 'package:immich_mobile/providers/infrastructure/toast.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_open.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_file_path.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_handler_android.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_pending.provider.dart';
import 'package:immich_mobile/routing/outside_file_pass.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/services/auth.service.dart';
import 'package:immich_mobile/services/secure_storage.service.dart';
import 'package:immich_mobile/services/toast.service.dart';
import 'package:immich_mobile/services/view_intent.service.dart';
import 'package:immich_mobile/services/view_intent_asset_resolver.service.dart';
import 'package:immich_mobile/services/widget.service.dart';
import 'package:mocktail/mocktail.dart';

import '../infrastructure/local_session.fake.dart';

class MockViewIntentHostApi extends Mock implements ViewIntentHostApi {}

class MockViewIntentAssetResolver extends Mock implements ViewIntentAssetResolver {}

class MockAppRouter extends Mock implements AppRouter {}

class MockAuthService extends Mock implements AuthService {}

class MockApiService extends Mock implements ApiService {}

class MockUserService extends Mock implements UserService {}

class MockSecureStorageService extends Mock implements SecureStorageService {}

class MockWidgetService extends Mock implements WidgetService {}

class FakePageRouteInfo extends Fake implements PageRouteInfo<dynamic> {}

class MockRouteData extends Mock implements RouteData {}

/// The lines the handler says (ToastService.error)
class RecordingToastService extends Fake implements ToastService {
  final errors = <String>[];

  /// How long each line stays, null for the usual time of the snackbar
  final times = <Duration?>[];

  @override
  Future<void> error(String message, {ToastOption? toast}) async {
    errors.add(message);
    times.add(toast?.timeout);
  }
}

class FakeTimelineService extends Fake implements TimelineService {}

class FakeAssetService extends Fake implements AssetService {
  @override
  Stream<BaseAsset?> watchAsset(BaseAsset asset) => const Stream.empty();
}

class TestViewIntentService extends ViewIntentService {
  ViewIntentPayload? consumedAttachment;
  int cleanupStaleTempFilesCalls = 0;
  int returnToCallerCalls = 0;

  TestViewIntentService() : super(MockViewIntentHostApi());

  @override
  Future<ViewIntentPayload?> consumeViewIntent() async => consumedAttachment;

  @override
  Future<void> cleanupStaleTempFiles() async {
    cleanupStaleTempFilesCalls++;
  }

  @override
  Future<void> returnToCaller() async {
    returnToCallerCalls++;
  }

  @override
  Future<void> setManagedTempFilePath(String path) async {}

  @override
  Future<void> cleanupManagedTempFile() async {}
}

class TestAuthNotifier extends AuthNotifier {
  TestAuthNotifier(Ref ref, AuthState initial)
    : super(
        MockAuthService(),
        MockApiService(),
        MockUserService(),
        MockSecureStorageService(),
        MockWidgetService(),
        ref,
      ) {
    state = initial;
  }

  void setAuthenticated(bool isAuthenticated) {
    state = state.copyWith(isAuthenticated: isAuthenticated);
  }
}

/// What the handler is given in the tests: which paths it can read, whether the photos and videos of the device are
/// allowed (and after asking), what reading a file tells of its projection, and the routes on the stack
final _readable = <String>{};
final _readableOnceAllowed = <String>{};
var _mediaAllowed = false;
var _mediaAllowedOnAsk = false;
var _mediaAsks = 0;
LocalPanoramaProbe? _probeResult;
final _probed = <String>[];

/// The pages on the stack of the router, each the same object as long as it stays
var _pages = <RouteData>[];
set _stack(List<String> names) => _pages = _routes(names);

final _handlerProvider = Provider<AndroidViewIntentHandler>((ref) => _handlerOf(ref));

/// The handler that waits for [nextFrame] wherever it waits for the next frame (no wait by default)
AndroidViewIntentHandler _handlerOf(Ref ref, {Future<void> Function()? nextFrame}) => AndroidViewIntentHandler(
  ref,
  canRead: (path) async => _readable.contains(path),
  mediaAccess: ({required ask}) async {
    if (ask) {
      _mediaAsks++;
      _mediaAllowed = _mediaAllowedOnAsk;
      if (_mediaAllowed) {
        _readable.addAll(_readableOnceAllowed);
      }
    }
    return _mediaAllowed;
  },
  probe: (path, {required isVideo}) async {
    _probed.add(path);
    return _probeResult;
  },
  nextFrame: nextFrame ?? () async {},
  splashLimit: const Duration(milliseconds: 50),
  returnDelay: Duration.zero,
);

List<RouteData> _routes(List<String> names) => [for (final name in names) MockRouteData()..stubName(name)];

extension on MockRouteData {
  void stubName(String name) => when(() => this.name).thenReturn(name);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestViewIntentService viewIntentService;
  late MockViewIntentAssetResolver resolver;
  late MockAppRouter router;
  late TestAuthNotifier authNotifier;
  late ProviderContainer container;
  late AndroidViewIntentHandler handler;
  late ViewIntentPayload payload;
  late LocalAsset deepLinkAsset;
  late TimelineService deepLinkTimelineService;
  late RecordingToastService toasts;
  var isHorizonOs = false;
  final settingsOpened = <(String, bool)>[];

  setUpAll(() {
    registerFallbackValue(FakePageRouteInfo());
    registerFallbackValue(<PageRouteInfo<dynamic>>[]);
    registerFallbackValue(FakeTimelineService());
    void noListener() {}
    registerFallbackValue(noListener);
    registerFallbackValue(
      ViewIntentPayload(path: '/tmp/fallback.jpg', mimeType: 'image/jpeg', localAssetId: 'fallback'),
    );
  });

  setUp(() async {
    viewIntentService = TestViewIntentService();
    resolver = MockViewIntentAssetResolver();
    router = MockAppRouter();
    payload = ViewIntentPayload(path: '/tmp/incoming.jpg', mimeType: 'image/jpeg', localAssetId: 'local-1');
    deepLinkAsset = _localAsset(id: 'local-1');
    deepLinkTimelineService = await _createReadyTimelineService([deepLinkAsset], TimelineOrigin.deepLink);

    when(() => router.replaceAll(any())).thenAnswer((invocation) async {
      _stack = [
        for (final route in invocation.positionalArguments.single as List<PageRouteInfo<dynamic>>) route.routeName,
      ];
    });
    _stack = [];
    when(() => router.stackData).thenAnswer((_) => List.of(_pages));
    _readable.clear();
    _readableOnceAllowed.clear();
    _mediaAllowed = false;
    _mediaAllowedOnAsk = false;
    _mediaAsks = 0;
    _probeResult = null;
    _probed.clear();
    isHorizonOs = false;
    OutsideFilePass.clear();
    toasts = RecordingToastService();

    container = ProviderContainer(
      overrides: [
        viewIntentServiceProvider.overrideWithValue(viewIntentService),
        viewIntentAssetResolverProvider.overrideWithValue(resolver),
        appRouterProvider.overrideWithValue(router),
        authProvider.overrideWith((ref) {
          authNotifier = TestAuthNotifier(ref, _authState(isAuthenticated: true));
          return authNotifier;
        }),
        assetServiceProvider.overrideWithValue(FakeAssetService()),
        localSessionProvider.overrideWith(FakeLocalSessionNotifier.new),
        settingsFileOpenerProvider.overrideWithValue((router, path, {required hasSession}) async {
          settingsOpened.add((path, hasSession));
          return true;
        }),
        toastServiceProvider.overrideWithValue(toasts),
        isHorizonOsProvider.overrideWith((ref) async => isHorizonOs),
      ],
    );
    settingsOpened.clear();

    authNotifier = container.read(authProvider.notifier) as TestAuthNotifier;
    handler = container.read(_handlerProvider);

    addTearDown(() async {
      await deepLinkTimelineService.dispose();
      container.dispose();
    });
  });

  test('a settings file opened with the app goes to the restore page, never deferred nor resolved (lot VQ1)', () async {
    final settings = ViewIntentPayload(path: '/cache/view_intent_1.json', mimeType: 'application/json');
    authNotifier.setAuthenticated(false);
    await handler.handle(settings);
    expect(settingsOpened, [('/cache/view_intent_1.json', false)]);
    expect(container.read(viewIntentPendingProvider), isNull);
    verifyNever(() => resolver.resolve(any()));

    authNotifier.setAuthenticated(true);
    await handler.handle(settings);
    expect(settingsOpened.last, ('/cache/view_intent_1.json', true));
    verifyNever(() => router.replaceAll(any()));
  });

  test('handle defers unauthenticated attachment', () async {
    authNotifier.setAuthenticated(false);

    await handler.handle(payload);

    expect(container.read(viewIntentPendingProvider), payload);
    verifyNever(() => resolver.resolve(any()));
  });

  testWidgets('handle opens the viewer in a session without a server instead of deferring', (tester) async {
    authNotifier.setAuthenticated(false);
    await container.read(localSessionProvider.notifier).enter();
    when(
      () => resolver.resolve(payload),
    ).thenAnswer((_) async => ViewIntentResolvedAsset(asset: deepLinkAsset, timelineService: deepLinkTimelineService));

    unawaited(handler.handle(payload));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.idle();

    expect(container.read(viewIntentPendingProvider), isNull);
    verify(() => resolver.resolve(payload)).called(1);
    final captured = verify(() => router.replaceAll(captureAny())).captured;
    expect(captured, hasLength(1));
    final routes = captured.single as List<PageRouteInfo<dynamic>>;
    expect(routes.map((route) => route.routeName), [TabShellRoute.name, AssetViewerRoute.name]);
  });

  test('handle defers again once the session without a server has ended', () async {
    authNotifier.setAuthenticated(false);
    await container.read(localSessionProvider.notifier).enter();
    await container.read(localSessionProvider.notifier).leave();

    await handler.handle(payload);

    expect(container.read(viewIntentPendingProvider), payload);
    verifyNever(() => resolver.resolve(any()));
  });

  testWidgets('flushDeferredViewIntent consumes the pending attachment and routes the viewer', (tester) async {
    authNotifier.setAuthenticated(false);
    container.read(viewIntentPendingProvider.notifier).defer(payload);
    authNotifier.setAuthenticated(true);

    when(() => resolver.resolve(payload)).thenAnswer((_) async {
      return ViewIntentResolvedAsset(asset: deepLinkAsset, timelineService: deepLinkTimelineService);
    });

    unawaited(handler.flushDeferredViewIntent());
    await tester.pump();
    await tester.pump();
    await tester.idle();

    expect(container.read(viewIntentPendingProvider), isNull);
    verify(() => resolver.resolve(payload)).called(1);
  });

  test('flushDeferredViewIntent does nothing when there is no pending attachment', () async {
    await handler.flushDeferredViewIntent();

    verifyNever(() => resolver.resolve(any()));
  });

  test('onAppResumed cleans stale temp files when no attachment is present', () async {
    viewIntentService.consumedAttachment = null;

    await handler.onAppResumed();

    expect(viewIntentService.cleanupStaleTempFilesCalls, 1);
    verifyNever(() => resolver.resolve(any()));
  });

  test('onAppResumed does not clean stale temp files while pending attachment exists', () async {
    viewIntentService.consumedAttachment = null;
    container.read(viewIntentPendingProvider.notifier).defer(payload);

    await handler.onAppResumed();

    expect(viewIntentService.cleanupStaleTempFilesCalls, 0);
    verifyNever(() => resolver.resolve(any()));
  });

  testWidgets('onAppResumed handles attachment immediately when authenticated', (tester) async {
    viewIntentService.consumedAttachment = payload;
    when(
      () => resolver.resolve(payload),
    ).thenAnswer((_) async => ViewIntentResolvedAsset(asset: deepLinkAsset, timelineService: deepLinkTimelineService));

    unawaited(handler.onAppResumed());
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.idle();

    verify(() => resolver.resolve(payload)).called(1);
    // Routes the user to [TabShell, AssetViewer] so back-press lands on the
    // main timeline — mirrors the home-screen widget navigation pattern.
    final captured = verify(() => router.replaceAll(captureAny())).captured;
    expect(captured, hasLength(1));
    final routes = captured.single as List<PageRouteInfo<dynamic>>;
    expect(routes, hasLength(2));
    expect(routes[0].routeName, TabShellRoute.name);
    expect(routes[1].routeName, AssetViewerRoute.name);
  });

  group('Open with, a photo or a video handed over by another app', () {
    final t = StaticTranslations.instance;

    ViewIntentPayload fromBrowser(String path, {String type = 'video/mp4'}) =>
        ViewIntentPayload(path: path, mimeType: type, name: path.split('/').last, source: path);

    void resolvesWithItsPath() {
      when(() => resolver.resolve(any())).thenAnswer(
        (invocation) async => ViewIntentResolvedAsset(
          asset: deepLinkAsset,
          timelineService: deepLinkTimelineService,
          viewIntentFilePath: (invocation.positionalArguments.single as ViewIntentPayload).path,
        ),
      );
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump();
      }
      await tester.idle();
    }

    /// The stacks the router was given, each as its route names
    List<List<String>> stacks() => [
      for (final call in verify(() => router.replaceAll(captureAny())).captured)
        [for (final route in call as List<PageRouteInfo<dynamic>>) route.routeName],
    ];

    test('a sound or a document is said in one line, and nothing opens', () async {
      await handler.handle(
        ViewIntentPayload(mimeType: 'audio/mpeg', name: 'song.mp3', source: '/storage/emulated/0/Music/song.mp3'),
      );
      await handler.handle(ViewIntentPayload(mimeType: 'application/octet-stream', source: '/sdcard/Download/a'));

      expect(toasts.errors, [
        t.view_intent_not_media(name: 'song.mp3'),
        t.view_intent_not_media(name: '/sdcard/Download/a'),
      ]);
      verifyNever(() => resolver.resolve(any()));
      verifyNever(() => router.replaceAll(any()));
      expect(container.read(viewIntentPendingProvider), isNull);
    });

    test('a link that could not be copied is said with the link', () async {
      const link = 'content://com.example.files/root/VID_1.insv';
      await handler.handle(ViewIntentPayload(mimeType: 'video/mp4', name: 'VID_1.insv', source: link));

      expect(toasts.errors, [t.view_intent_cannot_read(path: link)]);
      verifyNever(() => resolver.resolve(any()));
    });

    testWidgets('a path the app can read opens in the viewer from there, nothing asked', (tester) async {
      const path = '/storage/1234-ABCD/Vidéos/Été 2024.12/clip final.v2.MKV';
      _readable.add(path);
      resolvesWithItsPath();

      unawaited(handler.handle(fromBrowser(path, type: 'video/x-matroska')));
      await settle(tester);

      expect(_mediaAsks, 0);
      expect(toasts.errors, isEmpty);
      expect(stacks(), [
        [TabShellRoute.name, AssetViewerRoute.name],
      ]);
      expect(container.read(viewIntentFilePathProvider), path);
    });

    testWidgets('a path it cannot read asks for the photos and videos, and opens once they are allowed', (
      tester,
    ) async {
      const path = '/storage/emulated/0/Movies/flat.mp4';
      _readableOnceAllowed.add(path);
      _mediaAllowedOnAsk = true;
      resolvesWithItsPath();

      unawaited(handler.handle(fromBrowser(path)));
      await settle(tester);

      expect(_mediaAsks, 1);
      expect(toasts.errors, isEmpty);
      expect(stacks(), [
        [TabShellRoute.name, AssetViewerRoute.name],
      ]);
    });

    test('refused, the line asks to allow access, with the path; nothing opens', () async {
      const path = '/storage/emulated/0/Movies/flat.mp4';
      _readableOnceAllowed.add(path);

      await handler.handle(fromBrowser(path));

      expect(_mediaAsks, 1);
      expect(toasts.errors, [t.view_intent_permission_needed(path: path)]);
      verifyNever(() => resolver.resolve(any()));
      verifyNever(() => router.replaceAll(any()));
    });

    test('allowed already, a file that cannot be read is said with its path, nothing asked again', () async {
      const path = '/mnt/media_rw/1234-ABCD/gone.mp4';
      _mediaAllowed = true;

      await handler.handle(fromBrowser(path));

      expect(_mediaAsks, 0);
      expect(toasts.errors, [t.view_intent_cannot_read(path: path)]);
      verifyNever(() => router.replaceAll(any()));
    });

    test(
      'the line of a file it cannot read stays 8 s, long enough to read what to do; the others their usual time',
      () async {
        const gone = '/storage/emulated/0/DCIM/Camera/VID_20241230_101500_00_001.insv';
        const link = 'content://com.example.files/root/VID_1.insv';
        const refused = '/storage/emulated/0/Movies/flat.mp4';

        _mediaAllowed = true;
        await handler.handle(fromBrowser(gone));
        await handler.handle(ViewIntentPayload(mimeType: 'video/mp4', name: 'VID_1.insv', source: link));
        _mediaAllowed = false;
        await handler.handle(fromBrowser(refused));
        await handler.handle(
          ViewIntentPayload(mimeType: 'audio/mpeg', name: 'song.mp3', source: '/storage/emulated/0/Music/song.mp3'),
        );

        expect(toasts.errors, [
          t.view_intent_cannot_read(path: gone),
          t.view_intent_cannot_read(path: link),
          t.view_intent_permission_needed(path: refused),
          t.view_intent_not_media(name: 'song.mp3'),
        ]);
        expect(toasts.times, [const Duration(seconds: 8), const Duration(seconds: 8), null, null]);
      },
    );

    testWidgets('with no session, it opens above the welcome page, which stays, and no session starts', (tester) async {
      const path = '/storage/emulated/0/Movies/flat.mp4';
      authNotifier.setAuthenticated(false);
      _stack = [WelcomeRoute.name];
      _readable.add(path);
      resolvesWithItsPath();

      unawaited(handler.handle(fromBrowser(path)));
      await settle(tester);

      final routes = verify(() => router.replaceAll(captureAny())).captured.single as List<PageRouteInfo<dynamic>>;
      expect(routes.map((route) => route.routeName), [WelcomeRoute.name, AssetViewerRoute.name]);
      // The guard lets that viewer through, and no other
      expect(OutsideFilePass.allows(routes.last.args), isTrue);
      expect(OutsideFilePass.allows(Object()), isFalse);
      expect(container.read(viewIntentPendingProvider), isNull);
      expect(container.read(localSessionProvider), isFalse);
    });

    testWidgets('while the splash page shows, the file waits for it to leave', (tester) async {
      const path = '/storage/emulated/0/Movies/flat.mp4';
      authNotifier.setAuthenticated(false);
      _stack = [SplashScreenRoute.name];
      _readable.add(path);
      resolvesWithItsPath();
      void Function()? listener;
      when(() => router.addListener(any())).thenAnswer((invocation) {
        listener = invocation.positionalArguments.single as void Function();
      });

      unawaited(handler.handle(fromBrowser(path)));
      await settle(tester);
      verifyNever(() => router.replaceAll(any()));

      _stack = [WelcomeRoute.name];
      listener!();
      await settle(tester);

      expect(stacks(), [
        [WelcomeRoute.name, AssetViewerRoute.name],
      ]);
    });

    testWidgets('while a server session resumes, the file opens once signed in, without waiting for the sync', (
      tester,
    ) async {
      const path = '/storage/emulated/0/Movies/flat.mp4';
      authNotifier.setAuthenticated(false);
      _stack = [TabShellRoute.name];
      _readable.add(path);
      resolvesWithItsPath();

      unawaited(handler.handle(fromBrowser(path)));
      await settle(tester);
      expect(container.read(viewIntentPendingProvider)?.path, path);
      verifyNever(() => router.replaceAll(any()));

      authNotifier.setAuthenticated(true);
      await settle(tester);

      expect(container.read(viewIntentPendingProvider), isNull);
      expect(stacks(), [
        [TabShellRoute.name, AssetViewerRoute.name],
      ]);
    });

    testWidgets('a viewer on screen goes a frame before the new file opens', (tester) async {
      const path = '/storage/emulated/0/Movies/flat.mp4';
      _stack = [TabShellRoute.name, AssetViewerRoute.name];
      _readable.add(path);
      resolvesWithItsPath();

      unawaited(handler.handle(fromBrowser(path)));
      await settle(tester);

      expect(stacks(), [
        [TabShellRoute.name],
        [TabShellRoute.name, AssetViewerRoute.name],
      ]);
    });

    /// The events of the viewer come through a broadcast stream, delivered after a turn of the event loop
    Future<void> drain() async {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    /// The user closes the viewer (Back, its arrow, the Return of a remote): its page goes, the one under it stays
    void userCloses(BaseAsset asset) {
      _pages = _pages.sublist(0, _pages.length - 1);
      EventStream.shared.emit(ViewerClosedEvent(asset));
    }

    test('closing its viewer goes back to the app that gave the file, once', () async {
      const path = '/storage/emulated/0/Movies/flat.mp4';
      _readable.add(path);
      resolvesWithItsPath();
      await handler.handle(fromBrowser(path));

      EventStream.shared.emit(ViewerClosedEvent(_localAsset(id: 'another')));
      await drain();
      expect(viewIntentService.returnToCallerCalls, 0);

      userCloses(deepLinkAsset);
      await drain();
      expect(viewIntentService.returnToCallerCalls, 1);

      EventStream.shared.emit(ViewerClosedEvent(deepLinkAsset));
      await drain();
      expect(viewIntentService.returnToCallerCalls, 1);
    });

    test('closing its viewer forgets its file once it has gone: no later viewer of a link shows it', () async {
      const path = '/storage/emulated/0/Pictures/flat.jpg';
      _readable.add(path);
      resolvesWithItsPath();
      final viewerGone = Completer<void>();
      final gated = container.read(Provider((ref) => _handlerOf(ref, nextFrame: () => viewerGone.future)));
      await gated.handle(fromBrowser(path, type: 'image/jpeg'));
      expect(container.read(viewIntentFilePathProvider), path);

      // Another viewer closing changes nothing
      EventStream.shared.emit(ViewerClosedEvent(_localAsset(id: 'another')));
      await drain();
      expect(container.read(viewIntentFilePathProvider), path);

      // Its own: the viewer fading out still shows the file, forgotten once it has gone
      userCloses(deepLinkAsset);
      await drain();
      expect(container.read(viewIntentFilePathProvider), path);
      viewerGone.complete();
      await drain();
      expect(container.read(viewIntentFilePathProvider), isNull);
      expect(viewIntentService.returnToCallerCalls, 1);
    });

    test('a file opened while the viewer of the one before fades out is kept', () async {
      const first = '/storage/emulated/0/Pictures/flat.jpg';
      const second = '/storage/emulated/0/Movies/flat.mp4';
      _readable.addAll([first, second]);
      resolvesWithItsPath();
      final viewerGone = Completer<void>();
      final gated = container.read(Provider((ref) => _handlerOf(ref, nextFrame: () => viewerGone.future)));
      await gated.handle(fromBrowser(first, type: 'image/jpeg'));

      userCloses(deepLinkAsset);
      await drain();
      await gated.handle(fromBrowser(second));
      viewerGone.complete();
      await drain();

      expect(container.read(viewIntentFilePathProvider), second);
    });

    test('on the Meta Quest too, closing its viewer forgets its file', () async {
      const path = '/storage/emulated/0/Movies/flat.mp4';
      isHorizonOs = true;
      _readable.add(path);
      resolvesWithItsPath();
      await handler.handle(fromBrowser(path));

      userCloses(deepLinkAsset);
      await drain();

      expect(container.read(viewIntentFilePathProvider), isNull);
      expect(viewIntentService.returnToCallerCalls, 0);
    });

    test('a file the app gives itself (a light transfer) goes back nowhere', () async {
      when(() => resolver.resolve(payload)).thenAnswer(
        (_) async => ViewIntentResolvedAsset(asset: deepLinkAsset, timelineService: deepLinkTimelineService),
      );
      await handler.handle(payload);

      userCloses(deepLinkAsset);
      await drain();

      expect(viewIntentService.returnToCallerCalls, 0);
    });

    test('on the Meta Quest, closing the viewer stays in the app as before', () async {
      const path = '/storage/emulated/0/Movies/flat.mp4';
      isHorizonOs = true;
      _readable.add(path);
      resolvesWithItsPath();
      await handler.handle(fromBrowser(path));

      userCloses(deepLinkAsset);
      await drain();

      expect(viewIntentService.returnToCallerCalls, 0);
    });

    /// Opens a file handed over, above the welcome page when [session] is false
    Future<void> openFile({required bool session}) async {
      const path = '/storage/emulated/0/Pictures/flat.jpg';
      authNotifier.setAuthenticated(session);
      _stack = [session ? TabShellRoute.name : WelcomeRoute.name];
      _readable.add(path);
      resolvesWithItsPath();
      await handler.handle(fromBrowser(path, type: 'image/jpeg'));
    }

    test(
      'its viewer replaced by the welcome page (the guard, a sign out): the app stays, the file is forgotten',
      () async {
        await openFile(session: false);

        // As the AuthGuard does: a new stack, whose welcome page is not the one that was under the viewer
        _stack = [WelcomeRoute.name];
        EventStream.shared.emit(ViewerClosedEvent(deepLinkAsset));
        await drain();

        expect(viewIntentService.returnToCallerCalls, 0);
        expect(container.read(viewIntentFilePathProvider), isNull);
      },
    );

    test('its viewer replaced by the tabs (a sign in): the app stays', () async {
      await openFile(session: false);

      _stack = [TabShellRoute.name];
      EventStream.shared.emit(ViewerClosedEvent(deepLinkAsset));
      await drain();

      expect(viewIntentService.returnToCallerCalls, 0);
    });

    test('its viewer replaced by the photo of a link: the app stays', () async {
      await openFile(session: true);

      // As pushAndPopUntil does: the viewer goes, the one of the link opens above the same tabs
      _pages = [
        _pages.first,
        ..._routes([AssetViewerRoute.name]),
      ];
      EventStream.shared.emit(ViewerClosedEvent(deepLinkAsset));
      await drain();

      expect(viewIntentService.returnToCallerCalls, 0);
    });

    test('a page opened while the viewer the user closed fades out keeps the app on screen', () async {
      const path = '/storage/emulated/0/Pictures/flat.jpg';
      _readable.add(path);
      resolvesWithItsPath();
      final viewerGone = Completer<void>();
      final gated = container.read(Provider((ref) => _handlerOf(ref, nextFrame: () => viewerGone.future)));
      await gated.handle(fromBrowser(path, type: 'image/jpeg'));

      userCloses(deepLinkAsset);
      await drain();
      _pages = [
        ..._pages,
        ..._routes([ShareIntentRoute.name]),
      ];
      viewerGone.complete();
      await drain();

      expect(viewIntentService.returnToCallerCalls, 0);
    });

    test(
      'a page opened above its viewer changes nothing: closed after it, back to the app that gave the file',
      () async {
        await openFile(session: true);

        _pages = [
          ..._pages,
          ..._routes([ShareIntentRoute.name]),
        ];
        await drain();
        _pages = _pages.sublist(0, _pages.length - 1);
        expect(viewIntentService.returnToCallerCalls, 0);

        userCloses(deepLinkAsset);
        await drain();
        expect(viewIntentService.returnToCallerCalls, 1);
      },
    );

    testWidgets('a 360° file is told by reading it, and gets its 360° view', (tester) async {
      const path = '/storage/emulated/0/Movies/VID_360.mp4';
      _readable.add(path);
      _probeResult = (isPanorama: true, halfSphere: false, raw360: false);
      resolvesWithItsPath();

      unawaited(handler.handle(fromBrowser(path)));
      await settle(tester);

      expect(_probed, [path]);
      final record = container.read(openedFilePanoramasProvider)[deepLinkAsset.id];
      expect(record?.isPanorama, isTrue);
      expect(record?.halfSphere, isFalse);
    });

    testWidgets('a flat file is told flat', (tester) async {
      const path = '/storage/emulated/0/Movies/flat.mp4';
      _readable.add(path);
      _probeResult = (isPanorama: false, halfSphere: null, raw360: false);
      resolvesWithItsPath();

      unawaited(handler.handle(fromBrowser(path)));
      await settle(tester);

      expect(container.read(openedFilePanoramasProvider)[deepLinkAsset.id]?.isPanorama, isFalse);
    });
  });
}

AuthState _authState({required bool isAuthenticated}) {
  return AuthState(
    deviceId: 'device-1',
    userId: 'user-1',
    userEmail: 'user@example.com',
    isAuthenticated: isAuthenticated,
    name: 'User',
    isAdmin: false,
    profileImagePath: '',
  );
}

LocalAsset _localAsset({required String id}) {
  return LocalAsset(
    id: id,
    name: '$id.jpg',
    checksum: 'checksum-1',
    type: AssetType.image,
    createdAt: DateTime(2026, 4, 20),
    updatedAt: DateTime(2026, 4, 20),
    playbackStyle: AssetPlaybackStyle.image,
    isEdited: false,
  );
}

TimelineService _timelineServiceFromAssets(List<BaseAsset> assets, TimelineOrigin origin) {
  return TimelineService((
    assetSource: (index, count) async => assets.skip(index).take(count).toList(),
    bucketSource: () => Stream.value([Bucket(assetCount: assets.length)]),
    origin: origin,
  ));
}

Future<TimelineService> _createReadyTimelineService(List<BaseAsset> assets, TimelineOrigin origin) async {
  final timelineService = _timelineServiceFromAssets(assets, origin);
  // Spin a few async ticks so the internal bucket subscription has populated
  // the buffer before tests start asserting against totalAssets.
  for (var i = 0; i < 20 && timelineService.totalAssets != assets.length; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  return timelineService;
}
