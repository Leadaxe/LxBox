package com.leadaxe.lxbox.bgupdate

import android.app.ActivityManager
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodCall
import com.leadaxe.lxbox.vpn.BgClient
import com.leadaxe.lxbox.vpn.ConfigFile
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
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
 * Статистика использования (задача 809, ревизия «регистрация и проверка без
 * окна»): тот же будильник будит проход и ради отправки статистики. Срок —
 * одно число от Dart ([scheduleUsage]); если отправке нужен туннель, будильник
 * сначала смотрит журнал туннеля и процесс сервиса и при опущенном туннеле
 * движок не поднимает. К сроку в будущем ставится разовое задание
 * ([DUE_JOB_ID], ревизия «задержка переживает отключение»): часовое задание
 * в спящем телефоне срок пропускало. Сервис VPN (`:bg`) при подъёме туннеля
 * просит разовый запуск ([kickUsage]).
 * Захват отправки ([claimUsage]) — один на окно и проход без окна: два
 * изолята одного процесса не шлют одновременно.
 *
 * Всё — главный поток процесса `:ui` (кроме [kickUsage] — процесс `:bg`).
 */
object BackgroundUpdate {
    private const val TAG = "BgUpdate"

    const val CHANNEL = "com.leadaxe.lxbox/bg_update"
    const val ENTRYPOINT = "backgroundUpdateMain"
    const val JOB_ID = 7801

    /** Разовый запуск ради статистики, когда туннель поднялся (из `:bg`). */
    const val KICK_JOB_ID = 7802

    /** Разовый запуск ради статистики к её сроку ([ensureUsageJob]). */
    const val DUE_JOB_ID = 7803

    private const val STORE_FILE = "bg_update.properties"
    private const val KEY_NEXT_DUE = "next_due_at_ms"
    private const val KEY_NOTICE_SUBS = "notice_servers"
    private const val KEY_NOTICE_RULE_SETS = "notice_rule_sets"

    /** Задача 818: итог пробы ядром прохода без окна (JSON от Dart). */
    private const val KEY_NOTICE_CORE_REJECT = "notice_core_reject"
    private const val KEY_RULE_SETS_ATTEMPT = "rule_sets_attempt_ms"
    private const val KEY_USAGE_DUE = "usage_due_at_ms"
    private const val KEY_USAGE_TUNNEL = "usage_needs_tunnel"

    /** «Don't send while roaming»: `false` — слать и в роуминге; нет — не слать. */
    private const val KEY_USAGE_NOT_ROAMING = "usage_not_roaming"

    /** Отметка [KEY_USAGE_JOB_DUE]: задание ждёт сети не в роуминге. */
    private const val ROAMING_WAIT = "roaming"

    /** Срок, на который поставлено разовое задание [DUE_JOB_ID]. */
    private const val KEY_USAGE_JOB_DUE = "usage_job_due_at_ms"

    /** Срок не позже этого — «никогда» (Dart шлёт `1 << 62`). */
    private const val NEVER_MS = 1L shl 62

    /** Захват отправки статистики сбрасывается сам через столько. */
    private const val CLAIM_TTL_MS = 2 * 60 * 1000L

    private const val PERIOD_MS = 60 * 60 * 1000L
    private const val FLEX_MS = 15 * 60 * 1000L

    /** Окно, открытое во время прохода, ждёт его конца не дольше. */
    const val AWAIT_IDLE_TIMEOUT_MS = 20_000L

    /** То же для починки старта VPN: её не прерывают, а ждут. Больше срока,
     *  который службе VPN отпущен на починку ([StartRepairClient.LIMIT_MS]). */
    const val AWAIT_REPAIR_TIMEOUT_MS = 75_000L

    private val main = Handler(Looper.getMainLooper())

    /** Идёт проход без окна (движок поднят). */
    var passRunning = false
        private set

    /** Канал движка прохода — чтобы попросить его остановиться. */
    private var passChannel: MethodChannel? = null

    /** Канал движка окна — чтобы попросить окно о своём проходе. */
    var windowChannel: MethodChannel? = null
        private set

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

    /** Подпискам пора: срок вышел. */
    fun subsDueNow(ctx: Context): Boolean {
        val due = nextDueAtMs(ctx)
        return due < NEVER_MS && System.currentTimeMillis() >= due
    }

    /**
     * Статистике пора: срок вышел, и, если ей нужен туннель, он по журналу
     * поднят в этом включении телефона, а процесс сервиса VPN жив (без вызова
     * `:bg`). Свежесть отметки «жив» не нужна: в спящем телефоне её таймер
     * стоит. Окончательно путь проверяет Dart.
     */
    fun usageDueNow(ctx: Context): Boolean {
        val p = load(ctx)
        val due = p.long(KEY_USAGE_DUE, Long.MAX_VALUE)
        if (due >= NEVER_MS || System.currentTimeMillis() < due) return false
        if (notRoamingOnly(p) && isRoaming(ctx)) return false
        if (p.getProperty(KEY_USAGE_TUNNEL) == "true" &&
            !(com.leadaxe.lxbox.vpn.UsageJournal.tunnelLikelyUp(ctx) && serviceProcessAlive(ctx))
        ) return false
        return true
    }

    private fun notRoamingOnly(p: Properties) = p.getProperty(KEY_USAGE_NOT_ROAMING) != "false"

    private fun usageNetworkType(p: Properties) =
        if (notRoamingOnly(p)) JobInfo.NETWORK_TYPE_NOT_ROAMING else JobInfo.NETWORK_TYPE_ANY

    /**
     * Сеть в роуминге. При поднятом VPN сеть по умолчанию — туннель: смотрится
     * нижележащая — любая не-VPN сеть с интернетом без роуминга (Wi-Fi) значит
     * «не в роуминге», как и выбор системы (Wi-Fi впереди сотовой). Сети нет —
     * не роуминг: запрос просто не дойдёт.
     */
    fun isRoaming(ctx: Context): Boolean = runCatching {
        val cm = ctx.getSystemService(ConnectivityManager::class.java) ?: return false
        val active = cm.activeNetwork ?: return false
        val caps = cm.getNetworkCapabilities(active) ?: return false
        if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) {
            return !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_ROAMING)
        }
        var underlying = false
        @Suppress("DEPRECATION")
        val all = cm.allNetworks
        for (n in all) {
            val c = runCatching { cm.getNetworkCapabilities(n) }.getOrNull() ?: continue
            if (c.hasTransport(NetworkCapabilities.TRANSPORT_VPN) ||
                !c.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            ) continue
            if (c.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_ROAMING)) return false
            underlying = true
        }
        underlying
    }.getOrDefault(false)

    /**
     * Процесс сервиса VPN (`:bg`) запущен. Список процессов своего приложения
     * система отдаёт всегда; процесс сервиса не поднимается. Убитый без
     * остановки сервис оставляет в журнале открытую сессию — она не туннель.
     */
    private fun serviceProcessAlive(ctx: Context): Boolean {
        val am = ctx.getSystemService(ActivityManager::class.java) ?: return true
        val name = ctx.packageName + ":bg"
        return am.runningAppProcesses.orEmpty().any { it.processName == name }
    }

    /**
     * Поставить или снять будильник и запомнить ближайший срок подписок.
     * Включённый будильник не переставляется (переустановка сдвигала бы его
     * час). Снимается, только когда не ждут ни подписки, ни статистика.
     */
    fun schedule(ctx: Context, enabled: Boolean, nextDueAtMs: Long) {
        edit(ctx) {
            it.setProperty(KEY_NEXT_DUE, (if (enabled) nextDueAtMs else Long.MAX_VALUE).toString())
        }
        ensureJob(ctx)
    }

    /**
     * Срок статистики от Dart; [needsTunnel] — слать только при туннеле;
     * [notRoaming] — не слать в роуминге.
     */
    fun scheduleUsage(ctx: Context, dueAtMs: Long, needsTunnel: Boolean, notRoaming: Boolean) {
        edit(ctx) {
            it.setProperty(KEY_USAGE_DUE, dueAtMs.toString())
            it.setProperty(KEY_USAGE_TUNNEL, needsTunnel.toString())
            it.setProperty(KEY_USAGE_NOT_ROAMING, notRoaming.toString())
        }
        ensureJob(ctx)
    }

    private fun ensureJob(ctx: Context) {
        ensureUsageJob(ctx)
        val p = load(ctx)
        val enabled = p.long(KEY_NEXT_DUE, Long.MAX_VALUE) < NEVER_MS ||
            p.long(KEY_USAGE_DUE, Long.MAX_VALUE) < NEVER_MS
        val js = ctx.getSystemService(JobScheduler::class.java) ?: return
        if (!enabled) {
            if (js.getPendingJob(JOB_ID) != null) {
                js.cancel(JOB_ID)
                Log.i(TAG, "job cancelled — nothing to update or send")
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

    /**
     * Процесс `:bg`, туннель поднялся: статистике пора и она включена — разовый
     * запуск того же задания (окно живо — оно проверит само; иначе проход).
     * Файл сроков только читается: пишет его `:ui`.
     */
    fun kickUsage(ctx: Context) {
        runCatching {
            val marker = File(File(ctx.noBackupFilesDir, com.leadaxe.lxbox.vpn.UsageJournal.DIR),
                com.leadaxe.lxbox.vpn.UsageJournal.WINDOW)
            if (!marker.exists()) return
            val p = load(ctx)
            if (System.currentTimeMillis() < p.long(KEY_USAGE_DUE, Long.MAX_VALUE)) return
            val js = ctx.getSystemService(JobScheduler::class.java) ?: return
            if (js.getPendingJob(KICK_JOB_ID) != null) return
            val info = JobInfo.Builder(
                KICK_JOB_ID, ComponentName(ctx, BackgroundUpdateJobService::class.java),
            )
                .setMinimumLatency(KICK_DELAY_MS)
                // Без крайнего срока задание, поставленное из процесса службы
                // при отсутствии окна, ждало больше 12 минут при выполненных
                // условиях (эмулятор, Android 16, экран включён); со сроком —
                // 18 секунд. Почему система его держала, не установлено.
                .setOverrideDeadline(KICK_DEADLINE_MS)
                .setRequiredNetworkType(usageNetworkType(p))
                .build()
            val r = js.schedule(info)
            Log.i(TAG, "usage kick scheduled: ${if (r == JobScheduler.RESULT_SUCCESS) "ok" else "failed"}")
        }.onFailure { Log.w(TAG, "usage kick failed: ${it.message}") }
    }

    /**
     * Разовое задание к сроку статистики: срок в будущем — поставить (новый
     * срок заменяет прежний, тот же срок при стоящем задании не трогается);
     * срок прошёл или его нет — снять. Пока идёт проход этого же задания, оно
     * не трогается: перепостановка или снятие остановили бы проход — срок
     * применит конец прохода ([BackgroundUpdateJobService]). Задание
     * переживает перезагрузку, а после обновления приложения его восстановит
     * любой срок от Dart: число срока лежит в файле.
     */
    fun ensureUsageJob(ctx: Context) {
        runCatching {
            if (passRunning && passJobId == DUE_JOB_ID) return
            val js = ctx.getSystemService(JobScheduler::class.java) ?: return
            val p = load(ctx)
            val due = p.long(KEY_USAGE_DUE, Long.MAX_VALUE)
            val now = System.currentTimeMillis()
            val pending = js.getPendingJob(DUE_JOB_ID) != null
            // Срок прошёл, а сеть в роуминге при «не слать в роуминге»: то же
            // задание ждёт сети не в роуминге — без задержки и крайнего срока.
            if (due < NEVER_MS && due <= now && notRoamingOnly(p) && isRoaming(ctx)) {
                if (pending && p.getProperty(KEY_USAGE_JOB_DUE) == ROAMING_WAIT) return
                val info = JobInfo.Builder(
                    DUE_JOB_ID, ComponentName(ctx, BackgroundUpdateJobService::class.java),
                )
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_NOT_ROAMING)
                    .setPersisted(true)
                    .build()
                val r = js.schedule(info)
                if (r == JobScheduler.RESULT_SUCCESS) {
                    edit(ctx) { it.setProperty(KEY_USAGE_JOB_DUE, ROAMING_WAIT) }
                }
                Log.i(TAG, "usage job waits for a network not in roaming: ${if (r == JobScheduler.RESULT_SUCCESS) "ok" else "failed"}")
                return
            }
            if (due >= NEVER_MS || due <= now) {
                if (pending) {
                    js.cancel(DUE_JOB_ID)
                    Log.i(TAG, "usage job cancelled — no due time ahead")
                }
                if (p.getProperty(KEY_USAGE_JOB_DUE) != null) edit(ctx) { it.remove(KEY_USAGE_JOB_DUE) }
                return
            }
            if (pending && p.getProperty(KEY_USAGE_JOB_DUE) == due.toString()) return
            val latency = due - now + DUE_JOB_LAG_MS
            val info = JobInfo.Builder(
                DUE_JOB_ID, ComponentName(ctx, BackgroundUpdateJobService::class.java),
            )
                .setMinimumLatency(latency)
                .setOverrideDeadline(latency + DUE_JOB_SLACK_MS)
                .setRequiredNetworkType(usageNetworkType(p))
                .setPersisted(true)
                .build()
            val r = js.schedule(info)
            if (r == JobScheduler.RESULT_SUCCESS) {
                edit(ctx) { it.setProperty(KEY_USAGE_JOB_DUE, due.toString()) }
            }
            Log.i(TAG, "usage job scheduled in ${latency / 1000} s: ${if (r == JobScheduler.RESULT_SUCCESS) "ok" else "failed"}")
        }.onFailure { Log.w(TAG, "usage job failed: ${it.message}") }
    }

    /** Задание к сроку — чуть позже срока: «пора» считается по часам. */
    private const val DUE_JOB_LAG_MS = 2_000L

    /** Крайний срок задания к сроку статистики: не дольше этого после него. */
    private const val DUE_JOB_SLACK_MS = 15 * 60 * 1000L

    /** Туннелю — время устояться (статус, локальный прокси). */
    private const val KICK_DELAY_MS = 10_000L

    /** Крайний срок разового запуска: первая сводка — в пределах минуты. */
    private const val KICK_DEADLINE_MS = 60_000L

    // ---- захват отправки статистики ----------------------------------------

    private var usageHolder: String? = null
    private var usageHolderAtMs = 0L
    private var usageHolderPass = false

    /** Взять захват: свободен, свой или просрочен. [pass] — проход без окна. */
    private fun claimUsage(token: String, pass: Boolean): Boolean {
        val now = android.os.SystemClock.elapsedRealtime()
        val holder = usageHolder
        if (holder != null && holder != token && now - usageHolderAtMs < CLAIM_TTL_MS) return false
        usageHolder = token
        usageHolderAtMs = now
        usageHolderPass = pass
        return true
    }

    private fun releaseUsage(token: String) {
        if (usageHolder == token) usageHolder = null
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
                handle(app, call, result, window)
            }
        }
    }

    fun detachWindow(channel: MethodChannel) {
        if (windowChannel === channel) windowChannel = null
        StartRepair.windowDetached(channel)
    }

    private fun handle(ctx: Context, call: MethodCall, result: MethodChannel.Result, window: Boolean) {
        when (call.method) {
            "scheduleUsage" -> {
                scheduleUsage(
                    ctx,
                    call.argument<Number>("dueAtMs")?.toLong() ?: Long.MAX_VALUE,
                    call.argument<Boolean>("needsTunnel") ?: true,
                    call.argument<Boolean>("notRoaming") ?: true,
                )
                result.success(null)
            }
            "usageRoaming" -> result.success(isRoaming(ctx))
            "usageClaim" -> result.success(
                claimUsage(call.argument<String>("token") ?: "", pass = !window),
            )
            "usageRelease" -> {
                releaseUsage(call.argument<String>("token") ?: "")
                result.success(null)
            }
            // Проход без окна: ради чего его разбудили.
            "passReasons" -> result.success(
                mapOf("subs" to passSubs, "usage" to passUsage, "repair" to passRepair),
            )
            // Починка старта: итог — службе VPN сразу, до закрытия движка.
            "repairDone" -> {
                StartRepair.engineAnswered(
                    call.argument<Boolean>("ok") == true,
                    call.argument<String>("error") ?: "",
                )
                result.success(null)
            }
            // Собранный конфиг — тот же, что лежит в файле.
            "configMatchesFile" -> {
                val config = call.argument<String>("config") ?: ""
                BgClient.onLane {
                    val same = ConfigFile.matches(ctx, config)
                    BgClient.onMain { result.success(same) }
                }
            }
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
                    call.argument<String>("coreReject")?.let {
                        p.setProperty(
                            KEY_NOTICE_CORE_REJECT,
                            mergeCoreReject(p.getProperty(KEY_NOTICE_CORE_REJECT), it),
                        )
                    }
                }
                result.success(null)
            }
            "takeNotice" -> {
                var servers: Int? = null
                var ruleSets = false
                var coreReject: String? = null
                edit(ctx) { p ->
                    servers = p.getProperty(KEY_NOTICE_SUBS)?.toIntOrNull()
                    ruleSets = p.getProperty(KEY_NOTICE_RULE_SETS) == "true"
                    coreReject = p.getProperty(KEY_NOTICE_CORE_REJECT)
                    p.remove(KEY_NOTICE_SUBS)
                    p.remove(KEY_NOTICE_RULE_SETS)
                    p.remove(KEY_NOTICE_CORE_REJECT)
                }
                result.success(
                    mapOf("servers" to servers, "ruleSets" to ruleSets, "coreReject" to coreReject),
                )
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
            // Задача 818: проба ядром перед перезапуском (`Libbox.checkConfig`
            // в `:bg`, как у окна). Большой конфиг уходит файлом (BgClient).
            // `null` — `:bg` не ответил: вызывающий не перезапускает.
            "checkConfig" -> {
                val config = call.argument<String>("config") ?: ""
                BgClient.onLane {
                    val r = runCatching {
                        BgClient.call(ctx, "checkConfig", mapOf("config" to config)) as? Map<*, *>
                    }.getOrNull()
                    BgClient.onMain { result.success(r) }
                }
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
    fun tickWindow(subs: Boolean, usage: Boolean): Boolean {
        val ch = windowChannel ?: return false
        ch.invokeMethod("tick", mapOf("subs" to subs, "usage" to usage))
        return true
    }

    /** Ради чего поднят идущий проход. */
    private var passSubs = false
    private var passUsage = false

    /** Починка старта VPN: чем ядро ответило на старт; `null` — обычный проход. */
    private var passRepair: String? = null

    /** Задание, поднявшее идущий проход. */
    private var passJobId = 0

    /** Синхронно в `onStartJob`: окно, закрытое в эти миллисекунды, не
     *  завершит процесс под стартующим движком. */
    fun passStarting(subs: Boolean, usage: Boolean, jobId: Int) {
        passRunning = true
        passSubs = subs
        passUsage = usage
        passJobId = jobId
    }

    /** Движок поднимается чинить старт VPN ([StartRepair]). */
    fun repairStarting(error: String) {
        passStarting(subs = false, usage = false, jobId = 0)
        passRepair = error
    }

    fun passStarted(channel: MethodChannel) {
        passRunning = true
        passChannel = channel
    }

    /** Проход кончился (сам, по остановке или по сроку): отпустить ждущих. */
    fun passFinished() {
        passRunning = false
        passChannel = null
        passSubs = false
        passUsage = false
        passRepair = null
        passJobId = 0
        // Движок прохода закрыт — его захват отправки больше никто не снимет.
        if (usageHolderPass) usageHolder = null
        val waiters = idleWaiters.toList()
        idleWaiters.clear()
        for (w in waiters) runCatching { w.success(null) }
    }

    /** Попросить идущий проход остановиться (новое окно, срок задачи).
     *  `false` — движок ещё не поднялся, просить некого. */
    fun haltPass(): Boolean {
        val ch = passChannel ?: return false
        ch.invokeMethod("halt", null)
        return true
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
        val repair = passRepair != null
        idleWaiters.add(result)
        if (repair) {
            // Починка старта VPN: прервать её — значит сорвать старт.
            Log.i(TAG, "window opened during a start repair — waiting for it")
        } else {
            Log.i(TAG, "window opened during a background pass — halting it")
            haltPass()
        }
        main.postDelayed({
            if (idleWaiters.remove(result)) {
                Log.w(TAG, "background pass did not stop in time — window goes on")
                runCatching { result.success(null) }
            }
        }, if (repair) AWAIT_REPAIR_TIMEOUT_MS else AWAIT_IDLE_TIMEOUT_MS)
    }
}

/**
 * Отметка для плашки «N disabled»: окно ещё не открывали, а ядро отвергло
 * новые серверы — прежние из неё не пропадают (без повторов по тегу).
 */
internal fun mergeCoreReject(old: String?, new: String): String = runCatching {
    val was = JSONObject(old ?: return new).optJSONArray("disabled") ?: return new
    val out = JSONObject(new)
    val now = out.optJSONArray("disabled") ?: JSONArray()
    val tags = (0 until now.length()).map { now.getJSONObject(it).optString("tag") }.toSet()
    val all = JSONArray()
    for (i in 0 until was.length()) {
        val n = was.getJSONObject(i)
        if (n.optString("tag") !in tags) all.put(n)
    }
    for (i in 0 until now.length()) all.put(now.getJSONObject(i))
    out.put("disabled", all).toString()
}.getOrDefault(new)
