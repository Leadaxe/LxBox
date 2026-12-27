package com.leadaxe.lxbox.vpn

import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.Locale

/// Статистика использования — язык и регион из настроек телефона.
class UsageLocaleTest {
    private fun parts(tag: String) = UsageLocale.parts(Locale.forLanguageTag(tag))

    @Test
    fun `language and region of the locale`() {
        assertEquals("ru" to "RU", parts("ru-RU"))
        assertEquals("en" to "DE", parts("en-DE"))
        assertEquals("fil" to "PH", parts("fil-PH"))
        assertEquals("es" to "419", parts("es-419"))
    }

    @Test
    fun `no region - no region`() {
        assertEquals("fa" to null, parts("fa"))
    }

    @Test
    fun `script variant and extensions are not taken`() {
        assertEquals("zh" to "CN", parts("zh-Hans-CN"))
        assertEquals("sr" to "RS", parts("sr-Latn-RS-u-nu-latn"))
        assertEquals("de" to "DE", parts("de-DE-1996"))
    }

    @Test
    fun `languages of the list, in order, without regions and repeats`() {
        val list = listOf("en-US", "ru-IL", "en-GB", "zh-Hans-CN").map { Locale.forLanguageTag(it) }
        assertEquals(listOf("en", "ru", "zh"), UsageLocale.languages(list))
        assertEquals(emptyList<String>(), UsageLocale.languages(emptyList()))
    }

    @Test
    fun `old language codes go out as the current ones`() {
        assertEquals("he" to "IL", UsageLocale.parts(Locale("iw", "IL")))
        assertEquals("id" to "ID", UsageLocale.parts(Locale("in", "ID")))
    }

    @Test
    fun `empty or malformed locale sends nothing`() {
        assertEquals(null to null, UsageLocale.parts(null))
        assertEquals(null to null, UsageLocale.parts(Locale.ROOT))
        assertEquals(null to null, parts("und"))
        assertEquals(null to null, UsageLocale.parts(Locale("english", "RUS")))
    }
}
