package com.leadaxe.lxbox.bgupdate

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Обновление подписок и наборов правил при закрытом окне (спека 027F,
 * «Фоновый проход при закрытом окне»; решение владельца 11.12.2026).
 *
 * Раз в час [BackgroundUpdateJobService] делает лёгкую проверку: окно живо —
 * просит окно о своём проходе; срок не вышел ([nextDueAtMs]) — конец, движок
 * не стартует. Правило «пора ли» живёт только в Dart: оно пишет сюда одно
 * число — ближайший срок.
 *
 * Своё маленькое хранилище (`SharedPreferences` `bg_update` процесса `:ui`),
 * а не настройки приложения: запись туда сдвигала бы mtime настроек
 * (пересборка конфига) и попадала бы в резервную копию.
 *
 * Всё — главный поток процесса `:ui`.
 */
object BackgroundUpdate {
    private const val TAG = "BgUpdate"

    const val CHANNEL = "com.leadaxe.lxbox/bg_update"
    const val ENTRYPOINT = "backgroundUpdateMain"
    const val JOB_ID = 7801

    private const val PREFS = "bg_update"
    private const val KEY_NEXT_DUE = "next_due_at_ms"
    private const val KEY_NOTICE_SUBS = "notice_servers"
    private const val KEY_NOTICE_RULE_SETS = "notice_rule_sets"
    private const val KEY_RULE_SETS_ATTEMPT = "rule_sets_attempt_ms"

    private const val PERIOD_MS = 60 * 60 * 1000L
    private const val FLEX_MS = 15 * 60 * 1000L

    /** Окно, открытое во время прохода, ждёт его конца не дольше. */
    const val AWAIT_IDLE_TIMEOUT_MS = 20_000L

    private val main = Handler(Looper.getMainLooper())

    /** Идёт проход без окна (движок поднят). */
    var passRunning = false
        private set

    /** Канал движка прохода — чтобы попросить его остановиться. */
    private var passChannel: MethodChannel? = null

    /** Канал движка окна — чтобы попросить окно о своём проходе. */
    private var windowChannel: MethodChannel? = null

    /** Окна, ждущие конца прохода ([awaitIdle]). */
    private val idleWaiters = ArrayList<MethodChannel.Result>()

    private fun prefs(ctx: Context) =
        ctx.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun nextDueAtMs(ctx: Context): Long = prefs(ctx).getLong(KEY_NEXT_DUE, Long.MAX_VALUE)

    /**
     * Поставить или снять будильник и запомнить ближайший срок. Включённый
     * будильник не переставляется (переустановка сдвигала бы его час).
     */
    fun schedule(ctx: Context, enabled: Boolean, nextDueAtMs: Long) {
        prefs(ctx).edit().putLong(KEY_NEXT_DUE, nextDueAtMs).apply()
        val js = ctx.getSystemService(JobScheduler::class.java) ?: return
        if (!enabled) {
            if (js.getPendingJob(JOB_ID) != null) {
                js.cancel(JOB_ID)
                Log.i(TAG, "job cancelled — auto-update is off")
            }
            return
        }
        if (js.getPendingJob(JOB_ID) != null) return
        val info = JobInfo.Builder(
            JOB_ID, ComponentName(ctx, BackgroundUpdateJobService::class.java),
        )
            .setPeriodic(PERIOD_MS, FLEX_MS)
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setPersisted(true)
            .build()
        val r = js.schedule(info)
        Log.i(TAG, "job scheduled: ${if (r == JobScheduler.RESULT_SUCCESS) "ok" else "failed"}")
    }

    // ---- канал (общий для движка окна и движка прохода) --------------------

    /** Обработчик канала для движка окна ([window] = true) и прохода. */
    fun attach(
        ctx: Context,
        channel: MethodChannel,
        window: Boolean,
        onPassDone: (() -> Unit)? = null,
    ) {
        val app = ctx.applicationContext
        if (window) windowChannel = channel
        channel.setMethodCallHandler { call, result ->
            if (call.method == "passDone") {
                result.success(null)
                onPassDone?.let { main.post(it) }
            } else {
                handle(app, call, result)
            }
        }
    }

    fun detachWindow(channel: MethodChannel) {
        if (windowChannel === channel) windowChannel = null
    }

    private fun handle(ctx: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "schedule" -> {
                schedule(
                    ctx,
                    call.argument<Boolean>("enabled") ?: false,
                    call.argument<Number>("nextDueAtMs")?.toLong() ?: Long.MAX_VALUE,
                )
                result.success(null)
            }
            "awaitIdle" -> awaitIdle(result)
            "setNotice" -> {
                val e = prefs(ctx).edit()
                call.argument<Number>("servers")?.let { e.putInt(KEY_NOTICE_SUBS, it.toInt()) }
                if (call.argument<Boolean>("ruleSets") == true) e.putBoolean(KEY_NOTICE_RULE_SETS, true)
                e.apply()
                result.success(null)
            }
            "takeNotice" -> {
                val p = prefs(ctx)
                val servers = if (p.contains(KEY_NOTICE_SUBS)) p.getInt(KEY_NOTICE_SUBS, 0) else null
                val ruleSets = p.getBoolean(KEY_NOTICE_RULE_SETS, false)
                p.edit().remove(KEY_NOTICE_SUBS).remove(KEY_NOTICE_RULE_SETS).apply()
                result.success(mapOf("servers" to servers, "ruleSets" to ruleSets))
            }
            "ruleSetsAttemptMs" -> result.success(prefs(ctx).getLong(KEY_RULE_SETS_ATTEMPT, 0L))
            "markRuleSetsAttempt" -> {
                prefs(ctx).edit().putLong(KEY_RULE_SETS_ATTEMPT, System.currentTimeMillis()).apply()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    // ---- проход ------------------------------------------------------------

    /** Окно живо: попросить его о своём проходе вместо движка без окна. */
    fun tickWindow(): Boolean {
        val ch = windowChannel ?: return false
        ch.invokeMethod("tick", null)
        return true
    }

    fun passStarted(channel: MethodChannel) {
        passRunning = true
        passChannel = channel
    }

    /** Проход кончился (сам, по остановке или по сроку): отпустить ждущих. */
    fun passFinished() {
        passRunning = false
        passChannel = null
        val waiters = idleWaiters.toList()
        idleWaiters.clear()
        for (w in waiters) runCatching { w.success(null) }
    }

    /** Попросить идущий проход остановиться (новое окно, срок задачи). */
    fun haltPass() {
        passChannel?.invokeMethod("halt", null)
    }

    /**
     * Окно до первого чтения хранилища ждёт конца прохода: два движка в одном
     * процессе держат каждый свой кэш настроек над одними файлами.
     */
    private fun awaitIdle(result: MethodChannel.Result) {
        if (!passRunning) {
            result.success(null)
            return
        }
        Log.i(TAG, "window opened during a background pass — halting it")
        idleWaiters.add(result)
        haltPass()
        main.postDelayed({
            if (idleWaiters.remove(result)) {
                Log.w(TAG, "background pass did not stop in time — window goes on")
                runCatching { result.success(null) }
            }
        }, AWAIT_IDLE_TIMEOUT_MS)
    }
}
