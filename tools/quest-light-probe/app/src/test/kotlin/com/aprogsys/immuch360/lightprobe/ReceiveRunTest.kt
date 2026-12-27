package com.aprogsys.immuch360.lightprobe

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * One reception as the probe drives it, on a fake library: the first offer confirmed at once and only once, the
 * reception finalized when the library says complete or when the time is up, the time to the first offer and to the
 * end, the rate, and the SHA-256 compared with the original's
 */
class ReceiveRunTest {
  private val id = ByteArray(32) { 1 }
  private val sha = ByteArray(32) { 7 }
  private val size = 300L * 1024

  /** The library seen from the probe: an offer from [offerAtMs], complete at [completeAtMs] */
  private inner class FakeReceiver(
    val offerAtMs: Long? = 1_000,
    val completeAtMs: Long? = 11_000,
    val result: RxCompletion? = RxCompletion(RxCompletion.RESULT_PASS, size, sha),
  ) : Receiver {
    var now = 0L
    val confirmed = mutableListOf<ByteArray>()
    var completions = 0

    override fun pendingOffer(): RxOffer? =
      if (offerAtMs != null && now >= offerAtMs && confirmed.isEmpty()) RxOffer(id, sha, size, 2, "IMG_0042.jpg") else null

    override fun confirm(sessionId: ByteArray): Int {
      confirmed.add(sessionId)
      return 0
    }

    override fun progress(): RxProgress {
      val complete = completeAtMs != null && now >= completeAtMs
      val verified = if (confirmed.isEmpty()) 0L else if (complete) size else minOf(size, (now - offerAtMs!!) * 20)
      return RxProgress(if (complete) RxProgress.STATE_COMPLETE else RxProgress.STATE_RECEIVING, 1, 2, 0, size, verified, 0, 0, 0)
    }

    override fun snapshotJson(): String? = null

    override fun complete(): RxCompletion? {
      completions++
      return result
    }
  }

  private fun drive(r: FakeReceiver, run: ReceiveRun, untilMs: Long): Long {
    var t = 0L
    while (t <= untilMs) {
      r.now = t
      if (run.poll(t)) return t
      t += 200
    }
    return t
  }

  @Test
  fun `the first offer confirmed once, finalized when complete, its times and rate`() {
    val r = FakeReceiver()
    val run = ReceiveRun(r)
    val end = drive(r, run, 60_000)
    assertEquals(11_000L, end)
    assertTrue(run.done)
    assertEquals(1, r.confirmed.size)
    assertArrayEquals(id, r.confirmed[0])
    assertEquals(1, r.completions)
    val o = run.finish(end)
    assertEquals(1, r.completions)
    assertEquals(1_000L, o.firstOfferMs)
    assertEquals(11_000L, o.endMs)
    assertEquals("IMG_0042.jpg", o.offerName)
    assertEquals(size, o.fileSize)
    assertEquals(size, o.verifiedBytes)
    assertEquals(RxCompletion.RESULT_PASS, o.resultStatus)
    assertEquals("07".repeat(32), o.sha256)
    assertEquals(true, o.shaEqual)
    // 300 KiB in the 10 s from the consent to the end
    assertEquals(30.0, o.kibPerSecond!!, 1e-9)
  }

  @Test
  fun `the SHA-256 compared with the original's when it is given`() {
    val equal = ReceiveRun(FakeReceiver().also { it.now = 20_000 }, expectedSha256 = sha.copyOf())
    val other = ReceiveRun(FakeReceiver().also { it.now = 20_000 }, expectedSha256 = ByteArray(32) { 9 })
    equal.poll(20_000)
    other.poll(20_000)
    assertEquals(true, equal.finish(20_000).shaEqual)
    assertEquals(false, other.finish(20_000).shaEqual)
  }

  @Test
  fun `the time is up before the end, finalized once, what was checked so far, not rebuilt`() {
    val r = FakeReceiver(completeAtMs = null, result = RxCompletion(3, 0, ByteArray(32)))
    val run = ReceiveRun(r)
    drive(r, run, 5_000)
    assertFalse(run.done)
    val o = run.finish(5_200)
    assertEquals(1, r.completions)
    assertEquals(1_000L, o.firstOfferMs)
    assertNull(o.endMs)
    assertEquals(4_000L * 20, o.verifiedBytes)
    assertEquals(3, o.resultStatus)
    assertNull(o.sha256)
    assertEquals(false, o.shaEqual)
    assertEquals(4_000L * 20 / 1024.0 / 4.2, o.kibPerSecond!!, 1e-9)
    run.finish(6_000)
    assertEquals(1, r.completions)
  }

  @Test
  fun `nothing offered, no offer time, no rate, the finalization says nothing received`() {
    val r = FakeReceiver(offerAtMs = null, completeAtMs = null, result = RxCompletion(RxCompletion.RESULT_NOTHING_RECEIVED, 0, ByteArray(32)))
    val run = ReceiveRun(r)
    drive(r, run, 3_000)
    val o = run.finish(3_000)
    assertNull(o.firstOfferMs)
    assertNull(o.kibPerSecond)
    assertEquals(0L, o.verifiedBytes)
    assertEquals(RxCompletion.RESULT_NOTHING_RECEIVED, o.resultStatus)
    assertTrue(r.confirmed.isEmpty())
  }

  @Test
  fun `a finalization that could not run gives no result and no verdict on the SHA-256`() {
    val r = FakeReceiver(completeAtMs = null, result = null)
    val run = ReceiveRun(r)
    drive(r, run, 2_000)
    val o = run.finish(2_000)
    assertNull(o.resultStatus)
    assertNull(o.shaEqual)
  }

  @Test
  fun `SHA-256 in hexadecimal, both ways`() {
    assertEquals("00ff10", ReceiveRun.hex(byteArrayOf(0, -1, 16)))
    assertArrayEquals(sha, ReceiveRun.unhex("07".repeat(32)))
    assertArrayEquals(sha, ReceiveRun.unhex(" " + "07".repeat(32).uppercase() + " "))
    assertNull(ReceiveRun.unhex("07".repeat(31)))
    assertNull(ReceiveRun.unhex("zz".repeat(32)))
  }
}
