package com.aprogsys.immuch360.lightprobe

/**
 * A camera as the picker sees it: its id, its LENS_FACING and Meta's two vendor tags of the passthrough cameras,
 * com.meta.extra_metadata.camera_source (0x80004d00, 0 on the passthrough colour cameras) and
 * com.meta.extra_metadata.position (0x80004d01, 0 the leftmost, 1 the rightmost, from the wearer's point of view).
 * A tag a camera does not carry is null (the avatar camera has neither).
 */
data class CameraDescriptor(val id: String, val lensFacing: Int?, val cameraSource: Int?, val position: Int?)

/**
 * The passthrough camera the probe films with, chosen by Meta's vendor tags only, as Meta asks: never by its id (50
 * and 51 on the headsets seen by others, which may change), never by LENS_FACING (not documented for these cameras),
 * never a camera without the tags. The left one first, else the right one.
 */
object PassthroughCameraPicker {
  /** com.meta.extra_metadata.camera_source of the passthrough colour cameras */
  const val SOURCE_PASSTHROUGH = 0
  const val LEFT = 0
  const val RIGHT = 1

  /** The camera of [prefer] (LEFT or RIGHT) among [cameras], else the other one, null when there is none */
  fun pick(cameras: List<CameraDescriptor>, prefer: Int = LEFT): CameraDescriptor? {
    val passthrough = cameras.filter { it.cameraSource == SOURCE_PASSTHROUGH }
    val other = if (prefer == RIGHT) LEFT else RIGHT
    return passthrough.firstOrNull { it.position == prefer } ?: passthrough.firstOrNull { it.position == other }
  }
}
