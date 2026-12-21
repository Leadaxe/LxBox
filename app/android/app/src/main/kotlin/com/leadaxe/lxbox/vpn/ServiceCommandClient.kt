package com.leadaxe.lxbox.vpn

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.nekohasekai.libbox.CommandClient
import io.nekohasekai.libbox.CommandClientOptions
import io.nekohasekai.libbox.ConnectionEvents
import io.nekohasekai.libbox.Connections
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.OpenConnectEndpointStatus
import io.nekohasekai.libbox.OpenConnectStatusHandler
import io.nekohasekai.libbox.OpenConnectStatusSubscription
import io.nekohasekai.libbox.OpenConnectStatusUpdate
import io.nekohasekai.libbox.OutboundGroupIterator
import io.nekohasekai.libbox.StringIterator
import io.nekohasekai.libbox.TailscaleStatusHandler
import io.nekohasekai.libbox.TailscaleStatusSubscription
import io.nekohasekai.libbox.TailscaleStatusUpdate
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/// §745 — то, что сторона окна вправе делать с сервисным клиентом: openconnect
/// целиком живёт у сервиса (слушатель SSO должен работать, пока пользователь в
/// браузере, а окно в фоне или закрыто), а окно читает снимок, отвечает на
/// челлендж и поднимает слушатель на том же состоянии. §747 — эти пять вызовов
/// приходят из процесса окна вызовом `BgControlProvider` (`BgMethods`).
interface OpenConnectControl {
    fun openConnectSnapshot(): Map<String, Any>
    fun submitOpenConnectForm(tag: String, challengeId: String, values: List<Pair<String, String>>): String?
    fun cancelOpenConnectChallenge(tag: String, challengeId: String): String?
    fun startOpenConnectCallback(tag: String, challengeId: String, port: Int, prefixes: List<String>): String?
    fun stopOpenConnectCallback(keepState: Boolean = false)
}

/// §745 — клиент `command.sock` сервисной роли: то, что нужно сервису без
/// Flutter-движка (раньше — часть `BoxCommandClient`, код перенесён без
/// изменений).
///
///  - **openconnect** — подписка на статус endpoint'ов, уведомление «Sign-in
///    required», слушатель SSO, ответы на челлендж, снимок для UI;
///  - **подпись узла** в шторке при старте без движка ([selectedNodeLabel]);
///  - **Taildrop** из уведомлений и активити: клиент под одну передачу
///    ([newCallClient]), удаление, отмена приёма, разовые снимки входящих и
///    узлов Tailscale.
///
/// Создаёт и закрывает `BoxService` (после `startCommandServer()` и Started /
/// в `closeCommandServerAtomic`), держит `CoreSession.client`. Статус-стрима,
/// экрана и профайлера здесь нет — это клиент экрана ([BoxCommandClient],
/// держатель `ScreenCoreSession`).
///
/// **JNI-no-throw**: каждый колбэк ядра обёрнут в try/catch — исключение через
/// JNI роняет процесс.
///
/// §747 — снимок состояния openconnect уходит окну кадром канала событий
/// (`StreamSinks.ccOpenConnectSink`); вызовы окна — см. [OpenConnectControl].
class ServiceCommandClient(private val host: Host) : OpenConnectControl {

    /// §742 — то, что клиенту нужно от стороны, которая его создала.
    interface Host {
        /// Уведомление «Sign-in required» для openconnect-endpoint'а [tag].
        fun showSignIn(tag: String)
        /// Снять уведомление «Sign-in required» для [tag].
        fun cancelSignIn(tag: String)
        /// Автогруппа Направления сама сменила узел ([AutoSwitch]): счётчик
        /// статистики и событие автоматизации. Зовётся на потоке ядра.
        fun autoSwitched(s: AutoGroupSwitch)
    }

    private companion object {
        private const val TAG = CC_LOG_TAG
        private const val AUTO_SWITCH_RETRY_MIN_MS = 5_000L
        private const val AUTO_SWITCH_RETRY_MAX_MS = 60_000L
        private const val SETTLE_POLL_MS = 2_000L
        private const val SETTLE_POLL_MAX = 150 // 5 мин
    }


    /// §209 — unary-клиент сервисной роли: свой, не общий с клиентом UI
    /// (`cancelPing` и `resyncForReopen` у UI рвут только клиент UI).
    /// Поднимается лениво, закрывается в [shutdownAll].
    private val unaryClient = AtomicReference<CommandClient?>(null)

    private fun ensurePingClient(): CommandClient? = ensureUnaryClient(unaryClient)

    /// Полный teardown — из `BoxService.closeCommandServerAtomic`, после
    /// слушателей `CoreSession` «перед закрытием» (клиент UI уже закрыт) и до
    /// закрытия сервера. Синхронно, в потоке вызывающего.
    fun shutdownAll() {
        disconnectClient(unaryClient, "shutdownAll")
        stopOpenConnectStatus() // §654
        stopAutoSwitchWatch()
    }

    // ═══════════════════════ автосмена узла (AutoSwitch) ═══════════════════════
    // Подписка на группы ядра на ОТДЕЛЬНОМ клиенте (только CommandGroup), пока
    // VPN запущен и в конфиге есть автогруппа Направления ([syncAutoSwitchWatch]
    // после старта и reload, после новых тегов Направлений от окна). Ядро
    // шлёт кадр после проверки группы, без таймера. Обрыв — переподключение
    // с паузой; снимается в [shutdownAll].

    private val autoSwitchClient = AtomicReference<CommandClient?>(null)
    private val autoSwitchGen = AtomicInteger(0)
    private val autoSwitchWatch = AutoSwitchWatch(System.currentTimeMillis() / 1000)
    @Volatile private var autoSwitchTags: Set<String> = emptySet()
    @Volatile private var autoSwitchRetryMs = AUTO_SWITCH_RETRY_MIN_MS

    /// Поднять подписку, если в конфиге есть автогруппа Направления, иначе
    /// снять. [directionAutoTags] — теги автогрупп Направлений от окна (`null`
    /// — окно их ещё не присылало). Живую подписку не переподнимает: кадры
    /// идут ей и после reload. Блокирующий connect — звать вне main.
    fun syncAutoSwitchWatch(configJson: String, directionAutoTags: Set<String>?, coreRestarted: Boolean = false) {
        // Старт или перезапуск ядра — новая сессия: выбор, восстановленный
        // ядром, и его первая проверка автосменой не считаются.
        if (coreRestarted) autoSwitchWatch.newSession(System.currentTimeMillis() / 1000)
        val tags = AutoSwitch.watchedTags(configJson, directionAutoTags)
        autoSwitchTags = tags
        if (tags.isEmpty()) {
            stopAutoSwitchWatch()
        } else if (autoSwitchClient.get() == null) {
            autoSwitchRetryMs = AUTO_SWITCH_RETRY_MIN_MS
            startAutoSwitchWatch()
        }
    }

    private fun startAutoSwitchWatch() {
        val gen = autoSwitchGen.incrementAndGet()
        // Новая подписка — новая сессия: что ядро меняло, пока потока не
        // было, не видно, первый кадр — опорный.
        autoSwitchWatch.newSession(System.currentTimeMillis() / 1000)
        runCatching {
            val options = CommandClientOptions().apply { addCommand(Libbox.CommandGroup) }
            val client = CommandClient(AutoSwitchHandler(gen), options)
            client.connect()
            if (gen != autoSwitchGen.get()) { // сняли, пока шёл connect
                client.runCatching { disconnect() }
                return
            }
            autoSwitchClient.getAndSet(client)?.runCatching { disconnect() }
            Log.i(TAG, "auto switch watch subscribed (gen=$gen, groups=${autoSwitchTags.size})")
        }.onFailure {
            Log.w(TAG, "auto switch watch connect failed (gen=$gen): ${it.message}")
            retryAutoSwitchWatch(gen)
        }
    }

    private fun stopAutoSwitchWatch() {
        autoSwitchGen.incrementAndGet()
        disconnectClient(autoSwitchClient, "stopAutoSwitchWatch")
    }

    /// Поток оборвался (или connect не удался) у живого поколения: снова
    /// через паузу 5 с → 60 с, пока следить есть за чем.
    private fun retryAutoSwitchWatch(gen: Int) {
        val delay = autoSwitchRetryMs
        autoSwitchRetryMs = (delay * 2).coerceAtMost(AUTO_SWITCH_RETRY_MAX_MS)
        CommandLane.lane.postDelayed("autoSwitchRetry", delay) {
            if (gen != autoSwitchGen.get() || autoSwitchTags.isEmpty()) return@postDelayed
            if (CoreSession.client !== this) return@postDelayed // туннель уже другой или остановлен
            disconnectClient(autoSwitchClient, "autoSwitchRetry")
            startAutoSwitchWatch()
        }
    }

    /// Теги, для которых уже ждёт опрос [trySettle] (один на группу).
    private val settlePending = java.util.Collections.synchronizedSet(HashSet<String>())

    /// Опора автогруппы [tag] (см. [AutoSwitchWatch]): `getGroup` — конец
    /// раунда проверки и идёт ли раунд. Раунд идёт — повторить через
    /// [SETTLE_POLL_MS], пока не кончится (до [SETTLE_POLL_MAX] раз). Раунда в
    /// этой сессии не было — ждать следующего кадра (он приходит после
    /// проверки). На полосе клиентов: блокирующий вызов ядра.
    private fun trySettle(tag: String, gen: Int, attempt: Int) {
        if (attempt == 0 && !settlePending.add(tag)) return
        val delay = if (attempt == 0) 0L else SETTLE_POLL_MS
        CommandLane.lane.postDelayed("autoSwitchSettle", delay) {
            var again = false
            try {
                if (gen != autoSwitchGen.get() || CoreSession.client !== this) return@postDelayed
                val g = group(tag) ?: return@postDelayed
                val running = g["checkRunning"] == true
                val last = (g["lastCheckTime"] as? Number)?.toLong() ?: 0L
                if (autoSwitchWatch.roundDone(last, running)) {
                    autoSwitchWatch.settle(tag, g["selected"]?.toString() ?: "")
                } else if (running && attempt < SETTLE_POLL_MAX) {
                    again = true
                }
            } catch (t: Throwable) {
                Log.w(TAG, "auto switch settle failed: ${t.message}")
            } finally {
                if (again) trySettle(tag, gen, attempt + 1) else settlePending.remove(tag)
            }
        }
    }

    private inner class AutoSwitchHandler(gen: Int) : CcBaseHandler(gen) {
        override fun writeGroups(groups: OutboundGroupIterator?) {
            runCatching {
                if (gen != autoSwitchGen.get()) return
                val it = groups ?: return
                val tags = autoSwitchTags
                val selected = HashMap<String, String>()
                while (it.hasNext()) {
                    val g = it.next() ?: continue
                    selected[g.tag ?: continue] = g.selected ?: ""
                }
                autoSwitchRetryMs = AUTO_SWITCH_RETRY_MIN_MS
                val now = System.currentTimeMillis() / 1000
                val switches = autoSwitchWatch.onFrame(selected, tags, now)
                // Ещё не опорные группы: спросить ядро, закончен ли раунд.
                for (tag in autoSwitchWatch.unsettled(tags)) trySettle(tag, gen, 0)
                for (s in switches) {
                    runCatching { host.autoSwitched(s) }
                        .onFailure { e -> Log.w(TAG, "autoSwitched failed: ${e.message}") }
                }
            }.onFailure { Log.w(TAG, "auto switch frame failed: ${it.message}") }
        }

        override fun disconnected(message: String) {
            super.disconnected(message)
            runCatching { if (gen == autoSwitchGen.get()) retryAutoSwitchWatch(gen) }
        }
    }

    // ═══════════════════════ §707 Taildrop ═══════════════════════

    /// Новый подключённый клиент без подписок — под поток одной передачи.
    /// Блокирующий connect — звать не с main.
    fun newCallClient(): CommandClient? = newCommandCallClient()

    /// Удалить принятый файл. `null` = успех, иначе текст ошибки ядра.
    fun taildropDelete(tag: String, name: String): String? =
        taildropDeleteVia(ensurePingClient(), tag, name)

    /// Прервать приём файла. `null` = успех, иначе текст ошибки ядра.
    fun taildropCancelReceiving(tag: String, senderID: String, name: String): String? =
        taildropCancelReceivingVia(ensurePingClient(), tag, senderID, name)

    /// §707 итер. 5 — разовый снимок входящих узла [tag] (форма потока вкладки
    /// Network). Блокирует до [timeoutMs]; `null` — клиента нет или ядро не
    /// ответило.
    fun taildropInboxOnce(tag: String, timeoutMs: Long): Map<String, Any>? =
        taildropInboxOnceCall(tag, timeoutMs)

    /// §707 итер. 4 — разовый снимок входящих узла [tag]: имя файла →
    /// (senderID, senderName). Нужен разбору служебных файлов: уведомление
    /// ядра отправителя не несёт. Блокирует до [timeoutMs]; `null` — клиента
    /// нет или ядро не ответило. Имена в журнал не пишутся.
    fun taildropInboxSnapshot(tag: String, timeoutMs: Long): Map<String, Pair<String, String>>? {
        val inbox = taildropInboxOnce(tag, timeoutMs) ?: return null
        val m = HashMap<String, Pair<String, String>>()
        @Suppress("UNCHECKED_CAST")
        for (f in inbox["files"] as List<Map<String, Any>>) {
            val name = f["name"] as? String ?: continue
            m[name] = (f["sender_id"] as? String ?: "") to (f["sender_name"] as? String ?: "")
        }
        return m
    }

    /// Разовый снимок узлов Tailscale работающего конфига (первое обновление
    /// подписки `SubscribeTailscaleStatus` на своём клиенте) — экрану
    /// «Поделиться», у которого нет Flutter. Блокирует до [timeoutMs];
    /// `null` — клиента нет или ядро не ответило.
    fun tailscaleSnapshot(timeoutMs: Long): List<Map<String, Any>>? {
        val client = newCallClient() ?: return null
        val latch = java.util.concurrent.CountDownLatch(1)
        val out = AtomicReference<List<Map<String, Any>>?>(null)
        var sub: TailscaleStatusSubscription? = null
        try {
            sub = client.subscribeTailscaleStatus(object : TailscaleStatusHandler {
                override fun onStatusUpdate(update: TailscaleStatusUpdate?) {
                    runCatching {
                        if (update == null || latch.count == 0L) return@runCatching
                        val list = ArrayList<Map<String, Any>>()
                        val iter = update.endpoints()
                        while (iter != null && iter.hasNext()) {
                            val e = iter.next() ?: continue
                            list.add(tailscaleEndpointMap(e))
                        }
                        out.set(list)
                        latch.countDown()
                    }
                }

                override fun onError(message: String?) {
                    runCatching { latch.countDown() }
                }
            })
            latch.await(timeoutMs, java.util.concurrent.TimeUnit.MILLISECONDS)
        } catch (t: Exception) {
            Log.w(TAG, "tailscaleSnapshot failed: ${t.javaClass.simpleName}")
        } finally {
            sub?.runCatching { close() }
            client.runCatching { disconnect() }
        }
        return out.get()
    }

    /// Разовый снимок соединений ядра (открытые и закрытые за последние
    /// минуты — ядро держит закрытые 5 мин): теги из их цепочек (селектор →
    /// группа → узел). Первое событие подписки на своём клиенте. Блокирует до
    /// [timeoutMs]; `null` — клиента нет или ядро не ответило.
    fun connectionChainTags(timeoutMs: Long): Set<String>? {
        val latch = java.util.concurrent.CountDownLatch(1)
        val out = AtomicReference<Set<String>?>(null)
        val handler = object : CcBaseHandler(0) {
            override fun writeConnectionEvents(message: ConnectionEvents?) {
                runCatching {
                    if (message == null || latch.count == 0L) return@runCatching
                    val acc = Connections()
                    acc.applyEvents(message)
                    acc.filterState(Libbox.ConnectionStateAll.toInt())
                    val tags = HashSet<String>()
                    val it = acc.iterator()
                    while (it.hasNext()) {
                        val chain = it.next()?.chain() ?: continue
                        while (chain.hasNext()) chain.next()?.let { t -> tags.add(t) }
                    }
                    out.set(tags)
                    latch.countDown()
                }
            }
        }
        val client = runCatching {
            CommandClient(handler, CommandClientOptions().apply {
                addCommand(Libbox.CommandConnections)
            }).also { it.connect() }
        }.getOrElse { Log.w(TAG, "connectionChainTags connect failed: ${it.message}"); null }
            ?: return null
        try {
            latch.await(timeoutMs, java.util.concurrent.TimeUnit.MILLISECONDS)
        } catch (t: InterruptedException) {
            Thread.currentThread().interrupt()
        } finally {
            client.runCatching { disconnect() }
        }
        return out.get()
    }

    // ═══════════════════════ §750 ассистент ═══════════════════════
    // Чтения и действия ассистента над работающим ядром без Flutter (функции
    // AppFunctions и методы канала `assistant*`). Тот же unary-клиент сервисной
    // роли; блокирующие вызовы — звать вне main.

    /// Дерево групп (форма `serializeGroup`). null — не прочитали.
    fun groups(): List<Map<String, Any>>? = getGroupsVia(ensurePingClient())

    /// §795 — одна группа полностью (все узлы; в [groups] не больше 10).
    fun group(tag: String): Map<String, Any>? = getGroupVia(ensurePingClient(), tag)

    /// Тег → `endpointState` (ядро SPEC 097: заполнено только у WG/AWG).
    /// Тот же RPC `GetOutbounds`, что у клиента UI (§535). null — не прочитали.
    fun endpointStates(): Map<String, String>? {
        val client = ensurePingClient() ?: return null
        return runCatching {
            val out = HashMap<String, String>()
            val it = client.getOutbounds()
            while (it.hasNext()) {
                val item = it.next() ?: continue
                val tag = item.tag ?: continue
                out[tag] = item.endpointState ?: ""
            }
            out
        }.getOrElse {
            Log.d(TAG, "endpointStates unavailable: ${it.message}")
            null
        }
    }

    /// Ручная проверка группы [tag] (та же команда, что у кнопки и Debug API):
    /// ядро запускает её фоном и отвечает сразу. true — команда принята.
    fun urlTestGroup(tag: String): Boolean {
        val client = ensurePingClient() ?: return false
        return runCatching { client.urlTest(tag); true }
            .getOrElse { Log.w(TAG, "urlTestGroup failed: ${it.message}"); false }
    }

    /// Выбор узла [tag] в селекторе [group]. `null` — успех, иначе текст ошибки.
    fun selectOutbound(group: String, tag: String): String? {
        val client = ensurePingClient() ?: return "no command client"
        return runCatching { client.selectOutbound(group, tag); null }
            .getOrElse { Log.w(TAG, "selectOutbound failed: ${it.message}"); it.message ?: "failed" }
    }

    /// §392 — GET через узел/группу [tag] (ядро SPEC 058), тело ответа.
    /// Неудача ядра приходит исключением (обёртка libbox), её текст — в
    /// `error`; не-2xx — результат со статусом. ГРАБЛЯ: у `GetURLResult`
    /// геттеры без `get`-префикса.
    fun getUrlViaOutbound(tag: String, link: String, timeoutMs: Int, maxBytes: Int, userAgent: String): Map<String, Any> {
        val client = ensurePingClient() ?: return mapOf("error" to "command client not connected")
        return runCatching {
            val r = client.getURLViaOutbound(tag, link, timeoutMs, maxBytes, userAgentHeaders(userAgent))
            mapOf(
                "status" to r.status(),
                "content" to (r.content() ?: ""),
                "error" to "",
            )
        }.getOrElse { mapOf("error" to (it.message ?: "getURLViaOutbound failed")) }
    }

    // ═══════════════════════ §654 OpenConnect status ═══════════════════════
    // Подписка `SubscribeOpenConnectStatus` на ОТДЕЛЬНОМ клиенте (как Tailscale).
    // Держит её натив, не Dart: челлендж второго фактора приходит сразу после
    // старта, а старт бывает с QS-плитки или при загрузке, когда Flutter-движка
    // нет. Живёт, пока VPN запущен и в конфиге есть endpoint `openconnect`
    // ([syncOpenConnectStatus] после старта и после reload); снимается в
    // [shutdownAll]. Уведомление «Sign-in required» ставит тоже натив.

    private val openConnectClient = AtomicReference<CommandClient?>(null)
    private val openConnectSub = AtomicReference<OpenConnectStatusSubscription?>(null)
    private val openConnectGen = AtomicInteger(0)
    /// §747 — снимок уходит кадром канала событий: приёмник в `:bg` —
    /// `BgEventPipe.Sink`, пока Dart слушает `lxbox/cc/openconnect`.
    private val openConnectEmitter =
        SnapshotEmitter(Handler(Looper.getMainLooper())) { StreamSinks.ccOpenConnectSink }
    /// Последний снапшот endpoint'ов: Dart забирает его при подключении
    /// (висящий челлендж при открытии приложения).
    @Volatile private var openConnectEndpoints: List<Map<String, Any>> = emptyList()
    /// Состояние слушателя SSO: `{tag, challenge_id, state, error}`; пусто — нет.
    @Volatile private var openConnectCallbackState: Map<String, Any>? = null
    private val openConnectCallback = AtomicReference<OpenConnectCallbackServer?>(null)
    /// tag → id челленджа, о котором уже стоит уведомление.
    private val openConnectNotified = java.util.concurrent.ConcurrentHashMap<String, String>()

    /// Поднять подписку, если в конфиге есть endpoint `openconnect`, иначе
    /// снять. Блокирующий gRPC — звать вне main.
    fun syncOpenConnectStatus(configJson: String) {
        if (hasOpenConnectEndpoint(configJson)) startOpenConnectStatus() else stopOpenConnectStatus()
    }

    private fun hasOpenConnectEndpoint(configJson: String): Boolean = runCatching {
        val arr = org.json.JSONObject(configJson).optJSONArray("endpoints") ?: return@runCatching false
        (0 until arr.length()).any { arr.optJSONObject(it)?.optString("type") == "openconnect" }
    }.getOrDefault(false)

    fun startOpenConnectStatus() {
        stopOpenConnectStatus()
        val gen = openConnectGen.incrementAndGet()
        runCatching {
            val client = CommandClient(CcPingHandler(), CommandClientOptions())
            client.connect()
            openConnectClient.getAndSet(client)?.runCatching { disconnect() }
            val sub = client.subscribeOpenConnectStatus(OpenConnectHandler(gen))
            openConnectSub.getAndSet(sub)?.runCatching { close() }
            Log.i(TAG, "openconnect status subscribed (gen=$gen)")
        }.onFailure { Log.w(TAG, "startOpenConnectStatus failed (gen=$gen): ${it.message}") }
    }

    fun stopOpenConnectStatus() {
        openConnectGen.incrementAndGet()
        val hadSub = openConnectSub.getAndSet(null)?.let { sub ->
            sub.runCatching { close() }
                .onFailure { Log.w(TAG, "openconnect sub close failed: ${it.message}") }
            true
        } ?: false
        disconnectClient(openConnectClient, "stopOpenConnectStatus")
        stopOpenConnectCallback()
        for (tag in openConnectNotified.keys.toList()) {
            host.cancelSignIn(tag)
        }
        openConnectNotified.clear()
        if (hadSub || openConnectEndpoints.isNotEmpty()) {
            openConnectEndpoints = emptyList()
            emitOpenConnect()
        }
    }

    /// Текущий снапшот для Dart (`ccGetOpenConnectStatus`).
    override fun openConnectSnapshot(): Map<String, Any> {
        val m = HashMap<String, Any>()
        m["endpoints"] = openConnectEndpoints
        openConnectCallbackState?.let { m["callback"] = it }
        return m
    }

    private fun emitOpenConnect() = openConnectEmitter.offer(openConnectSnapshot())

    /// Колбэки приходят из Go-потока: ни одного исключения наружу (JNI abort).
    private inner class OpenConnectHandler(private val gen: Int) : OpenConnectStatusHandler {
        override fun onStatusUpdate(update: OpenConnectStatusUpdate?) {
            runCatching {
                if (gen != openConnectGen.get() || update == null) return@runCatching
                val out = ArrayList<Map<String, Any>>()
                val iter = update.endpoints() ?: return@runCatching
                while (iter.hasNext()) {
                    val e = iter.next() ?: continue
                    out.add(openConnectEndpointMap(e))
                }
                openConnectEndpoints = out
                syncOpenConnectSideEffects(out)
                emitOpenConnect()
            }.onFailure { Log.w(TAG, "openconnect onStatusUpdate failed: ${it.javaClass.simpleName}") }
        }

        override fun onError(message: String?) {
            runCatching { Log.w(TAG, "openconnect status stream error (gen=$gen): $message") }
        }
    }

    /// id висящего челленджа endpoint'а; пусто — нет.
    @Suppress("UNCHECKED_CAST")
    private fun pendingChallengeId(e: Map<String, Any>): String =
        ((e["challenge"] as? Map<String, Any>)?.get("id") as? String) ?: ""

    /// Уведомление «Sign-in required» на новый челлендж, снятие — когда его
    /// нет; слушатель SSO гаснет, когда его челлендж исчез или сменился.
    private fun syncOpenConnectSideEffects(endpoints: List<Map<String, Any>>) {
        val pending = HashMap<String, String>()
        for (e in endpoints) {
            val tag = e["tag"] as? String ?: continue
            val id = pendingChallengeId(e)
            if (tag.isNotEmpty() && id.isNotEmpty()) pending[tag] = id
        }
        for ((tag, id) in pending) {
            if (openConnectNotified[tag] != id) {
                openConnectNotified[tag] = id
                host.showSignIn(tag)
            }
        }
        for (tag in openConnectNotified.keys.toList()) {
            if (!pending.containsKey(tag)) {
                openConnectNotified.remove(tag)
                host.cancelSignIn(tag)
            }
        }
        openConnectCallback.get()?.let { cb ->
            if (pending[cb.tag] != cb.challengeId) stopOpenConnectCallback()
        }
    }

    private fun stringList(iter: StringIterator?): ArrayList<String> {
        val out = ArrayList<String>()
        while (iter != null && iter.hasNext()) iter.next()?.let { out.add(it) }
        return out
    }

    /// Запись `OpenConnectEndpointStatus` в map канала. Значения полей формы,
    /// ссылки и тексты шлюза в лог не пишутся.
    private fun openConnectEndpointMap(e: OpenConnectEndpointStatus): HashMap<String, Any> {
        val m = HashMap<String, Any>()
        m["tag"] = e.endpointTag ?: ""
        m["state"] = e.state ?: ""
        m["state_text"] = e.stateText ?: ""
        m["error"] = e.error ?: ""
        e.authChallenge?.let { ch ->
            val c = HashMap<String, Any>()
            c["id"] = ch.id ?: ""
            c["banner"] = ch.banner ?: ""
            c["message"] = ch.message ?: ""
            c["error"] = ch.error ?: ""
            ch.form?.let { form ->
                val fields = ArrayList<Map<String, Any>>()
                val fi = form.fields()
                while (fi != null && fi.hasNext()) {
                    val f = fi.next() ?: continue
                    val options = ArrayList<Map<String, Any>>()
                    val oi = f.options()
                    while (oi != null && oi.hasNext()) {
                        val o = oi.next() ?: continue
                        options.add(mapOf("value" to (o.value ?: ""), "label" to (o.label ?: "")))
                    }
                    fields.add(mapOf(
                        "submission_key" to (f.submissionKey ?: ""),
                        "name" to (f.name ?: ""),
                        "label" to (f.label ?: ""),
                        "kind" to (f.kind ?: ""),
                        "value" to (f.value ?: ""),
                        "options" to options,
                    ))
                }
                c["form"] = fields
            }
            ch.browser?.let { b ->
                c["browser"] = mapOf(
                    "url" to (b.url ?: ""),
                    "final_url" to (b.finalURL ?: ""),
                    "callback_url_prefixes" to stringList(b.callbackURLPrefixes()),
                    "cookie_names" to stringList(b.cookieNames()),
                    "header_names" to stringList(b.headerNames()),
                )
            }
            m["challenge"] = c
        }
        e.tunnelInfo?.let { t ->
            m["tunnel"] = mapOf(
                "server" to (t.server ?: ""),
                "flavor" to (t.flavor ?: ""),
                "transport" to (t.transport ?: ""),
                "mtu" to t.mtu,
                "connected_since" to t.connectedSince,
                "ipv4" to stringList(t.iPv4()),
                "ipv6" to stringList(t.iPv6()),
                "dns" to stringList(t.dns()),
            )
        }
        return m
    }

    /// Ответ формой: пары ключ → значение в порядке полей. `null` = успех,
    /// иначе текст ошибки ядра. Блокирующий gRPC — звать с `Dispatchers.IO`.
    override fun submitOpenConnectForm(tag: String, challengeId: String, values: List<Pair<String, String>>): String? {
        val client = ensurePingClient() ?: return "no command client"
        return runCatching {
            val fv = Libbox.newOpenConnectFormValues()
            for ((k, v) in values) fv.add(k, v)
            client.submitOpenConnectAuthResponse(tag, challengeId, Libbox.newOpenConnectAuthFormResponse(fv))
            null
        }.getOrElse { Log.w(TAG, "submitOpenConnectForm failed"); it.message ?: "failed" }
    }

    /// Ответ браузерного челленджа: URL редиректа. `null` = успех.
    fun submitOpenConnectBrowser(tag: String, challengeId: String, finalUrl: String): String? {
        val client = ensurePingClient() ?: return "no command client"
        return runCatching {
            val r = Libbox.newOpenConnectBrowserResult(finalUrl)
            client.submitOpenConnectAuthResponse(tag, challengeId, Libbox.newOpenConnectBrowserAuthResponse(r))
            null
        }.getOrElse { Log.w(TAG, "submitOpenConnectBrowser failed"); it.message ?: "failed" }
    }

    /// Отмена челленджа: ядро начинает новый логин (у FortiGate — новый код).
    override fun cancelOpenConnectChallenge(tag: String, challengeId: String): String? {
        val client = ensurePingClient() ?: return "no command client"
        return runCatching { client.cancelOpenConnectAuthChallenge(tag, challengeId); null }
            .getOrElse { Log.w(TAG, "cancelOpenConnectChallenge failed"); it.message ?: "failed" }
    }

    /// Слушатель SSO на `127.0.0.1:port` на время челленджа. Пойманный URL
    /// уходит ядру отсюда же (Dart может быть в фоне). `null` — слушает,
    /// иначе текст ошибки (порт занят).
    override fun startOpenConnectCallback(tag: String, challengeId: String, port: Int, prefixes: List<String>): String? {
        openConnectCallback.get()?.let { cur ->
            if (cur.tag == tag && cur.challengeId == challengeId) return null
        }
        stopOpenConnectCallback()
        val server = OpenConnectCallbackServer(tag, challengeId, port, prefixes) { url ->
            setCallbackState(tag, challengeId, "submitting", "")
            val err = submitOpenConnectBrowser(tag, challengeId, url)
            if (err == null) {
                setCallbackState(tag, challengeId, "submitted", "")
                stopOpenConnectCallback(keepState = true)
            } else {
                setCallbackState(tag, challengeId, "failed", err)
            }
        }
        val err = server.start()
        if (err != null) return err
        openConnectCallback.set(server)
        setCallbackState(tag, challengeId, "listening", "")
        return null
    }

    override fun stopOpenConnectCallback(keepState: Boolean) {
        openConnectCallback.getAndSet(null)?.close()
        if (!keepState && openConnectCallbackState != null) {
            openConnectCallbackState = null
            emitOpenConnect()
        }
    }

    private fun setCallbackState(tag: String, challengeId: String, state: String, error: String) {
        openConnectCallbackState = mapOf(
            "tag" to tag, "challenge_id" to challengeId, "state" to state, "error" to error,
        )
        emitOpenConnect()
    }

    /// §223 Часть B (#23) — native-fallback подтекста уведомления, когда UI не
    /// открывался (старт с QS-плитки → нет Flutter-движка → Dart лейбл не
    /// прислал). Один unary-pull `getGroups()` (через ensurePingClient —
    /// lifecycle-независим, БЕЗ подписки): читаем «главную» группу и её
    /// выбранную ноду, возвращаем готовую строку «<группа>: <нода>».
    ///
    /// Повторяет логику выбора selectedGroup из home_controller.dart:807
    /// (Dart-источник): исключить GLOBAL → взять route.final если он валидный
    /// selector, иначе первую группу. `null` = групп нет / RPC не удался
    /// (caller оставит статусный fallback "Connected"). Ловит ТОЛЬКО начальную
    /// ноду — последующее URLTest-переключение без UI вне скоупа (нет фонового
    /// подписчика по энергомодели).
    fun selectedNodeLabel(configRaw: String): String? {
        val groups = getGroupsVia(ensurePingClient()) ?: return null
        val selectors = groups.filter { (it["tag"] as? String) != "GLOBAL" }
        if (selectors.isEmpty()) return null

        val finalTag = routeFinalTag(configRaw)
        val group = selectors.firstOrNull { (it["tag"] as? String) == finalTag }
            ?: selectors.first()

        val groupTag = group["tag"] as? String ?: return null
        val node = (group["selected"] as? String).orEmpty()
        return if (node.isNotEmpty()) "$groupTag: $node" else groupTag
    }

    /// Разбор route.final из сырого конфига — эквивалент Dart
    /// RouteConfig.finalTag (config/route_config.dart). org.json надёжнее regex.
    private fun routeFinalTag(configRaw: String): String? = runCatching {
        org.json.JSONObject(configRaw)
            .optJSONObject("route")
            ?.optString("final")
            ?.takeIf { it.isNotEmpty() }
    }.getOrNull()
}
