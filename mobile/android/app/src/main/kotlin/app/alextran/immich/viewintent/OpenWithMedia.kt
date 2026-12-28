package app.alextran.immich.viewintent

/**
 * Immuch360: what a photo or a video handed over by another app ("Open with" in a file browser) opens as, by the
 * type the other app gave and the name of the file. The intent filters of the phone flavour
 * (src/phone/AndroidManifest.xml) offer the app for the same extensions, and OpenWithManifestTest checks that both
 * name the same ones.
 *
 * A file browser of a TV box often gives a plain file path, with no type or with application/octet-stream when it
 * does not know the extension (the raw files of 360° cameras): the extension decides then, in any letter case. A type
 * of its own (image/..., video/...) is taken as it is, unless the extension names the other family (image/jpeg for a
 * .mp4): the extension wins then. Anything else (audio, documents, folders) is no photo nor video.
 */
object OpenWithMedia {
  /**
   * The videos the app plays, by extension, with the type its players are given: the containers of Media3, and the
   * raw videos of 360° cameras, which are MP4 files under names of their own (Insta360 .insv, DJI .osv, GoPro .360).
   * Not .wmv (Windows Media, which Media3 does not read).
   */
  val videoTypes: Map<String, String> =
    linkedMapOf(
      "mp4" to "video/mp4",
      "m4v" to "video/mp4",
      "mov" to "video/quicktime",
      "3gp" to "video/3gpp",
      "mkv" to "video/x-matroska",
      "webm" to "video/webm",
      "avi" to "video/x-msvideo",
      "ts" to "video/mp2t",
      "mts" to "video/mp2t",
      "m2ts" to "video/mp2t",
      "mpg" to "video/mpeg",
      "mpeg" to "video/mpeg",
      "insv" to "video/mp4",
      "osv" to "video/mp4",
      "360" to "video/mp4",
    )

  /**
   * The photos the viewer shows, by extension: what the platform decodes, TIFF (decoded in Dart), DNG, and the photos
   * of 360° cameras (Insta360 .insp, a JPEG of two lenses; GoPro MAX 2 .36p, an equirectangular JPEG)
   */
  val photoTypes: Map<String, String> =
    linkedMapOf(
      "jpg" to "image/jpeg",
      "jpeg" to "image/jpeg",
      "png" to "image/png",
      "webp" to "image/webp",
      "gif" to "image/gif",
      "bmp" to "image/bmp",
      "heic" to "image/heic",
      "heif" to "image/heif",
      "avif" to "image/avif",
      "tif" to "image/tiff",
      "tiff" to "image/tiff",
      "dng" to "image/x-adobe-dng",
      "insp" to "image/jpeg",
      "36p" to "image/jpeg",
    )

  /** Types that say nothing of the content: the extension decides */
  private val unknownTypes = setOf("*/*", "application/octet-stream", "application/unknown", "binary/octet-stream")

  /** The extension of [name] in lower case, empty when it has none */
  fun extensionOf(name: String?): String {
    if (name == null) return ""
    val base = name.substringAfterLast('/')
    val dot = base.lastIndexOf('.')
    return if (dot < 0 || dot == base.length - 1) "" else base.substring(dot + 1).lowercase()
  }

  /** The type of [name] by its extension, null when it is no photo nor video of the lists above */
  fun typeOfName(name: String?): String? {
    val extension = extensionOf(name)
    return videoTypes[extension] ?: photoTypes[extension]
  }

  /**
   * The type to open the file with: [givenType] when it names a photo or a video (its parameters dropped) of the
   * family the extension of [name] names, or of any family when the extension names none; the type of the extension
   * when the given one is of the other family (a sender that took a video for a photo, or the reverse: the photo
   * decoder given a video shows nothing). When it says nothing of the content (none, star slash star,
   * application/octet-stream), the type of [name] by its extension. Null for anything else: a document, a sound, a
   * folder, an unknown extension.
   */
  fun typeOf(givenType: String?, name: String?): String? {
    val type = givenType?.substringBefore(';')?.trim()?.lowercase().orEmpty()
    if (type.startsWith("image/") || type.startsWith("video/")) {
      val byName = typeOfName(name)
      if (byName != null && byName.substringBefore('/') != type.substringBefore('/')) {
        return byName
      }
      // A wildcard says only the family: the extension gives the type when it is of the same family
      return if (type.endsWith("/*") && byName != null) byName else type
    }
    if (type.isEmpty() || type in unknownTypes) {
      return typeOfName(name)
    }
    return null
  }

  fun isMediaType(type: String?): Boolean = type != null && (type.startsWith("image/") || type.startsWith("video/"))

  /**
   * The id of the photo or video in the media store of the device that a content link names, null when it names
   * none: a link of the media store itself (content://media/external/video/media/42), or a document of the media
   * documents provider (video:42) or of the downloads provider when it is a media store id (msf:42). The link of
   * another app's provider never names one, though its last part may be a number.
   */
  fun mediaStoreIdOf(authority: String?, lastSegment: String?, documentId: String?): String? {
    return when (authority) {
      "media" -> lastSegment?.toLongOrNull()?.takeIf { it >= 0 }?.toString()
      "com.android.providers.media.documents" -> documentId?.substringAfter(':', "")?.toLongOrNull()?.toString()
      "com.android.providers.downloads.documents" ->
        documentId?.takeIf { it.startsWith("msf:") }?.substringAfter(':')?.toLongOrNull()?.toString()
      else -> null
    }
  }

  /**
   * The name of a temporary copy of a file named [name] of [type]: view_intent_ (the prefix the app cleans up), then
   * its own extension, which tells the raw files of 360° cameras apart, else the one of its type
   */
  fun copySuffixOf(name: String?, type: String): String {
    val extension = extensionOf(name)
    if (extension.isNotEmpty() && typeOfName(name) != null) return ".$extension"
    val byType = (videoTypes.entries + photoTypes.entries).firstOrNull { it.value == type }?.key
    return if (byType == null) "" else ".$byType"
  }
}
