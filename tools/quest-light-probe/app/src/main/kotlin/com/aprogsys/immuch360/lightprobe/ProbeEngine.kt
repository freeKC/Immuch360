package com.aprogsys.immuch360.lightprobe

import android.content.Context
import android.content.Intent
import android.hardware.camera2.CameraManager
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.os.StatFs
import android.os.SystemClock
import android.util.Log
import java.io.File
import java.nio.ByteBuffer
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong

/**
 * The probe's runs, one at a time on a thread of their own, for as long as the process lives: an activity hands them a
 * command and shows [status]; a run does not stop when its activity loses the focus or another one comes in front,
 * which is what the probe measures (the frames keep coming or they do not). Every run writes under
 * Android/data/<package>/files/probe/<run>/ (removed with the app) and logs under the tag Immuch360Probe. Device only.
 */
object ProbeEngine {
  private val worker = Executors.newSingleThreadExecutor { Thread(it, "probe run") }
  private val main = Handler(Looper.getMainLooper())
  private lateinit var app: Context

  @Volatile var status: String = ""
    private set

  @Volatile private var stopAsked = false

  @Volatile var focused = false
    private set

  @Volatile var resumed = false
    private set

  /** The activity in front of the probe's task, which starts the second activity (same task, as option c would) */
  @Volatile var host: LightProbeActivity? = null

  @Volatile var second: LightProbeSecondActivity? = null

  private val events = mutableListOf<ProbeEvent>()
  private var runStartMs = 0L

  fun init(context: Context) {
    if (!::app.isInitialized) app = context.applicationContext
  }

  fun variant(): String = if (BuildConfig.FEATURE_REQUIRED) "required" else "optional"

  /** An activity's focus or life changed */
  fun lifecycle(what: String, focused: Boolean? = null, resumed: Boolean? = null) {
    focused?.let { this.focused = it }
    resumed?.let { this.resumed = it }
    event(what)
  }

  fun event(what: String) {
    val t = if (runStartMs > 0) SystemClock.elapsedRealtime() - runStartMs else -1
    synchronized(events) { events.add(ProbeEvent(t, what)) }
    Log.i(ProbeLog.TAG, "event t=$t $what")
  }

  fun stop() {
    stopAsked = true
  }

  fun submit(command: ProbeCommand) {
    if (command.mode == Mode.STOP) {
      stop()
      return
    }
    worker.execute {
      stopAsked = false
      runStartMs = SystemClock.elapsedRealtime()
      synchronized(events) { events.clear() }
      var folder: File? = null
      var error: String? = null
      try {
        folder = run(command) { folder = it }
      } catch (e: Throwable) {
        Log.e(ProbeLog.TAG, "run ${command.run} failed", e)
        error = e.toString()
        setStatus("${command.run}: ${e.message}")
      } finally {
        runStartMs = 0
        // The last line of every run: measure.sh waits for it
        Log.i(ProbeLog.TAG, "end " + ProbeLog.end(command.run, folder?.name, command.mode, error))
      }
    }
  }

  private fun setStatus(text: String) {
    status = text
  }

  fun root(): File = (app.getExternalFilesDir("probe") ?: File(app.filesDir, "probe")).also { it.mkdirs() }

  /** A folder for the run [name], never one that exists: name-2, name-3 and so on */
  private fun runDir(name: String): File {
    var dir = File(root(), name)
    var n = 2
    while (dir.exists()) dir = File(root(), "$name-${n++}")
    dir.mkdirs()
    return dir
  }

  fun now(): String = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.ROOT).format(Date())

  /** The run of [c]; [made] hears of its folder as soon as it exists, so that a run that fails still names it */
  private fun run(c: ProbeCommand, made: (File) -> Unit): File? {
    val dir = when (c.mode) {
      Mode.ASK, Mode.STOP -> return null
      else -> runDir(c.run).also(made)
    }
    when (c.mode) {
      Mode.INVENTORY -> inventory(c, dir)
      Mode.MATRIX -> matrix(c, dir)
      Mode.RECEIVE -> receive(c, dir)
      Mode.SAVE -> save(c, dir)
      Mode.REPLAY -> replay(c, dir)
      Mode.VERDICT -> verdict(c, dir)
      Mode.ASK, Mode.STOP -> Unit
    }
    return dir
  }

  private fun write(file: File, text: String) {
    file.parentFile?.mkdirs()
    file.writeText(text)
  }

  private fun inventory(c: ProbeCommand, dir: File) {
    setStatus("${dir.name}: listing the cameras")
    val map = CameraInventory.take(app, dir.name, variant())
    write(File(dir, "inventory.json"), Json.write(map) + "\n")
    val perms = map["permissions"]
    val passthrough = map["passthrough"]
    val line = "inventory ${dir.name}: ${map["camera_count"]} camera(s), passthrough $passthrough, permissions $perms"
    Log.i(ProbeLog.TAG, line)
    setStatus(line)
  }

  /** The camera of the command: by Meta's tags, or by the id given by hand */
  private fun chooseCamera(c: ProbeCommand): Pair<String, String>? {
    val manager = app.getSystemService(CameraManager::class.java)
    c.cameraId?.let { return it to "id" }
    val chosen = PassthroughCameraPicker.pick(CameraInventory.descriptors(manager), c.position) ?: return null
    return chosen.id to "tags"
  }

  private fun capsOf(id: String): CameraCaps =
    CameraInventory.caps(app.getSystemService(CameraManager::class.java).getCameraCharacteristics(id))

  /** The entry a receive or a save films with: the size, rate and exposure asked, or an entry of the plan */
  private fun entryOf(c: ProbeCommand, caps: CameraCaps, seconds: Int): MatrixEntry {
    val plan = ProbePlan.build(caps, seconds, Int.MAX_VALUE / 2)
    require(plan.entries.isNotEmpty()) { "the camera offers no YUV size" }
    if (c.size == null && c.fps == null && c.exposure == null) {
      val i = c.entry ?: 0
      require(i in plan.entries.indices) { "entry $i of ${plan.entries.size}" }
      return plan.entries[i]
    }
    val size = c.size ?: plan.entries.first().size
    require(caps.yuvSizes.any { it.size == size }) { "$size is not a YUV size of this camera" }
    val fps = c.fps?.let { f -> caps.aeFpsRanges.firstOrNull { it.lower == f && it.upper == f } ?: FpsRange(f, f) }
      ?: plan.entries.first().fps
    val exposure = ProbePlan.exposures(caps).firstOrNull { it.kind == (c.exposure ?: ExposureKind.AUTO) }
      ?: throw IllegalArgumentException("exposure ${c.exposure} is not possible on this camera")
    return MatrixEntry(0, size, fps, exposure, seconds, ProbePlan.reachable(caps, size, fps))
  }

  private fun largest(caps: CameraCaps): Size? = caps.yuvSizes.map { it.size }.maxByOrNull { it.area }

  private class CountingSink(private val sink: FrameSink?) {
    val frames = AtomicLong()
    val accepted = AtomicLong()
    val queueFull = AtomicLong()
    val refused = AtomicLong()
    private var number = 0L

    fun submit(plane: ByteBuffer, width: Int, height: Int, rowStride: Int, timestampNs: Long) {
      frames.incrementAndGet()
      val s = sink ?: return
      when (val status = s.submit(plane, width, height, rowStride, timestampNs, number++)) {
        FrameSink.QUEUE_FULL -> queueFull.incrementAndGet()
        else -> if (status >= 0) accepted.incrementAndGet() else refused.incrementAndGet()
      }
    }

    fun counts() = Counts(frames.get(), accepted.get(), queueFull.get(), refused.get())
  }

  private class Outcome(
    val capture: ProbeCapture?,
    val counts: Counts,
    val receive: ReceiveOutcome?,
    val cpuMs: Long,
    val thermalMax: Int?,
    val error: String?,
    val seconds: Double,
  )

  /**
   * One capture of [entry] for [seconds], its frames to a fresh receiver when [receiveDir] is given (the first offer
   * confirmed), the first [saveSeconds] of them to a frame file in [saveDir]: one line a second, the snapshot of the
   * library a second, the thermal status every 5 s, the second activity at the times asked, the camera opened again
   * when it was taken and the probe is in front again.
   */
  private fun capture(
    c: ProbeCommand,
    dir: File,
    cameraId: String,
    entry: MatrixEntry,
    seconds: Int,
    receiveDir: File?,
    saveDir: File?,
    saveSeconds: Int,
  ): Outcome {
    val receiver = receiveDir?.let {
      val loaded = RxReceiver.load()
      if (loaded.isFailure) {
        return Outcome(null, Counts(0, 0, 0, 0), null, 0, null, "library: ${loaded.exceptionOrNull()}", 0.0)
      }
      RxReceiver.open(it)
    }
    val expected = c.sha256?.let(ReceiveRun::unhex)
    val run = receiver?.let { ReceiveRun(it, expected) }
    val sink = CountingSink(receiver)
    var saver: FrameSaver? = null
    if (saveDir != null && saveSeconds > 0) {
      val need = SpaceRule.bytesFor(entry.size.width, entry.size.height, entry.fps.upper, saveSeconds)
      val free = StatFs(root().path).availableBytes
      if (SpaceRule.canSave(free, need)) {
        val size = entry.size
        saver = FrameSaver(saveDir, size.width, size.height, size.width, entry.fps.upper * saveSeconds)
      } else {
        event("frames not saved: $free bytes free, $need needed, 2 GiB kept free")
      }
    }
    val consumer = FrameConsumer { plane, w, h, stride, ts ->
      sink.submit(plane, w, h, stride, ts)
      saver?.offer(plane, stride, ts)
    }
    var cap = ProbeCapture(app, cameraId, entry, consumer, ::event)
    val seconds1 = File(dir, "seconds.jsonl")
    val snapshots = File(dir, "snapshots.jsonl")
    val power = app.getSystemService(PowerManager::class.java)
    var thermal: Int? = null
    var thermalMax: Int? = null
    var reopenings = 0
    var error: String? = null
    val start = SystemClock.elapsedRealtime()
    var lastSecond = 0
    var lastFrames = 0L
    var secondStarted = false
    var secondClosed = false
    if (!cap.start()) {
      error = cap.error
      event("capture did not start: $error")
    } else {
      while (!stopAsked) {
        val elapsed = SystemClock.elapsedRealtime() - start
        if (elapsed >= seconds * 1000L) break
        if (run?.poll(elapsed) == true) {
          event("reception finalized")
          break
        }
        val second = (elapsed / 1000).toInt()
        if (second > lastSecond) {
          lastSecond = second
          if (second % 5 == 0) {
            thermal = power.currentThermalStatus
            if (thermalMax == null || thermal > thermalMax) thermalMax = thermal
          }
          val newEvents = synchronized(events) { events.filter { it.tMs >= elapsed - 1000 }.map { it.what } }
          val raw = receiver?.snapshotJson()
          val digest = raw?.let { runCatching { SnapshotDigest.parse(it) }.getOrNull() }
          if (raw != null) snapshots.appendText(raw.replace('\n', ' ') + "\n")
          val counts = sink.counts()
          val line = ProbeLog.line(
            SecondLine(
              run = dir.name,
              mode = c.mode,
              t = second,
              counts = counts,
              fps1s = (counts.frames - lastFrames).toDouble(),
              exposureNs = cap.lastExposureNs,
              iso = cap.lastIso,
              focused = focused,
              resumed = resumed,
              cpuMs = Process.getElapsedCpuTime(),
              thermal = thermal,
              events = newEvents,
              snapshot = digest,
            ),
          )
          lastFrames = counts.frames
          seconds1.appendText(line + "\n")
          Log.i(ProbeLog.TAG, line)
          val got = digest?.verifiedBytes?.let { " checked $it B" } ?: ""
          setStatus("${dir.name} ${entry.label} t=$second s frames ${counts.frames} accepted ${counts.accepted}$got")
          if (c.secondAfter in 1..second && !secondStarted) {
            secondStarted = true
            startSecond()
          }
          if (c.secondCloseAfter in 1..second && secondStarted && !secondClosed) {
            secondClosed = true
            closeSecond()
          }
          if (cap.disconnected && resumed && reopenings < 3) {
            reopenings++
            event("opening the camera again ($reopenings)")
            cap.stop()
            cap = ProbeCapture(app, cameraId, entry, consumer, ::event)
            if (!cap.start()) event("the camera did not open again: ${cap.error}")
          }
        }
        Thread.sleep(POLL_MS)
      }
    }
    cap.stop()
    saver?.let {
      val saved = it.close(cap::saved)
      event("frames saved: $saved, dropped by the saver ${it.dropped}")
    }
    val elapsed = SystemClock.elapsedRealtime() - start
    val outcome = run?.finish(elapsed)
    receiver?.let { r ->
      r.finalPath()?.let { event("file kept at $it") }
      r.close()
    }
    return Outcome(cap, sink.counts(), outcome, Process.getElapsedCpuTime(), thermalMax, error, elapsed / 1000.0)
  }

  private fun summaryOf(
    c: ProbeCommand,
    dir: File,
    cameraId: String?,
    chosenBy: String?,
    entry: MatrixEntry?,
    caps: CameraCaps?,
    o: Outcome?,
    startedAt: Long,
    error: String? = null,
    replays: List<ReplayResult> = emptyList(),
  ): RunSummary = RunSummary(
    run = dir.name,
    mode = c.mode,
    variant = variant(),
    cameraId = cameraId,
    chosenBy = chosenBy,
    entry = entry,
    template = o?.capture?.template,
    sender = c.sender,
    distanceM = c.distanceM,
    largestSize = if (entry != null && caps != null) entry.size == largest(caps) else null,
    startedAtMs = startedAt,
    seconds = o?.seconds ?: 0.0,
    frames = o?.capture?.summary(),
    counts = o?.counts,
    receive = o?.receive,
    replays = replays,
    cpuMs = o?.cpuMs ?: Process.getElapsedCpuTime(),
    thermalMax = o?.thermalMax,
    events = synchronized(events) { events.toList() } +
      listOfNotNull(
        o?.capture?.let {
          ProbeEvent(-1, "result keys not android.*: ${it.vendorResultKeys}; skew ${it.rollingShutterSkewNs}")
        },
      ),
    error = error ?: o?.error,
  )

  private fun finishRun(dir: File, s: RunSummary) {
    val text = ProbeLog.summary(s)
    write(File(dir, "summary.json"), text)
    Log.i(ProbeLog.TAG, "summary " + text.trim())
    setStatus("${dir.name}: done, ${s.counts?.frames ?: 0} frames, ${s.receive?.verifiedBytes ?: 0} B checked")
  }

  private fun cameraOrFail(c: ProbeCommand, dir: File, startedAt: Long): Pair<String, String>? {
    val chosen = try {
      chooseCamera(c)
    } catch (e: Exception) {
      finishRun(dir, summaryOf(c, dir, null, null, null, null, null, startedAt, "the cameras could not be listed: $e"))
      return null
    }
    if (chosen == null) {
      finishRun(dir, summaryOf(c, dir, null, null, null, null, null, startedAt, "no passthrough camera by Meta's tags"))
    }
    return chosen
  }

  private fun matrix(c: ProbeCommand, dir: File) {
    val startedAt = System.currentTimeMillis()
    val (id, by) = cameraOrFail(c, dir, startedAt) ?: return
    val caps = capsOf(id)
    val plan = ProbePlan.build(caps, c.entrySeconds)
    write(
      File(dir, "matrix.json"),
      Json.write(
        linkedMapOf(
          "camera_id" to id,
          "chosen_by" to by,
          "cut" to plan.cut,
          "entries" to plan.entries.map(ProbeLog::entry),
        ),
      ) + "\n",
    )
    Log.i(ProbeLog.TAG, "matrix ${dir.name}: ${plan.entries.size} entries, ${plan.cut} cut by the time budget")
    for (entry in plan.entries) {
      if (stopAsked) break
      val sub = File(dir, entry.label).also { it.mkdirs() }
      synchronized(events) { events.clear() }
      runStartMs = SystemClock.elapsedRealtime()
      val o = capture(c, sub, id, entry, entry.seconds, File(sub, "rx"), null, 0)
      val s = summaryOf(c, sub, id, by, entry, caps, o, startedAt)
      finishRun(sub, s)
      File(dir, "matrix-summary.jsonl").appendText(ProbeLog.summary(s))
    }
    setStatus("${dir.name}: matrix done")
  }

  private fun receive(c: ProbeCommand, dir: File) {
    val startedAt = System.currentTimeMillis()
    val (id, by) = cameraOrFail(c, dir, startedAt) ?: return
    val caps = capsOf(id)
    val entry = entryOf(c, caps, c.seconds)
    val o = capture(c, dir, id, entry, c.seconds, File(dir, "rx"), File(dir, "frames"), c.saveSeconds)
    finishRun(dir, summaryOf(c, dir, id, by, entry, caps, o, startedAt))
  }

  private fun save(c: ProbeCommand, dir: File) {
    val startedAt = System.currentTimeMillis()
    val (id, by) = cameraOrFail(c, dir, startedAt) ?: return
    val caps = capsOf(id)
    val entry = entryOf(c, caps, c.seconds)
    val o = capture(c, dir, id, entry, c.seconds + 1, null, File(dir, "frames"), c.seconds)
    finishRun(dir, summaryOf(c, dir, id, by, entry, caps, o, startedAt))
  }

  private fun replay(c: ProbeCommand, dir: File) {
    val startedAt = System.currentTimeMillis()
    val source = File(root(), c.from!!)
    val frames = File(source, "frames")
    val reader = try {
      FrameFile.Reader(frames)
    } catch (e: Exception) {
      finishRun(dir, summaryOf(c, dir, null, null, null, null, null, startedAt, "no frames to replay: ${e.message}"))
      return
    }
    val loaded = RxReceiver.load()
    if (loaded.isFailure) {
      finishRun(dir, summaryOf(c, dir, null, null, null, null, null, startedAt, "library: ${loaded.exceptionOrNull()}"))
      return
    }
    // The sender and distance of the run whose frames these are, unless the command says them
    val from = runCatching { Json.parseObject(File(source, "summary.json").readText()) }.getOrNull()
    val command = c.copy(
      sender = c.sender ?: from?.str("sender")?.let { Sender.parse(it) },
      distanceM = c.distanceM ?: from?.double("distance_m"),
    )
    val results = mutableListOf<ReplayResult>()
    for (pace in Pace.entries) {
      if (stopAsked) break
      setStatus("${dir.name}: replay ${pace.label} of ${reader.timestampsNs.size} frames")
      val receiver = RxReceiver.open(File(dir, "rx-${pace.label}"))
      val run = ReceiveRun(receiver, command.sha256?.let(ReceiveRun::unhex))
      val replay = OfflineReplay(reader, receiver)
      var counts: ReplayCounts? = null
      val t = Thread { counts = replay.run(pace) }
      val start = SystemClock.elapsedRealtime()
      t.start()
      var endOfFrames: Long? = null
      while (!stopAsked) {
        val elapsed = SystemClock.elapsedRealtime() - start
        if (run.poll(elapsed)) break
        if (!t.isAlive && endOfFrames == null) endOfFrames = elapsed
        // The library goes on with the frames in its queue after the last one: 10 s more at most
        if (endOfFrames != null && elapsed - endOfFrames > 10_000) break
        Thread.sleep(POLL_MS)
      }
      replay.stopped = true
      t.join(30_000)
      val outcome = run.finish(SystemClock.elapsedRealtime() - start)
      receiver.close()
      val r = ReplayResult(counts ?: ReplayCounts(pace, 0, 0, 0, 0, 0, 0), outcome)
      results.add(r)
      Log.i(ProbeLog.TAG, "replay ${dir.name} ${pace.label}: ${r.counts}, ${r.receive}")
    }
    val s = summaryOf(command, dir, null, "replay of ${c.from}", null, null, null, startedAt, replays = results)
    finishRun(dir, s.copy(largestSize = from?.bool("largest_size")))
  }

  private fun verdict(c: ProbeCommand, dir: File) {
    val attempts = root().walkTopDown().filter { it.name == "summary.json" }.flatMap { file ->
      runCatching { ProbeLog.attempts(file.readText()) }.getOrDefault(emptyList())
    }.toList()
    val v = ProbeVerdict.of(attempts)
    val text = ProbeLog.verdict(v)
    write(File(dir, "verdict.json"), text + "\n")
    Log.i(ProbeLog.TAG, "verdict over ${attempts.size} reception(s): $text")
    setStatus("verdict: ${v.decision} ${v.rateClass ?: ""}, TV ${v.tv}")
  }

  private fun startSecond() {
    event("starting the second activity")
    main.post {
      val h = host
      if (h != null) {
        h.startActivity(Intent(h, LightProbeSecondActivity::class.java))
      } else {
        app.startActivity(Intent(app, LightProbeSecondActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
      }
    }
  }

  private fun closeSecond() {
    event("closing the second activity")
    main.post { second?.finish() }
  }

  private const val POLL_MS = 200L
}
