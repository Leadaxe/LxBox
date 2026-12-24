package com.leadaxe.lxbox.vpn

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.nekohasekai.libbox.CommandClient
import io.nekohasekai.libbox.ConnectionTestAttr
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
            run.session.getAndSet(null)?.runCatching { stopAndClose { goClose() } }
            current.compareAndSet(run, null)
        }
    }

    /// §774 — проверка оборвалась (бюджет клиента вышел или ядро вернуло ошибку):
    /// то, что ядро уже прислало (адрес, задержка, mapping после фазы mapping), —
    /// частичный итог с `partial`; адреса нет — [failure] как есть.
    /// Фильтрация в частичном итоге всегда 0: её результат приходит только итогом.
    private fun partialOr(p: STUNTestProgress?, failure: Map<String, Any>): Map<String, Any> {
        val addr = p?.externalAddr ?: ""
        if (p == null || addr.isEmpty()) return failure
        return mapOf(
            "external_addr" to addr,
            "latency_ms" to p.latencyMs,
            "nat_mapping" to p.natMapping,
            "nat_filtering" to 0,
            "nat_type_supported" to true,
            "partial" to true,
        )
    }

    /// Отмена идущей проверки: вызов [run] вернётся с `{error: cancelled}`.
    fun stop() {
        val run = current.getAndSet(null) ?: return
        run.finish(mapOf("error" to "cancelled", "cancelled" to true))
        run.session.getAndSet(null)?.runCatching { stopAndClose { goClose() } }
    }

    private fun attrs(list: List<ConnectionTestAttr>): List<Map<String, String>> =
        list.map { mapOf("key" to it.key, "value" to it.value) }

    /// Колбэки из Go-потока: исключения наружу не выходят (JNI abort).
    private class Callback(private val run: Run) : STUNTestStagesHandler {
        override fun onProgress(p: STUNTestProgress) {
            runCatching {
                if (current.get() !== run) return@runCatching
                run.last.set(p)
                emitter.offer(mapOf(
                    "gen" to run.gen,
                    "phase" to p.phase,
                    "external_addr" to p.externalAddr,
                    "latency_ms" to p.latencyMs,
                    "nat_mapping" to p.natMapping,
                ))
            }
        }

        override fun onStage(stage: ConnectionTestStage) {
            runCatching {
                if (current.get() !== run) return@runCatching
                emitter.offer(mapOf(
                    "gen" to run.gen,
                    "event" to "stage",
                    "id" to stage.id,
                    "parent" to stage.parent,
                    "kind" to stage.kind,
                    "subject" to stage.subject,
                    "start_ms" to stage.startMs,
                    "duration_ms" to stage.durationMs,
                    "result" to stage.result,
                    "error" to stage.errorMessage,
                    "attrs" to attrs(stage.attrs),
                ))
            }
        }

        override fun onResult(r: STUNTestStagesResult) {
            runCatching {
                val routing = mapOf(
                    "routed" to r.routed,
                    "root_cause" to r.rootCause,
                    "stages_truncated" to r.stagesTruncated,
                )
                val error = r.error
                if (error.isNotEmpty()) {
                    // Провал проверки (STUN или отказ роутера): поля STUN пусты.
                    run.finish(routing + ("error" to error))
                    return@runCatching
                }
                run.finish(routing + mapOf(
                    "external_addr" to r.externalAddr,
                    "latency_ms" to r.latencyMs,
                    "nat_mapping" to r.natMapping,
                    "nat_filtering" to r.natFiltering,
                    "nat_type_supported" to r.natTypeSupported,
                ))
            }
        }

        override fun onError(message: String) {
            runCatching {
                Log.d(TAG, "stun test error: $message")
                run.finish(partialOr(run.last.get(), mapOf("error" to message)))
            }
        }
    }
}
