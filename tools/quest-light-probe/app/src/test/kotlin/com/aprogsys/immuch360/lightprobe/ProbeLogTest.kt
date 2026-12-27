package com.aprogsys.immuch360.lightprobe

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The probe's log format, pinned: the line a second, the summary of a run, the verdict; and the receptions the go rule
 * reads back from summaries. A change here changes what the measure script and measures.md read.
 */
class ProbeLogTest {
  private val entry = MatrixEntry(0, Size(1728, 1728), FpsRange(60, 60), Exposure(ExposureKind.AUTO), 120, true)
  private val sha = "ab".repeat(32)
  private val received = ReceiveOutcome(
    firstOfferMs = 2400,
    endMs = 45200,
    offerName = "IMG_0042.jpg",
    fileSize = 348160,
    verifiedBytes = 348160,
    resultStatus = 1,
    sha256 = sha,
    shaEqual = true,
    kibPerSecond = 7.944,
  )

  private fun summary(mode: Mode = Mode.RECEIVE, sender: Sender? = Sender.TV, replays: List<ReplayResult> = emptyList()) = RunSummary(
    run = "m3-tv-130",
    mode = mode,
    variant = "optional",
    cameraId = "50",
    chosenBy = "tags",
    entry = entry,
    template = Template.RECORD,
    sender = sender,
    distanceM = 1.3,
    largestSize = true,
    startedAtMs = 1_798_000_000_000,
    seconds = 45.2,
    frames = FrameSummary(
      frames = 1200,
      fps = 59.3,
      medianGapNs = 16_666_667,
      skips = 8,
      longestGapNs = 33_333_334,
      exposureNs = Spread(8_000_000, 8_000_000, 16_000_000),
      iso = null,
      frameDurationNs = null,
      lockHeld = null,
      meanLuma = 101.25,
    ),
    counts = Counts(1200, 1180, 15, 5),
    receive = if (mode == Mode.RECEIVE) received else null,
    replays = replays,
    cpuMs = 30_000,
    thermalMax = 1,
    events = listOf(ProbeEvent(1200, "camera 50 opened")),
  )

  @Test
  fun `the line a second, without a receiver`() {
    val line = ProbeLog.line(
      SecondLine(
        run = "m2-tv-130",
        mode = Mode.MATRIX,
        t = 12,
        counts = Counts(720, 0, 0, 0),
        fps1s = 59.0,
        exposureNs = 8_000_000,
        iso = 400,
        focused = true,
        resumed = true,
        cpuMs = 15_320,
        thermal = 1,
        events = listOf("panel lost the focus"),
      ),
    )
    assertEquals(
      """{"format":1,"kind":"second","run":"m2-tv-130","mode":"matrix","t":12,"frames":720,"accepted":0,"queue_full":0,""" +
        """"refused":0,"fps_1s":59,"exposure_ns":8000000,"iso":400,"focused":true,"resumed":true,"cpu_ms":15320,""" +
        """"thermal":1,"events":["panel lost the focus"],"snapshot":null}""",
      line,
    )
  }

  @Test
  fun `the line a second, with the library's snapshot`() {
    val snapshot = SnapshotDigest(
      state = "RECEIVING",
      error = null,
      refusal = null,
      framesSubmitted = 1800,
      framesAccepted = 1760,
      framesQueueFull = 40,
      framesProcessed = 1700,
      framesLocked = 1500,
      framesWithBanner = 1320,
      framesCameraDropped = 12,
      statesDecoded = 410,
      blocksShown = 2460,
      blocksDecoded = 2100,
      blocksLostCrc = 60,
      blocksLostNotConverged = 200,
      blocksLostErased = 100,
      tracked = 1400,
      fullNotLocked = 200,
      fullLost = 8,
      realtimeHeld = false,
      fpsSensor5s = 59.3,
      fpsProcessed5s = 58.2,
      statesPerSecond5s = 14.5,
      offerName = "IMG_0042.jpg",
      offerSize = 348160,
      verifiedBytes = 262144,
      fileSize = 348160,
      bytesPerSecond5s = 13107.2,
      bytesPerSecondAvg = 11234.56789,
      usefulKibPerSecondSensor = null,
      cpuCores1s = 1.85,
    )
    val line = ProbeLog.line(
      SecondLine(
        run = "m3-tv-130",
        mode = Mode.RECEIVE,
        t = 30,
        counts = Counts(1800, 1760, 30, 10),
        fps1s = 59.5,
        exposureNs = null,
        iso = null,
        focused = false,
        resumed = true,
        cpuMs = null,
        thermal = null,
        snapshot = snapshot,
      ),
    )
    assertEquals(
      """{"format":1,"kind":"second","run":"m3-tv-130","mode":"receive","t":30,"frames":1800,"accepted":1760,""" +
        """"queue_full":30,"refused":10,"fps_1s":59.5,"exposure_ns":null,"iso":null,"focused":false,"resumed":true,""" +
        """"cpu_ms":null,"thermal":null,"events":[],"snapshot":{"state":"RECEIVING","error":null,"refusal":null,""" +
        """"frames_submitted":1800,"frames_accepted":1760,"frames_queue_full":40,"frames_processed":1700,""" +
        """"frames_locked":1500,"frames_with_banner":1320,"frames_camera_dropped":12,"states_decoded":410,""" +
        """"blocks_shown":2460,"blocks_decoded":2100,"blocks_lost_crc":60,"blocks_lost_not_converged":200,""" +
        """"blocks_lost_erased":100,"tracked":1400,"full_not_locked":200,"full_lost":8,"realtime_held":false,""" +
        """"fps_sensor_5s":59.3,"fps_processed_5s":58.2,"states_per_s_5s":14.5,"offer_name":"IMG_0042.jpg",""" +
        """"offer_size":348160,"verified_bytes":262144,"file_size":348160,"bytes_per_s_5s":13107.2,""" +
        """"bytes_per_s_avg":11234.568,"useful_kib_per_s_sensor":null,"cpu_cores_1s":1.85,"screen_locked":null,""" +
        """"macro_cell_px":null,"quad":null}}""",
      line,
    )
  }

  @Test
  fun `the summary of a run`() {
    assertEquals(
      """{"format":1,"kind":"summary","run":"m3-tv-130","mode":"receive","variant":"optional","camera_id":"50",""" +
        """"chosen_by":"tags","entry":{"index":0,"label":"e00-1728x1728-60-auto","size":"1728x1728","fps":[60,60],""" +
        """"exposure":"auto","compensation":null,"lock":false,"exposure_ns":null,"iso":null,"seconds":120,""" +
        """"reachable":true},"template":"RECORD","sender":"tv","distance_m":1.3,"largest_size":true,""" +
        """"started_at_ms":1798000000000,"seconds":45.2,"frames":{"frames":1200,"fps":59.3,"median_gap_ns":16666667,""" +
        """"skips":8,"longest_gap_ns":33333334,"exposure_ns":[8000000,8000000,16000000],"iso":null,""" +
        """"frame_duration_ns":null,"lock_held":null,"exposure_ns_after_lock":null,"ae_states_after_lock":null,""" +
        """"mean_luma":101.25},"counts":{"frames":1200,"accepted":1180,""" +
        """"queue_full":15,"refused":5},"receive":{"first_offer_ms":2400,"end_ms":45200,"offer_name":"IMG_0042.jpg",""" +
        """"file_size":348160,"verified_bytes":348160,"result":1,"sha256":"$sha","sha_equal":true,"kib_per_s":7.944},""" +
        """"replays":[],"cpu_ms":30000,"thermal_max":1,"events":[{"t_ms":1200,"what":"camera 50 opened"}],""" +
        """"error":null}""" + "\n",
      ProbeLog.summary(summary()),
    )
  }

  @Test
  fun `the frames of a run with a lock asked, the AE states and the exposure from the lock on`() {
    val locked = summary(mode = Mode.MATRIX).let {
      it.copy(
        frames = it.frames!!.copy(
          lockHeld = false,
          exposureAfterLockNs = Spread(14_000_000, 20_800_000, 27_800_000),
          aeStatesAfterLock = mapOf(2 to 1180, 3 to 4),
        ),
      )
    }
    assertTrue(
      ProbeLog.summary(locked).contains(
        """"lock_held":false,"exposure_ns_after_lock":[14000000,20800000,27800000],""" +
          """"ae_states_after_lock":{"2":1180,"3":4},"mean_luma":101.25}""",
      ),
    )
  }

  @Test
  fun `the line that ends every run, with the folder it wrote and the name it was asked`() {
    assertEquals(
      """{"format":1,"kind":"end","run":"m2-tv-130-2","asked":"m2-tv-130","mode":"matrix","error":null}""",
      ProbeLog.end(asked = "m2-tv-130", folder = "m2-tv-130-2", mode = Mode.MATRIX, error = null),
    )
    assertEquals(
      """{"format":1,"kind":"end","run":null,"asked":"x","mode":"receive","error":"no camera"}""",
      ProbeLog.end(asked = "x", folder = null, mode = Mode.RECEIVE, error = "no camera"),
    )
  }

  @Test
  fun `a live reception read back for the go rule`() {
    val attempts = ProbeLog.attempts(ProbeLog.summary(summary()))
    assertEquals(
      listOf(
        Attempt(
          sender = Sender.TV,
          distanceM = 1.3,
          largestSize = true,
          fileBytes = 348160,
          verifiedBytes = 348160,
          rebuilt = true,
          secondsToEnd = 45.2,
          kibPerSecond = 7.944,
          live = true,
        ),
      ),
      attempts,
    )
  }

  @Test
  fun `a replay counts at its original timing only`() {
    val nothing = ReceiveOutcome(null, null, null, null, 0, 6, null, false, null)
    val replays = listOf(
      ReplayResult(ReplayCounts(Pace.EVERY_FRAME, 240, 250, 240, 10, 0, 0), received),
      ReplayResult(ReplayCounts(Pace.EVERY_SECOND_FRAME, 120, 120, 120, 0, 0, 0), received),
      ReplayResult(ReplayCounts(Pace.ORIGINAL_TIMING, 240, 240, 230, 10, 0, 10), nothing),
    )
    val text = ProbeLog.summary(summary(mode = Mode.REPLAY, replays = replays))
    assertTrue(text.contains(""""replays":[{"pace":"every_frame","frames":240,"submitted":250,"accepted":240,"queue_full":10,"""))
    val attempts = ProbeLog.attempts(text)
    assertEquals(1, attempts.size)
    assertEquals(false, attempts[0].live)
    assertEquals(false, attempts[0].rebuilt)
    assertEquals(0L, attempts[0].verifiedBytes)
  }

  @Test
  fun `no sender or distance, no reception for the go rule, a result that did not pass is not rebuilt`() {
    assertEquals(emptyList<Attempt>(), ProbeLog.attempts(ProbeLog.summary(summary(sender = null))))
    assertEquals(emptyList<Attempt>(), ProbeLog.attempts("""{"kind":"second"}"""))
    val failed = ProbeLog.summary(summary()).replace("\"result\":1", "\"result\":2")
    assertEquals(false, ProbeLog.attempts(failed).single().rebuilt)
    val otherSha = ProbeLog.summary(summary()).replace("\"sha_equal\":true", "\"sha_equal\":false")
    assertEquals(false, ProbeLog.attempts(otherSha).single().rebuilt)
  }

  @Test
  fun `the verdict line`() {
    val v = Verdict(Decision.GO, RateClass.SETTINGS_AND_SMALL_FILES, 7.944, TvLine.RECEIVES, listOf("rebuilt in a replay only"))
    assertEquals(
      """{"format":1,"kind":"verdict","decision":"GO","rate_class":"SETTINGS_AND_SMALL_FILES","best_kib_per_s":7.944,""" +
        """"tv":"RECEIVES","reasons":["rebuilt in a replay only"]}""",
      ProbeLog.verdict(v),
    )
  }
}
