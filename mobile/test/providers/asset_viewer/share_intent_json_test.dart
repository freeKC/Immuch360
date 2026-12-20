// Files shared to the app ("Share to", lot VQ1): a settings file opens the restore page and is never uploaded; another
// .json file is no media: refused in one line, never uploaded; photos and videos go on to the upload page as before.

import 'dart:async';
import 'dart:io';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/settings_file/settings_file.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/models/upload/share_intent_attachment.model.dart';
import 'package:immich_mobile/providers/asset_viewer/share_intent_upload.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:immich_mobile/services/share_intent_service.dart';
import 'package:immich_mobile/services/toast.service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;

class _MockAppRouter extends Mock implements AppRouter {}

class _MockUpload extends Mock implements ForegroundUploadService {}

class _MockShareIntent extends Mock implements ShareIntentService {}

class _FakeRoute extends Fake implements PageRouteInfo<dynamic> {}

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
  late ShareIntentUploadStateNotifier notifier;
  late GlobalKey<NavigatorState> navigator;
  // What the upload page would list
  late List<ShareIntentAttachment> attachments;
  final t = StaticTranslations.instance;

  setUpAll(() => registerFallbackValue(_FakeRoute()));

  setUp(() {
    folder = Directory.systemTemp.createTempSync('share_intent_settings_test');
    router = _MockAppRouter();
    navigator = GlobalKey<NavigatorState>();
    when(() => router.navigatorKey).thenReturn(navigator);
    when(() => router.removeWhere(any())).thenReturn(false);
    when(() => router.push<Object?>(any())).thenAnswer((_) async => null);
    when(() => router.stackData).thenReturn([_Tabs()]);
    toasts = _Toasts();
    notifier = ShareIntentUploadStateNotifier(router, _MockUpload(), _MockShareIntent(), toasts: toasts);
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
  });
}
