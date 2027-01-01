package app.alextran.immich

import io.flutter.plugin.common.BasicMessageChannel
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.StandardMethodCodec

/**
 * The end of the engine of the app's window: destroyed with the window once its Dart has started, and only when it has
 * if the window closes before.
 *
 * In a process that a background run started, the isolate of every engine loads on a thread of that engine and moves to
 * the main thread at the end of the load (ENGINE_ARGS of BackgroundWorker). An engine destroyed during the load holds
 * the main thread for good: it waits there for a task that, after the move, only the main thread can run.
 *
 * Every call comes from the main thread. No Android type here: tested on the JVM.
 */
class AppEngineEnd(private val destroyEngine: () -> Unit) {
  private var dartStarted = false
  private var windowClosed = false

  /** True when the window may destroy its engine as it closes */
  val withWindow: Boolean
    get() = dartStarted

  /** The isolate is loaded, and on the main thread */
  fun dartStarted() {
    if (dartStarted) {
      return
    }
    dartStarted = true
    if (windowClosed) {
      destroyEngine()
    }
  }

  /** The window closed; the engine is destroyed by [dartStarted] when the window could not do it */
  fun windowClosed() {
    windowClosed = true
  }
}

/** The name of no channel: the size of its buffer can be set without any effect */
private const val UNUSED_CHANNEL = "immuch360/engine_started"

/**
 * Calls [started] on the main thread, through [post], once the isolate of the engine of [messenger] is loaded; to be
 * asked after its Dart was asked to start.
 *
 * The message waits behind the load in the queue of the engine, and is taken out of it only after that queue moved to
 * the main thread. Dart answers this channel by itself, before any code of the app listens. The answer comes inside a
 * task of the engine, which must not be destroyed there: hence [post].
 */
fun whenDartStarted(messenger: BinaryMessenger, post: (() -> Unit) -> Unit, started: () -> Unit) {
  val message = StandardMethodCodec.INSTANCE.encodeMethodCall(MethodCall("resize", listOf(UNUSED_CHANNEL, 1)))
  messenger.send(BasicMessageChannel.CHANNEL_BUFFERS_CHANNEL, message) { post(started) }
}
