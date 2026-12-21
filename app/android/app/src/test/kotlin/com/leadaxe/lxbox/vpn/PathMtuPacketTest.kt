package com.leadaxe.lxbox.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// Размер пробы Path MTU: пакет на проводе = заголовок IP, который добавляет
/// ядро (20 у IPv4, 40 у IPv6), плюс всё, что отдано в ping-сокет. Он обязан
/// совпадать с размером, который показывает приложение.
class PathMtuPacketTest {

    @Test
    fun `IPv4 packet on the wire has exactly the probed size`() {
        for (size in listOf(84, 576, 1392, 1440, 1500, 9000)) {
            assertEquals(size, 20 + PathMtuPacket.echoRequest(size, false, 1)!!.size)
        }
    }

    @Test
    fun `IPv6 packet on the wire has exactly the probed size`() {
        for (size in listOf(84, 1280, 1440, 1500, 9000)) {
            assertEquals(size, 40 + PathMtuPacket.echoRequest(size, true, 1)!!.size)
        }
    }

    @Test
    fun `smallest size is the IP and ICMP headers alone`() {
        assertNotNull(PathMtuPacket.echoRequest(28, false, 1))
        assertNull(PathMtuPacket.echoRequest(27, false, 1))
        assertNotNull(PathMtuPacket.echoRequest(48, true, 1))
        assertNull(PathMtuPacket.echoRequest(47, true, 1))
    }

    @Test
    fun `request carries the echo type and the sequence number`() {
        val v4 = PathMtuPacket.echoRequest(84, false, 0xABCD)!!
        assertEquals(8, v4[0].toInt() and 0xff)
        assertEquals(0xAB, v4[6].toInt() and 0xff)
        assertEquals(0xCD, v4[7].toInt() and 0xff)
        val v6 = PathMtuPacket.echoRequest(84, true, 0xABCD)!!
        assertEquals(128, v6[0].toInt() and 0xff)
    }

    @Test
    fun `reply of any length with the same number counts`() {
        val reply = ByteArray(8).also { it[6] = 0xAB.toByte(); it[7] = 0xCD.toByte() }
        assertTrue(PathMtuPacket.isEchoReply(reply, 8, false, 0xABCD))
        assertFalse(PathMtuPacket.isEchoReply(reply, 7, false, 0xABCD))
        assertFalse(PathMtuPacket.isEchoReply(reply, 8, false, 0xABCE))
        // Тип 0 — ответ IPv4; у IPv6 он 129.
        assertFalse(PathMtuPacket.isEchoReply(reply, 8, true, 0xABCD))
        reply[0] = 129.toByte()
        assertTrue(PathMtuPacket.isEchoReply(reply, 8, true, 0xABCD))
    }
}
