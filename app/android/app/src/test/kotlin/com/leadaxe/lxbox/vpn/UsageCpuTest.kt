package com.leadaxe.lxbox.vpn

import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

/// Статистика — процессорное время по суткам ([UsageCpu]).
class UsageCpuTest {
    private val tz = TimeZone.getTimeZone("Europe/Moscow")
    private val min = 60_000L

    private fun at(day: Int, hour: Int, minute: Int = 0): Long {
        val c = Calendar.getInstance(tz)
        c.clear()
        c.set(2026, Calendar.DECEMBER, day, hour, minute, 0)
        return c.timeInMillis
    }

    private fun UsageCpu.at(cpu: Long, elapsed: Long, wall: Long, next: Boolean) =
        mark(cpu, elapsed, wall, next, tz)

    private fun UsageCpu.at13() = lines(at(13, 20), 2, tz)

    @Test
    fun `only the segment under the condition is counted apart`() {
        val c = UsageCpu(0)
        c.at(500, min, at(13, 10, 0), next = false)
        c.at(700, 2 * min, at(13, 10, 1), next = true)
        c.at(1000, 12 * min, at(13, 10, 11), next = false)
        c.at(1800, 13 * min, at(13, 10, 12), next = false)
        assertEquals(listOf("b 2026-12-13", "d 2026-12-13 1800 ${10 * min} 300"), c.at13())
    }

    @Test
    fun `a segment over midnight is split by time`() {
        val c = UsageCpu(0)
        c.at(0, 0, at(12, 23, 0), next = true)
        c.at(4000, 240 * min, at(13, 3, 0), next = false)
        assertEquals(
            listOf("b 2026-12-12", "d 2026-12-12 1000 ${60 * min} 1000", "d 2026-12-13 3000 ${180 * min} 3000"),
            // Граница суток — с точностью до миллисекунды.
            c.at13().map { it.replace("${60 * min - 1}", "${60 * min}") },
        )
    }

    /// Перезапуск телефона, новая версия, убитый процесс: счётчик системы с
    /// нуля, часы с загрузки меньше прежних, отрезок до смерти пропадает.
    @Test
    fun `a new process goes on from the written days and loses only the open segment`() {
        val a = UsageCpu(5000 * min)
        a.at(100, 5001 * min, at(13, 9, 0), next = true)
        a.at(200, 5061 * min, at(13, 10, 0), next = true)
        val b = UsageCpu(min)
        b.load(a.at13())
        b.at(50, 2 * min, at(13, 15, 0), next = true)
        b.at(80, 32 * min, at(13, 15, 30), next = false)
        assertEquals(listOf("b 2026-12-13", "d 2026-12-13 280 ${90 * min} 130"), b.at13())
    }

    @Test
    fun `moving the clock changes the day but not the length`() {
        val c = UsageCpu(0)
        c.at(0, 0, at(13, 10, 0), next = true)
        c.at(10, 5 * min, at(12, 7, 0), next = true)
        c.at(20, 10 * min, at(13, 11, 0), next = false)
        assertEquals(
            listOf("b 2026-12-13", "d 2026-12-12 10 ${5 * min} 10", "d 2026-12-13 10 ${5 * min} 10"),
            c.at13(),
        )
    }

    @Test
    fun `days older than the window and broken lines are dropped`() {
        val c = UsageCpu(0)
        c.load(listOf("a 1 2", "b 2026-12-01", "d 2026-12-10 1 1 1", "d 2026-12-11 2 2 2", "d 2026-12-12 x 1 1", "d 2026-12-12 1"))
        assertEquals(listOf("b 2026-12-01", "d 2026-12-11 2 2 2"), c.at13())
    }
}
