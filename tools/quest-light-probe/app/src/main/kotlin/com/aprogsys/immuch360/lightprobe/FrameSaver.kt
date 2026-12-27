package com.aprogsys.immuch360.lightprobe

import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * Saves the luminance of the camera's frames for [maxFrames] frames into a FrameFile, off the frame thread: each frame
 * is copied into a buffer of a small pool and written by a thread of its own, so that the camera is never held by the
 * storage; a frame that finds the pool empty is dropped and counted (dropped_by_saver in frames.json). The caller
 * checks the free space with SpaceRule first.
 */
class FrameSaver(
  dir: File,
  private val width: Int,
  private val height: Int,
  rowStride: Int,
  private val maxFrames: Int,
) {
  private val writer = FrameFile.Writer(dir, width, height, rowStride)
  private val free = ArrayBlockingQueue<ByteArray>(POOL)
  private val full = ArrayBlockingQueue<Pair<ByteArray, Long>>(POOL)
  private var offered = 0

  @Volatile private var stopping = false
  private val thread = Thread({ drain() }, "probe frame saver")

  init {
    repeat(POOL) { free.add(ByteArray(width * height)) }
    thread.start()
  }

  val saved: Int get() = writer.count
  val dropped: Int get() = writer.droppedBySaver
  val finished: Boolean get() = offered >= maxFrames

  /** Called on the frame thread: the frame copied if a buffer is free, else counted as dropped */
  fun offer(plane: ByteBuffer, rowStride: Int, timestampNs: Long) {
    if (offered >= maxFrames || stopping) return
    offered++
    val bytes = free.poll()
    if (bytes == null) {
      writer.droppedBySaver++
      return
    }
    val base = plane.position()
    for (y in 0 until height) {
      val view = plane.duplicate()
      view.position(base + y * rowStride)
      view.get(bytes, y * width, width)
    }
    full.add(bytes to timestampNs)
  }

  private fun drain() {
    while (true) {
      val item = full.poll(100, TimeUnit.MILLISECONDS)
      if (item == null) {
        if (stopping) return
        continue
      }
      writer.add(ByteBuffer.wrap(item.first), width, SavedFrame(item.second))
      free.add(item.first)
    }
  }

  /** Waits for the frames in the pool to be written, then writes the index; the frames saved */
  fun close(lookup: (Long) -> SavedFrame?): Int {
    stopping = true
    thread.join(30_000)
    return writer.close(lookup)
  }

  companion object {
    const val POOL = 24
  }
}
