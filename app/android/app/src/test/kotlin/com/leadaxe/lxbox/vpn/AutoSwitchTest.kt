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

    @Test
    fun `watch compares each frame with the previous one and resets`() {
        val w = AutoSwitchWatch()
        val tags = setOf("vpn-1-auto")
        fun frame(node: String) = mapOf("vpn-1" to "vpn-1-auto", "vpn-1-auto" to node)
        assertTrue(w.onFrame(frame("a"), tags).isEmpty()) // первый кадр — точка отсчёта
        assertTrue(w.onFrame(frame("a"), tags).isEmpty())
        assertEquals(listOf(AutoGroupSwitch("vpn-1-auto", "a", "b")), w.onFrame(frame("b"), tags))
        // Пустой кадр (ядро перезапускает службу) заменяет снимок: смена через
        // перезапуск автосменой не считается.
        assertTrue(w.onFrame(emptyMap(), tags).isEmpty())
        assertTrue(w.onFrame(frame("c"), tags).isEmpty())
        w.reset()
        assertTrue(w.onFrame(frame("d"), tags).isEmpty())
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
    fun `State switch read from the window settings file`() {
        assertEquals(true, AutoSwitch.emitStateFromSettings(
            "{\"vars\":{\"automation_emit_state\":\"true\",\"x\":\"1\"}}"))
        assertEquals(false, AutoSwitch.emitStateFromSettings(
            "{\"vars\":{\"automation_emit_state\":\"false\"}}"))
        // переменной нет — умолчание окна (выключено)
        assertEquals(false, AutoSwitch.emitStateFromSettings("{\"vars\":{}}"))
        assertEquals(false, AutoSwitch.emitStateFromSettings("{\"storage_version\":1}"))
        // файл не разобран — не знаем (копию не запоминать)
        assertEquals(null, AutoSwitch.emitStateFromSettings("not json"))
    }

    @Test
    fun `Tasker active node follows a switch of the shown Direction only`() {
        val s = AutoGroupSwitch("vpn-1-auto", "a", "b")
        assertEquals("b", AutoSwitch.cachedNodeAfter("vpn-1", s))
        assertEquals(null, AutoSwitch.cachedNodeAfter("vpn-2", s))
        assertEquals(null, AutoSwitch.cachedNodeAfter(null, s))
    }
}
