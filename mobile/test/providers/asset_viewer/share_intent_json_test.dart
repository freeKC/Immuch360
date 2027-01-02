// Files shared to the app ("Share to", lot VQ1): a settings file opens the restore page and is never uploaded, also at
// a cold start (lot VQ3-ANDROID-RX); another .json file is no media: refused in one line, never uploaded; photos and
// videos go on to the upload page as before.

import 'dart:async';
import 'dart:io';

import 'package:auto_route/auto_route.dart';
import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/models/upload/share_intent_attachment.model.dart';
import 'package:immich_mobile/presentation/pages/settings_file/settings_file_import.page.dart';
import 'package:immich_mobile/providers/asset_viewer/share_intent_upload.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_io.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/services/auth.service.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:immich_mobile/services/local_auth.service.dart';
import 'package:immich_mobile/services/secure_storage.service.dart';
import 'package:immich_mobile/services/share_intent_service.dart';
import 'package:immich_mobile/services/shared_copies.service.dart';
import 'package:immich_mobile/services/toast.service.dart';
import 'package:immich_mobile/utils/fallback_localizations.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;

class _MockAppRouter extends Mock implements AppRouter {}

class _MockUpload extends Mock implements ForegroundUploadService {}

class _MockShareIntent extends Mock implements ShareIntentService {}

class _FakeRoute extends Fake implements PageRouteInfo<dynamic> {}

class _MockApi extends Mock implements ApiService {}

class _MockAuth extends Mock implements AuthService {}

class _MockSecureStorage extends Mock implements SecureStorageService {}

class _MockLocalAuth extends Mock implements LocalAuthService {}

/// The app's router kept to its splash page and the tabs: the splash gives way to the tabs after its first frame, as
/// the app's splash page does at a cold start
class _ColdStartRouter extends AppRouter {
  _ColdStartRouter() : super(_MockApi(), _MockAuth(), _MockSecureStorage(), _MockLocalAuth());

  late final List<AutoRoute> _coldStartRoutes = [
    AutoRoute(
      path: '/',
      initial: true,
      page: PageInfo(
        SplashScreenRoute.name,
        builder: (_) {
          WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(replacePath('/tabs')));
          return const Scaffold(body: Text('splash'));
        },
      ),
    ),
    AutoRoute(
      path: '/tabs',
      page: PageInfo(TabShellRoute.name, builder: (_) => const Scaffold(body: Text('tabs'))),
    ),
  ];

  @override
  List<AutoRoute> get routes => _coldStartRoutes;
}

class _Copies extends SharedCopies {
  final discarded = <String>[];

  @override
  Future<void> discard(Iterable<String> paths) async => discarded.addAll(paths.map(p.basename));
}

class _SignedOut extends Fake implements SettingsFileService {
  @override
  bool get isSignedIn => false;
}

class _NoFiles extends Fake implements SettingsFileIo {
  @override
  bool get canPick => true;

  @override
  bool get canSave => true;

  @override
  bool get canShare => true;
}

/// The tabs, the first page of the app: a settings file's page is pushed over it
class _Tabs extends Fake implements RouteData {
  @override
  String get name => TabShellRoute.name;
}

class _Toasts extends ToastService {
  final errors = <String>[];
  final infos = <String>[];

  @override
  FutureOr<void> error(String message, {ToastOption? toast}) {
    errors.add(message);
  }

  @override
  FutureOr<void> info(String message, {ToastOption? toast}) {
    infos.add(message);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory folder;
  late _MockAppRouter router;
  late _Toasts toasts;
  late _Copies copies;
  late ShareIntentUploadStateNotifier notifier;
  late GlobalKey<NavigatorState> navigator;
  // What the upload page would list
  late List<ShareIntentAttachment> attachments;
  final t = StaticTranslations.instance;

  late Drift db;

  setUpAll(() async {
    registerFallbackValue(_FakeRoute());
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    await StoreService.init(storeRepository: StoreRepository(db), listenUpdates: false);
    // A share opens its page in the session of a server (view_intent_viewer_leave_test.dart: without one)
    await StoreService.I.put(StoreKey.accessToken, 'token');
  });

  tearDownAll(() async {
    await StoreService.I.dispose();
    await db.close();
  });

  setUp(() {
    folder = Directory.systemTemp.createTempSync('share_intent_settings_test');
    router = _MockAppRouter();
    navigator = GlobalKey<NavigatorState>();
    when(() => router.navigatorKey).thenReturn(navigator);
    when(() => router.removeWhere(any())).thenReturn(false);
    when(() => router.push<Object?>(any())).thenAnswer((_) async => null);
    when(() => router.stackData).thenReturn([_Tabs()]);
    toasts = _Toasts();
    copies = _Copies();
    notifier = ShareIntentUploadStateNotifier(
      router,
      _MockUpload(),
      _MockShareIntent(),
      toasts: toasts,
      copies: copies,
    );
    attachments = const [];
    notifier.addListener((state) => attachments = state, fireImmediately: false);
  });

  tearDown(() => folder.deleteSync(recursive: true));

  ShareIntentAttachment attachment(String name, String text, ShareIntentAttachmentType type) {
    final path = p.join(folder.path, name);
    File(path).writeAsStringSync(text);
    return ShareIntentAttachment(path: path, type: type, status: UploadStatus.enqueued, fileLength: text.length);
  }

  test('another .json shared alone: refused in one line, nothing to upload', () async {
    notifier.onSharedMedia([attachment('notes.json', '{"a": 1}', ShareIntentAttachmentType.video)]);
    await pumpEventQueue();
    expect(toasts.errors, [t.settings_file_not_a_settings_file]);
    verifyNever(() => router.push<Object?>(any()));
    expect(attachments, isEmpty);
  });

  test('another .json with a photo: the photo alone goes to the upload page', () async {
    final photo = attachment('IMG_0042.jpg', 'jpeg', ShareIntentAttachmentType.image);
    notifier.onSharedMedia([attachment('notes.json', '{"a": 1}', ShareIntentAttachmentType.video), photo]);
    await pumpEventQueue();
    expect(toasts.errors, [t.settings_file_not_a_settings_file]);
    expect(attachments, [photo]);
    expect(copies.discarded, ['notes.json'], reason: 'the photo is about to be sent');
    verify(() => router.push<Object?>(any())).called(1);
  });

  test('a settings file: no upload and no refusal', () async {
    notifier.onSharedMedia([
      attachment(
        'immuch360-settings.json',
        '{"format": "${SettingsFile.formatName}"}',
        ShareIntentAttachmentType.video,
      ),
    ]);
    await pumpEventQueue();
    expect(toasts.errors, isEmpty);
    verifyNever(() => router.push<Object?>(any()));
    expect(attachments, isEmpty);
    expect(copies.discarded, ['immuch360-settings.json'], reason: 'its text was read');
  });

  test('the flight data of a drone shared with its video: skipped, its copy deleted', () async {
    final video = attachment('DJI_0001.MP4', 'mp4', ShareIntentAttachmentType.video);
    notifier.onSharedMedia([video, attachment('DJI_0001.SRT', 'srt', ShareIntentAttachmentType.other)]);
    await pumpEventQueue();
    expect(attachments, [video]);
    expect(copies.discarded, ['DJI_0001.SRT']);
  });

  testWidgets(
    'a photo shared with no session while the app starts: the line waits for the first page, the splash gone',
    (tester) async {
      await StoreService.I.delete(StoreKey.accessToken);
      addTearDown(() => StoreService.I.put(StoreKey.accessToken, 'token'));
      final cold = _ColdStartRouter();
      final starting = ShareIntentUploadStateNotifier(
        cold,
        _MockUpload(),
        _MockShareIntent(),
        toasts: toasts,
        openInViewer: (_) async {},
      );
      addTearDown(starting.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: cold.config()));
      for (var i = 0; i < 20 && find.text('splash').evaluate().isEmpty; i++) {
        await tester.pump();
      }
      starting.onSharedMedia([attachment('IMG_0042.jpg', 'jpeg', ShareIntentAttachmentType.image)]);
      await tester.idle();
      expect(toasts.errors, isEmpty);
      await tester.pumpAndSettle();
      expect(cold.current.name, TabShellRoute.name);
      expect(toasts.errors, [t.share_needs_server]);
    },
  );

  testWidgets('a photo shared in a session without a server while the app starts: opened once the splash has gone', (
    tester,
  ) async {
    await StoreService.I.put(StoreKey.localSession, true);
    addTearDown(() => StoreService.I.put(StoreKey.localSession, false));
    final cold = _ColdStartRouter();
    // The pages the navigator had when the viewer was asked for
    final pages = <String?>[];
    final starting = ShareIntentUploadStateNotifier(
      cold,
      _MockUpload(),
      _MockShareIntent(),
      openInViewer: (_) async => pages.addAll(cold.navigatorKey.currentState!.widget.pages.map((page) => page.name)),
      copies: copies,
    );
    addTearDown(starting.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: cold.config()));
    for (var i = 0; i < 20 && find.text('splash').evaluate().isEmpty; i++) {
      await tester.pump();
    }
    starting.onSharedMedia([attachment('IMG_0042.jpg', 'jpeg', ShareIntentAttachmentType.image)]);
    await tester.pumpAndSettle();
    expect(pages, [TabShellRoute.name]);
    expect(copies.discarded, isEmpty);
  });

  testWidgets('shared while the app starts: the restore page stays once the splash has given way to the tabs', (
    tester,
  ) async {
    final cold = _ColdStartRouter();
    final starting = ShareIntentUploadStateNotifier(cold, _MockUpload(), _MockShareIntent(), toasts: toasts);
    addTearDown(starting.dispose);
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: locales.values.toList(),
        path: translationsPath,
        startLocale: locales.values.first,
        fallbackLocale: locales.values.first,
        saveLocale: false,
        useFallbackTranslations: true,
        assetLoader: const CodegenLoader(),
        child: ProviderScope(
          overrides: [
            settingsFileServiceProvider.overrideWithValue(_SignedOut()),
            settingsFileIoProvider.overrideWithValue(_NoFiles()),
            tvModeProvider.overrideWithValue(false),
          ],
          child: Builder(
            builder: (context) => MaterialApp.router(
              localizationsDelegates: [...context.localizationDelegates, ...fallbackLocalizationDelegates],
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              routerConfig: cold.config(),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 20 && find.text('splash').evaluate().isEmpty; i++) {
      await tester.pump();
    }
    expect(find.text('splash'), findsOneWidget);
    // The splash page is on screen and has asked for the tabs: the file comes now, as at a cold start
    starting.onSharedMedia([
      attachment(
        'immuch360-settings.json',
        '{"format": "${SettingsFile.formatName}"}',
        ShareIntentAttachmentType.video,
      ),
    ]);
    await tester.pumpAndSettle();
    expect(cold.current.name, TabShellRoute.name);
    expect(find.byType(SettingsFileImportPage), findsOneWidget);
    expect(toasts.errors, isEmpty);
  });
}
