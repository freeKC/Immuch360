package com.aprogsys.immuch360.lightprobe

/** The frames handed to the receiver (or counted without one) */
data class Counts(val frames: Long, val accepted: Long, val queueFull: Long, val refused: Long)

data class ProbeEvent(val tMs: Long, val what: String)

/** One line a second of a run */
data class SecondLine(
  val run: String,
  val mode: Mode,
  val t: Int,
  val counts: Counts,
  /** Frames over the last second */
  val fps1s: Double?,
  val exposureNs: Long?,
  val iso: Int?,
  val focused: Boolean,
  val resumed: Boolean,
  /** CPU time of the process so far */
  val cpuMs: Long?,
  /** PowerManager.getCurrentThermalStatus, every 5 s */
  val thermal: Int?,
  val events: List<String> = emptyList(),
  val snapshot: SnapshotDigest? = null,
)

data class ReplayResult(val counts: ReplayCounts, val receive: ReceiveOutcome?)

data class RunSummary(
  val run: String,
  val mode: Mode,
  /** "optional" or "required": the HEADSET_CAMERA feature of this build */
  val variant: String,
  val cameraId: String?,
  /** "tags" or "id" */
  val chosenBy: String?,
  val entry: MatrixEntry?,
  val template: Template?,
  val sender: Sender?,
  val distanceM: Double?,
  val largestSize: Boolean?,
  val startedAtMs: Long,
  val seconds: Double,
  val frames: FrameSummary?,
  val counts: Counts?,
  val receive: ReceiveOutcome?,
  val replays: List<ReplayResult> = emptyList(),
  val cpuMs: Long?,
  val thermalMax: Int?,
  val events: List<ProbeEvent> = emptyList(),
  val error: String? = null,
)

/**
 * The probe's log: one JSON line a second under the logcat tag Immuch360Probe and in seconds.jsonl of the run, and
 * summary.json at the end of a run. Keys come in a fixed order; the format is pinned by ProbeLogTest, so that the
 * measure script and the notes read the same thing at every build.
 */
object ProbeLog {
  const val TAG = "Immuch360Probe"
  const val FORMAT = 1L

  fun line(s: SecondLine): String = TODO("written in the next commit")

  fun summary(s: RunSummary): String = TODO("written in the next commit")

  fun entry(e: MatrixEntry): Map<String, Any?> = linkedMapOf(
    "index" to e.index,
    "label" to e.label,
    "size" to e.size.toString(),
    "fps" to listOf(e.fps.lower, e.fps.upper),
    "exposure" to e.exposure.kind.label,
    "compensation" to e.exposure.compensation,
    "lock" to e.exposure.lock,
    "exposure_ns" to e.exposure.exposureNs,
    "iso" to e.exposure.iso,
    "seconds" to e.seconds,
    "reachable" to e.reachable,
  )

  private fun spread(s: Spread?): Any? = s?.let { listOf(it.min, it.median, it.max) }

  private fun frames(f: FrameSummary): Map<String, Any?> = linkedMapOf(
    "frames" to f.frames,
    "fps" to f.fps,
    "median_gap_ns" to f.medianGapNs,
    "skips" to f.skips,
    "longest_gap_ns" to f.longestGapNs,
    "exposure_ns" to spread(f.exposureNs),
    "iso" to spread(f.iso),
    "frame_duration_ns" to spread(f.frameDurationNs),
    "lock_held" to f.lockHeld,
    "mean_luma" to f.meanLuma,
  )

  private fun counts(c: Counts): Map<String, Any?> = linkedMapOf(
    "frames" to c.frames,
    "accepted" to c.accepted,
    "queue_full" to c.queueFull,
    "refused" to c.refused,
  )

  private fun receive(r: ReceiveOutcome): Map<String, Any?> = linkedMapOf(
    "first_offer_ms" to r.firstOfferMs,
    "end_ms" to r.endMs,
    "offer_name" to r.offerName,
    "file_size" to r.fileSize,
    "verified_bytes" to r.verifiedBytes,
    "result" to r.resultStatus,
    "sha256" to r.sha256,
    "sha_equal" to r.shaEqual,
    "kib_per_s" to r.kibPerSecond,
  )

  /**
   * The receptions of a summary as the go rule reads them: the live one of a receive run, and the one at the original
   * timing of a replay (the other paces are diagnostics); none when the run has no sender or distance
   */
  fun attempts(summaryJson: String): List<Attempt> {
    TODO("written in the next commit")
  }

  /** The go rule as the probe logs it */
  fun verdict(v: Verdict): String = TODO("written in the next commit")
}
