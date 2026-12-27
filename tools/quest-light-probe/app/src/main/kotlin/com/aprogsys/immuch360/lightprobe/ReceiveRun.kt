package com.aprogsys.immuch360.lightprobe

/** Where the probe's frames go: the receiving library (RxReceiver), or a test's fake. The status of vorqalux.h */
interface FrameSink {
  fun submit(
    plane: java.nio.ByteBuffer,
    width: Int,
    height: Int,
    rowStride: Int,
    timestampNs: Long,
    frameNumber: Long,
  ): Int

  companion object {
    const val OK = 0
    const val SKIPPED = 3

    /** VQ_E_QUEUE_FULL: the frame was dropped and counted, not fatal */
    const val QUEUE_FULL = -9
  }
}

/** A file the sender offers (vqrx_offer) */
class RxOffer(val sessionId: ByteArray, val sha256: ByteArray, val size: Long, val chunkCount: Int, val name: String)

/** nativeProgress, the values the probe reads */
data class RxProgress(
  val state: Int,
  val flags: Long,
  val chunkCount: Int,
  val chunksVerified: Int,
  val fileSize: Long,
  val verifiedBytes: Long,
  val framesSubmitted: Long,
  val framesAccepted: Long,
  val framesProcessed: Long,
) {
  val complete: Boolean get() = state == STATE_COMPLETE

  companion object {
    const val STATE_SEARCHING = 1
    const val STATE_RECEIVING = 4
    const val STATE_COMPLETE = 6
    const val STATE_ERROR = 9
  }
}

/** nativeFinalize: VQRX_RESULT_* and the SHA-256 read back from the published file (zeros when none) */
class RxCompletion(val status: Int, val size: Long, val sha256: ByteArray) {
  val passed: Boolean get() = status == RESULT_PASS

  companion object {
    const val RESULT_PASS = 1
    const val RESULT_NOTHING_RECEIVED = 6
  }
}

/** The receiving library as the receive run uses it */
interface Receiver {
  fun pendingOffer(): RxOffer?

  fun confirm(sessionId: ByteArray): Int

  fun progress(): RxProgress?

  fun snapshotJson(): String?

  /** Blocking: the frames left are processed and a complete file is published after its SHA-256 is read back */
  fun complete(): RxCompletion?
}

data class ReceiveOutcome(
  val firstOfferMs: Long?,
  val endMs: Long?,
  val offerName: String?,
  val fileSize: Long?,
  val verifiedBytes: Long,
  /** VQRX_RESULT_* of the finalization, null when it could not run */
  val resultStatus: Int?,
  val sha256: String?,
  /** The SHA-256 read back equals the one given on the command line, or, without one, the sender's manifest */
  val shaEqual: Boolean?,
  /** Checked bytes over the time from the consent to the end (or to the last look), in KiB/s */
  val kibPerSecond: Double?,
)

/**
 * One reception, driven by [poll] every 200 ms from the probe's loop, times in milliseconds since the run started: the
 * first offer is confirmed at once (probe only: the app asks the user), the reception is finalized once the library
 * says complete, or at [finish] when the time is up.
 */
class ReceiveRun(private val receiver: Receiver, private val expectedSha256: ByteArray? = null) {
  var firstOfferMs: Long? = null
    private set
  var endMs: Long? = null
    private set
  private var offer: RxOffer? = null
  private var lastProgress: RxProgress? = null
  private var lastPollMs: Long = 0
  private var completion: RxCompletion? = null
  private var finalized = false

  val done: Boolean get() = finalized

  /** One look; true once the reception is finalized */
  fun poll(nowMs: Long): Boolean {
    if (finalized) return true
    lastPollMs = nowMs
    if (offer == null) {
      receiver.pendingOffer()?.let { pending ->
        receiver.confirm(pending.sessionId)
        offer = pending
        firstOfferMs = nowMs
      }
    }
    val progress = receiver.progress()
    if (progress != null) lastProgress = progress
    if (progress?.complete == true) {
      endMs = nowMs
      finalizeOnce()
    }
    return finalized
  }

  /** The time is up (or the reception finished): finalized if it is not yet, and its outcome */
  fun finish(nowMs: Long): ReceiveOutcome {
    if (!finalized) {
      lastPollMs = nowMs
      finalizeOnce()
    }
    return outcome()
  }

  private fun finalizeOnce() {
    if (finalized) return
    finalized = true
    completion = receiver.complete()
  }

  fun outcome(): ReceiveOutcome {
    val c = completion
    val o = offer
    val verified = if (c?.passed == true) c.size else lastProgress?.verifiedBytes ?: 0L
    val shaEqual = when {
      c == null -> null
      !c.passed -> false
      expectedSha256 != null -> c.sha256.contentEquals(expectedSha256)
      o != null -> c.sha256.contentEquals(o.sha256)
      else -> null
    }
    val from = firstOfferMs
    val to = endMs ?: lastPollMs
    val kib = if (from != null && to > from) verified / 1024.0 / ((to - from) / 1000.0) else null
    return ReceiveOutcome(
      firstOfferMs = firstOfferMs,
      endMs = endMs,
      offerName = o?.name,
      fileSize = o?.size,
      verifiedBytes = verified,
      resultStatus = c?.status,
      sha256 = c?.takeIf { it.passed }?.sha256?.let { hex(it) },
      shaEqual = shaEqual,
      kibPerSecond = kib,
    )
  }

  companion object {
    fun hex(bytes: ByteArray): String = bytes.joinToString("") { "%02x".format(it.toInt() and 0xff) }

    /** A SHA-256 written as 64 hexadecimal digits, null when it is not one */
    fun unhex(text: String): ByteArray? {
      val t = text.trim().lowercase()
      if (t.length != 64 || t.any { it !in "0123456789abcdef" }) return null
      return ByteArray(32) { t.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
    }
  }
}
