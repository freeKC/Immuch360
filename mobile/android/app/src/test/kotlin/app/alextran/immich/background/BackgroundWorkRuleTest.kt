package app.alextran.immich.background

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which devices the system may start the background work of the app on */
class BackgroundWorkRuleTest {
  @Test
  fun `a television with backup off does no background work`() {
    assertFalse(mayWorkInBackground(television = true, turnedOff = true))
  }

  @Test
  fun `a television with backup on, or not yet known, works as a phone`() {
    assertTrue(mayWorkInBackground(television = true, turnedOff = false))
  }

  @Test
  fun `a phone always does, whatever was asked before`() {
    assertTrue(mayWorkInBackground(television = false, turnedOff = false))
    assertTrue(mayWorkInBackground(television = false, turnedOff = true))
  }
}
