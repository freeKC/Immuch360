package com.aprogsys.immuch360.lightprobe

/**
 * What the probe keeps of the receiving library's snapshot (RxNative.nativeSnapshotJson, the Snapshot of
 * crates/vorqalux-rx/src/runtime/snapshot.rs at the pin): the screen it locked on, with the corners of the sending screen
 * in the frame and the measured size of a macro cell in camera pixels, the frames it processed, found no screen in or
 * refused, and the bytes it checked with their rate. A field the snapshot does not have (or has as null) is null here.
 */
data class SnapshotDigest(
  val state: String?,
  val locked: Boolean?,
  val macroCellPx: Double?,
  /** The sending screen's corners in the luminance plane: top left, top right, bottom right, bottom left */
  val quad: List<List<Double>>?,
  val tilesWithPackets: Int?,
  val screenAngleDeg: Double?,
  val timeToLockMs: Long?,
  val framesProcessed: Long?,
  val framesLocked: Long?,
  val framesNoScreen: Long?,
  val framesInvalid: Long?,
  val framesBusyDropped: Long?,
  val framesBacklogDropped: Long?,
  val fpsCaptureSensor5s: Double?,
  val procMsAvg5s: Double?,
  val offerName: String?,
  val offerSize: Long?,
  val verifiedBytes: Long?,
  val fileSize: Long?,
  val bytesPerSecond5s: Double?,
  val bytesPerSecondAvg: Double?,
  val packetsValid: Long?,
  val error: String?,
) {
  /** The digest as the probe logs it, keys in a fixed order */
  fun toMap(): Map<String, Any?> = linkedMapOf(
    "state" to state,
    "locked" to locked,
    "macro_cell_px" to macroCellPx,
    "quad" to quad,
    "tiles_with_packets" to tilesWithPackets,
    "screen_angle_deg" to screenAngleDeg,
    "time_to_lock_ms" to timeToLockMs,
    "frames_processed" to framesProcessed,
    "frames_locked" to framesLocked,
    "frames_no_screen" to framesNoScreen,
    "frames_invalid" to framesInvalid,
    "frames_busy_dropped" to framesBusyDropped,
    "frames_backlog_dropped" to framesBacklogDropped,
    "fps_capture_sensor_5s" to fpsCaptureSensor5s,
    "proc_ms_avg_5s" to procMsAvg5s,
    "offer_name" to offerName,
    "offer_size" to offerSize,
    "verified_bytes" to verifiedBytes,
    "file_size" to fileSize,
    "bytes_per_s_5s" to bytesPerSecond5s,
    "bytes_per_s_avg" to bytesPerSecondAvg,
    "packets_valid" to packetsValid,
    "error" to error,
  )

  companion object {
    /** The digest of a snapshot; an IllegalArgumentException when [json] is not a JSON object */
    fun parse(json: String): SnapshotDigest {
      val root = Json.parseObject(json)
      val screen = root.obj("screen")
      val frames = root.obj("frames")
      val progress = root.obj("progress")
      val throughput = root.obj("throughput")
      val manifest = root.obj("manifest") ?: root.obj("pending_manifest")
      val counters = root.obj("counters")
      return SnapshotDigest(
        state = root.str("state"),
        locked = screen?.bool("locked"),
        macroCellPx = screen?.double("macro_cell_px"),
        quad = screen?.list("quad")?.let(::corners),
        tilesWithPackets = screen?.int("tiles_with_packets"),
        screenAngleDeg = screen?.double("screen_angle_deg"),
        timeToLockMs = screen?.long("time_to_lock_ms"),
        framesProcessed = frames?.long("processed"),
        framesLocked = frames?.long("locked"),
        framesNoScreen = frames?.long("no_screen"),
        framesInvalid = frames?.long("invalid"),
        framesBusyDropped = frames?.long("busy_dropped"),
        framesBacklogDropped = frames?.long("backlog_dropped"),
        fpsCaptureSensor5s = frames?.double("fps_capture_sensor_5s"),
        procMsAvg5s = frames?.double("proc_ms_avg_5s"),
        offerName = manifest?.str("safe_name"),
        offerSize = manifest?.long("file_size"),
        verifiedBytes = progress?.long("verified_bytes"),
        fileSize = progress?.long("file_size"),
        bytesPerSecond5s = throughput?.double("verified_bytes_per_s_5s"),
        bytesPerSecondAvg = throughput?.double("verified_bytes_per_s_avg"),
        packetsValid = counters?.long("packets_valid"),
        error = root.str("error"),
      )
    }

    /** Four [x, y] corners, or null when the list is not that */
    private fun corners(list: List<Any?>): List<List<Double>>? {
      if (list.size != 4) return null
      return list.map { corner ->
        val xy = (corner as? List<*>)?.map { (it as? Number)?.toDouble() } ?: return null
        if (xy.size != 2 || xy.any { it == null }) return null
        xy.map { it!! }
      }
    }
  }
}
