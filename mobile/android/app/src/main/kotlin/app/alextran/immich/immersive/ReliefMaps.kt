package app.alextran.immich.immersive

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import app.alextran.immich.core.HttpClientManager
import app.alextran.immich.relief.ReliefJob
import app.alextran.immich.relief.ReliefMapOutcome
import app.alextran.immich.relief.ReliefPhoto
import app.alextran.immich.relief.ReliefRequest
import java.io.File
import java.io.IOException
import okhttp3.OkHttpClient
import okhttp3.Request

/**
 * The maps of a folder converted to AI relief in one go from the 2D panel of the Meta Quest (issue 19): Flutter asks
 * for one photo at a time ([make]) and the next once answered, then [end] at the end of the batch. A relief job of its
 * own, apart from the viewer's (relief/ReliefJob.kt, makeMap): the photo downloaded on the thread of the relief from
 * the URL Flutter gives (the media bridge of a share), decoded upright as the viewer decodes a relief photo
 * ([ImmersiveMedia.decodeForRelief], so the map is the one the viewer would make), the map written to the relief cache
 * of the app, where the viewer finds it. One photo in memory at a time, freed before the pass of the model; the model
 * stays open between the photos and is closed by [end]. Main thread only.
 */
internal object ReliefMaps {
  private val mainHandler = Handler(Looper.getMainLooper())
  private var job: ReliefJob? = null
  private var thermal: ThermalWatch? = null

  private val httpClient: OkHttpClient by lazy {
    // The same session as the rest of the app, without the cache of the API answers (originals are large)
    HttpClientManager.getClient().newBuilder().cache(null).build()
  }

  /**
   * The map of the photo at [url], whose relief [depthRelief] describes (the depthRelief JSON of the viewer, the same
   * key of the cache), told to [callback] as the name of its outcome (see [ReliefMapOutcome]), followed by ": " and
   * the message of a failure when there is one.
   */
  fun make(context: Context, url: String, depthRelief: String, callback: (Result<String>) -> Unit) {
    val spec = (StereoPhotoKind.parse(depthRelief) as? StereoPhotoKind.DepthRelief)?.spec
    if (spec == null) {
      Log.w(TAG, "relief map refused: not a depthRelief request this build reads")
      callback(Result.success(ReliefMapOutcome.FAILED.wire + ": not a relief request"))
      return
    }
    HttpClientManager.initialize(context)
    val current = job ?: newJob(context)
    val request =
      ReliefRequest(File(spec.model), spec.modelSize, spec.modelId, spec.cacheKey, spec.parallax, spec.convergence)
    current.makeMap(request, photo = { read(url, spec.quarterTurns) }) { outcome, detail ->
      callback(Result.success(if (detail.isEmpty()) outcome.wire else "${outcome.wire}: $detail"))
    }
  }

  /** The end of a batch, or its pause while the viewer shows a photo: the model is closed and its memory given back */
  fun end() {
    job?.let {
      it.stopMaps()
      it.close()
      Log.i(TAG, "relief maps of a folder: job closed")
    }
    job = null
    thermal?.stop()
    thermal = null
  }

  private fun newJob(context: Context): ReliefJob {
    val watch = ThermalWatch(context) { status -> job?.onThermalStatus(status) }
    watch.start()
    thermal = watch
    return ReliefHost.newJob(context.applicationContext, mainHandler, watch).also { job = it }
  }

  /** The photo at [url], upright, on the thread of the relief; null when it does not decode */
  private fun read(url: String, quarterTurns: Int): ReliefPhoto? {
    val bytes =
      httpClient.newCall(Request.Builder().url(url).build()).execute().use { response ->
        if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
        response.body?.bytes() ?: throw IOException("empty response")
      }
    val bitmap = ImmersiveMedia.decodeForRelief(bytes, quarterTurns) ?: return null
    return BitmapReliefPhoto(bitmap)
  }
}
