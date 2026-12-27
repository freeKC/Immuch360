package com.aprogsys.immuch360.lightprobe

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

/**
 * What the probe keeps of the library's snapshot. The receiver of RxNative.nativeOpen is the FF1 fast session, whose
 * snapshot (FastSnapshot of crates/vorqalux-rx/src/runtime/fast/snapshot.rs at the pin) has no screen geometry: run
 * 52178678752 showed it from the library itself, and RealLibraryTest reads one at every run. The screen's corners and
 * cell size of the P0 runtime's snapshot are still read where a snapshot has them.
 */
class SnapshotDigestTest {
  /** An FF1 snapshot while a file comes in, its sections as FastSnapshot writes them, some cut short */
  private val receiving = """
    {"abi":2,"profile":"FF1","state":"RECEIVING","paused":false,"finished":false,"accept":"manual","error":null,
     "background_error":null,"last_rejection":null,"refusal":null,
     "time":{"since_create_ms":30000,"active_ms":29000,"first_frame_ms":6,"attach_ms":2400,"complete_ms":null},
     "frames":{"submitted":1800,"accepted":1760,"refused_queue_full":40,"refused_invalid":0,"refused_buffer_too_small":0,
       "refused_paused":0,"refused_closed":0,"refused_unknown_source":0,"skipped_standby":0,"internal_errors":0,
       "camera_dropped":12,"processed":1700,"locked":1500,"with_banner":1320,"last_width":1728,"last_height":1728,
       "last_timestamp_ns":31000000000,"last_error":null},
     "states":{"decoded":410,"mire":0,"abandoned_before_calibration":3,"abandoned_before_ldpc":0,"ldpc_capped":1},
     "blocks":{"shown":2460,"decoded":2100,"lost_not_converged":200,"lost_crc":60,"lost_erased":100,
       "rejected_header":0,"per_state":6,"loss_decoded_states":0.146,"loss_with_lost_states":0.2},
     "ingest":{"states":410},
     "manifest":{"manifest_id":"ab12","tag":"t","safe_name":"IMG_0042.jpg","file_size":348160,"chunk_count":2,
       "file_sha256":"00ff","resumable":false},
     "pending_manifest":null,"foreign_manifests":[],
     "progress":{"verified_bytes":262144,"file_size":348160,"fraction":0.7529,"chunk_count":2,"missing":0,
       "partial":1,"decoding":0,"verified":1,"quarantined":0,"symbols_needed":512,"symbols_useful":400},
     "throughput":{"window_ms":5000,"window":{"span_ms":5000,"fps_submitted":60.0,"fps_processed":58.2,
       "fps_sensor":59.3,"states_per_s":14.5,"blocks_per_s":80.0,"verified_bytes_per_s":13107.2,
       "new_symbols_per_s":20.5},"optical_verified_bytes":262144,"resumed_verified_bytes":null,
       "verified_bytes_per_s_avg":11234.5,"seconds_useful_to_complete":null,"useful_kio_s_sensor":null,
       "aimed_s_union":27},
     "final_file":null,"events":[{"kind":"manifest_confirmed","t_ms":2400,"detail":"ab12"}],
     "pipeline":{"running":true,"segments":1,"threads_config":[2,1,2],"counters":{"submitted":1800},
       "realtime_held":false,"tracking":{"tracked":1400,"full_not_locked":200,"full_control":20,"full_lost":8,
       "full_incoherent":1,"tracked_three":30}},
     "process":{"status":{},"cpu_time_ns":12000000000,"cpu_cores_1s":1.85,"cpu_cores_avg":1.6},
     "storage":{"temp_disk_bytes":100000,"temp_disk_cap":200000,"prebuffer_symbols":0},"sources":[],"fusion":{}}
  """.trimIndent()

  /** The beginning of the FF1 snapshot the library gave run 52178678752 for 30 grey frames: searching, nothing read */
  private val searching = """
    {"abi":2,"profile":"FF1","state":"SEARCHING","paused":false,"finished":false,"accept":"manual","error":null,
     "background_error":null,"last_rejection":null,"refusal":null,
     "time":{"since_create_ms":672,"active_ms":660,"first_frame_ms":6,"attach_ms":null,"complete_ms":null},
     "frames":{"submitted":30,"accepted":30,"refused_queue_full":0,"refused_invalid":0,"refused_buffer_too_small":0,
       "refused_paused":0,"refused_closed":0,"refused_unknown_source":0,"skipped_standby":0,"internal_errors":0,
       "camera_dropped":0,"processed":30,"locked":0,"with_banner":0,"last_width":640,"last_height":480,
       "last_timestamp_ns":1483333343,"last_error":null},
     "states":{"decoded":0,"mire":0,"abandoned_before_calibration":0,"abandoned_before_ldpc":0,"ldpc_capped":0},
     "blocks":{"shown":0,"decoded":0,"lost_not_converged":0,"lost_crc":0,"lost_erased":0,"rejected_header":0,
       "per_state":0,"loss_decoded_states":null,"loss_with_lost_states":null},
     "manifest":null,"pending_manifest":null,"foreign_manifests":[],"progress":null,
     "throughput":{"window_ms":5000,"window":{"span_ms":664,"fps_submitted":43.67469879518072,
       "fps_processed":43.67469879518072,"fps_sensor":59.99999880000002,"states_per_s":0.0,"blocks_per_s":0.0,
       "verified_bytes_per_s":null,"new_symbols_per_s":0.0},"optical_verified_bytes":null,
       "resumed_verified_bytes":null,"verified_bytes_per_s_avg":null,"seconds_useful_to_complete":null,
       "useful_kio_s_sensor":null,"aimed_s_union":null},"final_file":null,"events":[]}
  """.trimIndent()

  /** A snapshot of VORQALUX's P0 runtime (runtime/snapshot.rs), whose screen section has the geometry */
  private val p0 = """
    {"abi":2,"state":"RECEIVING","frames":{"processed":1700,"locked":1500,"no_screen":150},
     "screen":{"locked":true,"quad":[[101.5,80.5],[1630.25,92.0],[1622.0,860.75],[96.0,850.5]],"macro_cell_px":6.18,
       "tiles_with_packets":11},
     "throughput":{"verified_bytes_per_s_5s":13107.2,"verified_bytes_per_s_avg":11234.5}}
  """.trimIndent()

  @Test
  fun `an FF1 snapshot while receiving, the frames, states, blocks, tracking, bytes and rates`() {
    val d = SnapshotDigest.parse(receiving)
    assertEquals("RECEIVING", d.state)
    assertEquals(1800L, d.framesSubmitted)
    assertEquals(1760L, d.framesAccepted)
    assertEquals(40L, d.framesQueueFull)
    assertEquals(1700L, d.framesProcessed)
    assertEquals(1500L, d.framesLocked)
    assertEquals(1320L, d.framesWithBanner)
    assertEquals(12L, d.framesCameraDropped)
    assertEquals(410L, d.statesDecoded)
    assertEquals(2460L, d.blocksShown)
    assertEquals(2100L, d.blocksDecoded)
    assertEquals(60L, d.blocksLostCrc)
    assertEquals(200L, d.blocksLostNotConverged)
    assertEquals(100L, d.blocksLostErased)
    assertEquals(1400L, d.tracked)
    assertEquals(200L, d.fullNotLocked)
    assertEquals(8L, d.fullLost)
    assertEquals(false, d.realtimeHeld)
    assertEquals(59.3, d.fpsSensor5s!!, 1e-9)
    assertEquals(58.2, d.fpsProcessed5s!!, 1e-9)
    assertEquals(14.5, d.statesPerSecond5s!!, 1e-9)
    assertEquals("IMG_0042.jpg", d.offerName)
    assertEquals(348160L, d.offerSize)
    assertEquals(262144L, d.verifiedBytes)
    assertEquals(348160L, d.fileSize)
    assertEquals(13107.2, d.bytesPerSecond5s!!, 1e-9)
    assertEquals(11234.5, d.bytesPerSecondAvg!!, 1e-9)
    assertNull(d.usefulKibPerSecondSensor)
    assertEquals(1.85, d.cpuCores1s!!, 1e-9)
    assertNull(d.error)
    // No geometry in an FF1 snapshot
    assertNull(d.screenLocked)
    assertNull(d.macroCellPx)
    assertNull(d.quad)
  }

  @Test
  fun `an FF1 snapshot searching, nulls stay null, the counts are read`() {
    val d = SnapshotDigest.parse(searching)
    assertEquals("SEARCHING", d.state)
    assertEquals(30L, d.framesProcessed)
    assertEquals(0L, d.framesLocked)
    assertEquals(0L, d.framesWithBanner)
    assertEquals(60.0, d.fpsSensor5s!!, 1e-3)
    assertNull(d.bytesPerSecond5s)
    assertNull(d.offerName)
    assertNull(d.verifiedBytes)
    assertNull(d.tracked)
  }

  @Test
  fun `the offer waiting for consent names the file before the session starts`() {
    val d = SnapshotDigest.parse(
      """{"state":"AWAIT_CONFIRMATION","manifest":null,"pending_manifest":{"safe_name":"a.bin","file_size":1024}}""",
    )
    assertEquals("a.bin", d.offerName)
    assertEquals(1024L, d.offerSize)
  }

  @Test
  fun `a P0 snapshot, the screen locked, its corners and cell size`() {
    val d = SnapshotDigest.parse(p0)
    assertEquals(true, d.screenLocked)
    assertEquals(6.18, d.macroCellPx!!, 1e-9)
    assertEquals(
      listOf(listOf(101.5, 80.5), listOf(1630.25, 92.0), listOf(1622.0, 860.75), listOf(96.0, 850.5)),
      d.quad,
    )
    assertEquals(1500L, d.framesLocked)
    assertEquals(13107.2, d.bytesPerSecond5s!!, 1e-9)
  }

  @Test
  fun `a snapshot of another shape gives nulls, never a crash, an error is kept`() {
    val d = SnapshotDigest.parse(
      """{"state":"ERROR","error":"store in use","screen":{"quad":[[1,2],[3,4]]},"frames":[]}""",
    )
    assertEquals("ERROR", d.state)
    assertEquals("store in use", d.error)
    assertNull(d.quad)
    assertNull(d.framesProcessed)
    assertNull(SnapshotDigest.parse("{}").state)
  }

  @Test
  fun `text that is not a JSON object is refused`() {
    assertThrows(IllegalArgumentException::class.java) { SnapshotDigest.parse("[1,2]") }
    assertThrows(IllegalArgumentException::class.java) { SnapshotDigest.parse("{\"state\":") }
    assertThrows(IllegalArgumentException::class.java) { SnapshotDigest.parse("") }
  }

  @Test
  fun `the digest as logged, in its fixed order`() {
    assertEquals(
      listOf(
        "state", "error", "refusal", "frames_submitted", "frames_accepted", "frames_queue_full", "frames_processed",
        "frames_locked", "frames_with_banner", "frames_camera_dropped", "states_decoded", "blocks_shown",
        "blocks_decoded", "blocks_lost_crc", "blocks_lost_not_converged", "blocks_lost_erased", "tracked",
        "full_not_locked", "full_lost", "realtime_held", "fps_sensor_5s", "fps_processed_5s", "states_per_s_5s",
        "offer_name", "offer_size", "verified_bytes", "file_size", "bytes_per_s_5s", "bytes_per_s_avg",
        "useful_kib_per_s_sensor", "cpu_cores_1s", "screen_locked", "macro_cell_px", "quad",
      ),
      SnapshotDigest.parse(searching).toMap().keys.toList(),
    )
  }
}
