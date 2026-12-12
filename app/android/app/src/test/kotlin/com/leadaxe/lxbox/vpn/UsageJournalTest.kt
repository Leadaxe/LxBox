package com.leadaxe.lxbox.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

/// Статистика использования — журнал туннеля: окно хранения и закрытие
/// сессии убитого процесса.
class UsageJournalTest {
    private val tz = TimeZone.getTimeZone("Europe/Moscow")

    private fun at(day: Int, hour: Int, minute: Int = 0): Long {
        val c = Calendar.getInstance(tz)
        c.clear()
        c.set(2026, Calendar.DECEMBER, day, hour, minute, 0)
        return c.timeInMillis
    }

    private fun dayOf(wall: Long): Int {
        val c = Calendar.getInstance(tz)
        c.timeInMillis = wall
        return c.get(Calendar.DAY_OF_MONTH)
    }

    @Test
    fun `after four days only today and two full days stay`() {
        val lines = mutableListOf<String>()
        var el = 0L
        for (d in 10..13) {
            lines.add("s ${at(d, 9)} $el")
            el += 3_600_000
            lines.add("e ${at(d, 10)} $el")
        }
        val now = at(13, 12)
        val kept = UsageJournal.trim(lines, now, 2, tz)
        val days = kept.mapNotNull(UsageJournal::parse).map { dayOf(it.wall) }.toSet()
        assertEquals(setOf(11, 12, 13), days)
        // Полных прошлых суток — ровно две.
        assertEquals(2, days.count { it < 13 })
    }

    @Test
    fun `session started before the window continues from its border without a start`() {
        val lines = listOf("s ${at(10, 22)} 1000", "e ${at(12, 1)} ${1000 + 27 * 3_600_000L}")
        val kept = UsageJournal.trim(lines, at(13, 12), 2, tz)
        assertEquals(2, kept.size)
        val c = UsageJournal.parse(kept[0])!!
        assertEquals('c', c.kind)
        assertEquals(at(11, 0), c.wall)
        // Монотонное время сдвинуто на тот же интервал.
        assertEquals(1000 + 2 * 3_600_000L, c.elapsed)
    }

    @Test
    fun `running session older than the window is kept from the border`() {
        val kept = UsageJournal.trim(listOf("s ${at(5, 8)} 0"), at(13, 12), 2, tz)
        assertEquals(listOf("c ${at(11, 0)} ${at(11, 0) - at(5, 8)}"), kept)
    }

    @Test
    fun `killed session is closed by the last alive mark of the same run`() {
        val lines = mutableListOf("s ${at(12, 9)} 5000")
        UsageJournal.closeDangling(lines, UsageJournal.Mark('a', at(12, 9, 30), 5000 + 1_800_000))
        assertEquals("e ${at(12, 9, 30)} ${5000 + 1_800_000}", lines.last())
    }

    @Test
    fun `alive mark of another run closes the session with zero length`() {
        val lines = mutableListOf("s ${at(12, 9)} 5000")
        // После перезагрузки монотонные часы начались заново.
        UsageJournal.closeDangling(lines, UsageJournal.Mark('a', at(12, 11), 100))
        assertEquals("e ${at(12, 9)} 5000", lines.last())
    }

    @Test
    fun `closed journal is left as is`() {
        val lines = mutableListOf("s 1 1", "e 2 2")
        UsageJournal.closeDangling(lines, null)
        assertEquals(2, lines.size)
    }

    @Test
    fun `days of use followed by a week idle leave nothing`() {
        val lines = listOf(
            "s ${at(1, 9)} 0", "e ${at(1, 10)} 3600000",
            "s ${at(2, 9)} 7200000", "e ${at(2, 10)} 10800000",
        )
        assertEquals(emptyList<String>(), UsageJournal.trim(lines, at(6, 12), 2, tz))
    }

    @Test
    fun `unreadable lines are dropped`() {
        val kept = UsageJournal.trim(listOf("garbage", "s ${at(13, 9)} 1"), at(13, 12), 2, tz)
        assertEquals(1, kept.size)
        assertTrue(kept[0].startsWith("s "))
    }
}
