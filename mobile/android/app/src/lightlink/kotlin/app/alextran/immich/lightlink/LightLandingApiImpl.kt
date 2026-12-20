package app.alextran.immich.lightlink

import android.Manifest
import android.annotation.TargetApi
import android.content.ContentUris
import android.content.ContentValues
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import java.io.File
import java.util.concurrent.Executors

private const val TAG = "LightLanding"

/**
 * The landing of a file received by light on Android (lot VQ3-ANDROID-RX), where [LightLandingPlan] says: the gallery
 * album "Immuch360" (DCIM/Immuch360) for a photo or a video, Download/Immuch360 for any other file; through MediaStore
 * from Android 10, by a file in the public folder with WRITE_EXTERNAL_STORAGE on Android 8 and 9. Never over a file of
 * the same name. The copy runs off the main thread; the library's store keeps its file until Dart deletes the session.
 */
internal class LightLandingApiImpl(private val activity: ComponentActivity) : LightLandingApi {
  private val main = Handler(Looper.getMainLooper())
  private val io = Executors.newSingleThreadExecutor { Thread(it, "light landing") }
  private var sequence = 0

  override fun land(source: String, name: String, mimeType: String, media: Boolean, callback: (Result<LightLanded>) -> Unit) {
    val plan = LightLandingPlan.of(Build.VERSION.SDK_INT, mimeType, media)
    val reply: (LightLanded) -> Unit = { landed -> main.post { callback(Result.success(landed)) } }
    when (plan) {
      is LightLandingPlan.Store -> io.execute { reply(landStore(File(source), name, mimeType, plan)) }
      is LightLandingPlan.Legacy -> withStoragePermission { granted ->
        if (!granted) {
          callback(Result.success(LightLanded(status = LightLandStatus.PERMISSION_DENIED, name = name)))
        } else {
          io.execute { landLegacy(File(source), name, mimeType, plan, reply) }
        }
      }
    }
  }

  /** Android 8 and 9: WRITE_EXTERNAL_STORAGE (declared up to API 32), asked when missing */
  private fun withStoragePermission(then: (Boolean) -> Unit) {
    val permission = Manifest.permission.WRITE_EXTERNAL_STORAGE
    if (ContextCompat.checkSelfPermission(activity, permission) == PackageManager.PERMISSION_GRANTED) {
      then(true)
      return
    }
    lateinit var launcher: ActivityResultLauncher<String>
    launcher = activity.activityResultRegistry.register(
      "immuch360-light-landing-${sequence++}",
      ActivityResultContracts.RequestPermission(),
    ) { granted ->
      launcher.unregister()
      then(granted)
    }
    launcher.launch(permission)
  }

  @TargetApi(Build.VERSION_CODES.Q)
  private fun landStore(source: File, name: String, mimeType: String, plan: LightLandingPlan.Store): LightLanded {
    val resolver = activity.contentResolver
    val collection = when (plan.collection) {
      LightLandingPlan.Collection.IMAGES -> MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
      LightLandingPlan.Collection.VIDEO -> MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
      LightLandingPlan.Collection.DOWNLOADS -> MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
    }
    val folder = "${plan.relativePath}/"
    val taken = HashSet<String>()
    try {
      resolver.query(
        collection,
        arrayOf(MediaStore.MediaColumns.DISPLAY_NAME),
        "${MediaStore.MediaColumns.RELATIVE_PATH} = ?",
        arrayOf(folder),
        null,
      )?.use { cursor ->
        while (cursor.moveToNext()) cursor.getString(0)?.let { taken.add(it) }
      }
    } catch (e: Exception) {
      Log.w(TAG, "The names of $folder could not be read: the store gives a free name itself", e)
    }
    val free = LightLandingPlan.freeName(name) { it in taken }
    var uri: Uri? = null
    return try {
      val values = ContentValues().apply {
        put(MediaStore.MediaColumns.DISPLAY_NAME, free)
        put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
        put(MediaStore.MediaColumns.RELATIVE_PATH, folder)
        put(MediaStore.MediaColumns.IS_PENDING, 1)
      }
      uri = resolver.insert(collection, values) ?: throw IllegalStateException("no row for $free")
      resolver.openOutputStream(uri)!!.use { output -> source.inputStream().use { it.copyTo(output) } }
      resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
      // The name the store kept (it may have made it free itself) and the file's path
      var landedName = free
      var path: String? = null
      resolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.DATA), null, null, null)
        ?.use { cursor ->
          if (cursor.moveToFirst()) {
            landedName = cursor.getString(0) ?: free
            path = cursor.getString(1)
          }
        }
      LightLanded(
        status = LightLandStatus.LANDED,
        name = landedName,
        path = path,
        assetId = if (plan.collection == LightLandingPlan.Collection.DOWNLOADS) null else ContentUris.parseId(uri).toString(),
      )
    } catch (e: Exception) {
      Log.w(TAG, "A received file could not land in ${plan.relativePath}", e)
      uri?.let { runCatching { resolver.delete(it, null, null) } }
      LightLanded(status = LightLandStatus.FAILED, name = name)
    }
  }

  @Suppress("DEPRECATION")
  private fun landLegacy(
    source: File,
    name: String,
    mimeType: String,
    plan: LightLandingPlan.Legacy,
    reply: (LightLanded) -> Unit,
  ) {
    val target = try {
      val folder = File(Environment.getExternalStoragePublicDirectory(plan.publicFolder), LightLandingPlan.FOLDER)
      if (!folder.isDirectory && !folder.mkdirs()) throw IllegalStateException("$folder cannot be made")
      val free = LightLandingPlan.freeName(name) { File(folder, it).exists() }
      File(folder, free).also { file ->
        if (!file.createNewFile()) throw IllegalStateException("$file was taken meanwhile")
        source.inputStream().use { input -> file.outputStream().use { input.copyTo(it) } }
      }
    } catch (e: Exception) {
      Log.w(TAG, "A received file could not land in ${plan.relativePath}", e)
      reply(LightLanded(status = LightLandStatus.FAILED, name = name))
      return
    }
    val media = plan.publicFolder == LightLandingPlan.DCIM
    MediaScannerConnection.scanFile(activity.applicationContext, arrayOf(target.path), arrayOf(mimeType)) { _, uri ->
      reply(
        LightLanded(
          status = LightLandStatus.LANDED,
          name = target.name,
          path = target.path,
          assetId = if (media) uri?.let { ContentUris.parseId(it).toString() } else null,
        ),
      )
    }
  }
}
