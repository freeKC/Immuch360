package app.alextran.immich.lightlink

import com.vorqalux.sdk.internal.RxNative
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicLong

/**
 * Where every frame of the receiving camera goes (lot VQ3-ANDROID-RX), and the replay of states of the tests too: the
 * luminance plane, from a direct buffer, handed to the receiver Dart opened, by its handle, through
 * RxNative.nativeSubmitFrame of VORQALUX's library (one instance with the one Dart opened, proven by lot VQ2). The
 * library copies the plane and returns at once; a frame its queue cannot take (VQ_E_QUEUE_FULL) is lost and counted,
 * never waited for. Kotlin never opens a receiver of its own: the handle is Dart's.
 */
internal class LightFrameSink(private val handle: Long) {
  val frames = AtomicLong()
  val accepted = AtomicLong()
  val queueFull = AtomicLong()
  val refused = AtomicLong()

  /** The frame numbers given to the library, counted on the thread that submits */
  private var frameNumber = 0L

  /**
   * One frame: [plane] holds [height] rows of [rowStride] bytes, the first [width] of each being the luminance; called
   * from one thread at a time (the camera's frame thread, or the replay's). The status of vorqalux.h
   */
  fun submit(plane: ByteBuffer, width: Int, height: Int, rowStride: Int, timestampNs: Long): Int {
    frames.incrementAndGet()
    val status = RxNative.nativeSubmitFrame(handle, plane, width, height, rowStride, timestampNs, frameNumber++, PRESENT)
    when {
      status >= 0 -> accepted.incrementAndGet()
      status == QUEUE_FULL -> queueFull.incrementAndGet()
      else -> refused.incrementAndGet()
    }
    return status
  }

  fun counts(): LightCameraCounts =
    LightCameraCounts(frames = frames.get(), accepted = accepted.get(), queueFull = queueFull.get(), refused = refused.get())

  companion object {
    /** VQRX_FRAME_HAS_TIMESTAMP | VQRX_FRAME_HAS_FRAME_NUMBER of vorqalux.h */
    const val PRESENT = 3

    /** VQ_E_QUEUE_FULL of vorqalux.h: the frame was dropped and counted, not fatal */
    const val QUEUE_FULL = -9
  }
}
