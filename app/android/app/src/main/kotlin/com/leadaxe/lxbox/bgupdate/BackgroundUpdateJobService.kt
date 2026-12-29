package com.leadaxe.lxbox.bgupdate

import android.app.job.JobParameters
import android.app.job.JobService
import android.net.ConnectivityManager
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.leadaxe.lxbox.MainActivity
import com.leadaxe.lxbox.vpn.ConfigFile

/**
 * Будильник обновления при закрытом окне (спека 027F, «Фоновый проход при
 * закрытом окне»). Процесс `:ui`, главный поток.
 *
 * 1. Окно живо (в том числе свёрнуто) — окно делает свой проход, движок не
 *    поднимаем.
 * 2. Ближайший срок не наступил — конец за доли секунды.
 * 3. Конфиг от другой версии приложения — окно ещё не открывали после
 *    обновления, миграции хранилища не прошли: ждём окна.
 * 4. Иначе — Flutter-движок без окна с точкой входа `backgroundUpdateMain`.
 *    Конец — по `passDone` из Dart, по остановке системой или по сроку.
 */
class BackgroundUpdateJobService : JobService() {

    private val main = Handler(Looper.getMainLooper())
    private var engine: HeadlessEngine? = null
    private var params: JobParameters? = null
    private val deadline = Runnable {
        Log.w(TAG, "pass took too long — stopping")
        BackgroundUpdate.haltPass()
        main.postDelayed({ finish(reschedule = false) }, HALT_GRACE_MS)
    }

    override fun onStartJob(params: JobParameters): Boolean {
        if (BackgroundUpdate.passRunning) return false
        // Разовый запуск (при подъёме туннеля или к сроку статистики) сработал
        // по крайнему сроку, а сети нет: запрос упал бы и отложил отправку на
        // час. Часовое задание (ждёт сеть) подберёт.
        if ((params.jobId == BackgroundUpdate.KICK_JOB_ID || params.jobId == BackgroundUpdate.DUE_JOB_ID) &&
            params.isOverrideDeadlineExpired &&
            getSystemService(ConnectivityManager::class.java)?.activeNetwork == null
        ) {
            Log.i(TAG, "one-off usage run at its deadline with no network — left to the hourly job")
            MainActivity.exitIfWindowless()
            return false
        }
        val subs = BackgroundUpdate.subsDueNow(this)
        val usage = BackgroundUpdate.usageDueNow(this)
        if (!subs && !usage) {
            Log.d(TAG, "nothing due")
            // Статистика могла не пойти из-за роуминга: задание к сроку
            // переставляется ждать сети не в роуминге (иначе — как было).
            // После возврата: перепостановка идущего задания его остановила бы.
            main.post { BackgroundUpdate.ensureUsageJob(applicationContext) }
            MainActivity.exitIfWindowless()
            return false
        }
        if (MainActivity.hasLiveWindow()) {
            Log.i(TAG, "window is alive — it runs its own pass (subs: $subs, usage: $usage)")
            BackgroundUpdate.tickWindow(subs, usage)
            return false
        }
        if (ConfigFile.isFromOtherVersion(this)) {
            Log.i(TAG, "config from another app version — waiting for the window")
            MainActivity.exitIfWindowless()
            return false
        }
        this.params = params
        BackgroundUpdate.passStarting(subs, usage, params.jobId)
        startEngine()
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        Log.i(TAG, "stopped by the system — halting the pass")
        BackgroundUpdate.haltPass()
        main.postDelayed({ finish(reschedule = false) }, HALT_GRACE_MS)
        return false
    }

    private fun startEngine() {
        val e = HeadlessEngine(applicationContext)
        engine = e
        e.start(
            onStarted = {
                main.postDelayed(deadline, PASS_BUDGET_MS)
                Log.i(TAG, "background pass started")
            },
            onDone = { finish(reschedule = false) },
        )
    }

    /** Идемпотентно: конец по `passDone`, по остановке и по сроку. */
    private fun finish(reschedule: Boolean) {
        main.removeCallbacks(deadline)
        val e = engine
        val p = params
        if (e == null && p == null) return
        engine = null
        params = null
        e?.destroy()
        BackgroundUpdate.passFinished()
        Log.i(TAG, "background pass finished")
        com.leadaxe.lxbox.vpn.UsageCpu.window(this, open = null)
        p?.let { runCatching { jobFinished(it, reschedule) } }
        // Срок статистики, пришедший во время прохода задания к сроку, — после
        // его конца: перепостановка идущего задания остановила бы проход.
        if (p?.jobId == BackgroundUpdate.DUE_JOB_ID) BackgroundUpdate.ensureUsageJob(applicationContext)
        // Процесс поднят ради задачи и окна в нём нет — завершиться тем же
        // путём, что после закрытия окна.
        MainActivity.exitIfWindowless()
    }

    companion object {
        private const val TAG = "BgUpdate"

        /** Задаче системой отпущено ~10 мин; проход укладывается в 9. */
        private const val PASS_BUDGET_MS = 9 * 60 * 1000L

        /** Запас на остановку прохода между подписками (≈ ¼ с) и запись. */
        private const val HALT_GRACE_MS = 5_000L
    }
}
