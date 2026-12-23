package app.alextran.immich.spherical

import android.view.Choreographer
import android.view.KeyEvent
import kotlin.math.exp
import kotlin.math.hypot

/** A zoom key of a remote control: in or out */
internal enum class LookZoom {
  IN,
  OUT,
}

/** What turns and zooms the view of the 360° video player on a device, see [TvSphereLookMath.controlOf] */
internal enum class SphereControl {
  /**
   * Phones and tablets (issue 20): the controls of the 360° photo viewer ([SphereLookController]); the arrows of a
   * keyboard drag the view through the synthetic finger of [RemoteLook], as since build 49
   */
  PHONE,

  /**
   * Android TV and Google TV: the same controller, which the arrows of the remote turn directly ([RemoteSphereLook]),
   * up to straight up and straight down, and which the zoom keys zoom
   */
  TELEVISION,

  /**
   * Media3's own view (this Media3 cannot be driven, see SphereViewDriver.of): the arrows drag it through the synthetic
   * finger of [RemoteLook], its pitch stops near 45 degrees, nothing zooms
   */
  MEDIA3,
}

/** Degrees per second of [longitude] (to the right is positive) and of [latitude] (upwards is positive) */
internal data class LookVelocity(
  val longitude: Float = 0f,
  val latitude: Float = 0f,
)

/**
 * The pure part of the remote control of the 360° video player of a TV, unit tested: which control a device gets, the
 * keys, the speed of a held arrow, the end stop at the poles, the zoom steps, and the ease to a stop after the last
 * arrow, the same as the 360° photo viewer of Flutter (panorama_viewer.widget.dart and remote_keys.dart), so that one
 * remote behaves the same in a photo and in a video.
 */
internal object TvSphereLookMath {
  /** How much a zoom key zooms in or out: the photo viewer's _remoteZoomFactor */
  const val ZOOM_KEY_FACTOR = 1.25f

  /** After the last arrow the view keeps turning, slowing down with this time constant in s: the photo viewer's */
  const val INERTIA_TIME_CONSTANT = 0.3f

  /** Slower than 0.05 degrees per frame at 60 fps, the view stops: the photo viewer's */
  const val INERTIA_STOP_SPEED = 0.05f * 60f

  /**
   * What turns the view of a [television] or not, [controllerAttached] when the controller is attached to its view:
   * every device takes the controller where this Media3 can be driven, a TV too since issue 31 (before, a TV kept
   * Media3's own view, whose pitch stops near 45 degrees)
   */
  fun controlOf(television: Boolean, controllerAttached: Boolean): SphereControl =
    when {
      !controllerAttached -> SphereControl.MEDIA3
      television -> SphereControl.TELEVISION
      else -> SphereControl.PHONE
    }

  /**
   * Whether the arrows turn the view: only while the playback controls are hidden. Once they show (or are coming), the
   * arrows move between them, as before.
   */
  fun arrowsTurnTheView(controllerFullyVisible: Boolean, controlsShown: Boolean): Boolean =
    !controllerFullyVisible && !controlsShown

  /**
   * The zoom of a key, null for a key that does not zoom: the keys of remoteZoomInKeys and remoteZoomOutKeys of the
   * photo viewer (remote_keys.dart), channel up and down (P+ and P- of most remotes, which have no zoom key), the zoom
   * and page keys, the shoulders of a game pad
   */
  fun zoomOf(keyCode: Int): LookZoom? =
    when (keyCode) {
      KeyEvent.KEYCODE_CHANNEL_UP,
      KeyEvent.KEYCODE_ZOOM_IN,
      KeyEvent.KEYCODE_PAGE_UP,
      KeyEvent.KEYCODE_BUTTON_R1 -> LookZoom.IN
      KeyEvent.KEYCODE_CHANNEL_DOWN,
      KeyEvent.KEYCODE_ZOOM_OUT,
      KeyEvent.KEYCODE_PAGE_DOWN,
      KeyEvent.KEYCODE_BUTTON_L1 -> LookZoom.OUT
      else -> null
    }

  /**
   * The field of view one press of a zoom key goes to, from [from]: a quarter closer or wider, within the limits of the
   * pinch of the phones ([SphereLookMath.MIN_FOV] to [SphereLookMath.MAX_FOV]), as the photo viewer's _zoomBy
   */
  fun zoomFov(from: Float, zoom: LookZoom): Float {
    val next = if (zoom == LookZoom.IN) from / ZOOM_KEY_FACTOR else from * ZOOM_KEY_FACTOR
    return next.coerceIn(SphereLookMath.MIN_FOV, SphereLookMath.MAX_FOV)
  }

  /**
   * Degrees per second once an arrow has been held for [heldSeconds], at the field of view [fov]: the remoteTurnSpeed
   * of the photo viewer, 40 to 120 degrees per second in half a second at the default view (a short press nudges the
   * view by a few degrees, about a second from the horizon to a pole), slower zoomed in so that the picture moves
   * across the screen at the same pace
   */
  fun turnSpeed(heldSeconds: Float, fov: Float): Float =
    RemoteLookMath.speed(heldSeconds) * fov / SphereLookMath.DEFAULT_FOV

  /** The velocity of the arrows held, each for its seconds in [heldSeconds], at the field of view [fov] */
  fun velocity(heldSeconds: Map<LookDirection, Float>, fov: Float): LookVelocity {
    var longitude = 0f
    var latitude = 0f
    for ((direction, seconds) in heldSeconds) {
      val speed = turnSpeed(seconds, fov)
      when (direction) {
        LookDirection.LEFT -> longitude -= speed
        LookDirection.RIGHT -> longitude += speed
        LookDirection.UP -> latitude += speed * RemoteLookMath.PITCH_FACTOR
        LookDirection.DOWN -> latitude -= speed * RemoteLookMath.PITCH_FACTOR
      }
    }
    return LookVelocity(longitude, latitude)
  }

  /**
   * [look] turned at [velocity] for [seconds], within the latitudes of [maxLatitude]: a held arrow stops at the pole
   * (or at the limit of a VR180 video) and the view never flips over; the longitude wraps round
   */
  fun turn(look: SphereLook, velocity: LookVelocity, seconds: Float, maxLatitude: Float): SphereLook {
    val dt = seconds.coerceAtLeast(0f)
    return SphereLookMath.clamp(
      look.copy(
        longitude = look.longitude + velocity.longitude * dt,
        latitude = look.latitude + velocity.latitude * dt,
      ),
      maxLatitude,
    )
  }

  /**
   * One frame of the turn that goes on after the last arrow, over [seconds]: the applyInertia of the photo viewer. The
   * velocity decays exponentially with [INERTIA_TIME_CONSTANT], the step integrates that decay over the frame (the
   * same travel whatever the frame rate); at the limit of the latitudes only the longitude goes on. Null once it is
   * slower than [INERTIA_STOP_SPEED].
   */
  fun inertia(
    look: SphereLook,
    velocity: LookVelocity,
    seconds: Float,
    maxLatitude: Float,
  ): Pair<SphereLook, LookVelocity>? {
    if (hypot(velocity.longitude, velocity.latitude) < INERTIA_STOP_SPEED) return null
    val decay = exp(-seconds.coerceAtLeast(0f) / INERTIA_TIME_CONSTANT)
    val travel = INERTIA_TIME_CONSTANT * (1f - decay)
    val latitude = look.latitude + velocity.latitude * travel
    val next =
      SphereLookMath.clamp(
        look.copy(longitude = look.longitude + velocity.longitude * travel, latitude = latitude),
        maxLatitude,
      )
    val atLimit = next.latitude != latitude
    return Pair(next, LookVelocity(velocity.longitude * decay, if (atLimit) 0f else velocity.latitude * decay))
  }

  /**
   * Keys the 360° video player does something with: the arrows, OK, the zoom keys, Back, the media keys Media3 takes
   * (PlayerControlView.dispatchMediaKeyEvent) and the volume
   */
  fun isKnownKey(keyCode: Int): Boolean =
    RemoteLookMath.directionOf(keyCode) != null ||
      RemoteLookMath.isOkKey(keyCode) ||
      zoomOf(keyCode) != null ||
      keyCode in PLAYER_KEYS

  /** The line of the Logs page for a key the player does nothing with, [name] its name (KeyEvent.keyCodeToString) */
  fun unknownKeyLine(keyCode: Int, name: String): String =
    "Remote key $keyCode ($name) does nothing in the 360° video player"

  private val PLAYER_KEYS =
    setOf(
      KeyEvent.KEYCODE_BACK,
      KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
      KeyEvent.KEYCODE_MEDIA_PLAY,
      KeyEvent.KEYCODE_MEDIA_PAUSE,
      KeyEvent.KEYCODE_HEADSETHOOK,
      KeyEvent.KEYCODE_MEDIA_FAST_FORWARD,
      KeyEvent.KEYCODE_MEDIA_REWIND,
      KeyEvent.KEYCODE_MEDIA_NEXT,
      KeyEvent.KEYCODE_MEDIA_PREVIOUS,
      KeyEvent.KEYCODE_VOLUME_UP,
      KeyEvent.KEYCODE_VOLUME_DOWN,
      KeyEvent.KEYCODE_VOLUME_MUTE,
      // The diagonals of some game pads and remotes: PlayerView shows the controls for them
      KeyEvent.KEYCODE_DPAD_UP_LEFT,
      KeyEvent.KEYCODE_DPAD_UP_RIGHT,
      KeyEvent.KEYCODE_DPAD_DOWN_LEFT,
      KeyEvent.KEYCODE_DPAD_DOWN_RIGHT,
    )
}

/**
 * The arrows held on a TV and the turn they give, without Android classes for the tests: a press starts the turn (its
 * repeats are not needed: the time since the first press makes the speed), each frame turns the view by the velocity
 * of the arrows held at that frame, and once the last one is up the view eases to a stop at the speed it had, as in the
 * photo viewer. Main thread only.
 */
internal class TvLookTurn {
  /** The arrows held, with when each went down (System.nanoTime, the clock of the frames) */
  private val held = LinkedHashMap<LookDirection, Long>()
  private var inertia: LookVelocity? = null
  private var lastNanos = 0L

  fun isHeld(direction: LookDirection): Boolean = direction in held

  /** An arrow is held or the view still eases to a stop: the frames must go on */
  val isTurning: Boolean
    get() = held.isNotEmpty() || inertia != null

  /** [direction] went down at [nowNanos]; a repeat of an arrow already held changes nothing */
  fun press(direction: LookDirection, nowNanos: Long) {
    if (direction in held) return
    // A key stops the view where it is, as in the photo viewer
    inertia = null
    if (held.isEmpty()) lastNanos = nowNanos
    held[direction] = nowNanos
  }

  /** [direction] went up at [nowNanos], the view at [fov]: the last arrow up hands its speed to the ease to a stop */
  fun release(direction: LookDirection, nowNanos: Long, fov: Float) {
    if (direction !in held) return
    val velocity = velocityAt(nowNanos, fov)
    held.remove(direction)
    if (held.isEmpty()) inertia = velocity
  }

  /** Stops at once, without waiting for the keys */
  fun cancel() {
    held.clear()
    inertia = null
  }

  /** The view at the frame of [frameNanos], from [look], within the latitudes of [maxLatitude] */
  fun frame(look: SphereLook, frameNanos: Long, maxLatitude: Float): SphereLook {
    val seconds = ((frameNanos - lastNanos) / 1e9f).coerceAtLeast(0f)
    if (frameNanos > lastNanos) lastNanos = frameNanos
    if (held.isNotEmpty()) {
      return TvSphereLookMath.turn(look, velocityAt(frameNanos, look.fov), seconds, maxLatitude)
    }
    val going = inertia ?: return look
    val next = TvSphereLookMath.inertia(look, going, seconds, maxLatitude)
    if (next == null) {
      inertia = null
      return look
    }
    inertia = next.second
    return next.first
  }

  private fun velocityAt(nanos: Long, fov: Float): LookVelocity =
    TvSphereLookMath.velocity(held.mapValues { (nanos - it.value) / 1e9f }, fov)
}

/**
 * The keys a TV logs to the Logs page, once each in the life of the app: those the player does nothing with, so that a
 * user's log tells which code a key of a remote sends. Main thread only.
 */
internal class UnknownKeyLog(private val known: (Int) -> Boolean = TvSphereLookMath::isKnownKey) {
  private val logged = HashSet<Int>()

  /** Whether the press of [keyCode] is logged now; [firstDown] is false for a release or a repeat */
  fun shouldLog(keyCode: Int, firstDown: Boolean): Boolean = firstDown && !known(keyCode) && logged.add(keyCode)
}

/**
 * Turns the view of a TV's 360° video player with the arrows of its remote, through [controller] (issue 31): at every
 * frame while an arrow is held, then while the view eases to a stop, the view turns by what [TvLookTurn] says, within
 * the limits of the controller (straight up and straight down, or the limit of a VR180 video). The zoom keys go to the
 * controller too ([zoom]). Main thread only.
 */
internal class RemoteSphereLook(private val controller: SphereLookController) : ArrowLook, Choreographer.FrameCallback {
  private val turn = TvLookTurn()
  private var posted = false

  override fun isHeld(direction: LookDirection): Boolean = turn.isHeld(direction)

  override fun start(direction: LookDirection) {
    turn.press(direction, System.nanoTime())
    post()
  }

  override fun stop(direction: LookDirection) {
    turn.release(direction, System.nanoTime(), controller.look.fov)
    post()
  }

  override fun cancel() {
    turn.cancel()
    if (posted) {
      posted = false
      Choreographer.getInstance().removeFrameCallback(this)
    }
  }

  /** A zoom key went down */
  fun zoom(zoom: LookZoom) = controller.zoomKey(zoom)

  override fun doFrame(frameTimeNanos: Long) {
    posted = false
    controller.turn { look, maxLatitude -> turn.frame(look, frameTimeNanos, maxLatitude) }
    post()
  }

  private fun post() {
    if (posted || !turn.isTurning) return
    posted = true
    Choreographer.getInstance().postFrameCallback(this)
  }
}
