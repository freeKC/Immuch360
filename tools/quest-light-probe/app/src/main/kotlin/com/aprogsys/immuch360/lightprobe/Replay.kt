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
    if (timestampsNs.isEmpty()) return emptyList()
    val first = timestampsNs.first()
    return when (pace) {
      Pace.EVERY_FRAME -> timestampsNs.indices.map { ReplayStep(it, 0, true) }
      Pace.EVERY_SECOND_FRAME -> timestampsNs.indices.filter { it % 2 == 0 }.map { ReplayStep(it, 0, true) }
      Pace.ORIGINAL_TIMING -> timestampsNs.indices.map {
        ReplayStep(it, (timestampsNs[it] - first).coerceAtLeast(0), false)
      }
    }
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
class OfflineReplay(
  private val source: FrameSource,
  private val sink: FrameSink,
  private val clock: Clock = Clock.SYSTEM,
) {
  /** Stops the replay at its next frame */
  @Volatile var stopped = false

  fun run(pace: Pace, maxRetries: Int = 2_000): ReplayCounts {
    val steps = ReplayPlan.steps(source.timestampsNs, pace)
    val buffer = ByteBuffer.allocateDirect(source.width * source.height)
    var submitted = 0
    var accepted = 0
    var queueFull = 0
    var refused = 0
    var lost = 0
    val start = clock.nowNs()
    for (step in steps) {
      if (stopped) break
      val wait = start + step.dueNs - clock.nowNs()
      if (wait > 0) clock.sleepNs(wait)
      source.load(step.index, buffer)
      var tries = 0
      while (true) {
        buffer.rewind()
        val status = sink.submit(
          buffer, source.width, source.height, source.width, source.timestampsNs[step.index], step.index.toLong(),
        )
        submitted++
        when {
          status >= 0 -> {
            accepted++
            break
          }
          status == FrameSink.QUEUE_FULL -> {
            queueFull++
            if (!step.retryWhenFull || ++tries > maxRetries) {
              lost++
              break
            }
            clock.sleepNs(RETRY_NS)
          }
          else -> {
            refused++
            break
          }
        }
      }
    }
    return ReplayCounts(pace, steps.size, submitted, accepted, queueFull, refused, lost)
  }

  companion object {
    const val RETRY_NS = 5_000_000L
  }
}
