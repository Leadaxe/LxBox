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

    @Test
    fun `overdue fastest group with traffic is checked at wake`() {
        val due = WakeGroupCheck.overdue(listOf(st("auto", 1000)), setOf("auto"), 4005, setOf("proxy", "auto", "node1"))
        assertEquals(listOf("auto"), due)
    }

    @Test
    fun `a check we asked for ourselves does not hide a group with traffic`() {
        // наша проверка при прошлом пробуждении в 2000, экран горел минуту;
        // при следующем пробуждении группа с трафиком снова опоздала — проверяем
        val due = WakeGroupCheck.overdue(listOf(st("auto", 2005)), setOf("auto"), 2005 + interval + 1, setOf("auto"))
        assertEquals(listOf("auto"), due)
    }

    @Test
    fun `group not overdue yet is not checked`() {
        val due = WakeGroupCheck.overdue(listOf(st("auto", 1000)), setOf("auto"), 1000 + interval, setOf("auto"))
        assertTrue(due.isEmpty())
    }

    @Test
    fun `group without traffic is not checked even right after a check at connect`() {
        // находка проверяющего 11.12: проверка при подключении в 1000, экран
        // погас раньше интервала — неиспользуемую группу проверяли при включении
        val due = WakeGroupCheck.overdue(listOf(st("unused", 1000)), setOf("unused"), 4005, setOf("proxy", "auto"))
        assertTrue(due.isEmpty())
    }

    @Test
    fun `only overdue fastest groups with traffic are picked`() {
        val groups = listOf(
            st("late", 1000),                  // опоздала, трафик есть
            st("fresh", 3990),                 // свежая
            st("idle", 100),                   // без трафика
            st("running", 1000, running = true),
            st("held", 1000, hold = true),
            st("balancer", 1000),              // не fastest по конфигу
            st("never", 0),                    // проверки ещё не было
        )
        val fastest = setOf("late", "fresh", "idle", "running", "held", "never")
        val traffic = setOf("late", "fresh", "running", "held", "balancer", "never")
        val due = WakeGroupCheck.overdue(groups, fastest, 4005, traffic)
        assertEquals(listOf("late"), due)
    }

    @Test
    fun `awake state - pause, wake, stop`() {
        val l = CoreAwakeLog()
        assertFalse(l.awake())
        l.woke()
        assertFalse("wake без запущенного ядра", l.awake())
        l.started()
        assertTrue(l.awake())
        l.paused()
        assertFalse(l.awake())
        l.woke()
        assertTrue(l.awake())
        l.stopped()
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
