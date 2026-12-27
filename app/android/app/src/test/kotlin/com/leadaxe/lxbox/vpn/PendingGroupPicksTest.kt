package com.leadaxe.lxbox.vpn

import com.leadaxe.lxbox.vpn.PendingGroupPicks.Action
import com.leadaxe.lxbox.vpn.PendingGroupPicks.CoreGroup
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.nio.file.Files

/// Выбор группы, сделанный без VPN: решение по паре и применение файла
/// службой (`applyIn`) — один раз, под блокировкой, с отпечатком конфига.
/// Без Android.
class PendingGroupPicksTest {

    private lateinit var dir: File
    private val config = """{"outbounds":[]}"""

    private class FakeCore(
        var groups: Map<String, CoreGroup>?,
        var accept: Boolean = true,
        val onSelect: () -> Unit = {},
    ) : PendingGroupPicks.Core {
        val selects = ArrayList<String>()
        override fun groupTags(): Set<String>? = groups?.keys
        override fun group(tag: String): CoreGroup? = groups?.get(tag)
        override fun select(group: String, member: String): Boolean {
            selects.add("$group=$member")
            onSelect()
            if (accept) {
                val g = groups!!.getValue(group)
                groups = groups!! + (group to g.copy(selected = member))
            }
            return accept
        }
    }

    private fun selector(selected: String, vararg members: String) =
        CoreGroup(selectable = true, selected = selected, members = members.toList())

    @Before
    fun setUp() {
        dir = Files.createTempDirectory("pending_picks").toFile()
        File(dir, "singbox_config.json").writeText(config)
    }

    private fun sha(text: String) = PendingGroupPicks.sha256Hex(text.toByteArray())

    private fun writePicks(
        picks: Map<String, String>,
        configSha: String = sha(config),
        replaced: Any? = null,
    ) {
        val p = JSONObject()
        for ((k, v) in picks) p.put(k, v)
        val j = JSONObject().put("format", 1).put("config_sha256", configSha)
            .put("workspace", "Default").put("picks", p)
        if (replaced != null) j.put(PendingGroupPicks.REPLACED_KEY, replaced)
        File(dir, PendingGroupPicks.FILE).writeText(j.toString())
    }

    private fun replacedMark(): Any? =
        JSONObject(File(dir, PendingGroupPicks.FILE).readText())
            .opt(PendingGroupPicks.REPLACED_KEY)

    private fun picks(): Map<String, String>? {
        val f = File(dir, PendingGroupPicks.FILE)
        if (!f.exists()) return null
        return PendingGroupPicks.parse(f.readText())!!.picks
    }

    @Test
    fun `widget queues only the selected group and the service applies it once`() {
        writePicks(mapOf("Work" to "", "Main" to "A"))
        assertTrue(PendingGroupPicks.queue(dir, sha(config), "Main", "B"))
        assertEquals(mapOf("Work" to "", "Main" to "B"), picks())
        val saved = JSONObject(File(dir, PendingGroupPicks.FILE).readText())
        assertEquals("Default", saved.getString("workspace"))
        val core = FakeCore(mapOf("Main" to selector("A", "A", "B")))
        assertEquals(1, PendingGroupPicks.applyIn(dir, core, fresh = true))
        assertEquals(0, PendingGroupPicks.applyIn(dir, core, fresh = true))
        assertEquals(listOf("Main=B"), core.selects)
        assertEquals(mapOf("Work" to ""), picks())
    }

    @Test
    fun `widget cannot overwrite picks after switching workspace or replacing config`() {
        writePicks(mapOf("Main" to "A"), replaced = sha(config))
        assertFalse(PendingGroupPicks.queue(dir, sha(config), "Main", "B"))
        assertEquals(sha(config), replacedMark())
        File(dir, "singbox_config.json").writeText("{}")
        assertFalse(PendingGroupPicks.queue(dir, sha(config), "Main", "B"))
        assertEquals(mapOf("Main" to "A"), picks())
    }

    @Test
    fun `a different config cannot inherit stale choices in other groups`() {
        writePicks(mapOf("Work" to "old"), configSha = "old")
        assertTrue(PendingGroupPicks.queue(dir, sha(config), "Main", "B"))
        assertEquals(mapOf("Work" to "", "Main" to "B"), picks())
    }

    @Test
    fun `decision table`() {
        val g = selector("G1", "G1", "G2")
        for (fresh in listOf(true, false)) {
            assertEquals(Action.SELECT, PendingGroupPicks.decide("G2", true, g, fresh))
            assertEquals(Action.DROP, PendingGroupPicks.decide("G1", true, g, fresh)) // уже стоит
            assertEquals(Action.KEEP, PendingGroupPicks.decide("G2", true, null, fresh)) // не прочиталась
            assertEquals(Action.KEEP, PendingGroupPicks.decide("", true, g, fresh)) // член после сборки
            // Состав неизвестен — решает ядро.
            assertEquals(Action.SELECT, PendingGroupPicks.decide("G9", true, g.copy(members = null), fresh))
        }
        // Группы или члена нет, не селектор: после старта ядра — снять, в
        // запасном проходе окна (ядро может крутить прежний конфиг) — ждать.
        val gone = listOf(
            PendingGroupPicks.decide("G3", true, g, true),
            PendingGroupPicks.decide("G2", false, null, true),
            PendingGroupPicks.decide("G2", true, g.copy(selectable = false), true),
        )
        assertEquals(listOf(Action.DROP, Action.DROP, Action.DROP), gone)
        val window = listOf(
            PendingGroupPicks.decide("G3", true, g, false),
            PendingGroupPicks.decide("G2", false, null, false),
            PendingGroupPicks.decide("G2", true, g.copy(selectable = false), false),
        )
        assertEquals(listOf(Action.KEEP, Action.KEEP, Action.KEEP), window)
    }

    @Test
    fun `pick made without the VPN goes to the core once`() {
        writePicks(mapOf("GSel" to "G2"))
        val core = FakeCore(mapOf("GSel" to selector("G1", "G1", "G2")))
        val lines = mutableListOf<String>()
        assertEquals(1, PendingGroupPicks.applyIn(dir, core, fresh = true) { lines += it })
        assertEquals(listOf("GSel=G2"), core.selects)
        assertEquals(listOf("pending group pick applied: GSel → G2"), lines)
        assertEquals(null, picks()) // файл удалён
        // Второй проход (окно после службы) — ни вызова, ни ошибки.
        assertEquals(0, PendingGroupPicks.applyIn(dir, core, fresh = true))
        assertEquals(1, core.selects.size)
    }

    @Test
    fun `core already on the member, member or group gone - no call, pair dropped`() {
        writePicks(mapOf("A" to "a1", "B" to "b9", "C" to "c1", "U" to "u1"))
        val core = FakeCore(
            mapOf(
                "A" to selector("a1", "a1", "a2"),
                "B" to selector("b1", "b1", "b2"),
                "U" to CoreGroup(selectable = false, selected = "u2", members = listOf("u1", "u2")),
            ),
        )
        val lines = mutableListOf<String>()
        assertEquals(0, PendingGroupPicks.applyIn(dir, core, fresh = true) { lines += it })
        assertTrue(core.selects.isEmpty())
        // Строка — только о паре, чей член ядро уже держит.
        assertEquals(listOf("pending group pick already in effect: A → a1"), lines)
        assertEquals(null, picks())
    }

    @Test
    fun `refused select keeps the pair for the next start`() {
        writePicks(mapOf("GSel" to "G2"))
        val core = FakeCore(mapOf("GSel" to selector("G1", "G1", "G2")), accept = false)
        assertEquals(0, PendingGroupPicks.applyIn(dir, core, fresh = true))
        assertEquals(mapOf("GSel" to "G2"), picks())
    }

    @Test
    fun `core not answering - not ready, file untouched`() {
        writePicks(mapOf("GSel" to "G2"))
        val core = FakeCore(null)
        assertEquals(PendingGroupPicks.NOT_READY, PendingGroupPicks.applyIn(dir, core, fresh = true))
        assertEquals(mapOf("GSel" to "G2"), picks())
    }

    @Test
    fun `pairs written for another config are not applied`() {
        writePicks(mapOf("GSel" to "G2"), configSha = sha("{\"old\":1}"))
        val core = FakeCore(mapOf("GSel" to selector("G1", "G1", "G2")))
        assertEquals(0, PendingGroupPicks.applyIn(dir, core, fresh = true))
        assertTrue(core.selects.isEmpty())
        assertEquals(mapOf("GSel" to "G2"), picks())
    }

    @Test
    fun `member known only after the build waits, others apply`() {
        writePicks(mapOf("vpn-1" to "", "GSel" to "G2"))
        val core = FakeCore(
            mapOf("vpn-1" to selector("x", "x", "y"), "GSel" to selector("G1", "G1", "G2")),
        )
        assertEquals(1, PendingGroupPicks.applyIn(dir, core, fresh = true))
        assertEquals(mapOf("vpn-1" to ""), picks())
        // Поля окна (слот) переживают запись службы.
        val j = JSONObject(File(dir, PendingGroupPicks.FILE).readText())
        assertEquals("Default", j.getString("workspace"))
        assertEquals(sha(config), j.getString("config_sha256"))
    }

    @Test
    fun `assistant pick forgets the group`() {
        writePicks(mapOf("GSel" to "G2", "vpn-1" to "x"))
        PendingGroupPicks.forget(dir, "GSel")
        assertEquals(mapOf("vpn-1" to "x"), picks())
        PendingGroupPicks.forget(dir, "vpn-1")
        assertFalse(File(dir, PendingGroupPicks.FILE).exists())
    }

    @Test
    fun `no file - nothing asked of the core`() {
        val core = FakeCore(mapOf("GSel" to selector("G1", "G1", "G2")))
        assertEquals(0, PendingGroupPicks.applyIn(dir, core, fresh = true))
        assertTrue(core.selects.isEmpty())
    }

    @Test
    fun `window pass on the old core keeps pairs whose group or member is missing`() {
        writePicks(mapOf("A" to "a9", "B" to "b1"))
        val core = FakeCore(mapOf("A" to selector("a1", "a1", "a2")))
        assertEquals(0, PendingGroupPicks.applyIn(dir, core, fresh = false))
        assertTrue(core.selects.isEmpty())
        assertEquals(mapOf("A" to "a9", "B" to "b1"), picks())
    }

    @Test
    fun `pair changed during the core call is not removed`() {
        writePicks(mapOf("GSel" to "G2", "Other" to "o1"))
        // Пока ядро выбирает, окно записало новый выбор той же группы.
        val core = FakeCore(
            mapOf("GSel" to selector("G1", "G1", "G2", "G3"), "Other" to selector("o1", "o1")),
            onSelect = { writePicks(mapOf("GSel" to "G3", "Other" to "o1")) },
        )
        assertEquals(1, PendingGroupPicks.applyIn(dir, core, fresh = true))
        // GSel изменилась — осталась; Other («уже стоит») снята.
        assertEquals(mapOf("GSel" to "G3"), picks())
    }

    @Test
    fun `file lock is not held during the core call`() {
        writePicks(mapOf("GSel" to "G2"))
        var forgotten = false
        // forget из другого потока во время вызова не ждёт применения.
        val core = FakeCore(
            mapOf("GSel" to selector("G1", "G1", "G2")),
            onSelect = {
                val t = Thread { PendingGroupPicks.forget(dir, "Nope"); forgotten = true }
                t.start()
                t.join(2000)
            },
        )
        PendingGroupPicks.applyIn(dir, core, fresh = true)
        assertTrue(forgotten)
    }

    @Test
    fun `pair recomputed for another config during the core call is not removed`() {
        writePicks(mapOf("GSel" to "G2"))
        // Пока ядро выбирает, окно пересчитало пары под новую сборку (тот же
        // член, другой отпечаток).
        val core = FakeCore(
            mapOf("GSel" to selector("G1", "G1", "G2")),
            onSelect = { writePicks(mapOf("GSel" to "G2"), configSha = sha("{\"new\":1}")) },
        )
        assertEquals(1, PendingGroupPicks.applyIn(dir, core, fresh = true))
        assertEquals(mapOf("GSel" to "G2"), picks())
    }

    @Test
    fun `settings replaced mark with no pairs - nothing asked and mark kept`() {
        writePicks(emptyMap(), replaced = sha("{\"old\":1}"))
        val before = File(dir, PendingGroupPicks.FILE).readText()
        val core = FakeCore(mapOf("GSel" to selector("G1", "G1", "G2")))
        assertEquals(0, PendingGroupPicks.applyIn(dir, core, fresh = true))
        assertEquals(0, PendingGroupPicks.applyIn(dir, core, fresh = false))
        PendingGroupPicks.forget(dir, "GSel")
        assertTrue(core.selects.isEmpty())
        assertEquals(before, File(dir, PendingGroupPicks.FILE).readText())
    }

    @Test
    fun `settings replaced mark survives the last pair applied or forgotten`() {
        writePicks(mapOf("GSel" to "G2"), replaced = sha("{\"old\":1}"))
        val core = FakeCore(mapOf("GSel" to selector("G1", "G1", "G2")))
        assertEquals(1, PendingGroupPicks.applyIn(dir, core, fresh = true))
        assertEquals(emptyMap<String, String>(), picks())
        assertEquals(sha("{\"old\":1}"), replacedMark())
        assertEquals("Default", JSONObject(File(dir, PendingGroupPicks.FILE).readText()).getString("workspace"))

        writePicks(mapOf("GSel" to "G2"), replaced = true)
        PendingGroupPicks.forget(dir, "GSel")
        assertEquals(emptyMap<String, String>(), picks())
        assertEquals(true, replacedMark())
    }

    @Test
    fun `config predates settings - mark over the same config refuses, other config does not`() {
        // Нет файла пар.
        assertFalse(PendingGroupPicks.configPredatesSettings(dir))
        // Файл без отметки.
        writePicks(mapOf("GSel" to "G2"))
        assertFalse(PendingGroupPicks.configPredatesSettings(dir))
        // Отметка поверх того же конфига.
        writePicks(emptyMap(), replaced = sha(config))
        assertTrue(PendingGroupPicks.configPredatesSettings(dir))
        // Конфиг с тех пор переписан (сборка, импорт).
        File(dir, "singbox_config.json").writeText("{\"rebuilt\":1}")
        assertFalse(PendingGroupPicks.configPredatesSettings(dir))
        // Отметка без отпечатка (файл до отпечатка, пустая строка).
        writePicks(emptyMap(), replaced = true)
        assertTrue(PendingGroupPicks.configPredatesSettings(dir))
        writePicks(emptyMap(), replaced = "")
        assertTrue(PendingGroupPicks.configPredatesSettings(dir))
        writePicks(emptyMap(), replaced = false)
        assertFalse(PendingGroupPicks.configPredatesSettings(dir))
    }
}
