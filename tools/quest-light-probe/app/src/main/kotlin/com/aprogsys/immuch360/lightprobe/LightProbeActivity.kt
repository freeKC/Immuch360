package com.aprogsys.immuch360.lightprobe

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.graphics.Typeface
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.ViewGroup
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

/**
 * The probe's 2D panel (com.oculus.intent.category.2D): a text panel with the live counts and three buttons, every mode
 * also started by adb with intent extras, for example
 *   am start -n com.aprogsys.immuch360.lightprobe/.LightProbeActivity --es mode receive --es run m3-tv-130 \
 *     --ei seconds 120 --es sender tv --es distance 1.3
 * The camera runs in ProbeEngine, not in this activity, so that its frames are measured when another activity comes in
 * front or the panel loses the focus.
 */
class LightProbeActivity : Activity() {
  private val main = Handler(Looper.getMainLooper())
  private lateinit var statusView: TextView
  private val refresh = object : Runnable {
    override fun run() {
      val focus = getString(if (ProbeEngine.focused) R.string.probe_focused else R.string.probe_not_focused)
      val status = ProbeEngine.status.ifEmpty { getString(R.string.probe_ready) }
      statusView.text = getString(R.string.probe_status, status, focus)
      main.postDelayed(this, 500)
    }
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    ProbeEngine.init(this)
    ProbeEngine.host = this
    val pad = (16 * resources.displayMetrics.density).toInt()
    val layout = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      setPadding(pad, pad, pad, pad)
    }
    statusView = TextView(this).apply {
      typeface = Typeface.MONOSPACE
      textSize = 16f
    }
    val buttons = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
    fun button(text: Int, onClick: () -> Unit) = Button(this).apply {
      setText(text)
      setOnClickListener { onClick() }
      buttons.addView(this)
    }
    button(R.string.probe_inventory) { start(mapOf("mode" to "inventory")) }
    button(R.string.probe_receive) { start(mapOf("mode" to "receive", "seconds" to 60)) }
    button(R.string.probe_ask) { start(mapOf("mode" to "ask")) }
    button(R.string.probe_stop) { ProbeEngine.stop() }
    layout.addView(buttons)
    layout.addView(
      ScrollView(this).apply { addView(statusView) },
      LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
    )
    setContentView(layout)
    if (savedInstanceState == null) handle(intent)
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    setIntent(intent)
    handle(intent)
  }

  private fun handle(intent: Intent?) {
    val extras = intent?.extras ?: return
    @Suppress("DEPRECATION")
    val map = extras.keySet().associateWith { extras.get(it) }
    if ("mode" !in map) return
    start(map)
  }

  private fun start(extras: Map<String, Any?>) {
    val command = try {
      ProbeCommands.parse(extras, ProbeEngine.now())
    } catch (e: IllegalArgumentException) {
      Log.w(ProbeLog.TAG, "command refused: ${e.message} ($extras)")
      ProbeEngine.event("command refused: ${e.message}")
      statusView.text = getString(R.string.probe_refused, e.message ?: "")
      return
    }
    Log.i(ProbeLog.TAG, "command $command")
    if (command.mode == Mode.ASK) {
      val camera = Manifest.permission.CAMERA.takeIf { command.withCamera }
      val asked = listOfNotNull(CameraInventory.HEADSET_CAMERA, camera)
      ProbeEngine.event("asking $asked")
      requestPermissions(asked.toTypedArray(), ASK)
      return
    }
    ProbeEngine.submit(command)
  }

  override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
    super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    val answers = permissions.zip(grantResults.toList()).joinToString { (p, r) ->
      "$p=${if (r == 0) "granted" else "refused"}"
    }
    ProbeEngine.event("permission answer: $answers")
  }

  override fun onResume() {
    super.onResume()
    ProbeEngine.host = this
    ProbeEngine.lifecycle("panel resumed", resumed = true)
    main.post(refresh)
  }

  override fun onPause() {
    ProbeEngine.lifecycle("panel paused", resumed = false)
    main.removeCallbacks(refresh)
    super.onPause()
  }

  override fun onStop() {
    ProbeEngine.lifecycle("panel stopped")
    super.onStop()
  }

  override fun onWindowFocusChanged(hasFocus: Boolean) {
    super.onWindowFocusChanged(hasFocus)
    ProbeEngine.lifecycle(if (hasFocus) "panel focused" else "panel lost the focus", focused = hasFocus)
  }

  override fun onDestroy() {
    if (ProbeEngine.host === this) ProbeEngine.host = null
    super.onDestroy()
  }

  companion object {
    private const val ASK = 1
  }
}
