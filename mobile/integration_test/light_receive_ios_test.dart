// Receive by light on iPhone and iPad, in the iOS simulator of the free runner (lot VQ5-IOS-RX,
// .github/workflows/immuch360-ios-light-sim.yml, driven by .github/ios/light_sim.py receive). One part per run, by
// IMMUCH360_LIGHT_SIM_PART, each with the access to Photos the driver set before the launch (simctl privacy):
//
// - "photo-full" (full access): a JPEG offered, Receive tapped on the page, the photo in Photos and in the album
//   Immuch360, the viewer asked to open it, the photo read back from Photos with the SHA-256 of the case;
// - "photo-addonly" (add-only access): the same JPEG in Photos without an album, the page says so, no viewer; its local
//   identifier printed for the next part;
// - "readback" (full access again): that photo read back, in no album Immuch360, with the SHA-256 of the case;
// - "photo-none" (no access): the JPEG kept in the app under Application Support, offered to Save to Files;
// - "files": a plain file kept under Application Support (never Documents), Save to Files tapped and the system's
//   sheet presented, then dismissed; then "Receive another file" and a settings .json kept as a plain file, never
//   routed to Restore;
// - "settings" (lot VQ6-SETTINGS-LIGHT): Settings by light as a new iPhone or iPad does it, from the first restore
//   page: "Receive by light" opens the receive page in its settings mode, which shows the code the debug build is
//   given (IMMUCH360_SETTINGS_LIGHT_CODE_FOR_TEST) and hides it once the camera reads a signal; a settings file sealed
//   with that code at the level "Settings, accounts and passwords" (.github/ios/settings-light-accounts.json, fake
//   secrets) comes through the camera's Swift path, Receive is tapped, and the restore page opens with its preview,
//   its level read from the content and no passphrase asked; the file lands nowhere (no Photos, no kept file).
//
// The simulator has no camera: the debug build's test frame source (LightReceiveIosApi.useStates) replays the states
// of VORQALUX's send_states at the pin, served by the runner on its loopback (IMMUCH360_LIGHT_SIM_STATES), through
// LightCapture's own sink, each state over two frames 50 ms apart; everything else is the app's own: LightCameraApi of
// iOS with the address of vqrx_submit_frame, the receive page and its session with VORQALUX's library, the landing of
// iPhone and iPad as its provider makes it (Photos, the kept files under Application Support, Save to Files). Lines for
// the driver begin with LIGHT_SIM RX.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_ios_landing.dart';
import 'package:immich_mobile/domain/services/light_receive/light_receive_landing.dart';
import 'package:immich_mobile/domain/services/settings_file/settings_light.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/infrastructure/light_receive/ios_light_receive.dart';
import 'package:immich_mobile/platform/light_camera_api.g.dart';
import 'package:immich_mobile/platform/light_receive_ios_api.g.dart';
import 'package:immich_mobile/presentation/pages/light_receive/light_receive.page.dart';
import 'package:immich_mobile/presentation/pages/settings_file/settings_file_import.page.dart';
import 'package:immich_mobile/providers/infrastructure/tv.provider.dart';
import 'package:immich_mobile/providers/light_receive/light_receive.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file.provider.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_io.dart';
import 'package:immich_mobile/providers/settings_file/settings_file_share_io.dart';
import 'package:immich_mobile/utils/fallback_localizations.dart';
import 'package:immuch_vorqalux/immuch_vorqalux.dart';
import 'package:integration_test/integration_test.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const _part = String.fromEnvironment('IMMUCH360_LIGHT_SIM_PART', defaultValue: 'photo-full');
const _states = String.fromEnvironment('IMMUCH360_LIGHT_SIM_STATES');
const _asset = String.fromEnvironment('IMMUCH360_LIGHT_SIM_ASSET');
// The code the receive page's settings mode shows in a debug build (lot VQ6-SETTINGS-LIGHT)
const _settingsCode = String.fromEnvironment('IMMUCH360_SETTINGS_LIGHT_CODE_FOR_TEST');

void _say(String line) {
  // One line each: the driver reads them as they come
  // ignore: avoid_print
  print('LIGHT_SIM RX $line');
}

Future<Uint8List?> _fetch(HttpClient client, String path) async {
  final response = await (await client.getUrl(Uri.parse('$_states/$path'))).close();
  if (response.statusCode != HttpStatus.ok) {
    await response.drain<void>();
    return null;
  }
  final builder = BytesBuilder(copy: false);
  await response.forEach(builder.add);
  return builder.takeBytes();
}

/// A case of the runner: the file [name], and its states (the folder of its stem) copied under the app's support folder
typedef _Case = ({String name, Uint8List bytes, String sha256, Directory states, int count});

Future<_Case> _case(WidgetTester tester, String name) async {
  final stem = p.basenameWithoutExtension(name);
  final fetched = await tester.runAsync(() async {
    final client = HttpClient();
    try {
      final bytes = await _fetch(client, name);
      final folder = Directory(p.join((await getApplicationSupportDirectory()).path, 'light-sim-states', stem));
      if (folder.existsSync()) {
        folder.deleteSync(recursive: true);
      }
      folder.createSync(recursive: true);
      var count = 0;
      while (true) {
        final state = 'state_${'$count'.padLeft(6, '0')}.pgm';
        final pixels = await _fetch(client, '$stem/$state');
        if (pixels == null) {
          break;
        }
        File(p.join(folder.path, state)).writeAsBytesSync(pixels);
        count++;
      }
      return (bytes: bytes, folder: folder, count: count);
    } finally {
      client.close();
    }
  });
  final bytes = fetched!.bytes;
  expect(bytes, isNotNull, reason: '$_states/$name');
  expect(fetched.count, greaterThan(0), reason: 'no state under $_states/$stem/');
  final digest = '${sha256.convert(bytes!)}';
  _say('CASE $name ${bytes.length} bytes $digest, ${fetched.count} states');
  return (name: name, bytes: bytes, sha256: digest, states: fetched.folder, count: fetched.count);
}

/// The app's landing of iPhone and iPad, the very one its provider makes (its folders, Photos, the album), with what it
/// gave kept for the checks
class _Recorded extends IosLightLanding {
  _Recorded(IosLightLanding app)
    : super(photos: app.photos, keptFolder: app.keptFolder, stageFolder: app.stageFolder, album: app.album);

  final landed = <(LightLanded, LightReceivedType)>[];

  @override
  Future<LightLanded> land(File file, {required String name, required LightReceivedType type}) async {
    final result = await super.land(file, name: name, type: type);
    landed.add((result, type));
    _say(
      'LANDED ${result.place?.name} ${result.assetId ?? result.path} as ${result.name}, ${type.kind.name}, '
      '${result.status.name}',
    );
    return result;
  }
}

/// [condition] within [seconds], the frames pumped meanwhile
Future<void> _until(WidgetTester tester, bool Function() condition, int seconds, String what) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed.inSeconds > seconds) {
      fail('$what: not within $seconds s');
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
  }
}

Finder _key(String name) => find.byKey(Key(name));

/// The receive page as the app shows it, its providers the app's own but the viewer (asked, not opened: no router
/// here) and the backup's album selection (no database here)
Future<(_Recorded, List<LightLanded>)> _page(WidgetTester tester) async {
  final support = await tester.runAsync(getApplicationSupportDirectory);
  final documents = await tester.runAsync(getApplicationDocumentsDirectory);
  final app = ProviderContainer();
  final made = await tester.runAsync(() => app.read(lightReceiveIosLandingProvider)());
  app.dispose();
  _say('LANDING kept in ${made!.keptFolder.path}, staged in ${made.stageFolder.path}, album ${made.album}');
  expect(made.keptFolder.path, p.join(support!.path, lightReceiveKeptFolder));
  expect(p.isWithin(documents!.path, made.keptFolder.path), isFalse, reason: 'never under Documents');
  expect(made.photos, isA<PigeonLightPhotos>());
  final landing = _Recorded(made);
  final viewed = <LightLanded>[];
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
          lightReceiveIosLandingProvider.overrideWithValue(() async => landing),
          lightReceiveBackupTakesAlbumProvider.overrideWithValue(false),
          lightReceiveOpenViewerProvider.overrideWithValue((landed, type) async {
            _say('VIEWER ${landed.assetId} ${type.mimeType}');
            viewed.add(landed);
          }),
        ],
        child: Builder(
          builder: (context) => MaterialApp(
            debugShowCheckedModeBanner: false,
            localizationsDelegates: [...context.localizationDelegates, ...fallbackLocalizationDelegates],
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            home: const LightReceivePage(),
          ),
        ),
      ),
    ),
  );
  await _until(tester, () => find.byType(LightReceivePage).evaluate().isNotEmpty, 60, 'the receive page');
  final container = ProviderScope.containerOf(tester.element(find.byType(LightReceivePage)));
  expect(container.read(lightReceiveIosProvider), isTrue);
  final hasCamera = await tester.runAsync(() => container.read(lightReceiveHasCameraProvider.future));
  final offered = container.read(lightReceiveOfferedProvider);
  _say('OFFERED $offered (camera $hasCamera, library ${container.read(lightReceiveLibraryProvider).name})');
  expect(offered, isTrue, reason: 'Receive by light is offered on this iPhone or iPad');
  return (landing, viewed);
}

/// The offer of [expected] on the page, Receive tapped as a user taps, until the page says where the file went
Future<(LightLanded, LightReceivedType)> _receive(WidgetTester tester, _Recorded landing, String expected) async {
  final before = landing.landed.length;
  await _until(tester, () => _key('light_receive_offer').evaluate().isNotEmpty, 240, 'the offer of $expected');
  final file = tester.widget<Text>(_key('light_receive_offer_file')).data;
  _say('OFFER $file');
  // What the test frame source handed so far, read while the camera still films (the session stops it once the file
  // is complete, and the source with it)
  final counts = await tester.runAsync(LightReceiveIosApi().replayCounts);
  _say('REPLAY at the offer: ${counts?.laps} laps, ${counts?.submitted} frames, ${counts?.dropped} left out');
  expect(counts!.submitted, greaterThan(0), reason: 'the offer was read from frames of the test frame source');
  expect(file, startsWith(expected));
  await tester.ensureVisible(_key('light_receive_receive'));
  await tester.pump();
  await tester.tap(_key('light_receive_receive'));
  _say('RECEIVE tapped');
  await _until(tester, () => _key('light_receive_landed').evaluate().isNotEmpty, 300, 'the landing of $expected');
  final line = tester.widget<Text>(_key('light_receive_landed')).data;
  _say('PAGE $line');
  expect(landing.landed.length, before + 1);
  return landing.landed.last;
}

/// The settings file service of a new install: signed in nowhere; this part never restores
class _NewInstall extends Fake implements SettingsFileService {
  @override
  bool get isSignedIn => false;
}

/// The files of the restore page: nothing is picked or saved in this part
class _NoFiles implements SettingsFileIo {
  @override
  bool get canPick => true;
  @override
  bool get canSave => true;
  @override
  bool get canShare => true;
  @override
  Future<String?> pick() async => null;
  @override
  Future<bool> save(String text, String fileName) async => true;
  @override
  Future<void> share(String text, String fileName, {Rect? origin}) async {}
}

Future<LightPhotosRead> _readBack(WidgetTester tester, LightReceiveIosApi ios, String id) async {
  final read = await tester.runAsync(() => ios.readPhoto(id));
  _say('READ $id found ${read!.found}, albums ${read.albums}, ${read.bytes} bytes, ${read.sha256}');
  return read;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  Logger.root.level = Level.ALL;
  Logger.root.onRecord.listen((record) {
    if (const {'LightReceive', 'LightReceiveIos', 'LightReceivePage'}.contains(record.loggerName)) {
      _say('LOG ${record.loggerName} ${record.level.name}: ${record.message}');
    }
  });

  setUpAll(() async {
    expect(Platform.isIOS, isTrue);
    expect(lightLinkBuilt, isTrue, reason: 'built with --dart-define=IMMUCH360_LIGHT_LINK=true');
    await EasyLocalization.ensureInitialized();
    _say('PART $_part on ${Platform.operatingSystemVersion}, library ${lightLinkStatus().name}');
  });

  /// The states of [name] in place of the camera, two frames a state, 50 ms apart
  Future<_Case> useCase(WidgetTester tester, LightReceiveIosApi ios, String name) async {
    final found = await _case(tester, name);
    await tester.runAsync(() => ios.useStates(found.states.path, 2, 50, 0));
    return found;
  }

  Future<void> endPage(WidgetTester tester, LightReceiveIosApi ios) async {
    // The page closes its session: the camera stops before the library's receiver goes
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await tester.runAsync(() => ios.useStates('', 0, 0, 0));
  }

  testWidgets('full access: the photo in Photos and in the album Immuch360, viewed, read back', (tester) async {
    final ios = LightReceiveIosApi();
    expect(await tester.runAsync(ios.photosAccess), LightPhotosAccess.full);
    final photo = await useCase(tester, ios, 'photo.jpg');
    final (landing, viewed) = await _page(tester);
    final (landed, type) = await _receive(tester, landing, 'photo.jpg');
    expect(type.kind, LightReceivedKind.photo);
    expect(landed.place, LightLandPlace.album);
    expect(landed.assetId, isNotNull);
    await _until(tester, () => viewed.isNotEmpty, 30, 'the viewer asked');
    final read = await _readBack(tester, ios, landed.assetId!);
    expect(read.found, isTrue);
    expect(read.albums, contains(lightReceiveAlbumName));
    expect(read.sha256, photo.sha256, reason: 'the photo in Photos is the file sent');
    await endPage(tester, ios);
    _say('PART photo-full ok');
  }, skip: _part != 'photo-full');

  testWidgets('add-only access: the photo in Photos without an album, said, not viewed', (tester) async {
    final ios = LightReceiveIosApi();
    expect(await tester.runAsync(ios.photosAccess), LightPhotosAccess.addOnly);
    await useCase(tester, ios, 'photo.jpg');
    final (landing, viewed) = await _page(tester);
    final (landed, _) = await _receive(tester, landing, 'photo.jpg');
    expect(landed.place, LightLandPlace.photos);
    expect(landed.assetId, isNotNull);
    expect(tester.widget<Text>(_key('light_receive_landed')).data, contains('Photos'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    expect(viewed, isEmpty, reason: 'add-only cannot read it back');
    await endPage(tester, ios);
    _say('PART photo-addonly ok');
  }, skip: _part != 'photo-addonly');

  testWidgets('the photo of the add-only part read back with full access: in no album Immuch360, the file sent', (
    tester,
  ) async {
    final ios = LightReceiveIosApi();
    expect(_asset, isNotEmpty, reason: 'IMMUCH360_LIGHT_SIM_ASSET: the local identifier of the add-only part');
    expect(await tester.runAsync(ios.photosAccess), LightPhotosAccess.full);
    final photo = await _case(tester, 'photo.jpg');
    final read = await _readBack(tester, ios, _asset);
    expect(read.found, isTrue);
    expect(read.albums, isNot(contains(lightReceiveAlbumName)));
    expect(read.sha256, photo.sha256);
    _say('PART readback ok');
  }, skip: _part != 'readback');

  testWidgets('no access to Photos: the photo kept in the app, offered to Save to Files', (tester) async {
    final ios = LightReceiveIosApi();
    expect(await tester.runAsync(ios.photosAccess), LightPhotosAccess.denied);
    final photo = await useCase(tester, ios, 'photo.jpg');
    final (landing, viewed) = await _page(tester);
    final (landed, type) = await _receive(tester, landing, 'photo.jpg');
    expect(type.kind, LightReceivedKind.photo);
    expect(landed.place, LightLandPlace.kept);
    expect(p.split(landed.path!), contains('Application Support'));
    expect(p.split(landed.path!), isNot(contains('Documents')));
    expect('${sha256.convert(File(landed.path!).readAsBytesSync())}', photo.sha256);
    expect(_key('light_receive_save_to_files'), findsOneWidget);
    expect(viewed, isEmpty);
    await endPage(tester, ios);
    _say('PART photo-none ok');
  }, skip: _part != 'photo-none');

  testWidgets('a plain file kept and offered to Save to Files; a settings .json kept as a plain file', (tester) async {
    final ios = LightReceiveIosApi();
    final notes = await useCase(tester, ios, 'notes.txt');
    final (landing, viewed) = await _page(tester);
    final (landed, type) = await _receive(tester, landing, 'notes.txt');
    expect(type.kind, LightReceivedKind.file);
    expect(landed.place, LightLandPlace.kept);
    expect(p.split(landed.path!), contains('Application Support'));
    expect(p.split(landed.path!), isNot(contains('Documents')));
    expect('${sha256.convert(File(landed.path!).readAsBytesSync())}', notes.sha256);

    // Save to Files: the system's sheet comes over the app
    await tester.ensureVisible(_key('light_receive_save_to_files'));
    await tester.pump();
    await tester.tap(_key('light_receive_save_to_files'));
    String? sheet;
    final watch = Stopwatch()..start();
    while (sheet == null && watch.elapsed < const Duration(seconds: 30)) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump();
      sheet = await tester.runAsync<String?>(ios.presented);
    }
    _say('SHEET $sheet');
    expect(sheet, 'UIDocumentPickerViewController');
    // The driver's screenshot of the sheet, then the sheet dismissed: the file stays kept, the buttons stay
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 4)));
    await tester.runAsync(ios.dismissPresented);
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await tester.pump();
    expect(File(landed.path!).existsSync(), isTrue);
    expect(_key('light_receive_save_to_files'), findsOneWidget);

    // Another file: a settings .json, a plain file here (never routed to Restore)
    final settings = await useCase(tester, ios, 'immuch360-settings.json');
    await tester.ensureVisible(_key('light_receive_another'));
    await tester.pump();
    await tester.tap(_key('light_receive_another'));
    await tester.pump();
    final (json, jsonType) = await _receive(tester, landing, 'immuch360-settings.json');
    expect(jsonType.kind, LightReceivedKind.file);
    expect(json.place, LightLandPlace.kept);
    expect(json.name, 'immuch360-settings.json');
    expect('${sha256.convert(File(json.path!).readAsBytesSync())}', settings.sha256);
    expect(viewed, isEmpty, reason: 'the app opens neither');
    _say('SETTINGS kept as a plain file: ${json.path}');
    await endPage(tester, ios);
    _say('PART files ok');
  }, skip: _part != 'files');

  testWidgets('settings by light: a sealed settings file through the Swift path opens the restore page with the code', (
    tester,
  ) async {
    expect(_settingsCode, isNotEmpty, reason: 'IMMUCH360_SETTINGS_LIGHT_CODE_FOR_TEST');
    final ios = LightReceiveIosApi();
    final sealed = await useCase(tester, ios, 'immuch360-settings-light.json');
    expect(utf8.decode(sealed.bytes), isNot(contains('NAS photos')), reason: 'the case is sealed');
    final support = await tester.runAsync(getApplicationSupportDirectory);
    final container = ProviderContainer();
    final made = await tester.runAsync(() => container.read(lightReceiveIosLandingProvider)());
    container.dispose();
    final landing = _Recorded(made!);
    final kept = Directory(made.keptFolder.path);
    final keptBefore = kept.existsSync() ? kept.listSync(recursive: true).length : 0;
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
            lightReceiveIosLandingProvider.overrideWithValue(() async => landing),
            lightReceiveBackupTakesAlbumProvider.overrideWithValue(false),
            lightReceiveOpenViewerProvider.overrideWithValue((landed, type) async => _say('VIEWER ${landed.assetId}')),
            settingsFileServiceProvider.overrideWithValue(_NewInstall()),
            settingsFileIoProvider.overrideWithValue(_NoFiles()),
            settingsFileSharesProvider.overrideWithValue(const []),
            tvModeProvider.overrideWithValue(false),
          ],
          child: Builder(
            builder: (context) => MaterialApp(
              debugShowCheckedModeBanner: false,
              localizationsDelegates: [...context.localizationDelegates, ...fallbackLocalizationDelegates],
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: const SettingsFileImportPage(),
            ),
          ),
        ),
      ),
    );
    // The first restore page of this iPhone or iPad offers Receive by light by itself (lightReceiveOfferedProvider)
    await _until(tester, () => _key('settings_file_receive_light').evaluate().isNotEmpty, 60, 'Receive by light');
    _say('SETTINGS restore page offers Receive by light');
    await tester.tap(_key('settings_file_receive_light'));
    await _until(tester, () => _key('settings_light_receive_code').evaluate().isNotEmpty, 60, 'the code shown');
    final shown = tester.widget<Text>(_key('settings_light_receive_code')).data;
    _say('SETTINGS code shown $shown');
    expect(shown, formatSettingsLightCode(_settingsCode));

    await _until(
      tester,
      () => _key('light_receive_offer').evaluate().isNotEmpty,
      240,
      'the offer of the settings file',
    );
    final counts = await tester.runAsync(LightReceiveIosApi().replayCounts);
    _say('REPLAY at the offer: ${counts?.laps} laps, ${counts?.submitted} frames, ${counts?.dropped} left out');
    expect(counts!.submitted, greaterThan(0), reason: 'the offer was read from frames of the test frame source');
    expect(_key('settings_light_receive_code'), findsNothing, reason: 'the code is hidden once a signal is read');
    _say('OFFER ${tester.widget<Text>(_key('light_receive_offer_file')).data}');
    await tester.ensureVisible(_key('light_receive_receive'));
    await tester.pump();
    await tester.tap(_key('light_receive_receive'));
    _say('RECEIVE tapped');

    await _until(
      tester,
      () => _key('settings_file_preview_level').evaluate().isNotEmpty,
      300,
      'the preview of the restore page',
    );
    final level = tester.widget<Text>(_key('settings_file_preview_level')).data;
    _say('LANDED restore page: level "$level", NAS photos ${find.text('NAS photos').evaluate().isNotEmpty}');
    expect(find.byType(SettingsFileImportPage), findsOneWidget);
    expect(_key('settings_file_open_passphrase'), findsNothing, reason: 'opened with the code, no passphrase asked');
    expect(level, 'Settings, accounts and passwords', reason: 'the level read from the content');
    expect(find.text('NAS photos'), findsOneWidget);
    expect(find.textContaining('https://immich.example.invalid'), findsWidgets);
    expect(landing.landed, isEmpty, reason: 'a settings file lands nowhere: neither Photos nor a kept file');
    expect(kept.existsSync() ? kept.listSync(recursive: true).length : 0, keptBefore);
    _say('SETTINGS support folder ${support!.path}');
    await endPage(tester, ios);
    _say('PART settings ok');
  }, skip: _part != 'settings');
}
