package com.shoutsocial.share_handler

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.Executor

/** Immuch360: what Dart hears of the files being read, by the name of its event */
enum class ShareReading(val event: String) {
  /** At least one share is being read: its files are copied into the app */
  READING("reading"),

  /** Nothing is being read any more */
  IDLE("idle"),

  /** A share ended with a file that could not be read */
  UNREADABLE("unreadable"),
}

/** Immuch360: a share once read: [media] null when nothing of it can be used, [unreadable] files that failed */
data class ReadShare<M : Any>(val media: M?, val unreadable: Int = 0)

/**
 * Immuch360: the shares given to the app, read off the main thread. Upstream read them in onNewIntent and in
 * onAttachedToActivity, whole file copy included: the window froze for as long as the copy of a large video took, and
 * the system offered to close the app.
 *
 * Every function is called on the main thread, and every callback runs there, through [main]. [read] alone runs on
 * [background], one share after the other when that executor has one thread, so that they arrive in order. No Android
 * type here: tested on the JVM.
 */
class ShareIntake<S, M : Any>(
  private val background: Executor,
  private val main: Executor,
  private val read: (S) -> ReadShare<M>,
  private val emit: (M) -> Unit,
) {
  private var reading = 0
  private var untoldFailure = false
  private var closed = false

  private var initialMedia: M? = null
  private var initialReading = false
  private var initialAnswered = false
  private val waitingForInitial = mutableListOf<(M?) -> Unit>()

  /** Hears [ShareReading]; told at once of a reading that began, or a failure that came, before it was set */
  var listener: ((ShareReading) -> Unit)? = null
    set(value) {
      field = value
      if (value == null) {
        return
      }
      if (untoldFailure) {
        untoldFailure = false
        value(ShareReading.UNREADABLE)
      }
      if (reading > 0) {
        value(ShareReading.READING)
      }
    }

  /** Reads [share]; [initial] when it started the activity: [initialMedia] gives it then, not [emit] */
  fun take(share: S, initial: Boolean) {
    if (closed) {
      return
    }
    reading++
    if (initial) {
      initialReading = true
    }
    if (reading == 1) {
      listener?.invoke(ShareReading.READING)
    }
    background.execute {
      val result: ReadShare<M> = try {
        read(share)
      } catch (error: Throwable) {
        // An answer in every case: Dart waits for the share that started the app
        ReadShare(null, unreadable = 1)
      }
      main.execute { finish(result, initial) }
    }
  }

  /** The media of the share that started the activity, once read; null when it was started by something else */
  fun initialMedia(answer: (M?) -> Unit) {
    if (initialReading) {
      waitingForInitial += answer
      return
    }
    initialAnswered = true
    answer(initialMedia)
  }

  fun resetInitialMedia() {
    initialMedia = null
  }

  /** The engine goes away: nothing is told any more */
  fun close() {
    closed = true
    listener = null
    waitingForInitial.clear()
  }

  private fun finish(result: ReadShare<M>, initial: Boolean) {
    if (closed) {
      return
    }
    reading--
    // Before the media, so that a waiting state is gone when the page of the share opens
    if (reading == 0) {
      listener?.invoke(ShareReading.IDLE)
    }
    if (result.unreadable > 0) {
      val told = listener
      if (told == null) {
        untoldFailure = true
      } else {
        told(ShareReading.UNREADABLE)
      }
    }
    if (!initial) {
      result.media?.let(emit)
      return
    }
    initialReading = false
    initialMedia = result.media
    if (initialAnswered) {
      // Dart has asked already: an activity attached again to an engine that runs
      result.media?.let(emit)
      return
    }
    if (waitingForInitial.isNotEmpty()) {
      initialAnswered = true
      val waiting = waitingForInitial.toList()
      waitingForInitial.clear()
      waiting.forEach { it(result.media) }
    }
  }
}

/** Immuch360: the folder of the cache that holds the copies of shared files (SharedCopies.receivedFolder in Dart) */
private const val SHARED_COPIES = "shared_to_app"

/**
 * Immuch360: copies what [open] gives into [cache] under [name], in a folder of its own: a file of the same name shared
 * before may still be shown or sent. The app deletes that folder once nothing reads the copy. Throws when it cannot,
 * and leaves no half copy behind.
 */
fun copyShared(cache: File, name: String, open: () -> InputStream?): File {
  val input = open() ?: throw IOException("Nothing to read")
  input.use {
    val folder = File(File(cache, SHARED_COPIES), UUID.randomUUID().toString())
    try {
      folder.mkdirs()
      val target = File(folder, name)
      FileOutputStream(target).use { output -> input.copyTo(output) }
      return target
    } catch (error: Throwable) {
      folder.deleteRecursively()
      throw error
    }
  }
}

/** Immuch360: whether [file] is a copy made by [copyShared] in [cache] */
fun isSharedCopy(cache: File, file: File): Boolean = file.parentFile?.parentFile == File(cache, SHARED_COPIES)

/**
 * Immuch360: the name under which a shared file is copied, from the one its sender gives: only its last part, so that
 * the copy stays in the folder of the copies whatever that app wrote ("../databases/..."). Null when nothing is left.
 */
fun sharedFileName(given: String?): String? =
  given?.substringAfterLast('/')?.takeUnless { it.isBlank() || it == "." || it == ".." }
