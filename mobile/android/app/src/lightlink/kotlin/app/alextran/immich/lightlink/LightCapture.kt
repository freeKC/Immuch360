/*
 * Copyright 2026 APROGSYS
 *
 * Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file except in compliance with
 * the License. You may obtain a copy of the License at http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on
 * an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the
 * specific language governing permissions and limitations under the License.
 *
 * Modified for Immuch360 (December 2026): the order of the capture (warm up, then exposure, focus and white balance
 * locked; noise reduction and sharpening off; frames handed on a thread of their own, closed at once) follows VORQALUX's
 * Android receiver, snapshot 54 (654753d8d6), apps/android/app/src/main/java/com/vorqalux/receiver/camera/FastCamera.kt,
 * rewritten for the receive page of Immuch360 (a Flutter texture for the preview, the frames to the receiver Dart opened).
 */
package app.alextran.immich.lightlink

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.CaptureRequest
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.Process
import android.util.Log
import android.util.Range
import android.view.Surface
import androidx.core.content.ContextCompat
import io.flutter.view.TextureRegistry
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

private const val TAG = "LightCapture"

/**
 * The receiving camera (lot VQ3-ANDROID-RX, plan of 20 December 2026, M4): the back camera through Camera2, an
 * ImageReader of YUV_420_888 frames in the mode of [LightCameraPlanner] (3840 x 2160 at 30 frames a second where
 * offered), at most [MAX_IMAGES] in flight, and a second, smaller output to the page's texture. Each frame's luminance
 * plane goes to [sink] on the frame thread and the image is closed at once: nothing waits, nothing is kept.
 *
 * The capture warms up with automatic exposure, focus and white balance for [LightCameraPlanner.WARMUP_MS], then locks
 * them: exposure and ISO set by hand where the sensor allows (8 ms, ISO 110), else the automatic exposure darkened by
 * about 2 EV is locked; focus locked by a trigger, white balance locked. Noise reduction and sharpening are off where
 * offered. A camera that refuses the 4K frames and a preview together is tried with a smaller preview, then without.
 *
 * Threads: "light camera" for Camera2's callbacks and requests, "light frames" (display priority) for the frames.
 *
 * Once started, a camera taken by another app or by the system (Android 9 and later take it from an app in the
 * background) or a failing camera is kept in [lost] for Dart, which then stops this capture and starts a new one.
 */
internal class LightCapture(
  context: Context,
  private val sink: LightFrameSink,
  private val preview: TextureRegistry.SurfaceProducer?,
) {
  private val appContext = context.applicationContext
  private val manager = appContext.getSystemService(CameraManager::class.java)
  private val main = Handler(Looper.getMainLooper())

  private var cameraThread: HandlerThread? = null
  private var camera: Handler? = null
  private var frameThread: HandlerThread? = null
  private var frameHandler: Handler? = null

  private var device: CameraDevice? = null
  private var session: CameraCaptureSession? = null
  private var reader: ImageReader? = null
  private var previewSurface: Surface? = null
  private var plan: LightCameraPlan? = null
  private var previewSize: LightSize? = null
  private var sensorOrientation = 0
  private var locked = false

  /** Bumped at each stop: a callback of an earlier start does nothing */
  @Volatile private var generation = 0
  @Volatile private var answered = false
  @Volatile private var onStarted: ((LightCameraStart) -> Unit)? = null
  private val watch = LightCameraWatch()

  /** Why the camera stopped filming by itself since the start was answered, null while it films */
  val lost: LightCameraStatus? get() = watch.lost

  /** Opens the camera; [onStarted] is called once, on the main thread, with what was chosen or why not */
  fun start(onStarted: (LightCameraStart) -> Unit) {
    this.onStarted = onStarted
    answered = false
    watch.reset()
    val cameraThread = HandlerThread("light camera").also { it.start() }
    val frameThread = HandlerThread("light frames", Process.THREAD_PRIORITY_DISPLAY).also { it.start() }
    this.cameraThread = cameraThread
    this.frameThread = frameThread
    camera = Handler(cameraThread.looper)
    frameHandler = Handler(frameThread.looper)
    val gen = generation
    camera?.post { open(gen) }
  }

  private fun answer(status: LightCameraStatus) {
    val p = plan
    val size = previewSize
    answer(
      LightCameraStart(
        status = status,
        textureId = if (status == LightCameraStatus.STARTED && size != null) preview?.id() else null,
        width = (p?.mode?.size?.width ?: 0).toLong(),
        height = (p?.mode?.size?.height ?: 0).toLong(),
        fps = (p?.mode?.fps ?: 0).toLong(),
        previewWidth = (size?.width ?: 0).toLong(),
        previewHeight = (size?.height ?: 0).toLong(),
        sensorOrientation = sensorOrientation.toLong(),
        slow = p?.slow ?: false,
        manualExposure = p?.exposure?.manual ?: false,
      ),
    )
  }

  @Synchronized
  private fun answer(start: LightCameraStart) {
    if (answered) return
    answered = true
    val callback = onStarted ?: return
    onStarted = null
    main.post { callback(start) }
  }

  /** The id of the first back camera, null when none */
  private fun backCamera(): String? = try {
    manager.cameraIdList.firstOrNull {
      manager.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_BACK
    }
  } catch (e: Exception) {
    Log.w(TAG, "The cameras could not be listed", e)
    null
  }

  @SuppressLint("MissingPermission")
  private fun open(gen: Int) {
    if (gen != generation) return
    if (ContextCompat.checkSelfPermission(appContext, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
      return answer(LightCameraStatus.PERMISSION_DENIED)
    }
    val id = backCamera() ?: return answer(LightCameraStatus.NO_CAMERA)
    val characteristics = try {
      manager.getCameraCharacteristics(id)
    } catch (e: Exception) {
      Log.w(TAG, "The camera $id could not be read", e)
      return answer(LightCameraStatus.FAILED)
    }
    sensorOrientation = characteristics.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0
    val p = LightCameraPlanner.plan(capsOf(characteristics), LightLink.smallestCamera())
      ?: return answer(LightCameraStatus.UNSUPPORTED)
    plan = p
    Log.i(TAG, "Plan: ${p.mode.size} at ${p.mode.fps} fps, slow ${p.slow}, manual ${p.exposure.manual}, previews ${p.previews}")
    try {
      manager.openCamera(
        id,
        object : CameraDevice.StateCallback() {
          override fun onOpened(d: CameraDevice) {
            if (gen != generation) {
              d.close()
              return
            }
            device = d
            configure(gen, 0)
          }

          override fun onDisconnected(d: CameraDevice) {
            d.close()
            if (device === d) device = null
            if (gen == generation) {
              answer(LightCameraStatus.BUSY)
              if (watch.disconnected()) Log.w(TAG, "The camera was taken by another app or by the system")
            }
          }

          override fun onError(d: CameraDevice, error: Int) {
            d.close()
            if (device === d) device = null
            if (gen == generation) {
              val busy = error == ERROR_CAMERA_IN_USE || error == ERROR_MAX_CAMERAS_IN_USE
              answer(if (busy) LightCameraStatus.BUSY else LightCameraStatus.FAILED)
              if (watch.failed(error)) Log.w(TAG, "The camera stopped filming: error $error")
            }
          }
        },
        camera,
      )
    } catch (e: CameraAccessException) {
      Log.w(TAG, "The camera could not open", e)
      answer(LightCameraStatus.BUSY)
    } catch (e: SecurityException) {
      answer(LightCameraStatus.PERMISSION_DENIED)
    } catch (e: IllegalArgumentException) {
      answer(LightCameraStatus.FAILED)
    }
  }

  /** The session with the preview [previewIndex] of the plan (past the list: no preview) */
  private fun configure(gen: Int, previewIndex: Int) {
    val d = device ?: return
    val p = plan ?: return
    session?.close()
    session = null
    val r = reader ?: ImageReader.newInstance(p.mode.size.width, p.mode.size.height, ImageFormat.YUV_420_888, MAX_IMAGES)
      .also {
        it.setOnImageAvailableListener({ ready -> onFrames(ready) }, frameHandler)
        reader = it
      }
    previewSurface = null
    previewSize = null
    val size = p.previews.getOrNull(previewIndex)
    val producer = preview
    val outputs = mutableListOf(r.surface)
    if (size != null && producer != null) {
      producer.setSize(size.width, size.height)
      val surface = producer.surface
      previewSurface = surface
      previewSize = size
      outputs.add(surface)
    }
    try {
      @Suppress("DEPRECATION")
      d.createCaptureSession(
        outputs,
        object : CameraCaptureSession.StateCallback() {
          override fun onConfigured(s: CameraCaptureSession) {
            if (gen != generation) {
              s.close()
              return
            }
            session = s
            if (!repeat(lock = false)) return answer(LightCameraStatus.FAILED)
            answer(LightCameraStatus.STARTED)
            watch.started()
            camera?.postDelayed({ if (gen == generation) lock() }, LightCameraPlanner.WARMUP_MS)
          }

          override fun onClosed(s: CameraCaptureSession) {
            // Closed by Camera2 itself (a stop or a smaller preview first moves the generation or the session)
            if (gen == generation && s === session && watch.sessionClosed()) {
              Log.w(TAG, "The capture session closed while the camera filmed")
            }
          }

          override fun onConfigureFailed(s: CameraCaptureSession) {
            if (gen != generation) return
            if (size != null) {
              // The 4K frames and this preview together are refused: a smaller preview, then none
              Log.i(TAG, "The camera refused the preview $size with ${p.mode.size}: trying the next")
              camera?.post { configure(gen, previewIndex + 1) }
            } else {
              answer(LightCameraStatus.FAILED)
            }
          }
        },
        camera,
      )
    } catch (e: CameraAccessException) {
      Log.w(TAG, "The capture session could not be made", e)
      answer(LightCameraStatus.FAILED)
    } catch (e: IllegalArgumentException) {
      if (size != null) camera?.post { configure(gen, previewIndex + 1) } else answer(LightCameraStatus.FAILED)
    }
  }

  private var caps: LightCameraCaps? = null

  private fun capsOf(c: CameraCharacteristics): LightCameraCaps {
    val map = c.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
    val yuv = map?.getOutputSizes(ImageFormat.YUV_420_888).orEmpty().map {
      LightYuvSize(LightSize(it.width, it.height), map!!.getOutputMinFrameDuration(ImageFormat.YUV_420_888, it))
    }
    val capabilities = c.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES)?.toList().orEmpty()
    val aeModes = c.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_MODES)?.toList().orEmpty()
    val afModes = c.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)?.toList().orEmpty()
    return LightCameraCaps(
      yuvSizes = yuv,
      previewSizes = map?.getOutputSizes(SurfaceTexture::class.java).orEmpty().map { LightSize(it.width, it.height) },
      aeFpsRanges = c.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)
        ?.map { LightFpsRange(it.lower, it.upper) }
        .orEmpty(),
      manualSensor = CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_SENSOR in capabilities &&
        CameraMetadata.CONTROL_AE_MODE_OFF in aeModes,
      exposureRangeNs = c.get(CameraCharacteristics.SENSOR_INFO_EXPOSURE_TIME_RANGE)?.let { it.lower to it.upper },
      isoRange = c.get(CameraCharacteristics.SENSOR_INFO_SENSITIVITY_RANGE)?.let { it.lower to it.upper },
      aeLockAvailable = c.get(CameraCharacteristics.CONTROL_AE_LOCK_AVAILABLE) == true,
      aeCompensationRange = c.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_RANGE)?.let { it.lower to it.upper },
      aeCompensationStepEv = c.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_STEP)?.toDouble(),
      noiseReductionOff = CameraMetadata.NOISE_REDUCTION_MODE_OFF in
        c.get(CameraCharacteristics.NOISE_REDUCTION_AVAILABLE_NOISE_REDUCTION_MODES)?.toList().orEmpty(),
      edgeOff = CameraMetadata.EDGE_MODE_OFF in c.get(CameraCharacteristics.EDGE_AVAILABLE_EDGE_MODES)?.toList().orEmpty(),
      awbLockAvailable = c.get(CameraCharacteristics.CONTROL_AWB_LOCK_AVAILABLE) == true,
      continuousFocus = CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_VIDEO in afModes,
    ).also { caps = it }
  }

  private fun request(lock: Boolean): CaptureRequest.Builder? {
    val d = device ?: return null
    val r = reader ?: return null
    val p = plan ?: return null
    val c = caps ?: return null
    val b = d.createCaptureRequest(CameraDevice.TEMPLATE_RECORD)
    b.addTarget(r.surface)
    previewSurface?.let { b.addTarget(it) }
    b.set(CaptureRequest.CONTROL_MODE, CameraMetadata.CONTROL_MODE_AUTO)
    val exposure = p.exposure
    if (lock && exposure.manual) {
      b.set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_OFF)
      b.set(CaptureRequest.SENSOR_EXPOSURE_TIME, exposure.exposureNs)
      b.set(CaptureRequest.SENSOR_SENSITIVITY, exposure.iso)
      b.set(CaptureRequest.SENSOR_FRAME_DURATION, exposure.frameDurationNs)
    } else {
      b.set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_ON)
      b.set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, Range(p.mode.aeRange.lower, p.mode.aeRange.upper))
      if (!exposure.manual) {
        exposure.aeCompensation?.let { b.set(CaptureRequest.CONTROL_AE_EXPOSURE_COMPENSATION, it) }
        if (c.aeLockAvailable) b.set(CaptureRequest.CONTROL_AE_LOCK, lock)
      }
    }
    if (c.continuousFocus) b.set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_VIDEO)
    b.set(CaptureRequest.CONTROL_AWB_MODE, CameraMetadata.CONTROL_AWB_MODE_AUTO)
    if (c.awbLockAvailable) b.set(CaptureRequest.CONTROL_AWB_LOCK, lock)
    if (c.noiseReductionOff) b.set(CaptureRequest.NOISE_REDUCTION_MODE, CameraMetadata.NOISE_REDUCTION_MODE_OFF)
    if (c.edgeOff) b.set(CaptureRequest.EDGE_MODE, CameraMetadata.EDGE_MODE_OFF)
    b.set(CaptureRequest.FLASH_MODE, CameraMetadata.FLASH_MODE_OFF)
    return b
  }

  private fun repeat(lock: Boolean): Boolean {
    val s = session ?: return false
    return try {
      val b = request(lock) ?: return false
      s.setRepeatingRequest(b.build(), null, camera)
      true
    } catch (e: CameraAccessException) {
      Log.w(TAG, "The camera refused the request", e)
      false
    } catch (e: IllegalStateException) {
      false
    } catch (e: IllegalArgumentException) {
      Log.w(TAG, "The camera refused a setting", e)
      false
    }
  }

  /** After the warm up: exposure, white balance and focus locked */
  private fun lock() {
    if (locked || session == null) return
    locked = true
    repeat(lock = true)
    if (caps?.continuousFocus == true) {
      try {
        val b = request(lock = true) ?: return
        b.set(CaptureRequest.CONTROL_AF_TRIGGER, CameraMetadata.CONTROL_AF_TRIGGER_START)
        session?.capture(b.build(), null, camera)
      } catch (e: Exception) {
        Log.w(TAG, "The focus could not be locked", e)
      }
    }
    Log.i(TAG, "Exposure, focus and white balance locked")
  }

  /** Every frame ready, in order: the luminance plane to the library, then the image closed; never a wait */
  private fun onFrames(r: ImageReader) {
    while (true) {
      val image = try {
        r.acquireNextImage()
      } catch (e: IllegalStateException) {
        null
      } ?: return
      try {
        val plane = image.planes[0]
        sink.submit(plane.buffer, image.width, image.height, plane.rowStride, image.timestamp)
      } catch (e: IllegalStateException) {
        // The reader closed under the frame: the capture is stopping
      } finally {
        image.close()
      }
    }
  }

  /** Stops the capture: no frame reaches the library once this returns (at most about 3 s) */
  fun stop() {
    generation++
    watch.reset()
    // A start still waiting is answered: it was stopped before the camera opened
    answer(
      LightCameraStart(
        status = LightCameraStatus.FAILED,
        textureId = null,
        width = 0,
        height = 0,
        fps = 0,
        previewWidth = 0,
        previewHeight = 0,
        sensorOrientation = 0,
        slow = false,
        manualExposure = false,
      ),
    )
    val cameraThread = cameraThread ?: return
    val done = CountDownLatch(1)
    camera?.post {
      try {
        session?.close()
      } catch (e: Exception) {
        Log.w(TAG, "The capture session did not close cleanly", e)
      }
      session = null
      try {
        device?.close()
      } catch (e: Exception) {
        Log.w(TAG, "The camera did not close cleanly", e)
      }
      device = null
      done.countDown()
    }
    done.await(2, TimeUnit.SECONDS)
    val closed = CountDownLatch(1)
    frameHandler?.post {
      reader?.setOnImageAvailableListener(null, null)
      reader?.close()
      reader = null
      closed.countDown()
    }
    closed.await(1, TimeUnit.SECONDS)
    cameraThread.quitSafely()
    frameThread?.quitSafely()
    this.cameraThread = null
    frameThread = null
    camera = null
    frameHandler = null
  }

  companion object {
    /** Frames in flight in the ImageReader */
    const val MAX_IMAGES = 3
  }
}
