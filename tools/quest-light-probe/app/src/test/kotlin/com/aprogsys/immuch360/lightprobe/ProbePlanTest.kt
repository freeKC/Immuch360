package com.aprogsys.immuch360.lightprobe

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The capture matrix from what a camera offers: Meta's sizes that are listed and the largest one, the fixed rates 60
 * and 30, the exposures the camera allows, largest and fastest first, cut to the time budget, never an invented size
 */
class ProbePlanTest {
  private val at60 = 16_666_667L
  private val at30 = 33_333_333L
  private val s960 = Size(1280, 960)
  private val s1280 = Size(1280, 1280)
  private val s1728 = Size(1728, 1728)

  /** What the community reports of a Quest 3 on v209: no manual sensor, no lock, no compensation */
  private val quest = CameraCaps(
    yuvSizes = listOf(
      YuvSize(Size(320, 240), at60),
      YuvSize(Size(640, 480), at60),
      YuvSize(s960, at60),
      YuvSize(s1280, at60),
      YuvSize(s1728, at60),
    ),
    aeFpsRanges = listOf(FpsRange(15, 30), FpsRange(30, 30), FpsRange(60, 60)),
    aeCompensationRange = 0 to 0,
  )

  /** A phone camera with every control */
  private val phone = CameraCaps(
    yuvSizes = listOf(YuvSize(s960, at30), YuvSize(Size(1920, 1080), at30), YuvSize(Size(3840, 2160), at30)),
    aeFpsRanges = listOf(FpsRange(15, 30), FpsRange(30, 30), FpsRange(60, 60)),
    aeModes = listOf(0, 1, 2),
    manualSensor = true,
    aeLockAvailable = true,
    aeCompensationRange = -12 to 12,
    aeCompensationStepEv = 1.0 / 6,
    exposureRangeNs = 10_000L to 1_000_000_000L,
    isoRange = 50 to 3200,
  )

  @Test
  fun `Meta's three sizes when listed, largest first, the largest listed not repeated`() {
    assertEquals(listOf(s1728, s1280, s960), ProbePlan.sizes(quest))
  }

  @Test
  fun `the largest size listed is added, and a size that is not listed is never invented`() {
    val caps = quest.copy(yuvSizes = listOf(YuvSize(s960, at60), YuvSize(Size(2048, 1536), at30), YuvSize(Size(640, 480), at60)))
    assertEquals(listOf(Size(2048, 1536), s960), ProbePlan.sizes(caps))
    val small = quest.copy(yuvSizes = listOf(YuvSize(Size(640, 480), at60), YuvSize(Size(800, 600), at60)))
    assertEquals(listOf(Size(800, 600)), ProbePlan.sizes(small))
    assertEquals(emptyList<Size>(), ProbePlan.sizes(quest.copy(yuvSizes = emptyList())))
  }

  @Test
  fun `the fixed rates 60 then 30 when listed`() {
    assertEquals(listOf(FpsRange(60, 60), FpsRange(30, 30)), ProbePlan.rates(quest))
    assertEquals(listOf(FpsRange(30, 30)), ProbePlan.rates(quest.copy(aeFpsRanges = listOf(FpsRange(15, 30), FpsRange(30, 30)))))
  }

  @Test
  fun `without a fixed 60 or 30, the range that reaches highest, the higher floor on a tie`() {
    assertEquals(listOf(FpsRange(15, 30)), ProbePlan.rates(quest.copy(aeFpsRanges = listOf(FpsRange(20, 20), FpsRange(15, 30)))))
    assertEquals(listOf(FpsRange(24, 72)), ProbePlan.rates(quest.copy(aeFpsRanges = listOf(FpsRange(15, 72), FpsRange(24, 72)))))
    assertEquals(emptyList<FpsRange>(), ProbePlan.rates(quest.copy(aeFpsRanges = emptyList())))
  }

  @Test
  fun `automatic exposure only, on a camera with no lock, no compensation and no manual sensor`() {
    assertEquals(listOf(Exposure(ExposureKind.AUTO)), ProbePlan.exposures(quest))
    assertEquals(listOf(Exposure(ExposureKind.AUTO)), ProbePlan.exposures(quest.copy(aeCompensationRange = null)))
  }

  @Test
  fun `-2 EV then the lock, and manual 8 ms at ISO 110, where the camera allows them`() {
    val exposures = ProbePlan.exposures(phone)
    assertEquals(
      listOf(
        Exposure(ExposureKind.AUTO),
        Exposure(ExposureKind.COMPENSATED_LOCK, compensation = -12, lock = true),
        Exposure(ExposureKind.MANUAL, exposureNs = 8_000_000L, iso = 110),
      ),
      exposures,
    )
  }

  @Test
  fun `the lock alone, or the compensation alone, still gives the second exposure`() {
    val lockOnly = ProbePlan.exposures(quest.copy(aeLockAvailable = true))
    assertEquals(Exposure(ExposureKind.COMPENSATED_LOCK, compensation = null, lock = true), lockOnly[1])
    val compensationOnly = ProbePlan.exposures(quest.copy(aeCompensationRange = -3 to 3, aeCompensationStepEv = 1.0 / 3))
    assertEquals(Exposure(ExposureKind.COMPENSATED_LOCK, compensation = -3, lock = false), compensationOnly[1])
  }

  @Test
  fun `manual needs MANUAL_SENSOR and AE_MODE_OFF both, and is clamped to the camera's ranges`() {
    assertEquals(2, ProbePlan.exposures(phone.copy(aeModes = listOf(1, 2))).size)
    assertEquals(2, ProbePlan.exposures(phone.copy(manualSensor = false)).size)
    val clamped = ProbePlan.exposures(phone.copy(exposureRangeNs = 10_000_000L to 100_000_000L, isoRange = 200 to 800)).last()
    assertEquals(Exposure(ExposureKind.MANUAL, exposureNs = 10_000_000L, iso = 200), clamped)
  }

  @Test
  fun `the Quest matrix, every size and rate, largest and fastest first`() {
    val m = ProbePlan.build(quest)
    assertEquals(
      listOf(
        "e00-1728x1728-60-auto",
        "e01-1728x1728-30-auto",
        "e02-1280x1280-60-auto",
        "e03-1280x1280-30-auto",
        "e04-1280x960-60-auto",
        "e05-1280x960-30-auto",
      ),
      m.entries.map { it.label },
    )
    assertTrue(m.entries.all { it.reachable && it.seconds == ProbePlan.SECONDS_PER_ENTRY })
    assertEquals(0, m.cut)
    assertEquals(listOf(Template.RECORD, Template.PREVIEW), m.templates)
  }

  @Test
  fun `an entry the size cannot reach at its rate comes after the others`() {
    val caps = quest.copy(yuvSizes = listOf(YuvSize(s960, at60), YuvSize(s1728, at30)))
    val m = ProbePlan.build(caps)
    assertEquals(
      listOf("e00-1728x1728-30-auto", "e01-1280x960-60-auto", "e02-1280x960-30-auto", "e03-1728x1728-60-auto"),
      m.entries.map { it.label },
    )
    assertFalse(m.entries.last().reachable)
    assertTrue(ProbePlan.reachable(caps.copy(yuvSizes = listOf(YuvSize(s1728, 0))), s1728, FpsRange(60, 60)))
    assertFalse(ProbePlan.reachable(caps, Size(4000, 3000), FpsRange(30, 30)))
  }

  @Test
  fun `the matrix is cut to the time budget, the cut ones counted`() {
    // 2 sizes (4K the largest, 1280x960 Meta's; 1920x1080 is neither), 2 rates, 3 exposures: 12 entries in 240 s
    val m = ProbePlan.build(phone, secondsPerEntry = 20, budgetSeconds = 300)
    assertEquals(12, m.entries.size)
    assertEquals(0, m.cut)
    val short = ProbePlan.build(phone, secondsPerEntry = 20, budgetSeconds = 100)
    assertEquals(5, short.entries.size)
    assertEquals(7, short.cut)
    assertEquals(listOf(0, 1, 2, 3, 4), short.entries.map { it.index })
    // Every size of this camera reaches 30 only: the entries at 60 are the last ones, cut first
    assertEquals(
      listOf("e00-3840x2160-30-auto", "e01-3840x2160-30-compensated_lock", "e02-3840x2160-30-manual", "e03-1280x960-30-auto"),
      short.entries.take(4).map { it.label },
    )
    assertTrue(short.entries.all { it.fps.upper == 30 })
  }

  @Test
  fun `RECORD first, then PREVIEW, then nothing`() {
    assertEquals(Template.PREVIEW, ProbePlan.nextTemplate(Template.RECORD))
    assertNull(ProbePlan.nextTemplate(Template.PREVIEW))
  }

  @Test
  fun `sizes and exposures read from the command line`() {
    assertEquals(s1728, Size.parse("1728x1728"))
    assertEquals(s960, Size.parse(" 1280X960 "))
    assertNull(Size.parse("1280"))
    assertNull(Size.parse("0x10"))
    assertEquals(ExposureKind.COMPENSATED_LOCK, ExposureKind.parse("compensated_lock"))
    assertNull(ExposureKind.parse("long"))
  }
}
