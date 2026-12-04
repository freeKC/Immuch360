// The tile of the AI components of a computer, by group of features (design-final 2026-10-27, sections 7.1 and 9.1):
// "3D photos", "3D scenes" and "360° panoramas" (offered since ai-components-3 was published) with the size of what
// each needs (a shared component counted in each), each component under the first group that needs it, Download and
// Remove by group, Remove only where it would remove something and only after its question, a shared component that
// stays said as such, and every button greyed while the components are being moved.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/ai_immersive/ai_components_manifest.dart';
import 'package:immich_mobile/domain/models/ai_immersive/ai_enhance_manifest.dart';
import 'package:immich_mobile/domain/services/ai_immersive/ai_components_service.dart';
import 'package:immich_mobile/presentation/widgets/ai_immersive/components_tile.dart';
import 'package:immich_mobile/providers/ai_immersive/ai_components.provider.dart';
import 'package:immich_mobile/utils/bytes_units.dart';

import '../../../widget_tester_extensions.dart';
import 'fake_ai_components_service.dart';

void main() {
  const platform = AiPlatform.windowsX64;
  const runtime = onnxRuntimeWindowsComponent;
  const depth = depthModelOnnxComponent;
  const moge = mogeGeometryComponent;
  const lama = lamaInpaintComponent;

  late FakeAiComponentsService service;
  late int cancelled;

  setUp(() {
    service = FakeAiComponentsService();
    service.inUse = () => service.converting;
    cancelled = 0;
  });

  Future<void> pumpTile(WidgetTester tester, {bool canDownload = true, List<AiComponent> enhance = const []}) =>
      tester.pumpConsumerWidget(
        Scaffold(
          body: SingleChildScrollView(
            child: AiComponentsTile(
              platform: platform,
              canDownload: canDownload,
              enhanceComponents: enhance,
              onCancelConversions: () async {
                cancelled++;
                service.converting = false;
              },
            ),
          ),
        ),
        overrides: [aiComponentsServiceProvider.overrideWithValue(service)],
      );

  Finder inGroup(AiFeatureGroup group, Finder finder) =>
      find.descendant(of: find.byKey(Key('ai_components_group_${group.name}')), matching: finder);

  /// The answer to the question a Remove asks first
  Future<void> answer(WidgetTester tester, {required bool remove}) async {
    await tester.tap(find.byKey(Key(remove ? 'ai_components_remove_confirm' : 'ai_components_remove_cancel')));
    await tester.pumpAndSettle();
  }

  void installed(List<AiComponent> components) {
    for (final component in components) {
      service.setStatus(component, const AiComponentStatus(AiComponentState.installed));
    }
  }

  testWidgets(
    'the 3D photos, the 3D scenes and the 360° panoramas with the size of what each needs, each component once',
    (tester) async {
      await pumpTile(tester);

      final photos = AiComponentsService.diskBytesOf([runtime, depth]);
      expect(find.text('3D photos: ${formatBytes(photos)}'), findsOneWidget);
      expect(
        find.text('3D scenes: ${formatBytes(AiComponentsService.diskBytesOf([runtime, moge, lama]))}'),
        findsOneWidget,
        reason: 'ONNX Runtime counted too: Download takes it when it is missing',
      );
      final panoramas = AiComponentsService.diskBytesOf([
        runtime,
        moge,
        sdCppWindowsComponent,
        miganInpaintComponent,
        fluxTransformerComponent,
        qwenTextEncoderComponent,
        fluxVaeComponent,
        panoramaLoraComponent,
        upscalerComponent,
      ]);
      expect(
        find.text('360° panoramas: ${formatBytes(panoramas)}'),
        findsOneWidget,
        reason: 'offered by this version, nothing held back; ONNX Runtime and MoGe-2 counted too',
      );
      expect(inGroup(AiFeatureGroup.photos, find.text('ONNX Runtime 1.31.0')), findsOneWidget);
      expect(inGroup(AiFeatureGroup.scenes, find.text('MoGe-2 ViT-S')), findsOneWidget);
      expect(inGroup(AiFeatureGroup.scenes, find.text('LaMa')), findsOneWidget);
      expect(inGroup(AiFeatureGroup.panoramas, find.text('stable-diffusion.cpp (Vulkan)')), findsOneWidget);
      expect(inGroup(AiFeatureGroup.panoramas, find.text('FLUX.2 klein base 4B (Q4_0)')), findsOneWidget);
      expect(find.text('ONNX Runtime 1.31.0'), findsOneWidget, reason: 'listed under the 3D photos only');
      expect(find.text('MoGe-2 ViT-S'), findsOneWidget, reason: 'listed under the 3D scenes only');
      expect(find.byKey(const Key('ai_components_group_download_panoramas')), findsOneWidget);
      expect(find.byKey(const Key('ai_components_group_download_scenes')), findsOneWidget);
      expect(find.byKey(const Key('ai_components_group_remove_scenes')), findsNothing);
      expect(service.installs, isEmpty);
    },
  );

  group('Enhance (AI), whose components belong to no group of features (issue 27)', () {
    // What its three levels take on Windows (enhanceComponentsOf): Sharpen shares the sd-cli and the upscaler of the
    // 360° panoramas, Natural ONNX Runtime of the 3D photos
    final enhance = [
      sdCppWindowsComponent,
      upscalerComponent,
      sdCppSeedVr2WindowsComponent,
      seedVr2DitComponent,
      seedVr2VaeComponent,
      runtime,
      ...vosrComponents,
    ];
    Finder inEnhance(Finder finder) =>
        find.descendant(of: find.byKey(const Key('ai_components_enhance')), matching: finder);

    testWidgets('each of its own components listed once under Enhance (AI), with its size or what it would take', (
      tester,
    ) async {
      installed([seedVr2DitComponent, seedVr2VaeComponent]);
      await pumpTile(tester, enhance: enhance);

      expect(inEnhance(find.text('Enhance (AI)')), findsOneWidget);
      for (final component in [
        sdCppSeedVr2WindowsComponent,
        seedVr2DitComponent,
        seedVr2VaeComponent,
        ...vosrComponents,
      ]) {
        expect(inEnhance(find.text(component.title)), findsOneWidget, reason: component.id);
      }
      expect(
        inEnhance(find.text('${formatBytes(AiComponentsService.diskBytesOf([seedVr2DitComponent]))} on disk')),
        findsOneWidget,
      );
      expect(inEnhance(find.text('stable-diffusion.cpp (Vulkan)')), findsNothing, reason: 'under the 360° panoramas');
      expect(inEnhance(find.text(runtime.title)), findsNothing, reason: 'under the 3D photos');
      expect(find.text(runtime.title), findsOneWidget);
      expect(inEnhance(find.text('Download')), findsNothing, reason: 'downloaded by Enhance (AI) itself');
    });

    // The audit of desktop build 39 (4 Dec 2026): these Removes deleted gigabytes without a question
    testWidgets('an installed one is removed on its own after its question; one not installed has no Remove', (
      tester,
    ) async {
      installed([seedVr2DitComponent]);
      await pumpTile(tester, enhance: enhance);

      expect(find.byKey(Key('ai_component_remove_${seedVr2VaeComponent.id}')), findsNothing);
      await tester.ensureVisible(find.byKey(Key('ai_component_remove_${seedVr2DitComponent.id}')));
      await tester.tap(find.byKey(Key('ai_component_remove_${seedVr2DitComponent.id}')));
      await tester.pumpAndSettle();
      final size = formatBytes(AiComponentsService.diskBytesOf([seedVr2DitComponent]));
      expect(
        find.text('Remove ${seedVr2DitComponent.title} ($size) from this device? You can download it again later.'),
        findsOneWidget,
      );
      await answer(tester, remove: false);
      expect(service.removals, isEmpty, reason: 'Cancel removes nothing');
      expect(service.statusOf(seedVr2DitComponent).state, AiComponentState.installed);

      await tester.tap(find.byKey(Key('ai_component_remove_${seedVr2DitComponent.id}')));
      await tester.pumpAndSettle();
      await answer(tester, remove: true);
      expect(service.removals, [seedVr2DitComponent.id]);
    });

    testWidgets('while a conversion runs, its one question cancels it, then removes', (tester) async {
      installed([seedVr2DitComponent]);
      service.converting = true;
      await pumpTile(tester, enhance: enhance);

      await tester.ensureVisible(find.byKey(Key('ai_component_remove_${seedVr2DitComponent.id}')));
      await tester.tap(find.byKey(Key('ai_component_remove_${seedVr2DitComponent.id}')));
      await tester.pumpAndSettle();
      expect(find.text('A conversion is running: Remove cancels it first.'), findsOneWidget);
      await answer(tester, remove: true);

      expect(cancelled, 1);
      expect(service.removals, [seedVr2DitComponent.id]);
      expect(find.byType(AlertDialog), findsNothing, reason: 'one question, never two in a row');
    });
  });

  testWidgets('Download of the scenes asks for every component they need, ONNX Runtime too when missing', (
    tester,
  ) async {
    installed([depth]);
    await pumpTile(tester);

    await tester.tap(find.byKey(const Key('ai_components_group_download_scenes')));
    await tester.pumpAndSettle();

    expect(find.byKey(Key('ai_install_row_${runtime.id}')), findsOneWidget);
    expect(find.byKey(Key('ai_install_row_${moge.id}')), findsOneWidget);
    expect(find.byKey(Key('ai_install_row_${lama.id}')), findsOneWidget);
    expect(find.byKey(Key('ai_install_row_${depth.id}')), findsNothing);
  });

  testWidgets(
    'Remove of the scenes removes them as a group; ONNX Runtime, under the 3D photos, said kept by the scenes',
    (tester) async {
      installed([runtime, depth, moge, lama]);
      await pumpTile(tester);

      expect(inGroup(AiFeatureGroup.photos, find.text('Kept while 3D scenes use it')), findsOneWidget);

      await tester.tap(find.byKey(const Key('ai_components_group_remove_scenes')));
      await tester.pumpAndSettle();
      // ONNX Runtime stays for the 3D photos: the size is that of what goes
      final size = formatBytes(AiComponentsService.diskBytesOf([moge, lama]));
      expect(
        find.text('Remove the components of 3D scenes ($size) from this device? You can download them again later.'),
        findsOneWidget,
      );
      await answer(tester, remove: false);
      expect(service.groupRemovals, isEmpty, reason: 'Cancel removes nothing');

      await tester.tap(find.byKey(const Key('ai_components_group_remove_scenes')));
      await tester.pumpAndSettle();
      await answer(tester, remove: true);

      expect(service.groupRemovals, [AiFeatureGroup.scenes]);
      expect(service.statusOf(moge).state, AiComponentState.notInstalled);
      expect(service.statusOf(runtime).state, AiComponentState.installed);
      expect(find.text('Kept while 3D scenes use it'), findsNothing);
    },
  );

  testWidgets('Remove only where it removes something: the scenes alone installed keep ONNX Runtime from the photos', (
    tester,
  ) async {
    installed([runtime, moge, lama]);
    await pumpTile(tester);

    expect(find.byKey(const Key('ai_components_group_remove_photos')), findsNothing);
    expect(find.byKey(const Key('ai_components_group_remove_scenes')), findsOneWidget);

    await tester.tap(find.byKey(const Key('ai_components_group_remove_scenes')));
    await tester.pumpAndSettle();
    await answer(tester, remove: true);
    expect(service.statusOf(runtime).state, AiComponentState.notInstalled, reason: 'no other group keeps it');
    expect(find.byKey(const Key('ai_components_group_remove_photos')), findsNothing);
  });

  testWidgets('while the components are moved, nothing can be downloaded nor removed', (tester) async {
    installed([runtime, depth]);
    service.moving = true;
    await pumpTile(tester);

    expect(tester.widget<TextButton>(find.byKey(const Key('ai_components_group_download_scenes'))).onPressed, isNull);
    expect(tester.widget<IconButton>(find.byKey(const Key('ai_components_group_remove_photos'))).onPressed, isNull);

    service.moving = false;
    await tester.pump();
    expect(
      tester.widget<TextButton>(find.byKey(const Key('ai_components_group_download_scenes'))).onPressed,
      isNotNull,
    );
    expect(tester.widget<IconButton>(find.byKey(const Key('ai_components_group_remove_photos'))).onPressed, isNotNull);
  });

  testWidgets('while a conversion runs, the question of a group cancels it, then removes', (tester) async {
    installed([runtime, depth, moge, lama]);
    service.converting = true;
    await pumpTile(tester);

    await tester.tap(find.byKey(const Key('ai_components_group_remove_photos')));
    await tester.pumpAndSettle();
    expect(find.text('A conversion is running: Remove cancels it first.'), findsOneWidget);
    await answer(tester, remove: true);

    expect(cancelled, 1);
    expect(service.groupRemovals, [AiFeatureGroup.photos]);
    expect(service.statusOf(depth).state, AiComponentState.notInstalled);
    // The scenes keep ONNX Runtime
    expect(service.statusOf(runtime).state, AiComponentState.installed);
  });

  testWidgets('with the AI features off, Remove only', (tester) async {
    installed([runtime, depth]);
    await pumpTile(tester, canDownload: false);

    expect(find.byKey(const Key('ai_components_group_download_scenes')), findsNothing);
    expect(find.byKey(const Key('ai_components_group_remove_photos')), findsOneWidget);
  });
}
