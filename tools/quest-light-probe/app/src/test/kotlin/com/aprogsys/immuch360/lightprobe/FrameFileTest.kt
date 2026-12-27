package com.aprogsys.immuch360.lightprobe

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.ByteBuffer

/** The saved frames: rows without their padding, the index with the timestamps and exposures, read back whole */
class FrameFileTest {
  @get:Rule val folder = TemporaryFolder()

  private val width = 6
  private val height = 4
  private val stride = 8

  /** A camera plane of [stride] bytes a row: the luminance then two padding bytes of 0xEE */
  private fun plane(seed: Int, offset: Int = 0): ByteBuffer {
    val b = ByteBuffer.allocateDirect(offset + stride * height)
    for (i in 0 until offset) b.put(0x77.toByte())
    for (y in 0 until height) {
      for (x in 0 until stride) b.put(if (x < width) (seed * 31 + y * width + x).toByte() else 0xEE.toByte())
    }
    b.flip()
    b.position(offset)
    return b
  }

  private fun luma(seed: Int) = ByteArray(width * height) { (seed * 31 + it).toByte() }

  private fun save(dir: File, count: Int): FrameFile.Writer {
    val w = FrameFile.Writer(dir, width, height, stride)
    for (i in 0 until count) w.add(plane(i), stride, SavedFrame(1_000L + i * 16_666_667L, if (i % 2 == 0) 8_000_000L else null, 400))
    return w
  }

  @Test
  fun `frames saved without their row padding and read back byte for byte, with their timestamps`() {
    val dir = folder.newFolder("run")
    val w = save(dir, 5)
    assertEquals(5, w.close())
    assertEquals((width * height * 5).toLong(), File(dir, FrameFile.DATA).length())
    val r = FrameFile.Reader(dir)
    assertEquals(width, r.width)
    assertEquals(height, r.height)
    assertEquals(List(5) { 1_000L + it * 16_666_667L }, r.timestampsNs)
    assertEquals(8_000_000L, r.frames[0].exposureNs)
    assertEquals(null, r.frames[1].exposureNs)
    val into = ByteBuffer.allocateDirect(width * height)
    for (i in 0 until 5) {
      r.load(i, into)
      val got = ByteArray(into.remaining()).also { into.get(it) }
      assertArrayEquals(luma(i), got)
    }
  }

  @Test
  fun `a plane read from its position, as the camera's buffer may start further in`() {
    val dir = folder.newFolder("offset")
    val w = FrameFile.Writer(dir, width, height, stride)
    w.add(plane(3, offset = 5), stride, SavedFrame(42))
    w.close()
    val into = ByteBuffer.allocateDirect(width * height)
    FrameFile.Reader(dir).load(0, into)
    assertArrayEquals(luma(3), ByteArray(into.remaining()).also { into.get(it) })
  }

  @Test
  fun `the index names its format, the camera's stride and the frames the saver dropped`() {
    val dir = folder.newFolder("index")
    val w = save(dir, 2)
    w.droppedBySaver = 3
    w.close()
    val index = Json.parseObject(File(dir, FrameFile.INDEX).readText())
    assertEquals(FrameFile.FORMAT, index["format"])
    assertEquals(1L, index["version"])
    assertEquals(width.toLong(), index["stride"])
    assertEquals(stride.toLong(), index["camera_row_stride"])
    assertEquals(2L, index["count"])
    assertEquals(3L, index["dropped_by_saver"])
  }

  @Test
  fun `the exposure and ISO looked up at the close for frames saved before their capture result`() {
    val dir = folder.newFolder("lookup")
    val w = FrameFile.Writer(dir, width, height, stride)
    w.add(plane(0), stride, SavedFrame(10))
    w.add(plane(1), stride, SavedFrame(20, exposureNs = 5))
    w.close { ts -> if (ts == 10L) SavedFrame(10, 7_000_000L, 800) else SavedFrame(ts, 9, 9) }
    val r = FrameFile.Reader(dir)
    assertEquals(SavedFrame(10, 7_000_000L, 800), r.frames[0])
    assertEquals(SavedFrame(20, 5, 9), r.frames[1])
  }

  @Test
  fun `a folder without a frame file, another format, or frames cut short is refused`() {
    assertThrows(IllegalArgumentException::class.java) { FrameFile.Reader(folder.newFolder("empty")) }
    val other = folder.newFolder("other")
    save(other, 2).close()
    File(other, FrameFile.INDEX).writeText(File(other, FrameFile.INDEX).readText().replace(FrameFile.FORMAT, "something-else"))
    assertThrows(IllegalArgumentException::class.java) { FrameFile.Reader(other) }
    val short = folder.newFolder("short")
    save(short, 3).close()
    val data = File(short, FrameFile.DATA)
    data.writeBytes(data.readBytes().copyOf(width * height * 2 + 1))
    val e = assertThrows(IllegalArgumentException::class.java) { FrameFile.Reader(short) }
    assertTrue(e.message!!.contains("expected for 3 frames"))
  }

  @Test
  fun `a frame out of the run or a buffer too small is refused`() {
    val dir = folder.newFolder("bounds")
    save(dir, 2).close()
    val r = FrameFile.Reader(dir)
    assertThrows(IllegalArgumentException::class.java) { r.load(2, ByteBuffer.allocateDirect(width * height)) }
    assertThrows(IllegalArgumentException::class.java) { r.load(0, ByteBuffer.allocateDirect(width * height - 1)) }
  }

  @Test
  fun `a row stride under the width is refused, and nothing is added once closed`() {
    val w = FrameFile.Writer(folder.newFolder("stride"), width, height, stride)
    assertThrows(IllegalArgumentException::class.java) { w.add(plane(0), width - 1, SavedFrame(1)) }
    w.close()
    assertThrows(IllegalStateException::class.java) { w.add(plane(0), stride, SavedFrame(1)) }
  }

  @Test
  fun `the saver keeps 2 GiB free once the frames are written`() {
    val gib = 1024L * 1024 * 1024
    // 4 s at 60 frames of 1728 x 1728: about 717 MB
    val need = SpaceRule.bytesFor(1728, 1728, 60, 4)
    assertEquals(1728L * 1728 * 240, need)
    assertTrue(SpaceRule.canSave(3 * gib, need))
    assertFalse(SpaceRule.canSave(2 * gib + need - 1, need))
    assertTrue(SpaceRule.canSave(2 * gib + need, need))
    assertFalse(SpaceRule.canSave(gib, 0))
  }
}
