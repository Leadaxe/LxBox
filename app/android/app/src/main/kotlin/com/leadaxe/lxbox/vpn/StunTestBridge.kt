package com.leadaxe.lxbox.vpn

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.nekohasekai.libbox.CommandClient
import io.nekohasekai.libbox.STUNTestHandler
import io.nekohasekai.libbox.STUNTestProgress
import io.nekohasekai.libbox.STUNTestResult
import io.nekohasekai.libbox.STUNTestSession
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/// §774 — STUN-проверка ядром через исходящий (`CommandClient.startSTUNTest`,
/// метод ядра `StartSTUNTest`): внешний адрес, задержка, тип NAT.
///
/// Общий для боевого ядра ([BoxCommandClient.stunTest]) и probe-сессии
/// ([ProbeSession.stunTest]): клиента передаёт вызывающий. Вызов блокирующий —
/// ждёт итог, не дольше таймаута, и закрывает сессию (своего таймаута у метода
/// ядра нет). Фазы — событиями в `lxbox/cc/stun_test`. Одна проверка за раз:
/// новая или [stop] закрывает прежнюю.
internal object StunTestBridge {
    private const val TAG = "StunTestBridge"

    private val gen = AtomicInteger(0)
    private val current = AtomicReference<Run?>(null)
    private val emitter by lazy {
        EventEmitter(Handler(Looper.getMainLooper())) { StreamSinks.ccStunTestSink }
    }

    private class Run(val gen: Int) {
        val done = CountDownLatch(1)
        val result = AtomicReference<Map<String, Any>?>(null)
        val session = AtomicReference<STUNTestSession?>(null)

        fun finish(r: Map<String, Any>) {
            if (result.compareAndSet(null, r)) done.countDown()
        }
    }

    fun run(client: CommandClient, server: String, tag: String, timeoutMs: Int): Map<String, Any> {
        stop()
        val run = Run(gen.incrementAndGet())
        current.set(run)
        try {
            val session = runCatching {
                client.startSTUNTest(server, tag, Callback(run))
            }.getOrElse {
                return mapOf("error" to (it.message ?: "start stun test failed"))
            }
            run.session.set(session)
            val ms = if (timeoutMs > 0) timeoutMs.toLong() else 30_000L
            if (!run.done.await(ms, TimeUnit.MILLISECONDS)) {
                run.finish(mapOf("error" to "timeout", "timeout" to true))
            }
            return run.result.get() ?: mapOf("error" to "cancelled")
        } finally {
            run.session.getAndSet(null)?.runCatching { close() }
            current.compareAndSet(run, null)
        }
    }

    /// Отмена идущей проверки: вызов [run] вернётся с `{error: cancelled}`.
    fun stop() {
        val run = current.getAndSet(null) ?: return
        run.finish(mapOf("error" to "cancelled", "cancelled" to true))
        run.session.getAndSet(null)?.runCatching { close() }
    }

    /// Колбэки из Go-потока: исключения наружу не выходят (JNI abort).
    private class Callback(private val run: Run) : STUNTestHandler {
        override fun onProgress(p: STUNTestProgress?) {
            runCatching {
                if (p == null || current.get() !== run) return@runCatching
                emitter.offer(mapOf(
                    "gen" to run.gen,
                    "phase" to p.getPhase(),
                    "external_addr" to (p.getExternalAddr() ?: ""),
                    "latency_ms" to p.getLatencyMs(),
                ))
            }
        }

        override fun onResult(r: STUNTestResult?) {
            runCatching {
                if (r == null) {
                    run.finish(mapOf("error" to "empty result"))
                    return@runCatching
                }
                run.finish(mapOf(
                    "external_addr" to (r.getExternalAddr() ?: ""),
                    "latency_ms" to r.getLatencyMs(),
                    "nat_mapping" to r.getNATMapping(),
                    "nat_filtering" to r.getNATFiltering(),
                    "nat_type_supported" to r.getNATTypeSupported(),
                ))
            }
        }

        override fun onError(message: String?) {
            runCatching {
                Log.d(TAG, "stun test error: $message")
                run.finish(mapOf("error" to (message ?: "stun test failed")))
            }
        }
    }
}
