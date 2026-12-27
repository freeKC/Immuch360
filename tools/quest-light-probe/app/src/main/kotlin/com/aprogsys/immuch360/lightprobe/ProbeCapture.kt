package com.aprogsys.immuch360.lightprobe

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.ImageFormat
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.TotalCaptureResult
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import android.util.Range
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong

/** What a frame of the camera is handed to: the receiver, the frame saver */
fun interface FrameConsumer {
  fun onFrame(plane: ByteBuffer, width: Int, height: Int, rowStride: Int, timestampNs: Long)
}

/**
 * One capture of the probe: Camera2 on the chosen camera, an ImageReader of YUV_420_888 frames of the entry's size
 * (maxImages 3, as the app's receivers, no preview output), one repeating request of the entry's rate and exposure.
 * Every capture result is kept (timestamp, exposure, sensitivity, frame duration, AE state), every image's timestamp
 * and mean luminance, and the luminance plane goes to [consumer] then the image is closed at once. Device only: proven
 * on the headset, not in the JVM tests.
 */
class ProbeCapture(
  context: Context,
  private val cameraId: String,
  private val entry: MatrixEntry,
  private val consumer: FrameConsumer?,
  private val event: (String) -> Unit,
) {
  private val manager = context.getSystemService(CameraManager::class.java)
  private val characteristics = manager.getCameraCharacteristics(cameraId)
  private var cameraThread: HandlerThread? = null
  private var frameThread: HandlerThread? = null
  private var cameraHandler: Handler? = null
  private var frameHandler: Handler? = null
  private var device: CameraDevice? = null
  private var session: CameraCaptureSession? = null
  private var reader: ImageReader? = null

  private class ResultMeta(val exposureNs: Long?, val iso: Int?, val frameDurationNs: Long?, val aeState: Int?)

  private val results = ConcurrentHashMap<Long, ResultMeta>()
  private val images = ConcurrentHashMap<Long, Double>()
  val frames = AtomicLong()

  @Volatile var lastExposureNs: Long? = null
    private set

  @Volatile var lastIso: Int? = null
    private set

  @Volatile var lockFromNs: Long? = null
    private set

  @Volatile var template: Template? = null
    private set

  @Volatile var error: String? = null
    private set

  @Volatile var disconnected = false
    private set

  /** The names of the keys of the first capture result that are not android.* (Meta's, if any) */
  @Volatile var vendorResultKeys: List<String> = emptyList()
    private set

  @Volatile var rollingShutterSkewNs: Long? = null
    private set

  /** Opens the camera and starts the repeating request; false with [error] set when it cannot */
  @SuppressLint("MissingPermission")
  fun start(timeoutMs: Long = 6_000): Boolean {
    val ct = HandlerThread("probe camera").also { it.start() }
    val ft = HandlerThread("probe frames").also { it.start() }
    cameraThread = ct
    frameThread = ft
    val ch = Handler(ct.looper)
    val fh = Handler(ft.looper)
    cameraHandler = ch
    frameHandler = fh
    val r = ImageReader.newInstance(entry.size.width, entry.size.height, ImageFormat.YUV_420_888, MAX_IMAGES)
    r.setOnImageAvailableListener({ onImages(it) }, fh)
    reader = r
    val opened = CountDownLatch(1)
    try {
      manager.openCamera(
        cameraId,
        object : CameraDevice.StateCallback() {
          override fun onOpened(d: CameraDevice) {
            device = d
            event("camera $cameraId opened")
            opened.countDown()
          }

          override fun onDisconnected(d: CameraDevice) {
            disconnected = true
            event("camera $cameraId disconnected")
            d.close()
            if (device === d) device = null
            opened.countDown()
          }

          override fun onError(d: CameraDevice, code: Int) {
            error = "camera error $code"
            disconnected = true
            event("camera $cameraId error $code")
            d.close()
            if (device === d) device = null
            opened.countDown()
          }

          override fun onClosed(d: CameraDevice) {
            event("camera $cameraId closed")
          }
        },
        ch,
      )
    } catch (e: Exception) {
      error = "openCamera: $e"
      return false
    }
    if (!opened.await(timeoutMs, TimeUnit.MILLISECONDS)) {
      error = "the camera did not open in $timeoutMs ms"
      return false
    }
    val d = device ?: return false.also { if (error == null) error = "the camera closed while opening" }
    val configured = CountDownLatch(1)
    try {
      @Suppress("DEPRECATION")
      d.createCaptureSession(
        listOf(r.surface),
        object : CameraCaptureSession.StateCallback() {
          override fun onConfigured(s: CameraCaptureSession) {
            session = s
            configured.countDown()
          }

          override fun onConfigureFailed(s: CameraCaptureSession) {
            error = "the capture session was refused for ${entry.size}"
            configured.countDown()
          }

          override fun onClosed(s: CameraCaptureSession) {
            event("capture session closed")
          }
        },
        ch,
      )
    } catch (e: Exception) {
      error = "createCaptureSession: $e"
      return false
    }
    if (!configured.await(timeoutMs, TimeUnit.MILLISECONDS)) {
      error = "the capture session was not configured in $timeoutMs ms"
      return false
    }
    if (session == null) return false
    var t: Template? = ProbePlan.TEMPLATES.first()
    while (t != null) {
      if (repeat(t, lock = false)) {
        template = t
        break
      }
      event("template $t refused")
      t = ProbePlan.nextTemplate(t)
    }
    if (template == null) {
      error = error ?: "every template was refused"
      return false
    }
    if (entry.exposure.kind == ExposureKind.COMPENSATED_LOCK && entry.exposure.lock) {
      ch.postDelayed({ if (repeat(template!!, lock = true)) event("AE lock asked") }, ProbePlan.WARMUP_MS)
    }
    return true
  }

  private fun request(t: Template, lock: Boolean): CaptureRequest? {
    val d = device ?: return null
    val r = reader ?: return null
    val kind = if (t == Template.RECORD) CameraDevice.TEMPLATE_RECORD else CameraDevice.TEMPLATE_PREVIEW
    val b = d.createCaptureRequest(kind)
    b.addTarget(r.surface)
    b.set(CaptureRequest.CONTROL_MODE, CameraMetadata.CONTROL_MODE_AUTO)
    val e = entry.exposure
    when (e.kind) {
      ExposureKind.MANUAL -> {
        b.set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_OFF)
        e.exposureNs?.let { b.set(CaptureRequest.SENSOR_EXPOSURE_TIME, it) }
        e.iso?.let { b.set(CaptureRequest.SENSOR_SENSITIVITY, it) }
        b.set(CaptureRequest.SENSOR_FRAME_DURATION, 1_000_000_000L / entry.fps.upper)
      }
      ExposureKind.AUTO, ExposureKind.COMPENSATED_LOCK -> {
        b.set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_ON)
        b.set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, Range(entry.fps.lower, entry.fps.upper))
        if (e.kind == ExposureKind.COMPENSATED_LOCK) {
          e.compensation?.let { b.set(CaptureRequest.CONTROL_AE_EXPOSURE_COMPENSATION, it) }
          if (e.lock) b.set(CaptureRequest.CONTROL_AE_LOCK, lock)
        }
      }
    }
    // As the app's receivers: no denoising or sharpening where the camera can leave them out
    val nr = characteristics.get(CameraCharacteristics.NOISE_REDUCTION_AVAILABLE_NOISE_REDUCTION_MODES)?.toList()
    if (CameraMetadata.NOISE_REDUCTION_MODE_OFF in nr.orEmpty()) {
      b.set(CaptureRequest.NOISE_REDUCTION_MODE, CameraMetadata.NOISE_REDUCTION_MODE_OFF)
    }
    val edge = characteristics.get(CameraCharacteristics.EDGE_AVAILABLE_EDGE_MODES)?.toList().orEmpty()
    if (CameraMetadata.EDGE_MODE_OFF in edge) b.set(CaptureRequest.EDGE_MODE, CameraMetadata.EDGE_MODE_OFF)
    return b.build()
  }

  private fun repeat(t: Template, lock: Boolean): Boolean {
    val s = session ?: return false
    return try {
      val req = request(t, lock) ?: return false
      s.setRepeatingRequest(req, callback, cameraHandler)
      true
    } catch (e: Exception) {
      Log.w(ProbeLog.TAG, "request with $t refused", e)
      error = "setRepeatingRequest($t): $e"
      false
    }
  }

  private val callback = object : CameraCaptureSession.CaptureCallback() {
    override fun onCaptureCompleted(s: CameraCaptureSession, request: CaptureRequest, result: TotalCaptureResult) {
      val ts = result.get(CaptureResult.SENSOR_TIMESTAMP) ?: return
      val exposure = result.get(CaptureResult.SENSOR_EXPOSURE_TIME)
      val iso = result.get(CaptureResult.SENSOR_SENSITIVITY)
      if (results.size < MAX_RECORDS) {
        val duration = result.get(CaptureResult.SENSOR_FRAME_DURATION)
        results[ts] = ResultMeta(exposure, iso, duration, result.get(CaptureResult.CONTROL_AE_STATE))
      }
      if (exposure != null) lastExposureNs = exposure
      if (iso != null) lastIso = iso
      if (lockFromNs == null && request.get(CaptureRequest.CONTROL_AE_LOCK) == true) lockFromNs = ts
      if (vendorResultKeys.isEmpty()) {
        vendorResultKeys = result.keys.map { it.name }.filterNot { it.startsWith("android.") }
          .ifEmpty { listOf("none") }
        rollingShutterSkewNs = result.get(CaptureResult.SENSOR_ROLLING_SHUTTER_SKEW)
      }
    }
  }

  private fun onImages(r: ImageReader) {
    while (true) {
      val image = try {
        r.acquireNextImage()
      } catch (e: IllegalStateException) {
        null
      } ?: return
      try {
        val plane = image.planes[0]
        val buffer = plane.buffer
        if (images.size < MAX_RECORDS) {
          images[image.timestamp] = meanLuma(buffer, image.width, image.height, plane.rowStride)
        }
        frames.incrementAndGet()
        consumer?.onFrame(buffer, image.width, image.height, plane.rowStride, image.timestamp)
      } catch (e: IllegalStateException) {
        // The reader closed under the frame: the capture is stopping
      } finally {
        image.close()
      }
    }
  }

  /** The frames so far: one record per image, with its capture result when there is one */
  fun records(): List<FrameRecord> = images.entries.map { (ts, luma) ->
    val r = results[ts]
    FrameRecord(ts, r?.exposureNs, r?.iso, r?.frameDurationNs, r?.aeState, luma)
  }

  fun summary(): FrameSummary = FrameStats.of(records(), lockFromNs)

  /** The capture result of the frame [timestampNs], as saved with the frame */
  fun saved(timestampNs: Long): SavedFrame =
    results[timestampNs].let { SavedFrame(timestampNs, it?.exposureNs, it?.iso) }

  fun stop() {
    val ch = cameraHandler ?: return
    val done = CountDownLatch(1)
    ch.post {
      try {
        session?.stopRepeating()
      } catch (e: Exception) {
        // Already closed
      }
      try {
        session?.close()
      } catch (e: Exception) {
        Log.w(ProbeLog.TAG, "the capture session did not close cleanly", e)
      }
      session = null
      try {
        device?.close()
      } catch (e: Exception) {
        Log.w(ProbeLog.TAG, "the camera did not close cleanly", e)
      }
      device = null
      done.countDown()
    }
    done.await(3, TimeUnit.SECONDS)
    val closed = CountDownLatch(1)
    frameHandler?.post {
      reader?.setOnImageAvailableListener(null, null)
      reader?.close()
      reader = null
      closed.countDown()
    }
    closed.await(2, TimeUnit.SECONDS)
    cameraThread?.quitSafely()
    frameThread?.quitSafely()
    cameraHandler = null
    frameHandler = null
    cameraThread = null
    frameThread = null
  }

  companion object {
    const val MAX_IMAGES = 3
    const val MAX_RECORDS = 120_000

    /** The mean of one pixel in 16 each way of the luminance plane */
    fun meanLuma(buffer: ByteBuffer, width: Int, height: Int, rowStride: Int): Double {
      var sum = 0L
      var n = 0
      val base = buffer.position()
      var y = 0
      while (y < height) {
        var x = 0
        val row = base + y * rowStride
        while (x < width) {
          sum += buffer.get(row + x).toInt() and 0xff
          n++
          x += 16
        }
        y += 16
      }
      return if (n == 0) 0.0 else sum.toDouble() / n
    }
  }
}
