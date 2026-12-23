package app.alextran.immich.spherical

import android.view.KeyEvent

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

  /** What turns the view of a [television] or not, [controllerAttached] when the controller is attached to its view */
  fun controlOf(television: Boolean, controllerAttached: Boolean): SphereControl =
    if (television || !controllerAttached) SphereControl.MEDIA3 else SphereControl.PHONE

  /**
   * Whether the arrows turn the view: only while the playback controls are hidden. Once they show (or are coming), the
   * arrows move between them, as before.
   */
  fun arrowsTurnTheView(controllerFullyVisible: Boolean, controlsShown: Boolean): Boolean =
    !controllerFullyVisible && !controlsShown

  /** The zoom of a key, null for a key that does not zoom */
  @Suppress("UNUSED_PARAMETER")
  fun zoomOf(keyCode: Int): LookZoom? = null

  /** The field of view one press of a zoom key goes to, from [from] */
  @Suppress("UNUSED_PARAMETER")
  fun zoomFov(from: Float, zoom: LookZoom): Float = from

  /** Degrees per second once an arrow has been held for [heldSeconds], at the field of view [fov] */
  @Suppress("UNUSED_PARAMETER")
  fun turnSpeed(heldSeconds: Float, fov: Float): Float = RemoteLookMath.speed(heldSeconds)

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

  /** [look] turned at [velocity] for [seconds], within the latitudes of [maxLatitude] */
  fun turn(look: SphereLook, velocity: LookVelocity, seconds: Float, maxLatitude: Float): SphereLook {
    val dt = seconds.coerceAtLeast(0f)
    return SphereLookMath.clamp(
      look.copy(
        longitude = look.longitude + velocity.longitude * dt,
        latitude = look.latitude + velocity.latitude * dt,
      ),
      minOf(maxLatitude, 45f),
    )
  }

  /** One frame of the turn that goes on after the last arrow, over [seconds]; null once it is too slow to go on */
  @Suppress("UNUSED_PARAMETER")
  fun inertia(
    look: SphereLook,
    velocity: LookVelocity,
    seconds: Float,
    maxLatitude: Float,
  ): Pair<SphereLook, LookVelocity>? = null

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
  @Suppress("UNUSED_PARAMETER")
  fun shouldLog(keyCode: Int, firstDown: Boolean): Boolean = false
}
