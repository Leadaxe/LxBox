package com.leadaxe.lxbox.vpn

import org.junit.Assert.assertEquals
import org.junit.Test

/// Сбой поиска приложения приходит на каждое соединение: журнал он не заливает.
class RareWarningTest {

    @Test
    fun `first at once, then once a period with the number skipped`() {
        var now = 1_000L
        val lines = mutableListOf<String>()
        val w = RareWarning(periodMs = 60_000, nowMs = { now }) { lines += it }
        w.report { "a" }
        assertEquals(listOf("a"), lines)
        repeat(3) { now += 1_000; w.report { "b" } }
        assertEquals(1, lines.size)
        now += 57_000
        w.report { "c" }
        assertEquals("c (3 more since the last warning)", lines.last())
        now += 60_000
        w.report { "d" }
        assertEquals("d", lines.last())
        assertEquals(3, lines.size)
    }
}
