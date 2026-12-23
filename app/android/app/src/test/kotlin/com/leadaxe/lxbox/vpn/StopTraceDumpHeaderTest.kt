package com.leadaxe.lxbox.vpn

import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.TimeZone

/// Первая строка файла дампа зависшей остановки: дата записи и версии.
/// По ней старый дамп в свежем паке поддержки отличают от нового.
class StopTraceDumpHeaderTest {

    private val msk = TimeZone.getTimeZone("GMT+03:00")

    @Test
    fun `header carries the wall clock date with the zone and the versions`() {
        // 2026-12-22T16:11:05Z
        val at = 1_797_955_865_000L
        assertEquals(
            "[stop] dump written 2026-12-22T19:11:05+03:00 app=2.26.6 build=2260604 core=1.14.10-lx.59",
            StopTrace.dumpHeader(at, "app=2.26.6 build=2260604 core=1.14.10-lx.59", msk),
        )
    }

    @Test
    fun `header without versions is still dated`() {
        assertEquals(
            "[stop] dump written 2026-12-22T16:11:05Z",
            StopTrace.dumpHeader(1_797_955_865_000L, "  ", TimeZone.getTimeZone("UTC")),
        )
    }
}
