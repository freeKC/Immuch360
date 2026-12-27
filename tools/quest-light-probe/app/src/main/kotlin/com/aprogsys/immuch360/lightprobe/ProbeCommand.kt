package com.aprogsys.immuch360.lightprobe

enum class Mode(val label: String) {
  /** Every camera and its characteristics, to inventory.json */
  INVENTORY("inventory"),

  /** The capture matrix of the passthrough camera, one entry after the other */
  MATRIX("matrix"),

  /** A live reception through the library, at one entry */
  RECEIVE("receive"),

  /** A few seconds of luminance frames saved at one entry */
  SAVE("save"),

  /** A saved run through a fresh receiver at the three paces */
  REPLAY("replay"),

  /** The go rule over the summaries of the receptions so far */
  VERDICT("verdict"),

  /** The camera permission dialog, for when pm grant is refused */
  ASK("ask"),

  /** Stops what runs */
  STOP("stop");

  companion object {
    fun parse(text: String): Mode? = TODO("written in the next commit")
  }
}

/**
 * A command of the probe, from the extras of the intent adb sends (am start -n ... --es mode receive --es run m3-tv-130
 * --ei seconds 120 ...) or from a button of its screen. Every value is checked here: a bad one is refused with its
 * reason, never guessed.
 */
data class ProbeCommand(
  val mode: Mode,
  val run: String,
  val seconds: Int,
  /** The matrix entry of a receive or a save (the plan of the chosen camera), when no size is given */
  val entry: Int? = null,
  val size: Size? = null,
  val fps: Int? = null,
  val exposure: ExposureKind? = null,
  /** PassthroughCameraPicker.LEFT or RIGHT */
  val position: Int = PassthroughCameraPicker.LEFT,
  /** A camera id given by hand, for a headset whose cameras carry no vendor tag: logged as chosen by id */
  val cameraId: String? = null,
  val sender: Sender? = null,
  val distanceM: Double? = null,
  /** The SHA-256 of the file the sender shows, taken from the original */
  val sha256: String? = null,
  /** Seconds of each matrix entry */
  val entrySeconds: Int = ProbePlan.SECONDS_PER_ENTRY,
  /** The second activity is started this many seconds into the run (0: never) */
  val secondAfter: Int = 0,
  /** and closed this many seconds into the run (0: left to the user) */
  val secondCloseAfter: Int = 0,
  /** Frames saved during a receive, for its replay (0: none) */
  val saveSeconds: Int = 0,
  /** The saved run a replay reads */
  val from: String? = null,
  /** ASK: also android.permission.CAMERA */
  val withCamera: Boolean = false,
)

object ProbeCommands {
  const val MAX_RECEIVE_SECONDS = 900
  const val MAX_SAVE_SECONDS = 10
  const val MAX_ENTRY_SECONDS = 120
  private val RUN_NAME = Regex("[A-Za-z0-9][A-Za-z0-9._-]{0,47}")

  /** [extras] of the intent (String, Int, Long, Float, Double or Boolean values); [now] names a run given no name */
  fun parse(extras: Map<String, Any?>, now: String): ProbeCommand {
    TODO("written in the next commit")
  }

  private fun bad(why: String): Nothing = throw IllegalArgumentException(why)

  private fun text(extras: Map<String, Any?>, key: String): String? = extras[key]?.toString()?.trim()?.takeIf { it.isNotEmpty() }

  private fun number(extras: Map<String, Any?>, key: String): Number? = when (val v = extras[key]) {
    null -> null
    is Number -> v
    is String -> v.trim().takeIf { it.isNotEmpty() }?.let { it.toLongOrNull() ?: it.toDoubleOrNull() ?: bad("$key '$it' is not a number") }
    else -> bad("$key is not a number")
  }

  private fun bool(extras: Map<String, Any?>, key: String): Boolean? = when (val v = extras[key]) {
    null -> null
    is Boolean -> v
    is String -> when (v.trim().lowercase()) {
      "true", "1", "yes" -> true
      "false", "0", "no" -> false
      else -> bad("$key '$v': true or false")
    }
    else -> bad("$key is not true or false")
  }
}
