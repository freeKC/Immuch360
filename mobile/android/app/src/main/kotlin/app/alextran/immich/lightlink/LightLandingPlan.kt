package app.alextran.immich.lightlink

/**
 * Where a file received by light lands on Android (lot VQ3-ANDROID-RX; plan of 17 December 2026, D10), pure so that it
 * is tested on the JVM (LightLandingPlanTest): a photo or a video to the gallery album "Immuch360" (DCIM/Immuch360), any
 * other file to Download/Immuch360. From Android 10 (API 29) through MediaStore with a relative path; on Android 8 and 9
 * (API 26 to 28, the app's minSdk is 26), which have neither MediaStore.Downloads nor relative paths, by a file in the
 * public folder, with WRITE_EXTERNAL_STORAGE (declared up to API 32), then the media scanner. Never over a file of the
 * same name: a free name is taken beside it, as the Dart side's lightFreeName does.
 */
sealed interface LightLandingPlan {
  /** The folder under the shared storage: DCIM/Immuch360 or Download/Immuch360 */
  val relativePath: String

  /** Android 10 and later: a row of [collection] with RELATIVE_PATH, written while IS_PENDING */
  data class Store(val collection: Collection, override val relativePath: String) : LightLandingPlan

  /** Android 8 and 9: a file under Environment.getExternalStoragePublicDirectory([publicFolder])/Immuch360 */
  data class Legacy(val publicFolder: String, override val relativePath: String) : LightLandingPlan {
    /** WRITE_EXTERNAL_STORAGE is asked first */
    val needsPermission: Boolean get() = true
  }

  enum class Collection { IMAGES, VIDEO, DOWNLOADS }

  companion object {
    const val FOLDER = "Immuch360"

    /** Environment.DIRECTORY_DCIM and DIRECTORY_DOWNLOADS, copied for the JVM tests */
    const val DCIM = "DCIM"
    const val DOWNLOADS = "Download"

    /** Android 10, the first with MediaStore.Downloads and RELATIVE_PATH */
    const val FIRST_STORE_SDK = 29

    /** Where a file of [mimeType] lands on a device of [sdkInt]; [media] is decided by the content (Dart side) */
    fun of(sdkInt: Int, mimeType: String, media: Boolean): LightLandingPlan {
      val folder = if (media) DCIM else DOWNLOADS
      val relativePath = "$folder/$FOLDER"
      if (sdkInt < FIRST_STORE_SDK) return Legacy(folder, relativePath)
      val collection = when {
        !media -> Collection.DOWNLOADS
        mimeType.startsWith("video/") -> Collection.VIDEO
        else -> Collection.IMAGES
      }
      return Store(collection, relativePath)
    }

    /**
     * [name], or the first of "name (1).ext", "name (2).ext" ... that [taken] does not hold; a name with a path is
     * reduced to its last part (the library already made it safe, this is a second guard)
     */
    fun freeName(name: String, taken: (String) -> Boolean): String {
      val base = name.substringAfterLast('/').substringAfterLast('\\').trim().ifEmpty { "received" }
      if (!taken(base)) return base
      val dot = base.lastIndexOf('.')
      val stem = if (dot > 0) base.substring(0, dot) else base
      val extension = if (dot > 0) base.substring(dot) else ""
      var n = 1
      while (true) {
        val candidate = "$stem ($n)$extension"
        if (!taken(candidate)) return candidate
        n++
      }
    }
  }
}
