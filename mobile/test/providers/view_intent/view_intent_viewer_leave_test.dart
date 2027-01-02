// What takes the viewer of a file opened from another app ("Open with") off the screen: the user, who then goes back to
// that app, or the app's own navigation, which keeps the app on screen. And a file shared to the app with no session: it
// has nowhere to go, so what is on screen stays and one line says what a share needs. With the real handler, AuthGuard,
// share intake and router; only the pages are stand-ins, the viewer's telling its end as AssetViewer does.

import 'dart:async';
import 'dart:io';

import 'package:auto_route/auto_route.dart';
import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/events.model.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/asset.service.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/domain/services/user.service.dart';
import 'package:immich_mobile/domain/utils/event_stream.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/models/auth/auth_state.model.dart';
import 'package:immich_mobile/models/upload/share_intent_attachment.model.dart';
import 'package:immich_mobile/platform/view_intent_api.g.dart';
import 'package:immich_mobile/providers/asset_viewer/share_intent_upload.provider.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/local_session.provider.dart';
import 'package:immich_mobile/providers/infrastructure/toast.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_handler_android.dart';
import 'package:immich_mobile/routing/auth_guard.dart';
import 'package:immich_mobile/routing/outside_file_pass.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/services/auth.service.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:immich_mobile/services/local_auth.service.dart';
import 'package:immich_mobile/services/secure_storage.service.dart';
import 'package:immich_mobile/services/share_intent_service.dart';
import 'package:immich_mobile/services/toast.service.dart';
import 'package:immich_mobile/services/view_intent.service.dart';
import 'package:immich_mobile/services/view_intent_asset_resolver.service.dart';
import 'package:immich_mobile/services/widget.service.dart';
import 'package:mocktail/mocktail.dart';

import '../infrastructure/local_session.fake.dart';

class _MockApi extends Mock implements ApiService {}

class _MockAuth extends Mock implements AuthService {}

class _MockSecureStorage extends Mock implements SecureStorageService {}

class _MockLocalAuth extends Mock implements LocalAuthService {}

class _MockUser extends Mock implements UserService {}

class _MockWidget extends Mock implements WidgetService {}

class _MockHostApi extends Mock implements ViewIntentHostApi {}

class _MockResolver extends Mock implements ViewIntentAssetResolver {}

class _MockUpload extends Mock implements ForegroundUploadService {}

class _MockShareIntent extends Mock implements ShareIntentService {}

class _FakeAssets extends Fake implements AssetService {
  @override
  Stream<BaseAsset?> watchAsset(BaseAsset asset) => const Stream.empty();
}

class _Toasts extends ToastService {
  final errors = <String>[];
  final times = <Duration?>[];

  @override
  FutureOr<void> error(String message, {ToastOption? toast}) {
    errors.add(message);
    times.add(toast?.timeout);
  }
}

class _Service extends ViewIntentService {
  int returns = 0;

  _Service() : super(_MockHostApi());

  @override
  Future<ViewIntentPayload?> consumeViewIntent() async => null;

  @override
  Future<void> cleanupStaleTempFiles() async {}

  @override
  Future<void> returnToCaller() async => returns++;

  @override
  Future<void> setManagedTempFilePath(String path) async {}

  @override
  Future<void> cleanupManagedTempFile() async {}
}

class _Auth extends AuthNotifier {
  _Auth(Ref ref) : super(_MockAuth(), _MockApi(), _MockUser(), _MockSecureStorage(), _MockWidget(), ref) {
    state = const AuthState(
      deviceId: 'device-1',
      userId: '',
      userEmail: '',
      isAuthenticated: false,
      name: '',
      isAdmin: false,
      profileImagePath: '',
    );
  }
}

/// The app's router kept to the pages of these tests, each behind the guard it has in the app
class _Router extends AppRouter {
  _Router() : super(_MockApi(), _MockAuth(), _MockSecureStorage(), _MockLocalAuth());

  final _guard = AuthGuard(_MockApi(), _MockAuth());

  late final List<AutoRoute> _testRoutes = [
    AutoRoute(path: '/welcome', initial: true, page: _page(WelcomeRoute.name, 'welcome')),
    AutoRoute(path: '/tabs', guards: [_guard], page: _page(TabShellRoute.name, 'tabs')),
    AutoRoute(path: '/share', guards: [_guard], page: _page(ShareIntentRoute.name, 'share')),
    AutoRoute(
      path: '/viewer',
      guards: [_guard],
      page: PageInfo(
        AssetViewerRoute.name,
        builder: (data) {
          final asset = data.argsAs<AssetViewerRouteArgs>().timelineService.getAssetSafe(0)!;
          return PopScope(
            onPopInvokedWithResult: (didPop, _) => didPop ? EventStream.shared.emit(ViewerClosedEvent(asset)) : null,
            child: Scaffold(body: Text('viewer of ${asset.name}')),
          );
        },
      ),
    ),
  ];

  @override
  List<AutoRoute> get routes => _testRoutes;

  static PageInfo _page(String name, String text) => PageInfo(name, builder: (_) => Scaffold(body: Text(text)));
}

LocalAsset _asset(String id) => LocalAsset(
  id: id,
  name: id,
  checksum: id,
  type: AssetType.image,
  createdAt: DateTime(2026, 4, 20),
  updatedAt: DateTime(2026, 4, 20),
  playbackStyle: AssetPlaybackStyle.image,
  isEdited: false,
);

Future<TimelineService> _timelineOf(BaseAsset asset) async {
  final service = TimelineService((
    assetSource: (_, _) async => [asset],
    bucketSource: () => Stream.value([const Bucket(assetCount: 1)]),
    origin: TimelineOrigin.deepLink,
  ));
  for (var i = 0; i < 20 && service.totalAssets != 1; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  return service;
}

final _handler = Provider<AndroidViewIntentHandler>(
  (ref) => AndroidViewIntentHandler(
    ref,
    canRead: (_) async => true,
    mediaAccess: ({required ask}) async => true,
    probe: (_, {required isVideo}) async => null,
  ),
);

void main() {
  late Drift db;
  late _Router router;
  late _Service service;
  late _Toasts toasts;
  late ProviderContainer container;
  late ShareIntentUploadStateNotifier shares;
  late TimelineService opened;
  late TimelineService linked;
  late Directory folder;

  final viewer = find.text('viewer of opened.jpg');
  final welcome = find.text('welcome');
  final line = StaticTranslations.instance.share_needs_server;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerFallbackValue(ViewIntentPayload(path: '/x.jpg', mimeType: 'image/jpeg'));
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    await StoreService.init(storeRepository: StoreRepository(db), listenUpdates: false);
  });

  tearDownAll(() async {
    await StoreService.I.dispose();
    await db.close();
  });

  setUp(() async {
    await StoreService.I.clear();
    OutsideFilePass.clear();
    folder = Directory.systemTemp.createTempSync('viewer_leave_test');
    opened = await _timelineOf(_asset('opened.jpg'));
    linked = await _timelineOf(_asset('linked.jpg'));
    router = _Router();
    service = _Service();
    toasts = _Toasts();
    final resolver = _MockResolver();
    when(() => resolver.resolve(any())).thenAnswer(
      (_) async => ViewIntentResolvedAsset(
        asset: opened.getAssetSafe(0)!,
        timelineService: opened,
        viewIntentFilePath: '/sdcard/opened.jpg',
      ),
    );
    container = ProviderContainer(
      overrides: [
        viewIntentServiceProvider.overrideWithValue(service),
        viewIntentAssetResolverProvider.overrideWithValue(resolver),
        appRouterProvider.overrideWithValue(router),
        authProvider.overrideWith(_Auth.new),
        assetServiceProvider.overrideWithValue(_FakeAssets()),
        localSessionProvider.overrideWith(FakeLocalSessionNotifier.new),
        toastServiceProvider.overrideWithValue(toasts),
        isHorizonOsProvider.overrideWith((ref) async => false),
      ],
    );
    shares = ShareIntentUploadStateNotifier(router, _MockUpload(), _MockShareIntent(), toasts: toasts);
  });

  tearDown(() async {
    shares.dispose();
    container.dispose();
    await opened.dispose();
    await linked.dispose();
    folder.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// The app on its first page: the welcome page, or the tabs in a session without a server
  Future<void> start(WidgetTester tester, {bool session = false}) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router.config()),
      ),
    );
    await settle(tester);
    if (session) {
      await StoreService.I.put(StoreKey.localSession, true);
      await container.read(localSessionProvider.notifier).enter();
      unawaited(router.replaceAll([const TabShellRoute()]));
      await settle(tester);
    }
  }

  /// The file another app hands over, in its viewer
  Future<void> open(WidgetTester tester) async {
    unawaited(
      container
          .read(_handler)
          .handle(
            ViewIntentPayload(
              path: '/sdcard/opened.jpg',
              mimeType: 'image/jpeg',
              name: 'opened.jpg',
              source: '/sdcard/opened.jpg',
            ),
          ),
    );
    await settle(tester);
    expect(viewer, findsOneWidget);
  }

  /// Longer than the wait of the return to the other app
  Future<void> afterwards(WidgetTester tester) async {
    await settle(tester);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
  }

  void share() {
    final file = File('${folder.path}/shared.jpg')..writeAsStringSync('jpeg');
    shares.onSharedMedia([
      ShareIntentAttachment(
        path: file.path,
        type: ShareIntentAttachmentType.image,
        status: UploadStatus.enqueued,
        fileLength: 4,
      ),
    ]);
  }

  group('the user closes the viewer: back to the app that gave the file, once', () {
    for (final session in [false, true]) {
      final where = session ? 'above the tabs' : 'above the welcome page';

      testWidgets('with Back, $where', (tester) async {
        await start(tester, session: session);
        await open(tester);
        await tester.binding.handlePopRoute();
        await afterwards(tester);
        expect(viewer, findsNothing);
        expect(service.returns, 1);
      });

      testWidgets('with the arrow of a remote control layout, $where', (tester) async {
        await start(tester, session: session);
        await open(tester);
        Navigator.of(tester.element(viewer)).pop();
        await afterwards(tester);
        expect(service.returns, 1);
      });
    }

    testWidgets('after the page of a share opened above it and was closed', (tester) async {
      await start(tester, session: true);
      await open(tester);
      share();
      await afterwards(tester);
      expect(find.text('share'), findsOneWidget);
      expect(toasts.errors, isEmpty);

      await tester.binding.handlePopRoute();
      await afterwards(tester);
      expect(viewer, findsOneWidget);
      expect(service.returns, 0);

      await tester.binding.handlePopRoute();
      await afterwards(tester);
      expect(service.returns, 1);
    });
  });

  group('the navigation of the app takes the viewer away: the app stays', () {
    testWidgets('a page the guard refuses puts a new welcome page', (tester) async {
      await start(tester);
      await open(tester);
      unawaited(router.push(const TabShellRoute()));
      await afterwards(tester);
      expect(viewer, findsNothing);
      expect(welcome, findsOneWidget);
      expect(service.returns, 0);
    });

    testWidgets('a sign in puts the tabs', (tester) async {
      await start(tester);
      await open(tester);
      await StoreService.I.put(StoreKey.localSession, true);
      unawaited(router.replaceAll([const TabShellRoute()]));
      await afterwards(tester);
      expect(find.text('tabs'), findsOneWidget);
      expect(service.returns, 0);
    });

    testWidgets('a tab opened from the viewer (the search of its camera) brings the tabs back', (tester) async {
      await start(tester, session: true);
      await open(tester);
      // As context.navigateTo(SearchRoute()) of the details does: the tabs were under the viewer already
      unawaited(router.navigate(const TabShellRoute()));
      await afterwards(tester);
      expect(find.text('tabs'), findsOneWidget);
      expect(viewer, findsNothing);
      expect(service.returns, 0);
    });

    testWidgets('the photo of a link (immich://asset) takes its place', (tester) async {
      await start(tester, session: true);
      await open(tester);
      // As the deep links of main.dart do, the app running
      unawaited(
        router.pushAndPopUntil(
          AssetViewerRoute(initialIndex: 0, timelineService: linked),
          predicate: (route) => route.settings.name != AssetViewerRoute.name,
        ),
      );
      await afterwards(tester);
      expect(find.text('viewer of linked.jpg'), findsOneWidget);
      expect(viewer, findsNothing);
      expect(service.returns, 0);
    });
  });

  group('a file shared with no session', () {
    testWidgets('the viewer on screen stays, the line says it once, and Back still goes back', (tester) async {
      await start(tester);
      await open(tester);
      share();
      await afterwards(tester);
      expect(viewer, findsOneWidget);
      expect(toasts.errors, [line]);
      expect(toasts.times, [const Duration(seconds: 8)], reason: 'time to read both ways forward');
      expect(service.returns, 0);

      await tester.binding.handlePopRoute();
      await afterwards(tester);
      expect(service.returns, 1);
      expect(toasts.errors, [line]);
    });

    testWidgets('on the welcome page, the line says it once and the page stays', (tester) async {
      await start(tester);
      final page = router.stackData.single;
      share();
      await afterwards(tester);
      expect(welcome, findsOneWidget);
      expect(router.stackData.single, same(page));
      expect(toasts.errors, [line]);
      expect(service.returns, 0);
    });
  });

  testWidgets('a file shared in the session of a server opens its page, as in a session without one', (tester) async {
    await start(tester);
    await StoreService.I.put(StoreKey.accessToken, 'token');
    share();
    await afterwards(tester);
    expect(find.text('share'), findsOneWidget);
    expect(toasts.errors, isEmpty);
  });
}
