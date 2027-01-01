package app.alextran.immich

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.android.FlutterFragment
import io.flutter.embedding.engine.FlutterEngine

private const val TAG = "AppFlutterFragment"

/**
 * The Flutter fragment of MainActivity, which does not destroy its engine while the isolate loads (see [AppEngineEnd]).
 * Public with no argument: the system makes it again with a recreated activity.
 */
class AppFlutterFragment : FlutterFragment() {
  private var engineEnd: AppEngineEnd? = null

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    val end = AppEngineEnd {
      Log.i(TAG, "Window closed before Dart started: engine destroyed now")
      flutterEngine.destroy()
    }
    engineEnd = end
    val main = Handler(Looper.getMainLooper())
    whenDartStarted(flutterEngine.dartExecutor.binaryMessenger, { main.post(it) }, end::dartStarted)
  }

  override fun shouldDestroyEngineWithHost(): Boolean =
    super.shouldDestroyEngineWithHost() && engineEnd?.withWindow != false

  override fun onDetach() {
    // Reads shouldDestroyEngineWithHost, in this same turn of the main thread
    super.onDetach()
    engineEnd?.windowClosed()
  }
}
