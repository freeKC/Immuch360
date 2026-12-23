package app.alextran.immich.splatviewer

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The rules of the splat viewer's activity: the URLs it loads, the WebView it needs (lot SV6) */
class SplatViewerRulesTest {
  private val page = "http://127.0.0.1:43123/abcdef0123456789abcdef0123456789/00112233445566778899aabbccddeeff/index.html"

  @Test
  fun `the viewer keeps to the folder of its session`() {
    val prefix = SplatViewerRules.prefixOf(page)
    assertEquals("http://127.0.0.1:43123/abcdef0123456789abcdef0123456789/00112233445566778899aabbccddeeff/", prefix)
    assertEquals(prefix, SplatViewerRules.prefixOf("$page?x=1#y"))
    assertTrue(SplatViewerRules.allows(prefix, page))
    assertTrue(SplatViewerRules.allows(prefix, "${prefix}viewer.js"))
    assertFalse(SplatViewerRules.allows(prefix, "https://example.com/"))
    assertFalse(SplatViewerRules.allows(prefix, "http://127.0.0.1:43123/abcdef0123456789abcdef0123456789/other/index.html"))
    assertFalse(SplatViewerRules.allows(prefix, "${prefix}../other/index.html"))
    assertFalse(SplatViewerRules.allows(prefix, "${prefix}%2e%2e/other/index.html"))
    assertFalse(SplatViewerRules.allows("http://example.com/a/", "http://example.com/a/index.html"))
  }

  @Test
  fun `Android System WebView 91 or later shows the page`() {
    assertEquals(133, SplatViewerRules.majorOf("133.0.6943.137"))
    assertEquals(0, SplatViewerRules.majorOf(null))
    assertEquals(0, SplatViewerRules.majorOf("beta"))
    assertFalse(SplatViewerRules.canShow(90))
    assertTrue(SplatViewerRules.canShow(91))
    assertFalse(SplatViewerRules.canShow(0))
  }

  @Test
  fun `the page of a sending by light needs Android System WebView 97, the splat viewer keeps 91`() {
    assertFalse(SplatViewerRules.canShow(96, SplatViewerRules.PURPOSE_LIGHT))
    assertTrue(SplatViewerRules.canShow(97, SplatViewerRules.PURPOSE_LIGHT))
    assertFalse(SplatViewerRules.canShow(0, SplatViewerRules.PURPOSE_LIGHT))
    assertTrue(SplatViewerRules.canShow(91, "splat"))
    assertTrue(SplatViewerRules.canShow(96, ""))
    assertFalse(SplatViewerRules.canShow(90, "splat"))
  }

  @Test
  fun `the light page answers "Choose another file" with nothing and says so, the splat viewer keeps the WebView's answer`() {
    assertEquals(
      "window.immuchChooserRefused && window.immuchChooserRefused()",
      SplatViewerRules.chooserRefusedScript(SplatViewerRules.PURPOSE_LIGHT),
    )
    assertEquals(null, SplatViewerRules.chooserRefusedScript(""))
    assertEquals(null, SplatViewerRules.chooserRefusedScript("splat"))
  }

  @Test
  fun `a TV's display, for the log of a sending by light, the mode it runs, then the modes it offers by size`() {
    val modes =
      listOf(
        SplatViewerRules.DisplayModeFacts(1, 1920, 1080, 60f),
        SplatViewerRules.DisplayModeFacts(2, 3840, 2160, 50f),
        SplatViewerRules.DisplayModeFacts(3, 3840, 2160, 60f),
        SplatViewerRules.DisplayModeFacts(4, 1920, 1080, 50f),
        SplatViewerRules.DisplayModeFacts(5, 3840, 2160, 23.976f),
      )
    assertEquals(
      "mode 3840x2160 at 50.0 Hz (id 2); offers 3840x2160 at 60.0, 50.0, 24.0 Hz, 1920x1080 at 60.0, 50.0 Hz",
      SplatViewerRules.describeModes(modes[1], modes),
    )
    assertEquals("mode unknown; offers nothing", SplatViewerRules.describeModes(null, emptyList()))
    assertEquals(
      "mode 1920x1080 at 59.9 Hz (id 7); offers 1920x1080 at 59.9 Hz",
      SplatViewerRules.describeModes(
        SplatViewerRules.DisplayModeFacts(7, 1920, 1080, 59.94f),
        listOf(SplatViewerRules.DisplayModeFacts(7, 1920, 1080, 59.94f)),
      ),
    )
  }
}
