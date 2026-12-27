package com.aprogsys.immuch360.lightprobe

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

/**
 * What the probe keeps of the library's snapshot, on snapshots written as Snapshot of
 * crates/vorqalux-rx/src/runtime/snapshot.rs serialises it at the pin (field names, nesting, nulls); RealLibraryTest
 * reads one from the library itself
 */
class SnapshotDigestTest {
  /** A receiving snapshot, its arrays and objects as the library writes them, some cut short */
  private val receiving = """
    {"abi":2,"state":"RECEIVING","rx_state":"RECEIVING","paused":false,"error":null,"background_error":null,
     "last_rejection":null,"last_frame_error":null,"pending_manifest":null,
     "manifest":{"manifest_id":"ab12","safe_name":"IMG_0042.jpg","file_size":348160,"chunk_count":2,
       "file_sha256":"00ff","resumable":false,"required_disk_bytes":700000,"rejected":false},
     "progress":{"verified_bytes":262144,"file_size":348160,"fraction":0.7529,"chunk_count":2,"symbols_needed":512,
       "symbols_useful":400},
     "chunks":{"missing":0,"partial":1,"decoding":0,"verified":1,"quarantined":0},
     "chunk_map":{"chunks_per_cell":1,"cells":2,"worst":"VP","verified":[1,0]},
     "lanes":[{"lane":"c2:3","packets_valid":0,"packets_valid_per_s_5s":null,"rs_crc_failures":3,"attempts":40,
       "crc_rate_5s":null,"crc_rate_cumulative":0.0,"snr":4.5,"contrast":0.2,"tiles_active_last":0,"active":false,
       "rs_corrected_bytes":0,"erasures":0,"rx":{"new":0}}],
     "active_lanes":["c4:3","c6:0"],
     "throughput":{"window_ms":5000,"verified_bytes_per_s_5s":13107.2,"verified_bytes_per_s_avg":11234.5,
       "optical_verified_bytes":262144,"resumed_verified_bytes":null,"new_symbols_per_s_5s":20.5,
       "new_fragment_bytes_per_s_5s":12000.0},
     "time":{"since_create_ms":30000,"wall_ms":29000,"active_ms":29000,"session_active_ms":23000},
     "screen":{"locked":true,"last_lock_age_ms":12,"quad":[[101.5,80.5],[1630.25,92.0],[1622.0,860.75],[96.0,850.5]],
       "quad_display":[[101.5,80.5],[1630.25,92.0],[1622.0,860.75],[96.0,850.5]],"image_width":1728,
       "image_height":1728,"rotation_deg":0,"macro_cell_px":6.18,"residual_rms_px":0.4,"markers_mask":15,
       "tracked":true,"display_quadrant_deg":0,"screen_angle_deg":7.5,"tiles_with_packets":11,
       "time_to_lock_ms":850,"last_relock_ms":null,"lock_acquisitions":3},
     "frames":{"processed":1700,"locked":1500,"no_screen":150,"invalid":0,"busy_dropped":30,"backlog_dropped":2,
       "packets_backlog_dropped":0,"paused_ignored":0,"demod_panics":0,"backlog_batches":0,"timestamp_gap_frames":4,
       "timestamp_regressions":0,"fps_processing_5s":58.2,"fps_capture_sensor_5s":59.3,"proc_ms_avg":9.1,
       "proc_ms_max":31.0,"proc_ms_avg_5s":8.7,"last_width":1728,"last_height":1728,"last_rotation_deg":0,
       "last_exposure_ns":null,"last_iso":null,"last_frame_duration_ns":null,"last_readout_skew_ns":null},
     "storage":{"temp_disk_bytes":100000,"temp_disk_cap":200000,"prebuffer_symbols":0},
     "counters":{"packets_valid":4210,"fragments_new":300,"fragments_duplicate":20,"symbols_new":400,
       "symbols_duplicate":30,"fragment_conflicts":0,"symbol_conflicts":0,"quarantines":0,"rs_crc_failures":77},
     "rx_counters":{"fragments_new":300},"final_file":null,
     "process":{"rss_bytes":90000000,"cpu_time_ns":12000000000,"thermal_status":null,"trace_active":false},
     "tiles":[],"tiles_overflow":0,"frame_dump":null,"funnel":{},"funnel_rates":{}}
  """.trimIndent()

  /** A searching snapshot: nothing locked yet, the screen's fields null, no progress */
  private val searching = """
    {"abi":2,"state":"SEARCHING","rx_state":"SEARCHING","paused":false,"error":null,"pending_manifest":null,
     "manifest":null,"progress":null,
     "throughput":{"window_ms":5000,"verified_bytes_per_s_5s":null,"verified_bytes_per_s_avg":null},
     "screen":{"locked":false,"last_lock_age_ms":null,"quad":null,"quad_display":null,"macro_cell_px":null,
       "tiles_with_packets":null,"screen_angle_deg":null,"time_to_lock_ms":null,"lock_acquisitions":0},
     "frames":{"processed":240,"locked":0,"no_screen":240,"invalid":0,"busy_dropped":0,"backlog_dropped":0,
       "fps_capture_sensor_5s":null,"proc_ms_avg_5s":3.2},
     "counters":{"packets_valid":0}}
  """.trimIndent()

  @Test
  fun `a receiving snapshot: the locked screen, its corners and cell size, the frames, the bytes and the rate`() {
    val d = SnapshotDigest.parse(receiving)
    assertEquals("RECEIVING", d.state)
    assertEquals(true, d.locked)
    assertEquals(6.18, d.macroCellPx!!, 1e-9)
    assertEquals(listOf(listOf(101.5, 80.5), listOf(1630.25, 92.0), listOf(1622.0, 860.75), listOf(96.0, 850.5)), d.quad)
    assertEquals(11, d.tilesWithPackets)
    assertEquals(7.5, d.screenAngleDeg!!, 1e-9)
    assertEquals(850L, d.timeToLockMs)
    assertEquals(1700L, d.framesProcessed)
    assertEquals(1500L, d.framesLocked)
    assertEquals(150L, d.framesNoScreen)
    assertEquals(0L, d.framesInvalid)
    assertEquals(30L, d.framesBusyDropped)
    assertEquals(2L, d.framesBacklogDropped)
    assertEquals(59.3, d.fpsCaptureSensor5s!!, 1e-9)
    assertEquals(8.7, d.procMsAvg5s!!, 1e-9)
    assertEquals("IMG_0042.jpg", d.offerName)
    assertEquals(348160L, d.offerSize)
    assertEquals(262144L, d.verifiedBytes)
    assertEquals(348160L, d.fileSize)
    assertEquals(13107.2, d.bytesPerSecond5s!!, 1e-9)
    assertEquals(11234.5, d.bytesPerSecondAvg!!, 1e-9)
    assertEquals(4210L, d.packetsValid)
    assertNull(d.error)
  }

  @Test
  fun `a searching snapshot: nulls stay null, the counts are read`() {
    val d = SnapshotDigest.parse(searching)
    assertEquals("SEARCHING", d.state)
    assertEquals(false, d.locked)
    assertNull(d.macroCellPx)
    assertNull(d.quad)
    assertNull(d.tilesWithPackets)
    assertEquals(240L, d.framesNoScreen)
    assertNull(d.fpsCaptureSensor5s)
    assertNull(d.offerName)
    assertNull(d.verifiedBytes)
    assertNull(d.bytesPerSecond5s)
  }

  @Test
  fun `the offer waiting for consent names the file before the session starts`() {
    val d = SnapshotDigest.parse("""{"state":"AWAIT_CONFIRMATION","manifest":null,"pending_manifest":{"safe_name":"a.bin","file_size":1024}}""")
    assertEquals("a.bin", d.offerName)
    assertEquals(1024L, d.offerSize)
  }

  @Test
  fun `a snapshot of another shape gives nulls, never a crash; an error is kept`() {
    val d = SnapshotDigest.parse("""{"state":"ERROR","error":"store in use","screen":{"quad":[[1,2],[3,4]]},"frames":[]}""")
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
    val d = SnapshotDigest.parse(searching)
    assertEquals(
      listOf(
        "state", "locked", "macro_cell_px", "quad", "tiles_with_packets", "screen_angle_deg", "time_to_lock_ms",
        "frames_processed", "frames_locked", "frames_no_screen", "frames_invalid", "frames_busy_dropped",
        "frames_backlog_dropped", "fps_capture_sensor_5s", "proc_ms_avg_5s", "offer_name", "offer_size", "verified_bytes",
        "file_size", "bytes_per_s_5s", "bytes_per_s_avg", "packets_valid", "error",
      ),
      d.toMap().keys.toList(),
    )
  }
}
