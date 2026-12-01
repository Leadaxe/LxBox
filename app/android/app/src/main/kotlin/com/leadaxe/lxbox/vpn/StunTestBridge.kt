package com.leadaxe.lxbox.vpn

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.nekohasekai.libbox.CommandClient
import io.nekohasekai.libbox.ConnectionTestAttrIterator
import io.nekohasekai.libbox.ConnectionTestStage
import io.nekohasekai.libbox.STUNTestProgress
import io.nekohasekai.libbox.STUNTestSession
import io.nekohasekai.libbox.STUNTestStagesHandler
import io.nekohasekai.libbox.STUNTestStagesResult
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
///
/// Ядро lx.42+ (SPEC 139 §3.5): вызов `startSTUNTestWithStages`; с пустым
/// тегом проверка идёт по правилам маршрутизации и отдаёт этапы теста
/// соединения — событием `event: stage` в тот же канал.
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

        /// §774 — последнее событие фазы: по таймауту клиента — частичный итог.
        val last = AtomicReference<STUNTestProgress?>(null)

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
                client.startSTUNTestWithStages(server, tag, Callback(run))
            }.getOrElse {
                return mapOf("error" to (it.message ?: "start stun test failed"))
            }
            run.session.set(session)
            val ms = if (timeoutMs > 0) timeoutMs.toLong() else 30_000L
            if (!run.done.await(ms, TimeUnit.MILLISECONDS)) {
                run.finish(partialOr(run.last.get(), mapOf("error" to "timeout", "timeout" to true)))
            }
            return run.result.get() ?: mapOf("error" to "cancelled")
        } finally {
            run.session.getAndSet(null)?.runCatching { close() }
            current.compareAndSet(run, null)
        }
    }

    /// §774 — проверка оборвалась (бюджет клиента вышел или ядро вернуло ошибку):
    /// то, что ядро уже прислало (адрес, задержка, mapping после фазы mapping), —
    /// частичный итог с `partial`; адреса нет — [failure] как есть.
    /// Фильтрация в частичном итоге всегда 0: её результат приходит только итогом.
    private fun partialOr(p: STUNTestProgress?, failure: Map<String, Any>): Map<String, Any> {
        val addr = p?.getExternalAddr() ?: ""
        if (p == null || addr.isEmpty()) return failure
        return mapOf(
            "external_addr" to addr,
            "latency_ms" to p.getLatencyMs(),
            "nat_mapping" to p.getNATMapping(),
            "nat_filtering" to 0,
            "nat_type_supported" to true,
            "partial" to true,
        )
    }

    /// Отмена идущей проверки: вызов [run] вернётся с `{error: cancelled}`.
    fun stop() {
        val run = current.getAndSet(null) ?: return
        run.finish(mapOf("error" to "cancelled", "cancelled" to true))
        run.session.getAndSet(null)?.runCatching { close() }
    }

    private fun attrs(iter: ConnectionTestAttrIterator?): ArrayList<Map<String, String>> {
        val out = ArrayList<Map<String, String>>()
        while (iter != null && iter.hasNext()) {
            val a = iter.next() ?: continue
            out.add(mapOf("key" to (a.key() ?: ""), "value" to (a.value() ?: "")))
        }
        return out
    }

    /// Колбэки из Go-потока: исключения наружу не выходят (JNI abort).
    private class Callback(private val run: Run) : STUNTestStagesHandler {
        override fun onProgress(p: STUNTestProgress?) {
            runCatching {
                if (p == null || current.get() !== run) return@runCatching
                run.last.set(p)
                emitter.offer(mapOf(
                    "gen" to run.gen,
                    "phase" to p.getPhase(),
                    "external_addr" to (p.getExternalAddr() ?: ""),
                    "latency_ms" to p.getLatencyMs(),
                    "nat_mapping" to p.getNATMapping(),
                ))
            }
        }

        override fun onStage(stage: ConnectionTestStage?) {
            runCatching {
                if (stage == null || current.get() !== run) return@runCatching
                emitter.offer(mapOf(
                    "gen" to run.gen,
                    "event" to "stage",
                    "id" to stage.id(),
                    "parent" to stage.parent(),
                    "kind" to (stage.kind() ?: ""),
                    "subject" to (stage.subject() ?: ""),
                    "start_ms" to stage.startMs(),
                    "duration_ms" to stage.durationMs(),
                    "result" to stage.result(),
                    "error" to (stage.errorMessage() ?: ""),
                    "attrs" to attrs(stage.attrs()),
                ))
            }
        }

        override fun onResult(r: STUNTestStagesResult?) {
            runCatching {
                if (r == null) {
                    run.finish(mapOf("error" to "empty result"))
                    return@runCatching
                }
                val routing = mapOf(
                    "routed" to r.getRouted(),
                    "root_cause" to r.getRootCause(),
                    "stages_truncated" to r.getStagesTruncated(),
                )
                val error = r.getError() ?: ""
                if (error.isNotEmpty()) {
                    // Провал проверки (STUN или отказ роутера): поля STUN пусты.
                    run.finish(routing + ("error" to error))
                    return@runCatching
                }
                run.finish(routing + mapOf(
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
                run.finish(partialOr(run.last.get(), mapOf("error" to (message ?: "stun test failed"))))
            }
        }
    }
}
