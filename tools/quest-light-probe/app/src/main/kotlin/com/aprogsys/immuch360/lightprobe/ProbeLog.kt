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

  fun line(s: SecondLine): String = Json.write(
    linkedMapOf(
      "format" to FORMAT,
      "kind" to "second",
      "run" to s.run,
      "mode" to s.mode.label,
      "t" to s.t,
      "frames" to s.counts.frames,
      "accepted" to s.counts.accepted,
      "queue_full" to s.counts.queueFull,
      "refused" to s.counts.refused,
      "fps_1s" to s.fps1s,
      "exposure_ns" to s.exposureNs,
      "iso" to s.iso,
      "focused" to s.focused,
      "resumed" to s.resumed,
      "cpu_ms" to s.cpuMs,
      "thermal" to s.thermal,
      "events" to s.events,
      "snapshot" to s.snapshot?.toMap(),
    ),
  )

  fun summary(s: RunSummary): String = Json.write(
    linkedMapOf(
      "format" to FORMAT,
      "kind" to "summary",
      "run" to s.run,
      "mode" to s.mode.label,
      "variant" to s.variant,
      "camera_id" to s.cameraId,
      "chosen_by" to s.chosenBy,
      "entry" to s.entry?.let(::entry),
      "template" to s.template?.name,
      "sender" to s.sender?.label,
      "distance_m" to s.distanceM,
      "largest_size" to s.largestSize,
      "started_at_ms" to s.startedAtMs,
      "seconds" to s.seconds,
      "frames" to s.frames?.let(::frames),
      "counts" to s.counts?.let(::counts),
      "receive" to s.receive?.let(::receive),
      "replays" to s.replays.map { r ->
        linkedMapOf(
          "pace" to r.counts.pace.label,
          "frames" to r.counts.frames,
          "submitted" to r.counts.submitted,
          "accepted" to r.counts.accepted,
          "queue_full" to r.counts.queueFull,
          "refused" to r.counts.refused,
          "lost" to r.counts.lost,
          "receive" to r.receive?.let(::receive),
        )
      },
      "cpu_ms" to s.cpuMs,
      "thermal_max" to s.thermalMax,
      "events" to s.events.map { linkedMapOf("t_ms" to it.tMs, "what" to it.what) },
      "error" to s.error,
    ),
  ) + "\n"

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
    "exposure_ns_after_lock" to spread(f.exposureAfterLockNs),
    "ae_states_after_lock" to f.aeStatesAfterLock,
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
    val s = Json.parseObject(summaryJson)
    if (s.str("kind") != "summary") return emptyList()
    val sender = s.str("sender")?.let { Sender.parse(it) } ?: return emptyList()
    val distance = s.double("distance_m") ?: return emptyList()
    val largest = s.bool("largest_size") ?: false
    val list = mutableListOf<Attempt>()
    fun add(r: Map<String, Any?>?, live: Boolean) {
      r ?: return
      val end = r.long("end_ms")
      list.add(
        Attempt(
          sender = sender,
          distanceM = distance,
          largestSize = largest,
          fileBytes = r.long("file_size") ?: 0,
          verifiedBytes = r.long("verified_bytes") ?: 0,
          rebuilt = r.long("result") == RxCompletion.RESULT_PASS.toLong() && r.bool("sha_equal") == true,
          secondsToEnd = end?.let { it / 1000.0 },
          kibPerSecond = r.double("kib_per_s"),
          live = live,
        ),
      )
    }
    if (s.str("mode") == Mode.RECEIVE.label) add(s.obj("receive"), live = true)
    s.list("replays")?.forEach {
      @Suppress("UNCHECKED_CAST")
      val r = it as? Map<String, Any?> ?: return@forEach
      if (r.str("pace") == Pace.ORIGINAL_TIMING.label) add(r.obj("receive"), live = false)
    }
    return list
  }

  /**
   * The line that ends every run, whatever its mode and even when it failed: [folder] is the run's folder (the name
   * asked, or name-2 and so on when that one exists; null when the run failed before it had one), so that the measure
   * script waits for the end of the run it started and finds its files
   */
  fun end(asked: String, folder: String?, mode: Mode, error: String?): String = Json.write(
    linkedMapOf(
      "format" to FORMAT,
      "kind" to "end",
      "run" to folder,
      "asked" to asked,
      "mode" to mode.label,
      "error" to error,
    ),
  )

  /** The go rule as the probe logs it */
  fun verdict(v: Verdict): String = Json.write(
    linkedMapOf(
      "format" to FORMAT,
      "kind" to "verdict",
      "decision" to v.decision.name,
      "rate_class" to v.rateClass?.name,
      "best_kib_per_s" to v.bestKibPerSecond,
      "tv" to v.tv.name,
      "reasons" to v.reasons,
    ),
  )
}
