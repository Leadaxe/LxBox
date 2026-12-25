package com.leadaxe.lxbox.vpn

import com.leadaxe.lxbox.vpn.TaildropTransfer.Status
import io.nekohasekai.libbox.TaildropSendHandler
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream

/// §707 — передача Taildrop, где данные просит ядро: куски, несколько файлов,
/// пустой файл, отмена, ошибки, закрытие потоков.
class TaildropTransferTest {

    private class Source(bytes: ByteArray) : ByteArrayInputStream(bytes) {
        var closed = false
        override fun close() { closed = true }
    }

    private fun item(s: InputStream, size: Long) = Taildrop.Item("f", size, s)

    /// Как `uploadTaildropFiles` ядра: кусками до пустого ответа, файл за файлом.
    private suspend fun pull(h: TaildropSendHandler, files: Int, max: Int): List<ByteArray> =
        (0 until files).map { i ->
            val out = ByteArrayOutputStream()
            while (true) {
                val chunk = h.readChunk(i, max)
                if (chunk.isEmpty()) break
                assertTrue(chunk.size <= max)
                out.write(chunk)
                h.onProgress(i, out.size().toLong())
            }
            h.onFileCompleted(i, out.size().toLong())
            out.toByteArray()
        }

    @Test
    fun sendsFilesInChunksAndReportsProgress() = runBlocking {
        val a = ByteArray(10) { it.toByte() }
        val c = ByteArray(8) { (it + 50).toByte() }
        val src = listOf(Source(a), Source(ByteArray(0)), Source(c))
        val progress = ArrayList<Pair<Int, Long>>()
        val t = TaildropTransfer(src.map { item(it, 0) }) { n, b -> progress.add(n to b) }
        var got = emptyList<ByteArray>()
        val out = t.run { got = pull(it, 3, 4) }
        assertEquals(Status.SENT, out.status)
        assertArrayEquals(a, got[0])
        assertEquals(0, got[1].size)
        assertArrayEquals(c, got[2])
        assertEquals(0 to 4L, progress.first())
        assertTrue(progress.contains(2 to 10L))
        assertEquals(3 to 18L, progress.last())
        assertTrue(src.all { it.closed })
    }

    @Test
    fun zeroReadIsNotTheEndOfTheFile() {
        val s = object : InputStream() {
            var step = 0
            override fun read(): Int = -1
            override fun read(b: ByteArray, off: Int, len: Int): Int = when (step++) {
                0 -> 0
                1 -> { b[off] = 7; 1 }
                else -> -1
            }
        }
        assertArrayEquals(byteArrayOf(7), readTaildropChunk(s, 16))
        assertEquals(0, readTaildropChunk(s, 16).size)
    }

    @Test
    fun cancelStopsTheCoreCallAndClosesFiles() = runBlocking {
        val src = Source(ByteArray(100))
        val t = TaildropTransfer(listOf(item(src, 100))) { _, _ -> }
        val started = CompletableDeferred<Unit>()
        var coreCancelled = false
        val run = async {
            t.run { h ->
                h.readChunk(0, 10)
                started.complete(Unit)
                try {
                    awaitCancellation()
                } catch (e: CancellationException) {
                    coreCancelled = true
                    throw e
                }
            }
        }
        started.await()
        assertFalse(src.closed)
        t.cancel()
        assertEquals(Status.CANCELLED, run.await().status)
        assertTrue(coreCancelled)
        assertTrue(src.closed)
    }

    @Test
    fun cancelBeforeStartNeverCallsTheCore() = runBlocking {
        val src = Source(ByteArray(1))
        val t = TaildropTransfer(listOf(item(src, 1))) { _, _ -> }
        t.cancel()
        var called = false
        assertEquals(Status.CANCELLED, t.run { called = true }.status)
        assertFalse(called)
        assertTrue(src.closed)
    }

    @Test
    fun failuresKeepTheirReason() = runBlocking {
        val broken = object : InputStream() {
            override fun read(): Int = throw IOException("gone")
        }
        assertEquals(
            Status.CANT_READ,
            TaildropTransfer(listOf(item(broken, 5))) { _, _ -> }.run { pull(it, 1, 4) }.status,
        )
        val src = Source(ByteArray(1))
        val failed = TaildropTransfer(listOf(item(src, 1))) { _, _ -> }
            .run { throw IllegalStateException("taildrop send: peer is offline") }
        assertEquals(Status.FAILED, failed.status)
        assertEquals("taildrop send: peer is offline", failed.error)
        assertTrue(src.closed)
        assertEquals(
            Status.INTERRUPTED,
            TaildropTransfer(listOf(item(Source(ByteArray(1)), 1))) { _, _ -> }
                .run { throw CancellationException("context canceled") }.status,
        )
    }

    /// Текст подписки ядра на узле с `disable_taildrop` — не ошибка для экрана.
    @Test
    fun disabledTaildropIsRecognised() {
        assertTrue(isTaildropDisabledError(
            "taildrop inbox recv: rpc error: code = FailedPrecondition desc = Taildrop is disabled on this node",
        ))
        assertFalse(isTaildropDisabledError("taildrop inbox recv: rpc error: code = Unknown desc = closed"))
        assertEquals("ts", emptyTaildropInboxMap("ts")["tag"])
    }
}
