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
    fun parse(text: String): Mode? = entries.firstOrNull { it.label == text.trim().lowercase() }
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
  private val CAMERA_ID = Regex("[0-9A-Za-z_.-]{1,16}")

  /** [extras] of the intent (String, Int, Long, Float, Double or Boolean values); [now] names a run given no name */
  fun parse(extras: Map<String, Any?>, now: String): ProbeCommand {
    val mode = text(extras, "mode")?.let { Mode.parse(it) ?: bad("mode '$it' unknown") } ?: Mode.INVENTORY
    val run = text(extras, "run") ?: "${mode.label}-$now"
    if (!RUN_NAME.matches(run) || run.contains("..")) {
      bad("run '$run': letters, digits, dot, dash, underscore, 48 at most")
    }
    val seconds = number(extras, "seconds")?.toInt() ?: when (mode) {
      Mode.RECEIVE -> 120
      Mode.SAVE -> 4
      else -> 0
    }
    when (mode) {
      Mode.RECEIVE -> if (seconds !in 1..MAX_RECEIVE_SECONDS) bad("seconds $seconds: 1 to $MAX_RECEIVE_SECONDS")
      Mode.SAVE -> if (seconds !in 1..MAX_SAVE_SECONDS) bad("seconds $seconds: 1 to $MAX_SAVE_SECONDS")
      else -> Unit
    }
    val size = text(extras, "size")?.let { Size.parse(it) ?: bad("size '$it': WIDTHxHEIGHT") }
    val fps = number(extras, "fps")?.toInt()?.also { if (it !in 1..240) bad("fps $it") }
    val exposure = text(extras, "exposure")?.let {
      ExposureKind.parse(it) ?: bad("exposure '$it': auto, compensated_lock, manual")
    }
    val position = when (val p = text(extras, "camera")?.lowercase()) {
      null, "left" -> PassthroughCameraPicker.LEFT
      "right" -> PassthroughCameraPicker.RIGHT
      else -> bad("camera '$p': left or right")
    }
    val cameraId = text(extras, "camera_id")?.also { if (!CAMERA_ID.matches(it)) bad("camera_id '$it'") }
    val sender = text(extras, "sender")?.let { Sender.parse(it) ?: bad("sender '$it': tv, computer, phone") }
    val distance = number(extras, "distance")?.toDouble()?.also { if (it <= 0 || it > 10) bad("distance $it m") }
    val sha = text(extras, "sha256")?.lowercase()?.also {
      if (ReceiveRun.unhex(it) == null) bad("sha256: 64 hexadecimal digits")
    }
    val entrySeconds = number(extras, "entry_seconds")?.toInt() ?: ProbePlan.SECONDS_PER_ENTRY
    if (entrySeconds !in 3..MAX_ENTRY_SECONDS) bad("entry_seconds $entrySeconds: 3 to $MAX_ENTRY_SECONDS")
    val saveSeconds = number(extras, "save_seconds")?.toInt() ?: 0
    if (saveSeconds !in 0..MAX_SAVE_SECONDS) bad("save_seconds $saveSeconds: 0 to $MAX_SAVE_SECONDS")
    val from = text(extras, "from")?.also { if (!RUN_NAME.matches(it) || it.contains("..")) bad("from '$it'") }
    if (mode == Mode.REPLAY && from == null) bad("replay needs from, the run whose frames are saved")
    return ProbeCommand(
      mode = mode,
      run = run,
      seconds = seconds,
      entry = number(extras, "entry")?.toInt()?.also { if (it < 0) bad("entry $it") },
      size = size,
      fps = fps,
      exposure = exposure,
      position = position,
      cameraId = cameraId,
      sender = sender,
      distanceM = distance,
      sha256 = sha,
      entrySeconds = entrySeconds,
      secondAfter = nonNegative(extras, "second_after"),
      secondCloseAfter = nonNegative(extras, "second_close_after"),
      saveSeconds = saveSeconds,
      from = from,
      withCamera = bool(extras, "with_camera") ?: false,
    )
  }

  private fun bad(why: String): Nothing = throw IllegalArgumentException(why)

  private fun nonNegative(extras: Map<String, Any?>, key: String): Int =
    (number(extras, key)?.toInt() ?: 0).also { if (it < 0) bad("$key $it") }

  private fun text(extras: Map<String, Any?>, key: String): String? =
    extras[key]?.toString()?.trim()?.takeIf { it.isNotEmpty() }

  private fun number(extras: Map<String, Any?>, key: String): Number? = when (val v = extras[key]) {
    null -> null
    is Number -> v
    is String -> v.trim().takeIf { it.isNotEmpty() }?.let {
      it.toLongOrNull() ?: it.toDoubleOrNull() ?: bad("$key '$it' is not a number")
    }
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
