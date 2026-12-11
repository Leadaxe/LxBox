package com.leadaxe.lxbox.vpn

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test

/// Сроки старта и перезапуска ядра в процессе VPN: формула порога
/// `connecting` окна плюс надбавки, счёт узлов по конфигу, Debug-override.
class CoreHangLimitsTest {

    @After
    fun tearDown() {
        CoreHangLimits.overrideMs = null
    }

    @Test
    fun `restart limit is the start formula plus 20 s, at most 260 s`() {
        // 30 узлов без WireGuard: база 15 с.
        assertEquals(35_000L, CoreHangLimits.reloadMs(30, 0))
        // 20 WARP и 30 прочих: 15 + 200 = 215 с.
        assertEquals(235_000L, CoreHangLimits.reloadMs(50, 20))
        // Профиль из жалобы: 257 узлов, 50 WARP — потолок 240 + 20.
        assertEquals(260_000L, CoreHangLimits.reloadMs(257, 50))
        // Узловая часть: 300 узлов → 30 с.
        assertEquals(50_000L, CoreHangLimits.reloadMs(300, 0))
    }

    @Test
    fun `start limit is the start formula plus 10 s`() {
        assertEquals(25_000L, CoreHangLimits.startMs(0, 0))
        assertEquals(250_000L, CoreHangLimits.startMs(257, 50))
    }

    @Test
    fun `debug override replaces both limits exactly`() {
        CoreHangLimits.overrideMs = 1_000L
        assertEquals(1_000L, CoreHangLimits.reloadMs(257, 50))
        assertEquals(1_000L, CoreHangLimits.startMs(0, 0))
    }

    @Test
    fun `counts tagged outbounds and endpoints like the window`() {
        val cfg = """
            {"outbounds":[{"type":"vless","tag":"a"},{"type":"urltest","tag":"auto"},{"type":"direct"}],
             "endpoints":[{"type":"wireguard","tag":"w1"},{"type":"wireguard","tag":"w2"},{"type":"tailscale","tag":"ts"}]}
        """.trimIndent()
        assertEquals(Pair(5, 3), CoreHangLimits.count(cfg))
        assertEquals(Pair(0, 0), CoreHangLimits.count("not json"))
        assertEquals(Pair(0, 0), CoreHangLimits.count("{}"))
    }

    @Test
    fun `seconds in the reason round up`() {
        assertEquals(260L, CoreHangLimits.seconds(260_000L))
        assertEquals(1L, CoreHangLimits.seconds(1L))
    }
}
