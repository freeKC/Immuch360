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
  fun `without a lock asked, no lock verdict`() {
    assertNull(FrameStats.of(frames(10) { 10_000_000L }).lockHeld)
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
