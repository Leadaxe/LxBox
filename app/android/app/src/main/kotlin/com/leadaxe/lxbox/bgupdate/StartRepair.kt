package com.leadaxe.lxbox.bgupdate

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.leadaxe.lxbox.MainActivity
import io.flutter.plugin.common.MethodChannel

/**
 * Починка старта VPN, поднятого не страховкой окна (плитка, загрузка,
 * автоматизация, сторож, Always-on…): ядро отвергло конфиг, служба (`:bg`)
 * осталась в `Starting` и просит выключить названные ядром серверы и
 * пересобрать конфиг (фича 478, задача 818). Процесс `:ui`, главный поток.
 *
 * Настройки и сборка живут в Dart, поэтому чинит тот Dart, который есть:
 * 1. окно живо (в том числе свёрнуто) — оно само, своим каналом: второй движок
 *    над теми же файлами настроек держал бы свой кэш;
 * 2. окна нет — движок без окна ([HeadlessEngine]), тот же, что у обновления
 *    по будильнику;
 * 3. идёт фоновый проход обновления — он останавливается, починка ждёт конца.
 *
 * Срок держит служба: отвязалась — [cancel].
 */
object StartRepair {
    private const val TAG = "StartRepair"

    /** Ждём конца фонового прохода или канала окна — проверка раз в столько. */
    private const val POLL_MS = 250L

    /** Движку без окна — на остановку и закрытие после итога или отмены. */
    private const val CLOSE_GRACE_MS = 5_000L

    private val main = Handler(Looper.getMainLooper())

    private class Run(
        val ctx: Context,
        val error: String,
        val done: (ok: Boolean, cancelled: Boolean, error: String) -> Unit,
    ) {
        var engine: HeadlessEngine? = null
        var window: MethodChannel? = null
        var answered = false
    }

    private var run: Run? = null

    /** Служба VPN держит привязку: процессу окна завершаться рано. */
    var bound = false

    fun begin(ctx: Context, error: String, done: (ok: Boolean, cancelled: Boolean, error: String) -> Unit) {
        cancel()
        val r = Run(ctx.applicationContext, error, done)
        run = r
        Log.i(TAG, "the core refused the start — repairing the config: $error")
        proceed(r)
    }

    private fun proceed(r: Run) {
        if (run !== r || r.answered || r.engine != null || r.window != null) return
        when {
            BackgroundUpdate.passRunning -> {
                BackgroundUpdate.haltPass()
                pollLater(r)
            }
            MainActivity.hasLiveWindow() -> askWindow(r)
            else -> startEngine(r)
        }
    }

    private fun pollLater(r: Run) {
        main.postDelayed({ proceed(r) }, POLL_MS)
    }

    private fun askWindow(r: Run) {
        val ch = BackgroundUpdate.windowChannel
        if (ch == null) {
            pollLater(r)
            return
        }
        r.window = ch
        Log.i(TAG, "window is alive — it repairs the config")
        ch.invokeMethod("repairStart", mapOf("error" to r.error), object : MethodChannel.Result {
            override fun success(result: Any?) {
                if (r.window !== ch) return
                val m = result as? Map<*, *>
                answer(r, m?.get("ok") == true, m?.get("error")?.toString() ?: "",
                    cancelled = m?.get("cancelled") == true)
            }

            override fun error(code: String, message: String?, details: Any?) {
                if (r.window !== ch) return
                Log.w(TAG, "window failed: $message")
                answer(r, false, "")
            }

            // Просьба вытеснена из буфера канала, пока окно загружалось.
            override fun notImplemented() {
                if (r.window !== ch) return
                r.window = null
                pollLater(r)
            }
        })
    }

    /** Окно закрыли посреди починки: доделывает движок без окна (или новое окно). */
    fun windowDetached(ch: MethodChannel) {
        val r = run ?: return
        if (r.window !== ch) return
        r.window = null
        pollLater(r)
    }

    private fun startEngine(r: Run) {
        BackgroundUpdate.repairStarting(r.error)
        val e = HeadlessEngine(r.ctx)
        r.engine = e
        e.start(
            onStarted = { Log.i(TAG, "headless repair started") },
            onDone = { closeEngine(r) },
        )
    }

    /** Итог из движка без окна: службе — сразу, движок закроется следом. */
    fun engineAnswered(ok: Boolean, error: String) {
        val r = run ?: return
        if (r.engine == null) return
        answer(r, ok, error)
        main.postDelayed({ closeEngine(r) }, CLOSE_GRACE_MS)
    }

    private fun answer(r: Run, ok: Boolean, error: String, cancelled: Boolean = false) {
        if (r.answered) return
        r.answered = true
        Log.i(TAG, "repair done: ok=$ok")
        r.done(ok, cancelled, error)
    }

    private fun closeEngine(r: Run) {
        val e = r.engine ?: return
        r.engine = null
        answer(r, false, "")
        e.destroy()
        if (run === r) run = null
        BackgroundUpdate.passFinished()
        MainActivity.exitIfWindowless()
    }

    /** Служба больше не ждёт: получила итог, остановлена или вышел срок. */
    fun cancel() {
        val r = run ?: return
        val pending = !r.answered
        r.answered = true
        run = null
        r.window?.let { if (pending) it.invokeMethod("repairCancel", null) }
        r.window = null
        if (r.engine == null) return
        if (pending) {
            Log.i(TAG, "repair cancelled")
            // Dart ещё не поднялся — останавливать нечего, закрыть сразу.
            if (!BackgroundUpdate.haltPass()) {
                closeEngine(r)
                return
            }
        }
        main.postDelayed({ closeEngine(r) }, CLOSE_GRACE_MS)
    }
}
