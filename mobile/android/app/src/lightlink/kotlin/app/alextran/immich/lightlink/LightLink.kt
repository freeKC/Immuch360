package app.alextran.immich.lightlink

import android.os.Handler
import android.os.Looper
import app.alextran.immich.BuildConfig
import com.vorqalux.sdk.internal.RxNative
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.Executors

// The Kotlin side of the light transfer, in the phone flavour of a build with the switch on (build.gradle,
// IMMUCH360_LIGHT_LINK): VORQALUX's libvorqalux_rx, which the Dart side opens through dart:ffi, loaded here too, and
// com.vorqalux.sdk.internal.RxNative, the one file of VORQALUX's Android tree the app compiles (copied from the pin at
// each build, never edited). Its JNI functions work on the same table of handles as the C functions of the library, so
// a receiver Dart opened takes frames from here by its handle: the path of the camera frames of a later lot, which never
// cross into Dart. Nothing is visible.
//
// The channel immuch360/light_link: abiVersion (loads the library, gives RxNative.nativeAbiVersion), and in debug builds
// submitStates (a folder of PGM states replayed as camera frames, for integration_test/light_link_android_test.dart).

/** See the top of this file */
internal object LightLink {
  private const val CHANNEL = "immuch360/light_link"

  /** The library, loaded once; a failure is kept and answered, never thrown at the app */
  private val loaded: Result<Unit> by lazy { runCatching { System.loadLibrary("vorqalux_rx") } }

  private val worker = Executors.newSingleThreadExecutor { Thread(it, "light link replay") }

  fun register(engine: FlutterEngine) {
    MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
      when (call.method) {
        "abiVersion" -> result.success(if (loaded.isSuccess) RxNative.nativeAbiVersion() else null)
        "submitStates" -> if (BuildConfig.DEBUG) submitStates(call, result) else result.notImplemented()
        else -> result.notImplemented()
      }
    }
  }

  private fun submitStates(call: MethodCall, result: MethodChannel.Result) {
    val handle = call.argument<Number>("handle")?.toLong()
    val folder = call.argument<String>("folder")
    val dropEvery = call.argument<Int>("dropEvery") ?: 0
    val dropOffset = call.argument<Int>("dropOffset") ?: 0
    if (handle == null || folder == null || loaded.isFailure) {
      result.error("light_link", "handle, folder or library missing", null)
      return
    }
    val main = Handler(Looper.getMainLooper())
    worker.execute {
      val answer = runCatching { replay(handle, File(folder), dropEvery, dropOffset) }
      main.post {
        answer.fold({ result.success(it) }, { result.error("light_link", it.message, null) })
      }
    }
  }

  /**
   * Each state of [folder] handed to [handle] as a camera frame, 50 ms apart on the frame clock, but one in [dropEvery]
   * (none when 0), the first left out at [dropOffset], as a camera that misses other states at each lap of the carousel
   */
  private fun replay(handle: Long, folder: File, dropEvery: Int, dropOffset: Int): Map<String, Int> {
    val states = folder.listFiles { file -> file.name.endsWith(".pgm") }?.sortedBy { it.name } ?: emptyList()
    var submitted = 0
    var accepted = 0
    var queueFull = 0
    var dropped = 0
    var plane: ByteBuffer? = null
    states.forEachIndexed { index, file ->
      if (dropEvery > 0 && index % dropEvery == (dropEvery - 1 + dropOffset) % dropEvery) {
        dropped++
        return@forEachIndexed
      }
      val image = Pgm.read(file)
      val buffer = plane?.takeIf { it.capacity() >= image.luma.size } ?: ByteBuffer.allocateDirect(image.luma.size)
      plane = buffer
      buffer.clear()
      buffer.put(image.luma)
      buffer.flip()
      while (true) {
        val status = RxNative.nativeSubmitFrame(
          handle, buffer, image.width, image.height, image.width, index * 50_000_000L, index.toLong(), PRESENT,
        )
        submitted++
        if (status == QUEUE_FULL) {
          queueFull++
          Thread.sleep(5)
          continue
        }
        if (status < 0) {
          throw IllegalStateException("nativeSubmitFrame returned $status: ${RxNative.nativeLastError()}")
        }
        accepted++
        break
      }
    }
    return mapOf("submitted" to submitted, "accepted" to accepted, "queueFull" to queueFull, "dropped" to dropped)
  }

  /** VQRX_FRAME_HAS_TIMESTAMP | VQRX_FRAME_HAS_FRAME_NUMBER of vorqalux.h */
  private const val PRESENT = 3

  /** VQ_E_QUEUE_FULL of vorqalux.h: the frame was dropped and counted, not fatal */
  private const val QUEUE_FULL = -9
}

/** A binary PGM image (P5) of 8 bits, as VORQALUX's send_states example writes its states */
internal class Pgm(val width: Int, val height: Int, val luma: ByteArray) {
  companion object {
    fun read(file: File): Pgm {
      val bytes = file.readBytes()
      val fields = ArrayList<String>(4)
      var position = 0
      while (fields.size < 4) {
        while (position < bytes.size && bytes[position].toInt().toChar().isWhitespace()) position++
        val start = position
        while (position < bytes.size && !bytes[position].toInt().toChar().isWhitespace()) position++
        require(start < position) { "${file.name}: not a binary PGM image" }
        fields.add(String(bytes, start, position - start, Charsets.US_ASCII))
      }
      require(fields[0] == "P5" && fields[3] == "255") { "${file.name}: not an 8 bit binary PGM image" }
      val width = fields[1].toInt()
      val height = fields[2].toInt()
      val start = position + 1
      require(bytes.size - start >= width * height) { "${file.name}: image shorter than ${width}x$height" }
      return Pgm(width, height, bytes.copyOfRange(start, start + width * height))
    }
  }
}
