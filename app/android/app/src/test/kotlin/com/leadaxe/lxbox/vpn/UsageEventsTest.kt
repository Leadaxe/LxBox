package com.leadaxe.lxbox.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/// Статистика использования, этап 2 — файл суточных счётчиков событий и
/// файл последних значений окна.
class UsageEventsTest {
    @Test
    fun `events add up per day and number`() {
        val out = UsageEvents.merge(
            listOf("2026-12-12 1200 2", "2026-12-13 1200 1"),
            mapOf("2026-12-13" to mapOf(1200 to 2, 1201 to 1)),
            "2026-12-11",
        )
        assertEquals(listOf("2026-12-12 1200 2", "2026-12-13 1200 3", "2026-12-13 1201 1"), out)
    }

    @Test
    fun `days older than the window are dropped`() {
        val out = UsageEvents.merge(
            listOf("2026-12-09 1400 1", "2026-12-10 1400 1", "2026-12-11 1400 1"),
            mapOf("2026-12-13" to mapOf(1400 to 1)),
            "2026-12-11",
        )
        assertEquals(listOf("2026-12-11 1400 1", "2026-12-13 1400 1"), out)
    }

    @Test
    fun `unreadable file counts as empty and is rewritten`() {
        val out = UsageEvents.merge(
            listOf("\u0000\u0001garbage", "2026-12-1", "2026-12-13 x 1", "2026-12-13 1200 -3",
                "https://sub.example.com/token 1200 1", "2026-12-13 1200"),
            mapOf("2026-12-13" to mapOf(852 to 1)),
            "2026-12-11",
        )
        assertEquals(listOf("2026-12-13 852 1"), out)
    }

    @Test
    fun `local day of a moment`() {
        val tz = java.util.TimeZone.getTimeZone("Europe/Moscow")
        val c = java.util.Calendar.getInstance(tz)
        c.clear()
        c.set(2026, java.util.Calendar.DECEMBER, 13, 23, 59, 0)
        assertEquals("2026-12-13", UsageEvents.dayOf(c.timeInMillis, tz))
        assertEquals("2026-12-14", UsageEvents.dayOf(c.timeInMillis + 120_000, tz))
    }

    @Test
    fun `state keeps the latest value, a once value is never replaced`() {
        val a = UsageState.apply(emptyList(), "pick", 1, once = false)!!
        assertEquals(listOf("pick 1"), a)
        assertEquals(listOf("pick 0"), UsageState.apply(a, "pick", 0, once = false))
        assertNull(UsageState.apply(a, "pick", 1, once = false))
        val b = UsageState.apply(a, "first_server", 2, once = true)!!
        assertNull(UsageState.apply(b, "first_server", 1, once = true))
        assertEquals(listOf("pick 1", "first_server 2"), b)
    }

    @Test
    fun `unreadable state lines are dropped`() {
        assertEquals(
            listOf("pick 2"),
            UsageState.apply(listOf("garbage line here", "Pick 1", "ssid MyWifi"), "pick", 2, once = false),
        )
    }
}
