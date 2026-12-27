package com.aprogsys.immuch360.lightprobe

enum class Sender(val label: String) {
  TV("tv"),
  COMPUTER("computer"),
  PHONE("phone");

  companion object {
    fun parse(text: String): Sender? = entries.firstOrNull { it.label == text.trim().lowercase() }
  }
}

/** One reception measured on the headset, live or in a replay of saved frames at their original timing */
data class Attempt(
  val sender: Sender,
  val distanceM: Double,
  /** The frames were the largest size the camera offers */
  val largestSize: Boolean,
  val fileBytes: Long,
  val verifiedBytes: Long,
  /** The file was rebuilt with the expected SHA-256 */
  val rebuilt: Boolean,
  val secondsToEnd: Double?,
  val kibPerSecond: Double?,
  val live: Boolean = true,
)

enum class Decision {
  /** Stages 1 to 3 go */
  GO,

  /** Stage 2 (settings by light) first, stage 1 limited to small files */
  SETTINGS_ONLY,

  /** Nothing rebuilt anywhere, live or in replay */
  NO_GO,

  /** Something was rebuilt, but under none of the rules above (a phone only, a TV closer than its whole frame, a slow
   * small file): the measures decide, read them */
  UNDECIDED,
}

enum class RateClass {
  /** 20 KiB/s or more: a file feature */
  FILES,

  /** Under 20 KiB/s: settings and small files */
  SETTINGS_AND_SMALL_FILES,
}

enum class TvLine {
  /** Something was received from the TV at 1.15 to 1.3 m at the largest size */
  RECEIVES,

  /** Nothing at all from the TV at 1.15 to 1.3 m at the largest size: no go for the TV */
  NO_GO,

  NOT_MEASURED,
}

data class Verdict(
  val decision: Decision,
  val rateClass: RateClass?,
  val bestKibPerSecond: Double?,
  val tv: TvLine,
  val reasons: List<String>,
)

/**
 * The go rule of stage 0, stated before any measure (study section 6 and the critique section 3):
 * GO when a file of 256 KiB or more is rebuilt with its SHA-256 in at most 120 s from the TV at a distance where its
 * whole frame is in the camera image (1.15 m or more for the 85 inch TV) or from the computer at 40 cm or more, with
 * the rate class of the best such reception (a file feature from 20 KiB/s, else settings and small files);
 * SETTINGS_ONLY when only the small file (4 KiB at most, the ~1 KB sealed settings) is rebuilt in at most 30 s from
 * the TV or the computer; NO_GO when nothing is rebuilt anywhere. Apart: the TV line, NO_GO for the TV when nothing at
 * all is received from it at 1.15 to 1.3 m at the largest size.
 */
object ProbeVerdict {
  const val GO_BYTES = 256L * 1024
  const val GO_SECONDS = 120.0
  const val SMALL_FILE_BYTES = 4L * 1024
  const val SETTINGS_SECONDS = 30.0
  const val FILE_FEATURE_KIB_PER_S = 20.0
  const val TV_WHOLE_FRAME_M = 1.15
  const val TV_FAR_M = 1.3
  const val COMPUTER_MIN_M = 0.40

  fun of(attempts: List<Attempt>): Verdict {
    val reasons = mutableListOf<String>()
    val fromTvOrComputer = { a: Attempt -> a.sender == Sender.TV || a.sender == Sender.COMPUTER }
    val go = attempts.filter {
      it.rebuilt && it.fileBytes >= GO_BYTES && (it.secondsToEnd ?: Double.MAX_VALUE) <= GO_SECONDS &&
        ((it.sender == Sender.TV && it.distanceM >= TV_WHOLE_FRAME_M) ||
          (it.sender == Sender.COMPUTER && it.distanceM >= COMPUTER_MIN_M))
    }
    val settings = attempts.filter {
      it.rebuilt && fromTvOrComputer(it) && it.fileBytes <= SMALL_FILE_BYTES &&
        (it.secondsToEnd ?: Double.MAX_VALUE) <= SETTINGS_SECONDS
    }
    val rebuilt = attempts.filter { it.rebuilt }
    val tv = tvLine(attempts)
    val best = rebuilt.mapNotNull { it.kibPerSecond }.maxOrNull()
    return when {
      go.isNotEmpty() -> {
        val rate = go.mapNotNull { it.kibPerSecond }.maxOrNull()
        if (go.none { it.live }) reasons.add("rebuilt in a replay only")
        Verdict(
          Decision.GO,
          if (rate != null && rate >= FILE_FEATURE_KIB_PER_S) RateClass.FILES else RateClass.SETTINGS_AND_SMALL_FILES,
          rate,
          tv,
          reasons,
        )
      }
      settings.isNotEmpty() -> {
        if (settings.none { it.live }) reasons.add("rebuilt in a replay only")
        Verdict(Decision.SETTINGS_ONLY, RateClass.SETTINGS_AND_SMALL_FILES, best, tv, reasons)
      }
      rebuilt.isEmpty() -> Verdict(Decision.NO_GO, null, null, tv, listOf("nothing rebuilt, live or in replay"))
      else -> {
        reasons.add("rebuilt under none of the rules: ${rebuilt.size} reception(s), read the measures")
        Verdict(Decision.UNDECIDED, null, best, tv, reasons)
      }
    }
  }

  fun tvLine(attempts: List<Attempt>): TvLine {
    val near = attempts.filter {
      it.sender == Sender.TV && it.largestSize &&
        it.distanceM >= TV_WHOLE_FRAME_M - 1e-9 && it.distanceM <= TV_FAR_M + 1e-9
    }
    if (near.isEmpty()) return TvLine.NOT_MEASURED
    return if (near.any { it.rebuilt || it.verifiedBytes > 0 }) TvLine.RECEIVES else TvLine.NO_GO
  }
}
