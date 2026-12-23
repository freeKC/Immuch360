// Send by light from the viewer (lot VQ1, plan of 17 December 2026, section 3.1, D6, D7, D11, D14, D19): the file
// fetched as Share fetches it, the long warning the first time on this device only, the sheet (the file and its
// estimate, the receiving app and its Play page, anyone who films can receive, the warning every time, reduced motion,
// the display scale hint and "Send anyway", the brightness, the 32 MB gate and the smaller copy of a photo), then the
// page with the file and the bar's texts, the files let go, and what is said at the end. On iPhone and iPad (lot
// VQ5-IOS-SEND): the oldest iOS that shows the page, Display Zoom's hint with "Send anyway", the brightness switch and
// the bar's texts of the iPhone, and no way to the page but through the sheet (M12). On Android TV and Google TV (lot
// VQ-TV-SEND): the web view of the TV read before anything is fetched, and what to do when it is too old; the warnings
// of a screen seen from the whole room; no link to open on the TV; Cancel focused first for the remote; the page told
// it is a TV, with what the display says for the log.

import 'dart:async';
import 'dart:io';

import 'package:auto_route/auto_route.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_rules.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_service.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_session.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_store.dart';
import 'package:immich_mobile/domain/services/media_bridge.service.dart';
import 'package:immich_mobile/domain/services/splat_viewer_host.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/light_send/pigeon_light_page_host.dart';
import 'package:immich_mobile/infrastructure/repositories/storage.repository.dart';
import 'package:immich_mobile/infrastructure/splat/pigeon_splat_viewer_host.dart';
import 'package:immich_mobile/platform/native_sync_api.g.dart';
import 'package:immich_mobile/presentation/widgets/light_send/light_send_flow.dart';
import 'package:immich_mobile/presentation/widgets/light_send/light_send_sheet.dart';
import 'package:immich_mobile/repositories/asset_media.repository.dart';
import 'package:immich_ui/immich_ui.dart' show scaffoldMessengerKey;
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;

import '../desktop/selection/selection_test_app.dart';
import '../test_utils.dart';

class _NativeSyncApi extends Mock implements NativeSyncApi {}

class _Storage extends Mock implements StorageRepository {}

/// The fetch of Share, answered by the test with a file of the size it asks
class _Media extends AssetMediaRepository {
  _Media(this.folder) : super(_NativeSyncApi(), _Storage());

  final Directory folder;
  final sizes = <ShareAssetType, int>{ShareAssetType.original: 5000000, ShareAssetType.preview: 400000};
  final fetched = <ShareAssetType>[];
  final released = <List<ShareFetchedFile>>[];

  @override
  Future<List<ShareFetchedFile>?> fetchShareFiles(
    List<BaseAsset> assets, {
    ShareAssetType fileType = ShareAssetType.original,
    Completer<void>? cancelCompleter,
    void Function(double progress)? onAssetDownloadProgress,
    bool Function()? mounted,
  }) async {
    fetched.add(fileType);
    final download = Directory(p.join(folder.path, 'download-${fetched.length}'))..createSync();
    final file = File(p.join(download.path, assets.single.name))..writeAsBytesSync(List.filled(sizes[fileType]!, 1));
    return [(file: file, temporary: download)];
  }

  @override
  Future<void> releaseShareFiles(List<ShareFetchedFile> files) async => released.add(files);
}

class _Host implements LightSendHost {
  Map<Object?, Object?>? scale;

  @override
  Future<SplatHostClosed> openLight(Uri pageUrl, {required String title, required bool raiseBrightness}) async =>
      SplatHostClosed.user;

  @override
  Future<void> close() async {}

  @override
  Future<Map<Object?, Object?>?> displayScale() async => scale;
}

class _OldWebView extends PigeonSplatViewerHost {
  _OldWebView() : super(listen: false);

  @override
  Future<int> webViewMajorVersion() async => 96;
}

/// The WebView of a TV: its version, and what its display says, given by the test
class _TvWebView extends PigeonSplatViewerHost {
  _TvWebView({this.major = 131}) : super(listen: false);

  final int major;

  @override
  Future<int> webViewMajorVersion() async => major;

  @override
  Future<String?> displayModes() async => 'mode 3840x2160 at 60.0 Hz (id 1); offers 3840x2160 at 60.0, 50.0 Hz';
}

/// The light page of an iPhone, the version of iOS and the screen given by the test
class _IosPage extends PigeonLightPageHost {
  _IosPage({this.shows = true, this.reading = const {'system': 'ios', 'scale': 3.0, 'nativeScale': 3.0}})
    : super(listen: false);

  final bool shows;
  final Map<Object?, Object?>? reading;

  @override
  Future<bool> showsPage() async => shows;

  @override
  Future<Map<Object?, Object?>?> displayScale() async => reading;
}

/// The sendings, recorded rather than shown
class _Service extends LightSendService {
  _Service(LightSendHost host) : super(bridge: LocalMediaBridge(), host: host, loadPage: () async => {});

  final sent =
      <
        ({
          File source,
          String name,
          int bytes,
          String lang,
          Map<String, String> texts,
          bool bright,
          bool existed,
          bool tv,
          String? display,
        })
      >[];
  LightSendOutcome outcome = const LightSendOutcome(LightSendEnd.closed, sent: Duration(seconds: 130));

  @override
  Future<LightSendOutcome> send({
    required File source,
    required String name,
    required int bytes,
    required String lang,
    required Map<String, String> texts,
    required String title,
    bool raiseBrightness = true,
    bool tv = false,
    String? display,
    void Function(LightSendEvent event)? onEvent,
  }) async {
    // The file is let go only after the page closed
    final existed = source.existsSync();
    sent.add((
      source: source,
      name: name,
      bytes: bytes,
      lang: lang,
      texts: texts,
      bright: raiseBrightness,
      existed: existed,
      tv: tv,
      display: display,
    ));
    return outcome;
  }
}

void main() {
  late Directory temp;
  late _Media media;
  late _Host host;
  late _Service service;
  late LightSendStore store;
  final t = StaticTranslations.instance;
  final photo = TestUtils.createRemoteAsset(id: 'remote-1').copyWith(name: 'IMG_0042.jpg');
  final video = TestUtils.createRemoteAsset(id: 'remote-2').copyWith(name: 'IMG_0043.mp4', type: AssetType.video);

  setUp(() {
    temp = Directory.systemTemp.createTempSync('light-send-flow-test');
    media = _Media(temp);
    host = _Host();
    service = _Service(host);
    store = LightSendStore(() async => File(p.join(temp.path, 'support', 'light_send.json')));
  });

  tearDown(() {
    if (temp.existsSync()) {
      temp.deleteSync(recursive: true);
    }
  });

  LightSendFlow flow({bool computer = true, bool tv = false, LightSendHost? withHost}) =>
      LightSendFlow(media: media, service: service, host: withHost ?? host, store: store, computer: computer, tv: tv);

  Future<BuildContext> pumpPage(WidgetTester tester, {bool reducedMotion = false}) async {
    final router = RootStackRouter.build(
      routes: [
        AutoRoute(
          path: '/',
          initial: true,
          page: PageInfo(
            'Page',
            builder: (_) => const Scaffold(body: SizedBox.expand(key: Key('page'))),
          ),
        ),
      ],
    );
    await pumpSelectionApp(tester, router: router, messenger: scaffoldMessengerKey, shell: false);
    await tester.pumpAndSettle();
    if (reducedMotion) {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        disableAnimations: true,
      );
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await tester.pumpAndSettle();
    }
    return tester.element(find.byKey(const Key('page')));
  }

  /// Lets the real file system go on until [finder] shows
  Future<void> until(WidgetTester tester, bool Function() condition) async {
    for (var i = 0; i < 200 && !condition(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(condition(), isTrue, reason: 'waited');
  }

  Finder key(String name) => find.byKey(Key(name));

  testWidgets('the long warning the first time only, the warning line every time, then the page', (tester) async {
    final context = await pumpPage(tester);
    unawaited(flow().send(context, photo));
    await until(tester, () => key('light_send_long_warning').evaluate().isNotEmpty);
    expect(find.text(t.light_send_warning_long), findsOneWidget);
    await tester.tap(key('light_send_understand'));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(find.text(t.light_send_warning), findsOneWidget);
    expect(find.text(t.light_send_receiver), findsOneWidget);
    expect(find.text(t.light_send_anyone), findsOneWidget);
    expect(find.text(t.light_send_with_vorqalux), findsOneWidget);
    expect(key('light_send_play_link'), findsOneWidget);
    expect(find.text('IMG_0042.jpg, 4.8 MiB'), findsOneWidget);
    expect(key('light_send_estimate'), findsOneWidget);
    expect(find.text(t.light_send_brightness_computer), findsOneWidget);
    expect(key('light_send_brightness'), findsNothing, reason: 'the switch is for Android');
    expect(key('light_send_reduced_motion'), findsNothing);
    expect(key('light_send_scale_hint'), findsNothing);
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty && media.released.isNotEmpty);
    final sent = service.sent.single;
    expect(sent.name, 'IMG_0042.jpg');
    expect(sent.bytes, 5000000);
    expect(sent.lang, 'en');
    // The page puts the name of the file the element holds (the user may choose or drop another one on it)
    expect(sent.texts['ready'], t.light_send_bar_ready_computer(name: '{name}'));
    expect(sent.texts['sending'], t.light_send_bar_sending(name: '{name}'));
    expect(sent.texts['stopsIn'], contains('{time}'));
    expect(sent.texts['keep'], t.light_send_bar_keep);
    // A phone answers the element's "Choose another file" with nothing: the bar says where to choose it (M8)
    expect(sent.texts['chooserRefused'], t.light_send_bar_chooser_refused);
    expect(sent.existed, isTrue);
    expect(await tester.runAsync(store.warningRead), isTrue);
    await until(tester, () => find.text(t.light_send_sent_for(time: '2:10')).evaluate().isNotEmpty);

    // The second time: no long warning, the warning line again
    unawaited(flow().send(context, photo));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(key('light_send_long_warning'), findsNothing);
    expect(find.text(t.light_send_warning), findsOneWidget);
    await tester.tap(key('light_send_cancel'));
    await until(tester, () => media.released.length == 2);
    expect(service.sent, hasLength(1), reason: 'Cancel opens nothing');
  });

  testWidgets('the long warning given up: nothing opens, the next time asks again', (tester) async {
    final context = await pumpPage(tester);
    unawaited(flow().send(context, photo));
    await until(tester, () => key('light_send_long_warning').evaluate().isNotEmpty);
    await tester.tap(find.text(t.cancel));
    await until(tester, () => media.released.length == 1);
    expect(key('light_send_sheet'), findsNothing);
    expect(service.sent, isEmpty);
    expect(await tester.runAsync(store.warningRead), isFalse);
  });

  testWidgets('reduced motion asked by the system: one more line, nothing refused', (tester) async {
    await tester.runAsync(store.setWarningRead);
    final context = await pumpPage(tester, reducedMotion: true);
    unawaited(flow().send(context, photo));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(find.text(t.light_send_reduced_motion), findsOneWidget);
    expect(key('light_send_continue'), findsOneWidget);
  });

  testWidgets('a display scale that resamples: the hint, and "Send anyway"', (tester) async {
    await tester.runAsync(store.setWarningRead);
    host.scale = {
      'system': 'linux',
      'session': 'wayland',
      'logicalWidth': 1536,
      'logicalHeight': 864,
      'scale': 2,
      'modeWidth': 1920,
      'modeHeight': 1080,
    };
    final context = await pumpPage(tester);
    unawaited(flow().send(context, photo));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(find.text(t.light_send_scale_hint), findsOneWidget);
    expect(find.text(t.light_send_anyway), findsOneWidget);
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty);
  });

  testWidgets('a scale that cannot be read under Wayland: the hint as advice', (tester) async {
    await tester.runAsync(store.setWarningRead);
    host.scale = {'system': 'linux', 'session': 'wayland', 'logicalWidth': 1920, 'logicalHeight': 1080, 'scale': 1};
    final context = await pumpPage(tester);
    unawaited(flow().send(context, photo));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(find.text(t.light_send_scale_advice), findsOneWidget);
    expect(find.text(t.continue$), findsOneWidget);
  });

  testWidgets('a video over 32 MB: the other ways, no Continue', (tester) async {
    await tester.runAsync(store.setWarningRead);
    media.sizes[ShareAssetType.original] = 40 << 20;
    final context = await pumpPage(tester);
    unawaited(flow().send(context, video));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(find.text(t.light_send_too_large_computer(fileSize: '40.0 MiB')), findsOneWidget);
    expect(key('light_send_continue'), findsNothing);
    expect(key('light_send_smaller'), findsNothing);
    expect(key('light_send_warning'), findsNothing);
  });

  testWidgets('a photo of the server over 32 MB: its smaller copy, then the sheet of that copy', (tester) async {
    await tester.runAsync(store.setWarningRead);
    media.sizes[ShareAssetType.original] = 40 << 20;
    final context = await pumpPage(tester);
    unawaited(flow().send(context, photo));
    await until(tester, () => key('light_send_smaller').evaluate().isNotEmpty);
    await tester.tap(key('light_send_smaller'));
    await until(tester, () => key('light_send_continue').evaluate().isNotEmpty);
    expect(media.fetched, [ShareAssetType.original, ShareAssetType.preview]);
    expect(find.text('IMG_0042.jpg, 390.6 KiB'), findsOneWidget);
    expect(media.released, hasLength(1), reason: 'the original let go when the copy was asked');
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty);
    expect(service.sent.single.bytes, 400000);
    await until(tester, () => media.released.length == 2);
  });

  testWidgets('Android: the brightness switch, kept for the next time, and its texts', (tester) async {
    await tester.runAsync(store.setWarningRead);
    final context = await pumpPage(tester);
    unawaited(flow(computer: false).send(context, photo));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(key('light_send_brightness_computer'), findsNothing);
    await tester.ensureVisible(key('light_send_brightness'));
    await tester.pumpAndSettle();
    await tester.tap(key('light_send_brightness'));
    await tester.pump();
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty);
    expect(service.sent.single.bright, isFalse);
    expect(service.sent.single.texts['ready'], t.light_send_bar_ready_phone(name: '{name}'));
    // Written as the switch moved, by the file system: read again until it has
    bool? kept;
    for (var i = 0; i < 100 && kept != false; i++) {
      kept = await tester.runAsync(store.raiseBrightness);
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(kept, isFalse);
  });

  testWidgets('Android: a WebView older than 97 says so before anything is fetched', (tester) async {
    final context = await pumpPage(tester);
    unawaited(flow(computer: false, withHost: _OldWebView()).send(context, photo));
    await until(tester, () => find.text(t.light_send_no_webview).evaluate().isNotEmpty);
    expect(media.fetched, isEmpty);
  });

  testWidgets('iPhone: an iOS older than the page says so before anything is fetched', (tester) async {
    final context = await pumpPage(tester);
    unawaited(flow(computer: false, withHost: _IosPage(shows: false)).send(context, photo));
    await until(tester, () => find.text(t.light_send_no_webview).evaluate().isNotEmpty);
    expect(media.fetched, isEmpty);
    expect(service.sent, isEmpty);
  });

  testWidgets('iPhone: the brightness switch, and the bar says how this page closes on an iPhone', (tester) async {
    await tester.runAsync(store.setWarningRead);
    final context = await pumpPage(tester);
    unawaited(flow(computer: false, withHost: _IosPage()).send(context, photo));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(key('light_send_brightness'), findsOneWidget);
    expect(key('light_send_brightness_computer'), findsNothing);
    expect(key('light_send_scale_hint'), findsNothing, reason: 'Default zoom: pixel for pixel');
    expect(key('light_send_scale_advice'), findsNothing);
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty);
    expect(service.sent.single.texts['ready'], t.light_send_bar_ready_iphone(name: '{name}'));
    expect(service.sent.single.bright, isTrue);
  });

  testWidgets('iPhone with Display Zoom: its own hint, and "Send anyway"', (tester) async {
    await tester.runAsync(store.setWarningRead);
    final context = await pumpPage(tester);
    final zoomed = _IosPage(reading: const {'system': 'ios', 'scale': 3.0, 'nativeScale': 3.65625});
    unawaited(flow(computer: false, withHost: zoomed).send(context, photo));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(find.text(t.light_send_scale_hint_iphone), findsOneWidget);
    expect(find.text(t.light_send_scale_hint), findsNothing, reason: 'the display scale of a computer');
    expect(find.text(t.light_send_anyway), findsOneWidget);
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty);
  });

  testWidgets('iPhone: no way to the page but through the warning and the sheet', (tester) async {
    final context = await pumpPage(tester);
    final iphone = flow(computer: false, withHost: _IosPage());
    // The long warning given up
    unawaited(iphone.send(context, photo));
    await until(tester, () => key('light_send_long_warning').evaluate().isNotEmpty);
    expect(service.sent, isEmpty);
    await tester.tap(find.text(t.cancel));
    await until(tester, () => media.released.length == 1);
    expect(service.sent, isEmpty);
    // The warning's closing animation ends before the next sending asks again
    await tester.pumpAndSettle();
    // Read, then the sheet cancelled
    unawaited(iphone.send(context, photo));
    await until(tester, () => key('light_send_long_warning').evaluate().isNotEmpty);
    await tester.tap(key('light_send_understand'));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(find.text(t.light_send_warning), findsOneWidget);
    expect(service.sent, isEmpty, reason: 'nothing opens while the sheet shows');
    await tester.tap(key('light_send_cancel'));
    await until(tester, () => media.released.length == 2);
    expect(service.sent, isEmpty);
    await tester.pumpAndSettle();
    // Continue: the page, once
    unawaited(iphone.send(context, photo));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(find.text(t.light_send_warning), findsOneWidget, reason: 'the warning line every time');
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty);
    expect(service.sent, hasLength(1));
  });

  testWidgets('an element that cannot start in this web view: said as a web view too old', (tester) async {
    await tester.runAsync(store.setWarningRead);
    service.outcome = const LightSendOutcome(LightSendEnd.noWebView);
    final context = await pumpPage(tester);
    unawaited(flow().send(context, photo));
    await until(tester, () => key('light_send_continue').evaluate().isNotEmpty);
    await tester.tap(key('light_send_continue'));
    await until(tester, () => find.text(t.light_send_no_webview).evaluate().isNotEmpty);
  });

  testWidgets('the app in French: the element in French too', (tester) async {
    await tester.runAsync(store.setWarningRead);
    final context = await pumpPage(tester);
    await context.setLocale(const Locale('fr'));
    await tester.pumpAndSettle();
    final page = tester.element(find.byKey(const Key('page')));
    unawaited(flow().send(page, photo));
    await until(tester, () => key('light_send_continue').evaluate().isNotEmpty);
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty);
    expect(service.sent.single.lang, 'fr');
    // English again for the tests after this one
    await page.setLocale(const Locale('en'));
    await tester.pumpAndSettle();
  });

  testWidgets('Android TV: a web view older than 97, or none, says what to do, before anything is fetched', (
    tester,
  ) async {
    final context = await pumpPage(tester);
    for (final major in [96, 0]) {
      unawaited(flow(computer: false, tv: true, withHost: _TvWebView(major: major)).send(context, photo));
      await until(tester, () => find.text(t.light_send_no_webview_tv).evaluate().isNotEmpty);
      expect(find.text(t.light_send_no_webview), findsNothing, reason: 'the line of a phone');
      expect(media.fetched, isEmpty, reason: 'WebView $major');
      expect(service.sent, isEmpty);
      scaffoldMessengerKey.currentState?.clearSnackBars();
      await tester.pumpAndSettle();
    }
    // 97 shows the page: the sheet follows
    unawaited(flow(computer: false, tv: true, withHost: _TvWebView(major: 97)).send(context, photo));
    await until(tester, () => key('light_send_long_warning').evaluate().isNotEmpty);
    expect(media.fetched, [ShareAssetType.original]);
  });

  testWidgets('Android TV: the warnings of a screen seen from the whole room, Cancel focused first, no link', (
    tester,
  ) async {
    final context = await pumpPage(tester);
    unawaited(flow(computer: false, tv: true, withHost: _TvWebView()).send(context, photo));
    await until(tester, () => key('light_send_long_warning').evaluate().isNotEmpty);
    expect(find.text(t.light_send_warning_long_tv), findsOneWidget);
    expect(find.text(t.light_send_warning_long), findsNothing);
    // The remote starts on Cancel: "I understand" is one press away, never the first OK
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, t.cancel)).autofocus, isTrue);
    expect(tester.widget<FilledButton>(key('light_send_understand')).autofocus, isFalse);
    await tester.tap(key('light_send_understand'));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(find.text(t.light_send_warning_tv), findsOneWidget);
    expect(find.text(t.light_send_warning), findsNothing);
    expect(find.text(t.light_send_receiver), findsOneWidget, reason: 'the app goes on the phone that films');
    // The receiving app goes on the phone, and a TV has no browser for the site: nothing here opens a link on the TV
    expect(key('light_send_play_link'), findsNothing);
    expect(key('light_send_with_vorqalux'), findsOneWidget, reason: 'the credit stays, as text');
    expect(find.ancestor(of: key('light_send_with_vorqalux'), matching: find.byType(InkWell)), findsNothing);
    expect(tester.widget<TextButton>(key('light_send_cancel')).autofocus, isTrue);
    expect(tester.widget<FilledButton>(key('light_send_continue')).autofocus, isFalse);
    expect(key('light_send_brightness'), findsOneWidget);
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty);
    final sent = service.sent.single;
    expect(sent.tv, isTrue);
    expect(sent.display, contains('WebView 131'));
    expect(sent.display, contains('mode 3840x2160 at 60.0 Hz'));
    // Back of the remote closes the page, as on a phone
    expect(sent.texts['ready'], t.light_send_bar_ready_phone(name: '{name}'));
  });

  testWidgets('Android TV: a file over 32 MiB says what a TV can send instead', (tester) async {
    await tester.runAsync(store.setWarningRead);
    media.sizes[ShareAssetType.original] = 40 << 20;
    final context = await pumpPage(tester);
    unawaited(flow(computer: false, tv: true, withHost: _TvWebView()).send(context, video));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(find.text(t.light_send_too_large_tv(fileSize: '40.0 MiB')), findsOneWidget);
    expect(find.text(t.light_send_too_large_phone(fileSize: '40.0 MiB')), findsNothing, reason: 'no Share on a TV');
    expect(key('light_send_continue'), findsNothing);
  });

  testWidgets("Android TV: an element that cannot start in the TV's web view says what to do", (tester) async {
    await tester.runAsync(store.setWarningRead);
    service.outcome = const LightSendOutcome(LightSendEnd.noWebView);
    final context = await pumpPage(tester);
    unawaited(flow(computer: false, tv: true, withHost: _TvWebView()).send(context, photo));
    await until(tester, () => key('light_send_continue').evaluate().isNotEmpty);
    await tester.tap(key('light_send_continue'));
    await until(tester, () => find.text(t.light_send_no_webview_tv).evaluate().isNotEmpty);
  });

  testWidgets('a phone and a computer: told nothing of a TV, their links and lines as before', (tester) async {
    await tester.runAsync(store.setWarningRead);
    final context = await pumpPage(tester);
    unawaited(flow(computer: false, withHost: _TvWebView()).send(context, photo));
    await until(tester, () => key('light_send_sheet').evaluate().isNotEmpty);
    expect(key('light_send_play_link'), findsOneWidget);
    expect(find.text(t.light_send_warning), findsOneWidget);
    expect(tester.widget<TextButton>(key('light_send_cancel')).autofocus, isFalse);
    await tester.tap(key('light_send_continue'));
    await until(tester, () => service.sent.isNotEmpty);
    expect(service.sent.single.tv, isFalse);
    expect(service.sent.single.display, isNull, reason: 'the display is read for the log of a TV only');
  });

  test('the estimate in words', () {
    expect(lightSendEstimateText(const Duration(seconds: 21), t), t.light_send_estimate_seconds(count: 21));
    expect(lightSendEstimateText(const Duration(seconds: 123), t), t.light_send_estimate_minutes(count: 3));
    expect(lightSendEstimateText(null, t), isNull);
    expect(lightSendEstimateUnits(const Duration(seconds: 123)).count, 3);
  });
}
