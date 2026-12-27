package com.aprogsys.immuch360.lightprobe

import java.nio.ByteBuffer

/** The paces of a replay of saved frames */
enum class Pace(val label: String) {
  /** Every frame, as fast as the receiver takes them: a frame its queue refuses is offered again 5 ms later */
  EVERY_FRAME("every_frame"),

  /** Every second frame (a camera at half the rate), offered again like EVERY_FRAME */
  EVERY_SECOND_FRAME("every_second_frame"),

  /** Every frame at its original time from the first one, a frame the queue refuses lost, as from the camera */
  ORIGINAL_TIMING("original_timing"),
}

/** One frame of a replay: its index in the saved run, when it is due from the start, and whether a refusal retries */
data class ReplayStep(val index: Int, val dueNs: Long, val retryWhenFull: Boolean)

object ReplayPlan {
  fun steps(timestampsNs: List<Long>, pace: Pace): List<ReplayStep> {
    TODO("written in the next commit")
  }
}

/** The time of a replay; the system's on the headset, a fake one in the tests */
interface Clock {
  fun nowNs(): Long

  fun sleepNs(ns: Long)

  companion object {
    val SYSTEM = object : Clock {
      override fun nowNs() = System.nanoTime()

      override fun sleepNs(ns: Long) {
        if (ns > 0) Thread.sleep(ns / 1_000_000, (ns % 1_000_000).toInt())
      }
    }
  }
}

/** Saved frames a replay reads: their size, their original timestamps, and one frame loaded into a direct buffer */
interface FrameSource {
  val width: Int
  val height: Int
  val timestampsNs: List<Long>

  /** Frame [index] into [into] (cleared, filled with width x height bytes, flipped) */
  fun load(index: Int, into: ByteBuffer)
}

data class ReplayCounts(
  val pace: Pace,
  val frames: Int,
  val submitted: Int,
  val accepted: Int,
  val queueFull: Int,
  val refused: Int,
  val lost: Int,
)

/** A saved run handed to [sink] again at a [Pace], with the original timestamps and frame numbers */
class OfflineReplay(private val source: FrameSource, private val sink: FrameSink, private val clock: Clock = Clock.SYSTEM) {
  /** Stops the replay at its next frame */
  @Volatile var stopped = false

  fun run(pace: Pace, maxRetries: Int = 2_000): ReplayCounts {
    TODO("written in the next commit")
  }

  companion object {
    const val RETRY_NS = 5_000_000L
  }
}
