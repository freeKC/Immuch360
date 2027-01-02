import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:auto_route/auto_route.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/constants.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/data/store.dart';
import 'package:immich_mobile/desktop/platform/desktop_apis.dart';
import 'package:immich_mobile/desktop/platform/desktop_overrides.dart';
import 'package:immich_mobile/domain/services/background_worker.service.dart';
import 'package:immich_mobile/domain/services/film_download/film_download_link.dart';
import 'package:immich_mobile/domain/services/tiff_photos.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/pages/common/splash_screen.page.dart';
import 'package:immich_mobile/presentation/widgets/play_on_screen/remote_play_dock.widget.dart';
import 'package:immich_mobile/presentation/widgets/play_on_screen/screen_play_sign_in_completion.dart';
import 'package:immich_mobile/presentation/widgets/tv/tv_shell.widget.dart';
import 'package:immich_mobile/providers/app_life_cycle.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/share_intent_upload.provider.dart';
import 'package:immich_mobile/providers/backup/background_work_switch.provider.dart';
import 'package:immich_mobile/providers/drone/dji_attach_launch.provider.dart';
import 'package:immich_mobile/providers/drone/dji_link.provider.dart';
import 'package:immich_mobile/providers/infrastructure/immersive.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/infrastructure/store.provider.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/locale_provider.dart';
import 'package:immich_mobile/providers/network/film_downloads.provider.dart';
import 'package:immich_mobile/providers/pairing/phone_pairing.provider.dart';
import 'package:immich_mobile/providers/pairing/screen_pairing.provider.dart';
import 'package:immich_mobile/providers/play_on_screen/screen_play_sign_in.dart';
import 'package:immich_mobile/providers/play_on_screen/screen_player.provider.dart';
import 'package:immich_mobile/providers/rate_app.provider.dart';
import 'package:immich_mobile/providers/routes.provider.dart';
import 'package:immich_mobile/providers/theme.provider.dart';
import 'package:immich_mobile/providers/view_intent/view_intent_handler.provider.dart';
import 'package:immich_mobile/repositories/asset_media.repository.dart';
import 'package:immich_mobile/routing/app_navigation_observer.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/deep_link.service.dart';
import 'package:immich_mobile/services/shared_copies.service.dart';
import 'package:immich_mobile/theme/dynamic_theme.dart';
import 'package:immich_mobile/theme/theme_data.dart';
import 'package:immich_mobile/utils/app_health.dart';
import 'package:immich_mobile/utils/bootstrap.dart';
import 'package:immich_mobile/utils/cache/custom_image_cache.dart';
import 'package:immich_mobile/utils/cache/widgets_binding.dart';
import 'package:immich_mobile/utils/debug_print.dart';
import 'package:immich_mobile/utils/fallback_localizations.dart';
import 'package:immich_mobile/utils/libsmb2_license.dart';
import 'package:immich_mobile/utils/licenses.dart';
import 'package:immich_mobile/utils/litert_licenses.dart';
import 'package:immich_mobile/utils/meta_spatial_licenses.dart';
import 'package:immich_mobile/utils/migration.dart';
import 'package:immich_mobile/utils/mpv_android_licenses.dart';
import 'package:immich_mobile/utils/pairing_licenses.dart';
import 'package:immich_mobile/utils/play_review_licenses.dart';
import 'package:immich_mobile/utils/splat_viewer_licenses.dart';
import 'package:immich_mobile/utils/vorqalux_sender_licenses.dart';
import 'package:immich_mobile/utils/zstd_licenses.dart';
import 'package:immich_mobile/wm_executor.dart';
import 'package:immich_ui/immich_ui.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:logging/logging.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:timezone/data/latest.dart';

void main() async {
  // The computers start from lib/main_desktop.dart, which sets up the window first
  if (CurrentPlatform.isDesktop) {
    throw StateError('Immuch360 Desktop starts from lib/main_desktop.dart: flutter run -t lib/main_desktop.dart');
  }
  await runImmich();
}

/// The start of the app, shared with the desktop entry point (main_desktop.dart): [beforeStart] runs once the binding
/// exists, before anything else
Future<void> runImmich({Future<void> Function()? beforeStart}) async {
  try {
    // https://github.com/flutter/flutter/issues/118384
    // Android only: Render maps into a TextureView
    // By default, MapLibre will embed them into platform views, using Virtual Display. For some reason Flutter has a bug
    // that leaks a presentation window and SurfaceFlinger layer for every map built, and it is never discarded
    MapLibreMap.useHybridComposition = true;

    ImmichWidgetsBinding();
    await beforeStart?.call();
    unawaited(BackgroundWorkerLockService(PlatformApis.backgroundWorkerLock()).lock());
    await EasyLocalization.ensureInitialized();
    final (dataController, apiService) = await Bootstrap.initDomain();
    await initApp();
    // Warm-up isolate pool for worker manager
    await workerManagerPatch.init(dynamicSpawning: true, isolatesCount: max(Platform.numberOfProcessors - 1, 5));
    await migrateDatabaseIfNeeded(
      dataController.db,
      PlatformApis.nativeSync(),
      PlatformApis.permission(),
      PlatformApis.backgroundWorkerFg(),
    );
    // Before the first frame, so that the first screen is already laid out for the remote on a TV
    final tvDevice = await readTvDeviceInfo();
    // What the Dart TIFF decoder of Android may take of this device: less on a TV and a device of little memory
    TiffBudget.current = TiffBudget.forDevice(
      isTelevision: tvDevice.isTelevision,
      isLowRamDevice: tvDevice.isLowRamDevice,
      totalMemoryBytes: await readTotalMemoryBytes(),
      maxTextureSize: tvDevice.maxTextureSize,
    );
    final imageCache = PaintingBinding.instance.imageCache;
    if (tvDevice.isTelevision && imageCache is CustomImageCache) {
      imageCache.limitForTelevision();
    }
    // The stalls of the main thread and why the app ended last time, to the Logs page
    unawaited(AppHealthReports.listen());

    runApp(
      ProviderScope(
        overrides: [
          ...Store.overrideWith(dataController: dataController, apiService: apiService),
          tvDeviceProvider.overrideWithValue(tvDevice),
          if (CurrentPlatform.isDesktop) ...desktopOverrides(),
        ],
        child: const MainWidget(),
      ),
    );
  } catch (error, stack) {
    Logger('main').severe('Failed to start', error, stack);
    runApp(BootstrapErrorWidget(error: error.toString(), stack: stack.toString()));
  }
}

Future<void> initApp() async {
  await initializeDateFormatting();

  if (Platform.isAndroid) {
    try {
      await FlutterDisplayMode.setHighRefreshRate();
      dPrint(() => "Enabled high refresh mode");
    } catch (e) {
      dPrint(() => "Error setting high refresh rate: $e");
    }
  }

  await DynamicTheme.fetchSystemPalette();

  final log = Logger("ImmichErrorLogger");

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    log.severe(
      'FlutterError - Catch all',
      "$details\nException: ${details.exception}\nLibrary: ${details.library}\nContext: ${details.context}",
      details.stack,
    );
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    log.severe('PlatformDispatcher - Catch all', error, stack);
    return true;
  };

  initializeTimeZones();

  // Initialize the file downloader
  await FileDownloader().configure(
    // maxConcurrent: 6, maxConcurrentByHost(server):6, maxConcurrentByGroup: 3

    // On Android, if files are larger than 256MB, run in foreground service
    globalConfig: [(Config.holdingQueue, (6, 6, 3)), (Config.runInForegroundIfFileLargerThan, 256)],
  );

  await FileDownloader().trackTasksInGroup(kDownloadGroupLivePhoto, markDownloadedComplete: false);

  unawaited(FileDownloader().trackTasks());

  LicenseRegistry.addLicense(() async* {
    for (final license in nonPubLicenses.entries) {
      yield LicenseEntryWithLineBreaks([license.key], license.value);
    }
  });
  // libsmb2, the native library of the SMB shares (lib/utils/libsmb2_license.dart)
  LicenseRegistry.addLicense(libsmb2Licenses);
  // The noble libraries of the browser page of the big screens, ZXing on Android (lib/utils/pairing_licenses.dart)
  LicenseRegistry.addLicense(pairingLicenses);
  // LiteRT, the engine of the AI relief, in the quest flavour (lib/utils/litert_licenses.dart)
  LicenseRegistry.addLicense(liteRtLicenses);
  // zstd-jni, which reads the splats of SPZ version 4, in the quest flavour (lib/utils/zstd_licenses.dart)
  LicenseRegistry.addLicense(zstdLicenses);
  // libmpv, which plays the films the headset cannot decode, in the quest flavour (lib/utils/mpv_android_licenses.dart)
  LicenseRegistry.addLicense(mpvAndroidLicenses);
  // The Meta Spatial SDK of the Quest viewer and its splat module, listed as active in the builds that offer the
  // Gaussian splats (lib/utils/meta_spatial_licenses.dart)
  LicenseRegistry.addLicense(metaSpatialLicenses);
  // Spark, three.js and the crates of Spark's WebAssembly, of the splat viewer of the computers, phones and tablets
  // (lib/utils/splat_viewer_licenses.dart)
  LicenseRegistry.addLicense(splatViewerLicenses);
  // Google Play In-App Review, Google Play's card to rate the app, in the phone flavour
  // (lib/utils/play_review_licenses.dart)
  LicenseRegistry.addLicense(playReviewLicenses);
  // VORQALUX, the library of the light transfer, and the crates it links, in the builds that carry it only (the GitHub
  // builds, IMMUCH360_LIGHT_LINK): elsewhere the compiler leaves the entry out (packages/immuch_vorqalux)
  if (lightLinkBuilt) {
    LicenseRegistry.addLicense(vorqaluxLicenseEntries);
    // VORQALUX's web sender of Send by light, its released notice as it is (lib/utils/vorqalux_sender_licenses.dart)
    LicenseRegistry.addLicense(vorqaluxSenderLicenses);
  }
}

class ImmichApp extends ConsumerStatefulWidget {
  const ImmichApp({super.key});

  @override
  ImmichAppState createState() => ImmichAppState();
}

class ImmichAppState extends ConsumerState<ImmichApp> with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        dPrint(() => "[APP STATE] resumed");
        unawaited(ref.read(appStateProvider.notifier).handleAppResume());
        unawaited(ref.read(viewIntentHandlerProvider).onAppResumed());
        unawaited(ref.read(djiAttachLaunchProvider).check());
      case AppLifecycleState.inactive:
        dPrint(() => "[APP STATE] inactive");
        ref.read(appStateProvider.notifier).handleAppInactivity();
      case AppLifecycleState.paused:
        dPrint(() => "[APP STATE] paused");
        unawaited(ref.read(appStateProvider.notifier).handleAppPause());
      case AppLifecycleState.detached:
        dPrint(() => "[APP STATE] detached");
        unawaited(ref.read(appStateProvider.notifier).handleAppDetached());
      case AppLifecycleState.hidden:
        dPrint(() => "[APP STATE] hidden");
        ref.read(appStateProvider.notifier).handleAppHidden();
    }
  }

  Future<void> initApp() async {
    WidgetsBinding.instance.addObserver(this);
    // A computer has no system bars, and flutter_local_notifications 17 no Windows implementation
    if (CurrentPlatform.isDesktop) {
      return;
    }
    // Draw the app from edge to edge
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    await _setNavigationBarColor();

    await FlutterLocalNotificationsPlugin().initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/notification_icon'),
        iOS: DarwinInitializationSettings(),
      ),
      onDidReceiveNotificationResponse: _onNotificationTapped,
    );
  }

  /// A tap on the notification of the end of a film download on iPhone and iPad (its payload, film_download_link.dart)
  /// opens Downloaded films; the other notifications of the plugin carry no such payload and keep doing nothing
  void _onNotificationTapped(NotificationResponse response) {
    final payload = response.payload;
    final link = payload == null ? null : parseFilmDownloadLink(Uri.tryParse(payload) ?? Uri());
    if (link == null || !mounted) {
      return;
    }
    unawaited(ref.read(appRouterProvider).push(const DownloadedFilmsRoute()));
  }

  Future<void> _setNavigationBarColor() async {
    SystemUiOverlayStyle overlayStyle = const SystemUiOverlayStyle(systemNavigationBarColor: Colors.transparent);
    if (Platform.isAndroid) {
      // Android 8 does not support transparent app bars
      final info = await DeviceInfoPlugin().androidInfo;
      if (!mounted) {
        return;
      }

      if (info.version.sdkInt <= 26) {
        overlayStyle = context.isDarkTheme ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light;
      }
    }
    SystemChrome.setSystemUIOverlayStyle(overlayStyle);
  }

  Future<DeepLink> _deepLinkBuilder(PlatformDeepLink deepLink) async {
    final deepLinkHandler = ref.read(deepLinkServiceProvider);
    final currentRouteName = ref.read(currentRouteNameProvider.notifier).state;

    final isColdStart = currentRouteName == null || currentRouteName == SplashScreenRoute.name;

    PageRouteInfo? route;
    // The address of a big screen, from the browser page it serves (sign in with your phone): the Connect page scans
    // its code; a big screen itself ignores the link
    if (deepLink.uri.scheme == 'immuch360' && deepLink.uri.host == 'pair') {
      final address = await pairingLinkAddress(deepLink.uri, isBigScreen: () => isBigScreenNow(ref));
      if (address != null && currentRouteName == ConnectScreenRoute.name) {
        ref.read(pendingPairingLinkProvider.notifier).state = address;
        return DeepLink.none;
      }
      route = address == null ? null : ConnectScreenRoute(linkedAddress: address);
    } else if (parseFilmDownloadLink(deepLink.uri) case final link?) {
      // The notification of a film download: Downloaded films, and Retry or Resume set the film going again
      final filmId = link.filmId;
      if (filmId != null) {
        unawaited(ref.read(filmDownloadsProvider.notifier).resumeFromNotification(filmId));
      }
      route = const DownloadedFilmsRoute();
    } else if (deepLink.uri.scheme == "immich") {
      route = await deepLinkHandler.handleScheme(deepLink, ref);
    } else if (deepLink.uri.host == "my.immich.app") {
      route = await deepLinkHandler.handleMyImmichApp(deepLink, ref);
    } else if (deepLink.uri.scheme == 'file' || deepLink.uri.scheme == 'content') {
      // Immuch360: a photo or a video another app hands over ("Open with"), which the view intent handler opens. Its
      // path is no route of the app: taken as one, it sent an app already open back to its splash page.
      return isColdStart ? DeepLink.defaultPath : DeepLink.none;
    } else {
      return DeepLink.path(deepLink.path);
    }

    if (route == null) {
      return isColdStart ? DeepLink.defaultPath : DeepLink.none;
    }

    // We need to replace the route if the destination is the current route
    if (!isColdStart) {
      unawaited(
        ref.read(appRouterProvider).pushAndPopUntil(route, predicate: (r) => r.settings.name != route!.routeName),
      );
      return DeepLink.none;
    }

    if (deepLink.initial) {
      return DeepLink([SplashScreenRoute(deepLink: route)]);
    }

    return DeepLink([
      // we need something to segue back to if the app was cold started
      if (isColdStart) const TabShellRoute(children: [MainTimelineRoute()]),
      route,
    ]);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    Intl.defaultLocale = context.locale.toLanguageTag();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      configureFileDownloaderNotifications();
    });
  }

  @override
  void initState() {
    super.initState();
    unawaited(initApp().then((_) => dPrint(() => "App Init Completed")));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // needs to be delayed so that EasyLocalization is working
      // On, and on a television only while backup is (background_work_switch.provider.dart)
      ref.listenManual(backgroundWorkSwitchProvider, (_, _) {}, fireImmediately: true);
      if (Platform.isAndroid) {
        unawaited(
          ref
              .read(backgroundWorkerFgServiceProvider)
              .saveNotificationMessage(
                StaticTranslations.instance.uploading_media,
                StaticTranslations.instance.backup_background_service_default_notification,
              ),
        );
      }
    });

    ref.read(viewIntentHandlerProvider).init();
    ref.read(shareIntentUploadProvider.notifier).init();
    unawaited(ref.read(assetMediaRepositoryProvider).cleanupStaleShareFiles());
    if (CurrentPlatform.isAndroid) {
      unawaited(SharedCopies().discardOld());
    }
    // A DJI remote plugged in with "Open this screen when the remote is plugged in" on (on by default on a phone)
    unawaited(ref.read(djiAttachLaunchProvider).check());
    // The DJI settings an earlier build kept under keys no longer read
    unawaited(djiForgetRetiredSettings(ref.read(storeServiceProvider)));
    // Meta Quest detection, asked once: 360 media open in the immersive viewer there
    unawaited(ref.read(isHorizonOsProvider.future));
    // Play from a phone: a big screen listens for its linked phones while the app is in front (play on the TV)
    ref.read(screenPlayerProvider);
    // Whether this build offers the Gaussian splats, from the certificate of the APK: not the Meta Horizon Store build
    unawaited(ref.read(splatsInThisBuildProvider.future));
    // The invitation to rate the app, in the builds of the stores only (lib/providers/rate_app.provider.dart)
    unawaited(startRateApp(ref));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void reassemble() {
    if (kDebugMode) {
      unawaited(NetworkRepository.init());
    }
    super.reassemble();
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(appRouterProvider);
    final immichTheme = ref.watch(immichThemeProvider);
    final tvMode = ref.watch(tvModeProvider);
    // A linked phone signed this screen in from "Play on…": the app leaves its sign in page, as after any sign in
    ref.listen(screenPlaySignedInProvider, (_, signedIn) {
      if (signedIn != null) {
        ref.read(screenPlaySignedInProvider.notifier).state = null;
        unawaited(completeScreenPlaySignIn(ref, signedIn));
      }
    });

    return ProviderScope(
      overrides: [localeProvider.overrideWithValue(context.locale)],
      child: MaterialApp.router(
        title: 'Immuch360',
        debugShowCheckedModeBanner: !kScreenshotMode,
        scaffoldMessengerKey: scaffoldMessengerKey,
        localizationsDelegates: [...context.localizationDelegates, ...fallbackLocalizationDelegates],
        supportedLocales: context.supportedLocales,
        locale: context.locale,
        themeMode: ref.watch(appThemeModeProvider),
        darkTheme: getThemeData(colorScheme: immichTheme.dark, locale: context.locale, tvMode: tvMode),
        theme: getThemeData(colorScheme: immichTheme.light, locale: context.locale, tvMode: tvMode),
        builder: (context, child) {
          // The keys and the close guard of the window on a computer, see DesktopShell
          final app = CurrentPlatform.isDesktop ? desktopAppShell(child!) : child!;
          return ImmichTranslationProvider(
            translations: ImmichTranslations(
              submit: context.t.submit,
              password: context.t.password,
              undo: context.t.undo,
            ),
            // The remote control layout (Android TV): margins, focus ring and remote keys, see TvShell. Always there,
            // turned on and off in place, so that the open page takes the other layout without a new start of the app
            child: ImmichThemeProvider(
              colorScheme: context.colorScheme,
              // A film that plays on a screen from this phone: its mini controller at the bottom of every page
              child: TvShell(
                enabled: tvMode,
                child: RemotePlayDock(child: app),
              ),
            ),
          );
        },
        routerConfig: router.config(
          deepLinkBuilder: _deepLinkBuilder,
          navigatorObservers: () => [AppNavigationObserver(ref: ref), TransitioningRouteObserver()],
        ),
      ),
    );
  }
}

class MainWidget extends StatelessWidget {
  const MainWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return EasyLocalization(
      supportedLocales: supportedLocales,
      path: translationsPath,
      useFallbackTranslations: true,
      fallbackLocale: defaultLocale,
      assetLoader: const CodegenLoader(),
      child: const ImmichApp(),
    );
  }
}
