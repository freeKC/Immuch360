package com.shoutsocial.share_handler

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.util.Log
import android.webkit.MimeTypeMap

import androidx.annotation.NonNull
import androidx.core.app.Person
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.*
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

private const val kEventsChannel = "com.shoutsocial.share_handler/sharedMediaStream"

// Immuch360: "reading", "idle" and "unreadable" (ShareReading), for the waiting state of the app
private const val kReadingChannel = "com.shoutsocial.share_handler/reading"

/** ShareHandlerPlugin */
class ShareHandlerPlugin : FlutterPlugin, Messages.ShareHandlerApi, EventChannel.StreamHandler, ActivityAware,
  PluginRegistry.NewIntentListener {
  private var eventChannel: EventChannel? = null
  private var eventSink: EventChannel.EventSink? = null

  // Immuch360: the shares are read, their files copied, on a thread of their own, never on the main thread. The thread
  // starts with the first share: the engine of a background run has none
  private val mainHandler = Handler(Looper.getMainLooper())
  private val copies: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
    Thread(runnable, "ShareHandlerCopy").apply { isDaemon = true }
  }
  private val intake = ShareIntake<Intent, Messages.SharedMedia>(
    background = copies,
    main = { action -> mainHandler.post(action) },
    read = this::mediaFromIntent,
    emit = { media ->
      val sink = eventSink
      if (sink != null) {
        sink.success(media.toMap())
      } else {
        Log.w("TAG", "EventSink is not available")
      }
    },
  )

  private var binding: ActivityPluginBinding? = null
  private lateinit var applicationContext: Context

  override fun onAttachedToEngine(@NonNull flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
    applicationContext = flutterPluginBinding.applicationContext

    val messenger = flutterPluginBinding.binaryMessenger
    Messages.ShareHandlerApi.setup(messenger, this)

    eventChannel = EventChannel(messenger, kEventsChannel)
    eventChannel?.setStreamHandler(this)

    EventChannel(messenger, kReadingChannel).setStreamHandler(object : EventChannel.StreamHandler {
      override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        intake.listener = events?.let { sink -> { state -> sink.success(state.event) } }
      }

      override fun onCancel(arguments: Any?) {
        intake.listener = null
      }
    })
  }

  override fun onDetachedFromEngine(@NonNull binding: FlutterPlugin.FlutterPluginBinding) {
    Messages.ShareHandlerApi.setup(binding.binaryMessenger, null)
    EventChannel(binding.binaryMessenger, kReadingChannel).setStreamHandler(null)
    intake.close()
    copies.shutdown()
  }

//  override fun getInitialSharedMedia(result: Result<SharedMedia>?) {
//    result?.let { _result -> {
//      initialMedia?.let { _media -> _result.success(_media) }
//    } }
//  }

//  override fun recordSentMessage(media: SharedMedia) {
//    val packageName = applicationContext.packageName
//    val shortcutTarget = "$packageName.dynamic_share_target"
//    val shortcutBuilder = ShortcutInfoCompat.Builder(applicationContext, media.conversationIdentifier ?: "").setShortLabel(media.speakableGroupName ?: "Unknown")
//      .setIsConversation()
//      .setCategories(setOf(shortcutTarget))
//      .setIntent(Intent(Intent.ACTION_DEFAULT))
//      .setLongLived(true)
//
//    val personBuilder = Person.Builder()
//      .setKey(media.conversationIdentifier)
//      .setName(media.speakableGroupName)
//
//    media.imageFilePath?.let {
//      val bitmap = BitmapFactory.decodeFile(it)
//      val icon = IconCompat.createWithAdaptiveBitmap(bitmap)
//      shortcutBuilder.setIcon(icon)
//      personBuilder.setIcon(icon)
//    }
//
//    val person = personBuilder.build()
//    shortcutBuilder.setPerson(person)
//
//    val shortcut = shortcutBuilder.build()
//
//    ShortcutManagerCompat.addDynamicShortcuts(applicationContext, listOf(shortcut))
//  }

  override fun getInitialSharedMedia(result: Messages.Result<Messages.SharedMedia>?) {
    // Immuch360: answered once the share that started the app is read
    intake.initialMedia { media -> result?.success(media) }
  }

  override fun recordSentMessage(media: Messages.SharedMedia) {
    val packageName = applicationContext.packageName
    val intent = Intent(applicationContext, Class.forName("$packageName.MainActivity")).apply {
      action = Intent.ACTION_SEND
      putExtra("conversationIdentifier", media.conversationIdentifier)
    }
    val shortcutTarget = "$packageName.dynamic_share_target"
    val shortcutBuilder = ShortcutInfoCompat.Builder(applicationContext, media.conversationIdentifier ?: "")
      .setShortLabel(media.speakableGroupName ?: "Unknown")
      .setIsConversation()
      .setCategories(setOf(shortcutTarget))
      .setIntent(intent)
      .setLongLived(true)

    val personBuilder = Person.Builder()
      .setKey(media.conversationIdentifier)
      .setName(media.speakableGroupName)

    media.imageFilePath?.let {
      val bitmap = BitmapFactory.decodeFile(it)
      val icon = IconCompat.createWithAdaptiveBitmap(bitmap)
      shortcutBuilder.setIcon(icon)
      personBuilder.setIcon(icon)
    }

    val person = personBuilder.build()
    shortcutBuilder.setPerson(person)

    val shortcut = shortcutBuilder.build()

    ShortcutManagerCompat.addDynamicShortcuts(applicationContext, listOf(shortcut))
  }

  override fun resetInitialSharedMedia() {
    intake.resetInitialMedia()
  }

  override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
    eventSink = events
  }

  override fun onCancel(arguments: Any?) {
    eventSink = null
  }

  override fun onAttachedToActivity(binding: ActivityPluginBinding) {
    this.binding = binding
    binding.addOnNewIntentListener(this)
    val flags: Int = binding.activity.intent.flags
    if ((flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) {
      // The activity was launched from history
      Log.w("TAG", "Handle skip: The activity was launched from history")
    } else {
      handleIntent(binding.activity.intent, true)
    }
  }

  override fun onDetachedFromActivityForConfigChanges() {
    binding?.removeOnNewIntentListener(this)
  }

  override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
    this.binding = binding
    binding.addOnNewIntentListener(this)
  }

  override fun onDetachedFromActivity() {
    binding?.removeOnNewIntentListener(this)
  }

  override fun onNewIntent(intent: Intent): Boolean {
    handleIntent(intent, false)
    return false
  }

  // Immuch360: only looks at what the intent is; reading it is the work of the intake's thread
  private fun handleIntent(intent: Intent, initial: Boolean) {
    val shared = intent.action == Intent.ACTION_SEND || intent.action == Intent.ACTION_SEND_MULTIPLE
    if (shared || conversationIdentifier(intent) != null) {
      // A copy: the activity and the engine read the extras of the intent on the main thread meanwhile
      intake.take(Intent(intent), initial)
    }
  }

  private fun conversationIdentifier(intent: Intent): String? =
    intent.getStringExtra("android.intent.extra.shortcut.ID") ?: intent.getStringExtra("conversationIdentifier")

  // Immuch360: off the main thread. A file that cannot be read is counted and leaves the others of its share
  private fun mediaFromIntent(intent: Intent): ReadShare<Messages.SharedMedia> {
    var unreadable = 0
    val attachments = urisFromIntent(intent).mapNotNull { uri ->
      val attachment = try {
        attachmentForUri(uri)
      } catch (e: Exception) {
        Log.e("TAG", "Error parsing attachments", e)
        null
      }
      if (attachment == null) {
        unreadable++
      }
      attachment
    }

    val text: String? = when (intent.action) {
      Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE -> intent.getStringExtra(Intent.EXTRA_TEXT)
      else -> null
    }
    val conversationIdentifier = conversationIdentifier(intent)
    if (attachments.isEmpty() && text == null && conversationIdentifier == null) {
      return ReadShare(null, unreadable)
    }

    val mediaBuilder = Messages.SharedMedia.Builder()
    if (attachments.isNotEmpty()) {
      mediaBuilder.setAttachments(attachments)
    }
    text?.let { mediaBuilder.setContent(it) }
    conversationIdentifier?.let { mediaBuilder.setConversationIdentifier(it) }
    return ReadShare(mediaBuilder.build(), unreadable)
  }

  @Suppress("DEPRECATION")
  private fun urisFromIntent(intent: Intent): List<Uri> = when (intent.action) {
    Intent.ACTION_SEND -> listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
    Intent.ACTION_SEND_MULTIPLE ->
      intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.filterNotNull() ?: emptyList()
    else -> emptyList()
  }

  private fun attachmentForUri(uri: Uri): Messages.SharedAttachment? {
    val contentResolver = applicationContext.contentResolver

    // Obtain the MIME type of the URI
    val mimeType = contentResolver.getType(uri)

    // Get the absolute path from the URI
    val path = FileDirectory.getAbsolutePath(applicationContext, uri) ?: return null

    val file = File(path)

    // Check if the file name has an extension
    // Immuch360: and that the file is there. For a document of the main storage (a share from the system's Files app)
    // the path is a guess inside this app's own folder: the content is copied from the URI below instead
    // A copy just made, whose name has no extension, is not copied a second time under that same name
    if (file.canRead() && (file.extension.isNotEmpty() || isSharedCopy(applicationContext.cacheDir, file))) {
      // File has an extension; use it directly
      val type = getAttachmentType(mimeType)
      return Messages.SharedAttachment.Builder()
        .setPath(file.absolutePath)
        .setType(type)
        .build()
    } else {
      // File does not have an extension; copy it to cache with the correct extension

      // Obtain the file name from the URI, including extension
      val fileName = getFileNameFromUri(contentResolver, uri, mimeType) ?: return null

      // Copy the contents from the URI to a new file in the cache directory with the correct file name
      val newFile = copyFile(contentResolver, uri, fileName) ?: return null

      // Determine the attachment type using the MIME type
      val type = getAttachmentType(mimeType)

      // Return the attachment with the path to the copied file
      return Messages.SharedAttachment.Builder()
        .setPath(newFile.absolutePath)
        .setType(type)
        .build()
    }
  }

  // Function to get the file name from the URI
  private fun getFileNameFromUri(contentResolver: ContentResolver, uri: Uri, mimeType: String?): String? {
    var fileName: String? = null
    val cursor = contentResolver.query(uri, null, null, null, null)
    cursor?.use { c ->
      if (c.moveToFirst()) {
        val nameIndex = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
        if (nameIndex != -1) {
          // Immuch360: never outside the folder of the copies
          fileName = sharedFileName(c.getString(nameIndex))
        }
      }
    }

    // If the file name couldn't be obtained, generate one
    if (fileName == null) {
      fileName = "file_${System.currentTimeMillis()}"
      // Add extension if possible
      mimeType?.let {
        val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(it)
        if (extension != null) {
          fileName += ".$extension"
        }
      }
    }

    return fileName
  }

  // Function to copy the file content from the URI to a file of that name
  private fun copyFile(contentResolver: ContentResolver, uri: Uri, fileName: String): File? {
    return try {
      copyShared(applicationContext.cacheDir, fileName) { contentResolver.openInputStream(uri) }
    } catch (e: Exception) {
      Log.e("TAG", "Error copying a shared file", e)
      null
    }
  }

  // Function to determine the attachment type using the MIME type
  private fun getAttachmentType(mimeType: String?): Messages.SharedAttachmentType {
    return when {
      mimeType?.startsWith("image") == true -> Messages.SharedAttachmentType.image
      mimeType?.startsWith("video") == true -> Messages.SharedAttachmentType.video
      mimeType?.startsWith("audio") == true -> Messages.SharedAttachmentType.audio
      else -> Messages.SharedAttachmentType.file
    }
  }
}
