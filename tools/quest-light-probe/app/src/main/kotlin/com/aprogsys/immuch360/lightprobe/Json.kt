package com.aprogsys.immuch360.lightprobe

import java.math.BigDecimal
import java.math.RoundingMode
import java.util.Locale

/**
 * The probe's JSON, the same on the headset and in the JVM tests (Android's org.json and the Maven one order their keys
 * differently, which would move a pinned format): objects are LinkedHashMap in the order written or read, numbers are
 * Long when they have no fraction or exponent and Double otherwise, and a Double is written with at most three
 * decimals, never with an exponent. NaN and the infinities are written as null.
 */
object Json {
  fun write(value: Any?): String = StringBuilder().also { append(it, value) }.toString()

  fun parse(text: String): Any? {
    val reader = Reader(text)
    reader.space()
    val value = reader.value()
    reader.space()
    if (reader.at < text.length) throw IllegalArgumentException("JSON: unexpected text at ${reader.at}")
    return value
  }

  /** [text] as an object, or an IllegalArgumentException */
  @Suppress("UNCHECKED_CAST")
  fun parseObject(text: String): Map<String, Any?> =
    parse(text) as? Map<String, Any?> ?: throw IllegalArgumentException("JSON: not an object")

  /** A Double as the probe writes it: three decimals at most, no exponent, no trailing zero */
  fun number(value: Double): String =
    BigDecimal.valueOf(value).setScale(3, RoundingMode.HALF_UP).stripTrailingZeros().toPlainString()

  private fun append(out: StringBuilder, value: Any?) {
    when (value) {
      null -> out.append("null")
      is String -> string(out, value)
      is Boolean -> out.append(value)
      is Int, is Long, is Short, is Byte -> out.append(value)
      is Double -> if (value.isNaN() || value.isInfinite()) out.append("null") else out.append(number(value))
      is Float -> append(out, value.toDouble())
      is Map<*, *> -> {
        out.append('{')
        var first = true
        for ((k, v) in value) {
          if (!first) out.append(',')
          first = false
          string(out, k.toString())
          out.append(':')
          append(out, v)
        }
        out.append('}')
      }
      is Iterable<*> -> {
        out.append('[')
        var first = true
        for (v in value) {
          if (!first) out.append(',')
          first = false
          append(out, v)
        }
        out.append(']')
      }
      is IntArray -> append(out, value.toList())
      is LongArray -> append(out, value.toList())
      is DoubleArray -> append(out, value.toList())
      is FloatArray -> append(out, value.toList())
      is BooleanArray -> append(out, value.toList())
      is Array<*> -> append(out, value.toList())
      else -> string(out, value.toString())
    }
  }

  private fun string(out: StringBuilder, s: String) {
    out.append('"')
    for (c in s) {
      when (c) {
        '"' -> out.append("\\\"")
        '\\' -> out.append("\\\\")
        '\n' -> out.append("\\n")
        '\r' -> out.append("\\r")
        '\t' -> out.append("\\t")
        '\b' -> out.append("\\b")
        '\u000c' -> out.append("\\f")
        else -> if (c < ' ') out.append(String.format(Locale.ROOT, "\\u%04x", c.code)) else out.append(c)
      }
    }
    out.append('"')
  }

  private class Reader(val text: String) {
    var at = 0

    fun space() {
      while (at < text.length && text[at] in " \t\r\n") at++
    }

    fun fail(what: String): Nothing = throw IllegalArgumentException("JSON: $what at $at")

    fun value(): Any? {
      if (at >= text.length) fail("end of text")
      return when (val c = text[at]) {
        '{' -> obj()
        '[' -> array()
        '"' -> string()
        't' -> word("true", true)
        'f' -> word("false", false)
        'n' -> word("null", null)
        else -> if (c == '-' || c in '0'..'9') number() else fail("unexpected '$c'")
      }
    }

    fun word(word: String, value: Any?): Any? {
      if (!text.startsWith(word, at)) fail("expected $word")
      at += word.length
      return value
    }

    fun obj(): Map<String, Any?> {
      val map = LinkedHashMap<String, Any?>()
      at++
      space()
      if (at < text.length && text[at] == '}') {
        at++
        return map
      }
      while (true) {
        space()
        if (at >= text.length || text[at] != '"') fail("expected a key")
        val key = string()
        space()
        if (at >= text.length || text[at] != ':') fail("expected ':'")
        at++
        space()
        map[key] = value()
        space()
        if (at >= text.length) fail("end of text in an object")
        when (text[at]) {
          ',' -> at++
          '}' -> {
            at++
            return map
          }
          else -> fail("expected ',' or '}'")
        }
      }
    }

    fun array(): List<Any?> {
      val list = ArrayList<Any?>()
      at++
      space()
      if (at < text.length && text[at] == ']') {
        at++
        return list
      }
      while (true) {
        space()
        list.add(value())
        space()
        if (at >= text.length) fail("end of text in an array")
        when (text[at]) {
          ',' -> at++
          ']' -> {
            at++
            return list
          }
          else -> fail("expected ',' or ']'")
        }
      }
    }

    fun string(): String {
      val out = StringBuilder()
      at++
      while (true) {
        if (at >= text.length) fail("end of text in a string")
        val c = text[at++]
        when (c) {
          '"' -> return out.toString()
          '\\' -> {
            if (at >= text.length) fail("end of text in an escape")
            when (val e = text[at++]) {
              '"' -> out.append('"')
              '\\' -> out.append('\\')
              '/' -> out.append('/')
              'b' -> out.append('\b')
              'f' -> out.append('\u000c')
              'n' -> out.append('\n')
              'r' -> out.append('\r')
              't' -> out.append('\t')
              'u' -> {
                if (at + 4 > text.length) fail("short \\u escape")
                out.append(text.substring(at, at + 4).toIntOrNull(16)?.toChar() ?: fail("bad \\u escape"))
                at += 4
              }
              else -> fail("unknown escape '$e'")
            }
          }
          else -> out.append(c)
        }
      }
    }

    fun number(): Any {
      val start = at
      if (text[at] == '-') at++
      while (at < text.length && text[at] in "0123456789.eE+-") at++
      val s = text.substring(start, at)
      if (s.isEmpty() || s == "-") fail("bad number")
      val fractional = s.any { it == '.' || it == 'e' || it == 'E' }
      val parsed: Any? = if (fractional) s.toDoubleOrNull() else s.toLongOrNull() ?: s.toDoubleOrNull()
      return parsed ?: fail("bad number '$s'")
    }
  }
}

/** Reading helpers over a parsed object: a missing key or a value of another type is null */
@Suppress("UNCHECKED_CAST")
internal fun Map<String, Any?>.obj(key: String): Map<String, Any?>? = this[key] as? Map<String, Any?>

internal fun Map<String, Any?>.long(key: String): Long? = when (val v = this[key]) {
  is Long -> v
  is Double -> if (v % 1.0 == 0.0) v.toLong() else null
  else -> null
}

internal fun Map<String, Any?>.int(key: String): Int? = long(key)?.toInt()

internal fun Map<String, Any?>.double(key: String): Double? = (this[key] as? Number)?.toDouble()

internal fun Map<String, Any?>.bool(key: String): Boolean? = this[key] as? Boolean

internal fun Map<String, Any?>.str(key: String): String? = this[key] as? String

internal fun Map<String, Any?>.list(key: String): List<Any?>? = this[key] as? List<Any?>
