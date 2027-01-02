package com.leadaxe.lxbox.vpn

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.nekohasekai.libbox.CommandClient
import io.nekohasekai.libbox.CommandConnections
import io.nekohasekai.libbox.CommandDNS
import io.nekohasekai.libbox.CommandGroup
import io.nekohasekai.libbox.CommandOutbounds
import io.nekohasekai.libbox.CommandStatus
import io.nekohasekai.libbox.ConnectionEvents
import io.nekohasekai.libbox.ConnectionTestAttr
import io.nekohasekai.libbox.ConnectionTestHandler
import io.nekohasekai.libbox.ConnectionTestResult
import io.nekohasekai.libbox.ConnectionTestSession
import io.nekohasekai.libbox.ConnectionTestStage
import io.nekohasekai.libbox.Connections
import io.nekohasekai.libbox.ConnectionSortByDate
import io.nekohasekai.libbox.ConnectionStateAll
import io.nekohasekai.libbox.DnsQuery
import io.nekohasekai.libbox.GetURLResult
import io.nekohasekai.libbox.HTTPHeader
import io.nekohasekai.libbox.HTTPHeaders
import io.nekohasekai.libbox.ImpairStatus
import io.nekohasekai.libbox.OutboundGroup
import io.nekohasekai.libbox.OutboundGroupItem
import io.nekohasekai.libbox.ProcessInfo
import io.nekohasekai.libbox.StatusMessage
import io.nekohasekai.libbox.TailscalePingHandler
import io.nekohasekai.libbox.TailscalePingResult
import io.nekohasekai.libbox.TailscalePingSession
import io.nekohasekai.libbox.TailscaleStatusHandler
import io.nekohasekai.libbox.TailscaleStatusSubscription
import io.nekohasekai.libbox.TailscaleStatusUpdate
import io.nekohasekai.libbox.TaildropInbox
import io.nekohasekai.libbox.TaildropInboxHandler
import io.nekohasekai.libbox.TaildropInboxSubscription
import io.nekohasekai.libbox.newConnections
import io.nekohasekai.libbox.newHTTPHeaders
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/// §122 Фаза 0 — нативный канал управления UI↔ядро через libbox `CommandClient`
/// (gRPC поверх `command.sock`), замена Clash API HTTP-петли.
///
/// §745 — **клиент экрана**: всё, что нужно экрану Flutter. §747 (итерация 2)
/// — живёт в `:bg`, рядом с ядром: окно `libbox` не грузит. Создаёт и
/// закрывает клиента держатель `ScreenCoreSession` (`ensure()` — туннель
/// `Started` и окно подключено; закрытие — первым шагом закрытия командного
/// сервера и при отключении окна). Вызывает его `BgCcMethods` (вызовы `cc*`
/// окна); снимки и события уходят окну через `StreamSinks` → `BgEventPipe`. Сервисная роль (openconnect, подпись узла,
/// Taildrop из уведомлений) — отдельный клиент `ServiceCommandClient`; общее
/// двух клиентов — `CommandClientShared.kt`.
///
/// **Клиенты (§2.8)** — разный lifecycle под реальные нужды (разведано: что
/// работает в фоне vs гасится с экраном):
///  - `statusClient`   — `CommandStatus` + `setStatusInterval`. Foreground пока
///    туннель up и есть движок; §164 спит в фоне (pauseStatus). NORMAL 0.5с
///    (главный) / FAST 0.2с (Stats). Питает скорость в шапке + Stats-счётчики.
///    Читатель один — Flutter-sink, нативных читателей нет.
///  - `screenClient`   — `CommandOutbounds`+`CommandGroup`+`CommandConnections`.
///    refcount по открытию экрана узлов/stats/conn; §164 спит в фоне (pauseScreen).
///  - `profilerClient` — `CommandConnections` + `CommandDNS` (§261, SPEC 018 v2:
///    DNS-стрим в мультиплексе). connect/disconnect по recording (§048). Живёт в
///    фоне ПОКА идёт запись; после reload ядра — [resubscribeAfterReload].
///    См. feature 123.
///  - `screenDnsClient` — только `CommandDNS` (§816), пока на вкладке Conns
///    включён DNS. Спит в фоне вместе с screenClient.
///  - `callClient`     — голый `CcPingHandler`, БЕЗ подписок. §209: носитель
///    ВСЕХ unary RPC роли UI (одиночный urlTestOutbound, диагностики,
///    getPool/getGroups/getRules, select/close*). lifecycle-НЕзависим — pause
///    не трогает → unary работают в фоне. Поднимается лениво, дисконнект лишь
///    в resync/shutdown.
///  - `pingClient`     — такой же голый, но только под замеры прогона
///    (масс-пинг, повтор автопинга, замер списка узлов): его рвёт `cancelPing`.
///
/// **Подписка в gomobile-фасаде** = `CommandClientOptions.addCommand(int)` + колбэки
/// `CommandClientHandler.write*` (НЕ прямые `subscribe*`-методы — их в AAR нет).
///
/// **JNI-no-throw** ([[project_jni_callbacks_must_not_throw]]): КАЖДЫЙ колбэк handler'а
/// обёрнут в try/catch — unchecked exception через JNI = `Runtime::Abort` всего процесса.
///
/// **Эмиттеры** — по образцу `BoxService` core-log drainer: `LinkedBlockingQueue` + cap +
/// drop-newest (не блокируем producer-thread ядра) + single Runnable + main-Handler + batch.
///
/// Sink'и читаются из `StreamSinks` (`cc*Sink`, @Volatile) — инвариант §2.1:
/// эмиттер живёт во Flutter-процессе.
///
/// [logWarning] — приёмник WARN-строк журнала приложения (сбой подключения
/// статус-клиента); приёмник даёт `ScreenCoreSession`.
class BoxCommandClient(private val logWarning: (String) -> Unit) {

    companion object {
        private const val TAG = CC_LOG_TAG

        /// §163 — интервал status-стрима (наносекунды: `time.Duration(Interval)`
        /// на сервере). ДВЕ частоты + пауза (энергосбережение):
        ///  - FAST (0.2с) — когда открыт Stats-экран (плавная статистика). Чаще
        ///    нельзя: ядро поднимает интервал до пола `minSubscribeInterval`
        ///    (0.2с) и пишет предупреждение в журнал.
        ///  - NORMAL (0.5с) — главный экран (цифра скорости в шапке; 0.5с глазу
        ///    достаточно, в 2,5× меньше gRPC+IPC+EventChannel-marshal тиков).
        ///  - пауза — в фоне (onAppPaused): statusClient гасится, 0 тиков, 0 drain.
        /// Корень groups:[] был НЕ в интервале (закрыт dedup+stale-guard+getGroups-pull).
        private const val STATUS_INTERVAL_FAST = 200_000_000L   // 2e8 нс = 0.2с
        private const val STATUS_INTERVAL_NORMAL = 500_000_000L  // 5e8 нс = 0.5с

        private const val RECONNECT_BACKOFF_START_MS = 500L
        private const val RECONNECT_BACKOFF_MAX_MS = 8_000L
    }

    /// §732 — полоса connect()/disconnect(): одна на процесс (`CommandLane`).
    /// Задачи этого экземпляра гейтит его же [tunnelAlive].
    private val lane = CommandLane.lane

    /// §732 — пауза реконнекта statusClient: 0,5 → 8 с, сброс на успехе.
    private val statusBackoff = ReconnectBackoff(RECONNECT_BACKOFF_START_MS, RECONNECT_BACKOFF_MAX_MS)

    private val mainHandler = Handler(Looper.getMainLooper())

    // ───────────────────────── клиенты ─────────────────────────
    private val statusClient = AtomicReference<CommandClient?>(null)
    private val screenClient = AtomicReference<CommandClient?>(null)
    private val profilerClient = AtomicReference<CommandClient?>(null)
    // §816 — DNS для вкладки Conns: без CommandConnections, чтобы не поднимать
    // второй поток соединений ради DNS.
    private val screenDnsClient = AtomicReference<CommandClient?>(null)
    // §175 — ОТДЕЛЬНЫЙ клиент под масс-пинг: свой ctx/conn, чтобы его
    // disconnect() (отмена) рвал per-call ctx тестов (ядро SPEC 015 §3.6,
    // rc.5: disconnect отменяет уже-ушедшие в dial тесты), НЕ задевая
    // status/screen/profiler-стримы. Поднимается лениво под прогон. Ничего,
    // кроме замеров прогона, сюда не пускать: `cancelPing` это оборвёт.
    private val pingClient = AtomicReference<CommandClient?>(null)
    // §209/§786 — клиент всех остальных unary RPC: одиночный замер узла,
    // диагностики (Check узла и группы, STUN, тест качества сети), снапшоты,
    // выбор узла, закрытие соединений. Не pingClient: масс-пинг по окончании и
    // по отмене рвёт pingClient (`cancelPing`), и всё, что шло по нему в этот
    // момент, обрывалось («Canceled» у одиночного пинга, тест качества ждал
    // итог до таймаута). Снимается в `resyncForReopen` и `shutdownAll`.
    private val callClient = AtomicReference<CommandClient?>(null)
    // §261 — DNS больше НЕ отдельная подписка: это команда мультиплекса
    // (addCommand(CommandDNS)), приходит через ProfilerHandler.writeDNSQuery,
    // живёт/умирает/реконнектится вместе с profilerClient. Поля dnsSubscription
    // нет — закрывать нечего.

    /// §2.8 reset-синхронизация: каждый connect инкрементит поколение; снапшоты/события
    /// из устаревшего поколения игнорируются (защита от гонки connect/disconnect, §141 P1.2).
    private val statusGen = AtomicInteger(0)
    private val screenGen = AtomicInteger(0)
    private val profilerGen = AtomicInteger(0)
    private val screenDnsGen = AtomicInteger(0)

    /// Туннель считается живым — гейтит реконнект statusClient (не дёргать после stop).
    @Volatile
    private var tunnelAlive = false

    // ═══════════════════════ Public lifecycle API ═══════════════════════

    /// §163 — текущий интервал status-стрима (для reconnect-backoff восстановить
    /// ту же частоту). По умолчанию NORMAL (0.5с) — главный экран. @Volatile:
    /// читается/пишется из разных потоков (lifecycle / reconnect).
    @Volatile private var statusIntervalNs = STATUS_INTERVAL_NORMAL

    /// §163 — флаг паузы: в фоне statusClient гашен, реконнект-петля не поднимает.
    @Volatile private var statusPaused = false

    /// Поднять `statusClient`. Вызывать ПОСЛЕ `BoxService.startCommandServer()`
    /// и когда сервис в статусе `Started` (сокет существует только после старта сервера).
    fun startStatus() {
        tunnelAlive = true
        statusPaused = false
        statusBackoff.reset() // §732 — новый туннель: новая серия сбоев
        lane.post("startStatus") { connectStatus() }
    }

    /// §163 — переключить частоту status-стрима (пересоздаёт statusClient с новым
    /// интервалом; gRPC-reconnect дешёвый). FAST=0.2с (Stats открыт), NORMAL=0.5с.
    /// No-op если интервал не изменился или туннель не жив.
    fun setStatusFast(fast: Boolean) = lane.post("setStatusFast") {
        val want = if (fast) STATUS_INTERVAL_FAST else STATUS_INTERVAL_NORMAL
        if (statusIntervalNs != want) {
            statusIntervalNs = want
            if (tunnelAlive && !statusPaused) connectStatus()
        }
    }

    /// §163 — пауза в фоне (onAppPaused): гасим statusClient, 0 тиков/0 drain.
    /// Реконнект-петля не поднимает (гейт statusPaused). Идемпотентно.
    fun pauseStatus() = lane.post("pauseStatus") {
        if (!statusPaused) {
            statusPaused = true
            disconnectClient(statusClient, "pauseStatus")
        }
    }

    /// §163 — возобновить из фона (onAppResumed): поднять statusClient с текущим
    /// интервалом. Идемпотентно. tunnelAlive-гейт: не поднимаем после stop.
    fun resumeStatus() = lane.post("resumeStatus") {
        if (statusPaused) {
            statusPaused = false
            if (tunnelAlive) connectStatus()
        }
    }

    /// §2.8 — `screenClient` поднимается при открытии экрана узлов/stats/connections.
    /// §122 — REF-COUNTED: и главный экран (groups-стрим), и StatsScreen/Connections
    /// — независимые потребители. connectScreen поднимает клиент при ПЕРВОМ
    /// потребителе; disconnectScreen гасит при ПОСЛЕДНЕМ. Без refcount закрытие
    /// StatsScreen гасило бы screenClient, нужный главному экрану.
    private val screenRefs = AtomicInteger(0)

    fun connectScreen() = lane.post("connectScreen") {
        // §164 — в фоне (screenPaused) только считаем потребителя; клиент поднимет
        // resumeScreen на onAppResumed. Иначе подняли бы клиент в фоне зря.
        val wasZero = screenRefs.getAndIncrement() == 0
        if (wasZero && !screenPaused) connectScreenClient()
    }

    fun disconnectScreen() = lane.post("disconnectScreen") {
        // decrementAndGet с полом 0 (defensive против лишних disconnect).
        val n = screenRefs.updateAndGet { if (it > 0) it - 1 else 0 }
        if (n == 0) disconnectClient(screenClient, "disconnectScreen")
    }

    /// §164 — флаг lifecycle-паузы screenClient (фон). Отличается от refcount=0:
    /// refcount=0 = «потребителей нет» (экран закрыт), pause = «потребитель есть,
    /// но UI в фоне». connectScreen в паузе НЕ поднимает клиент (только refcount++).
    @Volatile private var screenPaused = false

    /// §164 — усыпить screenClient в фоне (onAppPaused). Гасит клиента, НО НЕ
    /// трогает `screenRefs` — экран-потребитель формально жив (открыт, не виден),
    /// при resume восстановим. Идемпотентно.
    fun pauseScreen() = lane.post("pauseScreen") {
        if (!screenPaused) {
            screenPaused = true
            disconnectClient(screenClient, "pauseScreen")
            disconnectClient(screenDnsClient, "pauseScreen") // §816
        }
    }

    /// §164 — возобновить из фона (onAppResumed): поднять screenClient ТОЛЬКО если
    /// есть живые потребители (`screenRefs>0`). Если все экраны закрылись пока были
    /// в фоне — не поднимаем. Идемпотентно.
    fun resumeScreen() = lane.post("resumeScreen") {
        if (screenPaused) {
            screenPaused = false
            if (tunnelAlive && screenRefs.get() > 0) connectScreenClient()
            if (screenDnsWanted) connectScreenDnsClient() // §816
        }
    }

    /// §185 — cold-start Flutter после swipe-keep (туннель жив, движок умер).
    /// Все CC-клиенты PERSISTENT (поля CC на companion → пережили swipe), но
    /// привязаны к МЁРТВЫМ sink'ам прошлого движка; Dart-потребители EPHEMERAL
    /// (умерли с движком). При swipe disconnect/pause НЕ вызвались (Dart мёртв) →
    /// клиенты осиротели, refcount/паузы застряли. Reopen без resync → стримы
    /// привязаны к мёртвому движку → пустой UI (хотя статус-broadcast горит).
    ///
    /// Переподнять ОБА стрим-клиента на свежий движок:
    ///
    /// 1. **screenClient** (groups/connections — главный экран + Stats/Conns):
    ///    `screenRefs` застрял на 1 → новый `connectScreen` дал бы 1→2 →
    ///    `wasZero=false` → клиент НЕ переподнят. Сброс refs=0 + снять паузу +
    ///    закрыть осиротевший → следующий `connectScreen` увидит `refs=0` →
    ///    `wasZero=true` → переподнимет на свежие sink'и → ядро даст стартовый push.
    ///
    /// 2. **statusClient** (трафик/память — И шапка главного, И Stats): НЕ
    ///    refcounted. На cold-start остаётся привязан к мёртвому движку (swipe не
    ///    вызвал pause/disconnect) → ни шапка, ни Stats не получают тики
    ///    (device-факт: скорость ↑↓ в шапке тоже висит, не только память Stats).
    ///    Без resync лечилось лишь сворачиванием→разворачиванием (resumeStatus →
    ///    connectStatus). Форсим `connectStatus()` (минуя ранний return
    ///    setStatusFast) — сам закроет осиротевший, поднимет новый. Сняв паузу.
    ///
    /// ИДЕМПОТЕНТНО и безопасно при ЛЮБОМ старте: первый запуск (refs=0,
    /// клиенты null) — connectStatus поднимет statusClient штатно, screen — no-op
    /// до первого connectScreen, ping/call — no-op (null). profilerClient чистит
    /// отдельно через handler (VpnPlugin → disconnectProfiler, публичный API).
    ///
    /// Итог cold-start по клиентам:
    ///  - statusClient   — пере-поднят (NORMAL),
    ///  - screenClient   — почищен + пере-поднимется на следующем connectScreen,
    ///  - profilerClient — остановлен+почищен (handler),
    ///  - pingClient, callClient — остановлены+почищены (тут).
    fun resyncForReopen() {
        // pingClient/callClient — могли остаться живыми с прошлой сессии (масс-пинг
        // шёл в момент swipe, cancelPing не вызвался). Не подписочные (unary, без
        // sink) — UI не ломают, но висящий gRPC-клиент держит ресурс ядра зря.
        // Снимаем сразу, не на полосе: иначе закрытие задело бы первые вызовы
        // нового окна, пришедшие следом.
        detachAndDisconnect(pingClient, "resyncForReopen")
        detachAndDisconnect(callClient, "resyncForReopen")
        lane.post("resyncForReopen") { resyncStreams() }
    }

    /// Стримовая часть [resyncForReopen]; исполняется на полосе.
    private fun resyncStreams() {
        // screenClient — сброс протухшего refcount + закрыть осиротевший.
        screenRefs.set(0)
        screenPaused = false
        disconnectClient(screenClient, "resyncForReopen")
        // §816 — экран прошлого движка мёртв, его DNS-подписка тоже.
        screenDnsWanted = false
        disconnectClient(screenDnsClient, "resyncForReopen")
        // statusClient — форс-переподнятие на свежий движок (минуя ранний return
        // setStatusFast). Сбрасываем интервал на NORMAL — дефолт главного экрана.
        // На cold-start ВСЕГДА виден HomeScreen (main.dart: home=HomeScreen, нет
        // restorationScopeId → навигация не восстанавливается) → Stats НЕ
        // смонтирован в момент resync. `statusIntervalNs` мог залипнуть на FAST с
        // прошлой Stats-сессии (поле пережило swipe) → без сброса главный зря
        // тикал бы 0.2с (дренаж). NORMAL корректен. Когда юзер ПОЗЖЕ навигирует
        // на Stats — его initState.setStatusFast(true) увидит NORMAL≠FAST → НЕ
        // выйдет рано → переподнимет на FAST штатно (resync давно отработал, гонки
        // нет). connectStatus сам disconnect'нет старый + connect новый.
        statusPaused = false
        statusIntervalNs = STATUS_INTERVAL_NORMAL
        if (tunnelAlive) connectStatus()
    }

    /// §2.8 — `profilerClient` поднимается при `startGlobalRecording` (§048).
    fun connectProfiler() = lane.post("connectProfiler") { connectProfilerClient() }
    fun disconnectProfiler() = lane.post("disconnectProfiler") {
        // §261 — DNS в мультиплексе, гаснет с клиентом. Отдельной подписки нет.
        profilerDnsActive = false
        connectionsFeed.profilerDown()
        disconnectClient(profilerClient, "disconnectProfiler")
    }

    /// §816 — вкладка Conns с включённым DNS на экране.
    @Volatile private var screenDnsWanted = false

    /// §816 — DNS уже несёт profilerClient. Приёмник у обоих клиентов один
    /// (`ccDnsQueriesSink`), поэтому события экранного клиента в это время
    /// отбрасываются: иначе профайлер записал бы каждый запрос дважды.
    @Volatile private var profilerDnsActive = false

    fun connectScreenDns() = lane.post("connectScreenDns") {
        screenDnsWanted = true
        if (!screenPaused) connectScreenDnsClient()
    }

    fun disconnectScreenDns() = lane.post("disconnectScreenDns") {
        screenDnsWanted = false
        disconnectClient(screenDnsClient, "disconnectScreenDns")
    }

    /// 605 — ядро перезапущено на месте (reload): статус туннеля не менялся,
    /// командный сервер тот же, но потоки соединений и DNS ядро держит на
    /// прежнем экземпляре и закончило вместе с ним, а libbox сам не
    /// переподписывается. Поднятые клиенты (экранный, профайлерный, DNS вкладки
    /// Conns) подключаются заново; опущенные (запись выключена, окно в фоне) остаются опущенными.
    /// Условие — на полосе: до задачи запись могли выключить. Статус, группы и
    /// узлы ядро отдаёт с нового экземпляра само.
    fun resubscribeAfterReload() = lane.post("resubscribeAfterReload") {
        val screen = screenClient.get() != null
        val profiler = profilerClient.get() != null
        val screenDns = screenDnsClient.get() != null // §816
        if (screen) connectScreenClient()
        if (profiler) connectProfilerClient()
        if (screenDns) connectScreenDnsClient()
        // §707 — у узла с выключенным Taildrop подписка кончилась; новый конфиг
        // мог его включить. Живая подписка переходит на новый экземпляр сама.
        taildropInboxOffTag.getAndSet(null)?.let { startTaildropInbox(it) }
        Log.i(TAG, "resubscribed after core reload (screen=$screen, profiler=$profiler, screenDns=$screenDns)")
    }

    /// Полный teardown — из `BoxService.doStop`/`closeCommandServerAtomic`.
    /// §732 — синхронно, в потоке вызывающего (шаг остановки, не главный
    /// поток): сервер закрывается сразу следом, ждать полосу нельзя. Задача
    /// полосы, которая в этот момент внутри `connect()`, увидит
    /// `tunnelAlive == false` и сама закроет поднятого клиента.
    fun shutdownAll() {
        tunnelAlive = false
        screenRefs.set(0) // §122 — туннель умер, все экраны логически отвалились
        screenPaused = false // §164 — сброс lifecycle-флагов на teardown
        statusPaused = false
        disconnectClient(statusClient, "shutdownAll")
        disconnectClient(screenClient, "shutdownAll")
        connectionsFeed.profilerDown()
        disconnectClient(profilerClient, "shutdownAll")
        // §816 — после нового старта подписку вернёт Dart (restartScreenDns).
        screenDnsWanted = false
        profilerDnsActive = false
        disconnectClient(screenDnsClient, "shutdownAll")
        disconnectClient(pingClient, "shutdownAll") // §175
        disconnectClient(callClient, "shutdownAll") // §209/§786
        stopTailscaleStatus() // §579
        stopTailscalePing() // §581
        stopTaildropInbox() // §707
        stopConnectionTest() // §687
        StunTestBridge.stop() // §774
        NetworkQualityBridge.stop() // §778
        screenAccumulator.set(null)
        profilerAccumulator.set(null)
    }

    // ═══════════════════════ connect helpers ═══════════════════════

    private fun connectStatus() {
        if (statusPaused) return // §163 — в фоне не поднимаем
        if (!tunnelAlive) return // §732 — туннель остановлен, пока задача ждала полосу
        val gen = statusGen.incrementAndGet()
        runCatching {
            // §163 — NORMAL 0.5с / FAST 0.2с
            val client = coreClient(
                StatusHandler(gen),
                clientOptions(CommandStatus, statusInterval = statusIntervalNs),
            )
            client.connect()
            if (!tunnelAlive) { // §732 — shutdownAll прошёл, пока шёл connect
                client.runCatching { disconnect() }
                return
            }
            statusClient.getAndSet(client)?.runCatching { disconnect() }
            statusBackoff.reset()
        }.onFailure {
            Log.w(TAG, "connectStatus failed (gen=$gen): ${it.message}")
            val delayMs = statusBackoff.next()
            // §732 — первый сбой серии — в журнал приложения: дамп покажет,
            // что клиент не достучался до командного сервера и почему.
            if (statusBackoff.firstFailure()) {
                logWarning("[cc §732] status client cannot connect: ${it.message}")
            }
            scheduleReconnect(delayMs) { if (tunnelAlive && !statusPaused) connectStatus() }
        }
    }

    private fun connectScreenClient() {
        if (!tunnelAlive) return // §732
        val gen = screenGen.incrementAndGet()
        ensureAccumulator(screenAccumulator)
        runCatching {
            val client = coreClient(
                ScreenHandler(gen),
                clientOptions(CommandOutbounds, CommandGroup, CommandConnections),
            )
            client.connect()
            if (!tunnelAlive) { // §732
                client.runCatching { disconnect() }
                return
            }
            screenClient.getAndSet(client)?.runCatching { disconnect() }
        }.onFailure { Log.w(TAG, "connectScreen failed (gen=$gen): ${it.message}") }
    }

    private fun connectProfilerClient() {
        if (!tunnelAlive) return // §732
        val gen = profilerGen.incrementAndGet()
        connectionsFeed.profilerUp(gen)
        ensureAccumulator(profilerAccumulator)
        profilerDnsActive = true // §816
        runCatching {
            // §261 — DNS теперь ЧЛЕН мультиплекса (SPEC 018 v2), рядом с
            // CommandConnections: живёт на общем c.ctx, поднимается/умирает с
            // profilerClient. Сам libbox не переподключается: после reload ядра
            // клиента поднимает заново resubscribeAfterReload.
            // dnsIncludeAnswers — CNAME-цепочка (Q3, как includeAnswers).
            val client = coreClient(
                ProfilerHandler(gen),
                clientOptions(CommandConnections, CommandDNS, dnsIncludeAnswers = true),
            )
            client.connect()
            if (!tunnelAlive) { // §732
                client.runCatching { disconnect() }
                profilerDnsActive = false
                return
            }
            profilerClient.getAndSet(client)?.runCatching { disconnect() }
        }.onFailure {
            profilerDnsActive = false
            Log.w(TAG, "connectProfiler failed (gen=$gen): ${it.message}")
        }
    }

    private fun connectScreenDnsClient() {
        if (!tunnelAlive) return // §732
        val gen = screenDnsGen.incrementAndGet()
        runCatching {
            val client = coreClient(
                ScreenDnsHandler(gen),
                clientOptions(CommandDNS, dnsIncludeAnswers = true),
            )
            client.connect()
            if (!tunnelAlive) { // §732
                client.runCatching { disconnect() }
                return
            }
            screenDnsClient.getAndSet(client)?.runCatching { disconnect() }
        }.onFailure { Log.w(TAG, "connectScreenDns failed (gen=$gen): ${it.message}") }
    }

    private fun scheduleReconnect(delayMs: Long, action: () -> Unit) {
        val capped = delayMs.coerceAtMost(RECONNECT_BACKOFF_MAX_MS)
        // §732 — на полосе, не на главном потоке: action зовёт connect().
        lane.postDelayed("reconnect", capped, action)
    }

    // ═══════════════════════ §579 Tailscale status ═══════════════════════
    // Подписка `SubscribeTailscaleStatus` на ОТДЕЛЬНОМ клиенте без команд:
    // `cancelPing` рвёт pingClient, `pauseStatus`/`pauseScreen` — свои клиенты;
    // подписку они не задевают. Держит её Dart: поднимает, пока VPN включён и в
    // конфиге есть узел Tailscale без exit_node (псевдо-направление NETWORKS).
    // Ядро шлёт полный список endpoint'ов на каждое обновление → coalesce.

    private val tailscaleClient = AtomicReference<CommandClient?>(null)
    private val tailscaleSub = AtomicReference<TailscaleStatusSubscription?>(null)
    private val tailscaleGen = AtomicInteger(0)

    /// Поднять (или переподнять) подписку. Старт стрима — gRPC, звать с
    /// `Dispatchers.IO`. Ошибка наружу не бросается: пишется в лог, Dart
    /// остаётся без записей (строка узла показывает `starting`).
    fun startTailscaleStatus() {
        stopTailscaleStatus()
        val gen = tailscaleGen.incrementAndGet()
        runCatching {
            val client = coreClient(CcPingHandler())
            client.connect()
            tailscaleClient.getAndSet(client)?.runCatching { disconnect() }
            val sub = client.subscribeTailscaleStatus(TailscaleHandler(gen))
            tailscaleSub.getAndSet(sub)?.runCatching { stopAndClose { goClose() } }
        }.onFailure { Log.w(TAG, "startTailscaleStatus failed (gen=$gen): ${it.message}") }
    }

    fun stopTailscaleStatus() {
        tailscaleGen.incrementAndGet()
        tailscaleSub.getAndSet(null)?.runCatching { stopAndClose { goClose() } }
            ?.onFailure { Log.w(TAG, "tailscale sub close failed: ${it.message}") }
        disconnectClient(tailscaleClient, "stopTailscaleStatus")
    }

    /// Колбэки приходят из Go-потока: ни одного исключения наружу (JNI abort).
    private inner class TailscaleHandler(private val gen: Int) : TailscaleStatusHandler {
        override fun onStatusUpdate(update: TailscaleStatusUpdate) {
            runCatching {
                if (gen != tailscaleGen.get()) return@runCatching
                tailscaleEmitter.offer(update.endpoints.map(::tailscaleEndpointMap))
            }.onFailure { Log.w(TAG, "tailscale onStatusUpdate failed: ${it.javaClass.simpleName}") }
        }

        override fun onError(message: String) {
            runCatching { Log.w(TAG, "tailscale status stream error (gen=$gen): $message") }
        }
    }

    /// §645 — одиночный `GetTailscaleStatus(tag)` (ядро SPEC 115): ядро
    /// перечитывает состояние на каждый вызов, путь до устройств — на момент
    /// запроса. Блокирующий gRPC — звать с `Dispatchers.IO`. Вкладка Network
    /// зовёт раз в 3 с, поэтому без записей в журнал. `null` — пропуск (клиента
    /// нет, тег не найден, endpoint не запущен); ядро без метода —
    /// [UnsupportedOperationException].
    fun getTailscaleStatus(tag: String): Map<String, Any>? {
        val client = ensureCallClient() ?: return null
        val e = try {
            client.getTailscaleStatus(tag)
        } catch (_: LinkageError) {
            throw UnsupportedOperationException("getTailscaleStatus")
        } catch (t: Exception) {
            if ((t.message ?: "").contains("unimplemented", ignoreCase = true)) {
                throw UnsupportedOperationException("getTailscaleStatus")
            }
            return null
        } ?: return null
        return runCatching {
            tailscaleEndpointMap(e).also { if ((it["tag"] as String).isEmpty()) it["tag"] = tag }
        }.getOrNull()
    }

    /// §581 — выбор (`stableID`) или снятие (`""`) exit node на ходу. Блокирующий
    /// gRPC — звать с `Dispatchers.IO`. `null` = успех, иначе текст ошибки ядра.
    fun setTailscaleExitNode(tag: String, stableID: String): String? {
        val client = ensureCallClient() ?: return "no command client"
        return runCatching { client.setTailscaleExitNode(tag, stableID); null }
            .getOrElse { Log.w(TAG, "setTailscaleExitNode failed"); it.message ?: "failed" }
    }

    /// §581 — выход узла из аккаунта. `null` = успех, иначе текст ошибки.
    fun tailscaleLogout(tag: String): String? {
        val client = ensureCallClient() ?: return "no command client"
        return runCatching { client.tailscaleLogout(tag); null }
            .getOrElse { Log.w(TAG, "tailscaleLogout failed"); it.message ?: "failed" }
    }

    /// §706 (ядро SPEC 149, lx.30) — вход узла с новым auth-ключом без
    /// перезапуска VPN. Блокирующий gRPC — звать с `Dispatchers.IO`. No-throw:
    /// `null` = ядро приняло вызов (отказ ключа виден позже в `backendState`),
    /// иначе `{"error": <код>, "message": <текст>}` с кодами как у
    /// [setEndpointEnabled]. Ключ в лог не пишется.
    fun tailscaleLogin(tag: String, authKey: String): Map<String, String>? {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "tailscaleLogin: no command client (paused/down)")
            return mapOf("error" to "error", "message" to "no command client")
        }
        return runCatching { client.tailscaleLogin(tag, authKey); null }
            .getOrElse {
                val msg = it.message ?: it.toString()
                Log.w(TAG, "tailscaleLogin($tag) failed: $msg")
                mapOf("error" to endpointToggleErrorCode(msg), "message" to msg)
            }
    }

    // ═══════════════════════ §707 Taildrop ═══════════════════════
    // Входящие узла — подписка `SubscribeTaildropInbox` на ОТДЕЛЬНОМ клиенте,
    // пока открыта вкладка Network (одна на всё приложение: новая снимает
    // прежнюю). Снапшот входящих — в `ccTaildropInboxSink`. Имена файлов и
    // устройств в журнал не пишутся.

    private val taildropInboxClient = AtomicReference<CommandClient?>(null)
    private val taildropInboxSub = AtomicReference<TaildropInboxSubscription?>(null)
    private val taildropInboxGen = AtomicInteger(0)
    private val taildropInboxEmitter = SnapshotEmitter(mainHandler) { StreamSinks.ccTaildropInboxSink }

    /// Тег узла, чью подписку ядро закончило: Taildrop узла выключен.
    /// Повтор — только после перезапуска ядра ([resubscribeAfterReload]).
    private val taildropInboxOffTag = AtomicReference<String?>(null)

    fun startTaildropInbox(tag: String) {
        stopTaildropInbox()
        val gen = taildropInboxGen.incrementAndGet()
        runCatching {
            val client = coreClient(CcPingHandler())
            client.connect()
            taildropInboxClient.getAndSet(client)?.runCatching { disconnect() }
            val sub = client.subscribeTaildropInbox(tag, TaildropInboxCallback(gen, tag))
            taildropInboxSub.getAndSet(sub)?.runCatching { stopAndClose { goClose() } }
        }.onFailure { Log.w(TAG, "startTaildropInbox failed (gen=$gen): ${it.javaClass.simpleName}") }
    }

    fun stopTaildropInbox() {
        taildropInboxGen.incrementAndGet()
        taildropInboxOffTag.set(null)
        taildropInboxSub.getAndSet(null)?.runCatching { stopAndClose { goClose() } }
        disconnectClient(taildropInboxClient, "stopTaildropInbox")
    }

    /// Колбэки из Go-потока: исключения наружу не выходят (JNI abort).
    private inner class TaildropInboxCallback(
        private val gen: Int,
        private val tag: String,
    ) : TaildropInboxHandler {
        override fun onInboxUpdate(inbox: TaildropInbox) {
            runCatching {
                if (gen != taildropInboxGen.get()) return@runCatching
                taildropInboxEmitter.offer(taildropInboxMap(inbox, tag))
            }.onFailure { Log.w(TAG, "taildrop onInboxUpdate failed: ${it.javaClass.simpleName}") }
        }

        override fun onError(message: String) {
            runCatching {
                if (!isTaildropDisabledError(message)) {
                    Log.w(TAG, "taildrop inbox stream error (gen=$gen)")
                } else if (gen == taildropInboxGen.get()) {
                    taildropInboxOffTag.set(tag)
                    taildropInboxEmitter.offer(emptyTaildropInboxMap(tag))
                }
            }
        }
    }

    /// §707 итер. 5 — разовый снимок входящих узла [tag] той же формы, что
    /// поток вкладки Network (`taildropInboxMap`): первое обновление
    /// `SubscribeTaildropInbox` на своём клиенте. Блокирует до [timeoutMs];
    /// `null` — клиента нет или ядро не ответило.
    fun taildropInboxOnce(tag: String, timeoutMs: Long): Map<String, Any>? =
        taildropInboxOnceCall(tag, timeoutMs)

    /// Удалить принятый файл. `null` = успех, иначе текст ошибки ядра.
    fun taildropDelete(tag: String, name: String): String? =
        taildropDeleteVia(ensureCallClient(), tag, name)

    /// Прервать приём файла. `null` = успех, иначе текст ошибки ядра.
    fun taildropCancelReceiving(tag: String, senderID: String, name: String): String? =
        taildropCancelReceivingVia(ensureCallClient(), tag, senderID, name)

    fun taildropMarkRead(tag: String): String? {
        val client = ensureCallClient() ?: return "no command client"
        return runCatching { client.markTaildropInboxRead(tag); null }
            .getOrElse { Log.w(TAG, "markTaildropInboxRead failed"); it.message ?: "failed" }
    }

    // §581 — проверка устройства. Одна сессия за раз; ответы — в
    // `ccTailscalePingSink` (EventChannel `lxbox/cc/tailscale_ping`).
    private val tailscalePingClient = AtomicReference<CommandClient?>(null)
    private val tailscalePingSession = AtomicReference<TailscalePingSession?>(null)
    private val tailscalePingGen = AtomicInteger(0)
    private val tailscalePingEmitter = SnapshotEmitter(mainHandler) { StreamSinks.ccTailscalePingSink }

    fun startTailscalePing(tag: String, peerIP: String) {
        stopTailscalePing()
        val gen = tailscalePingGen.incrementAndGet()
        runCatching {
            val client = coreClient(CcPingHandler())
            client.connect()
            tailscalePingClient.getAndSet(client)?.runCatching { disconnect() }
            val session = client.startTailscalePing(tag, peerIP, TailscalePingCallback(gen))
            tailscalePingSession.getAndSet(session)?.runCatching { stopAndClose { goClose() } }
        }.onFailure {
            Log.w(TAG, "startTailscalePing failed (gen=$gen)")
            tailscalePingEmitter.offer(mapOf("error" to (it.message ?: "failed")))
        }
    }

    fun stopTailscalePing() {
        tailscalePingGen.incrementAndGet()
        tailscalePingSession.getAndSet(null)?.runCatching { stopAndClose { goClose() } }
        disconnectClient(tailscalePingClient, "stopTailscalePing")
    }

    /// Колбэки из Go-потока: исключения наружу не выходят (JNI abort).
    private inner class TailscalePingCallback(private val gen: Int) : TailscalePingHandler {
        override fun onPingResult(result: TailscalePingResult) {
            runCatching {
                if (gen != tailscalePingGen.get()) return@runCatching
                tailscalePingEmitter.offer(mapOf(
                    "latency_ms" to result.latencyMs,
                    "is_direct" to result.isDirect,
                    "endpoint" to result.endpoint,
                    "derp_region_code" to result.derpRegionCode,
                    "error" to result.error,
                ))
            }
        }

        override fun onError(message: String) {
            runCatching {
                if (gen != tailscalePingGen.get()) return@runCatching
                tailscalePingEmitter.offer(mapOf("error" to message))
            }
        }
    }

    // §687 — активный тест соединения (kernel SPEC 139). Один тест за раз;
    // события — в `ccConnectionTestSink` (EventChannel `lxbox/cc/connection_test`)
    // батчами без склейки: каждая стадия нужна, «последний снапшот» не годится.
    private val connTestClient = AtomicReference<CommandClient?>(null)
    private val connTestSession = AtomicReference<ConnectionTestSession?>(null)
    private val connTestGen = AtomicInteger(0)
    private val connTestEmitter = EventEmitter(mainHandler) { StreamSinks.ccConnectionTestSink }

    fun startConnectionTest(
        link: String,
        packageName: String,
        depth: Int,
        fresh: Boolean,
        userAgent: String = "",
        maxBytes: Int = 0,
        headers: List<List<String>> = emptyList(),
        network: String = "",
    ) {
        stopConnectionTest()
        val gen = connTestGen.incrementAndGet()
        runCatching {
            val client = coreClient(CcPingHandler())
            client.connect()
            connTestClient.getAndSet(client)?.runCatching { disconnect() }
            val request = connectionTestRequest().apply {
                setLink(link)
                // «Any app» — пакет без своих правил, не «неизвестный» трафик.
                setPackageName(ConnTestInbound.packageFor(packageName))
                // Вход как у настоящего трафика: иначе sniff шаблона (по
                // inbound) не даёт домена и доменные правила мимо.
                setInbound(ConnTestInbound.current(BoxApplication.application))
                setAppDNS(true)
                setDepth(depth)
                setFresh(fresh)
                // udp — только DNS и маршрут: пакетов тест не шлёт.
                if (network.isNotEmpty()) setNetwork(network)
                // §769 — ответ теста идёт в блок Response вкладки URL Check.
                userAgentHeaders(userAgent, headers)?.let { setHeaders(it) }
                if (maxBytes > 0) setMaxBytes(maxBytes)
            }
            val session = client.startConnectionTest(request, ConnectionTestCallback(gen))
            connTestSession.getAndSet(session)?.runCatching { stopAndClose { cancel() } }
        }.onFailure {
            Log.w(TAG, "startConnectionTest failed (gen=$gen): ${it.message}")
            connTestEmitter.offer(mapOf("event" to "error", "message" to (it.message ?: "failed")))
        }
    }

    fun stopConnectionTest() {
        connTestGen.incrementAndGet()
        connTestSession.getAndSet(null)?.runCatching { stopAndClose { cancel() } }
        disconnectClient(connTestClient, "stopConnectionTest")
    }

    private fun connTestStageMap(stage: ConnectionTestStage): Map<String, Any> = mapOf(
        "event" to "stage",
        "id" to stage.id,
        "parent" to stage.parent,
        "kind" to stage.kind,
        "subject" to stage.subject,
        "start_ms" to stage.startMs,
        "duration_ms" to stage.durationMs,
        "result" to stage.result,
        "error" to stage.errorMessage,
        "attrs" to connTestAttrs(stage.attrs),
    )

    private fun connTestResultMap(result: ConnectionTestResult): Map<String, Any> {
        val findings = result.findings.map { f ->
            mapOf(
                "code" to f.code,
                "level" to f.level,
                "stages" to f.stages,
                "attrs" to connTestAttrs(f.attrs),
            )
        }
        // §769 — тело и заголовки того же ответа: блок Response вкладки
        // URL Check показывает их вместо своего запроса приложения.
        return mapOf(
            "event" to "result",
            "error" to result.errorMessage,
            "root_cause" to result.rootCause,
            "findings" to findings,
            "http_status" to result.httpStatus,
            "content_type" to result.contentType,
            "body_bytes" to result.body.size,
            "body" to result.body,
            "headers" to httpHeaderPairs(result.headers),
            "headers_truncated" to result.headersTruncated,
            "truncated" to result.truncated,
            "elapsed_ms" to result.elapsedMs,
            "stages_truncated" to result.stagesTruncated,
        )
    }

    /// §779 — тест соединения одним вызовом: ждёт итог (не дольше [timeoutMs]) и
    /// отдаёт `{stages: [...], result: {...}}` или `{error}`. Свой поток, не
    /// поток вкладки URL Check ([startConnectionTest] гасит прежний тест клиента;
    /// ядро держит несколько тестов сразу — SPEC 139 §5.10). Для острова Check у
    /// группы: стадия `group` называет узел, через который прошёл запрос.
    fun connectionTestOnce(
        link: String,
        outboundTag: String,
        userAgent: String,
        maxBytes: Int,
        headers: List<List<String>>,
        timeoutMs: Int,
    ): Map<String, Any> {
        val client = ensureCallClient()
            ?: return mapOf("error" to "command client not connected")
        val done = java.util.concurrent.CountDownLatch(1)
        val stages = java.util.concurrent.ConcurrentLinkedQueue<Map<String, Any>>()
        val out = AtomicReference<Map<String, Any>?>(null)
        val handler = object : ConnectionTestHandler {
            override fun onStage(stage: ConnectionTestStage) {
                runCatching { stages.add(connTestStageMap(stage)) }
            }

            override fun onResult(result: ConnectionTestResult) {
                runCatching { out.compareAndSet(null, connTestResultMap(result)) }
                done.countDown()
            }

            override fun onError(message: String) {
                runCatching {
                    out.compareAndSet(null, mapOf("event" to "error", "message" to message))
                }
                done.countDown()
            }
        }
        val session = runCatching {
            val request = connectionTestRequest().apply {
                setLink(link)
                setOutboundTag(outboundTag)
                setDepth(0) // http: полный обмен, ответ сайта (§769)
                userAgentHeaders(userAgent, headers)?.let { setHeaders(it) }
                if (maxBytes > 0) setMaxBytes(maxBytes)
            }
            client.startConnectionTest(request, handler) ?: error("core returned no session")
        }.getOrElse { return mapOf("error" to (it.message ?: "start connection test failed")) }
        try {
            val ms = if (timeoutMs > 0) timeoutMs.toLong() else 30_000L
            if (!done.await(ms, java.util.concurrent.TimeUnit.MILLISECONDS)) {
                return mapOf("error" to "timeout")
            }
            val r = out.get() ?: return mapOf("error" to "no result")
            if (r["event"] == "error") return mapOf("error" to (r["message"] ?: "failed"))
            return mapOf("stages" to ArrayList(stages), "result" to r)
        } finally {
            session.runCatching { stopAndClose { cancel() } }
        }
    }

    /// Задача 822 — какое правило ядро применит к соединению программы
    /// [packageName] с [target] (ядро SPEC 139 §3.7); соединения нет. Источник
    /// тот же, что у теста соединения: вход и пакет настоящего трафика. DNS
    /// спрашивается, как у программы за TUN: иначе правила по IP не решить.
    /// [protocol] — то, что нашёл бы сниффер; пусто — ядро определяет само.
    fun matchRoute(
        target: String,
        packageName: String,
        network: String,
        protocol: String,
    ): Map<String, Any> {
        val client = ensureCallClient()
            ?: return mapOf("error" to "command client not connected")
        return runCatching {
            val request = matchRouteRequest().apply {
                setTarget(target)
                setPackageName(ConnTestInbound.packageFor(packageName))
                setInbound(ConnTestInbound.current(BoxApplication.application))
                setAppDNS(true)
                if (network.isNotEmpty()) setNetwork(network)
                if (protocol.isNotEmpty()) setProtocol(protocol)
            }
            val r = client.matchRoute(request)
            mapOf(
                "error" to r.errorMessage,
                "rule_index" to r.ruleIndex,
                "rule" to r.rule,
                "action" to r.action,
                "outbound" to r.outbound,
                "chain" to r.chain,
                "rule_set" to r.ruleSet,
                "rule_sets" to r.ruleSets,
                "addresses" to r.addresses,
                "dns_server" to r.dnsServer,
                "dns_rule" to r.dnsRule,
                "dns_error" to r.dnsError,
                "not_evaluated" to r.notEvaluated.map {
                    mapOf("rule_index" to it.ruleIndex, "rule" to it.rule, "reason" to it.reason)
                },
            )
        }.getOrElse {
            mapOf("error" to (it.message ?: "match route failed"))
        }
    }

    private fun connTestAttrs(list: List<ConnectionTestAttr>): List<Map<String, String>> =
        list.map { mapOf("key" to it.key, "value" to it.value) }

    private inner class ConnectionTestCallback(private val gen: Int) : ConnectionTestHandler {
        override fun onStage(stage: ConnectionTestStage) {
            runCatching {
                if (gen != connTestGen.get()) return@runCatching
                connTestEmitter.offer(connTestStageMap(stage))
            }
        }

        override fun onResult(result: ConnectionTestResult) {
            runCatching {
                if (gen != connTestGen.get()) return@runCatching
                connTestEmitter.offer(connTestResultMap(result))
            }
        }

        override fun onError(message: String) {
            runCatching {
                if (gen != connTestGen.get()) return@runCatching
                connTestEmitter.offer(mapOf("event" to "error", "message" to message))
            }
        }
    }

    // ═══════════════════════ Imperative (unary) ═══════════════════════
    // Прямые методы CommandClient. Дёргаются из VpnPlugin через MethodChannel.
    // Все идут через lifecycle-независимый callClient (§209), кроме замеров
    // прогона — те через pingClient, который рвёт `cancelPing`.

    /// §4.6 — per-node delay. ИНВАРИАНТ: `error` — единственный признак провала,
    /// `delay==0 && error==""` = успех 0мс. `timeout` — МИЛЛИСЕКУНДЫ.
    ///
    /// §175 — [massRun] (замер прогона: масс-пинг, повтор автопинга, список
    /// узлов) идёт через ОТДЕЛЬНЫЙ pingClient, чтобы `cancelPing()` оборвал
    /// in-flight тесты. Одиночный замер — через callClient: конец или отмена
    /// прогона его не касаются.
    fun urlTestOutbound(tag: String, link: String, timeoutMs: Int, massRun: Boolean): Map<String, Any> {
        val client = (if (massRun) ensurePingClient() else ensureCallClient())
            ?: return mapOf("delay" to 0, "error" to "command client not connected")
        return runCatching {
            val r = client.urlTestOutbound(tag, link, timeoutMs)
            mapOf("delay" to r.delay, "error" to r.error)
        }.getOrElse { mapOf("delay" to 0, "error" to (it.message ?: "urlTestOutbound failed")) }
    }

    /// §392 — диагностический HTTP GET через узел по тегу (kernel SPEC 058).
    /// Не замер: возвращает ТЕЛО ответа, чтобы показать «что видно через этот
    /// узел» (exit-IP, гео, `warp=`). Активный selector не трогается.
    ///
    /// Variant B наизнанку относительно `urlTestOutbound`: libbox-обёртка сама
    /// мапит прикладную неудачу (`error != ""` в payload) в брошенное
    /// исключение, поэтому провал ловится здесь catch'ем, а не полем ответа.
    /// Не-2xx исключением НЕ является — это результат (403/429 от сервиса —
    /// говорящие данные), приезжает со статусом и телом.
    ///
    /// Идёт через тот же callClient, что и остальные unary RPC (§209):
    /// lifecycle-независим, работает и когда приложение в фоне.
    fun getUrlViaOutbound(
        tag: String,
        link: String,
        timeoutMs: Int,
        maxBytes: Int,
        userAgent: String,
        headers: List<List<String>> = emptyList(),
    ): Map<String, Any> {
        val client = ensureCallClient()
            ?: return mapOf("error" to "command client not connected")
        return runCatching {
            val r = client.getURLViaOutbound(
                tag, link, timeoutMs, maxBytes, userAgentHeaders(userAgent, headers),
            ) ?: error("core returned no result")
            getUrlResultMap(r)
        }.getOrElse {
            mapOf("error" to (it.message ?: "getURLViaOutbound failed"))
        }
    }

    /// §774 — STUN-проверка через исходящий [tag] ("" — по умолчанию) на
    /// callClient; блокирует до итога или таймаута ([StunTestBridge]).
    fun stunTest(server: String, tag: String, timeoutMs: Int): Map<String, Any> {
        val client = ensureCallClient()
            ?: return mapOf("error" to "command client not connected")
        return StunTestBridge.run(client, server, tag, timeoutMs)
    }

    /// §778 — тест качества сети через исходящий [tag] на callClient;
    /// блокирует до итога или бюджета ([NetworkQualityBridge]).
    fun networkQualityTest(configUrl: String, tag: String, maxRuntimeSeconds: Int): Map<String, Any> {
        val client = ensureCallClient()
            ?: return mapOf("error" to "command client not connected")
        return NetworkQualityBridge.run(client, configUrl, tag, maxRuntimeSeconds)
    }

    /// §308 — групповой URLTest: ядро force-тестит ВСЕХ членов группы её
    /// конфиг-URL'ом и делает переселект на живой узел (+interrupt).
    /// Fire-and-forget в ядре (`go CheckOutbounds`): RPC возвращается сразу,
    /// без результатов — новый selected приедет groups-стримом, делеи членов
    /// лягут в history. true = команда принята ядром.
    fun urlTestGroup(tag: String): Boolean {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "urlTestGroup: no command client (paused/down)")
            return false
        }
        return runCatching { client.urlTest(tag); true }
            .getOrElse { Log.w(TAG, "urlTestGroup failed: ${it.message}"); false }
    }

    /// §175 — поднять pingClient лениво, под замеры прогона и только под них.
    /// Дисконнект — в `cancelPing` / `resyncForReopen` / `shutdownAll`.
    private fun ensurePingClient(): CommandClient? = ensureUnaryClient(pingClient)

    /// §209 — поднять callClient лениво. Голый `CcPingHandler`: подписок нет,
    /// только unary RPC. `pauseStatus`/`pauseScreen` (фон, §164) его НЕ трогают,
    /// поэтому ВСЕ unary RPC, кроме замеров прогона, идут через него — работают и
    /// когда приложение в фоне. Дисконнект только в `resyncForReopen` /
    /// `shutdownAll`; `cancelPing` его не касается (§786).
    private fun ensureCallClient(): CommandClient? = ensureUnaryClient(callClient)

    /// §175 — отмена масс-пинга: disconnect pingClient → ядро отменяет per-call
    /// ctx уже-ушедших в dial тестов (SPEC 015 §3.6, rc.5), in-flight рвутся, не
    /// дожидаясь TCPTimeout. Остальные клиенты целы: и стримы, и callClient.
    /// Следующий замер прогона поднимет свежий pingClient (ensurePingClient).
    fun cancelPing() = detachAndDisconnect(pingClient, "cancelPing")

    /// Снять клиента с [ref] сразу, в потоке вызова, а разорвать — в своём.
    /// Вызовы окна приходят по порядку, поэтому начатое после отмены (новый
    /// прогон) получит уже нового клиента, а не тот, что закрывается.
    /// §732 — разрыв (вызов в ядро) не на главном потоке и мимо полосы: отмена
    /// не должна ждать connect(), занявший полосу.
    private fun detachAndDisconnect(ref: AtomicReference<CommandClient?>, reason: String) {
        val client = ref.getAndSet(null) ?: return
        Thread({ disconnectClient(AtomicReference(client), reason) }, "lxbox-cc-cancel")
            .apply { isDaemon = true }
            .start()
    }

    /// §4.7 — снапшот route+DNS правил со счётчиками срабатываний (вкладка
    /// Rules, ядро SPEC 167).
    /// §209 — через ensureCallClient (lifecycle-независим). `null` = клиент
    /// недоступен, `[]` = правил нет.
    fun getRules(): List<Map<String, Any>>? {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "getRules: no command client (paused/down)")
            return null
        }
        return runCatching {
            client.getRules().map { r ->
                mapOf(
                    "type" to r.type,
                    "payload" to r.payload,
                    "action" to r.action,
                    "isDNS" to r.isDNS,
                    // Ядро SPEC 167: позиция в своём списке конфига и счёт
                    // с последнего старта ядра; в конце списка — запись final.
                    "index" to r.index,
                    "matchCount" to r.matchCount,
                    "upload" to r.upload,
                    "download" to r.download,
                )
            }
        }.getOrElse {
            Log.w(TAG, "getRules RPC failed: ${it.message}")
            null
        }
    }

    /// §122/SPEC015 — unary pull-снапшот групп (разбор и контракт null/[] —
    /// `getGroupsVia`).
    ///
    /// §209 — через `ensureCallClient()`: callClient lifecycle-независим (не
    /// паркуется в фоне §164) → pull работает и в фоне.
    fun getGroups(): List<Map<String, Any>>? = getGroupsVia(ensureCallClient())

    /// §795 — одна группа полностью (`getGroupVia`), тот же callClient.
    fun getGroup(tag: String): Map<String, Any>? = getGroupVia(ensureCallClient(), tag)

    /// Задача 811 — свежий снимок групп в поток окна после выбора, сделанного
    /// не окном (служба отдала ядру выбор, сделанный без VPN): ядро о
    /// `selectOutbound` кадра групп не шлёт. Окно не подписано — ничего.
    fun pushGroupsSnapshot() {
        if (StreamSinks.ccGroupsSink == null) return
        val list = getGroups() ?: return
        groupsEmitter.offer(list)
    }

    /// §535 (ядро SPEC 097) — unary pull плоского списка outbound'ов и
    /// endpoint'ов. Единственный путь, по которому доезжают `endpointState` и
    /// `idleSinceSeconds`: ядро заполняет их ТОЛЬКО в ответе `GetOutbounds`.
    /// Ни дерево групп (`getGroups`/`writeGroups` — конвертер ядра эти поля не
    /// копирует), ни поток `SubscribeOutbounds` (его список ядро собирает
    /// апстримным кодом) их не несут, поэтому `serializeGroup` трогать нечего.
    ///
    /// §209 — через `ensureCallClient()`: callClient lifecycle-независим, так
    /// что состояние узлов читается и из фона. КОНТРАКТ тот же, что у
    /// `getGroups`: `null` = не смогли прочитать (клиент/RPC), `[]` = список
    /// пуст. `endpointState` пуст у всего, кроме WG/AWG-endpoint'ов — это не
    /// ошибка, а «состояние неизвестно», и UI такой узел не подсвечивает.
    fun getOutbounds(): List<Map<String, Any>>? {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "getOutbounds: no command client (paused/down)")
            return null
        }
        return runCatching {
            client.getOutbounds().map { item ->
                mapOf(
                    "tag" to item.tag,
                    "type" to item.type,
                    "urlTestDelay" to item.urlTestDelay,
                    "urlTestTime" to item.urlTestTime,
                    "endpointState" to item.endpointState,
                    "idleSinceSeconds" to item.idleSinceSeconds,
                )
            }
        }.getOrElse {
            // не-STARTED / транспорт — не ошибка приложения, просто нет данных.
            Log.d(TAG, "getOutbounds unavailable: ${it.message}")
            null
        }
    }

    /// §208 (SPEC 019 V2) — unary snapshot пула round_robin-группы. Возвращает
    /// слоты `[{slot, tag, delay}]`. Не-round_robin группа (selector/least_test/
    /// urltest без balancer) → ПУСТОЙ список (не ошибка). `delay` мс, `0`=мёртвая
    /// /не измерена (живая всегда ≥1, ядро клампит).
    ///
    /// §209 — идёт через `ensureCallClient()` (НЕ anyClient): callClient
    /// lifecycle-независим (не паркуется в фоне §164), значит /pool и UI-попап
    /// работают и когда приложение в фоне. КОНТРАКТ: `null` = клиент недоступен
    /// (туннель down / RPC-фейл), `[]` = пул пуст (группа не round_robin / нет
    /// данных). Caller различает «недоступно» от «пусто».
    /// §312 (kernel SPEC 035) — unary снапшот состояния DNS-групп (тип
    /// сервера `group`, SPEC 033): по группе mode/current + члены с
    /// clean/liveErrors/возрастом ошибки/liveWins/current/lastRtt.
    /// null = недоступен (down/paused/не-STARTED/ядро без метода);
    /// [] = групп в конфиге нет. Через незасыпающий callClient (§209).
    fun getDnsGroups(): List<Map<String, Any>>? {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "getDnsGroups: no command client (paused/down)")
            return null
        }
        return runCatching {
            client.getDNSGroups().map { g ->
                mapOf(
                    "tag" to g.tag,
                    "mode" to g.mode,
                    "current" to g.current,
                    "members" to g.members.map { m ->
                        mapOf(
                            "tag" to m.tag,
                            "serverType" to m.serverType,
                            "clean" to m.clean,
                            "liveErrors" to m.liveErrors,
                            "lastErrorAgeMs" to m.lastErrorAgeMs,
                            "liveWins" to m.liveWins,
                            "current" to m.current,
                            "lastRttMs" to m.lastRTTMs,
                        )
                    },
                )
            }
        }.getOrElse {
            // не-STARTED / Unimplemented — НЕ ошибка приложения.
            Log.d(TAG, "getDnsGroups unavailable: ${it.message}")
            null
        }
    }

    /// §311 (kernel SPEC 036) — unary снапшот конфига РАБОТАЮЩЕГО ядра:
    /// канонический re-marshal запущенных options, захвачен ядром один раз на
    /// старте. null = недоступен: клиент down/paused, ядро не-STARTED
    /// (FailedPrecondition), attached-путь (Unavailable), сборка без
    /// with_lx_command (Unimplemented), ядро < lx.16-rc.3 (нет метода).
    /// Через незасыпающий callClient (§209) — отдаёт и в фоне.
    ///
    /// kernel SPEC 038: метод возвращает `RunningConfig` с геттером
    /// `content()`, а НЕ голый `String`. Голая строка на android/arm64
    /// убивала процесс ядра на каждом вызове (`bulkBarrierPreWrite:
    /// unaligned arguments` — gomobile кладёт строку в packed-фрейм, тот
    /// теряет 8-выравнивание, write-barrier делает throw). Это был не
    /// теоретический риск: так падало ядро 26.07 (см. §316). Требует
    /// ядро ≥ lx.17-rc.1.
    fun getRunningConfig(): String? {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "getRunningConfig: no command client (paused/down)")
            return null
        }
        return runCatching {
            client.getRunningConfig()?.content()?.takeIf { it.isNotEmpty() }
        }.getOrElse {
            // не-STARTED / старое ядро — НЕ ошибка приложения.
            Log.d(TAG, "getRunningConfig unavailable: ${it.message}")
            null
        }
    }

    /// §761 — конфиг после перезаписи ядра (`GetEffectiveConfig`, ядро
    /// v1.14.4-lx.37-rc.2, SPEC 165): хопы цепочек, перехваченный detour,
    /// выровненный MTU. Тот же `RunningConfig` с `content()`, что у
    /// [getRunningConfig]; null = недоступен.
    fun getEffectiveConfig(): String? {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "getEffectiveConfig: no command client (paused/down)")
            return null
        }
        return runCatching {
            client.getEffectiveConfig()?.content()?.takeIf { it.isNotEmpty() }
        }.getOrElse {
            Log.d(TAG, "getEffectiveConfig unavailable: ${it.message}")
            null
        }
    }

    /// §761 — один узел, группа, endpoint или хоп цепочки JSON-объектом
    /// `{tag, original, effective, changes}` (`GetOutboundConfig(tag)`, SPEC 165
    /// §2.2). null = недоступен или тег неизвестен (NotFound).
    fun getOutboundConfig(tag: String): String? {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "getOutboundConfig: no command client (paused/down)")
            return null
        }
        return runCatching {
            client.getOutboundConfig(tag)?.content()?.takeIf { it.isNotEmpty() }
        }.getOrElse {
            Log.d(TAG, "getOutboundConfig($tag) unavailable: ${it.message}")
            null
        }
    }

    /// §759 — пул вместе с состоянием самовосстановления группы (ядро SPEC 138,
    /// `GetPoolState`): у слота карантин и счётчики, у группы сдвинутые ключи,
    /// «проблемы в адресе» и заморозка. Вне round_robin всё нулевое. Dart
    /// (`CcPoolState.fromWire`) принимает и прежний список слотов.
    fun getPool(tag: String): Map<String, Any>? {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "getPool: no command client (paused/down)")
            return null
        }
        return runCatching {
            val state = client.getPoolState(tag)
            val slots = state.slots.map { s ->
                mapOf(
                    "slot" to s.slot,
                    "tag" to s.tag,
                    "delay" to s.delay,
                    "quarantined" to s.quarantined,
                    "connections" to s.connections,
                    "confirmedFailures" to s.confirmedFailures,
                )
            }
            mapOf(
                "slots" to slots,
                "shiftedKeys" to state.shiftedKeys,
                "markedKeys" to state.markedKeys,
                "frozen" to state.frozen,
                "frozenSeconds" to state.frozenSeconds,
            )
        }.getOrElse {
            Log.w(TAG, "getPool RPC failed: ${it.message}")
            null
        }
    }

    // §209 — действия через ensureCallClient (lifecycle-независим). Команда
    // применяется в ЯДРЕ (оно одно) → подписки screen/profiler-клиентов увидят
    // результат через свои стримы. anyClient давал тихий `true` при null-клиенте
    // (`?.` пропускал вызов, но `; true` срабатывал) — теперь честный false + лог.
    fun selectOutbound(group: String, tag: String): Boolean {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "selectOutbound: no command client (paused/down)")
            return false
        }
        return runCatching { client.selectOutbound(group, tag); true }
            .getOrElse { Log.w(TAG, "selectOutbound failed: ${it.message}"); false }
    }

    /// §557 (ядро SPEC 106) — вкл/выкл WG/AWG-endpoint'а на лету. No-throw:
    /// успех → `{"state": <endpointState после вызова>}`, отказ →
    /// `{"error": <код>, "message": <текст ядра>}`. Код берётся из gRPC-статуса
    /// в тексте ошибки gomobile (`… rpc error: code = NotFound desc = …`):
    /// `not_found` / `invalid_argument` / `failed_precondition` / `unavailable`,
    /// всё прочее (нет клиента, транспорт, старое ядро) — `error`.
    fun setEndpointEnabled(tag: String, enabled: Boolean): Map<String, String> {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "setEndpointEnabled: no command client (paused/down)")
            return mapOf("error" to "error", "message" to "no command client")
        }
        return runCatching {
            val r = client.setEndpointEnabled(tag, enabled)
            mapOf("state" to (r?.state ?: ""))
        }.getOrElse {
            val msg = it.message ?: it.toString()
            Log.w(TAG, "setEndpointEnabled($tag, $enabled) failed: $msg")
            mapOf("error" to endpointToggleErrorCode(msg), "message" to msg)
        }
    }

    // ═══════════════════════ §762 impair ═══════════════════════
    // Тестовый outbound `impair` (ядро SPEC 164, libbox с rc3): управление
    // линией на лету для Debug API. Блокирующий gRPC — звать с
    // `Dispatchers.IO`. Ответ в три состояния: `null` — клиента нет (туннель не
    // поднят / пауза); `{"content": <JSON статуса>}`; `{"error": <код>,
    // "message": <текст ядра>}` — коды как у [setEndpointEnabled] плюс
    // `unimplemented` (ядро без команд). Тела записей в лог не пишутся.

    fun getImpairStatus(tag: String): Map<String, String>? =
        impairCall("getImpairStatus", tag) { it.getImpairStatus(tag) }

    fun setImpair(tag: String, entry: String): Map<String, String>? =
        impairCall("setImpair", tag) { it.setImpair(tag, entry) }

    fun scheduleImpair(tag: String, entries: String, start: String, repeat: String): Map<String, String>? =
        impairCall("scheduleImpair", tag) { it.scheduleImpair(tag, entries, start, repeat) }

    private inline fun impairCall(
        name: String,
        tag: String,
        call: (CommandClient) -> ImpairStatus?,
    ): Map<String, String>? {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "$name: no command client (paused/down)")
            return null
        }
        return runCatching { mapOf("content" to (call(client)?.content ?: "")) }
            .getOrElse {
                val msg = it.message ?: it.toString()
                Log.w(TAG, "$name($tag) failed: $msg")
                val code = if (it is LinkageError ||
                    Regex("""code = Unimplemented""").containsMatchIn(msg)) {
                    "unimplemented"
                } else {
                    endpointToggleErrorCode(msg)
                }
                mapOf("error" to code, "message" to msg)
            }
    }

    private fun endpointToggleErrorCode(message: String): String =
        when (Regex("""code = (\w+)""").find(message)?.groupValues?.get(1)) {
            "NotFound" -> "not_found"
            "InvalidArgument" -> "invalid_argument"
            "FailedPrecondition" -> "failed_precondition"
            "Unavailable" -> "unavailable"
            else -> "error"
        }

    /// §613 — коды как у [endpointToggleErrorCode] плюс `unimplemented`.
    private fun wgStatusErrorCode(message: String): String =
        if (Regex("""code = Unimplemented\b""").containsMatchIn(message)) "unimplemented"
        else endpointToggleErrorCode(message)

    /// §613 (ядро SPEC 114, lx.12) — статус WG/AWG-endpoint'а и его пиров по
    /// тегу. Только чтение: спящий узел не будится. No-throw: успех →
    /// `{"endpoint_state", "idle_since_seconds", "peers": [...]}`, отказ →
    /// `{"error": <код>, "message": <текст>}` с кодами как у
    /// [setEndpointEnabled] плюс `unimplemented` (ядро без `with_lx_command`
    /// или старше lx.12).
    /// `last_handshake_unix` — Unix-секунды, 0 = хендшейка не было.
    fun getWireGuardStatus(tag: String): Map<String, Any> {
        val client = ensureCallClient() ?: return mapOf(
            "error" to "error", "message" to "no command client")
        return runCatching {
            val st = client.getWireGuardStatus(tag)
            val peers = st.peers.map { p ->
                mapOf(
                    "public_key" to p.publicKey,
                    "endpoint" to p.endpoint,
                    "last_handshake_unix" to p.lastHandshakeUnix,
                    "rx_bytes" to p.rxBytes,
                    "tx_bytes" to p.txBytes,
                    "session_rx_bytes" to p.sessionRxBytes,
                    "session_tx_bytes" to p.sessionTxBytes,
                )
            }
            mapOf(
                "endpoint_state" to st.endpointState,
                "idle_since_seconds" to st.idleSinceSeconds,
                "peers" to peers,
            )
        }.getOrElse {
            val msg = it.message ?: it.toString()
            val code = wgStatusErrorCode(msg)
            Log.w(TAG, "getWireGuardStatus failed: $code")
            mapOf("error" to code, "message" to msg)
        }
    }

    /// Ядро SPEC 203 (v1.15.0-lx.1-rc.10) — состояние туннеля `masque-client`
    /// по тегу. Только чтение: туннель не открывается и не будится. No-throw,
    /// отказ — как у [getWireGuardStatus]. `*_unix` — Unix-секунды, 0 = не было.
    fun getMasqueStatus(tag: String): Map<String, Any> {
        val client = ensureCallClient() ?: return mapOf(
            "error" to "error", "message" to "no command client")
        return runCatching {
            val st = client.getMasqueStatus(tag)
            mapOf<String, Any>(
                "state" to st.state,
                "transport" to st.transport,
                "connected_since_unix" to st.connectedSinceUnix,
                "last_error" to st.lastError,
                "last_error_unix" to st.lastErrorUnix,
                "http3_error" to st.http3Error,
                "http3_error_unix" to st.http3ErrorUnix,
                "handshake_detour" to st.handshakeDetour,
                "handshake_detour_udp" to st.handshakeDetourUDP,
                "handshake_detour_tunnel" to st.handshakeDetourTunnel,
                "handshake_detour_moved" to st.handshakeDetourMoved,
                "handshake_detour_failure" to st.handshakeDetourFailure,
                "handshake_detour_stage" to st.handshakeDetourStage,
            )
        }.getOrElse {
            val msg = it.message ?: it.toString()
            val code = wgStatusErrorCode(msg)
            Log.w(TAG, "getMasqueStatus failed: $code")
            mapOf("error" to code, "message" to msg)
        }
    }

    /// §263 (ядро SPEC 172, lx.45) — сбросить DNS-кэш работающего ядра: кэш
    /// ответов в памяти и в cache-файле, кэш платформы, обратное отображение.
    /// FakeIP не трогается, туннель не перезапускается. No-throw: успех →
    /// пустая карта, отказ → `{"error": <код>, "message": <текст ядра>}` с
    /// кодами как у [setEndpointEnabled] плюс `unimplemented` (ядро без
    /// `with_lx_command` или старше lx.45).
    fun clearDnsCache(): Map<String, String> {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "clearDnsCache: no command client (paused/down)")
            return mapOf("error" to "not_running", "message" to "no command client")
        }
        return runCatching {
            client.clearDNSCache()
            Log.i(TAG, "[dns] clearDNSCache ok")
            emptyMap<String, String>()
        }.getOrElse {
            val msg = it.message ?: it.toString()
            val code = if (it is LinkageError) "unimplemented" else wgStatusErrorCode(msg)
            Log.w(TAG, "clearDnsCache failed: $code ($msg)")
            mapOf("error" to code, "message" to msg)
        }
    }

    fun closeConnection(id: String): Boolean {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "closeConnection: no command client (paused/down)")
            return false
        }
        return runCatching { client.closeConnection(id); true }
            .getOrElse { Log.w(TAG, "closeConnection failed: ${it.message}"); false }
    }

    fun closeConnections(): Boolean {
        val client = ensureCallClient() ?: run {
            Log.w(TAG, "closeConnections: no command client (paused/down)")
            return false
        }
        return runCatching { client.closeConnections(); true }
            .getOrElse { Log.w(TAG, "closeConnections failed: ${it.message}"); false }
    }

    // ═══════════════════════ Native Connections accumulators ═══════════════════════
    // §3.2 — connections приходят ДЕЛЬТАМИ (writeConnectionEvents), не снапшотом.
    // Аккумулятор держится в Kotlin, эмитит в Dart полный снапшот.
    //
    // §170 — ОТДЕЛЬНЫЙ Connections на КАЖДЫЙ клиент (screen / profiler). Раньше
    // был ОДИН общий → screenClient и profilerClient (оба на CommandConnections)
    // дёргали `applyEvents`/`filterState`/`iterator` одного `Connections` из ДВУХ
    // независимых gRPC-горутин ядра → ядро падало `fatal error: concurrent map
    // iteration and map write` (libbox command_types.go:170, ApplyEvents по
    // connectionMap без мьютекса) → SIGABRT, весь процесс. Два аккумулятора =
    // две независимые map = горутины не пересекаются, гонки нет. Поток
    // ccConnectionsSink у них общий; чей снимок в него уходит — [ConnectionsFeed].
    private val screenAccumulator = AtomicReference<Connections?>(null)
    private val profilerAccumulator = AtomicReference<Connections?>(null)

    private fun ensureAccumulator(ref: AtomicReference<Connections?>) {
        if (ref.get() == null) {
            runCatching { ref.compareAndSet(null, newConnections()) }
                .onFailure { Log.w(TAG, "ensureAccumulator failed: ${it.message}") }
        }
    }

    // ═══════════════════════ Handlers ═══════════════════════
    // База — `CcBaseHandler` (no-op, все колбэки fail-safe); конкретные клиенты
    // переопределяют только нужные write*.

    /// statusClient — только writeStatus + реконнект на disconnected.
    private inner class StatusHandler(gen: Int) : CcBaseHandler(gen) {
        override fun disconnected(message: String) {
            runCatching {
                Log.d(TAG, "status disconnected gen=$gen: $message")
                if (gen == statusGen.get() && tunnelAlive) {
                    // §732 — та же растущая пауза: обрыв сразу после подключения
                    // (сервер принял и закрыл) не крутит реконнект вплотную.
                    scheduleReconnect(statusBackoff.next()) { if (tunnelAlive) connectStatus() }
                }
            }
        }

        override fun writeStatus(message: StatusMessage) {
            runCatching {
                if (gen != statusGen.get()) return  // устаревшее поколение
                if (StreamSinks.ccStatusSink == null) return
                val snap = HashMap<String, Any>(10)
                snap["uplink"] = message.uplink
                snap["downlink"] = message.downlink
                snap["uplinkTotal"] = message.uplinkTotal
                snap["downlinkTotal"] = message.downlinkTotal
                snap["memory"] = message.memory
                // §705 (ядро lx.29, SPEC 148): память Go-рантайма ядра — то, с чем
                // сравнивается порог Memory limit. `memory` остаётся RSS процесса.
                snap["memoryRuntime"] = message.memoryRuntime
                snap["goroutines"] = message.goroutines
                snap["connectionsIn"] = message.connectionsIn
                snap["connectionsOut"] = message.connectionsOut
                statusEmitter.offer(snap)
            }.onFailure { Log.w(TAG, "writeStatus failed: ${it.message}") }
        }
    }

    /// screenClient — outbounds (плоский node-list) + groups (дерево) + connections.
    private inner class ScreenHandler(gen: Int) : CcBaseHandler(gen) {
        override fun writeOutbounds(outbounds: List<OutboundGroupItem>) {
            runCatching {
                if (gen != screenGen.get()) return
                if (StreamSinks.ccOutboundsSink == null) return
                outboundsEmitter.offer(outbounds.map { item ->
                    mapOf(
                        "tag" to item.tag,
                        "type" to item.type,
                        "urlTestDelay" to item.urlTestDelay,
                        "urlTestTime" to item.urlTestTime,
                    )
                })
            }.onFailure { Log.w(TAG, "writeOutbounds failed: ${it.message}") }
        }

        override fun writeGroups(groups: List<OutboundGroup>) {
            runCatching {
                if (gen != screenGen.get()) return
                if (StreamSinks.ccGroupsSink == null) return
                groupsEmitter.offer(groups.map(::serializeGroup))
            }.onFailure { Log.w(TAG, "writeGroups failed: ${it.message}") }
        }

        override fun writeConnectionEvents(events: ConnectionEvents?) {
            applyConnectionEvents(events, screenGen, gen, screenAccumulator) { connectionsFeed.fromScreen(it) }
        }
    }

    /// profilerClient — только connections (для §048 per-app live).
    /// §261 — profilerClient слушает connections И DNS через мультиплекс
    /// (оба — команды в options). writeConnectionEvents — дельты соединений;
    /// writeDNSQuery — per-event DNS-резолв (SPEC 018 v2), тело 1:1 из бывшего
    /// DnsHandler.onQuery. JNI-no-throw (§050/§151): body в runCatching.
    private inner class ProfilerHandler(gen: Int) : CcBaseHandler(gen) {
        override fun writeConnectionEvents(events: ConnectionEvents?) {
            applyConnectionEvents(events, profilerGen, gen, profilerAccumulator) { connectionsFeed.fromProfiler(gen, it) }
        }

        override fun disconnected(message: String) {
            super.disconnected(message)
            runCatching { connectionsFeed.profilerLost(gen) }
            // §816 — DNS теперь отдаёт клиент вкладки Conns, если он поднят.
            if (gen == profilerGen.get()) profilerDnsActive = false
        }

        override fun writeDNSQuery(query: DnsQuery) = emitDnsQuery(query)
    }

    /// §816 — DNS для вкладки Conns.
    private inner class ScreenDnsHandler(gen: Int) : CcBaseHandler(gen) {
        override fun writeDNSQuery(query: DnsQuery) {
            runCatching {
                if (gen != screenDnsGen.get() || profilerDnsActive) return
                emitDnsQuery(query)
            }
        }
    }

    /// DNS-событие ядра → Dart. Не бросает (JNI-no-throw).
    private fun emitDnsQuery(query: DnsQuery) {
        runCatching {
            if (StreamSinks.ccDnsQueriesSink == null) return
            // §180 — атрибуция к приложению ИЗ ЯДРА (не connId-сшивка).
            val process = query.processInfo.takeIf { query.hasProcessInfo }
            // §180 — rcode КАК ЕСТЬ (Q1): signed int. -1 = «нет ответа»
            // (timeout), физически ≠ 65535. НЕ конвертим — Dart мапит
            // rcode==-1 ДО toUInt.
            dnsQueriesEmitter.offer(mapOf(
                "domain" to query.domain,
                "queryType" to query.queryType,
                "rcode" to query.rcode,
                "ttl" to query.ttl,
                "source" to query.source,
                "failed" to query.failed,
                "error" to query.error,
                "packageName" to packageOf(process),
                "processPath" to (process?.processPath ?: ""),
                // rc.10 — DNS-сервер + тип (какой сервер резолвил, на всех
                // путях вкл. провалы).
                "dnsServer" to query.dnsServer,
                "dnsServerType" to query.dnsServerType,
                // rc.10 — канал DNS-сервера, селектор развёрнут в активный
                // узел. Пусто на cached. Шлём списком (Dart соберёт outboundChain).
                "outbound" to query.outbound.filter { it.isNotEmpty() },
                // §180 — answers[] (Q3): ВЕСЬ response.Answer (CNAME-hops +
                // A/AAAA), включён через dnsIncludeAnswers.
                "answers" to query.answers.map { a ->
                    mapOf("name" to a.name, "type" to a.type, "rdata" to a.rData, "ttl" to a.ttl)
                },
                // §315 (kernel SPEC 035) — трасса DNS-группы: через какую
                // группу шёл запрос, хронология проб (кто опрошен, исход, RTT),
                // был ли веер и режим выживания. Пусто/false на не-групповых путях.
                "groupPath" to query.groupPath.filter { it.isNotEmpty() },
                "attempts" to query.attempts.map { a ->
                    mapOf(
                        "server" to a.server,
                        "serverType" to a.serverType,
                        "outcome" to a.outcome,
                        "rttMs" to a.rttMs,
                    )
                },
                "fanned" to query.fanned,
                "survival" to query.survival,
            ))
        }.onFailure { Log.w(TAG, "writeDNSQuery failed: ${it.message}") }
    }

    /// §3.2 — применить дельты к аккумулятору, эмитить снапшот. getReset()=replace.
    ///
    /// КРИТИЧНО (§122): `ConnectionEvents` — это ДЕЛЬТА между вызовами. Аккумулятор
    /// ОБЯЗАН применять КАЖДОЕ событие по порядку, иначе рассинхрон навсегда.
    /// Раньше тут стоял ранний `if (ccConnectionsSink == null) return` — он
    /// отбрасывал дельты, пока никто в Dart не слушал `connections` (главный
    /// экран слушает только status+groups, НЕ connections). Симптом: главный
    /// видит N соединений (из status), а Stats при открытии — 0/мало, потому что
    /// все «created»-дельты до подписки были потеряны и аккумулятор пуст.
    /// Фикс: накапливать ВСЕГДА (пока screenClient жив), эмитить — только если
    /// есть Dart-подписчик (sink). Тогда Stats при подписке получит ПОЛНЫЙ снапшот.
    private fun applyConnectionEvents(
        events: ConnectionEvents?,
        genRef: AtomicInteger,
        gen: Int,
        accRef: AtomicReference<Connections?>,
        feed: (() -> Any?) -> Unit,
    ) {
        runCatching {
            if (gen != genRef.get()) return
            if (events == null) return
            val acc = accRef.get() ?: run { ensureAccumulator(accRef); accRef.get() } ?: return
            // applyEvents учитывает getReset() внутри (replace при reset). ВСЕГДА —
            // даже без Dart-подписчика, иначе пропуск дельты ломает аккумулятор.
            synchronized(acc) { acc.applyEvents(events) }
            // §176 — снимок берёт ВСЕ состояния ([serializeConnections]): отдаём ВСЁ, что знает ядро — живые И
            // закрытые (closedAt>0). Раньше Active резал closed-фазу ДО эмита →
            // коротко-живущий conn (open+close в одном applyEvents-батче)
            // отфильтровывался как ClosedAt!=0 → Dart его вообще не видел (ни
            // open, ни close) → профайлер терял короткие соединения.
            // Политику показа теперь владеет КАЖДЫЙ Dart-потребитель:
            //   profiler — берёт всё (closed = tcpClose-событие);
            //   ConnectionsView — closedAt>0 напрямую (было: seenIds-diff);
            //   Stats — фильтрует closedAt==0 (срез активных).
            // Памяти не растит: ядро эвиктит closed через closedConnectionMaxAge
            // (5 мин, evictClosedConnections внутри ApplyEvents). §170-риск не
            // растёт — TTL ограничивает map ядра, не наш acc.
            // Эмиссия в Dart — только если кто-то слушает. Накопление выше уже
            // случилось; §193 — re-emit при подписке отдаёт накопленное новому
            // подписчику (см. reEmitScreenConnections), закрывая потерю стартового
            // reset-снапшота (connections — single-shot, pull в ядре нет).
            if (StreamSinks.ccConnectionsSink == null) return
            feed { serializeConnections(acc) }
        }.onFailure { Log.w(TAG, "applyConnectionEvents failed: ${it.message}") }
    }

    /// §193 — сериализация аккумулятора Connections в список Map для Dart. Единый
    /// код для applyConnectionEvents (дельты) и reEmitScreenConnections (подписка).
    private fun serializeConnections(acc: Connections): List<Map<String, Any>> {
        // Ядро 1.15: у `Connections` больше нет своей блокировки, а снимок берут
        // и поток событий, и повтор новому подписчику ([reEmitScreenConnections]).
        // Без замка — `concurrent map iteration and map write`, падение процесса.
        val page = synchronized(acc) {
            acc.query(ConnectionStateAll.toInt(), ConnectionSortByDate.toInt(), "", 0)
        }
        return page.items.map { c ->
            // §122 — app-attribution: package для иконки + processPath.
            val process = c.processInfo.takeIf { c.hasProcessInfo }
            // uplink/downlink = НАКОПЛЕННЫЙ итог (Total), не дельта за тик.
            mapOf(
                "id" to c.id,
                "network" to c.network,
                "domain" to c.domain,
                "destination" to c.destination,
                // §661 — вход и источник: при эндпоинтах/прокси мы шлюз,
                // соединение может прийти не из tun-in и не с адреса устройства.
                "source" to c.source,
                "inbound" to c.inbound,
                "inboundType" to c.inboundType,
                "rule" to c.rule,
                "uplink" to c.uplinkTotal,
                "downlink" to c.downlinkTotal,
                "uplinkDelta" to c.uplink,
                "downlinkDelta" to c.downlink,
                "outbound" to c.outbound,
                "outboundType" to c.outboundType,
                "protocol" to c.protocol,
                // §174 — outbound-цепочка (Clash `chains`): selector→urltest→node.
                "chains" to c.chain,
                // §178 — detour-хвост (ядро SPEC 017): chain=роутинг, detour=транспорт
                // (node→WARP). Полный физ.путь = chain[0] ⊕ detour.
                "detours" to c.detour,
                "packageName" to packageOf(process),
                "processPath" to (process?.processPath ?: ""),
                "createdAt" to c.createdAt,
                "closedAt" to c.closedAt,
            )
        }
    }

    private fun packageOf(process: ProcessInfo?): String =
        process?.packageNames?.firstOrNull() ?: ""

    /// §193 — переэмитить накопленный снимок новому connections-подписчику.
    /// Зовётся из VpnPlugin.onListen (connections-канал) при появлении sink.
    /// Закрывает корень: connections — single-shot reset-снапшот от ядра (pull
    /// в libbox нет), и при повторном открытии Stats screenClient НЕ
    /// пересоздаётся (refcount>0) → нового reset нет. Накопленный acc жив —
    /// отдаём его сразу. Идемпотентно: пустой/null acc → пустой list, безопасно.
    fun reEmitScreenConnections() {
        runCatching {
            connectionsFeed.repeat(
                profiler = { profilerAccumulator.get()?.let(::serializeConnections) },
                screen = { screenAccumulator.get()?.let(::serializeConnections) },
            )
        }.onFailure { Log.w(TAG, "reEmitScreenConnections failed: ${it.message}") }
    }

    // ═══════════════════════ Emitters (по образцу core-log drainer) ═══════════════════════

    private val statusEmitter = SnapshotEmitter(mainHandler) { StreamSinks.ccStatusSink }
    private val outboundsEmitter = SnapshotEmitter(mainHandler) { StreamSinks.ccOutboundsSink }
    private val groupsEmitter = SnapshotEmitter(mainHandler) { StreamSinks.ccGroupsSink }
    private val connectionsEmitter = SnapshotEmitter(mainHandler) { StreamSinks.ccConnectionsSink }
    private val connectionsFeed = ConnectionsFeed { connectionsEmitter.offer(it) }
    // §180 — DNS: событийный (НЕ coalesce), батч-доставка.
    private val dnsQueriesEmitter = EventEmitter(mainHandler) { StreamSinks.ccDnsQueriesSink }
    // §579 — состояние узлов Tailscale: снапшот, coalesce.
    private val tailscaleEmitter = SnapshotEmitter(mainHandler) { StreamSinks.ccTailscaleSink }
}

/// §659 — заголовки диагностического GET (kernel SPEC 058): только User-Agent
/// приложения. Пустая строка → null — легальный вызов «без заголовков» (в
/// gomobile нет ни overload'ов, ни variadic; см. SPEC 058 §2.3), ядро тогда
/// шлёт `Go-http-client`.
internal fun userAgentHeaders(userAgent: String, extra: List<List<String>> = emptyList()): HTTPHeaders? =
    if (userAgent.isBlank() && extra.isEmpty()) null
    else newHTTPHeaders()?.apply {
        if (userAgent.isNotBlank()) add("User-Agent", userAgent)
        // §774 — заголовки готовой записи URL check (`headers` ассета), по имени.
        for (h in extra) if (h.size == 2 && h[0].isNotBlank()) add(h[0], h[1])
    }

/// §774 — пары `[name, value]` из аргумента вызова окна.
internal fun headerPairsArg(v: Any?): List<List<String>> =
    (v as? List<*>)?.mapNotNull { p ->
        val l = (p as? List<*>)?.filterIsInstance<String>()
        if (l != null && l.size == 2) l else null
    } ?: emptyList()

/// §769 — заголовки ответа ядра (SPEC 058 §2.4) парами `[name, value]`:
/// имена отсортированы, повторы одного имени — отдельными парами.
internal fun httpHeaderPairs(headers: List<HTTPHeader>): List<List<String>> =
    headers.map { listOf(it.key, it.value) }

/// §392/§769 — `GetURLResult` в карту для Dart (`CcGetUrlResult.fromMap`).
/// ГРАБЛЯ: у GetURLResult это функции (`content()`, `status()`), а не
/// свойства, как у остальных типов.
internal fun getUrlResultMap(r: GetURLResult): Map<String, Any> {
    val redirects = r.redirects().map { hop ->
        mapOf(
            "link" to hop.link,
            "status" to hop.status,
            "location" to hop.location,
            "remoteAddr" to hop.remoteAddr,
            "headers" to httpHeaderPairs(hop.headers),
        )
    }
    return mapOf(
        "status" to r.status(),
        "content" to r.content(),
        "truncated" to r.truncated(),
        "contentType" to r.contentType(),
        "remoteAddr" to r.remoteAddr(),
        "elapsedMs" to r.elapsedMs(),
        "headers" to httpHeaderPairs(r.headers()),
        "headersTruncated" to r.headersTruncated(),
        "redirects" to redirects,
        "error" to "",
    )
}
