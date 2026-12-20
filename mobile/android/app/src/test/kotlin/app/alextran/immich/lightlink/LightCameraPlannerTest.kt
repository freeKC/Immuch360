package app.alextran.immich.lightlink

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The receiving camera's choices (lot VQ3-ANDROID-RX): the mode of the frames from the sizes and rates a camera offers,
 * the exposure with and without manual control, and the preview sizes tried largest first
 */
class LightCameraPlannerTest {
  private val uhd = LightSize(3840, 2160)
  private val qhd = LightSize(2560, 1440)
  private val fhd = LightSize(1920, 1080)
  private val hd = LightSize(1280, 720)
  private val at30 = 33_333_333L
  private val at24 = 41_666_667L
  private val ranges = listOf(LightFpsRange(15, 30), LightFpsRange(24, 24), LightFpsRange(30, 30))
  private val previews = listOf(fhd, hd, LightSize(960, 540), LightSize(640, 480), uhd)

  private fun caps(yuv: List<LightYuvSize>, manual: Boolean = true) = LightCameraCaps(
    yuvSizes = yuv,
    previewSizes = previews,
    aeFpsRanges = ranges,
    manualSensor = manual,
    exposureRangeNs = 10_000L to 1_000_000_000L,
    isoRange = 50 to 3200,
    aeCompensationRange = -12 to 12,
    aeCompensationStepEv = 1.0 / 6,
  )

  @Test
  fun `4K at 30 frames a second where offered, not slow`() {
    val plan = LightCameraPlanner.plan(caps(listOf(LightYuvSize(fhd, at30), LightYuvSize(uhd, 33_333_334L))))
    assertNotNull(plan)
    assertEquals(uhd, plan!!.mode.size)
    assertEquals(30, plan.mode.fps)
    assertEquals(LightFpsRange(30, 30), plan.mode.aeRange)
    assertFalse(plan.slow)
  }

  @Test
  fun `4K only at 24 frames a second, the largest size that reaches 30 is taken, with the hint`() {
    val plan = LightCameraPlanner.plan(
      caps(listOf(LightYuvSize(uhd, at24), LightYuvSize(qhd, at30), LightYuvSize(fhd, at30), LightYuvSize(hd, at30))),
    )
    assertEquals(qhd, plan!!.mode.size)
    assertEquals(30, plan.mode.fps)
    assertTrue(plan.slow)
  }

  @Test
  fun `4K at 24 frames a second and nothing else from 1080p up, 4K at 24, with the hint, never refused`() {
    val plan = LightCameraPlanner.plan(caps(listOf(LightYuvSize(uhd, at24), LightYuvSize(hd, at30))))
    assertEquals(uhd, plan!!.mode.size)
    assertEquals(24, plan.mode.fps)
    assertEquals(LightFpsRange(24, 24), plan.mode.aeRange)
    assertTrue(plan.slow)
  }

  @Test
  fun `1080p only, 1080p at 30, with the hint, nothing from 1080p up, no plan`() {
    val plan = LightCameraPlanner.plan(caps(listOf(LightYuvSize(fhd, at30), LightYuvSize(hd, at30))))
    assertEquals(fhd, plan!!.mode.size)
    assertEquals(30, plan.mode.fps)
    assertTrue(plan.slow)
    assertNull(LightCameraPlanner.plan(caps(listOf(LightYuvSize(hd, at30)))))
    assertNull(LightCameraPlanner.plan(caps(listOf(LightYuvSize(uhd, 0L)))))
  }

  @Test
  fun `a rate without an auto exposure range is not taken`() {
    val noThirty = caps(listOf(LightYuvSize(uhd, at30))).copy(aeFpsRanges = listOf(LightFpsRange(15, 24)))
    val plan = LightCameraPlanner.plan(noThirty)
    assertEquals(24, plan!!.mode.fps)
    assertEquals(LightFpsRange(15, 24), plan.mode.aeRange)
  }

  @Test
  fun `manual control, 8 ms and ISO 110, within what the sensor offers and the frame duration`() {
    val plan = LightCameraPlanner.plan(caps(listOf(LightYuvSize(uhd, at30))))!!
    assertTrue(plan.exposure.manual)
    assertEquals(8_000_000L, plan.exposure.exposureNs)
    assertEquals(110, plan.exposure.iso)
    assertEquals(at30, plan.exposure.frameDurationNs)
    assertNull(plan.exposure.aeCompensation)
    val narrow = caps(listOf(LightYuvSize(uhd, at30))).copy(exposureRangeNs = 10_000L to 5_000_000L, isoRange = 200 to 800)
    val clamped = LightCameraPlanner.plan(narrow)!!.exposure
    assertEquals(5_000_000L, clamped.exposureNs)
    assertEquals(200, clamped.iso)
  }

  @Test
  fun `no manual control, automatic exposure darkened by 2 EV, in the camera's steps, then locked`() {
    val plan = LightCameraPlanner.plan(caps(listOf(LightYuvSize(uhd, at30)), manual = false))!!
    assertFalse(plan.exposure.manual)
    assertEquals(-12, plan.exposure.aeCompensation)
    val halves = caps(listOf(LightYuvSize(uhd, at30)), manual = false).copy(aeCompensationRange = -2 to 2, aeCompensationStepEv = 0.5)
    assertEquals(-2, LightCameraPlanner.plan(halves)!!.exposure.aeCompensation)
    val none = caps(listOf(LightYuvSize(uhd, at30)), manual = false).copy(aeCompensationRange = null)
    assertNull(LightCameraPlanner.plan(none)!!.exposure.aeCompensation)
  }

  @Test
  fun `previews of the same aspect, at most 1080p, largest first, the one a camera refuses gives way to the next`() {
    assertEquals(listOf(fhd, hd, LightSize(960, 540)), LightCameraPlanner.previews(previews, uhd))
    assertEquals(listOf(uhd), LightCameraPlanner.previews(listOf(uhd, LightSize(640, 480)), uhd))
    assertEquals(emptyList<LightSize>(), LightCameraPlanner.previews(listOf(LightSize(640, 480)), uhd))
  }

  @Test
  fun `a smaller floor only when asked, as the debug build asks for the emulator's camera`() {
    val emulator = caps(listOf(LightYuvSize(hd, at30), LightYuvSize(LightSize(640, 480), at30)))
    assertNull(LightCameraPlanner.plan(emulator))
    val plan = LightCameraPlanner.plan(emulator, smallest = LightSize(640, 480))
    assertEquals(hd, plan!!.mode.size)
    assertTrue(plan.slow)
  }
}
