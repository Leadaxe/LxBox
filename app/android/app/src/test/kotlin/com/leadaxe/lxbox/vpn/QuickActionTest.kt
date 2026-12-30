package com.leadaxe.lxbox.vpn

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.w3c.dom.Element

/// Быстрое действие выполняется, только если окно открыло само приложение.
class QuickActionTest {

    private val android = "http://schemas.android.com/apk/res/android"

    /// Компоненты исходного манифеста: рабочий каталог теста — модуль `app`.
    private fun component(tag: String, name: String): Element {
        val nodes = DocumentBuilderFactory.newInstance()
            .apply { isNamespaceAware = true }
            .newDocumentBuilder()
            .parse(File("src/main/AndroidManifest.xml"))
            .getElementsByTagName(tag)
        return (0 until nodes.length).map { nodes.item(it) as Element }
            .single { it.getAttributeNS(android, "name") == name }
    }

    private val own = "com.leadaxe.lxbox"
    private val window = "com.leadaxe.lxbox.MainActivity"
    private val actions =
        listOf(QuickAction.CONNECT, QuickAction.DISCONNECT, QuickAction.TOGGLE)

    private fun accepted(
        action: String?,
        component: String?,
        launcher: String?,
        sdk: Int = 34,
    ) = QuickAction.accepted(action, component, launcher, own, sdk)

    @Test
    fun `an action through the alias is taken on every version`() {
        for (a in actions) for (sdk in listOf(24, 29, 30, 36)) {
            assertEquals(a, accepted(a, QuickAction.ALIAS_CLASS, own, sdk))
            // Имя запустившего система может не назвать.
            assertEquals(a, accepted(a, QuickAction.ALIAS_CLASS, null, sdk))
        }
        assertNull(accepted(null, QuickAction.ALIAS_CLASS, own))
    }

    @Test
    fun `an action from another app is dropped`() {
        for (a in actions) {
            assertNull(accepted(a, window, "com.android.shell"))
            assertNull(accepted(a, window, "com.leadaxe.lxbox.other"))
            assertNull(accepted(a, window, null))
            assertNull(accepted(a, null, null))
        }
    }

    @Test
    fun `a shortcut pinned by an older version works as it is`() {
        for (a in actions) {
            assertEquals(a, accepted(a, window, own, 30))
            assertEquals(a, accepted(a, window, own, 36))
            // Ниже Android 11 ярлыков нет, имя система с uid не сверяет.
            assertNull(accepted(a, window, own, 29))
        }
    }

    @Test
    fun `the alias is closed to other apps and opens the main window`() {
        val alias = component("activity-alias", ".QuickActionActivity")
        assertEquals("com.leadaxe.lxbox.QuickActionActivity", QuickAction.ALIAS_CLASS)
        assertEquals("false", alias.getAttributeNS(android, "exported"))
        assertEquals(".MainActivity", alias.getAttributeNS(android, "targetActivity"))
        // Фильтр интентов псевдониму не нужен: запуск только по имени.
        assertEquals(0, alias.getElementsByTagName("intent-filter").length)
    }
}
