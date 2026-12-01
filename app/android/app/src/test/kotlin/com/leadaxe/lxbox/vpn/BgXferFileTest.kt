package com.leadaxe.lxbox.vpn

import java.nio.file.Files
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/// Посылка вызова больше предела Binder создаётся: аргумент крупнее
/// [BgCodec.XFER_INLINE_MAX] (конфиг на `formatConfig` / `checkConfig`) идёт
/// файлом в каталог посылок, и файл переживает запись и чтение целиком.
class BgXferFileTest {

    @Test
    fun `a parcel file is created for an argument above the inline limit`() {
        val dir = Files.createTempDirectory("lxbox-xfer").toFile()
        try {
            val big = BgCodec.encode(
                mapOf("config" to "x".repeat(BgCodec.XFER_INLINE_MAX + 1024)),
            )
            assertTrue(big.size > BgCodec.XFER_INLINE_MAX)

            val f = BgCodec.newXferFile(dir)
            f.writeBytes(big)

            assertEquals(dir.canonicalFile, f.canonicalFile.parentFile)
            assertTrue(f.name.startsWith(BgCodec.XFER_PREFIX))
            assertArrayEquals(big, f.readBytes())
            assertEquals(
                "x".repeat(BgCodec.XFER_INLINE_MAX + 1024),
                (BgCodec.decode(f.readBytes()) as Map<*, *>)["config"],
            )
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `parcel names do not collide`() {
        val dir = Files.createTempDirectory("lxbox-xfer").toFile()
        try {
            val names = (1..20).map { BgCodec.newXferFile(dir).name }.toSet()
            assertEquals(20, names.size)
        } finally {
            dir.deleteRecursively()
        }
    }
}
