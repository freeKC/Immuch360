package app.alextran.immich.sharehandler

import com.shoutsocial.share_handler.ReadShare
import com.shoutsocial.share_handler.ShareIntake
import com.shoutsocial.share_handler.ShareReading
import com.shoutsocial.share_handler.copyShared
import com.shoutsocial.share_handler.isSharedCopy
import com.shoutsocial.share_handler.sharedFileName
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * The files shared to the app (packages/share_handler_android): read off the main thread, their result back on it, and
 * an answer in every case. The thread of each test plays the main thread: what is posted to it runs in [runMain].
 */
class ShareIntakeTest {
  @get:Rule
  val folder = TemporaryFolder()

  private val copies = Executors.newSingleThreadExecutor()
  private val posted = LinkedBlockingQueue<Runnable>()

  /** What Dart hears, in order */
  private val heard = mutableListOf<String>()

  @After
  fun stop() {
    copies.shutdownNow()
  }

  private fun intake(read: (String) -> ReadShare<String>) =
    ShareIntake(background = copies, main = posted::add, read = read, emit = { heard += "media $it" })

  private fun <S, M : Any> ShareIntake<S, M>.told() = apply { listener = { heard += it.event } }

  /** Runs the next [count] tasks posted to the main thread, waiting for them */
  private fun runMain(count: Int = 1) =
    repeat(count) { checkNotNull(posted.poll(5, TimeUnit.SECONDS)) { "nothing came back to the main thread" }.run() }

  @Test
  fun `a share is read off the calling thread, which goes on meanwhile, and its media comes back on it`() {
    val release = CountDownLatch(1)
    var readOn: Thread? = null
    val intake = intake { share ->
      readOn = Thread.currentThread()
      assertTrue(release.await(5, TimeUnit.SECONDS))
      ReadShare(share)
    }.told()

    // Read on this thread, the share would wait here for the release that comes after
    intake.take("video", initial = false)
    assertEquals(listOf("reading"), heard)
    release.countDown()
    runMain()

    assertNotEquals(Thread.currentThread(), readOn)
    assertEquals(listOf("reading", "idle", "media video"), heard)
  }

  @Test
  fun `a share that cannot be read is told, and nothing hangs`() {
    val intake = intake { throw SecurityException("no access") }.told()

    intake.take("video", initial = false)
    runMain()

    assertEquals(listOf("reading", "idle", "unreadable"), heard)
  }

  @Test
  fun `the files that could be read come with the word of those that could not`() {
    val intake = intake { ReadShare(it, unreadable = 1) }.told()

    intake.take("two of three", initial = false)
    runMain()

    assertEquals(listOf("reading", "idle", "unreadable", "media two of three"), heard)
  }

  @Test
  fun `the share that started the app answers Dart once it is read, and comes once`() {
    val release = CountDownLatch(1)
    val intake = intake {
      assertTrue(release.await(5, TimeUnit.SECONDS))
      ReadShare(it)
    }
    val answers = mutableListOf<String?>()

    intake.take("video", initial = true)
    intake.initialMedia(answers::add)
    assertTrue("answered before the end of the copy", answers.isEmpty())
    release.countDown()
    runMain()

    assertEquals(listOf<String?>("video"), answers)
    assertTrue(heard.isEmpty())
    intake.initialMedia(answers::add)
    assertEquals(listOf<String?>("video", "video"), answers)
    intake.resetInitialMedia()
    intake.initialMedia(answers::add)
    assertEquals(listOf("video", "video", null), answers)
  }

  @Test
  fun `the share that started the app and cannot be read answers Dart too`() {
    val intake = intake { throw OutOfMemoryError() }
    val answers = mutableListOf<String?>()

    intake.take("video", initial = true)
    intake.initialMedia(answers::add)
    runMain()

    assertEquals(listOf<String?>(null), answers)
    // Dart listens after the failure: it hears of it, once
    intake.told()
    intake.told()
    assertEquals(listOf("unreadable"), heard)
  }

  @Test
  fun `an app started by something else than a share answers at once`() {
    val answers = mutableListOf<String?>()
    intake { ReadShare(it) }.initialMedia(answers::add)
    assertEquals(listOf<String?>(null), answers)
  }

  @Test
  fun `a listener that comes during a copy is told of it`() {
    val release = CountDownLatch(1)
    val intake = intake {
      assertTrue(release.await(5, TimeUnit.SECONDS))
      ReadShare(it)
    }

    intake.take("video", initial = false)
    intake.told()
    release.countDown()
    runMain()

    assertEquals(listOf("reading", "idle", "media video"), heard)
  }

  @Test
  fun `two shares come in their order, one waiting state for both`() {
    val intake = intake { ReadShare(it) }.told()

    intake.take("first", initial = false)
    intake.take("second", initial = false)
    runMain(2)

    assertEquals(listOf("reading", "media first", "idle", "media second"), heard)
  }

  @Test
  fun `nothing is told once the engine is gone`() {
    val intake = intake { ReadShare(it) }.told()

    intake.take("video", initial = false)
    intake.close()
    runMain()

    assertEquals(listOf("reading"), heard)
  }

  @Test
  fun `a copy holds the whole content, in a folder of its own`() {
    val content = ByteArray(300_000) { it.toByte() }

    val first = copyShared(folder.root, "video.mp4") { ByteArrayInputStream(content) }
    val second = copyShared(folder.root, "video.mp4") { ByteArrayInputStream(ByteArray(1)) }

    assertEquals(listOf("video.mp4", "video.mp4"), listOf(first.name, second.name))
    // Where SharedCopies (Dart) deletes it: <cache>/shared_to_app/<a folder>/<name>
    assertEquals(File(folder.root, "shared_to_app"), first.parentFile?.parentFile)
    assertArrayEquals(content, first.readBytes())
    assertEquals(1L, second.length())
    assertTrue(isSharedCopy(folder.root, first))
    assertFalse(isSharedCopy(folder.root, File(folder.root, "video.mp4")))
  }

  @Test
  fun `a copy that fails says so and leaves no half file`() {
    val broken = object : InputStream() {
      private var left = 10_000

      override fun read(): Int = if (left-- > 0) 1 else throw IOException("the card was removed")
    }

    assertThrows(IOException::class.java) { copyShared(folder.root, "video.mp4") { broken } }
    assertThrows(IOException::class.java) { copyShared(folder.root, "video.mp4") { null } }
    assertEquals(0, File(folder.root, "shared_to_app").listFiles()?.size)
  }

  @Test
  fun `the name a sender gives never leads out of the folder of the copies`() {
    assertEquals("photo.jpg", sharedFileName("photo.jpg"))
    assertEquals("immich.sqlite", sharedFileName("../app_flutter/immich.sqlite"))
    assertEquals("a b..c.mp4", sharedFileName("/sdcard/a b..c.mp4"))
    listOf(null, "", " ", ".", "..", "../", "a/..").forEach { assertNull(it, sharedFileName(it)) }
  }
}
