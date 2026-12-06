// What the sharper picture of the flat videos (video_picture.dart) knows of the graphics chip on Linux and macOS
// (desktop parity lot F1, item 7; the review of the parity plan, 5 December 2026, section 8): until desktop build 40
// nothing told there (PictureGpu.unknown), so the sharper picture was off by default on every Linux computer and every
// Mac, while the app reads the chips already for its AI functions: the Vulkan probe of the cards on Linux
// (gpu_probe.dart, in a child process) and Metal's own words on macOS (metal_probe.dart). A default only, never a
// refusal: the switch stays the user's on every computer (the owner's rule of 29 November 2026).

import 'package:flutter/foundation.dart';
import 'package:immich_mobile/desktop/ai/engine/backends.dart' show GpuReport;
import 'package:immich_mobile/desktop/ai/gpu/metal_probe.dart' show MetalFacts;
import 'package:immich_mobile/desktop/video/video_picture.dart' show PictureGpu, dedicatedPictureMB;

/// The working set Metal gives the GPU of an Apple chip at or above which it counts as a card with memory enough for
/// the sharper picture by default: about two thirds of the memory of the Mac, so a Mac of 16 GB or more (10.7 GB on
/// a Mac of 16 GB, 5.3 GB on one of 8 GB)
const appleChipPictureWorkingSet = 8 * 1024 * 1024 * 1024;

/// The kind of graphics chip the flat videos of a Linux computer are drawn with, from the cards Vulkan lists
/// ([report], gpu_probe.dart)
PictureGpu pictureGpuOfVulkan(GpuReport report) => PictureGpu.unknown;

/// The kind of graphics chip the flat videos of a Mac are drawn with, from what Metal says of it ([facts], null when
/// Metal said nothing)
PictureGpu pictureGpuOfMetal(MetalFacts? facts) => PictureGpu.unknown;

/// Whether the share of a card's memory [bytes] counts as [dedicatedPictureMB] of its own
@visibleForTesting
bool enoughPictureMemory(int bytes) => false;
