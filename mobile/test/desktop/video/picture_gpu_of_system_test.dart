// The graphics chip the sharper picture of the flat videos plans for on Linux and macOS (picture_gpu_of_system.dart,
// desktop parity lot F1, item 7): from the cards Vulkan lists on Linux and from Metal's words on a Mac, a card that can
// afford it gets the sharper picture by default as on Windows; any other chip keeps it off by default, the switch the
// user's on every computer.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/desktop/ai/engine/backends.dart';
import 'package:immich_mobile/desktop/ai/gpu/metal_probe.dart';
import 'package:immich_mobile/desktop/video/media_kit_controller_adapter.dart';
import 'package:immich_mobile/desktop/video/picture_gpu_of_system.dart';
import 'package:immich_mobile/desktop/video/video_picture.dart';

const _mib = 1024 * 1024;
const _gib = 1024 * _mib;

GpuAdapter _card(String name, GpuKind kind, int memory, {String source = 'vulkan'}) =>
    GpuAdapter(name: name, kind: kind, localMemory: memory, source: source);

void main() {
  group('Linux: the cards Vulkan lists', () {
    final rtx = _card('NVIDIA GeForce RTX 2060 SUPER', GpuKind.discrete, 8 * _gib);
    final small = _card('NVIDIA GeForce GT 1030', GpuKind.discrete, 2 * _gib);
    final iris = _card('Intel(R) Iris(R) Xe Graphics (TGL GT2)', GpuKind.integrated, 15 * _gib);
    final lavapipe = _card('llvmpipe (LLVM 19.1.7, 256 bits)', GpuKind.cpu, 30 * _gib);

    test('a dedicated card of 4 GB or more alone: the sharper picture by default, up to 4K', () {
      final gpu = pictureGpuOfVulkan(GpuReport(adapters: [rtx, lavapipe]));
      expect(gpu, PictureGpu.dedicated);
      expect(sharperByDefault(gpu), isTrue);
      expect(sharperBudgetFor(gpu)?.maxHeight, 2160);
    });

    test('an integrated chip, alone or beside a dedicated card (the app draws on it unless told otherwise)', () {
      expect(pictureGpuOfVulkan(GpuReport(adapters: [iris, lavapipe])), PictureGpu.integrated);
      expect(pictureGpuOfVulkan(GpuReport(adapters: [iris, rtx])), PictureGpu.integrated);
      expect(sharperByDefault(PictureGpu.integrated), isFalse, reason: 'off by default, the switch the user\'s');
    });

    test('a dedicated card with less than 4 GB of its own counts as an integrated chip, as on Windows', () {
      expect(pictureGpuOfVulkan(GpuReport(adapters: [small])), PictureGpu.integrated);
      // A card of 4 GB whose driver keeps a little of it from the heap Vulkan lists
      expect(
        pictureGpuOfVulkan(GpuReport(adapters: [_card('Radeon RX 6500 XT', GpuKind.discrete, 3980 * _mib)])),
        PictureGpu.dedicated,
      );
    });

    test('nothing to tell: no Vulkan, only the processor\'s renderer, or an adapter Windows lists', () {
      expect(pictureGpuOfVulkan(const GpuReport(problem: GpuProbeProblem.noVulkan)), PictureGpu.unknown);
      expect(pictureGpuOfVulkan(GpuReport(adapters: [lavapipe])), PictureGpu.unknown);
      expect(
        pictureGpuOfVulkan(GpuReport(adapters: [_card('Some card', GpuKind.discrete, 8 * _gib, source: 'dxgi')])),
        PictureGpu.unknown,
      );
    });
  });

  group('macOS: what Metal says of the chip', () {
    test('an Apple chip with the working set of a Mac of 16 GB or more: by default, up to 4K', () {
      const m1Pro = MetalFacts(name: 'Apple M1 Pro', workingSet: 21 * _gib, unifiedMemory: true, apple7: true);
      const m2 = MetalFacts(name: 'Apple M2', workingSet: 10 * _gib + 700 * _mib, unifiedMemory: true, apple7: true);
      expect(pictureGpuOfMetal(m1Pro), PictureGpu.dedicated);
      expect(pictureGpuOfMetal(m2), PictureGpu.dedicated);
    });

    test('an Apple chip of a Mac of 8 GB, an Intel Mac\'s chip, GitHub\'s paravirtual device: off by default', () {
      const m1 = MetalFacts(name: 'Apple M1', workingSet: 5 * _gib + 330 * _mib, unifiedMemory: true, apple7: true);
      const intel = MetalFacts(
        name: 'Intel(R) Iris(TM) Plus Graphics',
        workingSet: 1536 * _mib,
        unifiedMemory: true,
        apple7: false,
      );
      const runner = MetalFacts(
        name: 'Apple Paravirtual device',
        workingSet: 7 * _gib,
        unifiedMemory: true,
        apple7: false,
      );
      expect(pictureGpuOfMetal(m1), PictureGpu.integrated);
      expect(pictureGpuOfMetal(intel), PictureGpu.integrated);
      expect(pictureGpuOfMetal(runner), PictureGpu.integrated);
    });

    test('an Intel Mac\'s dedicated card: by its memory, as on Windows; nothing said: unknown', () {
      const radeon = MetalFacts(
        name: 'AMD Radeon Pro 5500M',
        workingSet: 8 * _gib,
        unifiedMemory: false,
        apple7: false,
      );
      const radeon2 = MetalFacts(
        name: 'AMD Radeon Pro 555X',
        workingSet: 2 * _gib,
        unifiedMemory: false,
        apple7: false,
      );
      expect(pictureGpuOfMetal(radeon), PictureGpu.dedicated);
      expect(pictureGpuOfMetal(radeon2), PictureGpu.integrated);
      expect(pictureGpuOfMetal(null), PictureGpu.unknown);
    });
  });

  // The F1 audit's note 2: the chip the player plans the picture for (MediaKitVideoPlayerController.pictureGpuInUse,
  // read by the player, the settings page and the viewer's Enhance group) is what this file reads on Linux and macOS,
  // so that a lone card of 4 GB on Linux and an Apple chip of a Mac of 16 GB really get the sharper picture by default
  group('the wiring: the chip the player plans for', () {
    final cards = vulkanCardsForPicture;
    final metal = metalFactsForPicture;
    tearDown(() {
      vulkanCardsForPicture = cards;
      metalFactsForPicture = metal;
      forgetPictureGpuOfThisComputer();
      debugDefaultTargetPlatformOverride = null;
    });

    test('Linux: the cards Vulkan lists', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      forgetPictureGpuOfThisComputer();
      var asked = 0;
      vulkanCardsForPicture = () async {
        asked++;
        return GpuReport(adapters: [_card('NVIDIA GeForce RTX 4060 Laptop GPU', GpuKind.discrete, 8 * _gib)]);
      };
      metalFactsForPicture = () => fail('Metal is not asked on Linux');
      expect(await MediaKitVideoPlayerController.pictureGpuInUse(), PictureGpu.dedicated);
      expect(await MediaKitVideoPlayerController.pictureGpuInUse(), PictureGpu.dedicated);
      expect(asked, 1, reason: 'read once per run');
    });

    test('macOS: what Metal says', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      forgetPictureGpuOfThisComputer();
      vulkanCardsForPicture = () => fail('Vulkan is not asked on a Mac');
      metalFactsForPicture = () =>
          const MetalFacts(name: 'Apple M3', workingSet: 11 * _gib, unifiedMemory: true, apple7: true);
      expect(await MediaKitVideoPlayerController.pictureGpuInUse(), PictureGpu.dedicated);
    });

    test('Linux and macOS: an integrated chip stays off by default', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      forgetPictureGpuOfThisComputer();
      vulkanCardsForPicture = () async =>
          GpuReport(adapters: [_card('Intel(R) Iris(R) Xe Graphics (TGL GT2)', GpuKind.integrated, 15 * _gib)]);
      expect(await MediaKitVideoPlayerController.pictureGpuInUse(), PictureGpu.integrated);
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      forgetPictureGpuOfThisComputer();
      metalFactsForPicture = () =>
          const MetalFacts(name: 'Apple M1', workingSet: 5 * _gib, unifiedMemory: true, apple7: true);
      expect(await MediaKitVideoPlayerController.pictureGpuInUse(), PictureGpu.integrated);
    });
  });
}
