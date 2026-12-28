package app.alextran.immich.viewintent

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.w3c.dom.Element

/**
 * The VIEW filters of the main activity, those of the main manifest and of the phone flavour together (Open with): the
 * app is offered for every photo and video of the list, handed over by a file path or a content link, with its type
 * or without one, and for nothing else. The filters are read from the manifests and matched as Android matches them
 * (IntentFilter.matchData, PatternMatcher's simple glob, pathSuffix from Android 12), before and after Android 12.
 */
class OpenWithManifestTest {
  companion object {
    /** The videos and photos the app offers to open, as OpenWithMedia lists them */
    val VIDEOS =
      listOf("mp4", "m4v", "mov", "3gp", "mkv", "webm", "avi", "ts", "mts", "m2ts", "mpg", "mpeg", "insv", "osv", "360")
    val PHOTOS =
      listOf("jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "heif", "avif", "tif", "tiff", "dng", "insp", "36p")

    private const val ANDROID = "http://schemas.android.com/apk/res/android"
    private const val VIEW = "android.intent.action.VIEW"
    private const val DEFAULT = "android.intent.category.DEFAULT"
    private const val BROWSABLE = "android.intent.category.BROWSABLE"

    /** Android 11 (the TV boxes of 2020 to 2023), which has no pathSuffix, and Android 16 */
    private val APIS = listOf(30, 36)
  }

  private data class Filter(
    val line: String,
    val actions: Set<String>,
    val categories: Set<String>,
    val schemes: Set<String>,
    val hosts: Set<String>,
    val patterns: List<String>,
    val suffixes: List<String>,
    val types: Set<String>,
  ) {
    /** The paths Android reads on [api]: pathSuffix is known from Android 12 (API 31) only, ignored before */
    fun paths(api: Int): List<(String) -> Boolean> =
      patterns.map { pattern -> { path: String -> simpleGlob(pattern, path) } } +
        if (api >= 31) suffixes.map { suffix -> { path: String -> path.endsWith(suffix) } } else emptyList()
  }

  private fun manifest(name: String): File {
    // Gradle runs the unit tests in mobile/android/app
    val candidates = listOf(File(name), File("app", name), File("android/app", name), File("mobile/android/app", name))
    return candidates.firstOrNull { it.isFile } ?: run {
      fail("no $name (from ${File(".").absolutePath})")
      throw IllegalStateException()
    }
  }

  private fun Element.children(tag: String): List<Element> {
    val nodes = getElementsByTagName(tag)
    return (0 until nodes.length).map { nodes.item(it) as Element }.filter { it.parentNode == this }
  }

  /** The intent filters of the main activity in the manifest [name], with their data merged as Android merges them */
  private fun filtersOf(name: String): List<Filter> {
    val factory = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
    val document = factory.newDocumentBuilder().parse(manifest(name))
    val activities = document.getElementsByTagName("activity")
    val main = (0 until activities.length).map { activities.item(it) as Element }
      .filter { it.getAttributeNS(ANDROID, "name") == ".MainActivity" }
    return main.flatMap { it.children("intent-filter") }.mapIndexed { index, filter ->
      val data = filter.children("data")
      fun attributes(attribute: String) = data.map { it.getAttributeNS(ANDROID, attribute) }.filter { it.isNotEmpty() }
      Filter(
        line = "$name, filter ${index + 1}",
        actions = filter.children("action").map { it.getAttributeNS(ANDROID, "name") }.toSet(),
        categories = filter.children("category").map { it.getAttributeNS(ANDROID, "name") }.toSet(),
        schemes = attributes("scheme").map { it.lowercase() }.toSet(),
        hosts = attributes("host").toSet(),
        // aapt reads a doubled backslash of the XML as one
        patterns = attributes("pathPattern").map { it.replace("\\\\", "\\") },
        suffixes = attributes("pathSuffix"),
        types = attributes("mimeType").toSet(),
      )
    }
  }

  private val filters by lazy { filtersOf("src/main/AndroidManifest.xml") + filtersOf("src/phone/AndroidManifest.xml") }

  /** IntentFilter.findMimeType */
  private fun typeMatches(filterType: String, type: String): Boolean =
    filterType == type ||
      type == "*/*" ||
      (filterType.endsWith("/*") && filterType.substringBefore('/') == type.substringBefore('/'))

  /** IntentFilter.match for a VIEW intent with the DEFAULT category, as startActivity adds it */
  private fun Filter.takes(uri: String, type: String?, api: Int): Boolean {
    if (VIEW !in actions || DEFAULT !in categories) return false
    val scheme = uri.substringBefore(':').lowercase()
    val rest = uri.substringAfter("://", "")
    val host = rest.substringBefore('/')
    // A path is decoded by Uri.getPath: the test URIs are written as decoded already
    val path = "/" + rest.substringAfter('/', "")
    if (schemes.isNotEmpty()) {
      if (scheme !in schemes) return false
      if (hosts.isNotEmpty()) {
        if (hosts.none { it == "*" || it.equals(host, ignoreCase = true) }) return false
        val paths = paths(api)
        if (paths.isNotEmpty() && paths.none { it(path) }) return false
      }
    } else if (scheme != "content" && scheme != "file") {
      return false
    }
    return if (types.isEmpty()) type == null else type != null && types.any { typeMatches(it, type) }
  }

  private fun takenBy(uri: String, type: String?, api: Int) = filters.filter { it.takes(uri, type, api) }

  private fun assertOffered(uri: String, type: String?) {
    for (api in APIS) {
      assertTrue("$uri ($type) on API $api", takenBy(uri, type, api).isNotEmpty())
    }
  }

  private fun assertNotOffered(uri: String, type: String?) {
    for (api in APIS) {
      val taking = takenBy(uri, type, api)
      assertTrue("$uri ($type) on API $api is taken by ${taking.map { it.line }}", taking.isEmpty())
    }
  }

  @Test
  fun everyPhotoAndVideoIsOfferedByItsPathWithoutAType() {
    for (extension in VIDEOS + PHOTOS) {
      for (case in setOf(extension, extension.uppercase())) {
        // Up to 7 dots before the one of the extension, in the folders or the name
        for (dots in 0..7) {
          val folder = (0 until dots).joinToString("") { "part$it." }
          assertOffered("file:///storage/1234-ABCD/${folder}x/name.$case", null)
          assertOffered("file:///storage/1234-ABCD/${folder}x/name.$case", "application/octet-stream")
          assertOffered("content://com.example.files/root/${folder}x/name.$case", null)
          assertOffered("content://com.example.files/root/${folder}x/name.$case", "application/octet-stream")
        }
      }
    }
  }

  @Test
  fun aPathWithSpacesAndOtherLettersIsOffered() {
    assertOffered("file:///storage/emulated/0/Vidéos/Été 2024.12.25/Ça tourne à Noël.v2.MKV", null)
    assertOffered("file:///storage/emulated/0/Movies/VID_20240101_120000_00_001.insv", null)
  }

  @Test
  fun aPhotoOrAVideoWithItsTypeIsOfferedByItsPathAndByItsLink() {
    val types =
      listOf("video/mp4", "video/x-matroska", "video/quicktime", "image/jpeg", "image/heic", "image/*", "video/*")
    for (type in types) {
      assertOffered("file:///storage/emulated/0/Movies/name.bin", type)
      assertOffered("content://media/external/video/media/42", type)
      assertOffered("content://com.example.files/root/42", type)
    }
  }

  @Test
  fun nothingElseIsOffered() {
    val names =
      listOf("song.mp3", "song.MP3", "doc.pdf", "archive.zip", "notes.txt", "old.wmv", "app.apk", "x.mp4.part")
    for (name in names) {
      assertNotOffered("file:///storage/emulated/0/Download/$name", null)
      assertNotOffered("file:///storage/emulated/0/Download/$name", "application/octet-stream")
      assertNotOffered("content://com.example.files/root/$name", null)
      assertNotOffered("content://com.example.files/root/$name", "application/octet-stream")
    }
    // A folder, a file inside a folder named like a video
    assertNotOffered("file:///storage/emulated/0/Movies/", null)
    assertNotOffered("file:///storage/emulated/0/clip.mp4/README", null)
    // Sounds and documents with their own types, by path or by link
    val others =
      listOf("audio/mpeg", "audio/*", "application/pdf", "application/zip", "text/plain") +
        "vnd.android.document/directory"
    for (type in others) {
      assertNotOffered("file:///storage/emulated/0/Download/x.mp4", type)
      assertNotOffered("content://com.example.files/root/x.mp4", type)
    }
    // Neither another scheme
    assertNotOffered("https://example.com/clip.mp4", "video/mp4")
    assertNotOffered("https://example.com/clip.mp4", null)
  }

  @Test
  fun noFilterOfTheActivityIsWiderThanPhotosAndVideos() {
    val known = (VIDEOS + PHOTOS).flatMap { listOf(".$it", ".${it.uppercase()}") }.toSet()
    val files =
      filters.filter { VIEW in it.actions && (it.schemes.isEmpty() || "file" in it.schemes || "content" in it.schemes) }
    for (filter in files) {
      assertTrue("${filter.line}: DEFAULT and BROWSABLE", filter.categories.containsAll(listOf(DEFAULT, BROWSABLE)))
      val byPath = filter.types.isEmpty() || filter.types == setOf("application/octet-stream")
      if (!byPath) {
        // By type: photos and videos, or the settings file of the restore page (lot VQ1), by its content link only
        val settings = filter.types == setOf("application/json") && filter.schemes == setOf("content")
        val media = filter.types.all { it == "image/*" || it == "video/*" }
        assertTrue("${filter.line}: types ${filter.types}", settings || media)
        continue
      }
      assertEquals("${filter.line}: host", setOf("*"), filter.hosts)
      for (api in APIS) {
        assertFalse("${filter.line}: no path on API $api would take every file", filter.paths(api).isEmpty())
      }
      for (pattern in filter.patterns) {
        assertTrue("${filter.line}: $pattern", known.any { pattern.endsWith("\\$it") })
      }
      for (suffix in filter.suffixes) {
        assertTrue("${filter.line}: $suffix", suffix in known)
      }
    }
  }

  @Test
  fun bothPathFiltersNameEveryExtensionOfTheList() {
    val pathFilters = filters.filter { it.hosts == setOf("*") }
    assertEquals(2, pathFilters.size)
    val expected = (VIDEOS + PHOTOS).flatMap { setOf(".$it", ".${it.uppercase()}") }.toSet()
    for (filter in pathFilters) {
      assertEquals(filter.line, expected, filter.suffixes.toSet())
      assertEquals(filter.line, expected, filter.patterns.map { "." + it.substringAfterLast("\\.") }.toSet())
    }
  }

  @Test
  fun theHeadsetBuildKeepsItsFilters() {
    // The quest flavour adds no filter: the Horizon Store build offers the content links with a type only
    assertTrue(filtersOf("src/quest/AndroidManifest.xml").isEmpty())
  }

  @Test
  fun theGlobMatchesAsAndroidDoes() {
    assertTrue(simpleGlob(".*\\.mkv", "/a/b.mkv"))
    // Its .* stops at the first dot: one more dot needs one more .*\.
    assertFalse(simpleGlob(".*\\.mkv", "/a.b/c.mkv"))
    assertTrue(simpleGlob(".*\\..*\\.mkv", "/a.b/c.mkv"))
    assertFalse(simpleGlob(".*\\.mkv", "/a/b.mkv2"))
    assertFalse(simpleGlob(".*\\.mkv", "/a/b.MKV"))
  }
}

/** PatternMatcher.matchPattern for PATTERN_SIMPLE_GLOB, as in the Android sources */
internal fun simpleGlob(pattern: String, match: String): Boolean {
  val np = pattern.length
  val nm = match.length
  if (np <= 0) return nm <= 0
  var ip = 0
  var im = 0
  var nextChar = pattern[0]
  while (ip < np && im < nm) {
    var c = nextChar
    ip++
    nextChar = if (ip < np) pattern[ip] else 0.toChar()
    val escaped = c == '\\'
    if (escaped) {
      c = nextChar
      ip++
      nextChar = if (ip < np) pattern[ip] else 0.toChar()
    }
    if (nextChar == '*') {
      if (!escaped && c == '.') {
        if (ip >= np - 1) return true
        ip++
        nextChar = pattern[ip]
        if (nextChar == '\\') {
          ip++
          nextChar = if (ip < np) pattern[ip] else 0.toChar()
        }
        do {
          if (match[im] == nextChar) break
          im++
        } while (im < nm)
        if (im == nm) return false
        ip++
        nextChar = if (ip < np) pattern[ip] else 0.toChar()
        im++
      } else {
        do {
          if (match[im] != c) break
          im++
        } while (im < nm)
        ip++
        nextChar = if (ip < np) pattern[ip] else 0.toChar()
      }
    } else {
      if (c != '.' && match[im] != c) return false
      im++
    }
  }
  if (ip >= np && im >= nm) return true
  return ip == np - 2 && pattern[ip] == '.' && pattern[ip + 1] == '*'
}
