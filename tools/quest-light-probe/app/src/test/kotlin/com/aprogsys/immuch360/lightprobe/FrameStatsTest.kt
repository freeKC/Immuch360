package com.aprogsys.immuch360.lightprobe

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The statistics of a run's frames: the real rate, the skipped frames, the exposure and whether a lock held */
class FrameStatsTest {
  private val gap60 = 16_666_667L

  private fun frames(n: Int, gap: Long = gap60, start: Long = 1_000_000_000L, exposure: (Int) -> Long? = { null }) =
    (0 until n).map { FrameRecord(start + it * gap, exposureNs = exposure(it)) }

  @Test
  fun `a clean 60 frames a second, no skip`() {
    val s = FrameStats.of(frames(121))
    assertEquals(121, s.frames)
    assertEquals(60.0, s.fps!!, 0.01)
    assertEquals(gap60, s.medianGapNs)
    assertEquals(0, s.skips)
    assertEquals(gap60, s.longestGapNs)
  }

  @Test
  fun `two frames skipped show as two gaps over 1,5 times the median, whatever the order of the records`() {
    val list = frames(120).filterIndexed { i, _ -> i != 30 && i != 90 }
    val s = FrameStats.of(list.shuffled(java.util.Random(7)))
    assertEquals(2, s.skips)
    assertEquals(gap60 * 2, s.longestGapNs)
    assertEquals(118, s.frames)
    // 117 gaps over 119 frame times: what the app gets, not what the camera promised
    assertEquals(117 * 1e9 / (119 * gap60), s.fps!!, 0.001)
  }

  @Test
  fun `the 59,3 frames a second of Meta's report, a skip about every 1,5 s`() {
    val list = frames(600).filterIndexed { i, _ -> i % 90 != 89 }
    val s = FrameStats.of(list)
    assertEquals(6, s.skips)
    assertTrue(s.fps!! in 59.0..59.6)
  }

  @Test
  fun `exposure, ISO and frame duration as min, median and max`() {
    val list = listOf(
      FrameRecord(0, exposureNs = 8_000_000, iso = 400, frameDurationNs = gap60),
      FrameRecord(gap60, exposureNs = 16_000_000, iso = 100, frameDurationNs = gap60),
      FrameRecord(2 * gap60, exposureNs = 12_000_000, iso = 200, frameDurationNs = gap60 * 2),
      FrameRecord(3 * gap60, exposureNs = null, iso = null),
    )
    val s = FrameStats.of(list)
    assertEquals(Spread(8_000_000, 12_000_000, 16_000_000), s.exposureNs)
    assertEquals(Spread(100, 200, 400), s.iso)
    assertEquals(Spread(gap60, gap60, gap60 * 2), s.frameDurationNs)
  }

  @Test
  fun `no exposure reported, no spread and no lock verdict`() {
    val s = FrameStats.of(frames(10), lockFromNs = 1_000_000_000L)
    assertNull(s.exposureNs)
    assertNull(s.iso)
    assertNull(s.lockHeld)
  }

  @Test
  fun `a lock held, every exposure after it within 2 percent of the first one`() {
    val list = frames(100) { if (it < 50) 20_000_000L + it * 100_000L else if (it % 2 == 0) 10_000_000L else 10_150_000L }
    val s = FrameStats.of(list, lockFromNs = list[50].timestampNs)
    assertEquals(true, s.lockHeld)
  }

  @Test
  fun `a lock not held, the exposure moved after it`() {
    val list = frames(100) { if (it < 70) 10_000_000L else 12_000_000L }
    assertEquals(false, FrameStats.of(list, lockFromNs = list[50].timestampNs).lockHeld)
  }

  @Test
  fun `frames whose AE state is not LOCKED are left out of the lock verdict, the others are read`() {
    val start = 1_000_000_000L
    val list = (0 until 20).map {
      val locked = it >= 12
      FrameRecord(start + it * gap60, exposureNs = if (locked) 9_000_000L else 30_000_000L - it, aeState = if (locked) 3 else 2)
    }
    val s = FrameStats.of(list, lockFromNs = list[10].timestampNs)
    assertEquals(true, s.lockHeld)
    val moved = list.map { if (it.aeState == 3 && it.timestampNs > list[15].timestampNs) it.copy(exposureNs = 11_000_000L) else it }
    assertFalse(FrameStats.of(moved, lockFromNs = list[10].timestampNs).lockHeld!!)
  }

  @Test
  fun `a lock the camera never reports as LOCKED is not held, the exposure moving after it`() {
    // Lock asked at frame 30, the camera says CONVERGED on every frame and its exposure goes from 8 to 27.8 ms
    val list = (0 until 100).map {
      FrameRecord(1_000_000_000L + it * gap60, exposureNs = 8_000_000L + it * 200_000L, aeState = 2)
    }
    val s = FrameStats.of(list, lockFromNs = list[30].timestampNs)
    assertEquals(false, s.lockHeld)
    assertEquals(mapOf(2 to 70), s.aeStatesAfterLock)
    assertEquals(Spread(14_000_000L, 20_800_000L, 27_800_000L), s.exposureAfterLockNs)
    // The whole run's spread still holds the frames before the lock
    assertEquals(Spread(8_000_000L, 17_800_000L, 27_800_000L), s.exposureNs)
  }

  @Test
  fun `a lock the camera never reports as LOCKED is not held, even with a steady exposure or none reported`() {
    val steady = (0 until 40).map { FrameRecord(1_000_000_000L + it * gap60, exposureNs = 9_000_000L, aeState = 2) }
    assertEquals(false, FrameStats.of(steady, lockFromNs = steady[10].timestampNs).lockHeld)
    val noExposure = steady.map { it.copy(exposureNs = null) }
    val s = FrameStats.of(noExposure, lockFromNs = steady[10].timestampNs)
    assertEquals(false, s.lockHeld)
    assertNull(s.exposureAfterLockNs)
    assertEquals(mapOf(2 to 30), s.aeStatesAfterLock)
  }

  @Test
  fun `a lock the camera lets go of after LOCKED is not held`() {
    val list = (0 until 60).map {
      FrameRecord(1_000_000_000L + it * gap60, exposureNs = 9_000_000L, aeState = if (it in 20..39) 3 else 2)
    }
    val s = FrameStats.of(list, lockFromNs = list[15].timestampNs)
    assertEquals(false, s.lockHeld)
    assertEquals(mapOf(2 to 25, 3 to 20), s.aeStatesAfterLock)
  }

  @Test
  fun `the lock tolerance is 2 percent, 1,9 percent holds and 3 percent does not`() {
    fun after(drift: Long) = frames(60) { if (it < 30 || it % 2 == 0) 10_000_000L else 10_000_000L + drift }
    val near = after(190_000L)
    assertEquals(true, FrameStats.of(near, lockFromNs = near[30].timestampNs).lockHeld)
    val far = after(300_000L)
    assertEquals(false, FrameStats.of(far, lockFromNs = far[30].timestampNs).lockHeld)
  }

  @Test
  fun `the AE states counted and the exposure spread from the lock on, by state in order`() {
    val list = (0 until 50).map {
      val state = when {
        it < 20 -> 1
        it < 25 -> 2
        else -> 3
      }
      val exposure = if (it < 25) 20_000_000L - it * 100_000L else 9_000_000L
      FrameRecord(1_000_000_000L + it * gap60, exposureNs = exposure, aeState = state)
    }
    val s = FrameStats.of(list, lockFromNs = list[20].timestampNs)
    assertEquals(true, s.lockHeld)
    assertEquals(listOf(2, 3), s.aeStatesAfterLock!!.keys.toList())
    assertEquals(mapOf(2 to 5, 3 to 25), s.aeStatesAfterLock)
    assertEquals(Spread(9_000_000L, 9_000_000L, 18_000_000L), s.exposureAfterLockNs)
    // A camera that reports no AE state: an empty count, not null, once a lock was asked
    val stateless = frames(10) { 10_000_000L }
    val none = FrameStats.of(stateless, lockFromNs = stateless[5].timestampNs)
    assertEquals(emptyMap<Int, Int>(), none.aeStatesAfterLock)
  }

  @Test
  fun `without a lock asked, no lock verdict`() {
    val s = FrameStats.of(frames(10) { 10_000_000L })
    assertNull(s.lockHeld)
    assertNull(s.aeStatesAfterLock)
    assertNull(s.exposureAfterLockNs)
  }

  @Test
  fun `the mean luminance of the frames that have one`() {
    val list = listOf(FrameRecord(0, meanLuma = 100.0), FrameRecord(gap60, meanLuma = 50.0), FrameRecord(2 * gap60))
    assertEquals(75.0, FrameStats.of(list).meanLuma!!, 1e-9)
  }

  @Test
  fun `no frame or a single one, no rate`() {
    val none = FrameStats.of(emptyList())
    assertEquals(0, none.frames)
    assertNull(none.fps)
    assertNull(none.medianGapNs)
    assertEquals(0, none.skips)
    assertNull(FrameStats.of(frames(1)).fps)
  }
}
