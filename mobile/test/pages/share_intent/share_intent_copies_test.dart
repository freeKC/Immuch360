// The copies of the files shared to the app, on the upload page of a server session: they go with the page, and those
// of an upload at its end only, whether the page is still there or not.

import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';
import 'package:immich_mobile/models/upload/share_intent_attachment.model.dart';
import 'package:immich_mobile/pages/share_intent/share_intent.page.dart';
import 'package:immich_mobile/providers/asset_viewer/share_intent_upload.provider.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:immich_mobile/services/share_intent_service.dart';
import 'package:immich_mobile/services/shared_copies.service.dart';
import 'package:mocktail/mocktail.dart';

import '../../widget_tester_extensions.dart';

class _MockAppRouter extends Mock implements AppRouter {}

class _MockUpload extends Mock implements ForegroundUploadService {}

class _MockShareIntent extends Mock implements ShareIntentService {}

class _Copies extends SharedCopies {
  final discarded = <String>[];

  @override
  Future<void> discard(Iterable<String> paths) async => discarded.addAll(paths);
}

void main() {
  late Drift db;
  late _Copies copies;
  late _MockUpload uploads;
  late Completer<void> uploadEnd;
  late ShareIntentUploadStateNotifier shares;

  ShareIntentAttachment video(String path) =>
      ShareIntentAttachment(path: path, type: ShareIntentAttachmentType.video, status: UploadStatus.enqueued);
  final sent = video('/cache/shared_to_app/a/sent.mp4');
  final unticked = video('/cache/shared_to_app/b/unticked.mp4');

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerFallbackValue(<File>[]);
    db = Drift(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
    await StoreService.init(storeRepository: StoreRepository(db), listenUpdates: false);
  });

  tearDownAll(() async {
    await StoreService.I.dispose();
    await db.close();
  });

  setUp(() {
    copies = _Copies();
    uploads = _MockUpload();
    when(
      () => uploads.uploadShareIntent(
        any(),
        onProgress: any(named: 'onProgress'),
        onSuccess: any(named: 'onSuccess'),
        onError: any(named: 'onError'),
      ),
    ).thenAnswer((_) => uploadEnd.future);
    shares = ShareIntentUploadStateNotifier(_MockAppRouter(), uploads, _MockShareIntent(), copies: copies)
      ..addAttachments([sent]);
  });

  Future<void> show(WidgetTester tester) {
    // In the zone of the test, whose pumps then see its end
    uploadEnd = Completer<void>();
    return tester.pumpConsumerWidget(
      ShareIntentPage(attachments: [sent, unticked]),
      overrides: [shareIntentUploadProvider.overrideWith((ref) => shares)],
    );
  }

  testWidgets('closed without an upload, the page takes its copies with it', (tester) async {
    await show(tester);
    expect(copies.discarded, isEmpty);
    await tester.pumpWidget(const SizedBox());
    expect(copies.discarded, [sent.path, unticked.path]);
  });

  testWidgets('closed during the upload: what it sends stays until its end', (tester) async {
    await show(tester);
    await tester.tap(find.byType(ElevatedButton));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    expect(copies.discarded, [unticked.path]);

    uploadEnd.complete();
    await tester.pump();
    expect(copies.discarded, [unticked.path, sent.path]);
  });

  testWidgets('the upload over, its copies go while the page is still there, also after a failure', (tester) async {
    await show(tester);
    unawaited(shares.uploadAll([sent.file]).catchError((Object _) {}));
    await tester.pump(const Duration(seconds: 1));
    expect(copies.discarded, isEmpty);

    uploadEnd.completeError(const SocketException('no network'));
    await tester.pump();
    expect(copies.discarded, [sent.path]);
  });
}
