package com.leadaxe.lxbox.vpn

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/// Разрешение SSH-сервера Tailscale — файл на диске.
class SecurityFeaturesTest {
    @Test
    fun `the permission is stored, taken back and repeated`() {
        val dir = Files.createTempDirectory("security_features").toFile()
        try {
            val f = File(dir, "allow")
            assertTrue(SecurityFeatures.store(f, false))
            repeat(2) {
                assertTrue(SecurityFeatures.store(f, true))
                assertTrue(f.exists())
            }
            assertTrue(SecurityFeatures.store(f, false))
            assertFalse(f.exists())
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `a permission that was not stored is reported`() {
        assertFalse(SecurityFeatures.store(File("/nonexistent/dir/allow"), true))
    }
}
