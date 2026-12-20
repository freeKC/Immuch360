package app.alextran.immich.lightlink

import android.hardware.camera2.CameraDevice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A camera of the receive page lost after its start was answered (lot VQ3-ANDROID-RX, follow-up of 18 December 2026):
 * another app or the system takes it (Android 9 and later do it to an app in the background), or the camera or its
 * service fails. The first loss is kept for Dart (LightCameraApi.lost); a loss before the start was answered is the
 * start's own answer, and a stop forgets it.
 */
class LightCameraWatchTest {
  @Test
  fun `nothing lost before the start is answered, the start answers it`() {
    val watch = LightCameraWatch()
    assertFalse(watch.disconnected())
    assertFalse(watch.failed(CameraDevice.StateCallback.ERROR_CAMERA_DEVICE))
    assertFalse(watch.sessionClosed())
    assertNull(watch.lost)
  }

  @Test
  fun `disconnected while it films, busy, and the first loss stays`() {
    val watch = LightCameraWatch()
    watch.started()
    assertTrue(watch.disconnected())
    assertEquals(LightCameraStatus.BUSY, watch.lost)
    assertFalse(watch.failed(CameraDevice.StateCallback.ERROR_CAMERA_SERVICE))
    assertFalse(watch.sessionClosed())
    assertEquals(LightCameraStatus.BUSY, watch.lost)
  }

  @Test
  fun `the errors of Camera2, taken or disabled is busy, a failing camera or service is failed`() {
    for ((error, status) in listOf(
      CameraDevice.StateCallback.ERROR_CAMERA_IN_USE to LightCameraStatus.BUSY,
      CameraDevice.StateCallback.ERROR_MAX_CAMERAS_IN_USE to LightCameraStatus.BUSY,
      CameraDevice.StateCallback.ERROR_CAMERA_DISABLED to LightCameraStatus.BUSY,
      CameraDevice.StateCallback.ERROR_CAMERA_DEVICE to LightCameraStatus.FAILED,
      CameraDevice.StateCallback.ERROR_CAMERA_SERVICE to LightCameraStatus.FAILED,
    )) {
      val watch = LightCameraWatch()
      watch.started()
      assertTrue(watch.failed(error))
      assertEquals("error $error", status, watch.lost)
    }
  }

  @Test
  fun `the capture session closed while it films, not by a stop, failed`() {
    val watch = LightCameraWatch()
    watch.started()
    assertTrue(watch.sessionClosed())
    assertEquals(LightCameraStatus.FAILED, watch.lost)
  }

  @Test
  fun `a stop forgets the loss, a new start films again with nothing lost`() {
    val watch = LightCameraWatch()
    watch.started()
    watch.disconnected()
    watch.reset()
    assertNull(watch.lost)
    assertFalse("after a stop, the callbacks of the old camera tell nothing", watch.disconnected())
    watch.started()
    assertNull(watch.lost)
    assertTrue(watch.failed(CameraDevice.StateCallback.ERROR_CAMERA_DEVICE))
    assertEquals(LightCameraStatus.FAILED, watch.lost)
  }
}
