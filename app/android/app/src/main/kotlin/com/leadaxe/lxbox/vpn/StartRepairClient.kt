package com.leadaxe.lxbox.vpn

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import com.leadaxe.lxbox.bgupdate.StartRepairService
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/// Итог починки. [error] — последний отказ ядра; пусто — нового отказа нет.
sealed class StartRepairOutcome {
    override fun toString(): String = when (this) {
        Repaired -> "repaired"
        Cancelled -> "cancelled"
        Abandoned -> "abandoned"
        is Failed -> "failed"
    }

    object Repaired : StartRepairOutcome()
    /// Отменил человек в окне.
    object Cancelled : StartRepairOutcome()
    /// Старт больше не наш: Stop, служба уничтожена.
    object Abandoned : StartRepairOutcome()
    class Failed(val error: String) : StartRepairOutcome()
}

/// Чем кончился старт, который ядро отвергло.
sealed class RepairedStart {
    /// Повтор удался: VPN поднят.
    object Up : RepairedStart()
    /// Старт больше не наш: статусом распорядился тот, кто его остановил.
    object NotOurs : RepairedStart()
    /// Отменил человек в окне — остановить как Stop.
    object Cancelled : RepairedStart()
    class Refused(val error: Throwable) : RepairedStart()
}

/// Ядро отвергло старт ([refused]): починить конфиг и повторить — **один раз**.
/// Отказ повтора — конец старта: он идёт в обычную остановку с ошибкой, а она
/// снимает «VPN желателен», и сторож с перезапуском системой старт не повторяют.
///
/// Не чинится: старт ведёт страховка окна ([guarded]) — отказ разберёт она;
/// старт уже остановлен; блокировка `cache.db` — у неё своя страховка.
suspend fun repairStartOnce(
    refused: Throwable,
    guarded: Boolean,
    alive: () -> Boolean,
    repair: suspend (error: String, alive: () -> Boolean) -> StartRepairOutcome,
    retry: () -> Unit,
): RepairedStart {
    val core = refused.message ?: ""
    if (guarded || core.isBlank() || !alive() || CacheDbLockRetry.isLockTimeout(refused)) {
        return RepairedStart.Refused(refused)
    }
    val outcome = repair(core, alive)
    if (!alive()) return RepairedStart.NotOurs
    return when (outcome) {
        StartRepairOutcome.Abandoned -> RepairedStart.NotOurs
        StartRepairOutcome.Cancelled -> RepairedStart.Cancelled
        is StartRepairOutcome.Failed -> RepairedStart.Refused(
            if (outcome.error.isBlank()) refused else Exception(outcome.error),
        )
        StartRepairOutcome.Repaired -> try {
            retry()
            RepairedStart.Up
        } catch (t: Throwable) {
            RepairedStart.Refused(t)
        }
    }
}

/// Просьба процессу `:ui` починить конфиг, который отвергло ядро
/// ([StartRepairService]). Привязка живёт ровно на время ожидания: снята —
/// починка на той стороне отменяется.
object StartRepairClient {
    /// Дольше человек не ждёт: старт кончается ошибкой ядра, как раньше.
    const val LIMIT_MS = 60_000L

    /// Как быстро ожидание замечает Stop.
    private const val ALIVE_POLL_MS = 100L

    /// [alive] — старт всё ещё нужен; проверяется, пока идёт ожидание.
    suspend fun repair(ctx: Context, error: String, alive: () -> Boolean): StartRepairOutcome =
        withContext(Dispatchers.Main) {
            val app = ctx.applicationContext ?: ctx
            val result = CompletableDeferred<StartRepairOutcome>()
            val inbox = Messenger(object : Handler(Looper.getMainLooper()) {
                override fun handleMessage(msg: Message) {
                    if (msg.what != StartRepairService.MSG_DONE) return
                    val d = msg.data
                    result.complete(
                        when {
                            d.getBoolean(StartRepairService.KEY_OK) -> StartRepairOutcome.Repaired
                            d.getBoolean(StartRepairService.KEY_CANCELLED) -> StartRepairOutcome.Cancelled
                            else -> StartRepairOutcome.Failed(d.getString(StartRepairService.KEY_ERROR) ?: "")
                        },
                    )
                }
            })
            val conn = object : ServiceConnection {
                override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
                    val m = Message.obtain(null, StartRepairService.MSG_BEGIN)
                    m.data = Bundle().apply { putString(StartRepairService.KEY_ERROR, error) }
                    m.replyTo = inbox
                    runCatching { Messenger(service).send(m) }.onFailure { gone() }
                }

                // Процесс окна погиб посреди починки: второй раз не начинать.
                override fun onServiceDisconnected(name: ComponentName?) = gone()
                override fun onBindingDied(name: ComponentName?) = gone()
                override fun onNullBinding(name: ComponentName?) = gone()

                private fun gone() {
                    result.complete(StartRepairOutcome.Failed(""))
                }
            }
            try {
                val ok = runCatching {
                    app.bindService(
                        Intent(app, StartRepairService::class.java), conn, Context.BIND_AUTO_CREATE,
                    )
                }.getOrDefault(false)
                if (!ok) return@withContext StartRepairOutcome.Failed("")
                await(result, alive)
            } finally {
                // По контракту bindService привязку надо снять и при отказе.
                withContext(NonCancellable) { runCatching { app.unbindService(conn) } }
            }
        }

    /// Ждать [result] не дольше [limitMs]; старт стал не нужен — сразу выйти.
    internal suspend fun await(
        result: CompletableDeferred<StartRepairOutcome>,
        alive: () -> Boolean,
        limitMs: Long = LIMIT_MS,
    ): StartRepairOutcome =
        withTimeoutOrNull(limitMs) {
            while (true) {
                if (!alive()) return@withTimeoutOrNull StartRepairOutcome.Abandoned
                withTimeoutOrNull(ALIVE_POLL_MS) { result.await() }
                    ?.let { return@withTimeoutOrNull if (alive()) it else StartRepairOutcome.Abandoned }
            }
            @Suppress("UNREACHABLE_CODE")
            StartRepairOutcome.Abandoned
        } ?: StartRepairOutcome.Failed("")
}
