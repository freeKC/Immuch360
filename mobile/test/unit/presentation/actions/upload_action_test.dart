import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/store.service.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/presentation/actions/action.widget.dart';
import 'package:immich_mobile/presentation/actions/upload.action.dart';
import 'package:immich_mobile/providers/backup/asset_upload_progress.provider.dart';
import 'package:immich_mobile/providers/infrastructure/local_session.provider.dart';
import 'package:immich_mobile/providers/infrastructure/toast.provider.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:immich_ui/immich_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../../../service.mocks.dart';
import '../../factories/local_asset_factory.dart';
import '../../factories/remote_asset_factory.dart';
import '../presentation_context.dart';

void main() {
  late PresentationContext context;
  late MockForegroundUploadService uploadService;

  setUp(() async {
    context = await PresentationContext.create();
    uploadService = context.service.upload;
  });

  tearDown(() async {
    await context.dispose();
  });

  List<Override> uploadOverrides() => [
    foregroundUploadServiceProvider.overrideWithValue(uploadService),
    toastServiceProvider.overrideWithValue(context.service.toast),
  ];

  Future<void> pumpUpload(WidgetTester tester, Set<BaseAsset> selection, {bool showProgress = false}) =>
      tester.pumpTestWidget(
        context,
        ActionIconButton(
          action: UploadAction(source: .timeline, showProgress: showProgress),
        ),
        overrides: [...context.selected(selection), ...uploadOverrides()],
      );

  Future<void> settleUpload(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const .new(seconds: 2));
    await tester.pumpAndSettle();
  }

  void answerUploadWith({Set<String> succeeded = const {}, Set<String> failed = const {}, Completer<void>? until}) {
    when(
      () => uploadService.uploadManual(
        any(),
        cancelToken: any(named: 'cancelToken'),
        callbacks: any(named: 'callbacks'),
      ),
    ).thenAnswer((invocation) async {
      if (until != null) {
        await until.future;
      }
      final callbacks = invocation.namedArguments[#callbacks] as UploadCallbacks;
      for (final id in succeeded) {
        callbacks.onSuccess?.call(id, id);
      }
      for (final id in failed) {
        callbacks.onError?.call(id, 'boom');
      }
    });
  }

  group('UploadAction', () {
    testWidgets('uploads the selected local assets', (tester) async {
      final asset = LocalAssetFactory.create();
      answerUploadWith(succeeded: {asset.id});

      await pumpUpload(tester, {asset});
      await tester.tap(find.byType(ImmichIconButton));
      await settleUpload(tester);

      final uploaded =
          verify(
                () => uploadService.uploadManual(
                  captureAny(),
                  cancelToken: any(named: 'cancelToken'),
                  callbacks: any(named: 'callbacks'),
                ),
              ).captured.single
              as List<LocalAsset>;
      expect(uploaded.map((a) => a.id), [asset.id]);
    });

    testWidgets('ignores assets that are already backed up', (tester) async {
      final notBackedUp = LocalAssetFactory.create();
      answerUploadWith(succeeded: {notBackedUp.id});

      await pumpUpload(tester, {notBackedUp, LocalAssetFactory.create(remoteId: 'already-there')});
      await tester.tap(find.byType(ImmichIconButton));
      await settleUpload(tester);

      final uploaded =
          verify(
                () => uploadService.uploadManual(
                  captureAny(),
                  cancelToken: any(named: 'cancelToken'),
                  callbacks: any(named: 'callbacks'),
                ),
              ).captured.single
              as List<LocalAsset>;
      expect(uploaded.map((a) => a.id), [notBackedUp.id]);
    });

    testWidgets('reports an error when an asset fails to upload', (tester) async {
      final asset = LocalAssetFactory.create();
      answerUploadWith(failed: {asset.id});

      await pumpUpload(tester, {asset});
      await tester.tap(find.byType(ImmichIconButton));
      await settleUpload(tester);

      final message = verify(() => context.service.toast.error(captureAny())).captured.single as String;
      expect(message, StaticTranslations.instance.scaffold_body_error_occurred);
    });

    testWidgets('treats a cancelled upload as deliberate, not a failure', (tester) async {
      final asset = LocalAssetFactory.create();
      when(
        () => uploadService.uploadManual(
          any(),
          cancelToken: any(named: 'cancelToken'),
          callbacks: any(named: 'callbacks'),
        ),
      ).thenAnswer((invocation) async {
        (invocation.namedArguments[#cancelToken] as Completer<void>).complete();
      });

      await pumpUpload(tester, {asset});
      await tester.tap(find.byType(ImmichIconButton));
      await settleUpload(tester);

      verifyNever(() => context.service.toast.error(any()));
    });

    testWidgets('shows the progress dialog while uploading and closes it after', (tester) async {
      final asset = LocalAssetFactory.create();
      final uploading = Completer<void>();
      answerUploadWith(succeeded: {asset.id}, until: uploading);

      await pumpUpload(tester, {asset}, showProgress: true);
      await tester.tap(find.byType(ImmichIconButton));
      await tester.pump();

      expect(find.text(StaticTranslations.instance.uploading), findsOneWidget);

      uploading.complete();
      await settleUpload(tester);

      expect(find.text(StaticTranslations.instance.uploading), findsNothing);
    });

    testWidgets('shows no dialog when not asked to', (tester) async {
      final asset = LocalAssetFactory.create();
      answerUploadWith(succeeded: {asset.id});

      await pumpUpload(tester, {asset});
      await tester.tap(find.byType(ImmichIconButton));
      await tester.pump();

      expect(find.text(StaticTranslations.instance.uploading), findsNothing);
      await settleUpload(tester);
    });

    testWidgets('says where the assets go and how many there are', (tester) async {
      await tester.pumpTestWidget(
        context,
        const ActionButton(action: UploadAction(source: .timeline)),
        overrides: [
          ...context.selected({LocalAssetFactory.create(), LocalAssetFactory.create()}),
          ...uploadOverrides(),
        ],
      );

      final label = StaticTranslations.instance.upload_to_immich(count: 2);
      expect(label, 'Upload to Immich (2)');
      expect(find.text(label), findsOneWidget);
    });

    // The Bulgarian label said "Казване" (telling), a slip for "Качване" (uploading), the word of the other upload labels
    test('says upload in Bulgarian, as the other upload labels', () {
      final values = jsonDecode(File('../i18n/bg.json').readAsStringSync()) as Map<String, dynamic>;
      expect(values['upload_to_immich'], 'Качване в Immich ({count})');
      expect(values['network_upload_action'], 'Качване в Immich');
    });

    // Immuch360 Desktop: the page of the files opened with the program (opened_files.page.dart) keeps its selection and
    // its actions in a scope of its own per batch. A new drop while the files go replaces the page, its scope, the
    // button and the progress dialog (router.replaceAll); the upload carries on and its end message must still come.
    testWidgets('still tells a failure at the end when its page goes away during the upload', (tester) async {
      final asset = LocalAssetFactory.create();
      final uploading = Completer<void>();
      answerUploadWith(failed: {asset.id}, until: uploading);
      final batch = ValueNotifier(0);
      addTearDown(batch.dispose);

      await tester.pumpTestWidget(
        context,
        ValueListenableBuilder<int>(
          valueListenable: batch,
          builder: (_, value, _) => ProviderScope(
            key: ValueKey(value),
            child: const ActionIconButton(
              action: UploadAction(source: .timeline, showProgress: true),
            ),
          ),
        ),
        overrides: [
          ...context.selected({asset}),
          ...uploadOverrides(),
        ],
      );
      await tester.tap(find.byType(ImmichIconButton));
      await tester.pump();
      expect(find.text(StaticTranslations.instance.uploading), findsOneWidget);

      // The new drop: the dialog and the page go, another page comes
      Navigator.of(tester.element(find.text(StaticTranslations.instance.uploading)), rootNavigator: true).pop();
      batch.value = 1;
      await tester.pump();

      uploading.complete();
      await settleUpload(tester);

      final message = verify(() => context.service.toast.error(captureAny())).captured.single as String;
      expect(message, StaticTranslations.instance.scaffold_body_error_occurred);
    });

    testWidgets('is hidden for a remote asset, which has nothing to upload', (tester) async {
      await pumpUpload(tester, {RemoteAssetFactory.create()});

      expect(find.byType(ImmichIconButton), findsNothing);
    });

    testWidgets('is hidden when every local asset is already backed up', (tester) async {
      await pumpUpload(tester, {LocalAssetFactory.create(remoteId: 'already-there')});

      expect(find.byType(ImmichIconButton), findsNothing);
    });
  });

  group('UploadAction in a session without a server', () {
    setUp(() async {
      // Nobody is signed in, and the session is the one the login page starts without a server
      when(context.service.user.tryGetMyUser).thenReturn(null);
      await StoreService.I.put(StoreKey.localSession, true);
    });

    tearDown(() => StoreService.I.delete(StoreKey.localSession));

    testWidgets('is hidden, with no server to upload to', (tester) async {
      await pumpUpload(tester, {LocalAssetFactory.create()});

      expect(find.byType(ImmichIconButton), findsNothing);
    });

    testWidgets('comes back once a server is connected', (tester) async {
      await pumpUpload(tester, {LocalAssetFactory.create()});
      expect(find.byType(ImmichIconButton), findsNothing);

      final scope = ProviderScope.containerOf(tester.element(find.byType(ActionIconButton)), listen: false);
      await scope.read(localSessionProvider.notifier).leave();
      await tester.pumpAndSettle();

      expect(find.byType(ImmichIconButton), findsOneWidget);
    });
  });

  group('uploadAssets', () {
    testWidgets('clears the tracked progress once the upload settles', (tester) async {
      final asset = LocalAssetFactory.create();
      answerUploadWith(succeeded: {asset.id});

      late WidgetRef capturedRef;
      await tester.pumpTestWidget(
        context,
        Consumer(
          builder: (_, ref, _) {
            capturedRef = ref;
            return const SizedBox.shrink();
          },
        ),
        overrides: uploadOverrides(),
      );

      await uploadAssets(tester.element(find.byType(SizedBox)), capturedRef, [asset]);
      await settleUpload(tester);

      expect(capturedRef.read(assetUploadProgressProvider), isEmpty);
      expect(capturedRef.read(manualUploadCancelTokenProvider), isNull);
    });

    // Immuch360 Desktop: the page a new drop brings may start its own upload while the first one still runs; the end
    // of the first leaves the cancel token of the second in place
    testWidgets('leaves the cancel token of an upload started since', (tester) async {
      final first = LocalAssetFactory.create();
      final second = LocalAssetFactory.create();
      final firstGoes = Completer<void>();
      final secondGoes = Completer<void>();
      when(
        () => uploadService.uploadManual(
          any(),
          cancelToken: any(named: 'cancelToken'),
          callbacks: any(named: 'callbacks'),
        ),
      ).thenAnswer((invocation) async {
        final assets = invocation.positionalArguments.first as List<LocalAsset>;
        await (assets.single.id == first.id ? firstGoes : secondGoes).future;
      });

      late WidgetRef capturedRef;
      await tester.pumpTestWidget(
        context,
        Consumer(
          builder: (_, ref, _) {
            capturedRef = ref;
            return const SizedBox.shrink();
          },
        ),
        overrides: uploadOverrides(),
      );
      final element = tester.element(find.byType(SizedBox));

      final firstUpload = uploadAssets(element, capturedRef, [first]);
      await tester.pump();
      final secondUpload = uploadAssets(element, capturedRef, [second]);
      await tester.pump();
      final secondToken = capturedRef.read(manualUploadCancelTokenProvider);
      expect(secondToken, isNotNull);

      firstGoes.complete();
      await firstUpload;
      expect(capturedRef.read(manualUploadCancelTokenProvider), same(secondToken));

      secondGoes.complete();
      await secondUpload;
      expect(capturedRef.read(manualUploadCancelTokenProvider), isNull);
      await settleUpload(tester);
    });
  });
}
