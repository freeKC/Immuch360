package com.aprogsys.immuch360.lightprobe

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The go rule of stage 0, stated before any measure, on made up receptions */
class ProbeVerdictTest {
  private val kib = 1024L

  private fun a(
    sender: Sender,
    distance: Double,
    bytes: Long,
    seconds: Double?,
    rebuilt: Boolean = true,
    rate: Double? = seconds?.let { bytes / 1024.0 / it },
    largest: Boolean = true,
    verified: Long = if (rebuilt) bytes else 0,
    live: Boolean = true,
  ) = Attempt(sender, distance, largest, bytes, verified, rebuilt, seconds, rate, live)

  @Test
  fun `GO: 256 KiB from the TV at 1,3 m in 100 s, a slow rate class under 20 KiB per s`() {
    val v = ProbeVerdict.of(listOf(a(Sender.TV, 1.3, 256 * kib, 100.0)))
    assertEquals(Decision.GO, v.decision)
    assertEquals(RateClass.SETTINGS_AND_SMALL_FILES, v.rateClass)
    assertEquals(2.56, v.bestKibPerSecond!!, 1e-9)
    assertEquals(TvLine.RECEIVES, v.tv)
  }

  @Test
  fun `GO with the file class: the computer at 40 cm at 25 KiB per s`() {
    val v = ProbeVerdict.of(listOf(a(Sender.COMPUTER, 0.40, 256 * kib, 256 / 25.0), a(Sender.TV, 2.0, 0, null, rebuilt = false)))
    assertEquals(Decision.GO, v.decision)
    assertEquals(RateClass.FILES, v.rateClass)
    assertEquals(25.0, v.bestKibPerSecond!!, 1e-9)
    assertEquals(TvLine.NOT_MEASURED, v.tv)
  }

  @Test
  fun `the 200 to 500 KB photo counts as the 256 KiB file when it is as large`() {
    assertEquals(Decision.GO, ProbeVerdict.of(listOf(a(Sender.TV, 1.6, 340 * kib, 90.0))).decision)
    // 200 KB is under 256 KiB: not the GO file
    assertTrue(ProbeVerdict.of(listOf(a(Sender.TV, 1.6, 200_000, 90.0))).decision != Decision.GO)
  }

  @Test
  fun `not GO: over 120 s, the TV closer than its whole frame, the computer under 40 cm, a phone`() {
    assertEquals(Decision.UNDECIDED, ProbeVerdict.of(listOf(a(Sender.TV, 1.3, 256 * kib, 121.0))).decision)
    assertEquals(Decision.UNDECIDED, ProbeVerdict.of(listOf(a(Sender.TV, 1.0, 256 * kib, 60.0))).decision)
    assertEquals(Decision.UNDECIDED, ProbeVerdict.of(listOf(a(Sender.COMPUTER, 0.35, 256 * kib, 60.0))).decision)
    assertEquals(Decision.UNDECIDED, ProbeVerdict.of(listOf(a(Sender.PHONE, 0.25, 256 * kib, 30.0))).decision)
    assertEquals(Decision.UNDECIDED, ProbeVerdict.of(listOf(a(Sender.TV, 1.3, 256 * kib, null))).decision)
  }

  @Test
  fun `SETTINGS_ONLY: only the 1 KB file, in 30 s at most, from the TV or the computer`() {
    val v = ProbeVerdict.of(listOf(a(Sender.TV, 1.3, 877, 12.0), a(Sender.TV, 1.3, 256 * kib, 120.0, rebuilt = false, verified = 40_000)))
    assertEquals(Decision.SETTINGS_ONLY, v.decision)
    assertEquals(RateClass.SETTINGS_AND_SMALL_FILES, v.rateClass)
    assertEquals(Decision.SETTINGS_ONLY, ProbeVerdict.of(listOf(a(Sender.COMPUTER, 0.6, 1024, 30.0))).decision)
  }

  @Test
  fun `not SETTINGS_ONLY: the small file in over 30 s, or from a phone`() {
    assertEquals(Decision.UNDECIDED, ProbeVerdict.of(listOf(a(Sender.TV, 1.3, 877, 31.0))).decision)
    assertEquals(Decision.UNDECIDED, ProbeVerdict.of(listOf(a(Sender.PHONE, 0.2, 877, 5.0))).decision)
  }

  @Test
  fun `NO_GO: nothing rebuilt anywhere, live or in replay`() {
    val v = ProbeVerdict.of(
      listOf(
        a(Sender.TV, 1.3, 256 * kib, 120.0, rebuilt = false),
        a(Sender.COMPUTER, 0.4, 1024, 30.0, rebuilt = false, verified = 512),
        a(Sender.TV, 1.3, 877, 30.0, rebuilt = false, live = false),
      ),
    )
    assertEquals(Decision.NO_GO, v.decision)
    assertNull(v.rateClass)
    assertEquals(ProbeVerdict.of(emptyList()).decision, Decision.NO_GO)
  }

  @Test
  fun `a reception rebuilt in a replay only still decides, and says so`() {
    val v = ProbeVerdict.of(listOf(a(Sender.TV, 1.3, 256 * kib, 100.0, live = false)))
    assertEquals(Decision.GO, v.decision)
    assertEquals(listOf("rebuilt in a replay only"), v.reasons)
  }

  @Test
  fun `the TV line: nothing at all at 1,15 to 1,3 m at the largest size is a no go for the TV`() {
    assertEquals(TvLine.NO_GO, ProbeVerdict.tvLine(listOf(a(Sender.TV, 1.15, 256 * kib, 120.0, rebuilt = false))))
    assertEquals(TvLine.NO_GO, ProbeVerdict.tvLine(listOf(a(Sender.TV, 1.3, 877, 30.0, rebuilt = false))))
    assertEquals(TvLine.RECEIVES, ProbeVerdict.tvLine(listOf(a(Sender.TV, 1.2, 256 * kib, 120.0, rebuilt = false, verified = 1))))
    // A smaller size, a farther distance or another sender says nothing of it
    assertEquals(TvLine.NOT_MEASURED, ProbeVerdict.tvLine(listOf(a(Sender.TV, 1.3, 256 * kib, 120.0, rebuilt = false, largest = false))))
    assertEquals(TvLine.NOT_MEASURED, ProbeVerdict.tvLine(listOf(a(Sender.TV, 2.0, 256 * kib, 120.0, rebuilt = false))))
    assertEquals(TvLine.NOT_MEASURED, ProbeVerdict.tvLine(listOf(a(Sender.COMPUTER, 1.3, 256 * kib, 120.0, rebuilt = false))))
    // The TV's no go stands beside the computer's GO
    val v = ProbeVerdict.of(listOf(a(Sender.TV, 1.3, 256 * kib, 120.0, rebuilt = false), a(Sender.COMPUTER, 0.5, 256 * kib, 60.0)))
    assertEquals(Decision.GO, v.decision)
    assertEquals(TvLine.NO_GO, v.tv)
  }
}
