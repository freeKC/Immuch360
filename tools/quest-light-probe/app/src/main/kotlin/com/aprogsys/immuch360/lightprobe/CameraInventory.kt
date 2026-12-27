package com.aprogsys.immuch360.lightprobe

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.os.Build
import android.util.Range
import android.util.Rational
import android.util.SizeF

/**
 * Every camera the app is shown, with what Camera2 says of it: the inventory of the probe (study section 6, DO 5). No
 * serial number is read. Run once per permission state (HEADSET_CAMERA alone, then with CAMERA) and per build (the
 * feature optional or required): four inventories.
 */
object CameraInventory {
  const val HEADSET_CAMERA = "horizonos.permission.HEADSET_CAMERA"
  val KEY_CAMERA_SOURCE: CameraCharacteristics.Key<Int> =
    CameraCharacteristics.Key("com.meta.extra_metadata.camera_source", Int::class.javaPrimitiveType!!)
  val KEY_POSITION: CameraCharacteristics.Key<Int> =
    CameraCharacteristics.Key("com.meta.extra_metadata.position", Int::class.javaPrimitiveType!!)

  fun descriptors(manager: CameraManager): List<CameraDescriptor> = manager.cameraIdList.map { id ->
    val c = manager.getCameraCharacteristics(id)
    CameraDescriptor(id, c.get(CameraCharacteristics.LENS_FACING), tag(c, KEY_CAMERA_SOURCE), tag(c, KEY_POSITION))
  }

  fun tag(c: CameraCharacteristics, key: CameraCharacteristics.Key<Int>): Int? = try {
    c.get(key)
  } catch (e: Exception) {
    null
  }

  fun caps(c: CameraCharacteristics): CameraCaps {
    val map = c.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
    val yuv = map?.getOutputSizes(ImageFormat.YUV_420_888).orEmpty().map {
      YuvSize(Size(it.width, it.height), map!!.getOutputMinFrameDuration(ImageFormat.YUV_420_888, it))
    }
    val capabilities = c.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES)?.toList().orEmpty()
    return CameraCaps(
      yuvSizes = yuv,
      aeFpsRanges = c.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)
        ?.map { FpsRange(it.lower, it.upper) }
        .orEmpty(),
      aeModes = c.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_MODES)?.toList().orEmpty(),
      manualSensor = CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_SENSOR in capabilities,
      aeLockAvailable = c.get(CameraCharacteristics.CONTROL_AE_LOCK_AVAILABLE) == true,
      aeCompensationRange = c.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_RANGE)?.let { it.lower to it.upper },
      aeCompensationStepEv = c.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_STEP)?.toDouble(),
      exposureRangeNs = c.get(CameraCharacteristics.SENSOR_INFO_EXPOSURE_TIME_RANGE)?.let { it.lower to it.upper },
      isoRange = c.get(CameraCharacteristics.SENSOR_INFO_SENSITIVITY_RANGE)?.let { it.lower to it.upper },
    )
  }

  /** The inventory, as the map written to inventory.json */
  fun take(context: Context, run: String, variant: String): Map<String, Any?> {
    val manager = context.getSystemService(CameraManager::class.java)
    val pm = context.packageManager
    val cameras = mutableListOf<Any?>()
    var listError: String? = null
    val ids = try {
      manager.cameraIdList.toList()
    } catch (e: Exception) {
      listError = e.toString()
      emptyList()
    }
    for (id in ids) {
      cameras.add(
        try {
          camera(id, manager.getCameraCharacteristics(id))
        } catch (e: Exception) {
          linkedMapOf("id" to id, "error" to e.toString())
        },
      )
    }
    val descriptors = try {
      descriptors(manager)
    } catch (e: Exception) {
      emptyList()
    }
    val chosen = PassthroughCameraPicker.pick(descriptors)
    return linkedMapOf(
      "format" to ProbeLog.FORMAT,
      "kind" to "inventory",
      "run" to run,
      "variant" to variant,
      "package" to context.packageName,
      "os" to linkedMapOf(
        "sdk" to Build.VERSION.SDK_INT,
        "release" to Build.VERSION.RELEASE,
        "incremental" to Build.VERSION.INCREMENTAL,
        "display" to Build.DISPLAY,
        "id" to Build.ID,
        "manufacturer" to Build.MANUFACTURER,
        "model" to Build.MODEL,
        "product" to Build.PRODUCT,
        "device" to Build.DEVICE,
      ),
      "permissions" to linkedMapOf(
        "camera" to granted(context, Manifest.permission.CAMERA),
        "headset_camera" to granted(context, HEADSET_CAMERA),
        "headset_camera_defined" to permissionInfo(pm, HEADSET_CAMERA),
      ),
      "features" to pm.systemAvailableFeatures.mapNotNull { it.name }.sorted(),
      "camera_count" to ids.size,
      "list_error" to listError,
      "passthrough" to linkedMapOf(
        "chosen_id" to chosen?.id,
        "left" to descriptors.firstOrNull { it.cameraSource == 0 && it.position == PassthroughCameraPicker.LEFT }?.id,
        "right" to descriptors.firstOrNull { it.cameraSource == 0 && it.position == PassthroughCameraPicker.RIGHT }?.id,
      ),
      "cameras" to cameras,
    )
  }

  fun granted(context: Context, permission: String): Boolean =
    context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

  private fun permissionInfo(pm: PackageManager, name: String): Any? = try {
    val info = pm.getPermissionInfo(name, 0)
    linkedMapOf(
      "protection" to info.protection,
      "runtime" to (info.protection == android.content.pm.PermissionInfo.PROTECTION_DANGEROUS),
      "group" to info.group,
    )
  } catch (e: PackageManager.NameNotFoundException) {
    false
  }

  private fun camera(id: String, c: CameraCharacteristics): Map<String, Any?> {
    val map = c.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
    fun outputs(format: Int): List<Any?> = try {
      map?.getOutputSizes(format).orEmpty().map {
        linkedMapOf(
          "size" to "${it.width}x${it.height}",
          "min_frame_ns" to map!!.getOutputMinFrameDuration(format, it),
          "stall_ns" to map.getOutputStallDuration(format, it),
        )
      }
    } catch (e: Exception) {
      listOf(e.toString())
    }
    val privateSizes = try {
      map?.getOutputSizes(SurfaceTexture::class.java).orEmpty().map { "${it.width}x${it.height}" }
    } catch (e: Exception) {
      emptyList()
    }
    val vendor = linkedMapOf<String, Any?>()
    for (key in c.keys) {
      if (key.name.startsWith("android.")) continue
      vendor[key.name] = try {
        value(c.get(key))
      } catch (e: Exception) {
        e.toString()
      }
    }
    for (key in listOf(KEY_CAMERA_SOURCE, KEY_POSITION)) {
      if (key.name !in vendor) vendor[key.name] = tag(c, key)
    }
    return linkedMapOf(
      "id" to id,
      "lens_facing" to c.get(CameraCharacteristics.LENS_FACING),
      "meta_camera_source" to tag(c, KEY_CAMERA_SOURCE),
      "meta_position" to tag(c, KEY_POSITION),
      "hardware_level" to c.get(CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL),
      "capabilities" to value(c.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES)),
      "sensor_orientation" to c.get(CameraCharacteristics.SENSOR_ORIENTATION),
      "timestamp_source" to c.get(CameraCharacteristics.SENSOR_INFO_TIMESTAMP_SOURCE),
      "ae_modes" to value(c.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_MODES)),
      "ae_fps_ranges" to value(c.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)),
      "ae_compensation_range" to value(c.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_RANGE)),
      "ae_compensation_step" to value(c.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_STEP)),
      "ae_lock_available" to c.get(CameraCharacteristics.CONTROL_AE_LOCK_AVAILABLE),
      "awb_lock_available" to c.get(CameraCharacteristics.CONTROL_AWB_LOCK_AVAILABLE),
      "antibanding_modes" to value(c.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_ANTIBANDING_MODES)),
      "af_modes" to value(c.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)),
      "awb_modes" to value(c.get(CameraCharacteristics.CONTROL_AWB_AVAILABLE_MODES)),
      "exposure_time_range_ns" to value(c.get(CameraCharacteristics.SENSOR_INFO_EXPOSURE_TIME_RANGE)),
      "sensitivity_range" to value(c.get(CameraCharacteristics.SENSOR_INFO_SENSITIVITY_RANGE)),
      "max_analog_sensitivity" to c.get(CameraCharacteristics.SENSOR_MAX_ANALOG_SENSITIVITY),
      "max_frame_duration_ns" to c.get(CameraCharacteristics.SENSOR_INFO_MAX_FRAME_DURATION),
      "noise_reduction_modes" to value(c.get(CameraCharacteristics.NOISE_REDUCTION_AVAILABLE_NOISE_REDUCTION_MODES)),
      "edge_modes" to value(c.get(CameraCharacteristics.EDGE_AVAILABLE_EDGE_MODES)),
      "lens" to linkedMapOf(
        "focal_lengths_mm" to value(c.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)),
        "apertures" to value(c.get(CameraCharacteristics.LENS_INFO_AVAILABLE_APERTURES)),
        "min_focus_distance" to c.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE),
        "hyperfocal_distance" to c.get(CameraCharacteristics.LENS_INFO_HYPERFOCAL_DISTANCE),
        "focus_calibration" to c.get(CameraCharacteristics.LENS_INFO_FOCUS_DISTANCE_CALIBRATION),
        "intrinsics" to value(c.get(CameraCharacteristics.LENS_INTRINSIC_CALIBRATION)),
        "distortion" to value(c.get(CameraCharacteristics.LENS_DISTORTION)),
        "pose_translation" to value(c.get(CameraCharacteristics.LENS_POSE_TRANSLATION)),
        "pose_rotation" to value(c.get(CameraCharacteristics.LENS_POSE_ROTATION)),
        "pose_reference" to c.get(CameraCharacteristics.LENS_POSE_REFERENCE),
      ),
      "sensor" to linkedMapOf(
        "pixel_array" to value(c.get(CameraCharacteristics.SENSOR_INFO_PIXEL_ARRAY_SIZE)),
        "active_array" to value(c.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)),
        "physical_size_mm" to value(c.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)),
      ),
      "outputs" to linkedMapOf(
        "YUV_420_888" to outputs(ImageFormat.YUV_420_888),
        "PRIVATE" to outputs(ImageFormat.PRIVATE),
        "surface_texture" to privateSizes,
      ),
      "physical_ids" to try {
        c.physicalCameraIds.toList()
      } catch (e: Exception) {
        emptyList<String>()
      },
      "request_keys" to c.availableCaptureRequestKeys.map { it.name },
      "result_keys" to c.availableCaptureResultKeys.map { it.name },
      "vendor" to vendor,
    )
  }

  /** A Camera2 value as JSON: arrays and ranges as lists, sizes as WxH */
  fun value(v: Any?): Any? = when (v) {
    null -> null
    is Int, is Long, is Boolean, is String, is Double -> v
    is Float -> v.toDouble()
    is Byte -> v.toInt()
    is IntArray -> v.toList()
    is LongArray -> v.toList()
    is FloatArray -> v.map { it.toDouble() }
    is DoubleArray -> v.toList()
    is BooleanArray -> v.toList()
    is ByteArray -> v.map { it.toInt() }
    is Array<*> -> v.map { value(it) }
    is Range<*> -> listOf(value(v.lower), value(v.upper))
    is Rational -> v.toDouble()
    is android.util.Size -> "${v.width}x${v.height}"
    is SizeF -> listOf(v.width.toDouble(), v.height.toDouble())
    is Rect -> listOf(v.left, v.top, v.right, v.bottom)
    else -> v.toString()
  }
}
