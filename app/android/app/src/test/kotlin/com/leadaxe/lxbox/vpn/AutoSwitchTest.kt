package com.leadaxe.lxbox.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/// Автосмена узла в автогруппе Направления: что считается сменой, за какими
/// группами следить, снимок между кадрами. Без Android.
class AutoSwitchTest {

    private val auto = setOf("vpn-1-auto", "vpn-2-auto")

    @Test
    fun `only Direction auto groups with a real change count`() {
        val s = AutoSwitch.switches(
            mapOf(
                "vpn-1" to "vpn-1-auto", "vpn-2" to "vpn-2-auto",
                "vpn-1-auto" to "a", "vpn-2-auto" to "x", "sub-auto" to "p",
            ),
            mapOf(
                "vpn-1" to "vpn-1-auto", "vpn-2" to "vpn-2-auto",
                "vpn-1-auto" to "b", "vpn-2-auto" to "x", "sub-auto" to "q",
            ),
            auto,
        )
        assertEquals(listOf(AutoGroupSwitch("vpn-1-auto", "a", "b")), s)
    }

    @Test
    fun `a server picked by hand makes the auto group switch idle`() {
        assertTrue(
            AutoSwitch.switches(
                mapOf("vpn-1" to "srv", "vpn-1-auto" to "a"),
                mapOf("vpn-1" to "srv", "vpn-1-auto" to "b"),
                auto,
            ).isEmpty(),
        )
        // Auto выбран только в одном из снимков — тоже не в счёт.
        assertTrue(
            AutoSwitch.switches(
                mapOf("vpn-1" to "srv", "vpn-1-auto" to "a"),
                mapOf("vpn-1" to "vpn-1-auto", "vpn-1-auto" to "b"),
                auto,
            ).isEmpty(),
        )
    }

    @Test
    fun `empty snapshot and an unchecked group are not a switch`() {
        assertTrue(AutoSwitch.switches(emptyMap(), mapOf("vpn-1" to "vpn-1-auto", "vpn-1-auto" to "b"), auto).isEmpty())
        assertTrue(
            AutoSwitch.switches(
                mapOf("vpn-1" to "vpn-1-auto", "vpn-1-auto" to ""),
                mapOf("vpn-1" to "vpn-1-auto", "vpn-1-auto" to "b"),
                auto,
            ).isEmpty(),
        )
    }

    private val start = 1_000L
    private val tags = setOf("vpn-1-auto")
    private fun frame(node: String) = mapOf("vpn-1" to "vpn-1-auto", "vpn-1-auto" to node)
    private fun checked(sec: Long) = mapOf("vpn-1-auto" to sec)

    @Test
    fun `start - the restored choice and the first check are not a switch`() {
        val w = AutoSwitchWatch(start)
        // кадр сразу после старта: выбор восстановлен ядром, проверок этой
        // сессии нет (время проверки из прошлой сессии)
        assertTrue(w.onFrame(frame("a"), checked(start - 50), tags, start).isEmpty())
        // первая проверка сессии сменила выбор — первый настоящий выбор
        assertTrue(w.onFrame(frame("b"), checked(start + 1), tags, start + 1).isEmpty())
        // дальше смена у проверенной группы — автосмена
        assertEquals(
            listOf(AutoGroupSwitch("vpn-1-auto", "b", "a")),
            w.onFrame(frame("a"), checked(start + 40), tags, start + 40),
        )
    }

    @Test
    fun `start - the first check keeps the choice, a later break counts`() {
        val w = AutoSwitchWatch(start)
        assertTrue(w.onFrame(frame("a"), checked(start - 50), tags, start).isEmpty())
        assertTrue(w.onFrame(frame("a"), checked(start + 1), tags, start + 1).isEmpty())
        assertTrue(w.onFrame(frame("a"), checked(start + 31), tags, start + 31).isEmpty())
        assertEquals(
            listOf(AutoGroupSwitch("vpn-1-auto", "a", "b")),
            w.onFrame(frame("b"), checked(start + 61), tags, start + 61),
        )
    }

    @Test
    fun `core restart - empty frame starts a new session`() {
        val w = AutoSwitchWatch(start)
        w.onFrame(frame("a"), checked(start + 1), tags, start + 1)
        assertEquals(1, w.onFrame(frame("b"), checked(start + 30), tags, start + 30).size)
        // reload: ядро шлёт пустой кадр, затем восстановленный выбор и первую
        // проверку новой сессии — ни одной смены
        assertTrue(w.onFrame(emptyMap(), emptyMap(), tags, start + 100).isEmpty())
        assertTrue(w.onFrame(frame("a"), checked(start + 30), tags, start + 100).isEmpty())
        assertTrue(w.onFrame(frame("b"), checked(start + 101), tags, start + 101).isEmpty())
        assertEquals(1, w.onFrame(frame("a"), checked(start + 140), tags, start + 140).size)
    }

    @Test
    fun `core restart without an empty frame - newSession does the same`() {
        val w = AutoSwitchWatch(start)
        w.onFrame(frame("a"), checked(start + 1), tags, start + 1)
        w.newSession(start + 100)
        assertTrue(w.onFrame(frame("b"), checked(start + 30), tags, start + 100).isEmpty())
        assertTrue(w.onFrame(frame("a"), checked(start + 101), tags, start + 101).isEmpty())
        assertEquals(1, w.onFrame(frame("b"), checked(start + 140), tags, start + 140).size)
    }

    @Test
    fun `watched tags are auto twins of selectors, narrowed by the Direction list`() {
        val cfg = """
            {"outbounds":[
              {"type":"selector","tag":"vpn-1","outbounds":["vpn-1-auto","a"]},
              {"type":"urltest","tag":"vpn-1-auto","outbounds":["a","b"]},
              {"type":"selector","tag":"fold","outbounds":["fold-auto"]},
              {"type":"urltest","tag":"fold-auto","outbounds":["a"]},
              {"type":"urltest","tag":"lonely-auto","outbounds":["a"]},
              {"type":"urltest","tag":"plain","outbounds":["a"]}
            ]}
        """.trimIndent()
        assertEquals(setOf("vpn-1-auto", "fold-auto"), AutoSwitch.watchedTags(cfg, null))
        assertEquals(setOf("vpn-1-auto"), AutoSwitch.watchedTags(cfg, setOf("vpn-1-auto", "vpn-9-auto")))
        assertTrue(AutoSwitch.watchedTags(cfg, emptySet()).isEmpty())
        assertTrue(AutoSwitch.watchedTags("not json", null).isEmpty())
    }

    @Test
    fun `Tasker active node follows a switch of the shown Direction only`() {
        val s = AutoGroupSwitch("vpn-1-auto", "a", "b")
        assertEquals("b", AutoSwitch.cachedNodeAfter("vpn-1", s))
        assertEquals(null, AutoSwitch.cachedNodeAfter("vpn-2", s))
        assertEquals(null, AutoSwitch.cachedNodeAfter(null, s))
    }
}
