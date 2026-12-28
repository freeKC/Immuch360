package app.alextran.immich.viewintent

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
import java.io.File
import java.io.FileOutputStream
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

private const val TAG = "ViewIntentPlugin"

/** Immuch360: the MIME type of a settings file, opened with the app ("Open with") to restore it (lot VQ1) */
private const val SETTINGS_FILE_MIME = "application/json"

/** The most bytes of a settings file the app reads (settingsFileMaxBytes in Dart): one more is copied, then refused */
private const val SETTINGS_FILE_MAX_BYTES = 4L * 1024 * 1024

/** Immuch360: the type of a file handed over with none and no known extension, which Dart refuses in one line */
private const val UNKNOWN_TYPE = "application/octet-stream"

class ViewIntentPlugin : FlutterPlugin, ActivityAware, PluginRegistry.NewIntentListener, ViewIntentHostApi {
  private var context: Context? = null
  private var activity: Activity? = null
  private var unconsumedIntent: Intent? = null

  /** Immuch360: whether the activity was started for a file another app handed over, the app not running before */
  private var startedForAFile = false
  private var seenActivity = false
  private val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    context = binding.applicationContext
    ViewIntentHostApi.setUp(binding.binaryMessenger, this)
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    ViewIntentHostApi.setUp(binding.binaryMessenger, null)
    ioScope.cancel()
    context = null
  }

  override fun onAttachedToActivity(binding: ActivityPluginBinding) {
    activity = binding.activity
    if (!seenActivity) {
      seenActivity = true
      val intent = binding.activity.intent
      val scheme = intent?.data?.scheme?.lowercase()
      startedForAFile = intent?.action == Intent.ACTION_VIEW && (scheme == "file" || scheme == "content")
    }
    unconsumedIntent = binding.activity.intent
    binding.addOnNewIntentListener(this)
  }

  override fun onDetachedFromActivityForConfigChanges() {
    activity = null
  }

  override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
    onAttachedToActivity(binding)
  }

  override fun onDetachedFromActivity() {
    activity = null
  }

  override fun onNewIntent(intent: Intent): Boolean {
    unconsumedIntent = intent
    return false
  }

  override fun consumeViewIntent(callback: (Result<ViewIntentPayload?>) -> Unit) {
    val context = context ?: run {
      callback(Result.success(null))
      return
    }
    val intent = unconsumedIntent ?: activity?.intent

    if (intent?.action != Intent.ACTION_VIEW) {
      callback(Result.success(null))
      return
    }

    val uri = intent.data
    // Immuch360: a file path, as the file browser of a TV box hands it over ("Open with"), or a content link. The
    // links of the app's own schemes are the router's (immich://, immuch360://pair).
    val scheme = uri?.scheme?.lowercase()
    if (uri == null || (scheme != "file" && scheme != "content")) {
      callback(Result.success(null))
      return
    }
    // Taken at once, before the slow part: the app asks at its start and at each resume, which may come together, and
    // the same file must not open twice
    consumeViewIntent(intent)

    ioScope.launch {
      try {
        val payload = if (scheme == "file") filePayload(uri, intent.type) else contentPayload(context, uri, intent.type)
        callback(Result.success(payload))
      } catch (e: Exception) {
        callback(Result.failure(e))
      }
    }
  }

  /**
   * Immuch360: back to the app that handed the file over. Started for that file alone, the activity closes, as Back
   * closes an app, and the next start is a fresh one; open before, it stays as it was, behind that app. (Moved behind
   * after a 360° view, its window came back black on the Google TV emulator, as it does after Home.)
   */
  override fun returnToCaller() {
    val activity = activity ?: return
    if (startedForAFile) activity.finish() else activity.moveTaskToBack(true)
  }

  /**
   * Immuch360: a photo or a video given by its path, opened from there (no copy): its type, or the one of its
   * extension when it has none or one that says nothing. Anything else comes with its own type, for Dart to say it
   * is no photo nor video. Whether the app may read the path is for Dart to find out: it asks for the permission.
   */
  private fun filePayload(uri: Uri, givenType: String?): ViewIntentPayload? {
    val path = uri.path?.takeIf { it.isNotEmpty() } ?: return null
    val name = path.trimEnd('/').substringAfterLast('/').takeIf { it.isNotEmpty() }
    val type = OpenWithMedia.typeOf(givenType, name)
      ?: return ViewIntentPayload(mimeType = givenType ?: UNKNOWN_TYPE, name = name, source = path)
    return ViewIntentPayload(path = path, mimeType = type, name = name, source = path)
  }

  /**
   * A content link: a settings file goes to the restore page; a photo or a video of the media store opens as the
   * asset of the device it is, when the app may read the media store; any other is read where its provider says it
   * is when the app can read that path, or else copied. Immuch360: the type comes from the provider, the intent or the
   * name of the file, and the copy keeps the extension of the name (a raw .insv stays one).
   */
  private fun contentPayload(context: Context, uri: Uri, givenType: String?): ViewIntentPayload? {
    val providerType = try {
      context.contentResolver.getType(uri)
    } catch (e: Exception) {
      Log.w(TAG, "No type for $uri", e)
      null
    }
    if ((providerType ?: givenType) == SETTINGS_FILE_MIME) {
      // A settings file: a copy of its first bytes, which Dart reads and sends to the restore page or refuses
      val copy = copySettingsFile(context, uri) ?: return null
      return ViewIntentPayload(path = copy.absolutePath, mimeType = SETTINGS_FILE_MIME, localAssetId = null)
    }

    val source = uri.toString()
    val name = displayNameOf(context, uri)
      ?: uri.lastPathSegment?.substringAfterLast('/')?.takeIf { OpenWithMedia.typeOfName(it) != null }
    val type = OpenWithMedia.typeOf(providerType, name)?.takeIf { OpenWithMedia.isMediaType(it) }
      ?: OpenWithMedia.typeOf(givenType, name)
      ?: return ViewIntentPayload(mimeType = providerType ?: givenType ?: UNKNOWN_TYPE, name = name, source = source)

    // A link of the media store opens as the asset of the device, which the app reads with the gallery permission;
    // without it, the copy below is read through the link's own grant
    val localAssetId = if (canReadMediaStore(context, type)) extractLocalAssetId(context, uri, type) else null
    if (localAssetId != null) {
      // Its path too, as the media store tells it: an asset the local tables do not hold yet (no session, a file just
      // added) is read from there, and its 360° view told by reading it
      return ViewIntentPayload(
        path = readablePathOf(context, uri),
        mimeType = type,
        localAssetId = localAssetId,
        name = name,
        source = source,
      )
    }
    val direct = readablePathOf(context, uri)
    if (direct != null) {
      return ViewIntentPayload(path = direct, mimeType = type, name = name ?: File(direct).name, source = source)
    }
    // No copy: Dart says the file cannot be read, with its link
    val copy = copyUriToTempFile(context, uri, type, name)
    return ViewIntentPayload(path = copy?.absolutePath, mimeType = type, name = name, source = source)
  }

  /** The name the provider gives the file of [uri], null when it gives none */
  private fun displayNameOf(context: Context, uri: Uri): String? {
    return try {
      context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
        val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
        if (index < 0 || !cursor.moveToFirst()) null else cursor.getString(index)?.takeIf { it.isNotBlank() }
      }
    } catch (e: Exception) {
      Log.w(TAG, "No name for $uri", e)
      null
    }
  }

  /**
   * The path of the file of [uri] when its provider tells it (the _data column, which file browsers often fill) and
   * this app can read it: a large video is read from there rather than copied first
   */
  private fun readablePathOf(context: Context, uri: Uri): String? {
    return try {
      context.contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DATA), null, null, null)?.use { cursor ->
        val index = cursor.getColumnIndex(MediaStore.MediaColumns.DATA)
        if (index < 0 || !cursor.moveToFirst()) return null
        val path = cursor.getString(index) ?: return null
        val file = File(path)
        if (file.isFile && file.canRead()) path else null
      }
    } catch (_: Exception) {
      // Most providers have no such column
      null
    }
  }

  /** Whether the app may read the photos (or the videos, after [type]) of the media store */
  private fun canReadMediaStore(context: Context, type: String): Boolean {
    val permission = when {
      Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU -> Manifest.permission.READ_EXTERNAL_STORAGE
      type.startsWith("video/") -> Manifest.permission.READ_MEDIA_VIDEO
      else -> Manifest.permission.READ_MEDIA_IMAGES
    }
    return context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
  }

  private fun consumeViewIntent(currentIntent: Intent) {
    unconsumedIntent = Intent(currentIntent).apply {
      action = null
      data = null
      type = null
    }
    activity?.intent = unconsumedIntent
  }

  private fun extractLocalAssetId(context: Context, uri: Uri, mimeType: String): String? {
    return tryExtractDocumentLocalAssetId(context, uri)
      ?: tryParseContentUriId(uri)
      ?: resolveLocalIdByNameAndSize(context, uri, mimeType)
  }

  // Immuch360: only the links of the media store and of its document providers name an asset of the device; the
  // number at the end of another app's link is no id of the media store (OpenWithMedia.mediaStoreIdOf)
  private fun tryExtractDocumentLocalAssetId(context: Context, uri: Uri): String? {
    return try {
      if (!DocumentsContract.isDocumentUri(context, uri)) return null
      val docId = DocumentsContract.getDocumentId(uri)
      if (docId.isBlank() || docId.startsWith("raw:")) return null
      OpenWithMedia.mediaStoreIdOf(uri.authority, null, docId)
    } catch (e: Exception) {
      Log.w(TAG, "Failed to resolve local asset id from document URI: $uri", e)
      null
    }
  }

  private fun tryParseContentUriId(uri: Uri): String? =
    OpenWithMedia.mediaStoreIdOf(uri.authority, uri.lastPathSegment, null)

  /**
   * Immuch360: a settings file opened with the app, copied as view_intent_*.json in the cache (the managed temporary
   * file of a view intent, cleaned up as the others), at most one byte more than the app reads, so that a huge file
   * never fills the cache
   */
  private fun copySettingsFile(context: Context, uri: Uri): File? {
    return try {
      val tempFile = File.createTempFile("view_intent_", ".json", context.cacheDir)
      context.contentResolver.openInputStream(uri)?.use { input ->
        FileOutputStream(tempFile).use { output ->
          val buffer = ByteArray(64 * 1024)
          var left = SETTINGS_FILE_MAX_BYTES + 1
          while (left > 0) {
            val read = input.read(buffer, 0, minOf(buffer.size.toLong(), left).toInt())
            if (read < 0) break
            output.write(buffer, 0, read)
            left -= read
          }
        }
      } ?: return null
      tempFile
    } catch (e: Exception) {
      Log.w(TAG, "The settings file could not be copied", e)
      null
    }
  }

  private fun copyUriToTempFile(context: Context, uri: Uri, mimeType: String, name: String?): File? {
    return try {
      val tempFile = File.createTempFile("view_intent_", OpenWithMedia.copySuffixOf(name, mimeType), context.cacheDir)
      context.contentResolver.openInputStream(uri)?.use { inputStream ->
        FileOutputStream(tempFile).use { outputStream ->
          inputStream.copyTo(outputStream)
        }
      } ?: run {
        tempFile.delete()
        return null
      }
      tempFile
    } catch (e: Exception) {
      Log.w(TAG, "Could not copy $uri", e)
      null
    }
  }

  private fun resolveLocalIdByNameAndSize(context: Context, uri: Uri, mimeType: String): String? {
    val metaProjection = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
    val (displayName, size) =
      try {
        context.contentResolver.query(uri, metaProjection, null, null, null)?.use { cursor ->
          if (!cursor.moveToFirst()) return null
          val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
          val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
          val name = if (nameIdx >= 0) cursor.getString(nameIdx) else null
          val bytes = if (sizeIdx >= 0) cursor.getLong(sizeIdx) else -1L
          if (name.isNullOrBlank() || bytes < 0) return null
          name to bytes
        } ?: return null
      } catch (_: Exception) {
        return null
      }

    val tableUri = when {
      mimeType.startsWith("image/") -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
      mimeType.startsWith("video/") -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
      else -> return null
    }
    return try {
      context.contentResolver
        .query(
          tableUri,
          arrayOf(MediaStore.MediaColumns._ID),
          "${MediaStore.MediaColumns.DISPLAY_NAME}=? AND ${MediaStore.MediaColumns.SIZE}=?",
          arrayOf(displayName, size.toString()),
          "${MediaStore.MediaColumns.DATE_MODIFIED} DESC",
        )?.use { cursor ->
          if (!cursor.moveToFirst()) return null
          val idIndex = cursor.getColumnIndex(MediaStore.MediaColumns._ID)
          if (idIndex < 0) return null
          cursor.getLong(idIndex).toString()
        }
    } catch (_: Exception) {
      null
    }
  }
}
