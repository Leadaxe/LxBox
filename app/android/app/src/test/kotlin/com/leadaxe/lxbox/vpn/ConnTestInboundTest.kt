package com.leadaxe.lxbox.vpn

import org.junit.Assert.assertEquals
import org.junit.Test

/// Проверка соединения входит в роутер через inbound своего режима — тот же,
/// к которому шаблон привязывает sniff (`wizard_template.json`): иначе домена
/// нет и доменное правило проходит мимо (QA задачи 790).
class ConnTestInboundTest {
    @Test
    fun vpnModesEnterThroughTun() {
        assertEquals("tun-in", ConnTestInbound.forHasTun(true))
    }

    @Test
    fun proxyModeEntersThroughMixed() {
        assertEquals("mixed-in", ConnTestInbound.forHasTun(false))
    }

    @Test
    fun anyAppGetsSyntheticPackage() {
        assertEquals(ConnTestInbound.ANY_APP_PACKAGE, ConnTestInbound.packageFor(""))
        assertEquals("org.telegram.messenger", ConnTestInbound.packageFor("org.telegram.messenger"))
    }
}
