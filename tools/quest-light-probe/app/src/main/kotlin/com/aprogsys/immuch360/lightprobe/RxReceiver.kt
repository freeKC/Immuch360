package com.aprogsys.immuch360.lightprobe

import com.vorqalux.sdk.internal.RxNative
import java.io.File
import java.nio.ByteBuffer

/**
 * A receiver of VORQALUX's library opened by the probe itself through RxNative (probe only: in the app the handle is
 * Dart's), manual consent, on a store folder of its own; the same calls as the app's LightFrameSink for the frames.
 * Also loaded by the JVM tests from the library of the Linux desktop build, whose JNI functions are the same.
 */
class RxReceiver private constructor(private val handle: Long) : Receiver, FrameSink, AutoCloseable {
  @Volatile private var open = true

  override fun submit(
    plane: ByteBuffer,
    width: Int,
    height: Int,
    rowStride: Int,
    timestampNs: Long,
    frameNumber: Long,
  ): Int = if (!open) {
    CLOSED
  } else {
    RxNative.nativeSubmitFrame(handle, plane, width, height, rowStride, timestampNs, frameNumber, PRESENT)
  }

  override fun pendingOffer(): RxOffer? {
    val id = ByteArray(32)
    val sha = ByteArray(32)
    val numbers = LongArray(3)
    val name = RxNative.nativePendingOffer(handle, id, sha, numbers) ?: return null
    return RxOffer(id, sha, numbers[0], numbers[1].toInt(), name)
  }

  override fun confirm(sessionId: ByteArray): Int = RxNative.nativeConfirm(handle, sessionId)

  override fun progress(): RxProgress? {
    val v = LongArray(11)
    if (RxNative.nativeProgress(handle, v) < 0) return null
    return RxProgress(
      state = v[0].toInt(),
      flags = v[1],
      chunkCount = v[2].toInt(),
      chunksVerified = v[3].toInt(),
      fileSize = v[4],
      verifiedBytes = v[5],
      framesSubmitted = v[8],
      framesAccepted = v[9],
      framesProcessed = v[10],
    )
  }

  override fun snapshotJson(): String? = RxNative.nativeSnapshotJson(handle)

  override fun complete(): RxCompletion? {
    val v = LongArray(2)
    val sha = ByteArray(32)
    val id = ByteArray(32)
    if (RxNative.nativeFinalize(handle, v, sha, id) < 0) return null
    return RxCompletion(v[0].toInt(), v[1], sha)
  }

  fun finalPath(): String? = RxNative.nativeFinalPath(handle)

  fun lastError(): String? = RxNative.nativeLastError()

  override fun close() {
    if (!open) return
    open = false
    RxNative.nativeDestroy(handle)
  }

  companion object {
    /** VQRX_FRAME_HAS_TIMESTAMP | VQRX_FRAME_HAS_FRAME_NUMBER */
    const val PRESENT = 3

    /** VQ_E_CLOSED */
    const val CLOSED = -6
    const val ABI_MAJOR = 3
    const val ABI_MINOR = 0
    const val DISK_BUDGET = 512L * 1024 * 1024

    /** The app's cap (light_link.dart) */
    const val MAX_FILE_SIZE = 100L * 1024 * 1024

    @Volatile private var loaded: Result<Unit>? = null

    /** Loads libvorqalux_rx (from [dir] when given, the JVM tests) and checks its ABI; the error, never thrown */
    @Synchronized
    fun load(dir: File? = null): Result<Unit> {
      loaded?.let { return it }
      val result = runCatching {
        if (dir != null) {
          System.load(File(dir, System.mapLibraryName("vorqalux_rx")).absolutePath)
        } else {
          System.loadLibrary("vorqalux_rx")
        }
        val status = RxNative.nativeCheckAbi(ABI_MAJOR, ABI_MINOR)
        check(status == 0) { "ABI ${RxNative.nativeAbiVersion()}: ${RxNative.nativeLastError()}" }
      }
      loaded = result
      return result
    }

    fun abiVersion(): Int = RxNative.nativeAbiVersion()

    fun engineInfoJson(): String? = RxNative.nativeEngineInfoJson()

    /** Opens the store [dir] (created when missing); an IllegalStateException with the library's reason */
    fun open(dir: File): RxReceiver {
      dir.mkdirs()
      val h = RxNative.nativeOpen(dir.path, 0, DISK_BUDGET, MAX_FILE_SIZE, null, null)
      check(h > 0) { "nativeOpen returned $h: ${RxNative.nativeLastError()}" }
      return RxReceiver(h)
    }
  }
}
