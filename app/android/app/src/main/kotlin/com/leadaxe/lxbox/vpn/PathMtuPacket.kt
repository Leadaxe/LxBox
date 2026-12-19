package com.leadaxe.lxbox.vpn

/// Размер и содержимое эхо-запроса Path MTU — чистый расчёт, без Android.
///
/// `size` везде — IP-пакет целиком. В ping-сокет отдаётся сообщение ICMP
/// вместе со своим заголовком (8 байт), ядро добавляет только заголовок IP,
/// поэтому из `size` вычитается он один.
internal object PathMtuPacket {
    private const val IP_HEADER_V4 = 20
    private const val IP_HEADER_V6 = 40
    private const val ICMP_HEADER = 8

    private const val ICMP_ECHO_REQUEST = 8
    private const val ICMP_ECHO_REPLY = 0
    private const val ICMPV6_ECHO_REQUEST = 128
    private const val ICMPV6_ECHO_REPLY = 129

    /// Длина сообщения ICMP (заголовок + нагрузка) в IP-пакете `size` байт.
    private fun messageLength(size: Int, v6: Boolean): Int =
        size - if (v6) IP_HEADER_V6 else IP_HEADER_V4

    /// Эхо-запрос: type, code, checksum (ping-сокет считает сам), identifier
    /// (ядро подставит порт сокета), sequence, нагрузка. `null` — в `size` не
    /// помещаются сами заголовки.
    fun echoRequest(size: Int, v6: Boolean, seq: Int): ByteArray? {
        val length = messageLength(size, v6)
        if (length < ICMP_HEADER) return null
        val packet = ByteArray(length)
        packet[0] = (if (v6) ICMPV6_ECHO_REQUEST else ICMP_ECHO_REQUEST).toByte()
        packet[6] = (seq shr 8).toByte()
        packet[7] = seq.toByte()
        for (i in ICMP_HEADER until length) packet[i] = i.toByte()
        return packet
    }

    /// Первые `length` байт `buf` — эхо-ответ на запрос `seq`. Годится ответ
    /// любой длины от заголовка: часть серверов обрезает эхо.
    fun isEchoReply(buf: ByteArray, length: Int, v6: Boolean, seq: Int): Boolean {
        if (length < ICMP_HEADER) return false
        val type = buf[0].toInt() and 0xff
        val replySeq = ((buf[6].toInt() and 0xff) shl 8) or (buf[7].toInt() and 0xff)
        return type == (if (v6) ICMPV6_ECHO_REPLY else ICMP_ECHO_REPLY) &&
            replySeq == (seq and 0xffff)
    }
}
