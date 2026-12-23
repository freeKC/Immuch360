package app.alextran.immich.spherical

import android.view.KeyEvent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The remote control of the 360° video player of a TV (issue 31): the TV takes the controller of the phones, the
 * arrows reach straight up and straight down at the speed of the 360° photo viewer, a VR180 video keeps its own
 * limit, the zoom keys and their limits are those of the photo viewer, the controls keep the arrows while they show,
 * and a key the player does nothing with is logged once.
 */
class TvSphereLookTest {
  private val frame = 1_000_000_000L / 60

  /** The latitude limit of a full sphere on a 1920 x 1080 TV at [fov] */
  private fun fullSphere(fov: Float = SphereLookMath.DEFAULT_FOV): Float =
    SphereLookMath.maxLatitude(halfSphere = false, verticalFov = SphereLookMath.verticalFov(fov, 1920, 1080))

  /** The latitude limit of a VR180 video on a 1920 x 1080 TV at [fov] */
  private fun halfSphere(fov: Float = SphereLookMath.DEFAULT_FOV): Float =
    SphereLookMath.maxLatitude(halfSphere = true, verticalFov = SphereLookMath.verticalFov(fov, 1920, 1080))

  /**
   * Holds [direction] from [start] at 60 frames a second for at most [seconds], as the activity's frames do, until
   * [until] holds; returns the view and the seconds it took
   */
  private fun hold(
    direction: LookDirection,
    seconds: Float,
    start: SphereLook = SphereLook(),
    maxLatitude: Float = fullSphere(),
    until: (SphereLook) -> Boolean = { false },
  ): Pair<SphereLook, Float> {
    val turn = TvLookTurn()
    var look = start
    turn.press(direction, 0L)
    var now = 0L
    while (now < (seconds * 1e9f).toLong()) {
      now += frame
      look = turn.frame(look, now, maxLatitude)
      if (until(look)) break
    }
    return Pair(look, now / 1e9f)
  }

  @Test
  fun aTelevisionTakesTheControllerOfThePhones() {
    assertEquals(SphereControl.TELEVISION, TvSphereLookMath.controlOf(television = true, controllerAttached = true))
    // Phones and tablets as since issue 20
    assertEquals(SphereControl.PHONE, TvSphereLookMath.controlOf(television = false, controllerAttached = true))
    // A Media3 that cannot be driven keeps its own view on both
    assertEquals(SphereControl.MEDIA3, TvSphereLookMath.controlOf(television = true, controllerAttached = false))
    assertEquals(SphereControl.MEDIA3, TvSphereLookMath.controlOf(television = false, controllerAttached = false))
  }

  @Test
  fun theArrowsBelongToTheControlsWhileTheyShowAndToTheViewOnceHidden() {
    assertTrue(TvSphereLookMath.arrowsTurnTheView(controllerFullyVisible = false, controlsShown = false))
    assertFalse(TvSphereLookMath.arrowsTurnTheView(controllerFullyVisible = true, controlsShown = true))
    // Coming in, or fading out: still the controls'
    assertFalse(TvSphereLookMath.arrowsTurnTheView(controllerFullyVisible = false, controlsShown = true))
    assertFalse(TvSphereLookMath.arrowsTurnTheView(controllerFullyVisible = true, controlsShown = false))
  }

  @Test
  fun theZoomKeysAreThoseOfThePhotoViewer() {
    // remoteZoomInKeys and remoteZoomOutKeys of remote_keys.dart: channel, zoom and page keys, game pad shoulders
    val zoomIn =
      listOf(
        KeyEvent.KEYCODE_CHANNEL_UP,
        KeyEvent.KEYCODE_ZOOM_IN,
        KeyEvent.KEYCODE_PAGE_UP,
        KeyEvent.KEYCODE_BUTTON_R1,
      )
    for (key in zoomIn) assertEquals("key $key", LookZoom.IN, TvSphereLookMath.zoomOf(key))
    val zoomOut =
      listOf(
        KeyEvent.KEYCODE_CHANNEL_DOWN,
        KeyEvent.KEYCODE_ZOOM_OUT,
        KeyEvent.KEYCODE_PAGE_DOWN,
        KeyEvent.KEYCODE_BUTTON_L1,
      )
    for (key in zoomOut) assertEquals("key $key", LookZoom.OUT, TvSphereLookMath.zoomOf(key))
    val others =
      listOf(
        KeyEvent.KEYCODE_DPAD_UP,
        KeyEvent.KEYCODE_DPAD_CENTER,
        KeyEvent.KEYCODE_BACK,
        KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
        KeyEvent.KEYCODE_MEDIA_STOP,
        KeyEvent.KEYCODE_PROG_RED,
        KeyEvent.KEYCODE_8,
        KeyEvent.KEYCODE_VOLUME_UP,
      )
    for (key in others) assertNull("key $key", TvSphereLookMath.zoomOf(key))
  }

  @Test
  fun aZoomKeyStepsByAQuarterBetweenTheLimitsOfThePinch() {
    assertEquals(72f, TvSphereLookMath.zoomFov(90f, LookZoom.IN), 0.001f)
    assertEquals(112.5f, TvSphereLookMath.zoomFov(90f, LookZoom.OUT), 0.001f)
    assertEquals(SphereLookMath.MAX_FOV, TvSphereLookMath.zoomFov(112.5f, LookZoom.OUT), 0f)
    assertEquals(SphereLookMath.MIN_FOV, TvSphereLookMath.zoomFov(16f, LookZoom.IN), 0f)
    // From the default, nine presses reach the closest zoom and more stay there; two reach the widest
    var fov = SphereLookMath.DEFAULT_FOV
    val steps = mutableListOf<Float>()
    repeat(12) {
      fov = TvSphereLookMath.zoomFov(fov, LookZoom.IN)
      steps += fov
    }
    assertEquals(SphereLookMath.MIN_FOV, steps[8], 0f)
    assertTrue(steps[7] > SphereLookMath.MIN_FOV)
    assertEquals(SphereLookMath.MIN_FOV, steps.last(), 0f)
    fov = SphereLookMath.DEFAULT_FOV
    repeat(5) { fov = TvSphereLookMath.zoomFov(fov, LookZoom.OUT) }
    assertEquals(SphereLookMath.MAX_FOV, fov, 0f)
  }

  @Test
  fun aHeldArrowTurnsAtTheSpeedOfThePhotoViewer() {
    // remoteTurnSpeed of remote_keys.dart: 40 to 120 degrees per second in half a second, slower zoomed in
    assertEquals(40f, TvSphereLookMath.turnSpeed(0f, 90f), 0.001f)
    assertEquals(80f, TvSphereLookMath.turnSpeed(0.25f, 90f), 0.001f)
    assertEquals(120f, TvSphereLookMath.turnSpeed(0.5f, 90f), 0.001f)
    assertEquals(120f, TvSphereLookMath.turnSpeed(30f, 90f), 0.001f)
    assertEquals(60f, TvSphereLookMath.turnSpeed(0.5f, 45f), 0.001f)
    assertEquals(20f, TvSphereLookMath.turnSpeed(10f, 15f), 0.001f)
    assertEquals(40f * 115f / 90f, TvSphereLookMath.turnSpeed(0f, 115f), 0.001f)

    // Right and up are positive, up and down at three quarters
    val right = TvSphereLookMath.velocity(mapOf(LookDirection.RIGHT to 1f), 90f)
    assertEquals(LookVelocity(120f, 0f), right)
    assertEquals(LookVelocity(-120f, 0f), TvSphereLookMath.velocity(mapOf(LookDirection.LEFT to 1f), 90f))
    assertEquals(LookVelocity(0f, 90f), TvSphereLookMath.velocity(mapOf(LookDirection.UP to 1f), 90f))
    assertEquals(LookVelocity(0f, -90f), TvSphereLookMath.velocity(mapOf(LookDirection.DOWN to 1f), 90f))
    // Two arrows at once: a diagonal, each at its own speed
    assertEquals(
      LookVelocity(40f, 90f),
      TvSphereLookMath.velocity(mapOf(LookDirection.UP to 1f, LookDirection.RIGHT to 0f), 90f),
    )
    // Zoomed in, slower
    assertEquals(LookVelocity(0f, 45f), TvSphereLookMath.velocity(mapOf(LookDirection.UP to 1f), 45f))
  }

  @Test
  fun aHeldUpReachesStraightUpInAboutASecondAndStopsThereWithoutFlipping() {
    assertEquals(90f, fullSphere(), 0f)
    val (top, seconds) = hold(LookDirection.UP, 3f, until = { it.latitude >= 90f })
    assertEquals(90f, top.latitude, 0f)
    // 30 degrees in the first half second of the ramp, then 90 degrees per second: about 1.17 s
    assertTrue("reached the zenith in $seconds s", seconds in 1.1f..1.25f)
    // Held on: it stays straight up, looking the same way, never past the pole
    val (still, _) = hold(LookDirection.UP, 2f, start = top)
    assertEquals(90f, still.latitude, 0f)
    assertEquals(0f, still.longitude, 0f)

    val (bottom, down) = hold(LookDirection.DOWN, 3f, until = { it.latitude <= -90f })
    assertEquals(-90f, bottom.latitude, 0f)
    assertTrue("reached the nadir in $down s", down in 1.1f..1.25f)
    assertEquals(-90f, hold(LookDirection.DOWN, 2f, start = bottom).first.latitude, 0f)
  }

  @Test
  fun aVr180VideoKeepsItsOwnLimit() {
    // The edge of a 16:9 screen reaches the zenith at about 60.6 degrees at the default field of view
    val limit = halfSphere()
    assertEquals(60.6f, limit, 0.1f)
    assertEquals(limit, hold(LookDirection.UP, 3f, maxLatitude = limit).first.latitude, 0f)
    assertEquals(-limit, hold(LookDirection.DOWN, 3f, maxLatitude = limit).first.latitude, 0f)
    // Zoomed in, it goes further, as on the phones
    val zoomed = halfSphere(45f)
    assertTrue(zoomed > limit)
    val start = SphereLook(fov = 45f)
    assertEquals(zoomed, hold(LookDirection.UP, 5f, start = start, maxLatitude = zoomed).first.latitude, 0f)
  }

  @Test
  fun leftAndRightTurnForeverAndTheLongitudeWraps() {
    // 40 degrees in the first half second, then 120 a second: 1180 degrees in 10 s, which is 100 degrees round
    val (look, _) = hold(LookDirection.RIGHT, 10f)
    assertTrue(look.longitude >= -180f && look.longitude < 180f)
    assertEquals(100f, look.longitude, 3f)
    assertEquals(0f, look.latitude, 0f)
    val (left, _) = hold(LookDirection.LEFT, 10f)
    assertEquals(-100f, left.longitude, 3f)
  }

  @Test
  fun aRepeatOfAHeldArrowKeepsItsSpeed() {
    val turn = TvLookTurn()
    turn.press(LookDirection.RIGHT, 0L)
    // Android repeats a held key: the speed still counts from the first press
    turn.press(LookDirection.RIGHT, 400_000_000L)
    assertTrue(turn.isHeld(LookDirection.RIGHT))
    val look = turn.frame(SphereLook(), 500_000_000L, fullSphere())
    // Half a second at the speed of half a second held: 120 degrees per second over the frame
    assertEquals(60f, look.longitude, 0.01f)
  }

  @Test
  fun theLastArrowUpLetsTheViewEaseToAStop() {
    val turn = TvLookTurn()
    var look = SphereLook()
    turn.press(LookDirection.RIGHT, 0L)
    var now = 0L
    while (now < 1_000_000_000L) {
      now += frame
      look = turn.frame(look, now, fullSphere())
    }
    turn.release(LookDirection.RIGHT, now, look.fov)
    assertFalse(turn.isHeld(LookDirection.RIGHT))
    assertTrue(turn.isTurning)
    val released = look.longitude
    var frames = 0
    while (turn.isTurning && frames < 600) {
      now += frame
      look = turn.frame(look, now, fullSphere())
      frames++
    }
    assertFalse("still turning after $frames frames", turn.isTurning)
    // 120 degrees per second with a time constant of 0.3 s, until 3 degrees per second: about 35 degrees more
    assertEquals(35.1f, look.longitude - released, 0.5f)
    assertTrue("eased in $frames frames", frames in 60..90)
  }

  @Test
  fun aPressStopsTheEaseAndCancelStopsEverything() {
    val turn = TvLookTurn()
    var look = SphereLook()
    turn.press(LookDirection.RIGHT, 0L)
    look = turn.frame(look, 1_000_000_000L, fullSphere())
    turn.release(LookDirection.RIGHT, 1_000_000_000L, look.fov)
    // Left at once: the view stops easing to the right and turns left from where it is
    turn.press(LookDirection.LEFT, 1_000_000_000L)
    val next = turn.frame(look, 1_000_000_000L + frame, fullSphere())
    assertTrue(next.longitude < look.longitude)

    turn.cancel()
    assertFalse(turn.isTurning)
    assertFalse(turn.isHeld(LookDirection.LEFT))
    assertEquals(next, turn.frame(next, 2_000_000_000L, fullSphere()))
  }

  @Test
  fun theEaseStopsAtThePoleWithoutBouncing() {
    val velocity = LookVelocity(30f, 90f)
    val step = TvSphereLookMath.inertia(SphereLook(10f, 89f), velocity, 0.1f, 90f)
    assertNotNull(step)
    val (look, after) = step!!
    assertEquals(90f, look.latitude, 0f)
    assertEquals(0f, after.latitude, 0f)
    // Only the longitude goes on
    assertTrue(after.longitude > 0f && after.longitude < 30f)
    assertTrue(look.longitude > 10f)
    // Below the stop speed: done
    assertNull(TvSphereLookMath.inertia(look, LookVelocity(2f, 2f), 0.016f, 90f))
    // Inside the limits it slows down the same way in both directions
    val (free, slower) = TvSphereLookMath.inertia(SphereLook(), LookVelocity(100f, -60f), 0.3f, 90f)!!
    assertEquals(100f * 0.3f * (1f - 0.36788f), free.longitude, 0.05f)
    assertEquals(-60f * 0.3f * (1f - 0.36788f), free.latitude, 0.05f)
    assertEquals(36.788f, slower.longitude, 0.01f)
    assertEquals(-22.073f, slower.latitude, 0.01f)
  }

  @Test
  fun aFrameFromBeforeThePressDoesNotTurn() {
    val turn = TvLookTurn()
    turn.press(LookDirection.UP, 1_000_000_000L)
    // The frame of the vsync before the key event
    assertEquals(SphereLook(), turn.frame(SphereLook(), 990_000_000L, fullSphere()))
  }

  @Test
  fun aKeyThePlayerDoesNothingWithIsLoggedOnce() {
    val log = UnknownKeyLog()
    // The colour keys, the digits, Stop (Media3 takes no Stop key) and such: once each
    assertTrue(log.shouldLog(KeyEvent.KEYCODE_PROG_RED, firstDown = true))
    assertFalse(log.shouldLog(KeyEvent.KEYCODE_PROG_RED, firstDown = true))
    assertFalse(log.shouldLog(KeyEvent.KEYCODE_PROG_RED, firstDown = true))
    assertFalse(log.shouldLog(KeyEvent.KEYCODE_8, firstDown = false))
    assertTrue(log.shouldLog(KeyEvent.KEYCODE_8, firstDown = true))
    assertTrue(log.shouldLog(KeyEvent.KEYCODE_MEDIA_STOP, firstDown = true))
    assertTrue(log.shouldLog(KeyEvent.KEYCODE_INFO, firstDown = true))
    assertFalse(log.shouldLog(KeyEvent.KEYCODE_INFO, firstDown = true))
    // The keys it knows: never
    val known =
      listOf(
        KeyEvent.KEYCODE_DPAD_UP,
        KeyEvent.KEYCODE_DPAD_DOWN,
        KeyEvent.KEYCODE_DPAD_LEFT,
        KeyEvent.KEYCODE_DPAD_RIGHT,
        KeyEvent.KEYCODE_DPAD_CENTER,
        KeyEvent.KEYCODE_ENTER,
        KeyEvent.KEYCODE_CHANNEL_UP,
        KeyEvent.KEYCODE_CHANNEL_DOWN,
        KeyEvent.KEYCODE_PAGE_UP,
        KeyEvent.KEYCODE_BUTTON_L1,
        KeyEvent.KEYCODE_BACK,
        KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
        KeyEvent.KEYCODE_MEDIA_FAST_FORWARD,
        KeyEvent.KEYCODE_VOLUME_UP,
      )
    for (key in known) assertFalse("key $key", log.shouldLog(key, firstDown = true))
    assertEquals(
      "Remote key 183 (KEYCODE_PROG_RED) does nothing in the 360° video player",
      TvSphereLookMath.unknownKeyLine(183, "KEYCODE_PROG_RED"),
    )
  }
}
