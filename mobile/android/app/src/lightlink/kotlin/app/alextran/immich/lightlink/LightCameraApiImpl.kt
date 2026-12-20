package app.alextran.immich.lightlink

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import io.flutter.view.TextureRegistry
import java.util.concurrent.Executors

/**
 * The camera of the receive page on Android (lot VQ3-ANDROID-RX), in the phone flavour of a build with the light
 * transfer: the back camera through [LightCapture], its frames to the receiver Dart opened through [LightFrameSink], its
 * preview to a Flutter texture. One capture at a time; the camera permission asked through the Activity Result API, so
 * that a refusal comes back as such.
 */
internal class LightCameraApiImpl(
  private val activity: ComponentActivity,
  private val textures: TextureRegistry,
) : LightCameraApi {
  private val main = Handler(Looper.getMainLooper())
  private val stopper = Executors.newSingleThreadExecutor { Thread(it, "light camera stop") }
  private var capture: LightCapture? = null
  private var producer: TextureRegistry.SurfaceProducer? = null
  private var sink: LightFrameSink? = null
  private var sequence = 0

  override fun hasCamera(): Boolean = activity.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA)

  override fun hasPermission(): Boolean =
    ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED

  override fun requestPermission(callback: (Result<Boolean>) -> Unit) {
    if (hasPermission()) {
      callback(Result.success(true))
      return
    }
    // Registered at the call rather than with the activity: register() without a lifecycle owner may come at any time
    lateinit var launcher: ActivityResultLauncher<String>
    launcher = activity.activityResultRegistry.register(
      "immuch360-light-camera-${sequence++}",
      ActivityResultContracts.RequestPermission(),
    ) { granted ->
      launcher.unregister()
      callback(Result.success(granted))
    }
    launcher.launch(Manifest.permission.CAMERA)
  }

  override fun start(handle: Long, callback: (Result<LightCameraStart>) -> Unit) {
    if (capture != null) {
      callback(Result.success(notStarted(LightCameraStatus.BUSY)))
      return
    }
    if (!LightLink.ensureLoaded()) {
      callback(Result.success(notStarted(LightCameraStatus.FAILED)))
      return
    }
    val surfaces = textures.createSurfaceProducer()
    val frames = LightFrameSink(handle)
    val camera = LightCapture(activity, frames, surfaces)
    producer = surfaces
    sink = frames
    capture = camera
    camera.start { started ->
      if (started.status != LightCameraStatus.STARTED && capture === camera) {
        // Its threads end too
        stopper.execute { camera.stop() }
        release(camera)
      }
      callback(Result.success(started))
    }
  }

  override fun stop(callback: (Result<Unit>) -> Unit) {
    val camera = capture
    if (camera == null) {
      callback(Result.success(Unit))
      return
    }
    // Blocking for up to about 3 s: off the main thread
    stopper.execute {
      camera.stop()
      main.post {
        if (capture === camera) release(camera)
        callback(Result.success(Unit))
      }
    }
  }

  /** The camera lost since its start (another app, the system, a failure); Dart then stops this capture */
  override fun lost(): LightCameraStatus? = capture?.lost

  private fun release(camera: LightCapture) {
    if (capture !== camera) return
    capture = null
    producer?.release()
    producer = null
  }

  override fun counts(): LightCameraCounts =
    sink?.counts() ?: LightCameraCounts(frames = 0, accepted = 0, queueFull = 0, refused = 0)

  override fun thermalStatus(): Long {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return -1
    val power = activity.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return -1
    return power.currentThermalStatus.toLong()
  }

  /** Stops a capture left running when the engine goes */
  fun dispose() {
    val camera = capture ?: return
    stopper.execute { camera.stop() }
    release(camera)
  }

  companion object {
    fun notStarted(status: LightCameraStatus) = LightCameraStart(
      status = status,
      textureId = null,
      width = 0,
      height = 0,
      fps = 0,
      previewWidth = 0,
      previewHeight = 0,
      sensorOrientation = 0,
      slow = false,
      manualExposure = false,
    )
  }
}
