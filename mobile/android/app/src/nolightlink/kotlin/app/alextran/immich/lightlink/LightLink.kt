package app.alextran.immich.lightlink

import androidx.activity.ComponentActivity
import io.flutter.embedding.engine.FlutterEngine

// The light transfer is not in this build (the switch IMMUCH360_LIGHT_LINK is off, or the quest flavour): no library of
// VORQALUX is packaged, the channel of the Dart side (light_link_android.dart of immuch_vorqalux) gets no answer, and
// the camera of the receive page is a stub that has no camera (Receive by light is never offered). No camera code is
// compiled. The build with it uses ../../../../../../lightlink/kotlin/app/alextran/immich/lightlink/LightLink.kt.

/** See the top of this file */
internal object LightLink {
  @Suppress("UNUSED_PARAMETER")
  fun register(engine: FlutterEngine, activity: ComponentActivity) {
    LightCameraApi.setUp(engine.dartExecutor.binaryMessenger, NoLightCamera)
  }

  fun unregister(engine: FlutterEngine) {
    LightCameraApi.setUp(engine.dartExecutor.binaryMessenger, null)
  }
}

/** The camera of a build without the light transfer: none */
private object NoLightCamera : LightCameraApi {
  private val none = LightCameraStart(
    status = LightCameraStatus.NO_CAMERA,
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

  override fun hasCamera(): Boolean = false

  override fun hasPermission(): Boolean = false

  override fun requestPermission(callback: (Result<Boolean>) -> Unit) = callback(Result.success(false))

  override fun start(handle: Long, callback: (Result<LightCameraStart>) -> Unit) = callback(Result.success(none))

  override fun stop(callback: (Result<Unit>) -> Unit) = callback(Result.success(Unit))

  override fun lost(): LightCameraStatus? = null

  override fun counts(): LightCameraCounts = LightCameraCounts(frames = 0, accepted = 0, queueFull = 0, refused = 0)

  override fun thermalStatus(): Long = -1
}
