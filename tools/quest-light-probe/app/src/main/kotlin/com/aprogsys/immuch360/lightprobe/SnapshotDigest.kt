package com.aprogsys.immuch360.lightprobe

/**
 * What the probe keeps of the receiving library's snapshot (RxNative.nativeSnapshotJson). The receiver nativeOpen
 * makes is VORQALUX's FF1 fast session, whose snapshot is FastSnapshot of
 * crates/vorqalux-rx/src/runtime/fast/snapshot.rs at the pin: the frames it took, locked on and read a banner in, the
 * states and blocks it decoded or lost, the tracking of its markers, the bytes it proved and their rate on the
 * sensor's clock. That snapshot has no screen geometry: the corners of the sending screen (quad) and the size of a
 * macro cell in camera pixels (macro_cell_px) exist only in the snapshot of VORQALUX's P0 runtime
 * (runtime/snapshot.rs); they are read when a snapshot has them and are null otherwise. A field a snapshot does not
 * have (or has as null) is null.
 */
data class SnapshotDigest(
  val state: String?,
  val error: String?,
  val refusal: String?,
  val framesSubmitted: Long?,
  val framesAccepted: Long?,
  val framesQueueFull: Long?,
  val framesProcessed: Long?,
  val framesLocked: Long?,
  val framesWithBanner: Long?,
  val framesCameraDropped: Long?,
  val statesDecoded: Long?,
  val blocksShown: Long?,
  val blocksDecoded: Long?,
  val blocksLostCrc: Long?,
  val blocksLostNotConverged: Long?,
  val blocksLostErased: Long?,
  val tracked: Long?,
  val fullNotLocked: Long?,
  val fullLost: Long?,
  val realtimeHeld: Boolean?,
  val fpsSensor5s: Double?,
  val fpsProcessed5s: Double?,
  val statesPerSecond5s: Double?,
  val offerName: String?,
  val offerSize: Long?,
  val verifiedBytes: Long?,
  val fileSize: Long?,
  val bytesPerSecond5s: Double?,
  val bytesPerSecondAvg: Double?,
  /** KiB/s of the file on the sensor's clock, once complete */
  val usefulKibPerSecondSensor: Double?,
  val cpuCores1s: Double?,
  /** P0 snapshots only: the screen locked now */
  val screenLocked: Boolean? = null,
  /** P0 snapshots only: the size of a macro cell at the centre of the screen, in camera pixels */
  val macroCellPx: Double? = null,
  /** P0 snapshots only: the sending screen's corners in the luminance plane (top left, top right, bottom right, left) */
  val quad: List<List<Double>>? = null,
) {
  /** The digest as the probe logs it, keys in a fixed order */
  fun toMap(): Map<String, Any?> = linkedMapOf(
    "state" to state,
    "error" to error,
    "refusal" to refusal,
    "frames_submitted" to framesSubmitted,
    "frames_accepted" to framesAccepted,
    "frames_queue_full" to framesQueueFull,
    "frames_processed" to framesProcessed,
    "frames_locked" to framesLocked,
    "frames_with_banner" to framesWithBanner,
    "frames_camera_dropped" to framesCameraDropped,
    "states_decoded" to statesDecoded,
    "blocks_shown" to blocksShown,
    "blocks_decoded" to blocksDecoded,
    "blocks_lost_crc" to blocksLostCrc,
    "blocks_lost_not_converged" to blocksLostNotConverged,
    "blocks_lost_erased" to blocksLostErased,
    "tracked" to tracked,
    "full_not_locked" to fullNotLocked,
    "full_lost" to fullLost,
    "realtime_held" to realtimeHeld,
    "fps_sensor_5s" to fpsSensor5s,
    "fps_processed_5s" to fpsProcessed5s,
    "states_per_s_5s" to statesPerSecond5s,
    "offer_name" to offerName,
    "offer_size" to offerSize,
    "verified_bytes" to verifiedBytes,
    "file_size" to fileSize,
    "bytes_per_s_5s" to bytesPerSecond5s,
    "bytes_per_s_avg" to bytesPerSecondAvg,
    "useful_kib_per_s_sensor" to usefulKibPerSecondSensor,
    "cpu_cores_1s" to cpuCores1s,
    "screen_locked" to screenLocked,
    "macro_cell_px" to macroCellPx,
    "quad" to quad,
  )

  companion object {
    /** The digest of a snapshot; an IllegalArgumentException when [json] is not a JSON object */
    fun parse(json: String): SnapshotDigest {
      val root = Json.parseObject(json)
      val frames = root.obj("frames")
      val states = root.obj("states")
      val blocks = root.obj("blocks")
      val pipeline = root.obj("pipeline")
      val tracking = pipeline?.obj("tracking")
      val throughput = root.obj("throughput")
      val window = throughput?.obj("window")
      val progress = root.obj("progress")
      val manifest = root.obj("manifest") ?: root.obj("pending_manifest")
      val screen = root.obj("screen")
      return SnapshotDigest(
        state = root.str("state"),
        error = root.str("error"),
        refusal = root.str("refusal"),
        framesSubmitted = frames?.long("submitted"),
        framesAccepted = frames?.long("accepted"),
        framesQueueFull = frames?.long("refused_queue_full"),
        framesProcessed = frames?.long("processed"),
        framesLocked = frames?.long("locked"),
        framesWithBanner = frames?.long("with_banner"),
        framesCameraDropped = frames?.long("camera_dropped"),
        statesDecoded = states?.long("decoded"),
        blocksShown = blocks?.long("shown"),
        blocksDecoded = blocks?.long("decoded"),
        blocksLostCrc = blocks?.long("lost_crc"),
        blocksLostNotConverged = blocks?.long("lost_not_converged"),
        blocksLostErased = blocks?.long("lost_erased"),
        tracked = tracking?.long("tracked"),
        fullNotLocked = tracking?.long("full_not_locked"),
        fullLost = tracking?.long("full_lost"),
        realtimeHeld = pipeline?.bool("realtime_held"),
        fpsSensor5s = window?.double("fps_sensor"),
        fpsProcessed5s = window?.double("fps_processed"),
        statesPerSecond5s = window?.double("states_per_s"),
        offerName = manifest?.str("safe_name"),
        offerSize = manifest?.long("file_size"),
        verifiedBytes = progress?.long("verified_bytes"),
        fileSize = progress?.long("file_size"),
        bytesPerSecond5s = window?.double("verified_bytes_per_s") ?: throughput?.double("verified_bytes_per_s_5s"),
        bytesPerSecondAvg = throughput?.double("verified_bytes_per_s_avg"),
        usefulKibPerSecondSensor = throughput?.double("useful_kio_s_sensor"),
        cpuCores1s = root.obj("process")?.double("cpu_cores_1s"),
        screenLocked = screen?.bool("locked"),
        macroCellPx = screen?.double("macro_cell_px"),
        quad = screen?.list("quad")?.let { corners(it) },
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
