// What the sharper picture of the flat videos (video_picture.dart) knows of the graphics chip on Linux and macOS
// (desktop parity lot F1, item 7; the review of the parity plan, 5 December 2026, section 8): until desktop build 40
// nothing told there (PictureGpu.unknown), so the sharper picture was off by default on every Linux computer and every
// Mac, while the app reads the chips already for its AI functions: the Vulkan probe of the cards on Linux
// (gpu_probe.dart, in a child process, so that a driver that hangs takes the child down and never the app) and Metal's
// own words on macOS (metal_probe.dart). A default only, never a refusal: the switch stays the user's on every computer
// (the owner's rule of 29 November 2026), and a software renderer is still told by mpv and the plugin themselves
// (DesktopPlayer.softwareRenderer), which win over what this file says.
//
// The rules, the Windows one carried over (a card with 4 GB or more of memory of its own, pictureGpuOf):
// - Linux: a dedicated card of 4 GB or more counts only when Vulkan lists no integrated chip beside it. On a laptop with
//   both, the app's OpenGL draws on the integrated chip unless the user starts it on the other (PRIME offload), so the
//   integrated chip is the one the default is for. Vulkan's heap of a 4 GB card is a little less than 4096 MiB with some
//   drivers: 5 % of slack. The processor's renderer (lavapipe) and the adapters of another source tell nothing.
// - macOS: an Apple chip (Apple7 family, the M1 and later) whose working set is that of a Mac of 16 GB or more
//   ([appleChipPictureWorkingSet]); a dedicated card of an Intel Mac by its own memory, as on Windows; any other chip
//   (an Apple chip of a Mac of 8 GB, an Intel Mac's chip, GitHub's paravirtual device) is an integrated one.

import 'package:flutter/foundation.dart';
import 'package:immich_mobile/desktop/ai/engine/backends.dart' show GpuKind, GpuReport;
import 'package:immich_mobile/desktop/ai/gpu/gpu_probe.dart' show ProcessGpuProbe;
import 'package:immich_mobile/desktop/ai/gpu/metal_probe.dart' show MetalFacts, SystemMetalProbe;
import 'package:immich_mobile/desktop/video/video_picture.dart' show PictureGpu, dedicatedPictureMB;
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:logging/logging.dart';

final _log = Logger('PictureGpu');

/// The working set Metal gives the GPU of an Apple chip at or above which it counts as a card with memory enough for
/// the sharper picture by default: about two thirds of the memory of the Mac, so a Mac of 16 GB or more (10.7 GB on
/// a Mac of 16 GB, 5.3 GB on one of 8 GB)
const appleChipPictureWorkingSet = 8 * 1024 * 1024 * 1024;

/// The kind of graphics chip the flat videos of a Linux computer are drawn with, from the cards Vulkan lists
/// ([report], gpu_probe.dart), see the top of this file
PictureGpu pictureGpuOfVulkan(GpuReport report) {
  final cards = [
    for (final adapter in report.adapters)
      if (adapter.source == 'vulkan' && (adapter.kind == GpuKind.discrete || adapter.kind == GpuKind.integrated))
        adapter,
  ];
  if (cards.isEmpty) {
    return PictureGpu.unknown;
  }
  if (cards.any((card) => card.kind == GpuKind.integrated)) {
    return PictureGpu.integrated;
  }
  return cards.every((card) => enoughPictureMemory(card.localMemory)) ? PictureGpu.dedicated : PictureGpu.integrated;
}

/// The kind of graphics chip the flat videos of a Mac are drawn with, from what Metal says of it ([facts], null when
/// Metal said nothing), see the top of this file
PictureGpu pictureGpuOfMetal(MetalFacts? facts) {
  if (facts == null) {
    return PictureGpu.unknown;
  }
  if (!facts.unifiedMemory) {
    return enoughPictureMemory(facts.workingSet) ? PictureGpu.dedicated : PictureGpu.integrated;
  }
  return facts.apple7 && facts.workingSet >= appleChipPictureWorkingSet ? PictureGpu.dedicated : PictureGpu.integrated;
}

/// Whether a card's memory of [bytes] counts as [dedicatedPictureMB] of its own, with 5 % of slack for the part a
/// driver keeps from the heap it lists
@visibleForTesting
bool enoughPictureMemory(int bytes) => bytes >= dedicatedPictureMB * 1024 * 1024 * 0.95;

/// The kind of graphics chip of this Linux computer or Mac, read once per run of the app (the Vulkan probe starts a
/// child process); unknown elsewhere, or when the chip could not be read
Future<PictureGpu> pictureGpuOfThisComputer() => _thisComputer ??= _read();

Future<PictureGpu>? _thisComputer;

/// The cards Vulkan lists on Linux (the app's probe, in a child process); a fake in the tests of the wiring
@visibleForTesting
Future<GpuReport> Function() vulkanCardsForPicture = () => ProcessGpuProbe.ofThisApp().probe();

/// What Metal says of the chip of a Mac; a fake in the tests of the wiring
@visibleForTesting
MetalFacts? Function() metalFactsForPicture = () => const SystemMetalProbe().read();

/// Forgets the chip read in this run, so that a test reads it again
@visibleForTesting
void forgetPictureGpuOfThisComputer() => _thisComputer = null;

Future<PictureGpu> _read() async {
  try {
    if (CurrentPlatform.isLinux) {
      final report = await vulkanCardsForPicture();
      final gpu = pictureGpuOfVulkan(report);
      _log.info(
        'Sharper picture planned for $gpu: ${[for (final card in report.adapters) '${card.name} (${card.kind.json})']}'
        '${report.problem == null ? '' : ', ${report.problem!.name}'}',
      );
      return gpu;
    }
    if (CurrentPlatform.isMacOS) {
      final facts = metalFactsForPicture();
      final gpu = pictureGpuOfMetal(facts);
      _log.info('Sharper picture planned for $gpu: ${facts ?? 'Metal said nothing'}');
      return gpu;
    }
  } catch (error) {
    _log.warning('The graphics chip was not read for the sharper picture: $error');
  }
  return PictureGpu.unknown;
}
