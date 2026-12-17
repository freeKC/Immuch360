package app.alextran.immich.immersive

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import app.alextran.immich.immersive.splat.SplatBuild
import app.alextran.immich.spherical.StabilizationInbox
import app.alextran.immich.spherical.StabilizationTable
import io.flutter.plugin.common.BinaryMessenger

/**
 * Host side of the ImmersiveApi pigeon: device detection, launch of the immersive viewer, and the media Flutter
 * shows in place when the viewer asks for the previous or the next one.
 */
class ImmersiveApiImpl(context: Context) : ImmersiveApi {
  private val appContext = context.applicationContext

  companion object {
    /**
     * Events towards Flutter, attached by MainActivity for the engine of the app UI and detached when that engine goes
     * away, so that a destroyed engine is not kept alive. The viewer is its own activity and only finds Flutter
     * through this. Read and written on the main thread.
     */
    @Volatile
    var events: ImmersiveEvents? = null
      private set

    /** The messenger [events] sends through, to detach only the engine that attached */
    private var eventsMessenger: BinaryMessenger? = null

    private val mainHandler = Handler(Looper.getMainLooper())

    fun attachEvents(messenger: BinaryMessenger) {
      eventsMessenger = messenger
      events = ImmersiveEvents(messenger)
    }

    /** Drops the events only when they still belong to [messenger], so a newer MainActivity keeps its own */
    fun detachEvents(messenger: BinaryMessenger) {
      if (eventsMessenger === messenger) {
        eventsMessenger = null
        events = null
      }
    }

    /** Runs [block] on the main thread, the only thread the Flutter API may be called from. */
    private fun onMainThread(block: () -> Unit) {
      if (Looper.myLooper() == Looper.getMainLooper()) block() else mainHandler.post { block() }
    }

    /**
     * Tells Flutter the viewer of [openingId] closed on the media at [url] (the one shown last, which may be a previous
     * or next one), with the stereo layout and the coverage it showed and the playback position of a video
     * ([positionMs], 0 for a photo), so that the app keeps the corrections for that media and resumes its flat player
     * there. Flutter drops the event of an opening it no longer follows. The result is ignored. Without an engine for
     * the app UI the event is dropped.
     */
    fun notifyClosed(
      openingId: Long,
      url: String,
      stereoLayout: ImmersiveStereoLayout,
      coverage: ImmersiveSphereCoverage,
      positionMs: Long,
    ) {
      onMainThread {
        val current = events
        if (current == null) {
          Log.i(TAG, "no Flutter engine to tell that the immersive viewer closed")
          return@onMainThread
        }
        current.closed(openingId, url, stereoLayout, coverage, positionMs) { result ->
          result.exceptionOrNull()?.let { Log.w(TAG, "Flutter did not get the closed event", it) }
        }
      }
    }

    /**
     * Tells Flutter where the film at [url] is in the viewer of [openingId]: [positionMs] of [durationMs] (see
     * [WatchReport]), so that the app keeps it as its own player does, and the film resumes there next time. Flutter
     * drops the event of an opening it no longer follows; without an engine for the app UI the event is dropped.
     */
    fun notifyProgress(openingId: Long, url: String, positionMs: Long, durationMs: Long) {
      onMainThread {
        val current = events
        if (current == null) {
          Log.i(TAG, "no Flutter engine to tell where the film is")
          return@onMainThread
        }
        current.progress(openingId, url, positionMs, durationMs) { result ->
          result.exceptionOrNull()?.let { Log.w(TAG, "Flutter did not get the progress event", it) }
        }
      }
    }

    /**
     * Tells Flutter the user turned the stabilisation with the camera's gyroscope on or off ([enabled]) in the viewer
     * of [openingId], so that the setting of the app follows, as with the phone's player. Without an engine for the
     * app UI the event is dropped.
     */
    fun notifyStabilizationChanged(openingId: Long, enabled: Boolean) {
      onMainThread {
        val current = events
        if (current == null) {
          Log.i(TAG, "no Flutter engine to tell the stabilisation setting")
          return@onMainThread
        }
        current.stabilizationChanged(openingId, enabled) { result ->
          result.exceptionOrNull()?.let { Log.w(TAG, "Flutter did not get the stabilisation event", it) }
        }
      }
    }

    /**
     * Tells Flutter the user chose the relief strength [strength] (subtle, normal or strong) or the first view [mode]
     * of the reliefs (stereo or mesh25d, null when only the strength changed) in the viewer of [openingId], so that
     * the AI settings of the app follow (issue 19, point 4). Without an engine for the app UI the event is dropped.
     */
    fun notifyReliefSettingsChanged(openingId: Long, strength: String, mode: String?) {
      onMainThread {
        val current = events
        if (current == null) {
          Log.i(TAG, "no Flutter engine to tell the relief settings")
          return@onMainThread
        }
        current.reliefSettingsChanged(openingId, strength, mode) { result ->
          result.exceptionOrNull()?.let { Log.w(TAG, "Flutter did not get the relief settings event", it) }
        }
      }
    }

    /**
     * Tells Flutter the user chose the background [background] (black, blurred or passthrough) and the transition
     * [transition] (none, crossFade or slide) of the photos of a flat screen on the panel of the viewer of [openingId],
     * so that the settings of the app follow (issue 19). Without an engine for the app UI the event is dropped.
     */
    fun notifySlideshowLookChanged(openingId: Long, background: String, transition: String) {
      onMainThread {
        val current = events
        if (current == null) {
          Log.i(TAG, "no Flutter engine to tell the slideshow background and transition")
          return@onMainThread
        }
        current.slideshowLookChanged(openingId, background, transition) { result ->
          result.exceptionOrNull()?.let { Log.w(TAG, "Flutter did not get the slideshow look event", it) }
        }
      }
    }

    /**
     * Asks Flutter, under [requestId], for the media [step] places away from the one shown (+1 next, -1 previous) in
     * the viewer of [openingId]. [stereoLayout] and [coverage] are what the viewer shows now, which the app keeps for
     * that media before moving on. [callback] runs on the main thread with true once Flutter found one and showed it
     * through [showAdjacent] with the same [requestId], false when there is none in that direction, Flutter gave up,
     * or Flutter no longer follows that opening, and null when no app engine can answer: none attached, or the
     * message did not reach a Dart handler. An error thrown on the Dart side also gives null, the viewer then tells
     * the user to go back to the app, where the media can still be changed.
     */
    fun requestAdjacent(
      openingId: Long,
      requestId: Long,
      step: Int,
      stereoLayout: ImmersiveStereoLayout,
      coverage: ImmersiveSphereCoverage,
      callback: (Boolean?) -> Unit,
    ) {
      onMainThread {
        val current = events
        if (current == null) {
          Log.i(TAG, "no Flutter engine to ask for the adjacent media")
          callback(null)
          return@onMainThread
        }
        current.requestAdjacent(openingId, requestId, step.toLong(), stereoLayout, coverage) { result ->
          result.exceptionOrNull()?.let { Log.w(TAG, "Flutter did not answer the adjacent media request", it) }
          callback(result.getOrNull())
        }
      }
    }
  }

  override fun isHorizonOs(): Boolean = isHorizonOsDevice()

  /** False in the store build, see SplatBuild: its signing certificate is read once per process */
  override fun splatsInThisBuild(): Boolean = SplatBuild.offersSplats(appContext)

  /**
   * [headers] stays in the pigeon signature but is ignored: HttpClientManager already adds the user's custom
   * headers (and the session cookie) to every OkHttp and Cronet request, adding them again would duplicate them.
   * [stereoLayout] is the 3D layout Flutter guessed from the media size, [stereoLabels] the translated labels of
   * the 3D control and of the field of view control ("coverage", "coverage_full", "coverage_half"). [coverage] is
   * how much of the sphere the media covers: all of it, or the front half for a VR180 media. [startPositionMs] is
   * where a video starts, so that the immersive view carries on from the flat player. [openingId] identifies this
   * opening: the viewer sends it back with every event, so that Flutter can tell the events of the viewer it follows
   * from those of an earlier one. While the viewer is in front, a new open from the app replaces its media in place
   * as a fresh opening, with its own id (the activity is single task and gets the intent in onNewIntent). Previous
   * and next never come this way, see [showAdjacent]. [fallbackUrl] is the server's transcoded stream of a video,
   * played once instead of [url] when the headset cannot decode the original or when it fails. [rawProjection] is the
   * JSON calibration of a raw dual fisheye video, which the viewer stitches on the headset; null for an
   * equirectangular media and for a raw photo, which Flutter stitched already. [stereoPair] is the JSON of the two eyes
   * of an Apple spatial photo, null for any other media; it travels as an extra of the intent so that the viewer can
   * show both eyes on a flat quad. [reverseThumbstickTurn] is the "Reverse thumbstick turn" setting of the app: the
   * right thumbstick then turns the sphere the other way. [sharpFlatScreens] is its "Sharper flat screens" setting:
   * the photos of a flat screen on a compositor quad layer, and the compositor filters on the flat screens. [kiosk] is
   * the JSON of the kiosk mode (see [KioskOptions]), null for any other opening. [sourceNotice] is what to tell of the
   * file Flutter chose for a video, decodability first, and [sourceRefusal] what to say instead of playing a video
   * nothing the server has decodes on the headset; null for nothing. [gaussianSplats] is the "Gaussian splats" setting
   * (lot S5): off, the viewer does not register the splat module. [watchMinDurationMs] is the threshold of "Remember
   * where I stopped", -1 off (see [WatchReport]), and [startNotice] what to say once the video plays ("Resumed at
   * 42:10"), null for nothing.
   */
  override fun open(
    url: String,
    headers: Map<String, String>,
    isVideo: Boolean,
    title: String,
    stereoLayout: ImmersiveStereoLayout,
    stereoLabels: Map<String, String>,
    coverage: ImmersiveSphereCoverage,
    startPositionMs: Long,
    openingId: Long,
    fallbackUrl: String?,
    rawProjection: String?,
    stereoPair: String?,
    reverseThumbstickTurn: Boolean,
    sharpFlatScreens: Boolean,
    kiosk: String?,
    sourceNotice: String?,
    sourceRefusal: String?,
    gaussianSplats: Boolean,
    watchMinDurationMs: Long,
    startNotice: String?,
    slideshowSeconds: Long,
    slideshowBackground: String,
    slideshowTransition: String,
  ) {
    if (!isHorizonOsDevice()) {
      throw FlutterError("unsupported", "The immersive viewer needs a Meta Quest headset", null)
    }
    if (!SpatialSdkSupport.here) {
      // The SDK would end the app in the viewer's onCreate (see SpatialSdkSupport): Flutter asks to update the headset
      Log.w(TAG, "immersive viewer refused: Android API ${Build.VERSION.SDK_INT}, the Spatial SDK needs API 33")
      throw FlutterError(
        SpatialSdkSupport.TOO_OLD_ERROR,
        "The immersive viewer needs Horizon OS on Android 13 or later; this headset runs API ${Build.VERSION.SDK_INT}",
        null,
      )
    }
    Log.i(
      TAG,
      "open immersive viewer, opening $openingId, video=$isVideo, 3D layout=$stereoLayout, coverage=$coverage, " +
        "start=$startPositionMs ms, fallback=${fallbackUrl != null}, raw=${rawProjection != null}, " +
        "stereo pair=${stereoPair != null}, reverse thumbstick turn=$reverseThumbstickTurn, " +
        "sharp flat screens=$sharpFlatScreens, kiosk=${kiosk != null}, notice=${sourceNotice != null}, " +
        "refused=${sourceRefusal != null}, gaussian splats=$gaussianSplats, films from $watchMinDurationMs ms, " +
        "start notice=${startNotice != null}, slideshow $slideshowSeconds s, background $slideshowBackground, " +
        "transition $slideshowTransition",
    )
    val intent =
      ImmersiveViewerActivity.intent(
        appContext,
        url,
        isVideo,
        title,
        stereoLayout,
        stereoLabels,
        coverage,
        startPositionMs,
        openingId,
        fallbackUrl,
        rawProjection,
        reverseThumbstickTurn,
        sharpFlatScreens,
        kiosk,
        sourceNotice,
        sourceRefusal,
        gaussianSplats,
        watchMinDurationMs,
        startNotice,
        slideshowSeconds,
        slideshowBackground,
        slideshowTransition,
      )
    appContext.startActivity(intent.putExtra(ImmersiveViewerActivity.EXTRA_STEREO_PAIR, stereoPair))
  }

  /**
   * Answers ImmersiveEvents.requestAdjacent: shows the media in place in the viewer that asked, if it still waits for
   * [requestId], and never starts the viewer. The answer must be known before returning, which the main thread gives:
   * Pigeon calls a host API there (no task queue), the thread the viewer lives on. Called from another thread, the
   * media is refused rather than shown from the wrong thread. [fallbackUrl] is the transcoded stream of a video,
   * [rawProjection] the calibration of a raw dual fisheye video and [stereoPair] the two eyes of an Apple spatial
   * photo, as for [open], with [sourceNotice] and [sourceRefusal]; a video starts at [startPositionMs], where a film
   * was left, with [startNotice] said once it plays.
   */
  override fun showAdjacent(
    requestId: Long,
    url: String,
    isVideo: Boolean,
    title: String,
    stereoLayout: ImmersiveStereoLayout,
    coverage: ImmersiveSphereCoverage,
    fallbackUrl: String?,
    rawProjection: String?,
    stereoPair: String?,
    sourceNotice: String?,
    sourceRefusal: String?,
    startPositionMs: Long,
    startNotice: String?,
  ): Boolean {
    if (Looper.myLooper() != Looper.getMainLooper()) {
      Log.e(TAG, "showAdjacent called off the main thread, request $requestId refused")
      return false
    }
    Log.i(
      TAG,
      "adjacent media for request $requestId, video=$isVideo, 3D layout=$stereoLayout, coverage=$coverage, " +
        "fallback=${fallbackUrl != null}, raw=${rawProjection != null}, stereo pair=${stereoPair != null}, " +
        "notice=${sourceNotice != null}, refused=${sourceRefusal != null}, start=$startPositionMs ms",
    )
    return ImmersiveViewerActivity.showAdjacent(
      requestId,
      url,
      isVideo,
      title,
      stereoLayout,
      coverage,
      fallbackUrl,
      rawProjection,
      stereoPair,
      sourceNotice,
      sourceRefusal,
      startPositionMs,
      startNotice,
    )
  }

  /**
   * The stabilisation of the raw video at [url] (issue 14, lot d3): kept for the viewer, which may not show it yet,
   * see [ImmersiveStabilizationInbox]. A table the viewer cannot use (lengths that do not match, times that do not
   * rise, values that are not unit quaternions) counts as no track, the log tells why. Pigeon calls this on the main
   * thread.
   */
  override fun setStabilization(
    url: String,
    enabled: Boolean,
    hasTrack: Boolean,
    presentationTimesUs: LongArray?,
    corrections: DoubleArray?,
    summary: String?,
  ) {
    val sent = presentationTimesUs != null || corrections != null
    val table =
      if (!sent) null else StabilizationTable.of(presentationTimesUs, corrections) { reason ->
        Log.w(TAG, "Stabilisation table refused: $reason")
      }
    // A table sent but refused: the viewer shows the video as it is, and no switch that would do nothing
    val usable = hasTrack && (table != null || !sent)
    Log.i(TAG, "stabilisation of a video: setting $enabled, track $usable, ${table?.size ?: 0} frames, $summary")
    ImmersiveStabilizationInbox.post(StabilizationInbox.Message(url, enabled, usable, table, summary))
  }

  /** The map of one photo of a folder converted to AI relief in one go (issue 19), see [ReliefMaps.make] */
  override fun makeReliefMap(url: String, depthRelief: String, callback: (Result<String>) -> Unit) {
    ReliefMaps.make(appContext, url, depthRelief, callback)
  }

  /** The end of a batch of maps, see [ReliefMaps.end] */
  override fun endReliefMaps() {
    ReliefMaps.end()
  }
}
