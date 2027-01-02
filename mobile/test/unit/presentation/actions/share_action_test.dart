import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/enums.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/presentation/actions/action.widget.dart';
import 'package:immich_mobile/presentation/actions/share.action.dart';
import 'package:immich_mobile/presentation/actions/share_link.action.dart';
import 'package:immich_mobile/providers/infrastructure/toast.provider.dart';
import 'package:immich_mobile/services/toast.service.dart';
import 'package:immich_mobile/widgets/common/preparing_dialog.dart';
import 'package:immich_ui/immich_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../../factories/local_asset_factory.dart';
import '../../factories/remote_asset_factory.dart';
import '../presentation_context.dart';

class _Toasts extends ToastService {
  final errors = <String>[];

  @override
  FutureOr<void> error(String message, {ToastOption? toast}) {
    errors.add(message);
  }
}

void main() {
  late PresentationContext context;

  setUp(() async {
    context = await PresentationContext.create();
  });

  tearDown(() async {
    await context.dispose();
  });

  late BuildContext actionContext;
  late WidgetRef actionRef;

  Future<void> pumpShare(WidgetTester tester, {Set<BaseAsset>? selection}) => tester.pumpTestWidget(
    context,
    Consumer(
      builder: (widgetContext, ref, _) {
        actionContext = widgetContext;
        actionRef = ref;
        return const ActionIconButton(action: ShareAction(source: .timeline));
      },
    ),
    overrides: [
      ...context.selected(selection ?? {RemoteAssetFactory.create(ownerId: context.currentUser.id)}),
    ],
  );

  // TODO: Replace with button tap once long press support in ui is merged
  Future<void> invokeSecondaryAction() async {
    final resolved = const ShareAction(source: .timeline).create(actionContext, actionRef);
    await resolved!.onSecondaryAction!();
  }

  List<ShareAssetType> sharedFileTypes() => verify(
    () => context.repository.assetMedia.api.shareAssets(
      any(),
      any(),
      fileType: captureAny(named: 'fileType'),
      cancelCompleter: any(named: 'cancelCompleter'),
      onAssetDownloadProgress: any(named: 'onAssetDownloadProgress'),
    ),
  ).captured.cast<ShareAssetType>();

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const .new(milliseconds: 300));
  }

  Future<void> pickPreviewQuality(WidgetTester tester) async {
    final shared = invokeSecondaryAction();
    await settle(tester);
    await tester.tap(find.byIcon(Icons.photo_size_select_large_rounded));
    await settle(tester);
    await shared;
  }

  group('ShareAction', () {
    testWidgets('single press shares with the configured default quality', (tester) async {
      await pumpShare(tester);

      await tester.tap(find.byType(ImmichIconButton));
      await settle(tester);

      expect(sharedFileTypes(), [ShareAssetType.original]);
    });

    testWidgets('the secondary action shares with the quality picked in the dialog', (tester) async {
      await pumpShare(tester);

      await pickPreviewQuality(tester);

      expect(sharedFileTypes(), [ShareAssetType.preview]);
    });

    testWidgets('quality picked there is a one-time choice and does not change the default', (tester) async {
      await pumpShare(tester);

      await pickPreviewQuality(tester);
      await tester.tap(find.byType(ImmichIconButton));
      await settle(tester);

      expect(sharedFileTypes(), [ShareAssetType.preview, ShareAssetType.original]);
      expect(SettingsRepository.instance.appConfig.share.fileType, ShareAssetType.original);
    });

    testWidgets('offers no preview option for a video, which has none to share', (tester) async {
      await pumpShare(
        tester,
        selection: {RemoteAssetFactory.create(ownerId: context.currentUser.id, type: .video)},
      );

      final shared = invokeSecondaryAction();
      await settle(tester);

      expect(find.byIcon(Icons.high_quality_rounded), findsOneWidget);
      expect(find.byIcon(Icons.photo_size_select_large_rounded), findsNothing);

      await tester.tap(find.byIcon(Icons.high_quality_rounded));
      await settle(tester);
      await shared;
      expect(find.byIcon(Icons.photo_size_select_large_rounded), findsNothing);
    });

    for (final givenUp in [true, false]) {
      final what = givenUp
          ? 'given up with the selection: no error is said'
          : 'nothing could be shared: an error is said';
      testWidgets(what, (tester) async {
        final toasts = _Toasts();
        final selected = ValueNotifier(true);
        addTearDown(selected.dispose);
        final end = Completer<int>();
        when(
          () => context.repository.assetMedia.api.shareAssets(
            any(),
            any(),
            fileType: any(named: 'fileType'),
            cancelCompleter: any(named: 'cancelCompleter'),
            onAssetDownloadProgress: any(named: 'onAssetDownloadProgress'),
          ),
        ).thenAnswer((_) => end.future);
        await tester.pumpTestWidget(
          context,
          ValueListenableBuilder(
            valueListenable: selected,
            builder: (_, shown, _) =>
                shown ? const ActionIconButton(action: ShareAction(source: .timeline)) : const SizedBox(),
          ),
          overrides: [
            ...context.selected({LocalAssetFactory.create()}),
            toastServiceProvider.overrideWithValue(toasts),
          ],
        );
        await tester.tap(find.byType(ImmichIconButton));
        await settle(tester);
        expect(find.byType(PreparingDialog), findsOneWidget);

        selected.value = !givenUp;
        await tester.pump();
        end.complete(0);
        await settle(tester);
        await settle(tester);
        expect(find.byType(PreparingDialog), findsNothing);
        expect(toasts.errors, hasLength(givenUp ? 0 : 1));
      });
    }

    testWidgets('is hidden when nothing is selected', (tester) async {
      await pumpShare(tester, selection: const {});

      expect(find.byType(ImmichIconButton), findsNothing);
    });
  });

  group('ShareLinkAction', () {
    testWidgets('offers a link for a remote asset', (tester) async {
      await tester.pumpTestWidget(
        context,
        const ActionIconButton(action: ShareLinkAction(source: .timeline)),
        overrides: context.selected({RemoteAssetFactory.create()}),
      );

      expect(find.byType(ImmichIconButton), findsOneWidget);
    });

    testWidgets('is hidden for a local-only asset', (tester) async {
      await tester.pumpTestWidget(
        context,
        const ActionIconButton(action: ShareLinkAction(source: .timeline)),
        overrides: context.selected({LocalAssetFactory.create()}),
      );

      expect(find.byType(ImmichIconButton), findsNothing);
    });
  });
}
