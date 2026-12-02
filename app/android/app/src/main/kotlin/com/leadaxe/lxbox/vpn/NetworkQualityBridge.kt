package com.leadaxe.lxbox.vpn

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.nekohasekai.libbox.CommandClient
import io.nekohasekai.libbox.NetworkQualityProgress
import io.nekohasekai.libbox.NetworkQualityResult
import io.nekohasekai.libbox.NetworkQualityTestHandler
import io.nekohasekai.libbox.NetworkQualityTestSession
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/// §778 — тест качества сети ядром через исходящий
/// (`CommandClient.startNetworkQualityTest`): задержка в покое, скорость вниз и
/// вверх, RPM под нагрузкой.
///
/// По образцу [StunTestBridge]: вызов блокирующий — ждёт итог, не дольше
/// бюджета, и закрывает сессию. Фазы и цифры по ходу — событиями в
/// `lxbox/cc/network_quality`. Одна проверка за раз: новая или [stop]
/// закрывает прежнюю.
internal object NetworkQualityBridge {
    private const val TAG = "NetworkQualityBridge"

    /// Сверх времени теста: скачать конфиг, поднять соединения.
    private const val SETUP_MARGIN_MS = 15_000L

    private val gen = AtomicInteger(0)
    private val current = AtomicReference<Run?>(null)
    private val emitter by lazy {
        EventEmitter(Handler(Looper.getMainLooper())) { StreamSinks.ccNetworkQualitySink }
    }

    private class Run(val gen: Int) {
        val done = CountDownLatch(1)
        val result = AtomicReference<Map<String, Any>?>(null)
        val session = AtomicReference<NetworkQualityTestSession?>(null)

        fun finish(r: Map<String, Any>) {
            if (result.compareAndSet(null, r)) done.countDown()
        }
    }

    fun run(
        client: CommandClient,
        configUrl: String,
        tag: String,
        maxRuntimeSeconds: Int,
    ): Map<String, Any> {
        stop()
        val run = Run(gen.incrementAndGet())
        current.set(run)
        try {
            val session = runCatching {
                client.startNetworkQualityTest(
                    configUrl, tag, false, maxRuntimeSeconds, false, Callback(run),
                )
            }.getOrElse {
                return mapOf("error" to (it.message ?: "start network quality test failed"))
            }
            run.session.set(session)
            val ms = maxRuntimeSeconds.coerceAtLeast(1) * 1000L + SETUP_MARGIN_MS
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
    private class Callback(private val run: Run) : NetworkQualityTestHandler {
        override fun onProgress(p: NetworkQualityProgress?) {
            runCatching {
                if (p == null || current.get() !== run) return@runCatching
                emitter.offer(mapOf(
                    "gen" to run.gen,
                    "phase" to p.getPhase(),
                    "download_bps" to p.getDownloadCapacity(),
                    "upload_bps" to p.getUploadCapacity(),
                    "download_rpm" to p.getDownloadRPM(),
                    "upload_rpm" to p.getUploadRPM(),
                    "idle_latency_ms" to p.getIdleLatencyMs(),
                    "elapsed_ms" to p.getElapsedMs(),
                    "download_bps_accuracy" to p.getDownloadCapacityAccuracy(),
                    "upload_bps_accuracy" to p.getUploadCapacityAccuracy(),
                    "download_rpm_accuracy" to p.getDownloadRPMAccuracy(),
                    "upload_rpm_accuracy" to p.getUploadRPMAccuracy(),
                ))
            }
        }

        override fun onResult(r: NetworkQualityResult?) {
            runCatching {
                if (r == null) {
                    run.finish(mapOf("error" to "empty result"))
                    return@runCatching
                }
                run.finish(mapOf(
                    "download_bps" to r.getDownloadCapacity(),
                    "upload_bps" to r.getUploadCapacity(),
                    "download_rpm" to r.getDownloadRPM(),
                    "upload_rpm" to r.getUploadRPM(),
                    "idle_latency_ms" to r.getIdleLatencyMs(),
                    "download_bps_accuracy" to r.getDownloadCapacityAccuracy(),
                    "upload_bps_accuracy" to r.getUploadCapacityAccuracy(),
                    "download_rpm_accuracy" to r.getDownloadRPMAccuracy(),
                    "upload_rpm_accuracy" to r.getUploadRPMAccuracy(),
                ))
            }
        }

        override fun onError(message: String?) {
            runCatching {
                Log.d(TAG, "network quality test error: $message")
                run.finish(mapOf("error" to (message ?: "network quality test failed")))
            }
        }
    }
}
