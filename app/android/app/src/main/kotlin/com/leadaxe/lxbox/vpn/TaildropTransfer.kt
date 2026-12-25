package com.leadaxe.lxbox.vpn

import io.nekohasekai.libbox.TaildropSendHandler
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.atomic.AtomicLongArray

/// §707 — одна передача Taildrop: ядро само просит данные ([TaildropSendHandler.readChunk]),
/// конец передачи — возврат его вызова, отмена — отмена корутины этого вызова
/// (ядро рвёт поток). Потоки [items] закрываются здесь при любом исходе.
internal class TaildropTransfer(
    private val items: List<Taildrop.Item>,
    private val onProgress: (filesDone: Int, sentBytes: Long) -> Unit,
) {
    enum class Status { SENT, CANCELLED, CANT_READ, INTERRUPTED, FAILED }

    /// [error] — текст ядра как есть, только у [Status.FAILED].
    class Outcome(val status: Status, val error: String? = null)

    @Volatile private var cancelled = false
    @Volatile private var call: Job? = null
    @Volatile private var cantRead = false
    private val sent = AtomicLongArray(items.size)

    fun cancel() {
        cancelled = true
        call?.cancel()
    }

    /// [core] — вызов ядра: работает, пока файлы не отправлены, бросает ошибку.
    suspend fun run(core: suspend (TaildropSendHandler) -> Unit): Outcome {
        val failure = try {
            coroutineScope {
                val c = async(start = CoroutineStart.LAZY) { core(handler) }
                call = c
                // Отмена могла прийти до присвоения call.
                if (cancelled) c.cancel()
                c.await()
            }
            null
        } catch (e: Exception) {
            e
        } finally {
            for (i in items) runCatching { i.stream.close() }
        }
        return when {
            cancelled -> Outcome(Status.CANCELLED)
            cantRead -> Outcome(Status.CANT_READ)
            failure == null -> Outcome(Status.SENT)
            failure is CancellationException -> Outcome(Status.INTERRUPTED)
            else -> Outcome(Status.FAILED, failure.message?.ifEmpty { null } ?: "failed")
        }
    }

    private val handler = object : TaildropSendHandler {
        override suspend fun readChunk(fileIndex: Int, maxBytes: Int): ByteArray =
            withContext(Dispatchers.IO) {
                try {
                    readTaildropChunk(items[fileIndex].stream, maxBytes)
                } catch (e: IOException) {
                    cantRead = true
                    throw e
                }
            }

        // Колбэки из Go-потока: исключения наружу не выходят (JNI abort).
        override fun onProgress(fileIndex: Int, sentBytes: Long) = report(fileIndex, sentBytes, fileIndex)

        override fun onFileCompleted(fileIndex: Int, sentBytes: Long) =
            report(fileIndex, sentBytes, fileIndex + 1)
    }

    private fun report(fileIndex: Int, sentBytes: Long, filesDone: Int) {
        runCatching {
            if (fileIndex in 0 until sent.length()) sent.set(fileIndex, sentBytes)
            onProgress(filesDone, (0 until sent.length()).sumOf { sent.get(it) })
        }
    }
}

/// Следующий кусок файла, не больше [maxBytes]. Пустой массив для ядра — конец
/// файла, поэтому `read`, вернувший 0, повторяется.
internal fun readTaildropChunk(stream: InputStream, maxBytes: Int): ByteArray {
    val buf = ByteArray(maxBytes)
    while (true) {
        val n = stream.read(buf)
        if (n < 0) return ByteArray(0)
        if (n > 0) return if (n == buf.size) buf else buf.copyOf(n)
    }
}
