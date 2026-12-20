/*
 * Copyright 2026 APROGSYS
 *
 * Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file except in compliance with
 * the License. You may obtain a copy of the License at http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on
 * an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the
 * specific language governing permissions and limitations under the License.
 *
 * Modified for Immuch360 (December 2026): the capture values and the choice of the exposure come from VORQALUX's
 * Android receiver, snapshot 54 (654753d8d6), apps/android/app/src/main/java/com/vorqalux/receiver/camera/
 * FastCameraPlan.kt and CaptureModes.kt, rewritten in English. One difference on purpose: a camera without 3840 x 2160
 * at 30 frames a second is not refused, the largest mode from 1920 x 1080 up is taken and the page says to come closer.
 */
package app.alextran.immich.lightlink

/** A stream size, in the sensor's orientation */
data class LightSize(val width: Int, val height: Int) {
  val pixels: Long get() = width.toLong() * height.toLong()

  override fun toString(): String = "${width}x$height"
}

/** A YUV_420_888 size the camera offers, with its shortest frame duration (getOutputMinFrameDuration) */
data class LightYuvSize(val size: LightSize, val minFrameDurationNs: Long)

/** A CONTROL_AE_TARGET_FPS_RANGE the camera offers */
data class LightFpsRange(val lower: Int, val upper: Int)

/** What the camera says it can do, read from its CameraCharacteristics */
data class LightCameraCaps(
  val yuvSizes: List<LightYuvSize>,
  val previewSizes: List<LightSize>,
  val aeFpsRanges: List<LightFpsRange>,
  /** REQUEST_AVAILABLE_CAPABILITIES_MANUAL_SENSOR and CONTROL_AE_MODE_OFF offered */
  val manualSensor: Boolean,
  val exposureRangeNs: Pair<Long, Long>? = null,
  val isoRange: Pair<Int, Int>? = null,
  val aeLockAvailable: Boolean = true,
  /** CONTROL_AE_COMPENSATION_RANGE, in steps of [aeCompensationStepEv] */
  val aeCompensationRange: Pair<Int, Int>? = null,
  val aeCompensationStepEv: Double? = null,
  val noiseReductionOff: Boolean = false,
  val edgeOff: Boolean = false,
  val awbLockAvailable: Boolean = false,
  /** CONTROL_AF_MODE_CONTINUOUS_VIDEO offered (else focus is fixed or left alone) */
  val continuousFocus: Boolean = false,
)

/** The frames the library reads: their size and rate, and the auto exposure range that gives that rate */
data class LightCameraMode(val size: LightSize, val fps: Int, val aeRange: LightFpsRange, val minFrameDurationNs: Long) {
  val frameDurationNs: Long get() = maxOf(1_000_000_000L / fps, minFrameDurationNs)
}

/**
 * How the exposure is held once the camera has warmed up. With manual control: exposure and ISO set (8 ms, ISO 110,
 * within what the sensor offers), auto exposure off. Without: auto exposure darkened by [aeCompensation] steps (about
 * -2 EV: the screen is brighter than the room) and locked.
 */
data class LightExposurePlan(
  val manual: Boolean,
  val exposureNs: Long,
  val iso: Int,
  val frameDurationNs: Long,
  val aeCompensation: Int?,
)

/** What LightCapture asks of Camera2 */
data class LightCameraPlan(
  val mode: LightCameraMode,
  /** Not 3840 x 2160 at 30 frames a second: the page says to come closer */
  val slow: Boolean,
  val exposure: LightExposurePlan,
  /** The preview sizes to try, largest first: the stream combination that refuses one is tried with the next */
  val previews: List<LightSize>,
)

/** The choices of the receiving camera, pure so that they are tested on the JVM (LightCameraPlannerTest) */
object LightCameraPlanner {
  val BEST = LightSize(3840, 2160)
  val SMALLEST = LightSize(1920, 1080)
  const val FPS = 30
  const val EXPOSURE_NS = 8_000_000L
  const val ISO = 110
  const val FALLBACK_COMPENSATION_EV = -2.0

  /** How long the camera warms up before focus, white balance and exposure are locked */
  const val WARMUP_MS = 1_500L

  /** The largest preview: the library reads the other output, this one is only seen, blurred */
  val PREVIEW_MAX = LightSize(1920, 1080)

  /** HALs round the shortest frame duration (33,333,334 ns for 30 frames a second) */
  private const val TOLERANCE_NS = 100_000L

  /** [fps, fps] when offered, else the range of upper bound [fps] with the highest lower bound; null when none */
  fun aeRangeFor(fps: Int, ranges: List<LightFpsRange>): LightFpsRange? =
    ranges.firstOrNull { it.lower == fps && it.upper == fps } ?: ranges.filter { it.upper == fps }.maxByOrNull { it.lower }

  /** The highest rate up to [FPS] that a size of [minFrameDurationNs] reaches with an offered auto exposure range */
  private fun bestRate(minFrameDurationNs: Long, ranges: List<LightFpsRange>): Pair<Int, LightFpsRange>? {
    if (minFrameDurationNs <= 0) return null
    for (fps in FPS downTo 15) {
      if (minFrameDurationNs > 1_000_000_000L / fps + TOLERANCE_NS) continue
      val ae = aeRangeFor(fps, ranges) ?: continue
      return fps to ae
    }
    return null
  }

  /**
   * The mode of the frames: 3840 x 2160 at 30 frames a second where offered; else, among the sizes from 1920 x 1080 up,
   * those that reach 30 frames a second, the largest; else the largest at its best rate (down to 15). Null when the
   * camera offers no size from 1920 x 1080 ([smallest]) up.
   */
  fun mode(caps: LightCameraCaps, smallest: LightSize = SMALLEST): LightCameraMode? {
    val candidates = caps.yuvSizes
      .filter { it.size.width >= smallest.width && it.size.height >= smallest.height }
      .mapNotNull { yuv -> bestRate(yuv.minFrameDurationNs, caps.aeFpsRanges)?.let { (fps, ae) -> LightCameraMode(yuv.size, fps, ae, yuv.minFrameDurationNs) } }
    candidates.firstOrNull { it.size == BEST && it.fps == FPS }?.let { return it }
    return candidates.filter { it.fps == FPS }.maxByOrNull { it.size.pixels }
      ?: candidates.maxWithOrNull(compareBy({ it.size.pixels }, { it.fps }))
  }

  /** The steps of compensation nearest to [ev], within the offered range; null when none or zero */
  fun aeCompensationFor(ev: Double, range: Pair<Int, Int>?, stepEv: Double?): Int? {
    if (range == null || stepEv == null || stepEv <= 0.0 || range.first > range.second) return null
    val steps = Math.round(ev / stepEv).toInt().coerceIn(range.first, range.second)
    return steps.takeIf { it != 0 }
  }

  /** The exposure of [mode]: manual where the sensor allows it, else darkened automatic exposure, then locked */
  fun exposure(caps: LightCameraCaps, mode: LightCameraMode): LightExposurePlan {
    val frameDuration = mode.frameDurationNs
    if (caps.manualSensor) {
      var exposure = EXPOSURE_NS
      caps.exposureRangeNs?.let { (low, high) -> exposure = exposure.coerceIn(low, high) }
      exposure = minOf(exposure, frameDuration)
      var iso = ISO
      caps.isoRange?.let { (low, high) -> iso = iso.coerceIn(low, high) }
      return LightExposurePlan(true, exposure, iso, frameDuration, null)
    }
    val compensation = aeCompensationFor(FALLBACK_COMPENSATION_EV, caps.aeCompensationRange, caps.aeCompensationStepEv)
    return LightExposurePlan(false, EXPOSURE_NS, ISO, frameDuration, compensation)
  }

  /**
   * The preview sizes of the same aspect as [analysis] and no larger than [PREVIEW_MAX], largest first; the analysis
   * size itself last when nothing else fits. The camera may refuse the 4K frames and a preview together: the next,
   * smaller preview is tried, and at the end none
   */
  fun previews(previewSizes: List<LightSize>, analysis: LightSize): List<LightSize> {
    val sameAspect = previewSizes
      .filter {
        it.width.toLong() * analysis.height == it.height.toLong() * analysis.width &&
          it.width <= PREVIEW_MAX.width && it.height <= PREVIEW_MAX.height
      }
      .distinct()
      .sortedByDescending { it.pixels }
    if (sameAspect.isNotEmpty()) return sameAspect
    return previewSizes.filter { it == analysis }.take(1)
  }

  /**
   * The whole plan, or null when the camera offers no size from [smallest] up: 1920 x 1080, but for the wiring test of
   * an emulator's camera (1280 x 720 at most), which a debug build allows (LightLink, allowSmallCamera)
   */
  fun plan(caps: LightCameraCaps, smallest: LightSize = SMALLEST): LightCameraPlan? {
    val mode = mode(caps, smallest) ?: return null
    return LightCameraPlan(
      mode = mode,
      slow = !(mode.size == BEST && mode.fps == FPS),
      exposure = exposure(caps, mode),
      previews = previews(caps.previewSizes, mode.size),
    )
  }
}
