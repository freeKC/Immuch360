package com.aprogsys.immuch360.lightprobe

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.ByteBuffer

/**
 * VORQALUX's receiving library itself, on the JVM: libvorqalux_rx.so of the Linux desktop build 43 (the same pin as the
 * arm64 one the APK carries, its JNI functions the same), loaded from the folder of the system property
 * probe.rx.linux.dir (the CI's workflow takes it out of the published .deb, scripts/fetch_rx_library.py). It shows that
 * RxReceiver calls RxNative as the library expects, that the snapshot parser reads the library's own snapshot, and
 * that a replay of saved frames goes through a real receiver. Frames of a sender are not available here: what the
 * library decodes from the headset's frames is for the headset. Skipped without the library, unless probe.rx.required
 * is 1 (the CI), where a missing library fails.
 */
class RealLibraryTest {
  @get:Rule val folder = TemporaryFolder()

  @Before
  fun library() {
    val dir = System.getProperty("probe.rx.linux.dir").orEmpty()
    val required = System.getProperty("probe.rx.required") == "1"
    if (dir.isEmpty() || !File(dir, "libvorqalux_rx.so").isFile) {
      check(!required) { "probe.rx.required is 1 but there is no libvorqalux_rx.so in '$dir'" }
      assumeTrue("no libvorqalux_rx.so for the JVM: probe.rx.linux.dir is '$dir'", false)
    }
    val loaded = RxReceiver.load(File(dir))
    assertTrue("the library loads and has ABI 3: ${loaded.exceptionOrNull()}", loaded.isSuccess)
  }

  private fun blank(width: Int, height: Int, value: Int): ByteBuffer {
    val b = ByteBuffer.allocateDirect(width * height)
    while (b.hasRemaining()) b.put(value.toByte())
    b.flip()
    return b
  }

  @Test
  fun `the library's identity and ABI`() {
    val abi = RxReceiver.abiVersion()
    assertEquals(3, abi shr 16)
    val info = RxReceiver.engineInfoJson()
    assertNotNull(info)
    println("engine info: $info")
    Json.parseObject(info!!)
  }

  @Test
  fun `a receiver takes camera frames with no sender in them, searching, nothing offered, its snapshot parsed`() {
    RxReceiver.open(folder.newFolder("store")).use { rx ->
      var accepted = 0
      for (i in 0 until 30) {
        val status = rx.submit(blank(640, 480, 40 + i), 640, 480, 640, 1_000_000_000L + i * 16_666_667L, i.toLong())
        if (status >= 0) accepted++
        Thread.sleep(5)
      }
      assertTrue("frames accepted: $accepted", accepted > 0)
      Thread.sleep(500)
      val raw = rx.snapshotJson()
      assertNotNull(raw)
      // The whole snapshot once, for the notes: which sections the FF1 session has at the pin
      println("snapshot keys: ${Json.parseObject(raw!!).keys}")
      println("snapshot: $raw")
      val d = SnapshotDigest.parse(raw)
      assertEquals("SEARCHING", d.state)
      assertEquals(30L, d.framesSubmitted)
      assertTrue("frames processed ${d.framesProcessed}", (d.framesProcessed ?: -1) >= 0)
      assertEquals(0L, d.framesLocked)
      assertEquals(0L, d.framesWithBanner)
      assertEquals(0L, d.statesDecoded)
      assertNull(d.verifiedBytes)
      assertNull(d.offerName)
      // The FF1 session's snapshot has no screen geometry at the pin
      assertNull(d.macroCellPx)
      assertNull(d.quad)
      assertEquals(null, rx.pendingOffer())
      val progress = rx.progress()
      assertNotNull(progress)
      assertEquals(0L, progress!!.verifiedBytes)
      println("progress: $progress")
    }
  }

  @Test
  fun `a reception driven by ReceiveRun on a real receiver ends with nothing received`() {
    RxReceiver.open(folder.newFolder("store")).use { rx ->
      val run = ReceiveRun(rx)
      for (i in 0 until 20) {
        rx.submit(blank(320, 240, 128), 320, 240, 320, i * 16_666_667L, i.toLong())
        run.poll(i * 200L)
      }
      val o = run.finish(4_000)
      println("outcome: $o")
      assertEquals(null, o.firstOfferMs)
      assertEquals(0L, o.verifiedBytes)
      assertTrue("result ${o.resultStatus}", o.resultStatus == null || o.resultStatus != RxCompletion.RESULT_PASS)
    }
  }

  @Test
  fun `saved frames replayed through a real receiver at each pace`() {
    val dir = folder.newFolder("frames")
    val w = FrameFile.Writer(dir, 320, 240, 336)
    val plane = ByteBuffer.allocateDirect(336 * 240)
    for (i in 0 until 24) {
      plane.clear()
      while (plane.hasRemaining()) plane.put((i * 7).toByte())
      plane.flip()
      w.add(plane, 336, SavedFrame(2_000_000_000L + i * 16_666_667L))
    }
    w.close()
    val source = FrameFile.Reader(dir)
    for (pace in Pace.entries) {
      RxReceiver.open(folder.newFolder("store-${pace.label}")).use { rx ->
        val counts = OfflineReplay(source, rx).run(pace)
        println("replay $pace: $counts")
        assertEquals(if (pace == Pace.EVERY_SECOND_FRAME) 12 else 24, counts.frames)
        assertEquals(0, counts.refused)
        assertTrue(counts.accepted + counts.lost == counts.frames)
        assertTrue(counts.accepted > 0)
      }
    }
  }

  @Test
  fun `a second receiver on the same store is refused while the first is open, with the library's reason`() {
    val store = folder.newFolder("store")
    RxReceiver.open(store).use {
      val e = runCatching { RxReceiver.open(store) }.exceptionOrNull()
      assertNotNull(e)
      println("second open: ${e!!.message}")
    }
  }
}
