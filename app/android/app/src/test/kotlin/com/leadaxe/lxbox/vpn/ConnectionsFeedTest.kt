package com.leadaxe.lxbox.vpn

import org.junit.Assert.assertEquals
import org.junit.Test

/// 605 — два клиента ядра, один поток соединений у окна. Снимок здесь — карта
/// «id → открыто», окно читает её как профайлер: пропажа или `false` —
/// закрытие.
class ConnectionsFeedTest {

    private val emitted = ArrayList<Any>()
    private val feed = ConnectionsFeed { emitted += it }

    /// Журнал открытий и закрытий, который окно получит из выданных снимков.
    private fun journal(): List<String> {
        val open = LinkedHashSet<String>()
        val log = ArrayList<String>()
        for (s in emitted) {
            @Suppress("UNCHECKED_CAST")
            val snap = s as Map<String, Boolean>
            for ((id, isOpen) in snap) if (isOpen && open.add(id)) log += "open $id"
            for (id in open.toList()) if (snap[id] != true) {
                open -= id
                log += "close $id"
            }
        }
        return log
    }

    @Test
    fun `lagging screen snapshots do not close and reopen a connection`() {
        feed.profilerUp(1)
        feed.fromProfiler(1) { mapOf("x" to true) }
        feed.fromScreen { emptyMap<String, Boolean>() } // ещё не видел x
        feed.fromProfiler(1) { mapOf("x" to true) }
        feed.fromProfiler(1) { mapOf("x" to false) }
        feed.fromScreen { mapOf("x" to true) } // ещё не видел закрытия
        feed.fromScreen { mapOf("x" to false) }
        assertEquals(listOf("open x", "close x"), journal())
    }

    @Test
    fun `the screen client feeds until the profiler delivers and after it is gone`() {
        feed.fromScreen { "s1" }
        feed.profilerUp(1)
        feed.fromScreen { "s2" }
        feed.fromProfiler(1) { "p1" }
        feed.fromScreen { "hidden" }
        feed.profilerDown()
        feed.fromScreen { "s3" }
        assertEquals(listOf<Any>("s1", "s2", "p1", "s3"), emitted)
    }

    @Test
    fun `a late snapshot of a removed or replaced profiler client is dropped`() {
        feed.profilerUp(1)
        feed.fromProfiler(1) { "p1" }
        feed.profilerDown()
        feed.fromProfiler(1) { "late" }
        feed.fromScreen { "s1" }
        feed.profilerUp(2)
        feed.fromProfiler(1) { "late" }
        feed.profilerLost(1)
        feed.fromProfiler(2) { "p2" }
        feed.profilerLost(1)
        feed.fromScreen { "hidden" }
        assertEquals(listOf<Any>("p1", "s1", "p2"), emitted)
    }

    @Test
    fun `a broken profiler stream gives the feed back to the screen client`() {
        feed.profilerUp(1)
        feed.fromProfiler(1) { "p1" }
        feed.profilerLost(1)
        feed.fromScreen { "s1" }
        assertEquals(listOf<Any>("p1", "s1"), emitted)
    }

    @Test
    fun `a new subscriber gets the snapshot of the current source`() {
        feed.repeat(profiler = { "p" }, screen = { "s" })
        feed.profilerUp(1)
        feed.fromProfiler(1) { "p1" }
        feed.repeat(profiler = { "p" }, screen = { "s" })
        feed.repeat(profiler = { null }, screen = { "s" })
        assertEquals(listOf<Any>("s", "p1", "p"), emitted)
    }
}
