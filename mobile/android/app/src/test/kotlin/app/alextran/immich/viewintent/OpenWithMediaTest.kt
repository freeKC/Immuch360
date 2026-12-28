package app.alextran.immich.viewintent

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What a photo or a video handed over by another app ("Open with") opens as, by its type and its name */
class OpenWithMediaTest {
  @Test
  fun theListsAreThoseTheManifestOffers() {
    assertEquals(OpenWithManifestTest.VIDEOS, OpenWithMedia.videoTypes.keys.toList())
    assertEquals(OpenWithManifestTest.PHOTOS, OpenWithMedia.photoTypes.keys.toList())
    assertTrue(OpenWithMedia.videoTypes.values.all { it.startsWith("video/") })
    assertTrue(OpenWithMedia.photoTypes.values.all { it.startsWith("image/") })
  }

  @Test
  fun aTypeOfItsOwnIsTakenAsItIs() {
    assertEquals("video/mp4", OpenWithMedia.typeOf("video/mp4", "flat.mp4"))
    assertEquals("video/x-matroska", OpenWithMedia.typeOf("video/x-matroska", "clip.mkv"))
    assertEquals("image/jpeg", OpenWithMedia.typeOf("image/jpeg", "photo.jpg"))
    // Its parameters dropped, in lower case
    assertEquals("video/mp4", OpenWithMedia.typeOf("Video/MP4; codecs=avc1", "flat.mp4"))
    // A name that says something else does not change it, nor a missing one
    assertEquals("video/mp4", OpenWithMedia.typeOf("video/mp4", "clip.insv"))
    assertEquals("image/png", OpenWithMedia.typeOf("image/png", null))
  }

  @Test
  fun noTypeOrOneThatSaysNothingIsDecidedByTheExtension() {
    for (given in listOf(null, "", "*/*", "application/octet-stream", "application/unknown", "binary/octet-stream")) {
      assertEquals("given $given", "video/x-matroska", OpenWithMedia.typeOf(given, "clip.mkv"))
      assertEquals("given $given", "video/mp4", OpenWithMedia.typeOf(given, "VID_20240101_120000_00_001.insv"))
      assertEquals("given $given", "video/mp4", OpenWithMedia.typeOf(given, "DJI_0001.osv"))
      assertEquals("given $given", "video/mp4", OpenWithMedia.typeOf(given, "GS010001.360"))
      assertEquals("given $given", "image/jpeg", OpenWithMedia.typeOf(given, "IMG_20240101_120000_00_001.insp"))
      assertEquals("given $given", "image/x-adobe-dng", OpenWithMedia.typeOf(given, "RAW.dng"))
      assertNull("given $given", OpenWithMedia.typeOf(given, "song.mp3"))
      assertNull("given $given", OpenWithMedia.typeOf(given, "doc.pdf"))
      assertNull("given $given", OpenWithMedia.typeOf(given, "old.wmv"))
      assertNull("given $given", OpenWithMedia.typeOf(given, "Movies"))
      assertNull("given $given", OpenWithMedia.typeOf(given, null))
    }
  }

  @Test
  fun theExtensionIsReadInAnyLetterCase() {
    assertEquals("video/x-matroska", OpenWithMedia.typeOf(null, "clip.MKV"))
    assertEquals("video/mp4", OpenWithMedia.typeOf(null, "flat.Mp4"))
    assertEquals("video/mp4", OpenWithMedia.typeOf(null, "VID_1.InSv"))
    assertEquals("image/heic", OpenWithMedia.typeOf(null, "IMG_1.HEIC"))
    assertEquals("image/jpeg", OpenWithMedia.typeOf("application/octet-stream", "pano.JPeG"))
  }

  @Test
  fun aPathWithSpacesDotsAndOtherLettersKeepsItsExtension() {
    val path = "/storage/1234-ABCD/Vidéos/Été 2024.12.25/Ça tourne à Noël.v2.MKV"
    assertEquals("mkv", OpenWithMedia.extensionOf(path))
    assertEquals("video/x-matroska", OpenWithMedia.typeOf(null, path.substringAfterLast('/')))
    assertEquals("", OpenWithMedia.extensionOf("/storage/emulated/0/Movies/"))
    assertEquals("", OpenWithMedia.extensionOf("/storage/emulated/0/x.mp4/README"))
    assertEquals("", OpenWithMedia.extensionOf("name."))
  }

  @Test
  fun aWildcardOfTheFamilyTakesTheTypeOfTheExtension() {
    assertEquals("video/x-matroska", OpenWithMedia.typeOf("video/*", "clip.mkv"))
    assertEquals("image/heic", OpenWithMedia.typeOf("image/*", "IMG.heic"))
    // No extension of the lists: the wildcard stays
    assertEquals("image/*", OpenWithMedia.typeOf("image/*", null))
    assertEquals("video/*", OpenWithMedia.typeOf("video/*", "clip.wmv"))
  }

  @Test
  fun aTypeOfTheOtherFamilyThanTheExtensionGivesWayToTheExtension() {
    assertEquals("video/mp4", OpenWithMedia.typeOf("image/jpeg", "flat.mp4"))
    assertEquals("image/jpeg", OpenWithMedia.typeOf("video/mp4", "flat.jpg"))
    assertEquals("video/x-matroska", OpenWithMedia.typeOf("image/png", "/sdcard/Movies/Clip.MKV"))
    assertEquals("video/mp4", OpenWithMedia.typeOf("image/jpeg", "VID_20241230_101500_00_001.insv"))
    assertEquals("image/jpeg", OpenWithMedia.typeOf("video/mp4", "IMG_20241230_101500_00_001.insp"))
    // A wildcard of the other family too
    assertEquals("image/jpeg", OpenWithMedia.typeOf("video/*", "photo.jpg"))
    assertEquals("video/mp4", OpenWithMedia.typeOf("image/*", "flat.mp4"))
    // A type of the same family is the sender's own, and an extension of no list changes nothing
    assertEquals("video/quicktime", OpenWithMedia.typeOf("video/quicktime", "flat.mp4"))
    assertEquals("image/jpeg", OpenWithMedia.typeOf("image/jpeg", "photo.unknown"))
    assertEquals("video/mp4", OpenWithMedia.typeOf("video/mp4", "song.mp3"))
  }

  @Test
  fun anythingElseIsNoPhotoNorVideo() {
    assertNull(OpenWithMedia.typeOf("audio/mpeg", "song.mp3"))
    // A sound in an MP4 file stays a sound
    assertNull(OpenWithMedia.typeOf("audio/mp4", "voice.mp4"))
    assertNull(OpenWithMedia.typeOf("application/pdf", "doc.pdf"))
    assertNull(OpenWithMedia.typeOf("application/zip", "archive.zip"))
    assertNull(OpenWithMedia.typeOf("vnd.android.document/directory", "Movies"))
    assertNull(OpenWithMedia.typeOf("text/plain", "notes.txt"))
    assertFalse(OpenWithMedia.isMediaType(null))
    assertFalse(OpenWithMedia.isMediaType("application/octet-stream"))
    assertTrue(OpenWithMedia.isMediaType("video/mp4"))
    assertTrue(OpenWithMedia.isMediaType("image/jpeg"))
  }

  @Test
  fun onlyTheMediaStoreAndItsDocumentProvidersNameAnAssetOfTheDevice() {
    assertEquals("42", OpenWithMedia.mediaStoreIdOf("media", "42", null))
    assertEquals("42", OpenWithMedia.mediaStoreIdOf("com.android.providers.media.documents", null, "video:42"))
    assertEquals("42", OpenWithMedia.mediaStoreIdOf("com.android.providers.downloads.documents", null, "msf:42"))
    // A downloads document of its own, not of the media store
    assertNull(OpenWithMedia.mediaStoreIdOf("com.android.providers.downloads.documents", null, "17"))
    // A file browser's link ending with a number, an external storage document
    assertNull(OpenWithMedia.mediaStoreIdOf("com.example.files", "1234", null))
    assertNull(OpenWithMedia.mediaStoreIdOf("com.android.externalstorage.documents", null, "primary:DCIM/1234"))
    assertNull(OpenWithMedia.mediaStoreIdOf("media", "clip.mkv", null))
    assertNull(OpenWithMedia.mediaStoreIdOf(null, "42", null))
  }

  @Test
  fun aCopyKeepsTheExtensionOfTheNameElseTheOneOfItsType() {
    assertEquals(".insv", OpenWithMedia.copySuffixOf("VID_1.insv", "video/mp4"))
    assertEquals(".mkv", OpenWithMedia.copySuffixOf("clip.MKV", "video/x-matroska"))
    assertEquals(".mp4", OpenWithMedia.copySuffixOf(null, "video/mp4"))
    assertEquals(".jpg", OpenWithMedia.copySuffixOf("noextension", "image/jpeg"))
    assertEquals("", OpenWithMedia.copySuffixOf(null, "video/x-unknown"))
  }
}
