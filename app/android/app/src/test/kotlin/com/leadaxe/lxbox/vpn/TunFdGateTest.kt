package com.leadaxe.lxbox.vpn

import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/// Остановка во время перезапуска (10.12.2026): дескриптор туннеля, открытый
/// после того, как остановка закрыла прежний, обязан закрыться сразу — иначе
/// системный VPN остаётся поднятым при «Stopped» в приложении.
class TunFdGateTest {

    private class Fd(val n: Int) {
        var closed = false
    }

    private fun gate() = TunFdGate<Fd> { it.closed = true }

    @Test
    fun `fd opened after stop is closed at once and not kept`() {
        val g = gate()
        val old = Fd(1)
        assertTrue(g.adopt(old))
        // Stop пришёл посреди перезагрузки: закрывает текущий…
        val taken = g.closeForStop()
        assertSame(old, taken)
        // …а перезагрузка открывает новый уже после этого.
        val late = Fd(2)
        assertFalse(g.adopt(late))
        assertTrue("late fd must be closed", late.closed)
        assertNull("nothing left open after stop", g.peek())
    }

    @Test
    fun `reload in place closes the previous fd and keeps the new one`() {
        val g = gate()
        val a = Fd(1)
        val b = Fd(2)
        assertTrue(g.adopt(a))
        assertTrue(g.adopt(b))
        assertTrue(a.closed)
        assertFalse(b.closed)
        assertSame(b, g.peek())
    }

    @Test
    fun `new start after stop accepts fds again`() {
        val g = gate()
        g.adopt(Fd(1))
        g.closeForStop()
        g.allow()
        val next = Fd(3)
        assertTrue(g.adopt(next))
        assertFalse(next.closed)
        assertSame(next, g.peek())
    }

    @Test
    fun `stop racing with open never leaves an fd open`() {
        repeat(2_000) { round ->
            val g = gate()
            val opened = Fd(round)
            val go = CountDownLatch(1)
            val done = CountDownLatch(2)
            var takenByStop: Fd? = null
            Thread {
                go.await(); g.adopt(opened); done.countDown()
            }.start()
            Thread {
                go.await(); takenByStop = g.closeForStop(); done.countDown()
            }.start()
            go.countDown()
            done.await()
            // Остановка закрывает то, что забрала (как closeFileDescriptor).
            takenByStop?.closed = true
            assertTrue("round $round: fd left open after stop", opened.closed)
            assertNull(g.peek())
        }
    }

    @Test
    fun `close callback runs once per late fd`() {
        val closes = AtomicInteger()
        val g = TunFdGate<Fd> { closes.incrementAndGet() }
        g.closeForStop()
        g.adopt(Fd(1))
        g.adopt(Fd(2))
        assertEquals(2, closes.get())
    }
}
