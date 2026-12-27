package com.aprogsys.immuch360.lightprobe

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * The camera the probe films with, from fake characteristics: Meta's vendor tags decide, never the id or LENS_FACING
 */
class PassthroughCameraPickerTest {
  private val back = 1
  private val front = 0
  private val avatar = CameraDescriptor("1", front, null, null)
  private val left = CameraDescriptor("50", back, 0, 0)
  private val right = CameraDescriptor("51", back, 0, 1)

  @Test
  fun `the left passthrough camera of a Quest 3 list, whatever the order`() {
    assertEquals("50", PassthroughCameraPicker.pick(listOf(avatar, left, right))?.id)
    assertEquals("50", PassthroughCameraPicker.pick(listOf(right, avatar, left))?.id)
  }

  @Test
  fun `the right one when the left one is not listed, or when asked`() {
    assertEquals("51", PassthroughCameraPicker.pick(listOf(avatar, right))?.id)
    assertEquals("51", PassthroughCameraPicker.pick(listOf(avatar, left, right), PassthroughCameraPicker.RIGHT)?.id)
    assertEquals("50", PassthroughCameraPicker.pick(listOf(avatar, left), PassthroughCameraPicker.RIGHT)?.id)
  }

  @Test
  fun `by the tags, never by the id`() {
    val swapped = listOf(CameraDescriptor("50", back, 0, 1), CameraDescriptor("51", back, 0, 0))
    assertEquals("51", PassthroughCameraPicker.pick(swapped)?.id)
    val otherIds = listOf(CameraDescriptor("0", back, 0, 1), CameraDescriptor("7", back, 0, 0))
    assertEquals("7", PassthroughCameraPicker.pick(otherIds)?.id)
  }

  @Test
  fun `LENS_FACING is ignored both ways`() {
    val frontTagged = CameraDescriptor("50", front, 0, 0)
    val externalTagged = CameraDescriptor("60", 2, 0, 0)
    assertEquals("50", PassthroughCameraPicker.pick(listOf(frontTagged))?.id)
    assertEquals("60", PassthroughCameraPicker.pick(listOf(externalTagged))?.id)
    assertNull(PassthroughCameraPicker.pick(listOf(CameraDescriptor("0", back, null, null), CameraDescriptor("1", front, null, null))))
  }

  @Test
  fun `never a camera without the tag, nor another source, nor one without a position`() {
    assertNull(PassthroughCameraPicker.pick(listOf(avatar)))
    assertNull(PassthroughCameraPicker.pick(listOf(CameraDescriptor("50", back, 1, 0), CameraDescriptor("51", back, 2, 1))))
    assertNull(PassthroughCameraPicker.pick(listOf(CameraDescriptor("50", back, 0, null))))
    assertNull(PassthroughCameraPicker.pick(listOf(CameraDescriptor("50", back, null, 0))))
  }

  @Test
  fun `null when no camera is listed at all`() {
    assertNull(PassthroughCameraPicker.pick(emptyList()))
  }
}
