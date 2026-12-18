package app.alextran.immich.tv

import android.content.res.Configuration
import android.opengl.GLES20
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which devices get the remote control layout by themselves: Android TV and Google TV, never a Meta Quest */
class TvDeviceTest {
  @Test
  fun leanbackAloneIsATelevision() {
    assertTrue(isTelevision(hasLeanback = true, uiModeType = Configuration.UI_MODE_TYPE_NORMAL, isHorizonOs = false))
  }

  @Test
  fun televisionUiModeAloneIsATelevision() {
    assertTrue(
      isTelevision(hasLeanback = false, uiModeType = Configuration.UI_MODE_TYPE_TELEVISION, isHorizonOs = false)
    )
  }

  @Test
  fun neitherIsNotATelevision() {
    assertFalse(isTelevision(hasLeanback = false, uiModeType = Configuration.UI_MODE_TYPE_NORMAL, isHorizonOs = false))
    assertFalse(isTelevision(hasLeanback = false, uiModeType = Configuration.UI_MODE_TYPE_DESK, isHorizonOs = false))
  }

  @Test
  fun horizonOsIsNeverATelevision() {
    assertFalse(isTelevision(hasLeanback = true, uiModeType = Configuration.UI_MODE_TYPE_TELEVISION, isHorizonOs = true))
    assertFalse(isTelevision(hasLeanback = true, uiModeType = Configuration.UI_MODE_TYPE_NORMAL, isHorizonOs = true))
    assertFalse(isTelevision(hasLeanback = false, uiModeType = Configuration.UI_MODE_TYPE_VR_HEADSET, isHorizonOs = true))
  }

  @Test
  fun lowRamIsTheFlagOrThreeGigabytesOrLess() {
    val gib = 1024L * 1024L * 1024L
    // A 2 GB TV without the flag, as most are, and a 3 GB one
    assertTrue(isLowRamDevice(lowRamFlag = false, totalMemBytes = 1_900_000_000L))
    assertTrue(isLowRamDevice(lowRamFlag = false, totalMemBytes = 2_900_000_000L))
    // A 4 GB box tells about 3.7 GB
    assertFalse(isLowRamDevice(lowRamFlag = false, totalMemBytes = 3_700_000_000L))
    assertFalse(isLowRamDevice(lowRamFlag = false, totalMemBytes = 8 * gib))
    assertTrue(isLowRamDevice(lowRamFlag = true, totalMemBytes = 8 * gib))
    assertFalse("unknown", isLowRamDevice(lowRamFlag = false, totalMemBytes = 0))
  }

  @Test
  fun theTextureLimitIsWhatGlWroteWhenTheCallWorked() {
    assertEquals(8192, glMaxTextureSize(value = 8192, glError = GLES20.GL_NO_ERROR))
    assertEquals(4096, glMaxTextureSize(value = 4096, glError = GLES20.GL_NO_ERROR))
    assertNull("nothing written", glMaxTextureSize(value = 0, glError = GLES20.GL_NO_ERROR))
    assertNull("no context", glMaxTextureSize(value = 16384, glError = GLES20.GL_INVALID_OPERATION))
  }

  @Test
  fun aTelevisionWhoseTextureLimitCannotBeReadStaysATelevisionWithoutOne() {
    assertEquals(8192L, tvMaxTextureSize(television = true, lowRam = false) { 8192 })
    assertNull("not read", tvMaxTextureSize(television = true, lowRam = false) { null })
    // A throw would reach readTvDeviceInfo, which would then take the TV for a device that is no TV
    assertNull("threw", tvMaxTextureSize(television = true, lowRam = false) { throw IllegalStateException("EGL") })
    // The phones, the Quest and the TVs low on memory never read it
    assertNull("phone", tvMaxTextureSize(television = false, lowRam = false) { error("read on a phone") })
    assertNull("low RAM TV", tvMaxTextureSize(television = true, lowRam = true) { error("read on a TV low on memory") })
  }
}
