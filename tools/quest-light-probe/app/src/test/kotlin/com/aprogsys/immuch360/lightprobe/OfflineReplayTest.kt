package com.aprogsys.immuch360.lightprobe

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.nio.ByteBuffer

/**
 * The replay of saved frames at its three paces, through a fake receiver and a fake clock: every frame offered again
 * when the queue is full, every second frame, every frame at its original time with a refused one lost
 */
class OfflineReplayTest {
  @get:Rule val folder = TemporaryFolder()

  private val width = 4
  private val height = 3
  private val gap = 16_666_667L

  /** The clock moves only when the replay sleeps */
  private class FakeClock : Clock {
    var now = 0L
    val sleeps = mutableListOf<Long>()

    override fun nowNs() = now

    override fun sleepNs(ns: Long) {
      sleeps.add(ns)
      now += ns
    }
  }

  /** Answers QUEUE_FULL for the frames of [fullOnce] the first time each is offered, [refuse] for the frames of refused */
  private class FakeSink(val clock: FakeClock, val fullOnce: Set<Long> = emptySet(), val refused: Set<Long> = emptySet()) : FrameSink {
    val seen = mutableListOf<Long>()
    val bytes = mutableListOf<ByteArray>()
    val times = mutableListOf<Long>()
    val atClock = mutableListOf<Long>()
    private val wasFull = mutableSetOf<Long>()

    override fun submit(plane: ByteBuffer, width: Int, height: Int, rowStride: Int, timestampNs: Long, frameNumber: Long): Int {
      seen.add(frameNumber)
      if (frameNumber in fullOnce && wasFull.add(frameNumber)) return FrameSink.QUEUE_FULL
      if (frameNumber in refused) return -2
      val b = ByteArray(width * height)
      plane.duplicate().get(b)
      bytes.add(b)
      times.add(timestampNs)
      atClock.add(clock.now)
      return FrameSink.OK
    }
  }

  private fun source(count: Int): FrameFile.Reader {
    val dir = folder.newFolder()
    val w = FrameFile.Writer(dir, width, height, width)
    for (i in 0 until count) {
      val plane = ByteBuffer.wrap(ByteArray(width * height) { (i * 10 + it).toByte() })
      w.add(plane, width, SavedFrame(5_000_000_000L + i * gap))
    }
    w.close()
    return FrameFile.Reader(dir)
  }

  @Test
  fun `the plan of each pace`() {
    val ts = listOf(100L, 200L, 350L, 400L, 600L)
    assertEquals(List(5) { ReplayStep(it, 0, true) }, ReplayPlan.steps(ts, Pace.EVERY_FRAME))
    assertEquals(listOf(0, 2, 4).map { ReplayStep(it, 0, true) }, ReplayPlan.steps(ts, Pace.EVERY_SECOND_FRAME))
    assertEquals(
      listOf(ReplayStep(0, 0, false), ReplayStep(1, 100, false), ReplayStep(2, 250, false), ReplayStep(3, 300, false), ReplayStep(4, 500, false)),
      ReplayPlan.steps(ts, Pace.ORIGINAL_TIMING),
    )
    assertEquals(emptyList<ReplayStep>(), ReplayPlan.steps(emptyList(), Pace.ORIGINAL_TIMING))
  }

  @Test
  fun `every frame, the saved bytes and timestamps, a frame the queue refused offered again`() {
    val src = source(6)
    val clock = FakeClock()
    val sink = FakeSink(clock, fullOnce = setOf(3L))
    val counts = OfflineReplay(src, sink, clock).run(Pace.EVERY_FRAME)
    assertEquals(ReplayCounts(Pace.EVERY_FRAME, frames = 6, submitted = 7, accepted = 6, queueFull = 1, refused = 0, lost = 0), counts)
    assertEquals(listOf(0L, 1L, 2L, 3L, 3L, 4L, 5L), sink.seen)
    assertEquals(src.timestampsNs, sink.times)
    for (i in 0 until 6) assertArrayEquals(ByteArray(width * height) { (i * 10 + it).toByte() }, sink.bytes[i])
    assertEquals(listOf(OfflineReplay.RETRY_NS), clock.sleeps)
  }

  @Test
  fun `every second frame, at its original timestamps`() {
    val src = source(7)
    val clock = FakeClock()
    val sink = FakeSink(clock)
    val counts = OfflineReplay(src, sink, clock).run(Pace.EVERY_SECOND_FRAME)
    assertEquals(4, counts.frames)
    assertEquals(4, counts.accepted)
    assertEquals(listOf(0L, 2L, 4L, 6L), sink.seen)
    assertEquals(listOf(0, 2, 4, 6).map { src.timestampsNs[it] }, sink.times)
  }

  @Test
  fun `the original timing: each frame at its time from the first, one the queue refused is lost`() {
    val src = source(5)
    val clock = FakeClock()
    val sink = FakeSink(clock, fullOnce = setOf(2L))
    val counts = OfflineReplay(src, sink, clock).run(Pace.ORIGINAL_TIMING)
    assertEquals(ReplayCounts(Pace.ORIGINAL_TIMING, frames = 5, submitted = 5, accepted = 4, queueFull = 1, refused = 0, lost = 1), counts)
    assertEquals(listOf(0L, 1L, 2L, 3L, 4L), sink.seen)
    assertEquals(listOf(0L, gap, 3 * gap, 4 * gap), sink.atClock)
  }

  @Test
  fun `a frame the receiver refuses is counted and the replay goes on`() {
    val src = source(4)
    val clock = FakeClock()
    val counts = OfflineReplay(src, FakeSink(clock, refused = setOf(1L)), clock).run(Pace.EVERY_FRAME)
    assertEquals(1, counts.refused)
    assertEquals(3, counts.accepted)
  }

  @Test
  fun `a queue that stays full loses the frame after the retries, a stop ends the replay`() {
    val src = source(3)
    val clock = FakeClock()
    val full = object : FrameSink {
      override fun submit(plane: ByteBuffer, width: Int, height: Int, rowStride: Int, timestampNs: Long, frameNumber: Long) = FrameSink.QUEUE_FULL
    }
    val counts = OfflineReplay(src, full, clock).run(Pace.EVERY_FRAME, maxRetries = 3)
    assertEquals(3, counts.lost)
    assertEquals(12, counts.submitted)
    val replay = OfflineReplay(src, FakeSink(clock), clock)
    replay.stopped = true
    assertEquals(0, replay.run(Pace.EVERY_FRAME).submitted)
    assertTrue(clock.sleeps.all { it == OfflineReplay.RETRY_NS })
  }
}
