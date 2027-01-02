package app.alextran.immich.share

import android.app.Activity
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Immuch360: opens the share sheet for files that Dart has made ready (lib/services/share_files.dart). share_plus 10.1.4
 * copies every file on the main thread first (Share.copyToShareCacheFolder), several GB for a 360° video: this only
 * hands over links, and reads nothing.
 *
 * The files are in the cache folder "share_plus", the one that the file provider share_plus declares lets another app
 * read: to check again when share_plus moves to another version (its flutter_share_file_paths.xml).
 */
class ShareFilesPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
  private var context: Context? = null
  private var activity: Activity? = null
  private var channel: MethodChannel? = null

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    context = binding.applicationContext
    channel = MethodChannel(binding.binaryMessenger, "immuch360/share_files").also { it.setMethodCallHandler(this) }
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    channel?.setMethodCallHandler(null)
    channel = null
    context = null
  }

  override fun onAttachedToActivity(binding: ActivityPluginBinding) {
    activity = binding.activity
  }

  override fun onDetachedFromActivityForConfigChanges() {
    activity = null
  }

  override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
    activity = binding.activity
  }

  override fun onDetachedFromActivity() {
    activity = null
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    if (call.method != "share") {
      result.notImplemented()
      return
    }
    val activity = activity
    if (activity == null) {
      result.error("no_activity", "The window of the app is closed", null)
      return
    }
    try {
      val intent = shareIntent(
        activity,
        paths = requireNotNull(call.argument<List<String>>("paths")),
        mimeType = requireNotNull(call.argument<String>("mimeType")),
      )
      call.argument<String>("text")?.let { intent.putExtra(Intent.EXTRA_TEXT, it) }
      call.argument<String>("subject")?.let { intent.putExtra(Intent.EXTRA_SUBJECT, it) }
      activity.startActivity(Intent.createChooser(intent, null))
      result.success(null)
    } catch (e: Exception) {
      result.error("failed", e.message, null)
    }
  }

  private fun shareIntent(context: Context, paths: List<String>, mimeType: String): Intent {
    val links = paths.map {
      FileProvider.getUriForFile(context, "${context.packageName}.flutter.share_provider", File(it))
    }
    return Intent(if (links.size == 1) Intent.ACTION_SEND else Intent.ACTION_SEND_MULTIPLE).apply {
      type = mimeType
      if (links.size == 1) {
        putExtra(Intent.EXTRA_STREAM, links.first())
      } else {
        putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList<Uri>(links))
      }
      // The right to read follows the links of the clip, to the share sheet and to the app chosen in it
      clipData = ClipData.newRawUri(null, links.first()).apply {
        links.drop(1).forEach { addItem(ClipData.Item(it)) }
      }
      addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
  }
}
