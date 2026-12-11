package app.alextran.immich.images

import android.app.ActivityManager
import android.content.ContentResolver
import android.content.ContentUris
import android.content.Context
import android.content.res.AssetFileDescriptor
import android.graphics.*
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.os.OperationCanceledException
import android.provider.MediaStore.Images
import android.provider.MediaStore.Video
import android.util.Size
import androidx.annotation.RequiresApi
import androidx.exifinterface.media.ExifInterface
import app.alextran.immich.NativeBuffer
import app.alextran.immich.NativeImage
import app.alextran.immich.checkAllocated
import kotlin.math.*
import java.io.IOException
import java.util.concurrent.Executors
import com.bumptech.glide.Glide
import com.bumptech.glide.Priority
import com.bumptech.glide.load.DecodeFormat
import com.bumptech.glide.request.target.Target.SIZE_ORIGINAL
import com.bumptech.glide.signature.ObjectKey
import java.util.Base64
import java.util.concurrent.CancellationException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Future

data class Request(
  val taskFuture: Future<*>,
  val cancellationSignal: CancellationSignal,
  val callback: (Result<Map<String, Long>?>) -> Unit
)

// Impeller shrinks each side to the GPU texture limit on its own, which squishes long images.
const val MAX_PIXEL_SIZE = 16384

/** Set [exactSize] to decode at the smallest size that covers [target] without upscaling. */
@RequiresApi(Build.VERSION_CODES.Q)
inline fun ImageDecoder.Source.decodeBitmap(target: Size = Size(0, 0), exactSize: Boolean = false): Bitmap {
  return ImageDecoder.decodeBitmap(this) { decoder, info, _ ->
    var scale = 1.0
    if (target.width > 0 && target.height > 0) {
      if (exactSize) {
        val fillScale = max(
          target.width.toDouble() / info.size.width,
          target.height.toDouble() / info.size.height
        )
        scale = min(1.0, fillScale)
        if (scale < 1) {
          val width = ceil(info.size.width * scale).toInt()
          val height = ceil(info.size.height * scale).toInt()
          if (width > 0 && height > 0) {
            decoder.setTargetSize(width, height)
          }
        }
      } else {
        val sample = max(1, min(info.size.width / target.width, info.size.height / target.height))
        decoder.setTargetSampleSize(sample)
        scale = 1.0 / sample
      }
    }
    val longSide = max(info.size.width, info.size.height)
    if (longSide * scale > MAX_PIXEL_SIZE) {
      val bound = MAX_PIXEL_SIZE.toDouble() / longSide
      val width = max(1, (info.size.width * bound).roundToInt())
      val height = max(1, (info.size.height * bound).roundToInt())
      decoder.setTargetSize(width, height)
    }
    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
    decoder.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB))
  }
}

fun Bitmap.toNativeBuffer(): Map<String, Long>  {
  // Dart reads the buffer as rgba8888, but 10-bit sources decode to RGBA_1010102, which garbles
  // colors when copied verbatim. Convert those straight into the output buffer in native code -
  // one pass, no intermediate ARGB_8888 bitmap.
  if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && config == Bitmap.Config.RGBA_1010102) {
    val info = IntArray(3)
    val pointer = NativeImage.convert1010102(this, info)
    if (pointer != 0L) {
      recycle()
      return mapOf(
        "pointer" to pointer,
        "width" to info[0].toLong(),
        "height" to info[1].toLong(),
        "rowBytes" to info[2].toLong()
      )
    }
    // native convert declined (OOM/lock) -> fall through to the Skia copy path below.
  }
  // Other non-8888 configs (e.g. HDR F16) still need Skia's convert; 8-bit is copied as-is.
  val bitmap = toArgb8888()
  val size = bitmap.width * bitmap.height * 4
  // An OutOfMemoryError when malloc gives nothing, the bitmap recycled first: the callers retry at half the size
  val pointer = checkAllocated(NativeBuffer.allocate(size), size.toLong()) { bitmap.recycle() }
  try {
    val buffer = NativeBuffer.wrap(pointer, size)
    bitmap.copyPixelsToBuffer(buffer)
    return mapOf(
      "pointer" to pointer,
      "width" to bitmap.width.toLong(),
      "height" to bitmap.height.toLong(),
      "rowBytes" to (bitmap.width * 4).toLong()
    )
  } catch (e: Throwable) {
    NativeBuffer.free(pointer)
    throw e
  } finally {
    bitmap.recycle()
  }
}

class LocalImagesImpl(context: Context) : LocalImageApi {
  private val ctx: Context = context.applicationContext
  private val resolver: ContentResolver = ctx.contentResolver
  private val requestThread = Executors.newSingleThreadExecutor()
  private val threadPool =
    Executors.newFixedThreadPool(Runtime.getRuntime().availableProcessors() / 2 + 1)
  private val requestMap = ConcurrentHashMap<Long, Request>()

  companion object {
    val CANCELLED = Result.success<Map<String, Long>?>(null)
    val OPTIONS = BitmapFactory.Options().apply { inPreferredConfig = Bitmap.Config.ARGB_8888 }
  }

  override fun getThumbhash(thumbhash: String, callback: (Result<Map<String, Long>>) -> Unit) {
    threadPool.execute {
      try {
        val bytes = Base64.getDecoder().decode(thumbhash)
        val info = IntArray(3)
        val pointer = ThumbHash.decode(bytes, info)
        if (pointer == 0L) {
          throw IllegalArgumentException("invalid thumbhash")
        }
        val res = mapOf(
          "pointer" to pointer,
          "width" to info[0].toLong(),
          "height" to info[1].toLong(),
          "rowBytes" to info[2].toLong()
        )
        callback(Result.success(res))
      } catch (e: Exception) {
        callback(Result.failure(e))
      }
    }
  }

  override fun requestImage(
    assetId: String,
    requestId: Long,
    width: Long,
    height: Long,
    isVideo: Boolean,
    preferEncoded: Boolean,
    callback: (Result<Map<String, Long>?>) -> Unit
  ) {
    val signal = CancellationSignal()
    val task = threadPool.submit {
      try {
        if (preferEncoded) {
          getEncodedImageInternal(assetId, callback, signal)
        } else {
          getThumbnailBufferInternal(assetId, width, height, isVideo, callback, signal)
        }
      } catch (e: Throwable) {
        // An OutOfMemoryError included: the request always ends, never left waiting in Dart
        when (e) {
          is OperationCanceledException -> callback(CANCELLED)
          is CancellationException -> callback(CANCELLED)
          else -> callback(Result.failure(e))
        }
      } finally {
        requestMap.remove(requestId)
      }
    }
    val request = Request(task, signal, callback)
    requestMap[requestId] = request
  }

  override fun cancelRequest(requestId: Long) {
    val request = requestMap.remove(requestId) ?: return
    request.taskFuture.cancel(false)
    request.cancellationSignal.cancel()
    if (request.taskFuture.isCancelled) {
      requestThread.execute {
        try {
          request.callback(CANCELLED)
        } catch (_: Exception) {
        }
      }
    }
  }

  override fun releaseHeldImage() {}

  private fun getEncodedImageInternal(
    assetId: String,
    callback: (Result<Map<String, Long>?>) -> Unit,
    signal: CancellationSignal
  ) {
    signal.throwIfCanceled()
    val id = assetId.toLong()
    val uri = ContentUris.withAppendedId(Images.Media.EXTERNAL_CONTENT_URI, id)

    signal.throwIfCanceled()
    // Its length first: a file larger than the device holds is refused before it is read (a TIFF of a scanner for the
    // Dart decoder), and the others go straight into the native buffer Dart takes, not through the Java heap
    val length = try {
      resolver.openAssetFileDescriptor(uri, "r")?.use { it.length } ?: AssetFileDescriptor.UNKNOWN_LENGTH
    } catch (e: Exception) {
      AssetFileDescriptor.UNKNOWN_LENGTH
    }
    if (length < 0 || length > Int.MAX_VALUE) {
      getEncodedImageOfUnknownLength(assetId, uri, callback, signal)
      return
    }
    EncodedImageReads.checkLength(length, encodedImageLimit)
    if (length == 0L) {
      throw IOException("The file of $assetId is empty")
    }

    signal.throwIfCanceled()
    val pointer = NativeBuffer.allocate(length.toInt())
    try {
      val buffer = NativeBuffer.wrap(pointer, length.toInt())
      val read = resolver.openInputStream(uri)?.use { input ->
        EncodedImageReads.readFully(input, buffer) { signal.throwIfCanceled() }
      } ?: throw IOException("Could not read image data for $assetId")
      signal.throwIfCanceled()
      callback(Result.success(mapOf(
        "pointer" to pointer,
        "length" to read.toLong()
      )))
    } catch (e: Throwable) {
      NativeBuffer.free(pointer)
      throw e
    }
  }

  // A provider that does not tell the length of the file: read whole into the Java heap, then the native buffer
  private fun getEncodedImageOfUnknownLength(
    assetId: String,
    uri: Uri,
    callback: (Result<Map<String, Long>?>) -> Unit,
    signal: CancellationSignal
  ) {
    val bytes = resolver.openInputStream(uri)?.use { it.readBytes() }
      ?: throw IOException("Could not read image data for $assetId")
    EncodedImageReads.checkLength(bytes.size.toLong(), encodedImageLimit)

    signal.throwIfCanceled()
    val pointer = NativeBuffer.allocate(bytes.size)
    try {
      val buffer = NativeBuffer.wrap(pointer, bytes.size)
      buffer.put(bytes)
      signal.throwIfCanceled()
      callback(Result.success(mapOf(
        "pointer" to pointer,
        "length" to bytes.size.toLong()
      )))
    } catch (e: Throwable) {
      NativeBuffer.free(pointer)
      throw e
    }
  }

  // Most bytes of a file read whole at once on this device (see EncodedImageReads.limitFor)
  private val encodedImageLimit: Long by lazy {
    val memory = ActivityManager.MemoryInfo()
    (ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(memory)
    EncodedImageReads.limitFor(memory.totalMem)
  }

  private fun getThumbnailBufferInternal(
    assetId: String,
    width: Long,
    height: Long,
    isVideo: Boolean,
    callback: (Result<Map<String, Long>?>) -> Unit,
    signal: CancellationSignal
  ) {
    signal.throwIfCanceled()
    val size = Size(width.toInt(), height.toInt())
    val id = assetId.toLong()

    signal.throwIfCanceled()
    try {
      val res = if (isVideo) {
        decodeVideoThumbnail(id, size, signal).toNativeBuffer()
      } else {
        val (bitmap, orientation) = decodeImage(id, size, signal)
        signal.throwIfCanceled()
        if (orientation == ExifInterface.ORIENTATION_NORMAL || orientation == ExifInterface.ORIENTATION_UNDEFINED) {
          bitmap.toNativeBuffer()
        } else {
          rotateToNativeBuffer(bitmap, orientation)
        }
      }
      // Don't re-check cancellation here: res owns a malloc'd buffer, and bailing to CANCELLED would
      // orphan it. Deliver it; Dart frees the buffer itself if the request was cancelled meanwhile.
      callback(Result.success(res))
    } catch (e: Exception) {
      // A CancellationException is the cancel of Glide's request before Android 10 (see GlideHandOver)
      callback(if (e is OperationCanceledException || e is CancellationException) CANCELLED else Result.failure(e))
    }
  }

  // Returns the decoded bitmap plus the EXIF orientation that still needs applying. Only Q+ raw
  // decodes come back unrotated (ImageDecoder / loadThumbnail skip EXIF for raw like DNG); every
  // other path already orients itself, so it reports ORIENTATION_NORMAL.
  private fun decodeImage(id: Long, size: Size, signal: CancellationSignal): Pair<Bitmap, Int> {
    signal.throwIfCanceled()
    val uri = ContentUris.withAppendedId(Images.Media.EXTERNAL_CONTENT_URI, id)
    val handleRaw = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && isRawMime(uri)
    val orientation = if (handleRaw) rawOrientation(uri) else ExifInterface.ORIENTATION_NORMAL

    if (size.width <= 0 || size.height <= 0 || size.width > 768 || size.height > 768) {
      // A "load original" request is unsized -> a full-res decode (a sized > 768 just samples to target).
      return decodeSource(uri, size, signal) to orientation
    }

    val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      resolver.loadThumbnail(uri, size, signal)
    } else {
      signal.setOnCancelListener { Images.Thumbnails.cancelThumbnailRequest(resolver, id) }
      Images.Thumbnails.getThumbnail(resolver, id, Images.Thumbnails.MINI_KIND, OPTIONS)
    }
    return bitmap to orientation
  }

  private fun isRawMime(uri: Uri): Boolean {
    val mime = resolver.getType(uri) ?: return false
    return mime.startsWith("image/x-") || mime == "image/dng"
  }

  private fun rawOrientation(uri: Uri): Int {
    return resolver.openInputStream(uri)?.use { readOrientation(it) } ?: ExifInterface.ORIENTATION_NORMAL
  }

  private fun decodeVideoThumbnail(id: Long, target: Size, signal: CancellationSignal): Bitmap {
    signal.throwIfCanceled()
    return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      val uri = ContentUris.withAppendedId(Video.Media.EXTERNAL_CONTENT_URI, id)
      // ensure a valid resolution as the thumbnail is used for videos even when no scaling is needed
      val size = if (target.width > 0 && target.height > 0) target else Size(768, 768)
      resolver.loadThumbnail(uri, size, signal)
    } else {
      signal.setOnCancelListener { Video.Thumbnails.cancelThumbnailRequest(resolver, id) }
      Video.Thumbnails.getThumbnail(resolver, id, Video.Thumbnails.MINI_KIND, OPTIONS)
    }
  }

  private fun decodeSource(uri: Uri, target: Size, signal: CancellationSignal): Bitmap {
    signal.throwIfCanceled()
    return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      ImageDecoder.createSource(resolver, uri).decodeBitmap(target)
    } else {
      // A signature of its own and no memory cache: each request decodes its own bitmap, which the caller recycles
      // once copied, never one Glide shares with another request of the same image and size
      val ref =
        Glide.with(ctx).asBitmap().priority(Priority.IMMEDIATE).load(uri).signature(ObjectKey(Any()))
          .skipMemoryCache(true).disallowHardwareConfig()
          .format(DecodeFormat.PREFER_ARGB_8888).submit(
            if (target.width > 0) target.width else SIZE_ORIGINAL,
            if (target.height > 0) target.height else SIZE_ORIGINAL,
          )
      // A cancel cancels the future, which wakes ref.get() and clears the request while Glide decodes only: once Glide
      // answered, a clear would free the pixels the caller copies (see GlideHandOver)
      GlideHandOver.take(signal.handOver(), ref) { it.recycle() } ?: throw OperationCanceledException()
    }
  }

  private fun CancellationSignal.handOver() = object : GlideHandOver.Cancel {
    override val isCanceled: Boolean
      get() = this@handOver.isCanceled

    override fun onCancel(action: (() -> Unit)?) =
      this@handOver.setOnCancelListener(action?.let { fire -> CancellationSignal.OnCancelListener { fire() } })
  }
}
