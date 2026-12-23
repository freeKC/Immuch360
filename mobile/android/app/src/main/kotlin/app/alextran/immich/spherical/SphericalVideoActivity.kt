package app.alextran.immich.spherical

import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.SurfaceTexture
import android.hardware.Sensor
import android.hardware.SensorManager
import android.media.MediaFormat
import android.opengl.GLES20
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.util.Pair
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.Surface
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.TextView
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.annotation.OptIn
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.core.view.updateLayoutParams
import androidx.core.view.updatePadding
import androidx.lifecycle.Lifecycle
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.ErrorMessageProvider
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Tracks
import androidx.media3.common.util.Size
import androidx.media3.common.util.StuckPlayerException
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.ResolvingDataSource
import androidx.media3.exoplayer.ExoPlaybackException
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.video.VideoFrameMetadataListener
import androidx.media3.exoplayer.video.spherical.CameraMotionListener
import androidx.media3.exoplayer.video.spherical.SphericalGLSurfaceView
import androidx.media3.ui.PlayerView
import app.alextran.immich.R
import app.alextran.immich.core.AppHealth
import app.alextran.immich.core.AudioTrackChooser
import app.alextran.immich.core.BufferingIndicator
import app.alextran.immich.core.DualFisheyeEffect
import app.alextran.immich.core.HttpClientManager
import app.alextran.immich.core.PlaybackErrors
import app.alextran.immich.core.PlayerLink
import app.alextran.immich.core.StreamingLoadControl
import app.alextran.immich.core.VideoDecoders
import app.alextran.immich.core.raw.RawDecoderVerdict
import app.alextran.immich.core.raw.RawMessage
import app.alextran.immich.core.raw.RawMode
import app.alextran.immich.core.raw.RawPlan
import app.alextran.immich.core.raw.RawPlaybackPlanner
import app.alextran.immich.core.raw.RawProjection
import app.alextran.immich.core.raw.RawStitchException
import app.alextran.immich.core.raw.RawTrack
import app.alextran.immich.core.raw.TwoLensPlayback
import app.alextran.immich.tv.isLowRamDevice
import app.alextran.immich.tv.isTelevision
import java.io.File
import java.lang.reflect.Field
import kotlin.concurrent.thread
import kotlin.math.min
import kotlin.math.roundToInt

private const val TAG = "SphericalVideoActivity"

/** Log tag of the rawProjection parse result and of its refusals, shared with the Quest viewer. */
private const val RAW_PROJECTION_TAG = "RawProjection"

/** Opacity of the 3D control while the video shows as a regular 360° video */
private const val MONO_ALPHA = 0.6f

/** How long the hint for the arrows of a remote stays on screen */
private const val REMOTE_HINT_MS = 4000L

/** How long a notice of the stabilisation stays on screen, then how long it takes to fade */
private const val STABILIZATION_NOTICE_MS = 3000L
private const val STABILIZATION_FADE_MS = 500L

/**
 * Plays an equirectangular video full screen, in the orientation of the device, which it follows like the rest of the
 * app (issue 20: no forced landscape; the top bar fits a portrait screen, see [fitTopBar]). On phones and tablets the
 * view turns with the controls of the 360° photo viewer (see [SphereLookController]): drags up to straight up and
 * straight down, a pinch or a double tap to zoom, and a gyroscope button, on or off as the user left it in a 360°
 * viewer (one setting with the photo viewer, sent by Flutter through [SphericalVideoApiImpl.setMotion]); off, the
 * motion of the device is ignored. On a TV the same controller turns the view (issue 31), driven by the remote (see
 * [dispatchKeyEvent]); where this Media3 cannot be driven, its own spherical surface turns it, as before (see
 * [SphereControl]). A tap shows the playback controls, the close button and the 3D control. System back closes the
 * player too.
 *
 * A stereoscopic (3D) video holds one equirectangular image per eye, either stacked (left eye on top) or side by
 * side (left eye on the left). The phone screen shows the left eye only. The 3D control cycles the layout used for
 * videos that do not declare one in their spherical metadata.
 *
 * The image of each eye covers the full sphere (360°) or its front half only (180°, VR180 videos), the back half then
 * staying black. The field of view control switches between the two. A video that declares its coverage in its
 * spherical metadata starts with it, any other with the guess of Flutter.
 *
 * A video with several audio tracks (languages, commentary) shows an audio track button, see [AudioTrackChooser].
 * While the video loads or stalls, a label tells how far the buffer is filled, see [BufferingIndicator].
 *
 * With a fallback URL (the server's transcoded stream), the original gives way to it once: when its codec and size are
 * above what the device decodes (see [VideoDecoders]), checked as soon as its tracks are known, or when it fails. The
 * transcoded stream starts where the original stopped; the error shows only if it fails too. The user reads why when
 * the decoder list said no, or when the decoder refused the original while it played (a decoder that did not start, or
 * that gave no picture, see [PlaybackErrors.Kind.refusedByDecoder]); after any other failure the switch is silent.
 *
 * On close (button, system back, or the system destroying the activity), Flutter gets [SphericalVideoEvents.closed]
 * with the layout and the coverage shown last, so that the corrections of the user can be remembered for the asset.
 *
 * With a remote control (Android TV), see [dispatchKeyEvent]: while the controls are hidden, the arrows turn the view
 * (on a TV [RemoteSphereLook], up to straight up and straight down; elsewhere [RemoteLook]) and OK pauses or resumes
 * and shows the controls; once they show, the arrows move between them as usual, and Back hides them before it closes
 * the player. On a TV the zoom keys of the photo viewer zoom, whether the controls show or not.
 *
 * A raw 360° video comes with its rawProjection JSON (see [RawProjection]) and is drawn as a mono full sphere
 * whatever the file or the controls say, so the 3D and field of view controls hide. Both lenses side by side in one
 * track: [DualFisheyeEffect] stitches each frame. Lenses in two tracks of one file or in two files (an Insta360 split
 * pair, a GoPro .360, a DJI .osv): [TwoLensPlayback] decodes both streams and its compositor draws the stitched frame
 * into the surface of the spherical view. [RawPlaybackPlanner] decides how it plays and falls back (one lens, the
 * transcoded streams, the frame unstitched), see [plan].
 *
 * A raw video whose camera recorded its motion (Insta360 gyroscope, GoPro CORI, DJI attitude) is stabilised with the
 * table Flutter builds from that track while the video plays (issue 14, see [StabilizationInbox]): each stitched frame
 * turns by the rotation of its presentation time, given to Media3's camera motion listener just before the frame (see
 * [CoverageFrameListener]), so the horizon stays level, the shake goes and the view follows the road. A switch next to
 * the other controls turns it off and on, the setting of the app follows; off, the frames are the raw video again, and
 * a CAMM track that Media3 would apply is disabled too.
 */
@OptIn(UnstableApi::class)
class SphericalVideoActivity : ComponentActivity() {
  companion object {
    /**
     * The player on screen, for [closeCurrent]: set in onCreate, cleared in onDestroy while it still points to this
     * player. Weak, so that a destroyed player is never kept. Main thread only.
     */
    private var current: java.lang.ref.WeakReference<SphericalVideoActivity>? = null

    /**
     * Closes the player on screen, as its close button does (a phone's next item or Stop on a screen, see
     * NativeViewersChannel): Flutter hears the closed event from onDestroy. False when no player is open.
     */
    fun closeCurrent(): Boolean {
      val player = current?.get() ?: return false
      if (player.isFinishing) return false
      player.finish()
      return true
    }

    /**
     * Players between their onStart and their onStop, for [inFront]: a counter rather than a flag, so that a player
     * stopping after the next one started never hides it. Main thread only.
     */
    private var startedPlayers = 0

    /** The keys a TV logged as doing nothing in the player, once each in the life of the app. Main thread only. */
    private val unknownKeys = UnknownKeyLog()

    /**
     * Whether a player is on screen, in front of the app's window ("inFront" of NativeViewersChannel). False once Home
     * sent it to the background, even while it is not destroyed: a screen then stops listening for phones.
     */
    val inFront: Boolean
      get() = startedPlayers > 0

    private const val EXTRA_URL = "url"
    private const val EXTRA_HEADERS = "headers"
    private const val EXTRA_TITLE = "title"
    private const val EXTRA_CLOSE_LABEL = "close_label"
    private const val EXTRA_ERROR_MESSAGE = "error_message"
    private const val EXTRA_STEREO_LAYOUT = "stereo_layout"
    private const val EXTRA_STEREO_LABELS = "stereo_labels"
    private const val EXTRA_COVERAGE = "coverage"
    private const val EXTRA_FALLBACK_URL = "fallback_url"
    private const val EXTRA_RAW_PROJECTION = "raw_projection"
    private const val EXTRA_MOTION = "motion"
    private const val STATE_POSITION = "position"
    private const val STATE_PLAY_WHEN_READY = "play_when_ready"
    private const val STATE_STEREO_LAYOUT = "stereo_layout"
    private const val STATE_COVERAGE = "coverage"
    private const val STATE_DECLARED_COVERAGE = "declared_coverage"
    private const val STATE_AUDIO_TRACK = "audio_track"
    private const val STATE_PLAYING_FALLBACK = "playing_fallback"
    private const val STATE_DECODER_CHECKED = "decoder_checked"
    private const val STATE_RAW_PLAN_MODE = "raw_plan_mode"
    private const val STATE_RAW_PLAN_STREAMS = "raw_plan_streams"
    private const val STATE_RAW_PLAN_URLS = "raw_plan_urls"
    private const val STATE_RAW_PLAN_FALLBACK = "raw_plan_fallback"
    private const val STATE_RAW_PLAN_FIRST_FRAME_MESSAGE = "raw_plan_first_frame_message"
    private const val STATE_STABILIZATION_ENABLED = "stabilization_enabled"
    private const val STATE_STABILIZATION_TOUCHED = "stabilization_touched"
    private const val STATE_STABILIZATION_TURNED_ON = "stabilization_turned_on"
    private const val STATE_STABILIZATION_NOTICE_SHOWN = "stabilization_notice_shown"
    private const val STATE_STABILIZATION_SAVED = "stabilization_saved"
    private const val STATE_MOTION_ENABLED = "motion_enabled"

    /** Key of the label of the gyroscope button, in the labels from Flutter: the name of the photo viewer's button */
    const val LABEL_MOTION = "motion"

    /** Below this width, in dp, the buttons of the top bar sit closer, so that they all fit a phone in portrait */
    private const val COMPACT_TOP_BAR_DP = 400

    /**
     * Keys of the labels of the stabilisation, in the labels from Flutter: the switch ("Stabilise with the camera's
     * gyroscope"), its states (the app's "Enabled" and "Disabled"), the notice of a stabilised video and
     * the one of a file without a track.
     */
    const val LABEL_STABILIZATION = "stabilization"
    const val LABEL_STABILIZATION_ENABLED = "stabilizationEnabled"
    const val LABEL_STABILIZATION_DISABLED = "stabilizationDisabled"
    const val LABEL_STABILIZATION_ON = "stabilizationOn"
    const val LABEL_STABILIZATION_NO_TRACK = "stabilizationNoTrack"

    /**
     * Keys of the messages of the raw fallbacks, in the labels from Flutter: one lens because the device cannot decode
     * both ("{codec}", "{width}" and "{height}" filled in), one lens because the other file cannot be read, unstitched.
     */
    const val LABEL_RAW_ONE_LENS_DECODER = "rawOneLensDecoder"
    const val LABEL_RAW_ONE_LENS_FILE = "rawOneLensFile"
    const val LABEL_RAW_UNSTITCHED = "rawUnstitched"

    /**
     * Largest stitched frame drawn on the sphere: the surface of the spherical view gets this size at most (keeping the
     * 2:1 shape of the frame), below the texture limit of every GPU the app runs on. A phone shows about a quarter of
     * the sphere's width, so 4096 pixels around still give about one pixel per screen pixel.
     */
    private const val MAX_RAW_OUTPUT_WIDTH = 4096
    private const val MAX_RAW_OUTPUT_HEIGHT = 2048

    /**
     * The SurfaceTexture behind the video surface of the spherical view, private in Media3, found by its type so that
     * R8 renaming the field does not matter. Null when this Media3 has none, the raw video then plays unstitched.
     * See [sizeRawSurface] for why it is needed.
     */
    private val surfaceTextureField: Field? by lazy {
      runCatching {
        SphericalGLSurfaceView::class.java.declaredFields
          .firstOrNull { it.type == SurfaceTexture::class.java }
          ?.apply { isAccessible = true }
      }.getOrNull()
    }

    /** Key of the label of the 3D control itself, in the labels from Flutter */
    private const val LABEL_STEREO = "stereo"

    /** Key of the hint for the arrows of a remote, in the labels from Flutter */
    private const val LABEL_REMOTE_LOOK_HINT = "remoteLookHint"

    /** Keys of the label of the field of view control itself and of its two values, in the labels from Flutter */
    private const val LABEL_COVERAGE = "coverage"
    private const val LABEL_COVERAGE_FULL = "coverage_full"
    private const val LABEL_COVERAGE_HALF = "coverage_half"

    /** English labels of the controls, used for the keys Flutter does not send */
    private val DEFAULT_LABELS = mapOf(
      LABEL_STEREO to "3D layout",
      "mono" to "Mono (not 3D)",
      "topBottom" to "3D, top and bottom",
      "leftRight" to "3D, side by side",
      LABEL_COVERAGE to "Field of view",
      LABEL_COVERAGE_FULL to "360°, full sphere",
      LABEL_COVERAGE_HALF to "180°, half sphere (VR180)",
      LABEL_RAW_ONE_LENS_DECODER to
        "This device cannot decode the two lenses of this video at once ({codec} {width}x{height}, twice). It shows " +
        "one lens: half of the sphere stays black.",
      LABEL_RAW_ONE_LENS_FILE to
        "The file of the other lens cannot be read. One lens shows: half of the sphere stays black.",
      LABEL_RAW_UNSTITCHED to
        "The 360° stitching failed on this device. The video shows as the camera recorded it.",
      LABEL_REMOTE_LOOK_HINT to "Arrows to look around, OK to pause and show the controls, Back to close",
      LABEL_STABILIZATION to "Stabilise with the camera's gyroscope",
      LABEL_STABILIZATION_ENABLED to "Enabled",
      LABEL_STABILIZATION_DISABLED to "Disabled",
      LABEL_STABILIZATION_ON to "Stabilised with the camera's gyroscope",
      LABEL_STABILIZATION_NO_TRACK to "This video has no gyroscope track",
      LABEL_MOTION to "Gyroscope",
    )

    /** Key of the name of the layout, in the labels from Flutter */
    private val StereoLayout.labelKey: String
      get() = when (this) {
        StereoLayout.MONO -> "mono"
        StereoLayout.TOP_BOTTOM -> "topBottom"
        StereoLayout.LEFT_RIGHT -> "leftRight"
      }

    /** Stereo mode of the spherical renderer, which draws the top half or the left half (left eye) on the phone */
    private val StereoLayout.stereoMode: Int
      get() = when (this) {
        StereoLayout.MONO -> C.STEREO_MODE_MONO
        StereoLayout.TOP_BOTTOM -> C.STEREO_MODE_TOP_BOTTOM
        StereoLayout.LEFT_RIGHT -> C.STEREO_MODE_LEFT_RIGHT
      }

    /**
     * [closeLabel] and [errorMessage] come translated from Flutter; null falls back to the English resources.
     * [stereoLayout] is the layout Flutter guessed from the video dimensions and [stereoLabels] are the translated
     * labels of the 3D control, keyed "stereo", "mono", "topBottom" and "leftRight", and of the field of view
     * control, keyed "coverage", "coverage_full" and "coverage_half", of the audio track control (see
     * [AudioTrackChooser]), of the buffering label (see [BufferingIndicator]) and of the switch to the transcoded
     * stream (see [VideoDecoders.LABEL_SWITCHED]). [coverage] is the part of the sphere Flutter expects the video to
     * cover. [fallbackUrl] is the server's transcoded stream, null when there is none. [rawProjection] is the JSON
     * calibration of a raw dual fisheye video (docs 16-dual-fisheye-spec.md section 5), null for an equirectangular
     * one. [motionEnabled] is the gyroscope choice the player opens with (see [SphericalVideoApiImpl.setMotion]).
     */
    fun intent(
      context: Context,
      url: String,
      headers: Map<String, String>,
      title: String,
      closeLabel: String?,
      errorMessage: String?,
      stereoLayout: StereoLayout,
      stereoLabels: Map<String, String>,
      coverage: SphereCoverage,
      fallbackUrl: String?,
      rawProjection: String?,
      motionEnabled: Boolean = false,
    ): Intent {
      return Intent(context, SphericalVideoActivity::class.java)
        .putExtra(EXTRA_URL, url)
        .putExtra(EXTRA_HEADERS, headers.toBundle())
        .putExtra(EXTRA_TITLE, title)
        .putExtra(EXTRA_CLOSE_LABEL, closeLabel)
        .putExtra(EXTRA_ERROR_MESSAGE, errorMessage)
        .putExtra(EXTRA_STEREO_LAYOUT, stereoLayout.name)
        .putExtra(EXTRA_STEREO_LABELS, stereoLabels.toBundle())
        .putExtra(EXTRA_COVERAGE, coverage.name)
        .putExtra(EXTRA_FALLBACK_URL, fallbackUrl)
        .putExtra(EXTRA_RAW_PROJECTION, rawProjection)
        .putExtra(EXTRA_MOTION, motionEnabled)
    }

    private fun stereoLayoutNamed(name: String?): StereoLayout? = StereoLayout.entries.firstOrNull { it.name == name }

    private fun stereoLayoutOf(stereoMode: Int): StereoLayout? =
      StereoLayout.entries.firstOrNull { it.stereoMode == stereoMode }

    private fun coverageNamed(name: String?): SphereCoverage? = SphereCoverage.entries.firstOrNull { it.name == name }

    /**
     * [format] as the spherical renderer should draw it for [coverage]. A video with its own mesh keeps it for the
     * half sphere (the mesh of a VR180 camera follows its lenses) and loses it for the full sphere, which the renderer
     * then draws as a plain equirectangular sphere. Any other video gets the half sphere mesh for the half sphere, and
     * keeps its projection data for the full sphere (the renderer does not read the bounds of an equi box and draws
     * the full sphere). The stereo mode stays: the renderer applies it, or the layout of the 3D control when the
     * video declares none, to whatever mesh it draws.
     */
    private fun projectedFormat(format: Format, coverage: SphereCoverage): Format {
      val mesh = DeclaredProjection.of(format.projectionData)?.mesh == true
      return when {
        coverage == SphereCoverage.HALF && !mesh ->
          format.buildUpon().setProjectionData(HalfSphereMesh.projectionData).build()
        coverage == SphereCoverage.FULL && mesh -> format.buildUpon().setProjectionData(null).build()
        else -> format
      }
    }

    /** A stitched frame is a plain mono equirectangular frame: no mesh, no eye split, the full sphere. */
    private fun stitchedFormat(format: Format): Format =
      format.buildUpon().setProjectionData(null).setStereoMode(C.STEREO_MODE_MONO).build()

    /**
     * The surface size for the stitched frame of [projection]: the natural equirectangular size of its lenses, within
     * the output limit and within [gpuLimit] (the viewport and texture limits of the compositor's GPU), keeping its
     * shape.
     */
    private fun rawOutputSize(projection: RawProjection, gpuLimit: Size? = null): Size {
      val width = projection.frameWidth.toDouble()
      val height = projection.frameHeight.toDouble()
      var scale = min(1.0, min(MAX_RAW_OUTPUT_WIDTH / width, MAX_RAW_OUTPUT_HEIGHT / height))
      if (gpuLimit != null && gpuLimit.width > 0 && gpuLimit.height > 0) {
        scale = min(scale, min(gpuLimit.width / width, gpuLimit.height / height))
      }
      return Size((width * scale).roundToInt().coerceAtLeast(1), (height * scale).roundToInt().coerceAtLeast(1))
    }

    /** Media3 errors of a decoder that cannot run (or no longer runs) the lens streams: the ladder's decoder step. */
    private fun isDecoderError(error: PlaybackException): Boolean =
      error.errorCode == PlaybackException.ERROR_CODE_DECODER_INIT_FAILED ||
        error.errorCode == PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES ||
        error.errorCode == PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED ||
        error.errorCode == PlaybackException.ERROR_CODE_DECODING_RESOURCES_RECLAIMED

    /** Media3 errors of reading the media (2000 to 2999): the ladder's step for one file of a split pair. */
    private fun isSourceError(error: PlaybackException): Boolean = error.errorCode in 2000..2999
  }

  private lateinit var playerView: PlayerView
  private lateinit var stereoButton: View
  private lateinit var coverageButton: TextView
  private lateinit var audioButton: View
  private lateinit var audioTracks: AudioTrackChooser
  private lateinit var bufferingLabel: TextView
  private lateinit var bufferingIndicator: BufferingIndicator
  private lateinit var remoteHint: TextView
  private lateinit var stabilizationButton: View
  private lateinit var stabilizationNotice: TextView
  private lateinit var motionButton: View
  private lateinit var topBarButtons: List<View>

  /**
   * The controls of the photo viewer on the spherical view (issue 20, and on a TV issue 31), null when this Media3
   * cannot be driven: Media3's own touch and sensor then turn the view, as before
   */
  private var look: SphereLookController? = null

  /** The gyroscope button is on: the motion of the device turns the view */
  private var motionEnabled = false

  /** The stabilisation switch and the track of the file, see [StabilizationSwitch] */
  private val stabilization = StabilizationSwitch(enabled = true)

  /**
   * The rotation of each frame of the players of this activity: the table the frames of the current player get (null
   * for none: off, no table yet, or a frame that is not the stitched sphere) and the time base of its frames, see
   * [StabilizedFrames]. The notice of the first stabilised frame is posted to the main thread.
   */
  private val stabilizedFrames = StabilizedFrames { playerView.post(::onFirstStabilizedFrame) }

  /** The table of this video on disk, for this player restored after the process died, see [StabilizationStore] */
  private val stabilizationStore by lazy { StabilizationStore(File(cacheDir, "stabilization")) }

  /** The table of this video was written to [stabilizationStore], kept across a recreation */
  private var stabilizationSaved = false

  /** Messages of Flutter about the stabilisation of the video this player plays, see [StabilizationInbox] */
  private val stabilizationMessages: (StabilizationInbox.Message) -> Unit = { message ->
    if (message.url == intent.getStringExtra(EXTRA_URL)) applyStabilizationMessage(message)
  }

  private val fadeStabilizationNotice = Runnable {
    stabilizationNotice.animate().alpha(0f).setDuration(STABILIZATION_FADE_MS).withEndAction {
      stabilizationNotice.visibility = View.GONE
    }
  }

  /** Turns the view with the arrows of a remote, null without a spherical view, see [SphereControl] */
  private var remoteLook: ArrowLook? = null

  /** The arrows and the zoom keys of a TV's remote on [look], null elsewhere (see [SphereControl.TELEVISION]) */
  private var sphereKeys: RemoteSphereLook? = null

  /** Android TV or Google TV: the hint for the arrows shows with the first frame, before any key */
  private var television = false

  /** The hint for the arrows showed once in this activity */
  private var remoteHintShown = false

  /** The playback controls are on screen (or coming), as PlayerView last told */
  private var controlsShown = false

  /**
   * The last input was an arrow or OK of a remote, a keyboard or a game pad rather than a touch: Back then hides the
   * controls before it closes the player. Back itself does not count, so that the back gesture of a phone closes as
   * before.
   */
  private var lastInputWasKey = false

  /** OK went down while the controls were hidden: its release pauses or resumes, whatever shows by then */
  private var okDownConsumed = false

  private val hideRemoteHint = Runnable { remoteHint.visibility = View.GONE }

  /** Back with a remote: the controls hide first, then the next Back closes the player (see [updateBackCallback]) */
  private val hideControlsOnBack =
    object : OnBackPressedCallback(false) {
      override fun handleOnBackPressed() {
        playerView.hideController()
      }
    }

  /** The spherical surface of [playerView] */
  private var sphericalView: SphericalGLSurfaceView? = null
  private var player: ExoPlayer? = null
  private var startPosition = 0L
  private var playWhenReady = true
  private var labels = emptyMap<String, String>()
  private var toast: Toast? = null

  /** Layout for videos that declare none: first the guess of Flutter, then the choice made with the 3D control */
  private var stereoLayout = StereoLayout.MONO

  /** Stereo mode the video declares in its spherical metadata (st3d box), [Format.NO_VALUE] when it declares none */
  private var declaredStereoMode = Format.NO_VALUE

  /**
   * Part of the sphere the image covers: first the guess of Flutter, then what the video declares, then the choice
   * made with the field of view control. Read on the playback thread too.
   */
  @Volatile
  private var coverage = SphereCoverage.FULL

  /** Coverage the video declares in its spherical metadata, null when it declares none or until its tracks are known */
  private var declaredCoverage: SphereCoverage? = null

  /** The server's transcoded stream, null when Flutter sent none */
  private var fallbackUrl: String? = null

  /**
   * The transcoded stream plays in place of the original: the device cannot decode the original, or it failed. Once
   * per opening, kept across a stop and a recreation.
   */
  private var playingFallback = false

  /** The video track of the URL that plays was checked against the decoders of the device */
  private var decoderChecked = false

  /** What the player saw of the video, for the report of a failure (see [reportFailure]); one per player */
  private var playbackStats: PlaybackStats? = null

  /** Flutter sent a rawProjection: a raw 360° video, drawn as a mono full sphere whatever happens */
  private var rawJsonPresent = false

  /**
   * The rawProjection of a raw 360° video, parsed; null for an equirectangular video, for a JSON the parser refused
   * and when the surface of the spherical view cannot be sized (the frame then plays as it is).
   */
  private var rawProjection: RawProjection? = null

  /**
   * How the video plays, see [RawPlaybackPlanner]: PLAIN for an equirectangular video. Kept across a stop and a
   * recreation, so that a mode that failed is not tried again. Read on the playback and compositor threads too.
   */
  @Volatile
  private var plan = RawPlan(RawMode.PLAIN, emptyList(), emptyList(), false, null, "")

  /** The lens player of a LENSES plan, null otherwise */
  private var twoLens: TwoLensPlayback? = null

  /** The decoders of the current lens player were checked against the selected lens tracks */
  private var lensDecodersChecked = false

  /** A new plan is posted: errors that follow from the same failure do not post another one */
  private var replanPending = false

  /** A new plan was applied while the activity was stopped: its message shows once onStart has built its player */
  private var rawMessageOnStart = false

  /** Sets the clear colour of the renderer, on its GL thread: black, the back of a half sphere */
  private val clearToBlack = Runnable { GLES20.glClearColor(0f, 0f, 0f, 1f) }

  /**
   * The spherical view creates a new surface with each GL context (after a pause for instance), once its renderer
   * has started; the player follows it.
   */
  private val videoSurfaceListener = object : SphericalGLSurfaceView.VideoSurfaceListener {
    override fun onVideoSurfaceCreated(surface: Surface) {
      if (twoLens != null) attachLensOutput(surface) else player?.let { setPlayerSurface(it, surface) }
      // The renderer has just started and set its clear colour, gray; queued, this runs after it
      sphericalView?.queueEvent(clearToBlack)
    }

    override fun onVideoSurfaceDestroyed(surface: Surface) {
      // Synchronous for the compositor: the view releases its SurfaceTexture right after
      val lens = twoLens
      if (lens != null) lens.clearOutput() else player?.clearVideoSurface(surface)
    }
  }

  private val playerListener = object : Player.Listener {
    override fun onIsPlayingChanged(isPlaying: Boolean) {
      playerView.keepScreenOn = isPlaying
    }

    override fun onRenderedFirstFrame() {
      if (television) showRemoteHint()
    }

    override fun onTracksChanged(tracks: Tracks) {
      val format = selectedVideoFormat(tracks)
      // The spherical renderer only falls back to the default stereo mode set by the 3D control when the video
      // declares no stereo mode. For a video that declares one, the declared mode wins over the control, so the
      // control shows the declared layout and does not cycle.
      val stereoMode = format?.stereoMode ?: Format.NO_VALUE
      if (stereoMode != declaredStereoMode) {
        declaredStereoMode = stereoMode
        updateStereoButton()
      }
      // Tracks without a selected video say nothing about the coverage; a raw frame always covers the full sphere
      if (format != null && !rawJsonPresent) {
        applyDeclaredCoverage(DeclaredProjection.of(format.projectionData)?.coverage)
      }
      // A CAMM track (camera motion) is a motion track too: the stabilisation switch shows and turns it off and on
      val camm = tracks.groups.any { it.type == C.TRACK_TYPE_CAMERA_MOTION }
      if (camm != stabilization.hasCamm) {
        stabilization.hasCamm = camm
        updateStabilization()
      }
      // The audio track button shows when there is a choice
      val options = player?.let { audioTracks.onTracksChanged(it, tracks) }.orEmpty()
      audioButton.visibility = if (options.size >= 2) View.VISIBLE else View.GONE
      // Last: a switch to the transcoded stream, or to one lens, replaces these tracks
      if (plan.mode == RawMode.LENSES) checkLensDecoders(tracks) else format?.let(::checkDecoder)
    }

    override fun onPlayerError(error: PlaybackException) {
      Log.e(TAG, "Cannot play the 360° video", error)
      if (plan.mode == RawMode.EFFECT_SIDE_BY_SIDE && DualFisheyeEffect.isStitchingError(error)) {
        if (replan(RawPlaybackPlanner.afterStitchFailure(plan))) return
      }
      if (plan.mode == RawMode.LENSES) {
        // The ladder replaces the fallback of other videos: a lens player shows the error once it has nothing left
        val projection = rawProjection ?: return
        val url = intent.getStringExtra(EXTRA_URL) ?: return
        val replanned =
          if (isDecoderError(error)) {
            replan(RawPlaybackPlanner.afterDecoderFailure(plan, projection, url, fallbackUrl))
          } else {
            // A read error of a split pair keeps the lens of the opened file first; any other failure (a container the
            // extractor refuses, a timeout) plays the transcoded streams, once, like the switch of other videos
            val oneFile = if (isSourceError(error)) RawPlaybackPlanner.afterSourceError(plan, projection, url) else null
            replan(oneFile ?: RawPlaybackPlanner.afterSourceFailure(plan, projection, url, fallbackUrl))
          }
        if (!replanned) reportFailure(error)
        return
      }
      // PlayerView shows the error while the player stays in error: the transcoded stream gets its chance first. What
      // the decoder refused is read before the switch, which replaces the player's format
      val format = videoFormatOf(error)
      val decoderFed = (player?.totalBufferedDuration ?: 0L) >= StreamingLoadControl.DECODER_FED_MS
      val kind = PlaybackErrors.kindOf(error, videoKnown = format != null, decoderGotMedia = decoderFed)
      if (!switchToFallback("the original failed (${error.errorCodeName})")) {
        reportFailure(error)
        return
      }
      if (kind?.refusedByDecoder == true && format != null) showSwitchAfterRefusal(format)
    }
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    current = java.lang.ref.WeakReference(this)
    // The system may restore this activity alone after the process died
    HttpClientManager.initialize(this)

    setContentView(R.layout.activity_spherical_video)
    playerView = findViewById(R.id.spherical_video_player)
    val topBar = findViewById<View>(R.id.spherical_video_top_bar)
    findViewById<TextView>(R.id.spherical_video_title).text = intent.getStringExtra(EXTRA_TITLE)
    findViewById<View>(R.id.spherical_video_close).apply {
      intent.getStringExtra(EXTRA_CLOSE_LABEL)?.let { contentDescription = it }
      setOnClickListener { finish() }
    }
    val errorMessage = intent.getStringExtra(EXTRA_ERROR_MESSAGE) ?: getString(R.string.spherical_video_error)

    // The close button, the title and the audio track, field of view and 3D controls come and go with the playback
    // controls. Once they show, the arrows move between them: a turn still going on stops.
    playerView.setControllerVisibilityListener(PlayerView.ControllerVisibilityListener { visibility ->
      topBar.visibility = visibility
      controlsShown = visibility == View.VISIBLE
      if (controlsShown) remoteLook?.cancel()
      updateBackCallback()
    })
    playerView.setErrorMessageProvider(ErrorMessageProvider<PlaybackException> { error ->
      Pair.create(error.errorCode, errorMessageFor(error) ?: errorMessage)
    })

    if (savedInstanceState != null) {
      startPosition = savedInstanceState.getLong(STATE_POSITION)
      playWhenReady = savedInstanceState.getBoolean(STATE_PLAY_WHEN_READY, true)
    }
    fallbackUrl = intent.getStringExtra(EXTRA_FALLBACK_URL)?.takeIf { it.isNotBlank() }
    playingFallback = savedInstanceState?.getBoolean(STATE_PLAYING_FALLBACK) == true && fallbackUrl != null
    decoderChecked = savedInstanceState?.getBoolean(STATE_DECODER_CHECKED) == true

    labels = intent.getBundleExtra(EXTRA_STEREO_LABELS)?.toStringMap() ?: emptyMap()
    sphericalView = (playerView.videoSurfaceView as? SphericalGLSurfaceView)?.also {
      it.addVideoSurfaceListener(videoSurfaceListener)
    }
    television = isTelevision(this)
    // Every device drives the view where this Media3 allows it, a TV too: the arrows of its remote turn the controller
    // itself (up to the poles) and its zoom keys zoom; elsewhere they drag a synthetic finger, as before
    look = sphericalView?.let { SphereLookController.attach(it) }
    look?.restore(savedInstanceState)
    val control = TvSphereLookMath.controlOf(television, look != null)
    sphereKeys = look?.takeIf { control == SphereControl.TELEVISION }?.let(::RemoteSphereLook)
    remoteLook = sphereKeys ?: sphericalView?.let(::RemoteLook)
    if (television) Log.i(TAG, "The remote turns the 360° view through $control")
    remoteHint = findViewById<TextView>(R.id.spherical_video_remote_hint).apply {
      text = label(LABEL_REMOTE_LOOK_HINT)
    }
    onBackPressedDispatcher.addCallback(this, hideControlsOnBack)
    val rawJson = intent.getStringExtra(EXTRA_RAW_PROJECTION)?.takeIf { it.isNotBlank() }
    rawJsonPresent = rawJson != null
    rawProjection = rawProjectionOf(rawJson)
    val restored = savedInstanceState?.let(::restoredPlan)
    if (restored != null) {
      plan = restored
    } else {
      val url = intent.getStringExtra(EXTRA_URL).orEmpty()
      plan = RawPlaybackPlanner.initial(rawJsonPresent, rawProjection, url, fallbackUrl, false, ::canDecodeRaw)
      if (plan.mode != RawMode.PLAIN) Log.i(TAG, "raw plan ${plan.mode} streams ${plan.streams}: ${plan.reason}")
      // A raw plan may start on the transcoded stream (a two track file the device cannot decode at all)
      if (plan.mode != RawMode.LENSES && fallbackUrl != null && plan.urls.firstOrNull() == fallbackUrl) {
        playingFallback = true
      }
    }
    stereoLayout = stereoLayoutNamed(savedInstanceState?.getString(STATE_STEREO_LAYOUT))
      ?: stereoLayoutNamed(intent.getStringExtra(EXTRA_STEREO_LAYOUT))
      ?: StereoLayout.MONO
    stereoButton = findViewById<View>(R.id.spherical_video_stereo).apply {
      contentDescription = label(LABEL_STEREO)
      setOnClickListener { cycleStereoLayout() }
    }
    applyStereoLayout()

    coverage = coverageNamed(savedInstanceState?.getString(STATE_COVERAGE))
      ?: coverageNamed(intent.getStringExtra(EXTRA_COVERAGE))
      ?: SphereCoverage.FULL
    declaredCoverage = coverageNamed(savedInstanceState?.getString(STATE_DECLARED_COVERAGE))
    coverageButton = findViewById<TextView>(R.id.spherical_video_coverage).apply {
      contentDescription = label(LABEL_COVERAGE)
      tooltipText = label(LABEL_COVERAGE)
      setOnClickListener { cycleCoverage() }
    }
    updateCoverageButton()
    // A raw frame (stitched, one lens or unstitched) is mono and covers the full sphere: neither control would change
    // what shows
    if (rawJsonPresent) {
      stereoButton.visibility = View.GONE
      coverageButton.visibility = View.GONE
    }

    // The stabilisation: the switch as the user left it in this player, else as the setting Flutter sent says, and the
    // track of the file as Flutter last told; later messages come through the inbox
    stabilizationNotice = findViewById(R.id.spherical_video_notice)
    stabilizationButton = findViewById<View>(R.id.spherical_video_stabilization).apply {
      contentDescription = label(LABEL_STABILIZATION)
      tooltipText = label(LABEL_STABILIZATION)
      setOnClickListener { toggleStabilization() }
    }
    if (savedInstanceState != null && savedInstanceState.containsKey(STATE_STABILIZATION_ENABLED)) {
      stabilization.restore(
        enabled = savedInstanceState.getBoolean(STATE_STABILIZATION_ENABLED, true),
        touched = savedInstanceState.getBoolean(STATE_STABILIZATION_TOUCHED),
        turnedOnByUser = savedInstanceState.getBoolean(STATE_STABILIZATION_TURNED_ON),
        stabilizedNoticeShown = savedInstanceState.getBoolean(STATE_STABILIZATION_NOTICE_SHOWN),
      )
    }
    stabilizationSaved = savedInstanceState?.getBoolean(STATE_STABILIZATION_SAVED) == true
    StabilizationInbox.latestFor(intent.getStringExtra(EXTRA_URL))?.let(::applyStabilizationMessage)
    StabilizationInbox.listen(stabilizationMessages)
    updateStabilization()
    if (savedInstanceState != null) restoreStabilizationTable()

    // The gyroscope: as the user left it in this player, else as the setting of the 360° viewers says
    motionEnabled =
      if (savedInstanceState != null && savedInstanceState.containsKey(STATE_MOTION_ENABLED)) {
        savedInstanceState.getBoolean(STATE_MOTION_ENABLED)
      } else {
        intent.getBooleanExtra(EXTRA_MOTION, false)
      }
    motionButton = findViewById<View>(R.id.spherical_video_motion).apply {
      contentDescription = label(LABEL_MOTION)
      tooltipText = label(LABEL_MOTION)
      setOnClickListener { toggleMotion() }
    }
    updateMotion()

    audioTracks = AudioTrackChooser(this, labels)
    audioTracks.chosenIndex = savedInstanceState?.getInt(STATE_AUDIO_TRACK, -1) ?: -1
    audioButton = findViewById<View>(R.id.spherical_video_audio).apply {
      contentDescription = audioTracks.buttonLabel
      tooltipText = audioTracks.buttonLabel
      setOnClickListener { showAudioTracks() }
    }

    bufferingLabel = findViewById(R.id.spherical_video_buffering_label)
    val streamed = StreamingLoadControl.isStreamed(playbackUrl().orEmpty())
    bufferingIndicator = BufferingIndicator(bufferingLabel, labels, streamed, BufferingIndicator.isShare(playbackUrl()))

    topBarButtons =
      listOf(
        R.id.spherical_video_audio,
        R.id.spherical_video_stabilization,
        R.id.spherical_video_coverage,
        R.id.spherical_video_stereo,
        R.id.spherical_video_motion,
      ).map { findViewById<View>(it) }
    fitTopBar()
    enterFullScreen(topBar)
    // The first plan of this opening may already be a fallback: the user reads why (a recreation said it already)
    if (restored == null) showRawMessage(plan)
  }

  override fun onStart() {
    super.onStart()
    startedPlayers++
    initializePlayer()
    if (rawMessageOnStart) {
      rawMessageOnStart = false
      showRawMessage(plan)
    }
    // Starts the rendering thread of the spherical surface, and Media3's orientation sensor where it turns the view
    playerView.onResume()
    look?.start()
  }

  override fun onWindowFocusChanged(hasFocus: Boolean) {
    super.onWindowFocusChanged(hasFocus)
    // A dialog, the notification shade or another app may have brought the system bars back
    if (hasFocus) {
      hideSystemBars()
    } else {
      // The release of a held arrow goes to the dialog now: the turn would never end
      remoteLook?.cancel()
    }
  }

  override fun onStop() {
    super.onStop()
    startedPlayers = (startedPlayers - 1).coerceAtLeast(0)
    look?.stop()
    remoteLook?.cancel()
    playerView.onPause()
    releasePlayer()
  }

  /**
   * The keys of a remote control, a keyboard or a game pad, before PlayerView, which would only show the controls for
   * the arrows and OK. While the controls are hidden: the arrows turn the view as long as they are held (repeats
   * ignored), and OK pauses or resumes, then shows the controls with play and pause focused. Media keys (play, pause,
   * fast forward, rewind) always reach Media3. Once the controls show, every key goes to them as before. On a TV the
   * zoom keys zoom at any time, and a key the player does nothing with is logged once ([UnknownKeyLog]).
   */
  override fun dispatchKeyEvent(event: KeyEvent): Boolean {
    val firstDown = event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0
    // A key the player does nothing with: its code on the Logs page once, so that a user's log tells what a key sends
    if (television && unknownKeys.shouldLog(event.keyCode, firstDown)) {
      AppHealth.playerInfo(TAG, TvSphereLookMath.unknownKeyLine(event.keyCode, KeyEvent.keyCodeToString(event.keyCode)))
    }
    // The zoom keys of a TV zoom, whether the controls show or not: they have no other use there
    val keys = sphereKeys
    val zoom = TvSphereLookMath.zoomOf(event.keyCode)
    if (keys != null && zoom != null) {
      if (firstDown) keys.zoom(zoom)
      return true
    }
    val direction = RemoteLookMath.directionOf(event.keyCode)
    val ok = RemoteLookMath.isOkKey(event.keyCode)
    if (direction != null || ok) {
      lastInputWasKey = true
      updateBackCallback()
    }
    val look = remoteLook
    if (direction != null && look != null) {
      // The release of an arrow that turns the view, even if the controls showed meanwhile
      if (event.action == KeyEvent.ACTION_UP && look.isHeld(direction)) {
        look.stop(direction)
        return true
      }
      if (TvSphereLookMath.arrowsTurnTheView(playerView.isControllerFullyVisible, controlsShown)) {
        if (firstDown) {
          look.start(direction)
          showRemoteHint()
        }
        return true
      }
    }
    if (ok) {
      if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
        okDownConsumed = !playerView.isControllerFullyVisible && !controlsShown
      }
      if (okDownConsumed) {
        if (event.action == KeyEvent.ACTION_UP) {
          okDownConsumed = false
          player?.let { Util.handlePlayPauseButtonAction(it) }
          playerView.showController()
          showRemoteHint()
        }
        return true
      }
    }
    return super.dispatchKeyEvent(event)
  }

  override fun dispatchTouchEvent(event: MotionEvent): Boolean {
    if (event.actionMasked == MotionEvent.ACTION_DOWN) {
      lastInputWasKey = false
      updateBackCallback()
      // A finger takes over from the arrows: the view must see one gesture at a time
      remoteLook?.cancel()
    }
    return super.dispatchTouchEvent(event)
  }

  /** Back hides the controls first only when they show and the remote was used last; else it closes as before */
  private fun updateBackCallback() {
    hideControlsOnBack.isEnabled = lastInputWasKey && controlsShown
  }

  /** "Arrows to look around..." for a few seconds, once */
  private fun showRemoteHint() {
    if (remoteHintShown) return
    remoteHintShown = true
    remoteHint.visibility = View.VISIBLE
    remoteHint.removeCallbacks(hideRemoteHint)
    remoteHint.postDelayed(hideRemoteHint, REMOTE_HINT_MS)
  }

  override fun onSaveInstanceState(outState: Bundle) {
    super.onSaveInstanceState(outState)
    player?.let {
      startPosition = it.currentPosition
      playWhenReady = it.playWhenReady
    }
    outState.putLong(STATE_POSITION, startPosition)
    outState.putBoolean(STATE_PLAY_WHEN_READY, playWhenReady)
    outState.putString(STATE_STEREO_LAYOUT, stereoLayout.name)
    outState.putString(STATE_COVERAGE, coverage.name)
    declaredCoverage?.let { outState.putString(STATE_DECLARED_COVERAGE, it.name) }
    outState.putInt(STATE_AUDIO_TRACK, audioTracks.chosenIndex)
    outState.putBoolean(STATE_PLAYING_FALLBACK, playingFallback)
    outState.putBoolean(STATE_DECODER_CHECKED, decoderChecked)
    outState.putString(STATE_RAW_PLAN_MODE, plan.mode.name)
    outState.putIntArray(STATE_RAW_PLAN_STREAMS, plan.streams.toIntArray())
    outState.putStringArrayList(STATE_RAW_PLAN_URLS, ArrayList(plan.urls))
    outState.putBoolean(STATE_RAW_PLAN_FALLBACK, plan.fromFallback)
    outState.putString(STATE_RAW_PLAN_FIRST_FRAME_MESSAGE, plan.firstFrameMessage?.name)
    outState.putBoolean(STATE_STABILIZATION_ENABLED, stabilization.enabled)
    outState.putBoolean(STATE_STABILIZATION_TOUCHED, stabilization.wasTouched)
    outState.putBoolean(STATE_STABILIZATION_TURNED_ON, stabilization.userTurnedOn)
    outState.putBoolean(STATE_STABILIZATION_NOTICE_SHOWN, stabilization.stabilizedNoticeWasShown)
    saveStabilizationTable()
    outState.putBoolean(STATE_STABILIZATION_SAVED, stabilizationSaved)
    outState.putBoolean(STATE_MOTION_ENABLED, motionEnabled)
    look?.save(outState)
  }

  override fun onConfigurationChanged(newConfig: Configuration) {
    super.onConfigurationChanged(newConfig)
    // A rotation, the window resized: the top bar fits the new width
    fitTopBar()
  }

  /**
   * The buttons of the top bar sit closer on a narrow window (a phone in portrait), so that the close button and the
   * five others fit 360 dp and the title keeps what is left, see [TopBarFit]
   */
  private fun fitTopBar() {
    val margin = TopBarFit.buttonMarginDp(resources.configuration.screenWidthDp, COMPACT_TOP_BAR_DP)
    val pixels = (margin * resources.displayMetrics.density).roundToInt()
    for (button in topBarButtons) {
      button.updateLayoutParams<android.widget.LinearLayout.LayoutParams> { marginStart = pixels }
    }
  }

  /**
   * The gyroscope button: shown where the device has a gyroscope, never on a TV; the compass filled when on and
   * outlined when off, as in the photo viewer. The motion turns the view through [look], or through Media3's own sensor
   * when the view cannot be driven.
   */
  private fun updateMotion() {
    val controller = look
    val available = !television && (controller?.hasGyroscope ?: hasGyroscope())
    if (!available) motionEnabled = false
    motionButton.visibility = if (available) View.VISIBLE else View.GONE
    motionButton.isSelected = motionEnabled
    ViewCompat.setStateDescription(
      motionButton,
      label(if (motionEnabled) LABEL_STABILIZATION_ENABLED else LABEL_STABILIZATION_DISABLED),
    )
    if (controller != null) {
      controller.motionEnabled = motionEnabled
    } else if (!television) {
      sphericalView?.setUseSensorRotation(motionEnabled)
    }
  }

  /** The user pressed the gyroscope button: it flips, the setting of the 360° viewers follows */
  private fun toggleMotion() {
    // Keeps the controls, and so this button, on screen
    playerView.showController()
    motionEnabled = !motionEnabled
    Log.i(TAG, "Gyroscope turned ${if (motionEnabled) "on" else "off"} by the user")
    updateMotion()
    SphericalVideoApiImpl.notifyMotionChanged(motionEnabled)
  }

  private fun hasGyroscope(): Boolean =
    (getSystemService(Context.SENSOR_SERVICE) as? SensorManager)?.getDefaultSensor(Sensor.TYPE_GYROSCOPE) != null

  override fun onDestroy() {
    // Closed by the user or destroyed by the system rather than recreated: Flutter hears what the player showed last
    if (!isChangingConfigurations) {
      SphericalVideoApiImpl.notifyClosed(currentStereoLayout() ?: stereoLayout, coverage)
    }
    sphericalView?.removeVideoSurfaceListener(videoSurfaceListener)
    remoteHint.removeCallbacks(hideRemoteHint)
    stabilizationNotice.removeCallbacks(fadeStabilizationNotice)
    StabilizationInbox.stopListening(stabilizationMessages)
    // A table of an hour of video is a few megabytes: it goes with its player once closed. Destroyed by the system
    // without closing, the player may come back: the table waits for it, in the inbox, and on disk if it was saved
    if (isFinishing) forgetStabilizationTable()
    if (current?.get() === this) current = null
    super.onDestroy()
  }

  private fun initializePlayer() {
    if (player != null) {
      return
    }
    val url = playbackUrl()
    if (url == null) {
      finish()
      return
    }
    val headers = intent.getBundleExtra(EXTRA_HEADERS)?.toStringMap() ?: emptyMap()

    // Same HTTP stack as the Flutter video player (cookies, mTLS, custom headers), with the headers from Flutter on
    // every request. DefaultDataSource keeps file and content URIs working as well.
    val httpDataSourceFactory =
      ResolvingDataSource.Factory(HttpClientManager.createDataSourceFactory(headers)) { dataSpec ->
        dataSpec.withAdditionalHeaders(headers)
      }
    val dataSourceFactory = DefaultDataSource.Factory(this, httpDataSourceFactory)
    // The link of this player: when it starts, and a link that sends nothing tried again until it answers
    val link = PlayerLink(this)
    val mediaSourceFactory = DefaultMediaSourceFactory(dataSourceFactory).setLoadErrorHandlingPolicy(link.errorPolicy)
    val audioAttributes = AudioAttributes.Builder()
      .setUsage(C.USAGE_MEDIA)
      .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
      .build()

    // Larger buffers for a video read over HTTP (the media bridge of a network share, a server), started from the
    // measured link; local files as before
    val builder = StreamingLoadControl.applyTo(ExoPlayer.Builder(this), url, link)
      .setMediaSourceFactory(mediaSourceFactory)
      .setAudioAttributes(audioAttributes, /* handleAudioFocus= */ true)
      .setHandleAudioBecomingNoisy(true)
    val projection = rawProjection
    val lens =
      if (plan.mode == RawMode.LENSES && projection != null) {
        createLensPlayback(projection, builder, mediaSourceFactory)
      } else {
        null
      }
    twoLens = lens
    lensDecodersChecked = false
    player = (lens?.player ?: builder.build())
      .also {
        it.addListener(playerListener)
        it.addAnalyticsListener(PlaybackStats().also { stats -> playbackStats = stats })
        // The language picked last, and the track picked for this video before a stop
        audioTracks.attach(it)
        bufferingIndicator.attach(it, link)
        // Before the surface and before prepare, which sets up the effect pipeline. Once the stitching failed, the
        // player is built without any effect: an empty list would still route the frames through the GL pipeline
        if (plan.mode == RawMode.EFFECT_SIDE_BY_SIDE && projection != null) {
          val size = rawOutputSize(projection)
          it.setVideoEffects(listOf(DualFisheyeEffect(projection, size.width, size.height)))
        }
        if (lens != null) {
          lens.setMedia(plan.urls, startPosition)
        } else {
          it.setMediaItem(MediaItem.fromUri(url), startPosition)
        }
        stabilizedFrames.timeBaseUs = frameTimeBaseFor(startPosition)
        it.playWhenReady = playWhenReady
        playerView.player = it
        attachSphericalView(it)
        it.prepare()
      }
    // The table follows the plan (a stitched frame or not), and the CAMM track the switch
    updateStabilization()
  }

  /**
   * The lens player of the LENSES plan, or null when its compositor cannot start (no OpenGL ES 3, a shader the
   * driver refuses): the plan then becomes the unstitched one, built by the caller as a plain player.
   */
  private fun createLensPlayback(
    projection: RawProjection,
    builder: ExoPlayer.Builder,
    mediaSourceFactory: DefaultMediaSourceFactory,
  ): TwoLensPlayback? {
    val listener = LensListener()
    return try {
      TwoLensPlayback.create(
        this,
        projection,
        plan.streams,
        RawPlaybackPlanner.assignmentOf(plan, projection),
        builder,
        mediaSourceFactory,
        listener,
      ).also { listener.playback = it }
    } catch (e: RawStitchException) {
      Log.e(TAG, "The lens compositor cannot start, the raw video plays unstitched", e)
      RawPlaybackPlanner.afterStitchFailure(plan)?.let { applyPlan(it) }
      if (!replanPending) showRawMessage(plan)
      null
    }
  }

  /** What the lens player tells, on the main thread; ignored once that player is replaced. */
  private inner class LensListener : TwoLensPlayback.Listener {
    var playback: TwoLensPlayback? = null

    override fun onFirstFrameDrawn() {
      if (playback == null || playback !== twoLens) return
      Log.i(TAG, "First stitched frame on the sphere (${plan.mode} ${plan.streams})")
      // PlayerView.setPlayer closes the black shutter over the video, and only the player's first rendered frame opens
      // it again: a lens player never reports one, its renderers draw into the compositor rather than into the
      // player's surface. The stitched frame opens it; the next player closes it again, as for any player
      playerView.findViewById<View>(androidx.media3.ui.R.id.exo_shutter)?.visibility = View.INVISIBLE
      // The lens tried against the decoder list plays: the user reads why half of the sphere stays black. Once: the
      // plan drops the message, so that the lens player of the same plan after a stop does not tell it again
      plan.firstFrameMessage?.let { message ->
        plan = plan.copy(firstFrameMessage = null)
        showRawMessage(message)
      }
      if (television) showRemoteHint()
    }

    override fun onStitchError(error: Exception) {
      if (playback !== twoLens || playback == null) return
      Log.e(TAG, "The lens compositor failed while playing", error)
      replan(RawPlaybackPlanner.afterStitchFailure(plan))
    }

    override fun onStreamsMissing(streams: List<Int>) {
      if (playback !== twoLens || playback == null) return
      val projection = rawProjection ?: return
      val url = intent.getStringExtra(EXTRA_URL) ?: return
      Log.w(TAG, "No decodable track for streams $streams")
      // Without a next step there is no error to show either (no track, no decoder error): the frame plays unstitched,
      // where the default renderers may still find a decoder, or fail with an error the user sees
      replan(
        RawPlaybackPlanner.afterDecoderFailure(plan, projection, url, fallbackUrl)
          ?: RawPlaybackPlanner.afterStitchFailure(plan),
      )
    }
  }

  /**
   * PlayerView hands the spherical view to the player, which then gives the renderer of the view the projection of
   * the file with every frame, whatever else listens to the frames. Instead, the player renders into the surface of
   * the view alone (setting the surface drops the link of the player to the view), and the frames reach the renderer
   * through [CoverageFrameListener], which gives it the projection of the coverage. The camera motion track of a
   * video, if any, still turns the view.
   *
   * A lens player never renders into the view itself: clearVideoSurface undoes what PlayerView.setPlayer did (the
   * view's surface given to every video renderer, the link to the view), then each lens renderer gets its own
   * Surface of the compositor, which draws into the view's surface and tells the view's renderer about each frame.
   */
  private fun attachSphericalView(player: ExoPlayer) {
    val view = sphericalView ?: return
    val lens = twoLens
    if (lens != null) {
      player.clearVideoSurface()
      lens.bindRendererOutputs()
      lens.setDownstream(CoverageFrameListener(view.videoFrameMetadataListener, view.cameraMotionListener))
      player.setCameraMotionListener(stabilizedFrames.forwardingResets(view.cameraMotionListener))
      view.videoSurface?.let(::attachLensOutput)
      return
    }
    val surface = view.videoSurface
    if (surface != null) setPlayerSurface(player, surface) else player.setVideoSurface(null)
    player.setVideoFrameMetadataListener(
      CoverageFrameListener(view.videoFrameMetadataListener, view.cameraMotionListener),
    )
    player.setCameraMotionListener(stabilizedFrames.forwardingResets(view.cameraMotionListener))
  }

  /**
   * Hands [surface] to the lens compositor, the SurfaceTexture behind it sized first (see [sizeRawSurface]) to the
   * stitched frame within the limits of the phone and of the GPU.
   */
  private fun attachLensOutput(surface: Surface) {
    val lens = twoLens ?: return
    val projection = rawProjection ?: return
    val size = rawOutputSize(projection, lens.maxOutputSize)
    sizeRawSurface(size.width, size.height)
    lens.setOutput(surface, size.width, size.height)
  }

  /**
   * Hands [surface] to [player]. With the stitching on, Media3 draws the frames into it with OpenGL and must be told
   * its size, and the SurfaceTexture behind it must get that size first (see [sizeRawSurface]).
   */
  private fun setPlayerSurface(player: ExoPlayer, surface: Surface) {
    val raw = rawProjection
    if (raw == null || plan.mode != RawMode.EFFECT_SIDE_BY_SIDE) {
      player.setVideoSurface(surface)
      return
    }
    val size = rawOutputSize(raw)
    sizeRawSurface(size.width, size.height)
    player.setVideoSurface(surface)
    DualFisheyeEffect.setOutputResolution(player, size.width, size.height)
  }

  /**
   * The SurfaceTexture of the spherical view has buffers of 1x1 pixel unless told otherwise: the decoder sets its own
   * size when it renders there, OpenGL does not. Media3 draws the stitched frames with OpenGL, so the texture gets the
   * size of the output first, before Media3 creates its EGL surface on it.
   */
  private fun sizeRawSurface(width: Int, height: Int) {
    val texture = sphericalView?.let { view -> runCatching { surfaceTextureField?.get(view) }.getOrNull() }
    if (texture is SurfaceTexture) {
      texture.setDefaultBufferSize(width, height)
    } else {
      Log.w(TAG, "No SurfaceTexture to size for the stitched frame, it may not show")
    }
  }

  /**
   * The rawProjection of a raw 360° video from [json], or null for an equirectangular video. A JSON the parser refuses,
   * or a spherical view whose surface cannot be sized, plays the frame as it is (the lenses on the sphere): the log
   * tells why.
   */
  private fun rawProjectionOf(json: String?): RawProjection? {
    if (json == null) return null
    val projection =
      try {
        RawProjection.parse(json)
      } catch (e: IllegalArgumentException) {
        Log.e(RAW_PROJECTION_TAG, "rawProjection rejected: ${e.message}")
        return null
      }
    if (sphericalView == null || surfaceTextureField == null) {
      Log.w(TAG, "The spherical view cannot take a stitched frame here, the raw frame plays as it is")
      return null
    }
    Log.i(RAW_PROJECTION_TAG, projection.summary())
    return projection
  }

  /**
   * Whether the device decodes [instances] streams like [track] at once, unknown when the JSON cannot tell. A refusal
   * says whether it is certain (a missing profile, no decoder for the codec), see [RawDecoderVerdict.of].
   */
  private fun canDecodeRaw(track: RawTrack, instances: Int): RawDecoderVerdict {
    val codec = track.codecs ?: track.codec ?: return RawDecoderVerdict.Unknown
    val verdict =
      VideoDecoders.canDecode(
        codec,
        track.codecs,
        track.width,
        track.height,
        track.frameRate,
        track.bitDepth,
        transferCharacteristics = 0,
        instances = instances,
      )
    return RawDecoderVerdict.of(verdict.supported, verdict.reason, verdict.missingProfile)
  }

  /** The plan saved by [onSaveInstanceState], or null without one. */
  private fun restoredPlan(state: Bundle): RawPlan? {
    val mode = RawMode.entries.firstOrNull { it.name == state.getString(STATE_RAW_PLAN_MODE) } ?: return null
    if (mode == RawMode.LENSES && rawProjection == null) return null
    return RawPlan(
      mode,
      state.getIntArray(STATE_RAW_PLAN_STREAMS)?.toList().orEmpty(),
      state.getStringArrayList(STATE_RAW_PLAN_URLS).orEmpty(),
      state.getBoolean(STATE_RAW_PLAN_FALLBACK),
      null,
      "restored",
      // A lens recreated before its first frame still owes the user its message
      RawMessage.entries.firstOrNull { it.name == state.getString(STATE_RAW_PLAN_FIRST_FRAME_MESSAGE) },
    )
  }

  /** Makes [newPlan] the plan: a plain player plays the transcoded stream when the plan says so. */
  private fun applyPlan(newPlan: RawPlan) {
    plan = newPlan
    if (newPlan.mode != RawMode.LENSES) {
      playingFallback = fallbackUrl != null && newPlan.urls.firstOrNull() == fallbackUrl
      decoderChecked = false
    }
  }

  /**
   * Plays the video again from where it stopped with [newPlan] (one lens, the transcoded streams, unstitched), on a
   * new player: the renderers and the effects of a player are fixed when it is built. False when there is no new plan
   * (the error then shows), or no player.
   */
  private fun replan(newPlan: RawPlan?): Boolean {
    if (newPlan == null || player == null) return false
    if (replanPending) return true
    replanPending = true
    Log.i(TAG, "Raw plan ${plan.mode} ${plan.streams} -> ${newPlan.mode} ${newPlan.streams}: ${newPlan.reason}")
    // Posted, not run from within the listener of the player being replaced
    playerView.post {
      replanPending = false
      if (isFinishing || isDestroyed) return@post
      // Stopped meanwhile: onStop released the player, and a new one built now would play in the background. onStart
      // builds the player of the plan, from where onStop left it, and tells why
      if (!lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) {
        applyPlan(newPlan)
        rawMessageOnStart = true
        return@post
      }
      releasePlayer()
      applyPlan(newPlan)
      initializePlayer()
      // The plan that plays: a lens compositor that cannot start made it the unstitched one meanwhile
      showRawMessage(plan)
    }
    return true
  }

  /** The message of [plan], if it has one. */
  private fun showRawMessage(plan: RawPlan) {
    showRawMessage(plan.message ?: return)
  }

  /** [message] translated by Flutter or in English. */
  private fun showRawMessage(message: RawMessage) {
    val text =
      when (message) {
        RawMessage.ONE_LENS_DECODER -> {
          val track = rawProjection?.tracks?.maxByOrNull { it.pixels }
          val codec = VideoDecoders.codecName(VideoDecoders.mimeFor(track?.codecs ?: track?.codec ?: ""))
          val template = label(LABEL_RAW_ONE_LENS_DECODER)
          VideoDecoders.decoderLabel(
            mapOf(LABEL_RAW_ONE_LENS_DECODER to template),
            LABEL_RAW_ONE_LENS_DECODER,
            codec,
            track?.width ?: 0,
            track?.height ?: 0,
          ) ?: template
        }
        RawMessage.ONE_LENS_FILE -> label(LABEL_RAW_ONE_LENS_FILE)
        RawMessage.UNSTITCHED -> label(LABEL_RAW_UNSTITCHED)
      }
    Log.i(TAG, "Shown to the user: $text")
    showToast(text, Toast.LENGTH_LONG)
  }

  /**
   * Once per lens player: the selected lens tracks against the decoders, the instance count included (the JSON's
   * sizes were checked before; the decoded formats tell the frame rate and the colour for sure). Two streams the
   * device refuses become one lens.
   */
  private fun checkLensDecoders(tracks: Tracks) {
    if (lensDecodersChecked || plan.streams.size < 2) return
    val formats = tracks.groups.filter { it.type == C.TRACK_TYPE_VIDEO && it.isSelected }.flatMap { group ->
      (0 until group.length).filter { group.isTrackSelected(it) }.map { group.getTrackFormat(it) }
    }
    val largest = formats.filter { it.width > 0 && it.height > 0 }.maxByOrNull { it.width * it.height } ?: return
    lensDecodersChecked = true
    val verdict = VideoDecoders.canDecode(largest, instances = plan.streams.size)
    Log.i(TAG, "Lens decoders: ${formats.size} tracks selected, ${verdict.reason}")
    if (verdict.supported) return
    val projection = rawProjection ?: return
    val url = intent.getStringExtra(EXTRA_URL) ?: return
    replan(RawPlaybackPlanner.afterDecoderFailure(plan, projection, url, fallbackUrl))
  }

  /** The URL that plays: the plan's first in lens mode, else the original or the transcoded stream once switched */
  private fun playbackUrl(): String? =
    if (plan.mode == RawMode.LENSES) plan.urls.firstOrNull()
    else if (playingFallback) fallbackUrl else intent.getStringExtra(EXTRA_URL)

  /**
   * A video above what the device decodes stutters or shows blocks: the transcoded stream plays instead, once, from
   * the same position, and the user reads why when Flutter sent the label. Without a transcoded stream the original
   * plays anyway, and the log tells why it may stutter.
   */
  private fun checkDecoder(format: Format) {
    if (decoderChecked || format.width <= 0 || format.height <= 0) {
      return
    }
    decoderChecked = true
    val verdict = VideoDecoders.canDecode(format)
    if (verdict.supported) {
      return
    }
    val codec = VideoDecoders.codecName(format.sampleMimeType)
    Log.w(TAG, "$codec ${format.width}x${format.height} is above what this device decodes: ${verdict.reason}")
    if (!switchToFallback("the device cannot decode the original")) {
      // Nothing to switch to: it plays anyway, the decoders may do better than they tell, but the user knows why if not
      VideoDecoders.decoderLabel(labels, VideoDecoders.LABEL_UNDECODABLE, codec, format.width, format.height)
        ?.let { showToast(it, Toast.LENGTH_LONG) }
      return
    }
    val message = VideoDecoders.decoderLabel(labels, VideoDecoders.LABEL_SWITCHED, codec, format.width, format.height)
    if (message != null) {
      showToast(message, Toast.LENGTH_LONG)
    } else {
      Log.i(TAG, "No label from Flutter for the switch to the transcoded stream")
    }
  }

  /**
   * The decoder refused the original of [format] while it played (it did not start, or gave no picture), and the
   * transcoded stream plays in its place: the user reads why, when Flutter sent the label and the size is known (a TV,
   * 8 November 2026). Other failures switch silently: the words would not be true of a network error.
   */
  private fun showSwitchAfterRefusal(format: Format) {
    if (format.width <= 0 || format.height <= 0) return
    val codec = VideoDecoders.codecName(format.sampleMimeType)
    val message =
      VideoDecoders.decoderLabel(labels, VideoDecoders.LABEL_SWITCHED_AFTER_REFUSAL, codec, format.width, format.height)
    if (message != null) {
      showToast(message, Toast.LENGTH_LONG)
    } else {
      Log.i(TAG, "No label from Flutter for the switch after a refusal of the decoder")
    }
  }

  /**
   * What the error view says for [error], from the labels Flutter sent, rather than the generic "Unable to play
   * video": a decoder that refused the video, a decoder that took it but gave no picture (the buffer full, nothing
   * played: what Media3's stuck buffering check reports), or a video that does not load. Null for any other error, and
   * without the label.
   */
  private fun errorMessageFor(error: PlaybackException): String? {
    val format = videoFormatOf(error)
    val codec = VideoDecoders.codecName(format?.sampleMimeType)
    val width = format?.width ?: 0
    val height = format?.height ?: 0
    val stuck = error.cause as? StuckPlayerException
    val key =
      when {
        isDecoderError(error) || error.errorCode == PlaybackException.ERROR_CODE_DECODING_FAILED ->
          VideoDecoders.LABEL_ERROR_DECODER
        stuck != null && format != null && decoderGotMedia(stuck) -> VideoDecoders.LABEL_ERROR_NO_FRAME
        stuck != null || error.errorCode == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT ->
          VideoDecoders.LABEL_ERROR_STALLED
        else -> return null
      }
    Log.w(TAG, "Error shown as $key: ${error.errorCodeName}, $codec ${width}x$height, ${stuck?.message ?: error.message}")
    if (key == VideoDecoders.LABEL_ERROR_STALLED) {
      return labels[key]?.takeIf { it.isNotBlank() }
    }
    return if (width > 0 && height > 0) VideoDecoders.decoderLabel(labels, key, codec, width, height) else null
  }

  /**
   * The video format behind [error]: the one the player plays, else the one its video renderer failed on. A decoder
   * that does not start never gives the player a video format, and the error view would fall back on the generic
   * "Unable to play video" for the commonest failure on a TV, a video beyond its decoders.
   */
  private fun videoFormatOf(error: PlaybackException): Format? =
    player?.videoFormat
      ?: (error as? ExoPlaybackException)?.takeIf { it.type == ExoPlaybackException.TYPE_RENDERER }?.rendererFormat
        ?.takeIf { MimeTypes.isVideo(it.sampleMimeType) }

  /**
   * Writes the error the user sees to the Logs page, with what the player saw of the video and what the device is:
   * logcat alone kept it before, out of reach of a TV user. Not the URL, which may hold a token.
   */
  private fun reportFailure(error: PlaybackException) {
    val current = player
    val url = playbackUrl()
    val format = videoFormatOf(error)
    val video =
      format?.let {
        val rate = if (it.bitrate > 0) ", ${PlaybackReport.megabits(it.bitrate.toLong())} Mbit/s" else ""
        val fps = if (it.frameRate > 0) " at ${it.frameRate} fps" else ""
        "${VideoDecoders.codecName(it.sampleMimeType)} ${it.width} x ${it.height}$fps$rate"
      }
    val heap = Runtime.getRuntime().maxMemory()
    val streamed = url != null && StreamingLoadControl.isStreamed(url)
    val soc =
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) ", SoC ${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL}" else ""
    val text =
      PlaybackReport.describe(
        title = intent.getStringExtra(EXTRA_TITLE),
        source = sourceOf(url),
        error =
          error.errorCodeName +
            (error.cause?.let { " (${it.javaClass.simpleName}: ${PlaybackReport.withoutUrls("${it.message}")})" } ?: ""),
        video = video,
        stats = playbackStats,
        bufferedMs = current?.totalBufferedDuration ?: 0L,
        heapBytes = heap,
        bufferTargetBytes = if (streamed) StreamingLoadControl.targetBufferBytes(heap) else null,
        device =
          "${Build.MANUFACTURER} ${Build.MODEL}$soc, Android ${Build.VERSION.RELEASE} " +
            "(API ${Build.VERSION.SDK_INT}), TV: $television, low memory: ${isLowRamDevice(this)}",
      )
    AppHealth.report("video", text)
  }

  /** Where [url], the URL that plays, comes from, in words for the report of a failure */
  private fun sourceOf(url: String?): String =
    when {
      url == null -> "no URL"
      plan.mode == RawMode.LENSES -> "its two lens streams"
      playingFallback -> "the server transcoded stream, after the original failed"
      url.startsWith("http://127.0.0.1") || url.startsWith("http://localhost") ->
        "a network share, through the media bridge"
      url.contains("/video/playback") -> "the server transcoded stream"
      url.contains("/original") -> "the server original"
      StreamingLoadControl.isStreamed(url) -> "a network URL"
      else -> "a file on the device"
    }

  /**
   * Whether the decoder had media enough to give a picture when the buffering got stuck: the loading stopped (the
   * buffer is full), or more than what the playback waits for is buffered ahead
   */
  private fun decoderGotMedia(stuck: StuckPlayerException): Boolean =
    stuck.stuckType == StuckPlayerException.STUCK_BUFFERING_NOT_LOADING ||
      (player?.totalBufferedDuration ?: 0L) >= StreamingLoadControl.DECODER_FED_MS

  /**
   * Plays the transcoded stream in place of the original, from where it stopped, once. False when there is none, when
   * it already plays, or without a player.
   */
  private fun switchToFallback(reason: String): Boolean {
    val fallback = fallbackUrl ?: return false
    val current = player ?: return false
    if (playingFallback) {
      return false
    }
    playingFallback = true
    decoderChecked = false
    Log.i(TAG, "Switching to the transcoded stream: $reason")
    // The transcoded stream may lose the stereo metadata of the original: the layout the original declared becomes the
    // layout of the 3D control, which the renderer applies to a video that declares none
    currentStereoLayout()?.let { stereoLayout = it }
    declaredStereoMode = Format.NO_VALUE
    applyStereoLayout()
    val position = current.currentPosition.coerceAtLeast(0L)
    current.setMediaItem(MediaItem.fromUri(fallback), position)
    stabilizedFrames.timeBaseUs = frameTimeBaseFor(position)
    current.prepare()
    return true
  }

  private fun releasePlayer() {
    val current = player ?: return
    audioTracks.dismissDialog()
    bufferingIndicator.detach()
    startPosition = current.currentPosition
    playWhenReady = current.playWhenReady
    current.removeListener(playerListener)
    playerView.player = null
    // The lens player first, then its compositor (the decoders leave the compositor's Surfaces before they go)
    val lens = twoLens
    twoLens = null
    if (lens != null) lens.release() else current.release()
    player = null
    playerView.keepScreenOn = false
  }

  /** Lists the audio tracks of the video to pick one */
  private fun showAudioTracks() {
    val current = player ?: return
    playerView.showController()
    audioTracks.showDialog(this, current)
  }

  /** Cycles mono, top and bottom, side by side, unless the video declares its own layout */
  private fun cycleStereoLayout() {
    // Keeps the controls, and so this button, on screen while the user cycles
    playerView.showController()
    if (declaredStereoMode == Format.NO_VALUE) {
      stereoLayout = when (stereoLayout) {
        StereoLayout.MONO -> StereoLayout.TOP_BOTTOM
        StereoLayout.TOP_BOTTOM -> StereoLayout.LEFT_RIGHT
        StereoLayout.LEFT_RIGHT -> StereoLayout.MONO
      }
      applyStereoLayout()
      redrawPausedFrame()
    }
    showToast(currentStereoLabel())
  }

  /**
   * Hands the layout to the spherical renderer as its default stereo mode, used for videos that declare none. The
   * renderer reads the default again for every video frame it draws, so a new layout shows from the next frame on.
   */
  private fun applyStereoLayout() {
    sphericalView?.setDefaultStereoMode(stereoLayout.stereoMode)
    updateStereoButton()
  }

  /**
   * Switches between the full sphere and the half sphere, from the coverage the video declares when it does. The
   * renderer gets the projection with each frame, so the new coverage shows from the next frame on.
   */
  private fun cycleCoverage() {
    // Keeps the controls, and so this button, on screen while the user switches
    playerView.showController()
    coverage = if (coverage == SphereCoverage.FULL) SphereCoverage.HALF else SphereCoverage.FULL
    updateCoverageButton()
    redrawPausedFrame()
    showToast(coverageLabel())
  }

  /**
   * What Flutter says about the stabilisation of this video: the setting, while the user has not pressed the switch
   * here, and the track of the file (read, being read, none). A table the player cannot use counts as none, the log
   * tells why.
   */
  private fun applyStabilizationMessage(message: StabilizationInbox.Message) {
    stabilization.onSetting(message.enabled)
    val table = message.table
    if (table != null) {
      Log.i(TAG, "Stabilisation table of ${table.size} frames: ${message.summary}")
    } else if (message.hasTrack) {
      Log.i(TAG, "Stabilisation: Flutter reads the motion track")
    } else {
      Log.i(TAG, "Stabilisation: no motion track in this file")
    }
    stabilization.onTrack(message.hasTrack, table)?.let(::showStabilizationNotice)
    // A table that arrives while the video is paused shows on the frame on screen at once
    if (updateStabilization()) redrawPausedFrame()
    // A table that arrives in the background is saved at once: the process may die before the player comes back
    if (table != null && !lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) saveStabilizationTable()
  }

  /**
   * Writes the table of this video to disk, once, for this player restored after the process died (see
   * [StabilizationStore]); off the main thread, a table of an hour of video being a few megabytes
   */
  private fun saveStabilizationTable() {
    if (stabilizationSaved) return
    val message = StabilizationInbox.latestFor(intent.getStringExtra(EXTRA_URL)) ?: return
    if (message.table == null) return
    stabilizationSaved = true
    val store = stabilizationStore
    thread(name = "stabilization-save") {
      if (!store.save(message)) Log.w(TAG, "Stabilisation table not saved")
    }
  }

  /**
   * After the process died, the table Flutter had sent comes back from the disk: Flutter is not running to send it
   * again (the system restores this player alone). Read off the main thread, applied as a message of the inbox.
   */
  private fun restoreStabilizationTable() {
    val url = intent.getStringExtra(EXTRA_URL) ?: return
    if (StabilizationInbox.latestFor(url) != null) return
    val store = stabilizationStore
    thread(name = "stabilization-load") {
      val message = store.load(url) { reason -> Log.w(TAG, "Stabilisation table on disk refused: $reason") }
      if (message != null) {
        runOnUiThread {
          if (isDestroyed || StabilizationInbox.latestFor(url) != null) return@runOnUiThread
          Log.i(TAG, "Stabilisation table of ${message.table?.size} frames back from the disk")
          stabilizationSaved = true
          StabilizationInbox.post(message)
        }
      }
    }
  }

  /** The player closed: its table goes, from the inbox and from the disk */
  private fun forgetStabilizationTable() {
    val url = intent.getStringExtra(EXTRA_URL) ?: return
    StabilizationInbox.forget(url)
    if (stabilizationSaved) {
      val store = stabilizationStore
      thread(name = "stabilization-delete") { store.delete(url) }
    }
  }

  /**
   * Applies the switch: its button (shown for a file with a track, dimmed when off), the table the frames get (none
   * for a frame that is not the stitched sphere), and the CAMM track of the file, disabled when off or when the table
   * turns the frames. True when the frames get another table than before (a paused frame does not show it yet).
   */
  private fun updateStabilization(): Boolean {
    stabilizationButton.alpha = if (stabilization.enabled) 1f else MONO_ALPHA
    ViewCompat.setStateDescription(
      stabilizationButton,
      label(if (stabilization.enabled) LABEL_STABILIZATION_ENABLED else LABEL_STABILIZATION_DISABLED),
    )
    stabilization.stitched = plan.mode == RawMode.EFFECT_SIDE_BY_SIDE || plan.mode == RawMode.LENSES
    stabilizationButton.visibility = if (stabilization.buttonVisible) View.VISIBLE else View.GONE
    val table = stabilization.activeTable()
    if (table != null && stabilizedFrames.table !== table && (playingFallback || plan.fromFallback)) {
      Log.i(TAG, "Stabilisation: the table of the original turns the frames of the transcoded stream")
    }
    val changed = stabilizedFrames.changeTable(table)
    val current = player ?: return changed
    val parameters = current.trackSelectionParameters
    val cammDisabled = stabilization.cammDisabled
    if (parameters.disabledTrackTypes.contains(C.TRACK_TYPE_CAMERA_MOTION) != cammDisabled) {
      current.trackSelectionParameters =
        parameters.buildUpon().setTrackTypeDisabled(C.TRACK_TYPE_CAMERA_MOTION, cammDisabled).build()
    }
    return changed
  }

  /** The user pressed the switch: it flips, the setting of the app follows, a paused frame shows the change */
  private fun toggleStabilization() {
    // Keeps the controls, and so this button, on screen
    playerView.showController()
    val notice = stabilization.toggle()
    Log.i(TAG, "Stabilisation turned ${if (stabilization.enabled) "on" else "off"} by the user")
    updateStabilization()
    SphericalVideoApiImpl.notifyStabilizationChanged(stabilization.enabled)
    redrawPausedFrame()
    notice?.let(::showStabilizationNotice)
  }

  /** The first frame drawn with the table: the user reads that the video is stabilised, once */
  private fun onFirstStabilizedFrame() {
    if (isFinishing || isDestroyed) return
    stabilization.onStabilizedFrame()?.let(::showStabilizationNotice)
  }

  /** [notice] for a few seconds, then it fades */
  private fun showStabilizationNotice(notice: StabilizationSwitch.Notice) {
    val text =
      label(
        when (notice) {
          StabilizationSwitch.Notice.STABILIZED -> LABEL_STABILIZATION_ON
          StabilizationSwitch.Notice.NO_TRACK -> LABEL_STABILIZATION_NO_TRACK
        },
      )
    Log.i(TAG, "Shown to the user: $text")
    stabilizationNotice.removeCallbacks(fadeStabilizationNotice)
    stabilizationNotice.animate().cancel()
    stabilizationNotice.text = text
    stabilizationNotice.alpha = 1f
    stabilizationNotice.visibility = View.VISIBLE
    stabilizationNotice.postDelayed(fadeStabilizationNotice, STABILIZATION_NOTICE_MS)
  }

  /** See [StabilizedFrames.timeBaseUs]: the start position for the effect that stitches a side by side frame */
  private fun frameTimeBaseFor(startPositionMs: Long): Long =
    StabilizedFrames.timeBaseUs(plan.mode == RawMode.EFFECT_SIDE_BY_SIDE, startPositionMs)

  /**
   * Takes the coverage the video declares in place of the current one, but only when it differs from the declared
   * coverage known so far: a new player for the same video (after a stop) or a recreated activity keeps the choice
   * made with the control since.
   */
  private fun applyDeclaredCoverage(declared: SphereCoverage?) {
    if (declared == declaredCoverage) {
      return
    }
    declaredCoverage = declared
    if (declared != null && declared != coverage) {
      coverage = declared
      updateCoverageButton()
      redrawPausedFrame()
    }
  }

  /**
   * A paused or ended video draws no new frame, and the renderer only applies a new layout or coverage to the next
   * frame it draws, so a seek draws the frame on screen again with the new layout or coverage. ExoPlayer ignores a
   * seek to the current millisecond, hence the step of 1 ms back (or forward to 1 ms at the very start). After the
   * video has ended, the seek moves it back into its last millisecond: that millisecond plays again and the video ends
   * again, now showing the change.
   */
  private fun redrawPausedFrame() {
    val current = player ?: return
    if (current.isPlaying || !current.isCurrentMediaItemSeekable) {
      return
    }
    val state = current.playbackState
    if (state != Player.STATE_READY && state != Player.STATE_ENDED) {
      return
    }
    val position = current.currentPosition
    current.seekTo(if (position > 0) position - 1 else 1)
  }

  /** Dims the 3D control for a regular 360° video and gives the name of the current layout as tooltip and state */
  private fun updateStereoButton() {
    val label = currentStereoLabel()
    stereoButton.alpha = if (currentStereoLayout() == StereoLayout.MONO) MONO_ALPHA else 1f
    stereoButton.tooltipText = label
    ViewCompat.setStateDescription(stereoButton, label)
  }

  /** The layout the video declares, or the layout of the 3D control when it declares none */
  private fun currentStereoLayout(): StereoLayout? =
    if (declaredStereoMode == Format.NO_VALUE) stereoLayout else stereoLayoutOf(declaredStereoMode)

  /** A declared stereo mode the control has no name for (a stereo mesh for instance) shows the control's label */
  private fun currentStereoLabel(): String = label(currentStereoLayout()?.labelKey ?: LABEL_STEREO)

  /** "360°" or "180°", which read the same in every language, with the name of the coverage as state */
  private fun updateCoverageButton() {
    coverageButton.text = if (coverage == SphereCoverage.HALF) "180°" else "360°"
    // A raw frame always covers the full sphere, whatever the coverage says
    look?.halfSphere = coverage == SphereCoverage.HALF && !rawJsonPresent
    ViewCompat.setStateDescription(coverageButton, coverageLabel())
  }

  private fun coverageLabel(): String =
    label(if (coverage == SphereCoverage.HALF) LABEL_COVERAGE_HALF else LABEL_COVERAGE_FULL)

  private fun label(key: String): String = labels[key]?.takeIf { it.isNotBlank() } ?: DEFAULT_LABELS.getValue(key)

  /** One message at a time: a new one replaces the one on screen */
  private fun showToast(text: String, duration: Int = Toast.LENGTH_SHORT) {
    toast?.cancel()
    toast = Toast.makeText(this, text, duration).also { it.show() }
  }

  private fun selectedVideoFormat(tracks: Tracks): Format? {
    val group = tracks.groups.firstOrNull { it.type == C.TRACK_TYPE_VIDEO && it.isSelected } ?: return null
    return (0 until group.length).firstOrNull { group.isTrackSelected(it) }?.let { group.getTrackFormat(it) }
  }

  /**
   * Passes each video frame on to [scene], the renderer of the spherical view, with the format of [projectedFormat],
   * or of [stitchedFormat] for a raw 360° video (stitched, one lens or unstitched: whatever the file declares no
   * longer applies). Called on the playback thread, or on the compositor's thread for a lens player. Frames of the
   * same format and coverage reuse the format built for the first one.
   *
   * With a stabilisation table, the rotation of each frame goes to [motion], the camera motion listener of the same
   * renderer, at the frame's presentation time and just before the frame (see [StabilizedFrames]).
   */
  private inner class CoverageFrameListener(
    private val scene: VideoFrameMetadataListener,
    private val motion: CameraMotionListener,
  ) : VideoFrameMetadataListener {
    private var lastFormat: Format? = null
    private var lastCoverage: SphereCoverage? = null
    private var lastProjected: Format? = null
    private var lastRaw = false

    override fun onVideoFrameAboutToBeRendered(
      presentationTimeUs: Long,
      releaseTimeNs: Long,
      format: Format,
      mediaFormat: MediaFormat?,
    ) {
      val coverage = this@SphericalVideoActivity.coverage
      val raw = plan.mode != RawMode.PLAIN
      var projected = lastProjected
      if (projected == null || format !== lastFormat || coverage != lastCoverage || raw != lastRaw) {
        projected = if (raw) stitchedFormat(format) else projectedFormat(format, coverage)
        lastRaw = raw
        lastFormat = format
        lastCoverage = coverage
        lastProjected = projected
      }
      val frameFormat: Format = projected
      stabilizedFrames.onFrame(presentationTimeUs, motion) {
        scene.onVideoFrameAboutToBeRendered(presentationTimeUs, releaseTimeNs, frameFormat, mediaFormat)
      }
    }
  }

  private fun hideSystemBars() {
    WindowInsetsControllerCompat(window, window.decorView).apply {
      systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
      hide(WindowInsetsCompat.Type.systemBars())
    }
  }

  private fun enterFullScreen(topBar: View) {
    WindowCompat.setDecorFitsSystemWindows(window, false)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
      window.attributes = window.attributes.apply {
        layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
      }
    }
    hideSystemBars()

    // The video fills the whole screen, the controls stay clear of the camera cutout and of the system bars
    val controller = playerView.findViewById<View>(androidx.media3.ui.R.id.exo_controller)
    val bufferingMargin = (bufferingLabel.layoutParams as FrameLayout.LayoutParams).bottomMargin
    val remoteHintMargin = (remoteHint.layoutParams as FrameLayout.LayoutParams).topMargin
    ViewCompat.setOnApplyWindowInsetsListener(findViewById(R.id.spherical_video_root)) { _, insets ->
      val safe = insets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
      topBar.updateLayoutParams<FrameLayout.LayoutParams> {
        leftMargin = safe.left
        topMargin = safe.top
        rightMargin = safe.right
      }
      controller?.updatePadding(left = safe.left, right = safe.right, bottom = safe.bottom)
      bufferingLabel.updateLayoutParams<FrameLayout.LayoutParams> { bottomMargin = bufferingMargin + safe.bottom }
      remoteHint.updateLayoutParams<FrameLayout.LayoutParams> { topMargin = remoteHintMargin + safe.top }
      insets
    }
  }
}

private fun Map<String, String>.toBundle() =
  Bundle().also { bundle -> forEach { (key, value) -> bundle.putString(key, value) } }

private fun Bundle.toStringMap(): Map<String, String> = keySet().associateWith { getString(it).orEmpty() }
