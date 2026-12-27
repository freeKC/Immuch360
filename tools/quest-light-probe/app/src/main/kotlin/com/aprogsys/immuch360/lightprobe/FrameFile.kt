package com.aprogsys.immuch360.lightprobe

import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer

/** The metadata of one saved frame */
data class SavedFrame(val timestampNs: Long, val exposureNs: Long? = null, val iso: Int? = null)

/**
 * Saved luminance frames, for a replay off the headset: frames.y8 holds the frames one after the other, each width x
 * height bytes with no row padding (the camera's row stride is noted, not kept), and frames.json their size and, per
 * frame, the timestamp, the exposure and the ISO the capture result gave.
 */
object FrameFile {
  const val DATA = "frames.y8"
  const val INDEX = "frames.json"
  const val FORMAT = "immuch360-lightprobe-y8"
  const val VERSION = 1L

  class Writer(private val dir: File, val width: Int, val height: Int, private val cameraRowStride: Int) {
    private val frames = ArrayList<SavedFrame>()
    private val out = BufferedOutputStream(FileOutputStream(File(dir.apply { mkdirs() }, DATA)), 1 shl 20)
    private val row = ByteArray(width)
    var droppedBySaver = 0
    private var closed = false

    val count: Int get() = frames.size

    /** The first [width] bytes of each of [height] rows of [rowStride] bytes of [plane], from its position */
    fun add(plane: ByteBuffer, rowStride: Int, frame: SavedFrame) {
      check(!closed) { "the frame file is closed" }
      require(rowStride >= width) { "row stride $rowStride under the width $width" }
      val base = plane.position()
      for (y in 0 until height) {
        val view = plane.duplicate()
        view.position(base + y * rowStride)
        view.get(row, 0, width)
        out.write(row)
      }
      frames.add(frame)
    }

    /**
     * Writes the index and closes the data; the frames saved. [lookup] gives a frame's exposure and ISO by its
     * timestamp when they were not known as it was saved (the capture result can come after the image)
     */
    fun close(lookup: ((Long) -> SavedFrame?)? = null): Int {
      if (closed) return frames.size
      closed = true
      out.close()
      if (lookup != null) {
        for (i in frames.indices) {
          val f = frames[i]
          val found = lookup(f.timestampNs) ?: continue
          frames[i] = f.copy(exposureNs = f.exposureNs ?: found.exposureNs, iso = f.iso ?: found.iso)
        }
      }
      val index = linkedMapOf<String, Any?>(
        "format" to FORMAT,
        "version" to VERSION,
        "width" to width,
        "height" to height,
        "stride" to width,
        "camera_row_stride" to cameraRowStride,
        "count" to frames.size,
        "dropped_by_saver" to droppedBySaver,
        "frames" to frames.map {
          linkedMapOf("t_ns" to it.timestampNs, "exposure_ns" to it.exposureNs, "iso" to it.iso)
        },
      )
      File(dir, INDEX).writeText(Json.write(index) + "\n")
      return frames.size
    }
  }

  /** A saved run, read back; an IllegalArgumentException when [dir] does not hold one */
  class Reader(dir: File) : FrameSource {
    override val width: Int
    override val height: Int
    val frames: List<SavedFrame>
    override val timestampsNs: List<Long>
    private val data = File(dir, DATA)

    init {
      val indexFile = File(dir, INDEX)
      require(indexFile.isFile) { "no $INDEX in $dir" }
      val index = Json.parseObject(indexFile.readText())
      require(index.str("format") == FORMAT) { "$INDEX: not a probe frame file" }
      require(index.long("version") == VERSION) { "$INDEX: version ${index["version"]} unknown" }
      width = index.int("width") ?: throw IllegalArgumentException("$INDEX: no width")
      height = index.int("height") ?: throw IllegalArgumentException("$INDEX: no height")
      require(width in 2..16384 && height in 2..16384) { "$INDEX: size ${width}x$height" }
      require(index.int("stride") == width) { "$INDEX: rows with padding are not read" }
      frames = (index.list("frames") ?: throw IllegalArgumentException("$INDEX: no frames")).map {
        @Suppress("UNCHECKED_CAST")
        val f = it as? Map<String, Any?> ?: throw IllegalArgumentException("$INDEX: a frame is not an object")
        val t = f.long("t_ns") ?: throw IllegalArgumentException("$INDEX: a frame without t_ns")
        SavedFrame(t, f.long("exposure_ns"), f.int("iso"))
      }
      timestampsNs = frames.map { it.timestampNs }
      val expected = width.toLong() * height * frames.size
      require(data.isFile && data.length() == expected) {
        val bytes = if (data.isFile) data.length() else 0
        "$DATA: $bytes bytes, $expected expected for ${frames.size} frames of ${width}x$height"
      }
    }

    override fun load(index: Int, into: ByteBuffer) {
      require(index in frames.indices) { "frame $index of ${frames.size}" }
      val size = width * height
      require(into.capacity() >= size) { "buffer of ${into.capacity()} bytes for a frame of $size" }
      into.clear()
      into.limit(size)
      RandomAccessFile(data, "r").use { file ->
        file.channel.position(index.toLong() * size)
        while (into.hasRemaining()) {
          if (file.channel.read(into) < 0) throw IllegalStateException("$DATA ended inside frame $index")
        }
      }
      into.flip()
    }
  }
}

/** The free space rule of the frame saver: never under 2 GiB free once the frames are written */
object SpaceRule {
  const val MIN_FREE_BYTES = 2L * 1024 * 1024 * 1024

  fun bytesFor(width: Int, height: Int, fps: Int, seconds: Int): Long = width.toLong() * height * fps * seconds

  fun canSave(freeBytes: Long, neededBytes: Long): Boolean = freeBytes - neededBytes >= MIN_FREE_BYTES
}
