package com.leadaxe.lxbox.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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

    /// То, что служба делает по ответу `getGroup`: опора, если раунд закончен.
    private fun AutoSwitchWatch.poll(lastCheck: Long, running: Boolean, selected: String) {
        if (roundDone(lastCheck, running)) settle("vpn-1-auto", selected)
    }

    @Test
    fun `start of a big group - urgent and slow answers of the start round are not a switch`() {
        // Группа из 18 узлов: ядро восстановило выбор, через 1 с срочно выбрало
        // первый ответивший узел, через 15 с и 30 с досчитались медленные.
        val w = AutoSwitchWatch(start)
        assertTrue(w.onFrame(frame("warp"), tags, start).isEmpty())
        w.poll(lastCheck = 0, running = true, selected = "warp")
        assertTrue(w.onFrame(frame("imp-a"), tags, start + 1).isEmpty()) // urgent: none -> imp-a
        w.poll(lastCheck = 0, running = true, selected = "imp-a")
        assertTrue(w.onFrame(frame("warp"), tags, start + 15).isEmpty()) // медленные члены
        w.poll(lastCheck = 0, running = true, selected = "warp")
        assertTrue(w.onFrame(frame("imp-a"), tags, start + 30).isEmpty()) // конец раунда, кадр до его закрытия
        w.poll(lastCheck = 0, running = true, selected = "imp-a")
        assertEquals(setOf("vpn-1-auto"), w.unsettled(tags))
        // раунд закрыт — опора на выбор в этот момент
        w.poll(lastCheck = start + 30, running = false, selected = "imp-a")
        assertTrue(w.unsettled(tags).isEmpty())
        // поломка позже — автосмена
        assertEquals(
            listOf(AutoGroupSwitch("vpn-1-auto", "imp-a", "warp")),
            w.onFrame(frame("warp"), tags, start + 900),
        )
    }

    @Test
    fun `start - the round keeps the choice, a later break counts`() {
        val w = AutoSwitchWatch(start)
        assertTrue(w.onFrame(frame("a"), tags, start).isEmpty())
        w.poll(lastCheck = start + 2, running = false, selected = "a")
        assertEquals(1, w.onFrame(frame("b"), tags, start + 60).size)
    }

    @Test
    fun `a round of the previous session does not settle the group`() {
        val w = AutoSwitchWatch(start)
        w.onFrame(frame("a"), tags, start)
        w.poll(lastCheck = start - 10, running = false, selected = "a")
        assertEquals(setOf("vpn-1-auto"), w.unsettled(tags))
        assertTrue(w.onFrame(frame("b"), tags, start + 5).isEmpty())
        assertFalse(w.roundDone(0, false))
    }

    @Test
    fun `core restart - empty frame starts a new session`() {
        val w = AutoSwitchWatch(start)
        w.onFrame(frame("a"), tags, start)
        w.poll(start + 2, false, "a")
        assertEquals(1, w.onFrame(frame("b"), tags, start + 30).size)
        // reload: пустой кадр, затем выбор новой сессии и её стартовый раунд
        assertTrue(w.onFrame(emptyMap(), tags, start + 100).isEmpty())
        assertEquals(setOf("vpn-1-auto"), w.unsettled(tags))
        assertTrue(w.onFrame(frame("a"), tags, start + 100).isEmpty())
        w.poll(start + 2, false, "a") // конец раунда прошлой сессии — не опора
        assertTrue(w.onFrame(frame("b"), tags, start + 115).isEmpty())
        w.poll(start + 116, false, "b")
        assertEquals(1, w.onFrame(frame("a"), tags, start + 900).size)
    }

    @Test
    fun `core restart without an empty frame - newSession does the same`() {
        val w = AutoSwitchWatch(start)
        w.onFrame(frame("a"), tags, start)
        w.poll(start + 2, false, "a")
        w.newSession(start + 100)
        assertTrue(w.onFrame(frame("b"), tags, start + 101).isEmpty())
        assertTrue(w.onFrame(frame("a"), tags, start + 110).isEmpty())
        w.poll(start + 111, false, "a")
        assertEquals(1, w.onFrame(frame("b"), tags, start + 900).size)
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
