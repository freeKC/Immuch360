package com.aprogsys.immuch360.lightprobe

/** One frame as the probe saw it: the image's timestamp, and what the capture result of that frame said */
data class FrameRecord(
  val timestampNs: Long,
  val exposureNs: Long? = null,
  val iso: Int? = null,
  val frameDurationNs: Long? = null,
  val aeState: Int? = null,
  val meanLuma: Double? = null,
)

data class Spread(val min: Long, val median: Long, val max: Long)

data class FrameSummary(
  val frames: Int,
  /** Frames a second over the run, from the first and the last timestamp */
  val fps: Double?,
  val medianGapNs: Long?,
  /** Gaps over 1.5 times the median gap: frames the camera skipped */
  val skips: Int,
  val longestGapNs: Long?,
  val exposureNs: Spread?,
  val iso: Spread?,
  val frameDurationNs: Spread?,
  /**
   * false when the camera reports AE states from the lock on and none says LOCKED, or one says another state after a
   * LOCKED, or an exposure moved by more than 2 %; null without a lock, or when nothing after it says the lock was
   * refused and no exposure can be compared
   */
  val lockHeld: Boolean?,
  val meanLuma: Double?,
  /** The exposure of the frames from the lock on; null without a lock or without an exposure reported after it */
  val exposureAfterLockNs: Spread? = null,
  /** How many frames from the lock on reported each CONTROL_AE_STATE (2 converged, 3 locked); null without a lock */
  val aeStatesAfterLock: Map<Int, Int>? = null,
)

/** The statistics of a run's frames (the median is the lower one of an even count, so that it is one of the values) */
object FrameStats {
  const val SKIP_FACTOR = 1.5
  const val LOCK_TOLERANCE = 0.02

  /** CONTROL_AE_STATE_LOCKED */
  const val AE_STATE_LOCKED = 3

  /**
   * [records] in any order; [lockFromNs] the timestamp of the first frame taken with the lock asked: the lock held when
   * every exposure reported from then on (on frames whose AE state says locked, when the camera reports a state) stays
   * within 2 % of the first one, and the camera, when it reports its AE state, says LOCKED and stays so. A camera that
   * lists the lock and ignores it is what the probe has to catch, so a state that never says LOCKED is a lock not held,
   * not an unknown one.
   */
  fun of(records: List<FrameRecord>, lockFromNs: Long? = null): FrameSummary {
    val frames = records.sortedBy { it.timestampNs }
    val gaps = frames.zipWithNext { a, b -> b.timestampNs - a.timestampNs }
    val median = lowerMedian(gaps)
    val skips = if (median == null || median <= 0) 0 else gaps.count { it > median * SKIP_FACTOR }
    val span = if (frames.size >= 2) frames.last().timestampNs - frames.first().timestampNs else 0L
    val fps = if (span > 0) (frames.size - 1) * 1e9 / span else null
    return FrameSummary(
      frames = frames.size,
      fps = fps,
      medianGapNs = median,
      skips = skips,
      longestGapNs = gaps.maxOrNull(),
      exposureNs = spread(frames.mapNotNull { it.exposureNs }),
      iso = spread(frames.mapNotNull { it.iso?.toLong() }),
      frameDurationNs = spread(frames.mapNotNull { it.frameDurationNs }),
      lockHeld = lockHeld(frames, lockFromNs),
      meanLuma = frames.mapNotNull { it.meanLuma }.takeIf { it.isNotEmpty() }?.average(),
      exposureAfterLockNs = lockFromNs?.let { from -> spread(after(frames, from).mapNotNull { it.exposureNs }) },
      aeStatesAfterLock = lockFromNs?.let { from ->
        after(frames, from).mapNotNull { it.aeState }.groupingBy { it }.eachCount().toSortedMap()
      },
    )
  }

  private fun after(frames: List<FrameRecord>, lockFromNs: Long) = frames.filter { it.timestampNs >= lockFromNs }

  private fun lockHeld(frames: List<FrameRecord>, lockFromNs: Long?): Boolean? {
    if (lockFromNs == null) return null
    val after = after(frames, lockFromNs)
    val states = after.mapNotNull { it.aeState }
    // The camera says how its exposure stands and never says LOCKED: it did not take the lock
    if (states.isNotEmpty() && AE_STATE_LOCKED !in states) return false
    // LOCKED, then another state: the lock was let go
    if (states.dropWhile { it != AE_STATE_LOCKED }.any { it != AE_STATE_LOCKED }) return false
    val judged = after.filter { it.exposureNs != null && (it.aeState == null || it.aeState == AE_STATE_LOCKED) }
    val first = judged.firstOrNull()?.exposureNs ?: return null
    return judged.all { Math.abs(it.exposureNs!! - first) <= first * LOCK_TOLERANCE }
  }

  fun spread(values: List<Long>): Spread? {
    if (values.isEmpty()) return null
    val sorted = values.sorted()
    return Spread(sorted.first(), sorted[(sorted.size - 1) / 2], sorted.last())
  }

  private fun lowerMedian(values: List<Long>): Long? =
    values.sorted().let { if (it.isEmpty()) null else it[(it.size - 1) / 2] }
}
