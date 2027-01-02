package com.leadaxe.lxbox.vpn

import android.content.Context
import android.util.Log
import io.nekohasekai.libbox.checkConfig
import io.nekohasekai.libbox.formatConfig
import io.nekohasekai.libbox.inspectRuleSet
import io.nekohasekai.libbox.version
import java.io.File
import java.util.concurrent.Executors

/// Аргументы вызова `:ui` → `:bg` — карта `MethodChannel`.
internal class BgArgs(private val m: Map<*, *>?) {
    @Suppress("UNCHECKED_CAST")
    fun <T> get(key: String): T? = m?.get(key) as? T
    fun bool(key: String, def: Boolean): Boolean = m?.get(key) as? Boolean ?: def
    fun str(key: String, def: String = ""): String = m?.get(key) as? String ?: def
    fun int(key: String, def: Int): Int = (m?.get(key) as? Number)?.toInt() ?: def
    fun long(key: String, def: Long): Long = (m?.get(key) as? Number)?.toLong() ?: def
    fun strings(key: String): List<String> =
        (m?.get(key) as? List<*>)?.filterIsInstance<String>() ?: emptyList()
}

/// §747 (итерация 2) — обработчики окна, которые ходят в ядро: вызовы `cc*`
/// клиента экрана ([ScreenCoreSession]), проба без туннеля ([ProbeSession]),
/// `formatConfig` / `checkConfig` / `getCoreVersion`. До итерации 2 они
/// исполнялись в процессе окна, и окно грузило ради них `libbox.so`; теперь
/// ядро — только в `:bg`.
///
/// Тела перенесены из `VpnPlugin` без изменения формы ответа. Блокирующие
/// (gRPC к ядру, замеры) окно зовёт долгим вызовом — на своём потоке `:bg`,
/// ответ кадром канала событий; остальные — быстрым. Какой метод каким —
/// решает `VpnPlugin`; здесь любой метод просто исполняется в потоке вызова.
internal object BgCcMethods {
    private const val TAG = "BgCcMethods"

    /// Метод не из этого набора.
    val NOT_HANDLED = Any()

    private const val NO_CLIENT = "no command client"

    /// Задача 792 — `inspectRuleSet` строго по одному.
    private val inspectLock = Any()

    /// Запуски и остановки подписок: блокирующий gRPC, ответ Dart не ждёт.
    private val ioPool = Executors.newCachedThreadPool { r ->
        Thread(r, "lxbox-cc-io").apply { isDaemon = true }
    }

    private fun bg(block: () -> Unit) = ioPool.execute { runCatching(block) }

    /// Клиент экрана, создав его при необходимости (туннель `Started`, окно
    /// подключено), — для обработчиков, которые что-то запускают или читают.
    private fun ensure(): BoxCommandClient? = ScreenCoreSession.ensure()

    /// Существующий клиент — для обработчиков, которые только гасят.
    private fun current(): BoxCommandClient? = ScreenCoreSession.client

    /// Конфиг работающего ядра без клиента экрана (окна нет): разовый клиент,
    /// закрывается сразу. Туннель не поднят — `null`. Блокирующий connect —
    /// поток вызова провайдера, не главный.
    private fun runningConfigOnce(): String? {
        if (ScreenCoreSession.client != null) return null
        // Как у клиента экрана: сервер закрывается (перезапуск, остановка) —
        // не подключаться.
        if (!ScreenCoreSession.serverOpen()) return null
        // Ограничение по времени: вызов идёт на своём потоке; не уложился —
        // ответ `null`, клиент закрывается (это же прерывает вызов).
        val client = newCommandCallClient() ?: return null
        val task = onceCalls.submit<String?> {
            client.getRunningConfig()?.content()?.takeIf { it.isNotEmpty() }
        }
        return try {
            task.get(ONCE_TIMEOUT_MS, java.util.concurrent.TimeUnit.MILLISECONDS)
        } catch (t: Throwable) {
            Log.d("BgCcMethods", "running config once unavailable: ${t.javaClass.simpleName}")
            task.cancel(true)
            null
        } finally {
            runCatching { client.disconnect() }
        }
    }

    private const val ONCE_TIMEOUT_MS = 5_000L
    private val onceCalls = Executors.newCachedThreadPool { r ->
        Thread(r, "running-config-once").apply { isDaemon = true }
    }

    private fun noClientError(): Map<String, String> =
        mapOf("error" to "error", "message" to NO_CLIENT)

    private fun impairResult(r: Map<String, String>?): String? {
        if (r == null) return null
        r["error"]?.let { throw BgError(it, r["message"]) }
        return r["content"] ?: ""
    }

    fun handle(ctx: Context, method: String, a: BgArgs): Any? {
        // §747 G — проба и работа с конфигом держат ядро «в деле»: процесс не
        // перезапускается ради его сброса посреди серии замеров или правок.
        if (method.startsWith("probe") || method == "formatConfig" || method == "checkConfig" ||
            method == "inspectRuleSet"
        ) {
            BoxApplication.noteCoreUse()
        }
        return dispatch(ctx, method, a)
    }

    private fun dispatch(ctx: Context, method: String, a: BgArgs): Any? = when (method) {
        // ───── потоки данных окна: подписка и отписка EventChannel ─────
        "streamListen" -> StreamSinks.listen(a.str("stream"))
        "streamCancel" -> { StreamSinks.cancel(a.str("stream")); true }

        // ───── §122 Фаза 0 — CommandClient lifecycle + императивы ─────
        // §185 — cold-start после swipe-keep: переподнять screenClient и
        // statusClient на свежий движок; профайлер — чистая остановка.
        "ccResyncForReopen" -> {
            ensure()?.apply {
                resyncForReopen()
                disconnectProfiler()
            }
            true
        }
        "ccConnectScreen" -> { ensure()?.connectScreen(); true }
        "ccDisconnectScreen" -> { current()?.disconnectScreen(); true }
        "ccConnectProfiler" -> { ensure()?.connectProfiler(); true }
        "ccDisconnectProfiler" -> { current()?.disconnectProfiler(); true }
        // §816 — DNS для вкладки Conns.
        "ccConnectScreenDns" -> { ensure()?.connectScreenDns(); true }
        "ccDisconnectScreenDns" -> { current()?.disconnectScreenDns(); true }
        // §579 — подписка SubscribeTailscaleStatus: ответ сразу, данные потоком.
        "ccStartTailscaleStatus" -> {
            val cc = ensure()
            if (cc != null) bg { cc.startTailscaleStatus() }
            cc != null
        }
        "ccStopTailscaleStatus" -> {
            current()?.let { cc -> bg { cc.stopTailscaleStatus() } }
            true
        }
        // §581 — exit node на ходу и выход из аккаунта: ответ — null (успех)
        // или текст ошибки ядра.
        "ccSetTailscaleExitNode" -> {
            val cc = ensure()
            if (cc == null) NO_CLIENT else cc.setTailscaleExitNode(a.str("tag"), a.str("stable_id"))
        }
        "ccGetTailscaleStatus" -> {
            val cc = ensure()
            try {
                cc?.getTailscaleStatus(a.str("tag"))
            } catch (e: UnsupportedOperationException) {
                throw BgError("unimplemented", null)
            } catch (t: Throwable) {
                null
            }
        }
        "ccTailscaleLogout" -> {
            val cc = ensure()
            if (cc == null) NO_CLIENT else cc.tailscaleLogout(a.str("tag"))
        }
        "ccTailscaleLogin" -> {
            val cc = ensure()
            val r = if (cc == null) noClientError() else cc.tailscaleLogin(a.str("tag"), a.str("auth_key"))
            if (r != null) throw BgError(r["error"] ?: "error", r["message"])
            null
        }
        "ccStartTailscalePing" -> {
            val cc = ensure()
            val tag = a.str("tag")
            val ip = a.str("peer_ip")
            if (cc != null) bg { cc.startTailscalePing(tag, ip) }
            cc != null
        }
        "ccStopTailscalePing" -> {
            current()?.let { cc -> bg { cc.stopTailscalePing() } }
            true
        }
        "ccStartConnectionTest" -> {
            val cc = ensure()
            val link = a.str("link")
            val pkg = a.str("package_name")
            val depth = a.int("depth", 0)
            val fresh = a.bool("fresh", false)
            val ua = a.str("user_agent")
            val maxBytes = a.int("max_bytes", 0)
            val headers = headerPairsArg(a.get<Any>("headers"))
            val network = a.str("network")
            if (cc != null) bg { cc.startConnectionTest(link, pkg, depth, fresh, ua, maxBytes, headers, network) }
            cc != null
        }
        "ccStopConnectionTest" -> {
            current()?.let { cc -> bg { cc.stopConnectionTest() } }
            true
        }
        // §707 — Taildrop: входящие узла.
        "ccStartTaildropInbox" -> {
            val cc = ensure()
            val tag = a.str("tag")
            if (cc != null) bg { cc.startTaildropInbox(tag) }
            cc != null
        }
        "ccStopTaildropInbox" -> {
            current()?.let { cc -> bg { cc.stopTaildropInbox() } }
            true
        }
        "ccTaildropDelete", "ccTaildropCancelReceiving", "ccTaildropMarkRead" -> {
            val cc = ensure()
            val tag = a.str("tag")
            val name = a.str("name")
            if (cc == null) {
                NO_CLIENT
            } else {
                when (method) {
                    "ccTaildropDelete" -> cc.taildropDelete(tag, name)
                        .also { if (it == null) Taildrop.dismissReceived(ctx, tag, name) }
                    "ccTaildropCancelReceiving" -> cc.taildropCancelReceiving(tag, a.str("sender_id"), name)
                    else -> cc.taildropMarkRead(tag)
                }
            }
        }
        // §707 итер. 5 — Debug API: снимок входящих узла с sha256 файлов на
        // диске (каталог узла — из последнего собранного конфига).
        "ccTaildropInboxSnapshot" -> {
            val cc = ensure()
            val tag = a.str("tag")
            if (cc == null || tag.isEmpty()) null else taildropInboxWithHashes(cc, tag)
        }
        "ccCancelPing" -> { current()?.cancelPing(); true }
        // §164 — энергомодель: частота статус-стрима, пауза и возобновление
        // потоков, когда окно уходит в фон и возвращается.
        "ccSetStatusFast" -> { ensure()?.setStatusFast(a.bool("fast", false)); true }
        "ccPauseClients" -> {
            current()?.apply { pauseStatus(); pauseScreen() }
            true
        }
        "ccResumeClients" -> {
            ensure()?.apply { resumeStatus(); resumeScreen() }
            true
        }
        "ccUrlTestOutbound" -> {
            val cc = ensure()
            if (cc == null) mapOf("delay" to 0, "error" to "not connected")
            else cc.urlTestOutbound(
                a.str("tag"), a.str("link"), a.int("timeoutMs", 0), a.bool("massRun", false),
            )
        }
        "ccGetUrlViaOutbound" -> {
            val cc = ensure()
            if (cc == null) mapOf("error" to "not connected")
            else cc.getUrlViaOutbound(
                a.str("tag"), a.str("link"), a.int("timeoutMs", 0), a.int("maxBytes", 0),
                a.str("userAgent"), headerPairsArg(a.get<Any>("headers")),
            )
        }
        // §774 — STUN-проверка ядром: блокирует до итога, фазы — в `lxbox/cc/stun_test`.
        "ccStunTest" -> {
            val cc = ensure()
            if (cc == null) mapOf("error" to "not connected")
            else cc.stunTest(a.str("server"), a.str("tag"), a.int("timeoutMs", 0))
        }
        "ccStopStunTest" -> { StunTestBridge.stop(); true }
        // §779 — тест соединения одним вызовом (остров Check у группы).
        "ccConnectionTestOnce" -> {
            val cc = ensure()
            if (cc == null) mapOf("error" to "not connected")
            else cc.connectionTestOnce(
                a.str("link"), a.str("tag"), a.str("user_agent"), a.int("max_bytes", 0),
                headerPairsArg(a.get<Any>("headers")), a.int("timeoutMs", 0),
            )
        }
        // Задача 822 — куда пойдёт адрес: ждёт DNS-ответа, соединения нет.
        "ccMatchRoute" -> ensure()?.matchRoute(
            a.str("target"), a.str("package_name"), a.str("network"), a.str("protocol"),
        )
            ?: mapOf("error" to "not connected")
        // §778 — тест качества сети ядром: блокирует до итога, ход — в `lxbox/cc/network_quality`.
        "ccNetworkQualityTest" -> {
            val cc = ensure()
            if (cc == null) mapOf("error" to "not connected")
            else cc.networkQualityTest(a.str("configUrl"), a.str("tag"), a.int("maxRuntimeSeconds", 20))
        }
        "ccStopNetworkQualityTest" -> { NetworkQualityBridge.stop(); true }
        "ccUrlTestGroup" -> ensure()?.urlTestGroup(a.str("tag")) ?: false
        // §209 — null = клиент недоступен (различаем от [] = правил нет).
        "ccGetRules" -> ensure()?.getRules()
        "ccGetGroups" -> ensure()?.getGroups()
        "ccGetGroup" -> ensure()?.getGroup(a.str("tag"))
        "ccGetOutbounds" -> ensure()?.getOutbounds()
        "ccGetDnsGroups" -> ensure()?.getDnsGroups()
        // Клиент экрана есть только при окне; проходу без окна (статистика:
        // вид прокси работающего туннеля) — разовый клиент. Окну — как было.
        "ccGetRunningConfig" -> ensure()?.getRunningConfig() ?: runningConfigOnce()
        "ccGetEffectiveConfig" -> ensure()?.getEffectiveConfig()
        "ccGetOutboundConfig" -> ensure()?.getOutboundConfig(a.str("tag"))
        "ccGetPool" -> ensure()?.getPool(a.str("tag"))
        "ccSelectOutbound" -> {
            val selected = ensure()?.selectOutbound(a.str("group"), a.str("tag")) ?: false
            if (selected) VpnWidgets.refresh(ctx)
            selected
        }
        // Запасной путь окна для выбора групп, сделанного без VPN: то же, что
        // служба делает сама после старта ядра (PendingGroupPicks). Число
        // принятых ядром выборов; -1 — ядро ещё не отвечает или туннеля нет.
        "ccApplyPendingGroupPicks" -> {
            val cc = CoreSession.client
            if (cc == null) PendingGroupPicks.NOT_READY
            else PendingGroupPicks.applyIn(ctx.filesDir, PendingGroupPicks.coreOf(cc), fresh = false) {
                Log.i(TAG, it)
                BgEventPipe.appLine("INFO [vpn] $it")
            }
        }
        // §762 — impair: null = клиента нет (Dart → 409, не код `error`),
        // отказ ядра — BgError с кодом, успех — JSON статуса строкой.
        "ccGetImpairStatus" -> impairResult(ensure()?.getImpairStatus(a.str("tag")))
        "ccSetImpair" -> impairResult(ensure()?.setImpair(a.str("tag"), a.str("entry")))
        "ccScheduleImpair" -> impairResult(
            ensure()?.scheduleImpair(a.str("tag"), a.str("entries"), a.str("start"), a.str("repeat")),
        )
        "ccSetEndpointEnabled" -> {
            val r = ensure()?.setEndpointEnabled(a.str("tag"), a.bool("enabled", true)) ?: noClientError()
            val err = r["error"]
            if (err != null) throw BgError(err, r["message"])
            r["state"] ?: ""
        }
        "ccGetWireGuardStatus" -> {
            val r: Map<String, Any> = ensure()?.getWireGuardStatus(a.str("tag")) ?: noClientError()
            val err = r["error"]
            if (err != null) throw BgError(err.toString(), r["message"]?.toString())
            r
        }
        "ccGetMasqueStatus" -> {
            val r: Map<String, Any> = ensure()?.getMasqueStatus(a.str("tag")) ?: noClientError()
            val err = r["error"]
            if (err != null) throw BgError(err.toString(), r["message"]?.toString())
            r
        }
        // §263 (ядро SPEC 172, lx.45) — сброс DNS-кэша работающего ядра без
        // reload. Нет клиента (туннель не `Started`) — `not_running`; отказ
        // ядра — BgError с кодом, текст ядра окно не показывает.
        "ccClearDnsCache" -> {
            val r = ensure()?.clearDnsCache() ?: mapOf("error" to "not_running")
            r["error"]?.let { throw BgError(it, r["message"]) }
            true
        }
        "ccCloseConnection" -> ensure()?.closeConnection(a.str("id")) ?: false
        "ccCloseConnections" -> ensure()?.closeConnections() ?: false

        // ───── §236 — проба без туннеля (Test servers при выключенном VPN) ─────
        // Гейт «VPN не запущен» — внутри ProbeSession. §669 — probeStart отдаёт
        // {error, runId}; остальные несут runId владельца прогона.
        "probeStart" -> ProbeSession.start(a.str("config"))
        "probeUrlTest" -> ProbeSession.urlTest(
            a.long("runId", 0L), a.str("tag"), a.str("link"), a.int("timeoutMs", 0),
        )
        "probeGetUrl" -> ProbeSession.getUrl(
            a.long("runId", 0L), a.str("tag"), a.str("link"), a.int("timeoutMs", 0),
            a.int("maxBytes", 0), a.str("userAgent"), headerPairsArg(a.get<Any>("headers")),
        )
        "probeStunTest" -> ProbeSession.stunTest(
            a.long("runId", 0L), a.str("server"), a.str("tag"), a.int("timeoutMs", 0),
        )
        "probeCancel" -> { runCatching { ProbeSession.cancel(a.long("runId", 0L)) }; null }
        "probeStop" -> { runCatching { ProbeSession.stop(a.long("runId", 0L)) }; null }

        // ───── ядро без туннеля: версия, форматирование и проверка конфига ─────
        "getCoreVersion" -> coreVersion(ctx)
        // §324 — каноническая форма конфига (`Libbox.formatConfig`); null — не
        // удалось (пустой текст, ядро не разобрало).
        "formatConfig" -> {
            val text = a.str("config")
            if (text.isBlank()) {
                null
            } else {
                try {
                    BoxApplication.ensureLibbox()
                    formatConfig(text)
                } catch (t: Throwable) {
                    Log.d(TAG, "formatConfig failed: ${t.message}")
                    null
                }
            }
        }
        // §455 — проверка тела узла ядром: `Libbox.checkConfig()` = parse + create.
        "checkConfig" -> try {
            BoxApplication.ensureLibbox()
            checkConfig(a.str("config"))
            mapOf("ok" to true)
        } catch (t: Throwable) {
            Log.d(TAG, "checkConfig rejected: ${t.message}")
            mapOf("ok" to false, "error" to (t.message ?: t.toString()))
        }
        // Задача 792 (ядро SPEC 174, lx.47) — сводка файла набора правил для
        // окна просмотра: счётчики, обрезанные списки, вердикт. Один вызов за
        // раз: большой набор даёт пик памяти уровня его загрузки (~47 МБ на
        // 1,67 млн суффиксов), два параллельных — вдвое рядом с туннелем.
        "inspectRuleSet" -> synchronized(inspectLock) {
            try {
                BoxApplication.ensureLibbox()
                mapOf("ok" to true, "json" to inspectRuleSet(a.str("path"), a.int("limit", 100)))
            } catch (t: Throwable) {
                Log.d(TAG, "inspectRuleSet failed: ${t.message}")
                mapOf("ok" to false, "error" to (t.message ?: t.toString()))
            }
        }

        else -> NOT_HANDLED
    }

    /// Версия ядра (`Libbox.version()`, вида "1.13.11"). Запоминается на
    /// установленную сборку приложения: экран «О программе» и сборщик конфига
    /// спрашивают её и без туннеля, а грузить ради строки ядро в свежий `:bg`
    /// незачем. Ядро уже загружено — берётся у него.
    private fun coreVersion(ctx: Context): String {
        val stamp = runCatching {
            ctx.packageManager.getPackageInfo(ctx.packageName, 0).lastUpdateTime
        }.getOrDefault(0L)
        if (!BoxApplication.libboxLoaded) {
            NativeCache.coreVersion(ctx, stamp)?.let { return it }
        }
        return try {
            BoxApplication.ensureLibbox()
            version().also { NativeCache.setCoreVersion(ctx, stamp, it) }
        } catch (t: Throwable) {
            Log.e(TAG, "getCoreVersion failed", t)
            ""
        }
    }

    /// §707 итер. 5 — снимок входящих [tag] (форма потока вкладки Network) +
    /// `sha256` у каждого принятого файла (пусто — файла на диске нет или
    /// каталог узла неизвестен).
    private fun taildropInboxWithHashes(cc: BoxCommandClient, tag: String): Map<String, Any>? {
        val snap = cc.taildropInboxOnce(tag, 3000L) ?: return null
        val dir = Taildrop.taildropDirectories(ConfigManager.load()).firstOrNull { it.first == tag }?.second
        @Suppress("UNCHECKED_CAST")
        val files = (snap["files"] as? List<Map<String, Any>>).orEmpty().map { f ->
            val name = f["name"] as? String ?: ""
            val hash = if (dir == null || name.isEmpty()) "" else sha256Hex(File(dir, name))
            f + ("sha256" to hash)
        }
        return snap + ("files" to files)
    }

    private fun sha256Hex(f: File): String = runCatching {
        if (!f.isFile) return ""
        val md = java.security.MessageDigest.getInstance("SHA-256")
        f.inputStream().use { input ->
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        md.digest().joinToString("") { "%02x".format(it) }
    }.getOrDefault("")
}
