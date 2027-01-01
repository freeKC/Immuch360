package app.alextran.immich

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.StandardMethodCodec
import java.nio.ByteBuffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The engine of the app's window is never destroyed while its isolate loads, and always destroyed once */
class AppEngineEndTest {
  private var destroyed = 0
  private val end = AppEngineEnd { destroyed++ }

  /** The engine: keeps what is sent until [answer], as it does during the load of the isolate */
  private class LoadingEngine : BinaryMessenger {
    val sent = mutableListOf<Pair<String, ByteBuffer?>>()
    private val replies = mutableListOf<BinaryMessenger.BinaryReply?>()

    override fun send(channel: String, message: ByteBuffer?) = send(channel, message, null)

    override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {
      sent += channel to message
      replies += callback
    }

    override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {}

    fun answer() = replies.forEach { it?.reply(null) }
  }

  @Test
  fun `a window that closes once Dart has started destroys its engine itself`() {
    end.dartStarted()

    assertTrue(end.withWindow)
    end.windowClosed()
    assertEquals(0, destroyed)
  }

  @Test
  fun `a window that closes during the load leaves its engine, destroyed once when Dart has started`() {
    assertFalse(end.withWindow)
    end.windowClosed()
    assertEquals(0, destroyed)

    end.dartStarted()
    end.dartStarted()

    assertEquals(1, destroyed)
  }

  @Test
  fun `an engine whose window stays is not destroyed when Dart starts`() {
    end.dartStarted()

    assertEquals(0, destroyed)
  }

  @Test
  fun `Dart has started when the engine answers, told after the task of the engine that answers`() {
    val engine = LoadingEngine()
    val posted = mutableListOf<() -> Unit>()
    whenDartStarted(engine, { posted += it }, end::dartStarted)
    end.windowClosed()
    assertTrue(posted.isEmpty())

    engine.answer()
    assertEquals(0, destroyed)
    posted.single().invoke()

    assertEquals(1, destroyed)
  }

  @Test
  fun `the engine is asked on the channel that Dart answers by itself, with a message it understands`() {
    val engine = LoadingEngine()
    whenDartStarted(engine, {}, {})

    val (channel, message) = engine.sent.single()
    assertEquals("dev.flutter/channel-buffers", channel)
    // The engine takes a direct buffer, from its start to its position
    assertTrue(message!!.isDirect)
    message.flip()
    val call = StandardMethodCodec.INSTANCE.decodeMethodCall(message)
    assertEquals("resize", call.method)
    assertEquals(listOf("immuch360/engine_started", 1), call.arguments)
  }
}
