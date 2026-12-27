package com.leadaxe.lxbox.vpn

import com.leadaxe.lxbox.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VpnWidgetTest {
    @Test
    fun `a switch grows and shrinks independently of its neighbours`() {
        assertEquals(R.layout.vpn_widget, compactWidgetLayout(0))
        assertEquals(R.layout.vpn_widget, compactWidgetLayout(57))
        assertEquals(R.layout.vpn_widget, compactWidgetLayout(99))
        assertEquals(R.layout.vpn_widget_wide, compactWidgetLayout(100))
        assertEquals(R.layout.vpn_widget_wide, compactWidgetLayout(130))
        assertEquals(R.layout.vpn_widget, compactWidgetLayout(57))
    }

    @Test
    fun `only stable tunnel states accept commands`() {
        assertTrue(VpnStatus.Stopped.canToggle)
        assertFalse(VpnStatus.Starting.canToggle)
        assertTrue(VpnStatus.Started.canToggle)
        assertFalse(VpnStatus.Stopping.canToggle)
    }

    @Test
    fun `proxy skips prepare even when another app owns VPN`() {
        assertNull(vpnConsent<String>(false) { error("must not prepare") })
        assertNull(vpnConsent<String>(true) { null })
        assertEquals("dialog", vpnConsent(true) { "dialog" })
    }

    private val config = """
        {
          "route": {"final":"Main"},
          "outbounds": [
            {"type":"urltest","tag":"Auto","outbounds":["A","B"]},
            {"type":"selector","tag":"Work","outbounds":["C"]},
            {"type":"selector","tag":"Main","outbounds":["Auto","A","B"],"default":"Auto"},
            {"type":"selector","tag":"Empty","outbounds":[]},
            {"type":"direct","tag":"Direct"}
          ]
        }
    """.trimIndent()

    @Test
    fun `only selectors have buttons and each copy can browse its own group`() {
        val servers = WidgetServers.saved(config, "one", null)
        assertEquals(listOf("Main", "Work"), servers.groups.map { it.tag })
        val first = servers.group(null)!!
        val second = servers.group("Work")!!
        assertEquals(first, servers.group("removed"))
        assertEquals(second.tag, servers.nextGroup(first))
        assertEquals(first.tag, servers.nextGroup(second))
        assertTrue(servers.contains("Main", "Auto"))
        assertFalse(servers.contains("Main", "C"))
        assertFalse(servers.contains("Auto", "A"))
        assertNull(WidgetServers.saved("{}", "none", null).group(null))
    }

    @Test
    fun `offline selection is bound to the saved config and current membership`() {
        val picked = PendingGroupPicks.Picks("one", linkedMapOf("Main" to "B", "Work" to "gone"))
        val page = WidgetServers.saved(config, "one", picked)
        assertEquals("B", page.group("Main")!!.selected)
        assertNull(page.group("Work")!!.selected)
        assertEquals("Auto", WidgetServers.saved(config, "new", picked).group("Main")!!.selected)
    }

    @Test
    fun `live list expands truncated groups and highlights the actual selection`() {
        val summary = mapOf(
            "tag" to "Main", "selectable" to true, "selected" to "B",
            "items" to listOf(mapOf("tag" to "A")), "itemsTotal" to 2,
        )
        val auto = summary + mapOf("tag" to "Auto", "selectable" to false)
        val servers = WidgetServers.fromCore(listOf(auto, summary)) { tag ->
            assertEquals("Main", tag)
            mapOf("items" to listOf(mapOf("tag" to "A"), mapOf("tag" to "B")))
        }
        assertEquals(WidgetGroup("Main", listOf("A", "B"), "B"), servers.groups.single())
    }

    @Test
    fun `paging is independent and clamps after resize or removal`() {
        val members = (1..13).map { "node $it" }
        val first = WidgetPage(members, 0, 344)
        val second = WidgetPage(members, 1, 344)
        assertEquals(6, first.rows.size)
        assertEquals(2, first.count)
        assertEquals(listOf(listOf("node 13")), second.rows)
        assertEquals(members, (first.rows + second.rows).flatten())
        assertEquals(0, WidgetPage(members.take(2), 8, 200).index)
        assertEquals(0, WidgetPage(emptyList(), 1, 0).index)
        assertEquals(3, WidgetPage(members, 0, 224).rows.size)
    }
}
