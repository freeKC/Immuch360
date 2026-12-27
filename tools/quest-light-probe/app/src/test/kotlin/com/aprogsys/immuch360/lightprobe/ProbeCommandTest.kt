package com.aprogsys.immuch360.lightprobe

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** The commands adb gives the probe: every extra read and checked, a bad one refused with its reason */
class ProbeCommandTest {
  private fun parse(vararg extras: Pair<String, Any?>) = ProbeCommands.parse(mapOf(*extras), "20261228-200000")

  private fun refused(vararg extras: Pair<String, Any?>): String =
    assertThrows(IllegalArgumentException::class.java) { parse(*extras) }.message!!

  @Test
  fun `a receive as the measure script sends it, strings and numbers as am gives them`() {
    val c = parse(
      "mode" to "receive",
      "run" to "m3-tv-130",
      "seconds" to 120,
      "sender" to "tv",
      "distance" to "1.3",
      "size" to "1728x1728",
      "fps" to 60,
      "exposure" to "auto",
      "sha256" to "AB".repeat(32),
      "save_seconds" to "4",
      "second_after" to 20,
      "second_close_after" to 40,
    )
    assertEquals(Mode.RECEIVE, c.mode)
    assertEquals("m3-tv-130", c.run)
    assertEquals(120, c.seconds)
    assertEquals(Sender.TV, c.sender)
    assertEquals(1.3, c.distanceM!!, 1e-12)
    assertEquals(Size(1728, 1728), c.size)
    assertEquals(60, c.fps)
    assertEquals(ExposureKind.AUTO, c.exposure)
    assertEquals("ab".repeat(32), c.sha256)
    assertEquals(4, c.saveSeconds)
    assertEquals(20, c.secondAfter)
    assertEquals(40, c.secondCloseAfter)
    assertEquals(PassthroughCameraPicker.LEFT, c.position)
  }

  @Test
  fun `defaults: an inventory named by the time, 120 s for a receive, 4 s for a save`() {
    val c = parse()
    assertEquals(Mode.INVENTORY, c.mode)
    assertEquals("inventory-20261228-200000", c.run)
    assertEquals(120, parse("mode" to "receive").seconds)
    assertEquals(4, parse("mode" to "save").seconds)
    assertEquals(ProbePlan.SECONDS_PER_ENTRY, parse("mode" to "matrix").entrySeconds)
    assertEquals(0, parse("mode" to "receive").saveSeconds)
    assertNull(parse("mode" to "receive").entry)
  }

  @Test
  fun `the right camera, an entry, a camera id given by hand, a float distance from am --ef`() {
    assertEquals(PassthroughCameraPicker.RIGHT, parse("camera" to "right").position)
    assertEquals(3, parse("mode" to "receive", "entry" to 3).entry)
    assertEquals("50", parse("camera_id" to "50").cameraId)
    assertEquals(2.0, parse("distance" to 2.0f).distanceM!!, 1e-6)
    assertEquals(true, parse("mode" to "ask", "with_camera" to true).withCamera)
    assertEquals(true, parse("mode" to "ask", "with_camera" to "true").withCamera)
  }

  @Test
  fun `a replay names the run whose frames it reads`() {
    val c = parse("mode" to "replay", "from" to "m5-tv-130")
    assertEquals("m5-tv-130", c.from)
    assertTrue(refused("mode" to "replay").contains("from"))
  }

  @Test
  fun `run names that could leave the probe's folder are refused`() {
    for (bad in listOf("../x", "a/b", ".hidden", "a..b", "x".repeat(49), "café")) {
      assertTrue(bad, refused("run" to bad).startsWith("run"))
    }
    assertTrue(refused("mode" to "replay", "from" to "../m5").startsWith("from"))
  }

  @Test
  fun `bad values are refused with their reason`() {
    assertTrue(refused("mode" to "film").contains("mode 'film'"))
    assertTrue(refused("mode" to "receive", "seconds" to 0).contains("seconds 0"))
    assertTrue(refused("mode" to "receive", "seconds" to 901).contains("seconds 901"))
    assertTrue(refused("mode" to "save", "seconds" to 11).contains("seconds 11"))
    assertTrue(refused("size" to "big").contains("size"))
    assertTrue(refused("fps" to 0).contains("fps"))
    assertTrue(refused("exposure" to "long").contains("exposure"))
    assertTrue(refused("camera" to "middle").contains("camera"))
    assertTrue(refused("camera_id" to "50; rm").contains("camera_id"))
    assertTrue(refused("sender" to "radio").contains("sender"))
    assertTrue(refused("distance" to "-1").contains("distance"))
    assertTrue(refused("distance" to "far").contains("not a number"))
    assertTrue(refused("sha256" to "abc").contains("sha256"))
    assertTrue(refused("entry_seconds" to 1).contains("entry_seconds"))
    assertTrue(refused("save_seconds" to 30).contains("save_seconds"))
    assertTrue(refused("entry" to -1).contains("entry"))
    assertTrue(refused("with_camera" to "perhaps").contains("with_camera"))
  }
}
