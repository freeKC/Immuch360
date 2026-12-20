package app.alextran.immich.lightlink

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Where a file received by light lands on Android (lot VQ3-ANDROID-RX): Android 8 and 9 (API 26 to 28) by a file in
 * the public folder, Android 10 and later through MediaStore with a relative path; never over a file of the same name
 */
class LightLandingPlanTest {
  @Test
  fun `API 26 to 28, the legacy path, DCIM for photos and videos, Download for any other file`() {
    for (sdk in 26..28) {
      val photo = LightLandingPlan.of(sdk, "image/jpeg", media = true)
      assertEquals(LightLandingPlan.Legacy("DCIM", "DCIM/Immuch360"), photo)
      assertTrue((photo as LightLandingPlan.Legacy).needsPermission)
      assertEquals(LightLandingPlan.Legacy("DCIM", "DCIM/Immuch360"), LightLandingPlan.of(sdk, "video/mp4", media = true))
      assertEquals(LightLandingPlan.Legacy("Download", "Download/Immuch360"), LightLandingPlan.of(sdk, "application/octet-stream", media = false))
    }
  }

  @Test
  fun `API 29 and later, MediaStore, the album Immuch360 for photos and videos, Download Immuch360 for the rest`() {
    for (sdk in listOf(29, 30, 33, 34, 36)) {
      assertEquals(
        LightLandingPlan.Store(LightLandingPlan.Collection.IMAGES, "DCIM/Immuch360"),
        LightLandingPlan.of(sdk, "image/heic", media = true),
      )
      assertEquals(
        LightLandingPlan.Store(LightLandingPlan.Collection.VIDEO, "DCIM/Immuch360"),
        LightLandingPlan.of(sdk, "video/quicktime", media = true),
      )
      assertEquals(
        LightLandingPlan.Store(LightLandingPlan.Collection.DOWNLOADS, "Download/Immuch360"),
        LightLandingPlan.of(sdk, "application/octet-stream", media = false),
      )
    }
  }

  @Test
  fun `a settings json is a plain file whatever its type says, since the content decides media`() {
    assertEquals(
      LightLandingPlan.Store(LightLandingPlan.Collection.DOWNLOADS, "Download/Immuch360"),
      LightLandingPlan.of(34, "application/json", media = false),
    )
  }

  @Test
  fun `never over a file of the same name, a free name beside it`() {
    val taken = mutableSetOf("photo.jpg", "photo (1).jpg", "notes", "archive.tar.gz")
    assertEquals("new.jpg", LightLandingPlan.freeName("new.jpg") { it in taken })
    assertEquals("photo (2).jpg", LightLandingPlan.freeName("photo.jpg") { it in taken })
    assertEquals("notes (1)", LightLandingPlan.freeName("notes") { it in taken })
    assertEquals("archive.tar (1).gz", LightLandingPlan.freeName("archive.tar.gz") { it in taken })
    assertEquals("evil.jpg", LightLandingPlan.freeName("../../evil.jpg") { it in taken })
    assertEquals("received", LightLandingPlan.freeName("  ") { it in taken })
  }
}
