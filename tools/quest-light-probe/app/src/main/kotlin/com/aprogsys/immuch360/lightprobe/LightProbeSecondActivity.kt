package com.aprogsys.immuch360.lightprobe

import android.app.Activity
import android.os.Bundle
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/**
 * A second activity of the probe, started in the same task while the camera of the first one films (--ei
 * second_after N): do the frames keep coming when another activity of the app is in front? The camera stays in
 * ProbeEngine, this activity only reports its life.
 */
class LightProbeSecondActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    ProbeEngine.init(this)
    ProbeEngine.second = this
    val pad = (16 * resources.displayMetrics.density).toInt()
    setContentView(
      LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(pad, pad, pad, pad)
        addView(TextView(this@LightProbeSecondActivity).apply { setText(R.string.probe_second_text) })
        addView(
          Button(this@LightProbeSecondActivity).apply {
            setText(R.string.probe_back)
            setOnClickListener { finish() }
          },
        )
      },
    )
  }

  override fun onResume() {
    super.onResume()
    ProbeEngine.lifecycle("second activity resumed", resumed = true)
  }

  override fun onPause() {
    ProbeEngine.lifecycle("second activity paused")
    super.onPause()
  }

  override fun onWindowFocusChanged(hasFocus: Boolean) {
    super.onWindowFocusChanged(hasFocus)
    val what = if (hasFocus) "second activity focused" else "second activity lost the focus"
    ProbeEngine.lifecycle(what, focused = hasFocus)
  }

  override fun onDestroy() {
    if (ProbeEngine.second === this) ProbeEngine.second = null
    ProbeEngine.event("second activity destroyed")
    super.onDestroy()
  }
}
