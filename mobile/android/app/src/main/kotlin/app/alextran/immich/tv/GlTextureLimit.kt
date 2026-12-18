package app.alextran.immich.tv

import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.GLES20
import android.util.Log

private const val TAG = "GlTextureLimit"

/**
 * The largest texture side the GL of this device takes (GL_MAX_TEXTURE_SIZE), read in an ES 2 context of its own on a
 * 1 x 1 pbuffer, which is gone afterwards; null when it could not be read. The 360° viewer of a TV that is not low on
 * memory decodes its photos at 8192 pixels only where this says 8192 or more. The display stays initialised: it is the
 * one Flutter draws with.
 */
internal fun readGlMaxTextureSize(): Int? {
  val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
  val version = IntArray(2)
  if (display == EGL14.EGL_NO_DISPLAY || !EGL14.eglInitialize(display, version, 0, version, 1)) {
    Log.w(TAG, "no EGL display")
    return null
  }
  val attributes = intArrayOf(
    EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
    EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT,
    EGL14.EGL_NONE,
  )
  val configs = arrayOfNulls<EGLConfig>(1)
  val count = IntArray(1)
  if (!EGL14.eglChooseConfig(display, attributes, 0, configs, 0, 1, count, 0) || count[0] == 0) {
    Log.w(TAG, "no EGL config with a pbuffer")
    return null
  }
  val config = configs[0]
  val context = EGL14.eglCreateContext(
    display,
    config,
    EGL14.EGL_NO_CONTEXT,
    intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE),
    0,
  )
  if (context == EGL14.EGL_NO_CONTEXT) {
    Log.w(TAG, "no ES 2 context")
    return null
  }
  val size = intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE)
  val surface = EGL14.eglCreatePbufferSurface(display, config, size, 0)
  try {
    if (surface == EGL14.EGL_NO_SURFACE || !EGL14.eglMakeCurrent(display, surface, surface, context)) {
      Log.w(TAG, "the ES 2 context could not be made current")
      return null
    }
    val value = IntArray(1)
    GLES20.glGetIntegerv(GLES20.GL_MAX_TEXTURE_SIZE, value, 0)
    val limit = glMaxTextureSize(value[0], GLES20.glGetError())
    Log.i(TAG, "GL_MAX_TEXTURE_SIZE $limit (${GLES20.glGetString(GLES20.GL_RENDERER)})")
    return limit
  } finally {
    EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
    if (surface != EGL14.EGL_NO_SURFACE) {
      EGL14.eglDestroySurface(display, surface)
    }
    EGL14.eglDestroyContext(display, context)
    EGL14.eglReleaseThread()
  }
}

/** Pure part, unit tested: [value] as glGetIntegerv wrote it, null when the call failed ([glError]) or wrote nothing */
internal fun glMaxTextureSize(value: Int, glError: Int): Int? =
  if (glError == GLES20.GL_NO_ERROR && value > 0) value else null

/**
 * The GL texture limit [TvApiImpl.deviceInfo] gives: read by [read] on a TV that is not low on memory only, null on
 * the other devices, which never open a GL context for it. Null too when the read throws: the device info would
 * otherwise fail, and the app take the TV for a device that is no TV; it keeps its 4096 texture
 */
internal fun tvMaxTextureSize(television: Boolean, lowRam: Boolean, read: () -> Int?): Long? =
  if (television && !lowRam) runCatching(read).getOrNull()?.toLong() else null
