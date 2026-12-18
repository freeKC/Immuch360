package app.alextran.immich.images

import android.content.Context
import android.graphics.ImageDecoder
import android.os.Build
import android.os.CancellationSignal
import android.os.OperationCanceledException
import android.util.Log
import android.util.Size
import androidx.exifinterface.media.ExifInterface
import app.alextran.immich.INITIAL_BUFFER_SIZE
import app.alextran.immich.NativeBuffer
import app.alextran.immich.NativeByteBuffer
import app.alextran.immich.NativeImage
import app.alextran.immich.core.HttpClientManager
import kotlinx.coroutines.*
import okhttp3.Cache
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import org.chromium.net.CronetException
import org.chromium.net.UrlRequest
import org.chromium.net.UrlResponseInfo
import java.io.EOFException
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

private const val MAX_PREALLOC_BYTES = 128 * 1024 * 1024

private class RemoteRequest(val cancellationSignal: CancellationSignal)

// The full mimeTypes.raw set the server can serve (short + vendor forms).
private val RAW_MIME_TYPES = setOf(
  "image/3fr", "image/ari", "image/arw",
  "image/cap", "image/cin", "image/cr2",
  "image/cr3", "image/crw", "image/dcr",
  "image/dng", "image/erf", "image/fff",
  "image/iiq", "image/k25", "image/kdc",
  "image/mrw", "image/nef", "image/nrw",
  "image/orf", "image/ori", "image/pef",
  "image/psd", "image/raf", "image/raw",
  "image/rw2", "image/rwl", "image/sr2",
  "image/srf", "image/srw", "image/vnd.adobe.photoshop",
  "image/x-adobe-dng", "image/x-arriflex-ari", "image/x-canon-cr2",
  "image/x-canon-cr3", "image/x-canon-crw", "image/x-epson-erf",
  "image/x-fuji-raf", "image/x-hasselblad-3fr", "image/x-hasselblad-fff",
  "image/x-kodak-dcr", "image/x-kodak-k25", "image/x-kodak-kdc",
  "image/x-leica-rwl", "image/x-minolta-mrw", "image/x-nikon-nef",
  "image/x-nikon-nrw", "image/x-olympus-orf", "image/x-olympus-ori",
  "image/x-panasonic-raw", "image/x-panasonic-rw2", "image/x-pentax-pef",
  "image/x-phantom-cin", "image/x-phaseone-cap", "image/x-phaseone-iiq",
  "image/x-samsung-srw", "image/x-sigma-x3f", "image/x-sony-arw",
  "image/x-sony-sr2", "image/x-sony-srf", "image/x3f",
)

private fun mimeType(contentType: String?) = contentType?.substringBefore(';')?.trim()?.lowercase()

private fun isRawMime(contentType: String?) = mimeType(contentType) in RAW_MIME_TYPES

class RemoteImagesImpl(context: Context) : RemoteImageApi {
  private val requestMap = ConcurrentHashMap<Long, RemoteRequest>()

  // For the memory of the device in the logs of a failed decode
  private val context: Context = context.applicationContext

  init {
    ImageFetcherManager.initialize(context)
  }

  companion object {
    private const val TAG = "RemoteImages"

    val CANCELLED = Result.success<Map<String, Long>?>(null)

    // Shared, process-lifetime pool: RemoteImagesImpl is re-created per FlutterEngine, so a
    // per-instance pool would leak threads across engine restarts.
    private val decodeExecutor = Executors.newFixedThreadPool(2)

    /**
     * Whether a photo of the server is decoded here rather than handed to Flutter encoded: when the caller wants
     * pixels ([preferEncoded] false), from Android 9 ([sdk], the API level), where ImageDecoder and decodeBitmapSized
     * are, as for NativeImageDecodeImpl. Upstream decodes here from Android 10: since Dart keeps a HEIF or raw
     * original away from the engine (crash M1 of the Meta Quest store), Android 9 would stay on its preview.
     */
    fun decodesHere(preferEncoded: Boolean, sdk: Int): Boolean = !preferEncoded && sdk >= Build.VERSION_CODES.P

    /**
     * A JPEG XL the core did not decode, of [length] bytes: UNDECODABLE_IMAGE like the other photos not decoded here,
     * so that Dart keeps the preview and remembers the photo for the session (UndecodablePhotos)
     */
    fun undecodableJpegXl(length: Int, contentType: String?): FlutterError =
      FlutterError(UNDECODABLE_IMAGE, "JPEG XL not decoded by the core, $length bytes, ${contentType ?: "no type"}", null)
  }

  override fun requestImage(
    url: String,
    requestId: Long,
    preferEncoded: Boolean,
    width: Long?,
    height: Long?,
    callback: (Result<Map<String, Long>?>) -> Unit
  ) {
    val signal = CancellationSignal()
    requestMap[requestId] = RemoteRequest(signal)

    ImageFetcherManager.fetch(
      url,
      signal,
      onSuccess = { buffer, contentType ->
        if (signal.isCanceled) {
          requestMap.remove(requestId)
          buffer.free()
          return@fetch callback(CANCELLED)
        }

        // Neither Android nor Flutter can decode JPEG XL, so this applies to encoded requests too. Immuch360: by its
        // type or by its first bytes (a server or a proxy that sends another type), through JpegXlDecode, which
        // retries at half the size when the core gives nothing.
        if (mimeType(contentType) == "image/jxl" || JpegXlDecode.isJpegXl(buffer.pointer, buffer.offset)) {
          decodeExecutor.execute {
            // The fetch is done, so cancelling now stops the decode instead.
            val cancelled = ByteBuffer.allocateDirect(1)
            signal.setOnCancelListener { NativeImage.cancel(cancelled) }
            val pixels = if (signal.isCanceled) null else JpegXlDecode.decode(
              buffer.pointer,
              buffer.offset,
              width?.toInt() ?: 0,
              height?.toInt() ?: 0,
              MAX_PIXEL_SIZE,
              cancelled,
            )
            val length = buffer.offset
            buffer.free()
            requestMap.remove(requestId)
            callback(
              when {
                pixels != null -> Result.success(pixels.toMap())
                signal.isCanceled -> CANCELLED
                else -> {
                  Log.w(TAG, "JPEG XL not decoded by the core, $length bytes, ${contentType ?: "no type"}")
                  Result.failure(undecodableJpegXl(length, contentType))
                }
              }
            )
          }
          return@fetch
        }

        // Decode natively when the caller wants pixels: Flutter's fallback decoder copies
        // 10-bit bitmaps (RGBA_1010102) as if they were rgba8888, garbling colors. Decode on a
        // dedicated pool: the fetch callback threads are shared with video streaming. An
        // OutOfMemoryError gets one retry at half the size. When the decode fails, Flutter gets
        // the encoded bytes only in a format its engine decodes with a codec of its own: any other
        // goes to Android's ImageDecoder at its full size inside the engine, which aborts the app on
        // an OutOfMemoryError (crash M1 of the Meta Quest store), so it fails here instead.
        if (decodesHere(preferEncoded, Build.VERSION.SDK_INT)) {
          decodeExecutor.execute {
            val header = IntArray(2)
            var failure: Throwable? = null
            val res = if (signal.isCanceled) null else try {
              decodeFetched(buffer, contentType, width, height, header, 1.0)
            } catch (_: OutOfMemoryError) {
              try {
                decodeFetched(buffer, contentType, width, height, header, 0.5)
              } catch (retry: Throwable) {
                failure = retry
                null
              }
            } catch (error: Throwable) {
              failure = error
              null
            }
            requestMap.remove(requestId)
            when {
              // Deliver even if the request was cancelled meanwhile: re-checking here would orphan
              // res's malloc, and Dart frees the buffer itself when it sees the cancel.
              res != null -> {
                buffer.free()
                callback(Result.success(res))
              }
              signal.isCanceled -> {
                buffer.free()
                callback(CANCELLED)
              }
              isEngineDecodable(buffer) -> {
                val message = describeFailure(failure, header, width, height, buffer, contentType)
                Log.w(TAG, "Not decoded here, handed to Flutter: $message")
                callback(
                  Result.success(
                    mapOf(
                      "pointer" to buffer.pointer,
                      "length" to buffer.offset.toLong()
                    )
                  )
                )
              }
              else -> {
                val message = describeFailure(failure, header, width, height, buffer, contentType)
                Log.w(TAG, "Not decoded: $message")
                buffer.free()
                callback(Result.failure(FlutterError(UNDECODABLE_IMAGE, message, null)))
              }
            }
          }
          return@fetch
        }

        requestMap.remove(requestId)
        callback(
          Result.success(
            mapOf(
              "pointer" to buffer.pointer,
              "length" to buffer.offset.toLong()
            )
          )
        )
      },
      onFailure = { e ->
        requestMap.remove(requestId)
        val result = if (signal.isCanceled) CANCELLED else Result.failure(e)
        callback(result)
      }
    )
  }

  // The photo [buffer] holds decoded at the cover of [width] x [height] (the full size without them), times [factor]
  private fun decodeFetched(
    buffer: NativeByteBuffer,
    contentType: String?,
    width: Long?,
    height: Long?,
    header: IntArray,
    factor: Double,
  ): Map<String, Long> {
    // The embedded preview a raw decodes to has no orientation, so read the container's.
    val orientation = if (isRawMime(contentType)) {
      readRawOrientation(NativeBuffer.wrap(buffer.pointer, buffer.offset), buffer.offset)
    } else {
      ExifInterface.ORIENTATION_NORMAL
    }
    val target = when (orientation) {
      ExifInterface.ORIENTATION_TRANSPOSE,
      ExifInterface.ORIENTATION_ROTATE_90,
      ExifInterface.ORIENTATION_TRANSVERSE,
      ExifInterface.ORIENTATION_ROTATE_270 -> Size(height?.toInt() ?: 0, width?.toInt() ?: 0)
      else -> Size(width?.toInt() ?: 0, height?.toInt() ?: 0)
    }
    val source = ImageDecoder.createSource(NativeBuffer.wrap(buffer.pointer, buffer.offset))
    val bitmap = source.decodeBitmapSized(header) { fullWidth, fullHeight ->
      NativeDecodeSize.cover(fullWidth, fullHeight, target.width, target.height, factor)
    }
    return if (orientation == ExifInterface.ORIENTATION_NORMAL || orientation == ExifInterface.ORIENTATION_UNDEFINED) {
      bitmap.toNativeBuffer()
    } else {
      rotateToNativeBuffer(bitmap, orientation)
    }
  }

  private fun isEngineDecodable(buffer: NativeByteBuffer): Boolean =
    EngineImageFormats.isEngineDecodable(NativeBuffer.wrap(buffer.pointer, buffer.offset), buffer.offset)

  private fun describeFailure(
    failure: Throwable?,
    header: IntArray,
    width: Long?,
    height: Long?,
    buffer: NativeByteBuffer,
    contentType: String?,
  ): String {
    val target = if (width != null && height != null) "${width}x$height" else "full size"
    val error = failure ?: IllegalStateException("no decode")
    return "${describeDecodeFailure(error, header, target, buffer.offset, context)}, ${contentType ?: "no type"}"
  }

  override fun cancelRequest(requestId: Long) {
    requestMap.remove(requestId)?.cancellationSignal?.cancel()
  }

  override fun releaseHeldImage() {}

  override fun clearCache(callback: (Result<Long>) -> Unit) {
    CoroutineScope(Dispatchers.IO).launch {
      try {
        ImageFetcherManager.clearCache(callback)
      } catch (e: Exception) {
        callback(Result.failure(e))
      }
    }
  }
}

private object ImageFetcherManager {
  private lateinit var cacheDir: File
  private lateinit var fetcher: ImageFetcher
  private var initialized = false

  fun initialize(context: Context) {
    if (initialized) return
    synchronized(this) {
      if (initialized) return
      cacheDir = context.cacheDir
      fetcher = build()
      HttpClientManager.addClientChangedListener(::invalidate)
      initialized = true
    }
  }

  fun fetch(
    url: String,
    signal: CancellationSignal,
    onSuccess: (NativeByteBuffer, String?) -> Unit,
    onFailure: (Exception) -> Unit,
  ) {
    fetcher.fetch(url, signal, onSuccess, onFailure)
  }

  fun clearCache(onCleared: (Result<Long>) -> Unit) {
    fetcher.clearCache(onCleared)
  }

  private fun invalidate() {
    synchronized(this) {
      val oldFetcher = fetcher
      fetcher = build()
      oldFetcher.drain()
    }
  }

  private fun build(): ImageFetcher {
    return if (HttpClientManager.isMtls) {
      OkHttpImageFetcher.create(cacheDir)
    } else {
      CronetImageFetcher()
    }
  }
}

private sealed interface ImageFetcher {
  fun fetch(
    url: String,
    signal: CancellationSignal,
    onSuccess: (NativeByteBuffer, String?) -> Unit,
    onFailure: (Exception) -> Unit,
  )

  fun drain()

  fun clearCache(onCleared: (Result<Long>) -> Unit)
}

private class CronetImageFetcher : ImageFetcher {
  private val stateLock = Any()
  private var activeCount = 0
  private var draining = false
  private var onCacheCleared: ((Result<Long>) -> Unit)? = null

  override fun fetch(
    url: String,
    signal: CancellationSignal,
    onSuccess: (NativeByteBuffer, String?) -> Unit,
    onFailure: (Exception) -> Unit,
  ) {
    synchronized(stateLock) {
      if (draining) {
        onFailure(IllegalStateException("Engine is draining"))
        return
      }
      activeCount++
    }

    val callback = FetchCallback(onSuccess, onFailure, ::onComplete)
    val requestBuilder = HttpClientManager.cronetEngine!!
      .newUrlRequestBuilder(url, callback, HttpClientManager.cronetExecutor)
    HttpClientManager.getAuthHeaders(url).forEach { (key, value) ->
      requestBuilder.addHeader(key, value)
    }
    val request = requestBuilder.build()
    // Cronet's disk cache can still use a read buffer after onCanceled, so only cancel between reads.
    signal.setOnCancelListener {
      callback.requestCancel = true
      if (!callback.receivingResponse) request.cancel()
    }
    request.start()
  }

  private fun onComplete() {
    val didDrain = synchronized(stateLock) {
      activeCount--
      draining && activeCount == 0
    }
    if (didDrain) {
      onDrained()
    }
  }

  override fun drain() {
    val didDrain = synchronized(stateLock) {
      if (draining) return
      draining = true
      activeCount == 0
    }
    if (didDrain) {
      onDrained()
    }
  }

  private fun onDrained() {
    val onCacheCleared = synchronized(stateLock) {
      val onCacheCleared = this.onCacheCleared
      this.onCacheCleared = null
      onCacheCleared
    } ?: return

    CoroutineScope(Dispatchers.IO).launch {
      val result = HttpClientManager.rebuildCronetEngine()
      synchronized(stateLock) { draining = false }
      onCacheCleared(result)
    }
  }

  override fun clearCache(onCleared: (Result<Long>) -> Unit) {
    synchronized(stateLock) {
      if (onCacheCleared != null) {
        return onCleared(Result.success(-1))
      }
      onCacheCleared = onCleared
    }
    drain()
  }

  private class FetchCallback(
    private val onSuccess: (NativeByteBuffer, String?) -> Unit,
    private val onFailure: (Exception) -> Unit,
    private val onComplete: () -> Unit,
  ) : UrlRequest.Callback() {
    private var buffer: NativeByteBuffer? = null
    private var error: Exception? = null
    @Volatile var receivingResponse = false
    @Volatile var requestCancel = false

    override fun onRedirectReceived(request: UrlRequest, info: UrlResponseInfo, newUrl: String) {
      request.followRedirect()
    }

    override fun onResponseStarted(request: UrlRequest, info: UrlResponseInfo) {
      receivingResponse = true
      if (requestCancel) return request.cancel()
      if (info.httpStatusCode !in 200..299) {
        error = IOException("HTTP ${info.httpStatusCode}: ${info.httpStatusText}")
        return request.cancel()
      }

      try {
        // Content-Length is a size hint only. With Content-Encoding (gzip/br/...),
        // Cronet auto-decompresses and writes decompressed bytes to our buffer, which
        // may exceed the wire/compressed Content-Length. Always use the growable
        // buffer path so we can't overflow.
        val contentLength = info.allHeaders["content-length"]?.firstOrNull()?.toIntOrNull() ?: 0
        // Cap the up-front alloc: Content-Length is untrusted and can be huge or near
        // Int.MAX_VALUE (overflowing `+1`). For larger responses the grow path takes over.
        val initialSize = if (contentLength in 1..MAX_PREALLOC_BYTES) contentLength + 1 else INITIAL_BUFFER_SIZE
        buffer = NativeByteBuffer(initialSize)
        request.read(buffer!!.wrapRemaining())
      } catch (e: Exception) {
        error = e
        return request.cancel()
      }
    }

    override fun onReadCompleted(
      request: UrlRequest,
      info: UrlResponseInfo,
      byteBuffer: ByteBuffer
    ) {
      if (requestCancel) return request.cancel()
      try {
        // Always pass a fresh wrap so byteBuffer.position() represents only the
        // bytes Cronet wrote in this iteration. Reusing the caller-supplied
        // ByteBuffer breaks advance(): Cronet's position keeps accumulating
        // across reads, which would double-count previous iterations' bytes.
        val buf = buffer!!.run {
          advance(byteBuffer.position())
          ensureHeadroom()
          wrapRemaining()
        }
        request.read(buf)
      } catch (e: Exception) {
        error = e
        return request.cancel()
      }
    }

    override fun onSucceeded(request: UrlRequest, info: UrlResponseInfo) {
      val contentType = info.allHeaders.entries
        .firstOrNull { it.key.equals("content-type", ignoreCase = true) }?.value?.firstOrNull()
      onSuccess(buffer!!, contentType)
      onComplete()
    }

    override fun onFailed(request: UrlRequest, info: UrlResponseInfo?, error: CronetException) {
      buffer?.free()
      onFailure(error)
      onComplete()
    }

    override fun onCanceled(request: UrlRequest, info: UrlResponseInfo?) {
      buffer?.free()
      onFailure(error ?: OperationCanceledException())
      onComplete()
    }
  }

}

private class OkHttpImageFetcher private constructor(
  private val client: OkHttpClient,
) : ImageFetcher {
  private val stateLock = Any()
  private var activeCount = 0
  private var draining = false

  companion object {
    fun create(cacheDir: File): OkHttpImageFetcher {
      val dir = File(cacheDir, "okhttp")

      val client = HttpClientManager.getClient().newBuilder()
        .cache(Cache(File(dir, "thumbnails"), HttpClientManager.MEDIA_CACHE_SIZE_BYTES))
        .build()

      return OkHttpImageFetcher(client)
    }
  }

  private fun onComplete() {
    val shouldClose = synchronized(stateLock) {
      activeCount--
      draining && activeCount == 0
    }
    if (shouldClose) {
      client.cache?.close()
    }
  }

  override fun fetch(
    url: String,
    signal: CancellationSignal,
    onSuccess: (NativeByteBuffer, String?) -> Unit,
    onFailure: (Exception) -> Unit,
  ) {
    synchronized(stateLock) {
      if (draining) {
        return onFailure(IllegalStateException("Client is draining"))
      }
      activeCount++
    }

    val requestBuilder = Request.Builder().url(url)
    val call = client.newCall(requestBuilder.build())
    signal.setOnCancelListener(call::cancel)

    call.enqueue(object : Callback {
      override fun onFailure(call: Call, e: IOException) {
        onFailure(e)
        onComplete()
      }

      override fun onResponse(call: Call, response: Response) {
        response.use {
          if (!response.isSuccessful) {
            return onFailure(IOException("HTTP ${response.code}: ${response.message}")).also { onComplete() }
          }

          val body = response.body
            ?: return onFailure(IOException("Empty response body")).also { onComplete() }

          if (call.isCanceled()) {
            onFailure(OperationCanceledException())
            return onComplete()
          }

          body.source().use { source ->
            val length = body.contentLength().toInt()
            val buffer = NativeByteBuffer(if (length > 0) length else INITIAL_BUFFER_SIZE)
            try {
              if (length > 0) {
                val wrapped = NativeBuffer.wrap(buffer.pointer, length)
                while (wrapped.hasRemaining()) {
                  if (call.isCanceled()) throw OperationCanceledException()
                  if (source.read(wrapped) == -1) throw EOFException()
                }
                buffer.advance(length)
              } else {
                while (true) {
                  if (call.isCanceled()) throw OperationCanceledException()
                  val bytesRead = source.read(buffer.wrapRemaining())
                  if (bytesRead == -1) break
                  buffer.advance(bytesRead)
                  buffer.ensureHeadroom()
                }
              }
              onSuccess(buffer, response.header("Content-Type"))
            } catch (e: Exception) {
              buffer.free()
              onFailure(e)
            }
            onComplete()
          }
        }
      }
    })
  }

  override fun drain() {
    val shouldClose = synchronized(stateLock) {
      if (draining) return
      draining = true
      activeCount == 0
    }
    if (shouldClose) {
      client.cache?.close()
    }
  }

  override fun clearCache(onCleared: (Result<Long>) -> Unit) {
    try {
      val size = client.cache!!.size()
      client.cache!!.evictAll()
      onCleared(Result.success(size))
    } catch (e: Exception) {
      onCleared(Result.failure(e))
    }
  }
}
