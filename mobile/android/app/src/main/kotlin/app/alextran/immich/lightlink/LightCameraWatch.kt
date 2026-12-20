package app.alextran.immich.lightlink

import android.hardware.camera2.CameraDevice

/**
 * Whether the camera of the receive page still films once its start was answered (lot VQ3-ANDROID-RX, follow-up of
 * 18 December 2026). Camera2 tells a lost camera only through its callbacks: another app or the system took it (Android
 * 9 and later do it to an app in the background), or the camera or its service failed. The first loss is kept for Dart,
 * which asks through LightCameraApi.lost(); a loss before the start was answered is the start's own answer, and a stop
 * forgets it. Pure (no camera call), so that the unit tests of the build without the light transfer run it.
 */
internal class LightCameraWatch {
  @Volatile private var filming = false

  /** The first loss since the start was answered STARTED, null while the camera films or once stopped */
  @Volatile var lost: LightCameraStatus? = null
    private set

  /** The start was answered STARTED */
  @Synchronized
  fun started() {
    lost = null
    filming = true
  }

  /** CameraDevice.StateCallback.onDisconnected; true when this is the loss Dart is told */
  fun disconnected(): Boolean = lose(LightCameraStatus.BUSY)

  /** CameraDevice.StateCallback.onError with its [error]; true when this is the loss Dart is told */
  fun failed(error: Int): Boolean = lose(statusOf(error))

  /** The capture session closed, not by a stop; true when this is the loss Dart is told */
  fun sessionClosed(): Boolean = lose(LightCameraStatus.FAILED)

  /** The capture stops: what an older camera's callbacks say is no longer told */
  @Synchronized
  fun reset() {
    filming = false
    lost = null
  }

  @Synchronized
  private fun lose(status: LightCameraStatus): Boolean {
    if (!filming || lost != null) return false
    lost = status
    return true
  }

  companion object {
    /** Taken by another app or disabled by the system: busy; the camera device or its service failed: failed */
    fun statusOf(error: Int): LightCameraStatus = when (error) {
      CameraDevice.StateCallback.ERROR_CAMERA_IN_USE,
      CameraDevice.StateCallback.ERROR_MAX_CAMERAS_IN_USE,
      CameraDevice.StateCallback.ERROR_CAMERA_DISABLED,
      -> LightCameraStatus.BUSY
      else -> LightCameraStatus.FAILED
    }
  }
}
