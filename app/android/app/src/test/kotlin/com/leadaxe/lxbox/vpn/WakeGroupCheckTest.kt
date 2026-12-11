package com.leadaxe.lxbox.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/// Задача 795 (11.12) — проверка авто-групп при пробуждении ядра: жалоба
/// «Last check 15 min ago / Next check in 15 min», и проверка всё не идёт,
/// пока экран то включают, то выключают (Always).
class WakeGroupCheckTest {

    private val interval = 900L // 15 мин

    private fun st(tag: String, last: Long, running: Boolean = false, hold: Boolean = false) =
        WakeGroupState(tag, interval, last, running, hold)

    /// Ядро стартовало в 0; проверка была в [last]; потом экран
    /// выключался/включался по [cycles] (пары pause, wake).
    private fun log(vararg cycles: Pair<Long, Long>): CoreAwakeLog {
        val l = CoreAwakeLog()
        l.started(0)
        for ((p, w) in cycles) {
            l.paused(p)
            l.woke(w)
        }
        return l
    }

    @Test
    fun `frequent short screen-on windows - overdue fastest group is checked at wake`() {
        // проверка в 1000, экран выключен в 1100; дальше включения по минуте
        val l = log(1100L to 2000L, 2060L to 3000L, 3060L to 4000L)
        val due = WakeGroupCheck.overdue(listOf(st("auto", 1000)), setOf("auto"), 4005, l)
        assertEquals(listOf("auto"), due)
    }

    @Test
    fun `group not overdue yet is not checked`() {
        val l = log(1100L to 1500L)
        val due = WakeGroupCheck.overdue(listOf(st("auto", 1000)), setOf("auto"), 1505, l)
        assertTrue(due.isEmpty())
    }

    @Test
    fun `group that missed a tick while awake is idle or off route - not checked`() {
        // после проверки в 1000 ядро бодрствовало до 3000 — тик бы пришёл
        val l = log(3000L to 5000L)
        val due = WakeGroupCheck.overdue(listOf(st("auto", 1000)), setOf("auto"), 5005, l)
        assertTrue(due.isEmpty())
    }

    @Test
    fun `only overdue active fastest groups are picked`() {
        val l = log(1100L to 2000L, 2060L to 4000L)
        val groups = listOf(
            st("late", 1000),                  // опоздала, активна
            st("fresh", 3990),                 // свежая
            st("idle", 100),                   // перестала проверяться до паузы (0..1100 бодрствовали)
            st("running", 1000, running = true),
            st("held", 1000, hold = true),
            st("balancer", 1000),              // не fastest по конфигу
            st("never", 0),                    // проверки ещё не было
        )
        val fastest = setOf("late", "fresh", "idle", "running", "held", "never")
        val due = WakeGroupCheck.overdue(groups, fastest, 4005, l)
        assertEquals(listOf("late"), due)
    }

    @Test
    fun `check before the log started is unknown - not checked`() {
        val l = CoreAwakeLog()
        l.started(5000)
        assertTrue(l.longAwakeSince(1000, 960))
        val due = WakeGroupCheck.overdue(listOf(st("auto", 1000)), setOf("auto"), 6000, l)
        assertTrue(due.isEmpty())
    }

    @Test
    fun `awake log - open segment does not count, stopped log is asleep`() {
        val l = CoreAwakeLog()
        l.started(0)
        assertTrue(l.awake())
        // открытый отрезок длиннее лимита ещё не закончен — не считается
        assertFalse(l.longAwakeSince(10, 100))
        l.paused(500)
        assertFalse(l.awake())
        assertTrue(l.longAwakeSince(10, 100))
        l.woke(600)
        assertTrue(l.awake())
        l.stopped()
        assertFalse(l.awake())
        l.woke(700) // wake без запущенного ядра не открывает отрезок
        assertFalse(l.awake())
    }

    @Test
    fun `fastest tags from config - mode fastest or absent, hold excluded`() {
        val cfg = """
            {"outbounds":[
              {"type":"urltest","tag":"a"},
              {"type":"urltest","tag":"b","mode":"fastest","tolerance":50},
              {"type":"urltest","tag":"h","tolerance":false},
              {"type":"urltest","tag":"bal","mode":"balancer"},
              {"type":"urltest","tag":"fo","mode":"failover"},
              {"type":"selector","tag":"sel"}
            ]}
        """.trimIndent()
        assertEquals(setOf("a", "b"), WakeGroupCheck.fastestTags(cfg))
        assertTrue(WakeGroupCheck.fastestTags("not json").isEmpty())
    }
}
