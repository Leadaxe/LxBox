package com.leadaxe.lxbox.bgupdate

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodCall
import com.leadaxe.lxbox.vpn.BgClient
import com.leadaxe.lxbox.vpn.ConfigFile
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Properties

/**
 * Обновление подписок и наборов правил при закрытом окне (спека 027F,
 * «Фоновый проход при закрытом окне»; решение владельца 11.12.2026).
 *
 * Раз в час [BackgroundUpdateJobService] делает лёгкую проверку: окно живо —
 * просит окно о своём проходе; срок не вышел ([nextDueAtMs]) — конец, движок
 * не стартует. Правило «пора ли» живёт только в Dart: оно пишет сюда одно
 * число — ближайший срок.
 *
 * Своё маленькое хранилище (файл `bg_update.properties` в `filesDir`), а не
 * настройки приложения: запись туда сдвигала бы mtime настроек (пересборка
 * конфига) и попадала бы в резервную копию.
 *
 * Всё — главный поток процесса `:ui`.
 */
object BackgroundUpdate {
    private const val TAG = "BgUpdate"

    const val CHANNEL = "com.leadaxe.lxbox/bg_update"
    const val ENTRYPOINT = "backgroundUpdateMain"
    const val JOB_ID = 7801

    private const val STORE_FILE = "bg_update.properties"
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

    private fun storeFile(ctx: Context) = File(ctx.applicationContext.filesDir, STORE_FILE)

    private fun load(ctx: Context): Properties = Properties().also { p ->
        runCatching { storeFile(ctx).inputStream().use { p.load(it) } }
    }

    /** Прочитать, изменить, записать: несколько ключей, файл крошечный. */
    private fun edit(ctx: Context, block: (Properties) -> Unit) {
        val p = load(ctx)
        block(p)
        runCatching { storeFile(ctx).outputStream().use { p.store(it, null) } }
            .onFailure { Log.w(TAG, "store not saved: ${it.message}") }
    }

    private fun Properties.long(key: String, def: Long): Long =
        getProperty(key)?.toLongOrNull() ?: def

    fun nextDueAtMs(ctx: Context): Long = load(ctx).long(KEY_NEXT_DUE, Long.MAX_VALUE)

    /**
     * Поставить или снять будильник и запомнить ближайший срок. Включённый
     * будильник не переставляется (переустановка сдвигала бы его час).
     */
    fun schedule(ctx: Context, enabled: Boolean, nextDueAtMs: Long) {
        edit(ctx) { it.setProperty(KEY_NEXT_DUE, nextDueAtMs.toString()) }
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
                call.argument<String>("summary")?.let { Log.i(TAG, it) }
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
                edit(ctx) { p ->
                    call.argument<Number>("servers")?.let {
                        p.setProperty(KEY_NOTICE_SUBS, it.toInt().toString())
                    }
                    if (call.argument<Boolean>("ruleSets") == true) {
                        p.setProperty(KEY_NOTICE_RULE_SETS, "true")
                    }
                }
                result.success(null)
            }
            "takeNotice" -> {
                var servers: Int? = null
                var ruleSets = false
                edit(ctx) { p ->
                    servers = p.getProperty(KEY_NOTICE_SUBS)?.toIntOrNull()
                    ruleSets = p.getProperty(KEY_NOTICE_RULE_SETS) == "true"
                    p.remove(KEY_NOTICE_SUBS)
                    p.remove(KEY_NOTICE_RULE_SETS)
                }
                result.success(mapOf("servers" to servers, "ruleSets" to ruleSets))
            }
            // Проход без окна: запись конфига тем же путём, что `saveConfig`
            // окна (`VpnPlugin`), плюс ответ «текст изменился».
            "saveConfig" -> {
                val config = call.argument<String>("config") ?: ""
                BgClient.onLane {
                    val before = ConfigFile.read(ctx)
                    val clean = ConfigFile.write(ctx, config)
                    if (clean != null) BgClient.callOr(ctx, "configSaved", null, true)
                    BgClient.onMain {
                        result.success(mapOf("ok" to (clean != null), "changed" to (clean != before)))
                    }
                }
            }
            // Туннель поднят (снимок `:bg`). Зовётся, только когда человек
            // выбрал перезапуск после обновления: вызов поднимает `:bg`.
            "tunnelUp" -> BgClient.onLane {
                val snap = runCatching { BgClient.call(ctx, "tunnelSnapshot") as? Map<*, *> }.getOrNull()
                val up = snap?.get("status") == "Started"
                BgClient.onMain { result.success(up) }
            }
            // Перезапуск ядра на новом конфиге. Итог приходит событием статуса;
            // отказ ядра `:bg` закрывает туннель с причиной (12bb53fd8).
            "reloadVpn" -> BgClient.onLane {
                val ok = BgClient.callOr(ctx, "reloadVPN", null, false) == true
                BgClient.onMain { result.success(ok) }
            }
            "ruleSetsAttemptMs" -> result.success(load(ctx).long(KEY_RULE_SETS_ATTEMPT, 0L))
            "markRuleSetsAttempt" -> {
                edit(ctx) { it.setProperty(KEY_RULE_SETS_ATTEMPT, System.currentTimeMillis().toString()) }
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

    /** Синхронно в `onStartJob`: окно, закрытое в эти миллисекунды, не
     *  завершит процесс под стартующим движком. */
    fun passStarting() {
        passRunning = true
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
