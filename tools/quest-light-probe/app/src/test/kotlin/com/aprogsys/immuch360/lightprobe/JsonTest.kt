package com.aprogsys.immuch360.lightprobe

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

/** The probe's own JSON: the same text on the headset and in the tests, keys in order, numbers without exponent */
class JsonTest {
  @Test
  fun `objects keep their order, numbers are written plainly with three decimals at most`() {
    val text = Json.write(
      linkedMapOf("b" to 1, "a" to 2.5, "c" to listOf(1.0, 0.0001, 123456789.0, -0.5), "d" to null, "e" to Double.NaN),
    )
    assertEquals("""{"b":1,"a":2.5,"c":[1,0,123456789,-0.5],"d":null,"e":null}""", text)
    assertEquals("1.235", Json.number(1.23456))
    assertEquals("60", Json.number(60.0))
  }

  @Test
  fun `strings are escaped and read back`() {
    val s = "a \"quote\", a \\ backslash, a\nnew line, a tab\t, a control \u0001 and é"
    val text = Json.write(mapOf("s" to s))
    assertEquals("""{"s":"a \"quote\", a \\ backslash, a\nnew line, a tab\t, a control \u0001 and é"}""", text)
    assertEquals(s, Json.parseObject(text)["s"])
  }

  @Test
  fun `read, objects, arrays, numbers as Long or Double, booleans, null, spaces`() {
    val v = Json.parseObject(""" { "n" : 12 , "x": -1.5e2, "big": 12345678901234, "t": true, "f": false, "z": null, "l": [1, [2], {}] } """)
    assertEquals(12L, v["n"])
    assertEquals(-150.0, v["x"])
    assertEquals(12345678901234L, v["big"])
    assertEquals(true, v["t"])
    assertEquals(false, v["f"])
    assertNull(v["z"])
    assertEquals(listOf(1L, listOf(2L), emptyMap<String, Any?>()), v["l"])
    assertEquals(listOf("n", "x", "big", "t", "f", "z", "l"), v.keys.toList())
    assertEquals("\u00e9A", Json.parse("\"\\u00e9\\u0041\""))
  }

  @Test
  fun `broken text is refused with a reason`() {
    for (bad in listOf("", "{", "{\"a\"}", "{\"a\":1,}", "[1 2]", "tru", "\"open", "{} extra", "-", "01x")) {
      assertThrows(bad, IllegalArgumentException::class.java) { Json.parse(bad) }
    }
    assertThrows(IllegalArgumentException::class.java) { Json.parseObject("[1]") }
  }

  @Test
  fun `the helpers read a value of the right type or null`() {
    val v = Json.parseObject("""{"i":3,"d":2.0,"f":2.5,"s":"x","o":{"k":1},"l":[1]}""")
    assertEquals(3L, v.long("i"))
    assertEquals(2L, v.long("d"))
    assertNull(v.long("f"))
    assertNull(v.long("s"))
    assertEquals(2.5, v.double("f")!!, 0.0)
    assertEquals(3.0, v.double("i")!!, 0.0)
    assertEquals("x", v.str("s"))
    assertNull(v.str("i"))
    assertEquals(1L, v.obj("o")?.long("k"))
    assertNull(v.obj("l"))
    assertEquals(listOf(1L), v.list("l"))
    assertNull(v.bool("i"))
  }
}
