package com.aprogsys.immuch360.lightprobe

import java.util.Locale

data class Size(val width: Int, val height: Int) {
  val area: Long get() = width.toLong() * height

  override fun toString() = "${width}x$height"

  companion object {
    /** "1728x1728" as a size, null when it is not one */
    fun parse(text: String): Size? {
      val parts = text.trim().lowercase().split('x')
      if (parts.size != 2) return null
      val w = parts[0].toIntOrNull() ?: return null
      val h = parts[1].toIntOrNull() ?: return null
      return if (w in 2..16384 && h in 2..16384) Size(w, h) else null
    }
  }
}

/** A YUV_420_888 output size and its minimum frame duration (0 when the camera does not say) */
data class YuvSize(val size: Size, val minFrameDurationNs: Long)

data class FpsRange(val lower: Int, val upper: Int) {
  override fun toString() = "[$lower,$upper]"
}

/** What the plan needs of a camera's characteristics */
data class CameraCaps(
  val yuvSizes: List<YuvSize>,
  val aeFpsRanges: List<FpsRange>,
  /** CONTROL_AE_AVAILABLE_MODES (CONTROL_AE_MODE_OFF is 0) */
  val aeModes: List<Int> = listOf(AE_MODE_ON),
  /** REQUEST_AVAILABLE_CAPABILITIES has MANUAL_SENSOR */
  val manualSensor: Boolean = false,
  val aeLockAvailable: Boolean = false,
  /** CONTROL_AE_COMPENSATION_RANGE, in steps */
  val aeCompensationRange: Pair<Int, Int>? = null,
  /** CONTROL_AE_COMPENSATION_STEP, in EV */
  val aeCompensationStepEv: Double? = null,
  val exposureRangeNs: Pair<Long, Long>? = null,
  val isoRange: Pair<Int, Int>? = null,
) {
  companion object {
    const val AE_MODE_OFF = 0
    const val AE_MODE_ON = 1
  }
}

enum class ExposureKind(val label: String) {
  /** Automatic exposure at the entry's fixed rate */
  AUTO("auto"),

  /** Automatic exposure at -2 EV where the camera compensates, then locked where it can lock */
  COMPENSATED_LOCK("compensated_lock"),

  /** Manual 8 ms at ISO 110 (the app's receivers), clamped to the camera's ranges */
  MANUAL("manual");

  companion object {
    fun parse(text: String): ExposureKind? = entries.firstOrNull { it.label == text.trim().lowercase() }
  }
}

data class Exposure(
  val kind: ExposureKind,
  /** CONTROL_AE_EXPOSURE_COMPENSATION in steps, null when not asked */
  val compensation: Int? = null,
  /** CONTROL_AE_LOCK asked after the warm up */
  val lock: Boolean = false,
  val exposureNs: Long? = null,
  val iso: Int? = null,
)

/** The capture request template, RECORD first as in the app's receivers, PREVIEW (Meta's samples) when refused */
enum class Template { RECORD, PREVIEW }

data class MatrixEntry(
  val index: Int,
  val size: Size,
  val fps: FpsRange,
  val exposure: Exposure,
  val seconds: Int,
  /** The size's minimum frame duration allows the rate (or the camera does not say) */
  val reachable: Boolean,
) {
  val label: String get() = String.format(Locale.ROOT, "e%02d-%s-%d-%s", index, size, fps.upper, exposure.kind.label)
}

data class Matrix(val entries: List<MatrixEntry>, val cut: Int, val templates: List<Template>)

/**
 * The capture matrix of the probe, from what a camera offers, never from what it might offer: the sizes Meta names
 * (1280x960, 1280x1280 from v83, 1728x1728 from v209) that are listed, and the largest listed; the fixed rates 60 and
 * 30 where listed, else the range that reaches highest; automatic exposure, then -2 EV and a lock where the camera
 * has either, then manual 8 ms at ISO 110 where it has MANUAL_SENSOR and AE_MODE_OFF. Largest sizes and highest rates
 * first, entries the size cannot reach at the rate last, and the list cut to the time budget.
 */
object ProbePlan {
  val KNOWN_SIZES = listOf(Size(1280, 960), Size(1280, 1280), Size(1728, 1728))
  const val MANUAL_EXPOSURE_NS = 8_000_000L
  const val MANUAL_ISO = 110
  const val COMPENSATION_EV = -2.0
  const val WARMUP_MS = 1_500L
  const val SECONDS_PER_ENTRY = 20
  const val BUDGET_SECONDS = 900
  val TEMPLATES = listOf(Template.RECORD, Template.PREVIEW)

  fun sizes(caps: CameraCaps): List<Size> {
    val offered = caps.yuvSizes.map { it.size }.distinct()
    val known = KNOWN_SIZES.filter { it in offered }
    val largest = offered.maxWithOrNull(compareBy<Size>({ it.area }, { it.width }))
    val order = compareByDescending<Size> { it.area }.thenByDescending { it.width }
    return (known + listOfNotNull(largest)).distinct().sortedWith(order)
  }

  fun rates(caps: CameraCaps): List<FpsRange> {
    val fixed = listOf(FpsRange(60, 60), FpsRange(30, 30)).filter { it in caps.aeFpsRanges }
    if (fixed.isNotEmpty()) return fixed
    val best = caps.aeFpsRanges.maxWithOrNull(compareBy<FpsRange>({ it.upper }, { it.lower })) ?: return emptyList()
    return listOf(best)
  }

  fun exposures(caps: CameraCaps): List<Exposure> {
    val list = mutableListOf(Exposure(ExposureKind.AUTO))
    val range = caps.aeCompensationRange?.takeIf { it.first < it.second }
    val step = caps.aeCompensationStepEv?.takeIf { it > 0 }
    val compensation = if (range != null && step != null) {
      Math.round(COMPENSATION_EV / step).toInt().coerceIn(range.first, range.second)
    } else {
      null
    }
    if (compensation != null || caps.aeLockAvailable) {
      list.add(Exposure(ExposureKind.COMPENSATED_LOCK, compensation = compensation, lock = caps.aeLockAvailable))
    }
    if (caps.manualSensor && CameraCaps.AE_MODE_OFF in caps.aeModes) {
      val ns = caps.exposureRangeNs?.let { MANUAL_EXPOSURE_NS.coerceIn(it.first, it.second) } ?: MANUAL_EXPOSURE_NS
      val iso = caps.isoRange?.let { MANUAL_ISO.coerceIn(it.first, it.second) } ?: MANUAL_ISO
      list.add(Exposure(ExposureKind.MANUAL, exposureNs = ns, iso = iso))
    }
    return list
  }

  /** The size [size] can be delivered at [fps] by its minimum frame duration (an unknown duration does not refuse) */
  fun reachable(caps: CameraCaps, size: Size, fps: FpsRange): Boolean {
    val min = caps.yuvSizes.firstOrNull { it.size == size }?.minFrameDurationNs ?: return false
    if (min <= 0) return true
    return min <= 1_000_000_000L / fps.upper * 101 / 100
  }

  fun build(caps: CameraCaps, secondsPerEntry: Int = SECONDS_PER_ENTRY, budgetSeconds: Int = BUDGET_SECONDS): Matrix {
    val seconds = secondsPerEntry.coerceAtLeast(1)
    val all = mutableListOf<MatrixEntry>()
    for (size in sizes(caps)) {
      for (fps in rates(caps)) {
        val ok = reachable(caps, size, fps)
        for (exposure in exposures(caps)) all.add(MatrixEntry(0, size, fps, exposure, seconds, ok))
      }
    }
    val ordered = all.filter { it.reachable } + all.filterNot { it.reachable }
    val keep = (budgetSeconds.coerceAtLeast(0) / seconds).coerceAtMost(ordered.size)
    val entries = ordered.take(keep).mapIndexed { i, e -> e.copy(index = i) }
    return Matrix(entries, cut = ordered.size - keep, templates = TEMPLATES)
  }

  /** The template to try after [failed], null when none is left */
  fun nextTemplate(failed: Template): Template? = TEMPLATES.getOrNull(TEMPLATES.indexOf(failed) + 1)
}
