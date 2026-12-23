package app.alextran.immich.splatviewer

import java.util.Locale

/**
 * The rules of the splat viewer's activity, pure so that they are tested on the JVM (SplatViewerRulesTest):
 * which URLs load in it, and which Android System WebView can show the page.
 */
object SplatViewerRules {
  /**
   * The oldest Android System WebView that shows the page: WebAssembly SIMD came with Chromium 91, and Spark needs it.
   * The page checks again (WebGL 2 and SIMD) and says so.
   */
  const val MIN_WEBVIEW_MAJOR = 91

  /**
   * The oldest Android System WebView that shows the page of a sending by light: its Content-Security-Policy keyword
   * 'wasm-unsafe-eval', without which VORQALUX's web sender cannot compile its WebAssembly, came with Chromium 97. The
   * splat viewer keeps its own floor.
   */
  const val MIN_WEBVIEW_MAJOR_LIGHT = 97

  /** The folder of the session [pageUrl] is in: the page and everything it loads are under it */
  fun prefixOf(pageUrl: String): String {
    val query = pageUrl.indexOfAny(charArrayOf('?', '#')).let { if (it < 0) pageUrl.length else it }
    val path = pageUrl.substring(0, query)
    return path.substring(0, path.lastIndexOf('/') + 1)
  }

  /** Whether [url] may load in the viewer of [prefix]: the session's own files, no dot segment climbing out */
  fun allows(prefix: String, url: String): Boolean {
    if (!url.startsWith(prefix) || !prefix.startsWith("http://127.0.0.1:")) return false
    val rest = url.substring(prefix.length)
    return !Regex("(^|/)(\\.|%2e){1,2}(/|\\?|#|$)", RegexOption.IGNORE_CASE).containsMatchIn(rest)
  }

  /** The major version of a WebView version name ("133.0.6943.137"), 0 when it cannot be read */
  fun majorOf(versionName: String?): Int = versionName?.substringBefore('.')?.trim()?.toIntOrNull() ?: 0

  /** Whether a WebView of [major] can show the page */
  fun canShow(major: Int): Boolean = major >= MIN_WEBVIEW_MAJOR

  /** Whether a WebView of [major] can show the page of [purpose]: "light" for a sending by light, else the splat viewer */
  fun canShow(major: Int, purpose: String): Boolean =
    if (purpose == PURPOSE_LIGHT) major >= MIN_WEBVIEW_MAJOR_LIGHT else canShow(major)

  /** The purpose of a sending by light */
  const val PURPOSE_LIGHT = "light"

  /**
   * What the page of [purpose] runs when its web content asks for a file chooser, or null to leave the chooser to the
   * WebView. The page of a sending by light: VORQALUX's element shows "Choose another file" whatever no-picker says, but
   * on a phone the file is chosen in the app, whose limit, sheet and estimate apply to it; the chooser is answered with
   * nothing and the page's bar says so (light.js, window.immuchChooserRefused, plan of 20 December 2026, M8)
   */
  fun chooserRefusedScript(purpose: String): String? =
    if (purpose == PURPOSE_LIGHT) "window.immuchChooserRefused && window.immuchChooserRefused()" else null

  /** One mode of a display (Display.Mode): its id, its size in pixels, its refresh rate */
  data class DisplayModeFacts(val id: Int, val width: Int, val height: Int, val hz: Float)

  /**
   * What a display says, in one line for the log of a sending by light on a TV (lot VQ-TV-SEND): the mode it runs, then
   * the modes it offers, the largest size first, each size with its rates from the highest
   */
  fun describeModes(current: DisplayModeFacts?, modes: List<DisplayModeFacts>): String {
    fun hz(rate: Float) = String.format(Locale.ROOT, "%.1f", rate)
    val now = current?.let { "mode ${it.width}x${it.height} at ${hz(it.hz)} Hz (id ${it.id})" } ?: "mode unknown"
    val sizes =
      modes
        .groupBy { it.width to it.height }
        .entries
        .sortedByDescending { (size, _) -> size.first.toLong() * size.second }
        .joinToString(", ") { (size, same) ->
          val rates = same.map { it.hz }.distinct().sortedDescending().joinToString(", ") { hz(it) }
          "${size.first}x${size.second} at $rates Hz"
        }
    return "$now; offers ${sizes.ifEmpty { "nothing" }}"
  }
}
