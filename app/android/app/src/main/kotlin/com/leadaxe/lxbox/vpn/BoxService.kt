package com.leadaxe.lxbox.vpn

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.leadaxe.lxbox.R
import io.nekohasekai.libbox.CommandServer
import io.nekohasekai.libbox.CommandServerHandler
import io.nekohasekai.libbox.OverrideOptions
import io.nekohasekai.libbox.PlatformInterface
import io.nekohasekai.libbox.SystemProxyStatus
import io.nekohasekai.libbox.newCommandServer
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicReference

/// §049 F1 split — port из reference SagerNet
/// (`bg/BoxService.kt` commit 3b3883e, libbox 1.13.11).
///
/// `BoxService` — plain class, implements **только** `CommandServerHandler`.
/// Владеет state'ом (`fileDescriptor`, `commandServer`, `serviceScope`, etc.)
/// и lifecycle'ом libbox-runtime'а.
///
/// `BoxVpnService` (Android Service + `PlatformInterfaceWrapper`) держит
/// `private val service = BoxService(this, this)` в **field initializer** и
/// форвардит все Android lifecycle callbacks в `service.X()`.
///
/// `CommandServer(this, platformInterface)` создаётся с 2 разных Java
/// instance: `this` = CSH=BoxService, `platformInterface` = PI=BoxVpnService.
class BoxService(
    private val service: Service,
    private val platformInterface: PlatformInterface,
) : CommandServerHandler {

    companion object {
        private const val TAG = "BoxService"

        // Статистика использования — номера словаря (`dictionary.m.json`):
        // старт не удался по причине; туннель остановился сам. +1/+2 к
        // номеру — Wi-Fi / мобильная сеть ([UsageEvents.count]).
        const val USAGE_CORE_REFUSED = 1010
        const val USAGE_START_TIMEOUT = 1020
        const val USAGE_START_OTHER = 1040
        const val USAGE_NO_LOCATION = 1050
        const val USAGE_STOPPED_ITSELF = 1100

        /// §345 — live-режим verbose core-логов: true = TRACE/DEBUG-фильтр в
        /// `writeDebugMessage` снят. Меняется на лету из VpnPlugin
        /// (setCoreLogsVerbose) без перезапуска VPN; при старте сервиса
        /// подтягивается из prefs (переживает рестарт процесса).
        @Volatile
        @JvmStatic
        var coreLogsVerbose: Boolean = false

        /// §223 Часть B (#23) — задержка перед native-snapshot'ом подтекста
        /// уведомления при старте без UI. Даём ядру устаканить `selected` у
        /// selector'ов после Started, прежде чем читать getGroups().
        private const val NOTIFICATION_SNAPSHOT_DELAY_MS = 3000L
        /// [applyPendingGroupPicks]: повторы, пока ядро не отдаёт список групп.
        private const val PENDING_PICKS_ATTEMPTS = 20
        private const val PENDING_PICKS_STEP_MS = 250L

        /// §747 — сколько новый старт ждёт доводки force-stop прошлого туннеля
        /// (сумма сроков её шагов).
        private const val FORCE_TEARDOWN_WAIT_MS = 6_500L

        /// Брошенное ядро: сколько процесс ждёт записи дампа горутин перед
        /// завершением ([afterCoreAbandoned]). Вызовы окна в это время получают
        /// `BG_EXITING` и повторяются: ожидание короче запаса повторов
        /// `BgClient` (~3,7 с). Дамп снимается с момента зависания шага, к
        /// концу остановки он обычно уже записан.
        private const val ABANDON_DUMP_WAIT_MS = 2_500L

        /// §707 итер. 4 — работающий сервис: строка в журнал приложения
        /// (AppLog) из нативных разборов вне сервиса (служебные файлы Taildrop).
        @Volatile
        private var current: BoxService? = null

        /// WARN-строка в AppLog; сервиса нет — только logcat у вызывающего.
        fun appLogWarning(text: String) {
            current?.appLogLine("WARN $text")
        }

        /// §742 — приёмник WARN-строк полосы `CommandLane.lane`: прежний
        /// `appLogWarning` (сервиса нет — молчим). Ставится и снимается вместе
        /// с `current`.
        private val laneWarningSink: (String) -> Unit = { text -> appLogWarning(text) }

        /// §742 — зависимости `ServiceCommandClient` от сервиса: уведомления
        /// «Sign-in required» (контекст приложения).
        private val commandClientHost = object : ServiceCommandClient.Host {
            override fun showSignIn(tag: String) =
                ServiceNotification.showSignIn(BoxApplication.application, tag)
            override fun cancelSignIn(tag: String) =
                ServiceNotification.cancelSignIn(BoxApplication.application, tag)
            override fun autoSwitched(s: AutoGroupSwitch) {
                val ctx = BoxApplication.application
                UsageEvents.count(ctx, 952) // переключения Auto
                // Условие Tasker «Active node»: новый сервер показанного Направления.
                runCatching {
                    val cache = AutomationCache.prefs(ctx)
                    val node = AutoSwitch.cachedNodeAfter(
                        cache.getString(AutomationCache.KEY_ACTIVE_GROUP, null), s,
                    )
                    if (node != null) cache.edit().putString(AutomationCache.KEY_ACTIVE_NODE, node).apply()
                }
                if (!BootReceiver.isAutomationEmitState(ctx)) return
                sendAutomationEvent(
                    ctx,
                    "ACTIVE_NODE_CHANGED",
                    mapOf("old_tag" to s.from, "new_tag" to s.to, "group" to s.group, "reason" to "urltest"),
                )
                val line = "[automation] emit ACTIVE_NODE_CHANGED old_tag=${s.from} " +
                    "new_tag=${s.to} group=${s.group} reason=urltest → ok"
                Log.i(TAG, line)
                BgEventPipe.appLine("INFO $line")
            }
        }

        /// §732 — полоса для pause/wake/rebind ядра. Эти вызовы синхронно
        /// обходят все WG-устройства и соединения узлов; `onReceive`
        /// (SCREEN_ON/OFF, Doze) исполняется на главном потоке, и зависший
        /// вызов останавливал там же MethodChannel и приём ACTION_STOP.
        /// Отдельная от полосы CommandClient: завис pause — connect клиентов
        /// не ждёт. Порядок pause → wake сохраняет одна нить.
        private val powerLane = SerialLane(
            "lxbox-power",
            onSlow = { msg ->
                Log.e(TAG, "[power §732] $msg")
                appLogWarning("[power §732] $msg")
            },
            onError = { label, t -> Log.e(TAG, "[power §732] $label failed", t) },
        )
    }

    /// Scoped to service lifetime — all child coroutines are cancelled in onDestroy / doStop.
    /// Recreated on each start since cancel() is terminal for a scope.
    private var serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    /// §428 — тикер сторожа (VpnWatchdog.startTicker) на serviceScope.
    private var watchdogJob: kotlinx.coroutines.Job? = null

    /// §140 — отдельный scope для teardown'а `doForceStop` и (§668) `doStop`. КРИТИЧНО, что
    /// его НЕ отменяет `onDestroy`: `doForceStop` вызывает `stopSelf()` → onDestroy
    /// → `serviceScope.cancel()`, и если teardown крутился бы на `serviceScope`, он
    /// был бы отменён на полпути, не успев закрыть Clash-порт 63130 (`bind: address
    /// already in use` на след. старте — см. §129 регресс, §140). Этот scope живёт
    /// независимо: teardown сам делает `stopSelf()` ПОСЛЕ закрытия порта.
    /// Пересоздаётся в `resetScope` вместе с `serviceScope`.
    /// §668 — `doStop` тоже здесь: брошенный по потолку шаг не должен лишить
    /// остановку финального `setStatus(Stopped)` + `stopSelf()`.
    private var forceStopScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private fun resetScope() {
        serviceScope.cancel()
        serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        forceStopScope.cancel()
        forceStopScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    }

    /// §049 F2 — `AtomicReference` вместо `@Volatile`. `getAndSet(null)?.close()`
    /// гарантирует что только один поток выполнит close(); остальные — no-op.
    /// Главный fix для §047 race condition на mutations `fileDescriptor`.
    /// Дескриптор туннеля и запрет открывать новый после остановки
    /// ([TunFdGate]): `BoxVpnService.openTun()` кладёт сюда через `adopt`,
    /// пути остановки забирают через [closeFileDescriptor].
    val tunFd = TunFdGate<ParcelFileDescriptor> { pfd ->
        val fd = pfd.runCatching { fd }.getOrNull()
        Log.w(TAG, "[fd §329] close(late, opened after stop or replaced) fd=$fd at=${SystemClock.elapsedRealtime()}ms")
        pfd.close()
    }

    /// §049 F2/F3 — same atomic CAS pattern для commandServer.
    private val commandServer = AtomicReference<CommandServer?>(null)
    /// §155 — `@Volatile`: читается/пишется из binder-потока (`receiver.onReceive`)
    /// и из service main thread (`onStartCommand`/`onDestroy`/`doStop`/`doForceStop`).
    /// Без барьера видимости поток может прочитать устаревшее значение и дважды
    /// (un)register'нуть receiver.
    /// §361 — зеркалим значение в companion (`BoxVpnService.stopReceiverAlive`):
    /// `stopAwait` живёт там и должен знать, есть ли кому принять ACTION_STOP.
    /// Зеркало в сеттере, а не на шести сайтах присваивания (register + пять
    /// путей снятия: onDestroy/onRevoke/doStop/doForceStop/exit) — иначе
    /// достаточно забыть один, чтобы страховка молча перестала работать.
    @Volatile
    private var receiverRegistered = false
        set(value) {
            field = value
            BoxVpnService.setStopReceiverAlive(value)
        }
    private var status = VpnStatus.Stopped

    /// §668 — `onDestroy` уже был. Поздний финал остановки (шаг вернулся
    /// после потолка или после force-stop) не трогает статус: он глобальный
    /// (`BoxVpnService.setCurrentStatus`) и принадлежал бы уже новой службе.
    @Volatile
    private var destroyed = false

    /// §668 — когда (elapsedRealtime, 0 = не было) последний раз звали ядро с
    /// pause / wake / resetNetwork / serviceReload. Идут в снимок контекста
    /// на входе остановки: долгий простой копит ровно эти события.
    @Volatile private var lastPauseAt = 0L
    @Volatile private var lastWakeAt = 0L
    @Volatile private var lastResetNetworkAt = 0L
    @Volatile private var lastReloadAt = 0L

    /// Номер перезапуска ядра; [hungReload] — номер перезапуска, брошенного по
    /// сроку ([CoreHangLimits]): его поздний возврат ничего не трогает.
    private val reloadSeq = java.util.concurrent.atomic.AtomicInteger(0)
    @Volatile private var hungReload = -1
    /// Поколение старта, остановленного по сроку: поздний отказ его вызова
    /// ядра (`stopAndAlert`) не перебивает причину «не уложился в срок».
    @Volatile private var hungStart = -1

    /// Срок идущего старта; на время починки конфига снимается.
    private var startLimit: kotlinx.coroutines.Job? = null

    private val notification: ServiceNotification by lazy { ServiceNotification(service) }

    private val receiver = object : BroadcastReceiver() {
        /// §373 — увести тело обработчика с main-потока.
        ///
        /// `onReceive` Android исполняет на main. Всё, что доходит до
        /// `cs.startOrReloadService` / unary-RPC в ядро, блокирует его на время
        /// вызова: reload пересобирает весь box-инстанс (на подписке в ~700
        /// outbound'ов — секунды), и при превышении 5с прилетает ANR по вводу.
        ///
        /// `goAsync()` — а не «просто launch»: без него Android считает broadcast
        /// обработанным сразу по возврату из `onReceive` и вправе понизить
        /// приоритет процесса ровно посреди reload'а. `PendingResult.finish()`
        /// строго в `finally`, иначе утечка (и ANR самого broadcast'а по таймауту).
        ///
        /// Тело — `serviceScope` (`Dispatchers.IO`): вместе с сервисом умирает и
        /// работа. Отмена scope НЕ прерывает уже начатый JNI-вызов (см. §361), но
        /// `finish()` в `finally` отработает в любом случае.
        private fun offloadFromMain(action: String, block: () -> Unit) {
            val pending = goAsync()
            serviceScope.launch {
                try {
                    block()
                } catch (t: Throwable) {
                    Log.e(TAG, "$action failed", t)
                } finally {
                    runCatching { pending.finish() }
                        .onFailure { Log.e(TAG, "$action: finish() failed", it) }
                }
            }
        }

        override fun onReceive(context: Context, intent: Intent) {
            Log.d(TAG, "[vpn] service.receiver.onReceive action=${intent.action} status=${status.name} registered=$receiverRegistered")
            when (intent.action) {
                BoxVpnService.ACTION_STOP -> doStop()
                BoxVpnService.ACTION_FORCE_STOP -> doForceStop()
                BoxVpnService.ACTION_RECONNECT -> {
                    // §182 — кнопка Reconnect в уведомлении. Через companion (а не
                    // локальный метод): reconnect переживает stopSelf этого инстанса.
                    Log.d(TAG, "[vpn] receiver: ACTION_RECONNECT → BoxVpnService.reconnect()")
                    runCatching { BoxVpnService.reconnect(service.applicationContext) }
                        .onFailure { Log.e(TAG, "ACTION_RECONNECT failed", it) }
                }
                BoxVpnService.ACTION_RELOAD -> {
                    // §373 — СТРОГО off-main: `onReceive` крутится на main-потоке, а
                    // `serviceReload` упирается в блокирующий `startOrReloadService`
                    // (пересборка всех outbound'ов). На большой подписке это уходит
                    // за 5с = ANR «Приложение не отвечает».
                    Log.d(TAG, "[vpn] receiver: ACTION_RELOAD → serviceReload() (off-main)")
                    offloadFromMain("ACTION_RELOAD") { serviceReload() }
                }
                BoxVpnService.ACTION_RESET_NETWORK -> {
                    // §373 — unary-RPC в ядро, тоже не на main (см. ACTION_RELOAD).
                    Log.d(TAG, "[vpn] receiver: ACTION_RESET_NETWORK → cs.resetNetwork() (off-main)")
                    offloadFromMain("ACTION_RESET_NETWORK") {
                        lastResetNetworkAt = SystemClock.elapsedRealtime()
                        commandServer.get()?.resetNetwork()
                    }
                }
                BoxVpnService.ACTION_UPDATE_NOTIFICATION -> {
                    // §223 — live-перерисовка лейблов (#20) тем же show()-путём,
                    // что и connect-рендер (builder переиспользуется → кнопки §182
                    // не стекаются). СТРОГО в Started: в Starting держим
                    // "Starting..." (connect-рендер сам подхватит кэш), а после
                    // notification.stop() повторный show() воскресил бы шторку.
                    // Источники: Dart (смена лейбла), Taildrop, deleteIntent
                    // уведомления (юзер смахнул его на Android 14+).
                    // §223 D — смахивание (extra deleteIntent) пишется в
                    // следы дампа; показ тот же, что и раньше.
                    if (intent.getStringExtra(ServiceNotification.EXTRA_REASON) ==
                        ServiceNotification.REASON_DELETE
                    ) {
                        reshowNotification(NotificationTrace.REASON_DELETE)
                    } else if (status == VpnStatus.Started) {
                        runCatching {
                            notification.show(
                                ConfigManager.notificationTitle,
                                ConfigManager.notificationText.ifEmpty {
                                    L10n.str(service, R.string.status_connected)
                                },
                            )
                        }.onFailure { Log.e(TAG, "ACTION_UPDATE_NOTIFICATION failed", it) }
                    }
                }
                PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) onIdleModeChanged()
                }
                Intent.ACTION_SCREEN_OFF -> {
                    Log.d(TAG, "[vpn] SCREEN_OFF → pause")
                    lastPauseAt = SystemClock.elapsedRealtime()
                    powerLane.post("pause(SCREEN_OFF)") {
                        commandServer.get()?.pause()
                        WakeGroupCheck.log.paused()
                    }
                }
                Intent.ACTION_SCREEN_ON -> {
                    // wake() — только в BG_MODE_ALWAYS: пара к SCREEN_OFF → pause
                    // (§215). В прочих режимах pause не звучал, будить нечего.
                    if (BootReceiver.getBackgroundMode(service) == BootReceiver.BG_MODE_ALWAYS) {
                        Log.d(TAG, "[vpn] SCREEN_ON → wake")
                        lastWakeAt = SystemClock.elapsedRealtime()
                        powerLane.post("wake(SCREEN_ON)") {
                            commandServer.get()?.wake()
                            WakeGroupCheck.log.woke()
                        }
                        scheduleWakeGroupCheck()
                    }
                    // §340 — wake-нудж SPEC 041 v2: ядро ребиндит только доказуемо
                    // стухшие WG/AWG-сессии (стале-предикат + дебаунс 90 с — в ядре,
                    // вызов неблокирующий). Именно SCREEN_ON, а не USER_PRESENT:
                    // приложения лезут в сеть сразу по включению экрана, и нудж
                    // обязан успеть ДО первого спроса трафика — иначе ретраи
                    // начинаются раньше и сессию чинит досрочный rebind ядра
                    // (device-наблюдение 02.08: USER_PRESENT стабильно опаздывал).
                    Log.d(TAG, "[vpn] SCREEN_ON → rebindStaleEndpoints")
                    powerLane.post("rebindStaleEndpoints") { commandServer.get()?.rebindStaleEndpoints() }
                    // §223 D — уведомление, убранное системой (HyperOS), выставляется
                    // заново безусловно: если шторка только прячет его, в
                    // активных оно числится, и проверка бы его не заметила.
                    reshowNotification(NotificationTrace.REASON_SCREEN_ON)
                }
            }
        }
    }

    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())

    /// §223 D — повторный показ уведомления VPN, пока туннель в Started.
    ///
    /// - `screen_on`, `delete` — безусловно;
    /// - `tick` — только если уведомления нет среди активных и система может
    ///   его показать (уведомления приложения разрешены, канал не выключен);
    ///   пропажа при выключенном канале пишется без показа.
    ///
    /// Показ — на main и с повторной проверкой Started уже там: тикер крутится
    /// на IO, а `notification.stop()` — на main; без перепроверки уведомление
    /// воскресло бы после остановки. Builder собирается заново (§182), кнопки
    /// не множатся. Время в уведомлении при `screen_on`/`tick` не двигается.
    private fun reshowNotification(reason: String) {
        mainHandler.post {
            if (status != VpnStatus.Started) return@post
            runCatching {
                val wasPresent = ServiceNotification.isPresent()
                val channel = ServiceNotification.channelState(service)
                val isTick = reason == NotificationTrace.REASON_TICK
                if (isTick && wasPresent) return@runCatching
                val shown = !isTick || channel.canShow
                if (shown) {
                    notification.show(
                        ConfigManager.notificationTitle,
                        ConfigManager.notificationText.ifEmpty {
                            L10n.str(service, R.string.status_connected)
                        },
                        keepWhen = reason != NotificationTrace.REASON_DELETE,
                    )
                }
                Log.d(TAG, "[vpn §223] reshow reason=$reason wasPresent=$wasPresent shown=$shown")
                NotificationTrace.record(service, reason, wasPresent, channel, shown)
            }.onFailure { Log.e(TAG, "reshowNotification($reason) failed", it) }
        }
    }

    // -------------------------------------------------------------------------
    // Android lifecycle (forwarded from BoxVpnService)
    // -------------------------------------------------------------------------

    /// §747 — учёт стартов этого экземпляра: номера для `stopSelf(startId)` и
    /// поколение исполняемого старта.
    private val ledger = StartLedger()

    /// Фоновая доводка последнего force-stop (закрытие ядра после объявления
    /// Stopped).
    @Volatile
    private var forceTeardown: kotlinx.coroutines.Job? = null

    fun onCreate() {
        // Сервис может стартануть в свежем процессе без UI (через QS-tile
        // или launcher shortcut, после того как Android прибил предыдущий
        // процесс из-за SIGABRT/OOM). В таком процессе VpnPlugin не
        // подключается, и `BoxApplication.initialize` сам по себе не
        // вызовется — а `application` lateinit, libbox setup отсутствует
        // → onStartCommand упадёт с UninitializedPropertyAccessException.
        // initialize() идемпотентен (if (initialized) return).
        BoxApplication.initialize(service.applicationContext)
    }

    /// §428 (issue #115) — `START_STICKY` из ОБОИХ выходов (система запоминает
    /// результат последнего вызова, guard-выход тоже обязан быть sticky).
    /// Раньше было `START_NOT_STICKY`: OOM/lmkd/OEM-чистилка убивала процесс
    /// (UI и VPN живут в одном), tun умирал и никто его не поднимал — Always-on
    /// перезапускает VPN-приложение только на boot/unlock/package-событиях, а
    /// на смерть процесса лишь вешает «Always-on VPN disconnected». Со sticky
    /// AMS пересоздаёт сервис сам и зовёт onStartCommand(null): статус в новом
    /// процессе Stopped, `onCreate` уже поднял `BoxApplication.initialize`,
    /// старт идёт штатно по persist-конфигу. Явные Stop-пути (doStop /
    /// doForceStop / onRevoke / stopAndAlert / exit) все заканчиваются
    /// `stopSelf()` — started-состояние снято, ручную остановку AMS не
    /// воскрешает.
    ///
    /// Предохранитель от шторма: если старт сам валит процесс (Go-паника на
    /// конфиге, прецедент v2.12.0 force_ipv4×FakeIP), sticky превратил бы один
    /// краш в цикл «рестарт → краш». null-intent = sticky-рестарт; считаем их
    /// в prefs, с STICKY_RESTART_LIMIT-го в окне STICKY_RESTART_WINDOW_MS не
    /// стартуем: уведомление + stopSelf + NOT_STICKY. Успешный `Started`
    /// сбрасывает счётчик (setStatus). Ручные старты (intent с action) счётчик
    /// не трогают.
    fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // §747 — каждый доставленный старт учтён: останавливаем себя только с
        // номером (`stopSelf(startId)`), чтобы остановка не снесла старт,
        // запрошенный позже и ещё не доставленный ([StartLedger]).
        ledger.delivered(startId)
        Log.d(TAG, "[vpn] onStartCommand action=${intent?.action} status=${status.name} startId=$startId receiverRegistered=$receiverRegistered")
        if (intent?.action == BoxVpnService.ACTION_CLEAR_STALE_NOTIFICATION) {
            // §430 — bounce: стать foreground под тем же id (запись сервиса
            // снова владеет уведомлением) и штатно остановиться — AMS снимает
            // уведомление в bringDownServiceLocked. Если за это время сервис
            // уже стартовал по-настоящему — ничего не трогаем. stopSelf(startId):
            // не гасить старт, пришедший следом.
            if (status != VpnStatus.Stopped) {
                // Настоящий старт уже прошёл: туннель не трогаем. Система
                // запоминает результат ПОСЛЕДНЕГО onStartCommand — вернуть
                // NOT_STICKY здесь значило бы отключить sticky-рестарт §428 у
                // живого сервиса.
                // §747 — но обещание foreground выполняем: bounce приходит через
                // startForegroundService, а система ждёт startForeground на
                // КАЖДЫЙ такой старт, иначе убивает процесс
                // (ForegroundServiceDidNotStartInTimeException). Гонка «bounce
                // отправлен при Stopped, доставлен после настоящего старта»
                // возможна: проверку делает `:bg` по вызову окна.
                runCatching {
                    when (status) {
                        VpnStatus.Started -> notification.show(
                            ConfigManager.notificationTitle,
                            ConfigManager.notificationText.ifEmpty {
                                L10n.str(service, R.string.status_connected)
                            },
                        )
                        VpnStatus.Stopping -> {
                            // Уведомление снято в doStop — показать и снять снова.
                            notification.show(
                                ConfigManager.notificationTitle,
                                L10n.str(service, R.string.notification_status_starting),
                            )
                            notification.stop()
                        }
                        else -> notification.show(
                            ConfigManager.notificationTitle,
                            L10n.str(service, R.string.notification_status_starting),
                        )
                    }
                }
                return Service.START_STICKY
            }
            runCatching {
                notification.show(
                    ConfigManager.notificationTitle,
                    L10n.str(service, R.string.notification_status_starting),
                )
            }
            notification.stop()
            service.stopSelf(startId)
            Log.w(TAG, "[vpn §430] bounce done — foreground shown and removed, stopSelf($startId)")
            return Service.START_NOT_STICKY
        }
        if (intent?.action == BoxVpnService.ACTION_FORCE_STOP) {
            // §663 — сюда force-stop приходит startService'ом, когда приёмник
            // уже снят: doStop снимает его до teardown'а ядра, и если Go-вызов
            // повис, broadcast ACTION_FORCE_STOP ловить некому, а служба
            // навсегда в Stopping. Ветка стоит до notification.show и до гарда
            // `status != Stopped`. Пустой экземпляр (статус Stopped) — no-op и
            // stopSelf(startId), чтобы не оставить started-сервис.
            if (status == VpnStatus.Stopped) {
                Log.d(TAG, "[vpn §663] ACTION_FORCE_STOP via startService — already Stopped, stopSelf($startId)")
                service.stopSelf(startId)
            } else {
                doForceStop()
            }
            return Service.START_NOT_STICKY
        }
        if (intent == null) {
            val n = BootReceiver.noteStickyRestart(service)
            Log.w(TAG, "[vpn §428] sticky restart #$n (limit=${BootReceiver.STICKY_RESTART_LIMIT} per ${BootReceiver.STICKY_RESTART_WINDOW_MS / 1000}s)")
            if (n >= BootReceiver.STICKY_RESTART_LIMIT) {
                notification.showAlert(
                    L10n.str(service, R.string.sticky_restart_storm_title),
                    L10n.str(service, R.string.sticky_restart_storm_text),
                )
                service.stopSelf(ledger.stopToken())
                return Service.START_NOT_STICKY
            }
        } else {
            // §637 — явный старт (кнопка, плитка, Intent API): ошибка прошлой
            // попытки снимается; если этот старт тоже упадёт, stopAndAlert
            // покажет новую.
            notification.cancelAlert()
        }
        try {
            notification.show(
                ConfigManager.notificationTitle,
                L10n.str(service, R.string.notification_status_starting),
            )
        } catch (t: Throwable) {
            // §428 — на API 31+ startForeground из фона может бросить
            // ForegroundServiceStartNotAllowedException. Раньше это был краш
            // процесса; со sticky краш = ещё один рестарт. Останавливаемся тихо.
            Log.e(TAG, "[vpn §428] startForeground failed — stopSelf", t)
            service.stopSelf(ledger.stopToken())
            return Service.START_NOT_STICKY
        }

        // §747 — команда старта дошла до сервиса. Если после неё и до этого
        // места пришёл Stop (сервиса ещё не было, принять его было некому) —
        // старт отменяется здесь: startForeground выше уже вызван (обещание
        // системе выполнено), туннель не поднимаем.
        if (intent != null && BoxVpnService.startArrived()) {
            if (status == VpnStatus.Stopped) {
                BgLifecycle.journal("start cancelled in pid ${android.os.Process.myPid()}: a Stop came before the service existed")
                notification.stop()
                service.stopSelf(ledger.stopToken())
                return Service.START_NOT_STICKY
            }
        }

        if (status != VpnStatus.Stopped) {
            Log.w(TAG, "[vpn] onStartCommand GUARD — status=${status.name} != Stopped, silent return")
            if (intent != null) {
                BgLifecycle.journal("start ignored in pid ${android.os.Process.myPid()}: service status is ${status.name}")
            }
            return Service.START_STICKY
        }
        if (intent != null) {
            BgLifecycle.journal("start reached the service in pid ${android.os.Process.myPid()}")
        }
        // Сервис создан и исполняет старт (в том числе на прежнем экземпляре,
        // если остановку прошлого туннеля система не исполнила из-за этого
        // старта) — пометка «старт в пути» больше не нужна.
        BgLifecycle.startSettled()
        ledger.begin()
        val previousTeardown = forceTeardown
        resetScope()
        tunFd.allow()
        setStatus(VpnStatus.Starting)
        // §345 — подтянуть persist-значение verbose (live-изменения дальше
        // приходят напрямую в volatile из VpnPlugin).
        coreLogsVerbose = BootReceiver.isCoreLogsVerbose(service)

        if (!receiverRegistered) {
            val mode = BootReceiver.getBackgroundMode(service)
            Log.d(TAG, "[vpn] registerReceiver from onStartCommand mode=$mode")
            ContextCompat.registerReceiver(service, receiver, IntentFilter().apply {
                addAction(BoxVpnService.ACTION_STOP)
                addAction(BoxVpnService.ACTION_FORCE_STOP)
                addAction(BoxVpnService.ACTION_RECONNECT)   // §182
                addAction(BoxVpnService.ACTION_RELOAD)
                addAction(BoxVpnService.ACTION_RESET_NETWORK)
                addAction(BoxVpnService.ACTION_UPDATE_NOTIFICATION)   // §223
                // §340 — вне when(mode): нудж на пробуждение экрана нужен в любом
                // фоновом режиме (стухший NAT от энергорежима не зависит).
                // SCREEN_OFF остаётся режимным — он пара к wake() из §215.
                addAction(Intent.ACTION_SCREEN_ON)

                when (mode) {
                    BootReceiver.BG_MODE_LAZY -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            addAction(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
                        }
                    }
                    BootReceiver.BG_MODE_ALWAYS -> {
                        addAction(Intent.ACTION_SCREEN_OFF)
                    }
                }
            }, ContextCompat.RECEIVER_NOT_EXPORTED)
            receiverRegistered = true
        }

        val generation = ledger.generation
        // Повторный старт системой (`intent == null`) страховкой не ведётся.
        val guarded = intent?.getBooleanExtra(BoxVpnService.EXTRA_GUARDED, false) ?: false
        startLimit = armStartLimit(generation)
        serviceScope.launch {
            try {
                // Force-stop прошлого туннеля объявляет Stopped раньше, чем
                // закончит закрывать ядро: дождаться его, чтобы он не закрыл
                // уже наше (командный сервер, fd) и не делил с нами сокет.
                // Зависшее закрытие (ради него force-stop и существует) старт
                // не держит дольше суммы сроков его шагов.
                previousTeardown?.let { job ->
                    if (job.isActive) {
                        Log.w(TAG, "[vpn] start waits for the force-stop teardown of the previous tunnel")
                        withTimeoutOrNull(FORCE_TEARDOWN_WAIT_MS) { job.join() }
                    }
                }
                BoxApplication.ensureLibbox()
                startCommandServer()
                startSingbox(generation, guarded)
            } catch (e: CancellationException) {
                // 797 — отказ старта (`stopAndAlert`) сам останавливает сервис:
                // `stopSelf` → `onDestroy` → `serviceScope.cancel()`, и эта
                // корутина получает отмену на выходе из `withContext`. Это не
                // сбой старта: второй `stopAndAlert` с текстом отмены был
                // лишней ошибкой в логе.
                Log.d(TAG, "[vpn] start coroutine cancelled: ${e.message}")
                throw e
            } catch (t: Throwable) {
                Log.e(TAG, "Start failed", t)
                // Payload (t.message) — OS/kernel passthrough, не переводится.
                stopAndAlert(t.message
                    ?: L10n.str(service, R.string.stop_alert_unknown_error))
            }
        }
        return Service.START_STICKY
    }

    /// [current] — этот экземпляр сервиса последний (`BoxVpnService.live`):
    /// общее состояние туннеля трогает только он. Если система создала новый
    /// экземпляр раньше, чем уничтожила этот, состояние уже принадлежит новому.
    fun onDestroy(current: Boolean = true) {
        Log.d(TAG, "[vpn] onDestroy status=${status.name} receiverRegistered=$receiverRegistered current=$current")
        destroyed = true
        serviceScope.cancel()
        if (receiverRegistered) {
            runCatching { service.unregisterReceiver(receiver) }
            receiverRegistered = false
        }
        if (current && TunnelState.status != VpnStatus.Stopped) {
            UsageJournal.onStopped(service.applicationContext)
            BoxVpnService.setCurrentStatus(VpnStatus.Stopped)
            runCatching { LxBoxTileService.refreshTile(service.applicationContext) }
                .onFailure { Log.w(TAG, "refreshTile in onDestroy failed: ${it.message}") }
        }
    }

    fun onTaskRemoved(rootIntent: Intent?) {
        if (!BootReceiver.isKeepOnExit(service)) {
            Log.d(TAG, "App removed from recents — stopping VPN")
            doStop()
        }
    }

    fun onRevoke() {
        Log.d(TAG, "onRevoke — VPN taken by another app")
        // §049 F5 — atomic close, безопасно на любом thread'е.
        closeFileDescriptor("onRevoke")
        closeCommandServerAtomic("revoke")

        if (receiverRegistered) {
            runCatching { service.unregisterReceiver(receiver) }
            receiverRegistered = false
        }
        notification.stop()
        // §276 — revoked=true поднимает TunnelStatus.revoked в Dart (SnackBar со
        // Start + чип «Taken by another VPN»). §224 — текст самодостаточный:
        // Dart его перекрывает, но native-строка уходит в lastStartError и
        // Debug API (§250), сырой оставлять нельзя.
        // §279 — намеренно НЕ локализуется (wire-only): display перекрывает
        // Dart, а Debug API / lastStartError — английские навсегда (спека §8).
        setStatus(
            VpnStatus.Stopped,
            error = "Another VPN app took the system VPN slot " +
                "(e.g. an always-on VPN). Start again to reconnect.",
            revoked = true,
        )
        serviceScope.cancel()
        service.stopSelf(ledger.stopToken())
    }

    // -------------------------------------------------------------------------
    // Start / stop sing-box
    // -------------------------------------------------------------------------

    /// §329 — `reason` называет teardown-путь, из которого пришло закрытие.
    /// Четыре вызывающих (`onRevoke` / `doStop` / `doForceStop` / `stopAndAlert`)
    /// раньше были неразличимы в логах, а именно источник и порядок закрытия —
    /// предмет поиска триггера §047. `onDestroy` сюда НЕ приходит: он делает
    /// `serviceScope.cancel()`, что может снять in-flight `doStop`-корутину ДО
    /// её `closeFileDescriptor` — тогда fd остаётся незакрытым, и в логе будет
    /// `[vpn] onDestroy` без парного `[fd §329] close(doStop)`. Такая пара (или
    /// её отсутствие) — отдельный сигнал при разборе. Номер fd + монотонная метка
    /// сопоставляются с `[fd §329] openTun` и с warn'ом ядра о смерти acceptLoop.
    /// Единообразно с соседним `closeCommandServerAtomic(reason)`.
    private fun closeFileDescriptor(reason: String) {
        val pfd = tunFd.closeForStop()
        // Номер читаем ДО close() — после закрытия `pfd.fd` уже невалиден.
        // no-op (уже закрыт другим потоком) логируем тоже: он говорит, что
        // этот путь пришёл вторым, и называет победителя гонки по времени.
        val fd = pfd?.runCatching { fd }?.getOrNull()
        // Уровень `w` — см. парный лог в `BoxVpnService.openTun`.
        Log.w(TAG, "[fd §329] close($reason) fd=${fd ?: "already-closed"} at=${SystemClock.elapsedRealtime()}ms")
        pfd?.runCatching { close() }
            ?.onFailure { Log.w(TAG, "closeFileDescriptor($reason): close failed: ${it.message}") }
    }

    /// [trace] (§668) — подшаги в журнал приложения: какая из двух половин
    /// закрытия висит, видно и без logcat.
    private fun closeCommandServerAtomic(reason: String, trace: StopTrace? = null) {
        // §122 Фаза 0 — сначала закрыть CommandClient-канал (его сокет-соединения к
        // CommandServer), потом сам сервер. Идемпотентно (getAndSet-паттерн внутри).
        // §745/§747 — строгий порядок внутри одного процесса: клиент экрана
        // (закрыт синхронно, и новый не создаётся до следующего старта туннеля —
        // статус здесь может быть ещё Started), сервисный клиент, потом сервер.
        // Ни один клиент не переподключается к закрывающемуся серверу.
        ScreenCoreSession.closeForCoreStop()
        runCatching { CoreSession.client?.shutdownAll() }
            .onFailure { Log.w(TAG, "closeCommandServerAtomic($reason): commandClient shutdown failed: ${it.message}") }
        CoreSession.close()
        WakeGroupCheck.log.stopped()
        if (current === this) {
            current = null
            CommandLane.warningSink = null
        }
        val cs = commandServer.getAndSet(null) ?: return

        // §330 — `close()` идёт ПЕРЕД `closeService()`, а не после. Причина: на
        // force-пути `closeService()` под потолком 2 с (§668: поток шага
        // StopTrace; блокирующий JNI-вызов потолок НЕ прерывает, только
        // отпускает остановку). При старом порядке залипший `closeService()` (10-17с на
        // конфигах с многими WG, §287) не отдавал управление следующей строке, и
        // `close()` не вызывался вовсе — слушающий сокет (Clash-порт 63130 +
        // command.sock) оставался занят на всё это время, хотя `stopSelf()` уже
        // прошёл. Отсюда жалобы «порт не освобождается, другая программа его
        // открыть не может» (§287 отпустила это как «WG биндит эфемерные сокеты» —
        // верно для WG, но не для фиксированного 63130).
        //
        // Общий мьютекс у них в lx.21 ЕСТЬ (§668; прежний текст здесь
        // опирался на lx.17-rc.4 и утверждал обратное): `CommandServer.Close()` (command_server.go)
        // зовёт `StartedService.Close()` (daemon/started_service.go:318), а тот
        // берёт `serviceAccess` — как и `CloseService()`. Порядок от этого не
        // меняется: `CloseService()` отпускает `serviceAccess` до долгого
        // `instance.Close()`, а если мьютекс залип, порт не освободит ни один
        // порядок. Для разбора это разделитель: нет строки `[fd §330] listener
        // closed` — завис уже `close()` на `serviceAccess`; есть, а шаг
        // closeCommandServer не закончился — завис `instance.Close()`.
        //
        // Обратный порядок ничего не ломает и на штатном `doStop`: `closeService()`
        // не ходит в gRPC-транспорт, а CommandClient-канал уже разорван выше.
        // 1.15: остановка сервера — `goClose()`; `close()` биндинга лишь отпускает
        // ссылку, после него `closeService()` не вызвать.
        runCatching { cs.goClose() }
            .onFailure { Log.w(TAG, "closeCommandServerAtomic($reason): close failed: ${it.message}") }
        Log.w(TAG, "[fd §330] listener closed($reason) at=${SystemClock.elapsedRealtime()}ms")
        trace?.mark("closeCommandServer: listener closed, closeService begin")

        runCatching { cs.closeService() }.onFailure {
            Log.e(TAG, "closeCommandServerAtomic($reason): closeService failed", it)
            runCatching { cs.setError("android: $reason close service: ${it.message}") }
        }
    }

    /// Ядро отвергло старт: починка конфига и одна новая попытка
    /// ([repairStartOnce]). Срок старта на время починки снят: он сторожит вызов
    /// ядра, а у починки свой ([StartRepairClient.LIMIT_MS]); повтору взводится
    /// заново.
    private suspend fun repairStart(
        refused: Throwable,
        generation: Int,
        guarded: Boolean,
        retry: (config: String) -> Unit,
    ): RepairedStart {
        val scope = currentCoroutineContext()
        val end = repairStartOnce(
            refused,
            guarded,
            alive = {
                scope.isActive && !destroyed && status == VpnStatus.Starting && ledger.owns(generation)
            },
            repair = { core, alive ->
                startLimit?.cancel()
                appLogLine("INFO [vpn] the core refused the start, repairing the config: $core")
                val t0 = SystemClock.elapsedRealtime()
                StartRepairClient.repair(service, core, alive).also {
                    val line = "[vpn] start repair: $it in ${SystemClock.elapsedRealtime() - t0}ms"
                    // Окна обычно нет, и журнал приложения строку не получит.
                    Log.i(TAG, line)
                    appLogLine("INFO $line")
                }
            },
            retry = {
                startLimit = armStartLimit(generation)
                retry(ConfigManager.load())
            },
        )
        if (end is RepairedStart.Cancelled) withContext(Dispatchers.Main) { doStop() }
        return end
    }

    private suspend fun startSingbox(generation: Int, guarded: Boolean) {
        try {
            BoxApplication.ensureLibbox()
        } catch (t: Throwable) {
            stopAndAlert(L10n.str(
                service, R.string.stop_alert_libbox_init_failed, t.message ?: ""))
            return
        }

        var config = ConfigManager.load()
        if (config.isBlank() || config == "{}") {
            stopAndAlert(L10n.str(service, R.string.stop_alert_empty_config))
            return
        }

        // §768 — конфиг собрала прошлая версия приложения: новое ядро может его
        // не принять (2.25.x → 2.26.0). Собирает конфиг только окно, поэтому
        // здесь не стартуем, а оставляем пометку — окно пересоберёт и поднимет
        // VPN само. Из окна сюда со старым конфигом не попадают: Start там
        // пересобирает грязный конфиг, а не пересобранный (сбой сборки) не
        // запускает; заблокированный (Debug API) пересохраняет с новой
        // отметкой (задача 797).
        if (ConfigFile.isFromOtherVersion(service)) {
            ConfigFile.markStartAfterRebuild(service)
            stopAndAlert(L10n.str(service, R.string.stop_alert_config_from_other_version), usage = 0)
            return
        }

        // Задача 811 — настройки заменены целиком (слот Workspaces, бэкап), а
        // конфиг на диске собран из прежних: ядро поднялось бы на чужом
        // наборе. Как с конфигом другой версии: не стартуем, окно при
        // открытии пересоберёт и поднимет VPN. Из окна сюда с таким конфигом
        // не попадают: Start пересобирает грязный конфиг, а закреплённый
        // (Debug API) окно отпускает, сняв отметку. Без отметки — одна
        // проверка файла.
        if (PendingGroupPicks.configPredatesSettings(service.filesDir)) {
            ConfigFile.markStartAfterRebuild(service)
            stopAndAlert(L10n.str(service, R.string.stop_alert_settings_replaced), usage = 0)
            return
        }

        // §087 — на genuine смену интерфейса (WiFi↔LTE) дёргаем resetNetwork()
        // (ядро CloseAll + flush DNS + rebind): закрывает стейл-сокеты на мёртвом
        // NIC, иначе app виснет на них до TCP-таймаута. См. docs/spec/tasks/087.
        DefaultNetworkMonitor.start(serviceScope) {
            Log.d(TAG, "[vpn] interface switch → resetNetwork()")
            lastResetNetworkAt = SystemClock.elapsedRealtime()
            runCatching { commandServer.get()?.resetNetwork() }
                .onFailure { Log.e(TAG, "auto resetNetwork failed", it) }
        }
        // libbox 1.14: `Libbox.setMemoryLimit` удалён — управление OOM killer'ом
        // переехало в SetupOptions (oomKillerEnabled / oomMemoryLimit), задаётся
        // один раз в BoxApplication.setupLibbox.

        val cs = commandServer.get() ?: run {
            stopAndAlert(L10n.str(service, R.string.stop_alert_no_command_server))
            return
        }

        // §707 — принятое ядром до фичи в общую папку `Taildrop` один раз
        // уезжает во входящие первого узла Tailscale (до старта ядра: папку
        // ещё никто не держит).
        runCatching { Taildrop.migrateLegacyInbox(service.filesDir, config) }
            .onFailure { Log.w(TAG, "taildrop legacy migration failed: ${it.javaClass.simpleName}") }
        // §707 итер. 3 — входящие узлов с автосохранением (в том числе только
        // что перенесённое) уходят в Downloads прямо с диска, пока ядра нет.
        runCatching { Taildrop.sweepInboxesBeforeCoreStart(service) }
            .onFailure { Log.w(TAG, "taildrop inbox sweep failed: ${it.javaClass.simpleName}") }

        try {
            // §703 — на `initialize cache-file: timeout` (файл держит зависший
            // в закрытии прежний Box) удалить cache.db и повторить один раз.
            CacheDbLockRetry.startOrRetry("vpn") {
                cs.startOrReloadService(config, buildOverrideOptions(config))
            }
        } catch (refused: Throwable) {
            // Старт с плитки, при загрузке, из автоматизации, сторожем и т. п.:
            // тот же цикл, что у кнопки Start, и ровно одна новая попытка.
            val end = repairStart(refused, generation, guarded) { repaired ->
                config = repaired
                CacheDbLockRetry.startOrRetry("vpn") {
                    cs.startOrReloadService(repaired, buildOverrideOptions(repaired))
                }
            }
            if (end is RepairedStart.Cancelled || end is RepairedStart.NotOurs) return
            // Фича 478 / Д-1 — человеку идёт локализованный шаблон, страховке
            // рядом едет СЫРОЙ `t.message` (EXTRA_CORE_ERROR). Разбирать
            // витрину нельзя: в ru у неё другой префикс, и грамматика §9
            // молча не находилась бы.
            if (end is RepairedStart.Refused) {
                val core = end.error.message ?: ""
                stopAndAlert(
                    L10n.str(service, R.string.stop_alert_start_failed, core),
                    coreError = core,
                    usage = USAGE_CORE_REFUSED,
                )
                return
            }
        }

        // §050 — port from reference SagerNet BoxService.kt 1.13.11
        // (`needWIFIState` block after startOrReloadService).
        //
        // Sing-box config may contain DNS/route rules with `wifi_ssid:`
        // or `wifi_bssid:` conditions. After config parse, sing-box exposes
        // whether wifi state is needed via `needWIFIState()`. If yes AND
        // Location permission is not granted (`ACCESS_BACKGROUND_LOCATION`
        // on API 29+, `ACCESS_FINE_LOCATION` on API 28-), then
        // `WifiManager.getConnectionInfo()` throws SecurityException which
        // propagates through JNI → process abort.
        //
        // Stop service with a structured alert prefix (`alert:permission:...`).
        // Flutter side detects prefix and shows native AlertDialog with
        // "Open Settings" button (see HomeController._handleStatusEvent).
        if (runCatching { cs.needWIFIState() }.getOrDefault(false)) {
            // Permission matrix for `WifiManager.connectionInfo`:
            //  - API 28-:  ACCESS_FINE_LOCATION
            //  - API 29-32: ACCESS_BACKGROUND_LOCATION (background access required)
            //  - API 33+:  ACCESS_BACKGROUND_LOCATION + NEARBY_WIFI_DEVICES
            //              (без NEARBY ssid возвращается как "<unknown ssid>"
            //               когда targetSdk >= 33).
            val needed = mutableListOf<String>()
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                needed += android.Manifest.permission.ACCESS_FINE_LOCATION
            } else {
                needed += android.Manifest.permission.ACCESS_BACKGROUND_LOCATION
            }
            if (Build.VERSION.SDK_INT >= 33) {
                needed += "android.permission.NEARBY_WIFI_DEVICES"
            }
            val missing = needed.filter {
                service.checkSelfPermission(it) !=
                    android.content.pm.PackageManager.PERMISSION_GRANTED
            }
            if (missing.isNotEmpty()) {
                Log.e(TAG, "[vpn] config requires WIFI state but missing: $missing")
                // Structured alert: `alert:<type>:<details>` — Flutter parses
                // type and shows AlertDialog with "Open Settings" button.
                stopAndAlert("alert:permission_location:${missing.joinToString(",")}", usage = USAGE_NO_LOCATION)
                return
            }
            Log.d(TAG, "[vpn] sing-box uses WIFI state, all permissions granted: $needed")
        }

        // §361 — старт мог быть отменён, пока мы висели в блокирующем
        // `startOrReloadService` (нода не отвечает — вызов держит секунды, а то
        // и до таймаута). `doForceStop`/`onDestroy` за это время сносят сервис и
        // отменяют `serviceScope`, но JNI-вызов отмену не чувствует: корутина
        // возвращается и идёт дальше по прямой. Без этой проверки она ставила
        // `Started` НА УЖЕ МЁРТВОМ сервисе, перезаписывая `Stopped`, выставленный
        // в `onDestroy` секундой раньше.
        //
        // Последствие было ровно такое: `currentStatus=Started` при снятом
        // receiver'е → `stopAwait` шлёт ACTION_STOP принимать некому → 5с таймаут
        // → `stopVPN` возвращает false. Кнопка «Стоп» мертва, UI держит
        // «Подключено» с тикающим таймером, CommandClient стучится в отсутствующее
        // ядро (`getGroups still unavailable`) — список узлов пуст.
        //
        // Проверяем контекст СВОЕЙ корутины, а не поле `serviceScope`: последнее
        // пересоздаётся в `resetScope`, и новый (живой) scope соврал бы про нашу
        // отменённую корутину. §122-дедуп здесь не помогает — там гасится повтор
        // ОДНОГО статуса, а тут два разных (Stopped → Started).
        if (!currentCoroutineContext().isActive) {
            Log.w(TAG, "[vpn §361] start cancelled while blocked — skip setStatus(Started)")
            return
        }
        // §387 — парный к §361 guard для другого ordering'а: `doForceStop` успел
        // пройти (setStatus(Stopped) уже разослан), но его teardown упёрся в тот
        // же занятый ядром JNI-вызов → `stopSelf()`/`onDestroy` ещё не было и
        // корутина НЕ отменена — §361 такой поздний return не ловит. Признак
        // смерти сессии здесь — состояние: любой stop-путь (doStop/doForceStop/
        // stopAndAlert/onRevoke) уводит `status` из Starting ДО teardown'а.
        // Поздний `Started` поверх — зомби: Dart принял бы его за живой туннель
        // (prev=disconnected), а сервис умирает → все RPC виснут, UI держит
        // «Connected», стоп не работает. Добивать ядро не нужно — teardown
        // stop-пути уже в полёте и разблокируется этим же возвратом из JNI.
        if (status != VpnStatus.Starting) {
            Log.w(TAG, "[vpn §387] status=${status.name} after start returned — skip setStatus(Started)")
            return
        }
        setStatus(VpnStatus.Started)
        // §637 — старт удался: ошибка прошлой попытки (id=2) больше не актуальна.
        notification.cancelAlert()
        // Задача 811 — пометка «поднять VPN после пересборки» (§768) пережила
        // бы свой повод: VPN уже поднят, и следующее открытие окна подняло бы
        // его снова после ручного стопа. Окно забирает её при открытии раньше
        // своего старта, так что отложенный старт этим не теряется.
        if (ConfigFile.takeStartAfterRebuild(service)) {
            Log.i(TAG, "[vpn] started — the deferred start-after-rebuild mark is dropped")
        }
        // §707 итер. 7 — «📋 Send clipboard», «Поделиться» и «Send to device»:
        // есть ли узел Tailscale с Allow Taildrop (уведомление ниже
        // рисуется уже с этим знанием).
        runCatching { TaildropClip.onConfig(service, config) }
            .onFailure { Log.w(TAG, "taildrop clip surfaces failed: ${it.javaClass.simpleName}") }

        // §122 Фаза 0 — поднять CommandClient-канал. ПОСЛЕ startCommandServer()
        // и Started: command.sock существует только когда сервер запущен.
        // §745 — здесь только сервисный клиент (openconnect, подпись узла,
        // Taildrop из уведомлений). Статус-стрим, экран и профайлер — клиент
        // экрана (`ScreenCoreSession`, ниже): без подключённого окна он не
        // поднимается. Нативных читателей у статус-стрима нет.
        runCatching {
            val cc = ServiceCommandClient(commandClientHost)
            CoreSession.open(cc)
            WakeGroupCheck.log.started()
            current = this
            CommandLane.warningSink = laneWarningSink
            // §654 C — статус openconnect (второй фактор / SSO): подписка, если
            // в конфиге есть такой endpoint; Dart для этого не нужен.
            cc.syncOpenConnectStatus(ConfigManager.load())
            // Автосмена узла в автогруппе Направления — событие и счётчик
            // без окна (AutoSwitch).
            cc.syncAutoSwitchWatch(ConfigManager.load(), BootReceiver.directionAutoTags(service), coreRestarted = true)
        }.onFailure { Log.w(TAG, "ServiceCommandClient start failed: ${it.message}") }
        // Выбор групп, сделанный без VPN, — ядру (PendingGroupPicks): ядро
        // взяло члена из `cache.db`, а не из `default` конфига.
        applyPendingGroupPicks()
        // §747 — клиент экрана: создаётся, только если окно подключено; иначе —
        // когда оно подключится (`UiPresence`).
        runCatching { ScreenCoreSession.ensure() }

        // §223 Часть B (#23) — если UI не открывался (старт с QS-плитки → нет
        // Flutter-движка → Dart не прислал лейбл), через ~3с сами читаем
        // выбранную ноду одним unary-pull'ом и рисуем подтекст. serviceScope:
        // отменяется в onDestroy/stop → не рисуем шторку мёртвого туннеля.
        serviceScope.launch {
            delay(NOTIFICATION_SNAPSHOT_DELAY_MS)
            // Stop/reload успел / Dart уже прислал лейбл (UI открыт) → молчим:
            // Dart-источник авторитетнее (знает selectedGroup, ловит и смены).
            if (status != VpnStatus.Started) return@launch
            if (ConfigManager.notificationText.isNotEmpty()) return@launch
            val label = CoreSession.client?.selectedNodeLabel(ConfigManager.load())
            if (label.isNullOrEmpty()) return@launch
            ConfigManager.setNotificationText(label)
            withContext(Dispatchers.Main) {
                if (status == VpnStatus.Started) {
                    notification.show(ConfigManager.notificationTitle, label)
                }
            }
        }

        withContext(Dispatchers.Main) {
            // §123 — подтекст = тег активной ноды / route.final (из Dart через
            // setNotificationText). Пусто → fallback на статус "Connected".
            notification.show(
                ConfigManager.notificationTitle,
                ConfigManager.notificationText.ifEmpty {
                    L10n.str(service, R.string.status_connected)
                },
            )
        }
    }

    /// §049 F1 — `CommandServer(handler=this, platform=platformInterface)`
    /// с двумя разными Java instances (port из reference 1.13.11).
    private fun startCommandServer() {
        // §236 — VPN приоритетнее probe-сессии: если юзер запускает туннель
        // при живом Test servers, глушим probe (он держит command.sock —
        // второй CommandServer на том же basePath не поднимется).
        // §236 — проба без туннеля держит свой командный сервер на том же
        // сокете: остановить её (§747, итерация 2 — проба снова в процессе
        // сервиса, согласования между процессами нет).
        runCatching { ProbeSession.stop() }
        val cs = newCommandServer(this, platformInterface)
            ?: error("core returned no command server")
        cs.start()
        commandServer.set(cs)
    }

    private fun doStop() {
        Log.d(TAG, "[vpn] doStop ENTER status=${status.name} receiverRegistered=$receiverRegistered")
        if (status == VpnStatus.Stopped || status == VpnStatus.Stopping) {
            Log.w(TAG, "[vpn] doStop GUARD — already ${status.name}, return without action")
            return
        }
        setStatus(VpnStatus.Stopping)

        if (receiverRegistered) {
            Log.d(TAG, "[vpn] unregisterReceiver from doStop")
            runCatching { service.unregisterReceiver(receiver) }
            receiverRegistered = false
        }
        notification.stop()

        // §668 — каждый шаг в своём потоке с потолком времени и сторожем
        // (StopTrace): зависший Go-вызов больше не держит службу в Stopping, а
        // журнал приложения называет шаг и получает дамп горутин. Потолок
        // closeCommandServer НЕ МЕНЬШЕ 15 с: штатное закрытие конфига с многими
        // WG длится 10–17 с (§287), короткий потолок объявил бы Stopped раньше,
        // чем ядро отпустит порты. Scope — forceStopScope: onDestroy его не
        // отменяет.
        val trace = newStopTrace("doStop")
        forceStopScope.launch {
            trace.mark(stopSnapshot())
            trace.step("closeFileDescriptor", 3_000) { closeFileDescriptor("doStop") }
            trace.step("DefaultNetworkMonitor.stop", 3_000) {
                runBlocking { DefaultNetworkMonitor.stop() }
            }
            trace.step("closeCommandServer", 20_000) { closeCommandServerAtomic("doStop", trace) }

            withContext(Dispatchers.Main) {
                // Force-stop мог опередить (статус уже Stopped), служба могла
                // быть уничтожена — тогда статус не наш, не трогаем.
                if (destroyed || status != VpnStatus.Stopping) {
                    trace.mark("finish skipped: destroyed=$destroyed status=${status.name}")
                    return@withContext
                }
                // §747 — сначала остановка сервиса, потом объявление Stopped.
                // Объявление будит ждущих (`stopAwait`, ответ окну), и они тут
                // же шлют новый старт: остановка, дошедшая до системы после
                // него, сносила сервис, уже принявший старт. Теперь система
                // получает остановку раньше, чем кто-либо узнаёт о Stopped; а
                // номер ([StartLedger.stopToken]) страхует обратный порядок —
                // старт, запрошенный раньше (плитка, приёмник), остановку
                // отменяет и исполняется на этом же экземпляре.
                // Вторая линия к [TunFdGate]: дескриптор, который всё же
                // оказался открыт к концу остановки, закрывается до Stopped.
                if (tunFd.peek() != null) closeFileDescriptor("doStop-final")
                trace.mark("cleanup done → stopSelf(${ledger.stopToken()}) + setStatus(Stopped)")
                service.stopSelf(ledger.stopToken())
                setStatus(VpnStatus.Stopped)
            }
            if (trace.abandoned) afterCoreAbandoned(trace)
        }
    }

    /// §668 — трасса остановки. Строки идут в logcat и в журнал приложения
    /// (поток core-лога → AppLog). warn-строки — `Log.e`: `logcat_tail` пака
    /// поддержки снимается с уровнем E.
    private fun newStopTrace(path: String) =
        StopTrace(
            path, service.filesDir,
            emit = { line, warn ->
                if (warn) Log.e(TAG, line) else Log.i(TAG, line)
                appLogLine("${if (warn) "WARN" else "INFO"} $line")
            },
            versions = ::stopDumpVersions,
        )

    /// Версии для заголовка дампа зависшей остановки. Версия ядра — только
    /// запомненная (`NativeCache`, §747): звать ядро из зависшей остановки
    /// нельзя, оно может не ответить.
    private fun stopDumpVersions(): String {
        val info = service.packageManager.getPackageInfo(service.packageName, 0)
        val code = androidx.core.content.pm.PackageInfoCompat.getLongVersionCode(info)
        val core = NativeCache.coreVersion(service, info.lastUpdateTime) ?: "unknown"
        return "app=${info.versionName} build=$code core=$core"
    }

    /// §668 — снимок контекста на входе остановки. Читается вне Main
    /// (конфиг — файл).
    private fun stopSnapshot(): String {
        val now = SystemClock.elapsedRealtime()
        fun ago(t: Long) = if (t == 0L) "never" else "${(now - t) / 1000}s"
        var wg = -1
        var total = -1
        runCatching {
            val eps = JSONObject(ConfigManager.load()).optJSONArray("endpoints")
            total = eps?.length() ?: 0
            // WG, AWG и WARP — один тип ядра `wireguard`.
            wg = (0 until total).count { eps!!.optJSONObject(it)?.optString("type") == "wireguard" }
        }
        val idle = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            runCatching { BoxApplication.powerManager.isDeviceIdleMode.toString() }.getOrDefault("?")
        } else "n/a"
        return "snapshot status=${status.name} wg_endpoints=$wg endpoints=$total " +
            "since: pause=${ago(lastPauseAt)} wake=${ago(lastWakeAt)} " +
            "reset_network=${ago(lastResetNetworkAt)} reload=${ago(lastReloadAt)} device_idle=$idle"
    }

    /// §129 — жёсткая остановка, когда ядро ЗАВИСЛО вхолостую (detour AWG→WG, #2):
    /// dial наружу заклинило, `setStatus(Stopped)` от ядра не приходит, обычный
    /// `doStop` повисает на teardown-вызовах в Go (`closeFileDescriptor` /
    /// `closeCommandServerAtomic`) и НЕ доходит до `stopSelf()`. Сервис остаётся
    /// жить и роутить вхолостую (tun0 поднят, 0 трафика).
    ///
    /// §140 — порядок ИСПРАВЛЕН: раньше `stopSelf()` шёл ДО фонового teardown'а на
    /// `serviceScope`. `stopSelf()` → `onDestroy` → `serviceScope.cancel()` отменял
    /// teardown на полпути, не успев закрыть Clash-порт 63130 → след. старт падал с
    /// `bind: address already in use` (см. `stopAndAlert`). Теперь:
    ///   1. UI/нотификацию гасим синхронно на Main СРАЗУ (`unregisterReceiver`,
    ///      `notification.stop()`, `setStatus(Stopped)`) — кнопка разблокируется
    ///      немедленно, НЕ ждём ядро (замысел §129 сохранён).
    ///   2. teardown ядра + `stopSelf()` — на `forceStopScope` (его `onDestroy` НЕ
    ///      отменяет!). `stopSelf()` вызывается ПОСЛЕ `closeCommandServerAtomic`,
    ///      как в `doStop`. Зависший Go-вызов бросается по потолку 2 с (§668:
    ///      поток шага StopTrace) и не блокирует ни `stopSelf()`, ни уже разблокированный UI.
    ///   3. НЕТ guard'а на `Stopping` — force обязан пройти, даже когда `doStop`
    ///      уже застрял в `Stopping`.
    ///
    /// Идемпотентно: если уже `Stopped` — no-op. Teardown-функции тоже идемпотентны
    /// (`AtomicReference.getAndSet(null)`), повторный вызов безопасен.
    ///
    /// [alert] — причина для человека (ядро не поднялось в срок): уведомление
    /// «Error», запись [LastCoreStop] и `Stopped` с причиной — плашка окна.
    /// [coreStuck] — вызов ядра заведомо висит (старт или перезапуск не
    /// вернулся): ядро брошено, даже если шаги остановки уложатся в потолки.
    private fun doForceStop(alert: String? = null, coreStuck: Boolean = false) {
        Log.w(TAG, "[vpn] doForceStop ENTER status=${status.name} receiverRegistered=$receiverRegistered alert=${alert != null}")
        if (status == VpnStatus.Stopped) {
            Log.d(TAG, "[vpn] doForceStop — already Stopped, no-op")
            return
        }
        if (alert != null) {
            LastCoreStop.save(service, alert, null)
            runCatching {
                notification.showAlert(L10n.str(service, R.string.notification_error_title), alert)
            }.onFailure { Log.w(TAG, "doForceStop: alert notification failed: ${it.message}") }
        }

        // 1. UI/нотификацию гасим синхронно на Main СРАЗУ — это дёшево и не виснет.
        // Кнопка разблокируется немедленно, не дожидаясь teardown'а ядра.
        if (receiverRegistered) {
            runCatching { service.unregisterReceiver(receiver) }
            receiverRegistered = false
        }
        notification.stop()
        if (alert != null) setStatus(VpnStatus.Stopped, error = alert) else setStatus(VpnStatus.Stopped)
        Log.w(TAG, "[vpn] doForceStop — UI/notification stopped, teardown+stopSelf on forceStopScope")

        // 2. Teardown ядра, затем stopSelf() — на forceStopScope (onDestroy его НЕ
        // отменяет). stopSelf() ПОСЛЕ закрытия Clash-порта 63130, иначе он зависнет
        // на след. старте (§140 регресс-фикс; порядок как в doStop).
        //
        // §668 — шаги через StopTrace: прежний `withTimeout(2_000)` вокруг
        // блокирующего JNI-вызова не ограничивал ничего (таймаут кооперативный,
        // возвращается только вместе с вызовом). Теперь 2 с действуют.
        val trace = newStopTrace("doForceStop")
        // Поколение туннеля, который останавливаем: Stopped уже объявлен, и
        // пока идёт доводка, может начаться новый старт.
        val gen = ledger.generation
        forceTeardown = forceStopScope.launch {
            trace.mark(stopSnapshot())
            if (alert != null) trace.mark("reason: $alert", warn = true)
            if (coreStuck) trace.reportStuck("core call (start or restart over its limit)", 0)
            trace.step("closeFileDescriptor", 2_000) { closeFileDescriptor("doForceStop") }
            trace.step("DefaultNetworkMonitor.stop", 2_000) {
                runBlocking { DefaultNetworkMonitor.stop() }
            }
            trace.step("closeCommandServer", 2_000) { closeCommandServerAtomic("doForceStop", trace) }
            withContext(Dispatchers.Main) {
                if (destroyed) {
                    trace.mark("finish skipped: destroyed")
                    return@withContext
                }
                if (!ledger.owns(gen)) {
                    // Начался новый старт — сервис принадлежит ему.
                    trace.mark("teardown done — a newer start owns the service, not stopping")
                    return@withContext
                }
                trace.mark("teardown done → stopSelf(${ledger.stopToken()})")
                service.stopSelf(ledger.stopToken())
            }
            if (coreStuck || trace.abandoned) afterCoreAbandoned(trace)
        }
    }

    /// Ядро брошено (его вызов висит в своём потоке): дождаться дампа горутин
    /// и отдать процесс VPN на завершение — следующий старт пойдёт в чистом
    /// процессе ([BgLifecycle.coreAbandoned]). Зовётся после `stopSelf` и
    /// `Stopped`: иначе START_STICKY мог бы поднять сервис заново.
    private fun afterCoreAbandoned(trace: StopTrace) {
        val app = service.applicationContext
        // Граница закрыта сразу: Start, нажатый после Stopped, уйдёт в новый
        // процесс, а не к брошенному ядру.
        BgLifecycle.closeForAbandonedCore()
        val t0 = SystemClock.elapsedRealtime()
        trace.awaitDump(ABANDON_DUMP_WAIT_MS)
        val waited = SystemClock.elapsedRealtime() - t0
        BgLifecycle.coreAbandoned(app, (BgLifecycle.DELAY_ABANDONED_MS - waited).coerceAtLeast(0L))
    }

    /// Старт ограничен сроком ([CoreHangLimits.startMs]) в самой службе: порог
    /// окна есть, только пока окно открыто, а старт с плитки, автозапуска или
    /// автоматизации идёт и без него. Не уложился — принудительная остановка с
    /// причиной; поколение [gen] — старт этого вызова, а не следующий.
    private fun armStartLimit(gen: Int) =
        serviceScope.launch {
            val (nodes, endpoints) = CoreHangLimits.count(ConfigManager.load())
            val limit = CoreHangLimits.startMs(nodes, endpoints, CoreHangLimits.overrideMs(service))
            appLogLine("INFO [vpn] start limit armed: ${limit}ms (nodes=$nodes endpoints=$endpoints)")
            delay(limit)
            withContext(Dispatchers.Main) {
                if (destroyed || status != VpnStatus.Starting || !ledger.owns(gen)) return@withContext
                hungStart = gen
                appLogLine("WARN [vpn] core start did not finish in ${limit}ms — force stop")
                UsageEvents.count(service, USAGE_START_TIMEOUT, split = true)
                doForceStop(
                    alert = L10n.str(service, R.string.stop_alert_start_timeout,
                        CoreHangLimits.seconds(limit).toInt()),
                    coreStuck = true,
                )
            }
        }

    /// Перезапуск ядра на живом VPN ограничен сроком
    /// ([CoreHangLimits.reloadMs]): статус всё время `Started`, порог окна его
    /// не видит. Не уложился — принудительная остановка с причиной.
    private fun armReloadLimit(seq: Int, config: String) =
        serviceScope.launch {
            val (nodes, endpoints) = CoreHangLimits.count(config)
            val limit = CoreHangLimits.reloadMs(nodes, endpoints, CoreHangLimits.overrideMs(service))
            appLogLine("INFO [vpn] reload limit armed: ${limit}ms (nodes=$nodes endpoints=$endpoints)")
            delay(limit)
            withContext(Dispatchers.Main) {
                if (destroyed || status != VpnStatus.Started || reloadSeq.get() != seq) return@withContext
                hungReload = seq
                appLogLine("WARN [vpn] core restart did not finish in ${limit}ms — force stop")
                UsageEvents.count(service, USAGE_STOPPED_ITSELF, split = true)
                doForceStop(
                    alert = L10n.str(service, R.string.stop_alert_restart_timeout,
                        CoreHangLimits.seconds(limit).toInt()),
                    coreStuck = true,
                )
            }
        }

    /// [coreError] — Фича 478 / Д-1: сырой текст ядра без обёрток, если отказ
    /// пришёл ОТ ЯДРА. [message] для него — лишь локализованная витрина;
    /// страховка разбирает именно сырой.
    ///
    /// [usage] — статистика использования: номер причины несостоявшегося
    /// старта (по умолчанию «прочее»; 0 — не считать). Отказ на поднятом
    /// туннеле (перезапуск ядра) — «туннель остановился сам».
    private suspend fun stopAndAlert(
        message: String,
        coreError: String? = null,
        usage: Int = USAGE_START_OTHER,
    ) {
        if (hungStart == ledger.generation) {
            // Старт уже остановлен по сроку с причиной; запоздалый отказ того же
            // вызова ядра («VPN is stopping») — его следствие, а не причина.
            Log.w(TAG, "stopAndAlert after the start limit — ignored: $message")
            appLogLine("WARN [vpn] core start failed after its limit — ignored: $message")
            return
        }
        if (usage != 0) {
            UsageEvents.count(
                service,
                if (status == VpnStatus.Started) USAGE_STOPPED_ITSELF else usage,
                split = true,
            )
        }
        Log.e(TAG, "stopAndAlert: $message")
        // Ядро не поднялось: причина ждёт окно, которое откроют позже.
        // Структурные `alert:` (разрешения) окно показывает диалогом само.
        if (!message.startsWith("alert:")) LastCoreStop.save(service, message, coreError)
        // CRITICAL: full sing-box teardown ДО stopSelf'а. Раньше пропускали
        // closeFileDescriptor / closeCommandServerAtomic / DefaultNetworkMonitor.stop —
        // CommandServer держал binding на Clash API port (63130) даже после
        // service stop, и retry start VPN failed с
        // `external controller listen error: bind: address already in use`.
        // Same teardown sequence что и `doStop`, но в Main thread без
        // serviceScope.launch (мы уже в suspend) и с error message в
        // `setStatus(Stopped)` вместо silent stop.
        closeFileDescriptor("stopAndAlert")
        DefaultNetworkMonitor.stop()
        closeCommandServerAtomic("stopAndAlert: $message")

        withContext(Dispatchers.Main) {
            // §605 — ошибка идёт отдельным уведомлением (id=2): постоянное
            // (id=1) снимается `notification.stop()` ниже и уносило бы текст с
            // собой — пользователь фонового старта ошибки не видел.
            // Структурный `alert:<type>:<details>` разбирает Flutter (диалог),
            // сырой код в шторку не выводим.
            if (!message.startsWith("alert:")) {
                notification.showAlert(
                    L10n.str(service, R.string.notification_error_title), message)
            }
            if (receiverRegistered) {
                runCatching { service.unregisterReceiver(receiver) }
                receiverRegistered = false
            }
            notification.stop()
            // §747 — остановка раньше объявления Stopped, как в doStop.
            service.stopSelf(ledger.stopToken())
            setStatus(VpnStatus.Stopped, error = message, coreError = coreError)
        }
    }

    /// §276 — [revoked] = «Stopped пришёл из onRevoke» (слот забрало другое
    /// VPN-приложение). Не отдельное значение VpnStatus: см. EXTRA_REVOKED.
    /// Всегда идёт в паре с [error], поэтому dedup-guard ниже его не глотает.
    private fun setStatus(
        newStatus: VpnStatus,
        error: String? = null,
        revoked: Boolean = false,
        coreError: String? = null,
    ) {
        // §122 — дедупликация. Несколько teardown-путей (doStop/doForceStop/
        // onRevoke/exit) могут выстрелить `setStatus(Stopped)` повторно, в т.ч.
        // запоздалый `Stopped` ПОСЛЕ нового `Started` при быстром reconnect.
        // Без guard'а такой stale-broadcast долетал в Dart как `disconnected` и
        // обнулял live-state (groups/nodes пустели «иногда»). Идемпотентный
        // повтор того же статуса без error — no-op (не шлём broadcast, не дёргаем
        // плитку/shortcuts). error-несущий повтор пропускаем (важно для UI).
        if (status == newStatus && error == null) {
            Log.d(TAG, "[vpn] setStatus(${newStatus.name}) — same status, dedup (no broadcast)")
            return
        }
        Log.d(TAG, "[vpn] setStatus(${newStatus.name})${if (error != null) " error=$error" else ""} — sendBroadcast")
        status = newStatus
        BoxVpnService.setCurrentStatus(newStatus, revoked)
        // §428 — туннель поднялся: окно sticky-рестартов закрыто, туннель
        // «желателен», сторож взведён. Stopped (любой явный путь: doStop /
        // doForceStop / onRevoke / stopAndAlert / exit) — желание снято,
        // сторож снят. Гибель процесса сюда не приходит — на то и сторож.
        val appCtx = service.applicationContext
        vpnDesiredAfter(newStatus)?.let { BootReceiver.setVpnDesired(appCtx, it) }
        when (newStatus) {
            VpnStatus.Started -> {
                // Статистика использования — суточные счётчики: старт туннеля.
                UsageJournal.onStarted(appCtx)
                // Статистика: туннель поднят — разбудить проверку «пора ли» и
                // без окна (регистрация при первом подключении с плитки).
                com.leadaxe.lxbox.bgupdate.BackgroundUpdate.kickUsage(appCtx)
                LastCoreStop.clear(appCtx)
                BootReceiver.resetStickyRestarts(appCtx)
                watchdogJob?.cancel()
                watchdogJob = VpnWatchdog.startTicker(
                    appCtx, serviceScope,
                    isStarted = { status == VpnStatus.Started },
                    // §223 D — раз в минуту: нет уведомления среди активных →
                    // выставить заново.
                    onTick = {
                        reshowNotification(NotificationTrace.REASON_TICK)
                        UsageJournal.onAlive(appCtx)
                    },
                )
            }
            VpnStatus.Stopped -> {
                UsageJournal.onStopped(appCtx)
                BgLifecycle.startSettled()
                watchdogJob?.cancel()
                watchdogJob = null
                VpnWatchdog.disarm(appCtx)
            }
            else -> {}
        }

        // §276 — revoke НЕ меняет teardown: статус остаётся Stopped, поэтому
        // stopCompleter разблокируется как обычно (stopVPN/reconnect/force-stop
        // не виснут).
        if (newStatus == VpnStatus.Stopped) {
            BoxVpnService.completeStopIfWaiting()
        }
        service.sendBroadcast(
            Intent(BoxVpnService.BROADCAST_STATUS).apply {
                `package` = service.packageName
                putExtra(BoxVpnService.EXTRA_STATUS, newStatus.name)
                if (error != null) putExtra("error", error)
                if (revoked) putExtra(BoxVpnService.EXTRA_REVOKED, true)
                // Фича 478 / Д-1 — сырой текст ядра рядом с локализованным.
                if (!coreError.isNullOrEmpty()) {
                    putExtra(BoxVpnService.EXTRA_CORE_ERROR, coreError)
                }
                // §747 — весь снимок туннеля с меткой порядка: окно в другом
                // процессе ведёт по нему свою копию `TunnelState`.
                BgEvents.putWire(this, TunnelState.wire())
            }
        )
        runCatching { LxBoxTileService.refreshTile(service.applicationContext) }
            .onFailure { Log.w(TAG, "refreshTile failed: ${it.message}") }
        runCatching { QuickShortcuts.refresh(service.applicationContext) }
            .onFailure { Log.w(TAG, "QuickShortcuts.refresh failed: ${it.message}") }
    }

    @RequiresApi(Build.VERSION_CODES.M)
    private fun onIdleModeChanged() {
        if (commandServer.get() == null) return
        if (BoxApplication.powerManager.isDeviceIdleMode) {
            lastPauseAt = SystemClock.elapsedRealtime()
            powerLane.post("pause(idle)") {
                commandServer.get()?.pause()
                WakeGroupCheck.log.paused()
            }
        } else {
            lastWakeAt = SystemClock.elapsedRealtime()
            powerLane.post("wake(idle)") {
                commandServer.get()?.wake()
                WakeGroupCheck.log.woke()
            }
            scheduleWakeGroupCheck()
        }
    }

    private fun wallSeconds(): Long = System.currentTimeMillis() / 1000

    /// Задача 795 (11.12) — после wake ядра проверить опоздавшие авто-группы
    /// fastest ([WakeGroupCheck]). Через [WakeGroupCheck.DELAY_MS]: сеть после
    /// экрана / Doze поднимается не сразу. Новое пробуждение отменяет прежний
    /// отложенный запуск; к моменту запуска ядро должно бодрствовать и сеть
    /// должна быть.
    @Volatile private var wakeGroupCheckJob: kotlinx.coroutines.Job? = null

    private fun scheduleWakeGroupCheck() {
        wakeGroupCheckJob?.cancel()
        wakeGroupCheckJob = serviceScope.launch {
            delay(WakeGroupCheck.DELAY_MS)
            if (!WakeGroupCheck.log.awake()) return@launch
            if (DefaultNetworkMonitor.defaultNetwork == null) return@launch
            val cc = CoreSession.client ?: return@launch
            runCatching {
                val due = WakeGroupCheck.runAfterWake(cc, ConfigManager.load(), wallSeconds())
                if (due.isNotEmpty()) Log.d(TAG, "[vpn] wake: overdue groups checked n=${due.size}")
            }.onFailure { Log.w(TAG, "wake group check failed: ${it.message}") }
        }
    }

    // -------------------------------------------------------------------------
    // CommandServerHandler overrides
    // -------------------------------------------------------------------------

    /// §049 F4 — без status-flap (Started → Starting → Started) при reload.
    /// Match reference (`BoxService.kt:192-249 serviceReload0`).
    ///
    /// §141 P1.1a — JNI no-throw (§050/§128): этот метод зовётся Go-ядром через
    /// `CommandServerHandler`. Раньше runCatching покрывал только
    /// `cs.startOrReloadService`, а внешнее тело (`notification.stop()`,
    /// `setStatus`, `ConfigManager.load`, `serviceScope.launch`) — нет: любой их
    /// throw пролетел бы через JNI = `Runtime::Abort` всего процесса. Оборачиваем
    /// всё тело внешним runCatching.
    override fun serviceReload() {
        lastReloadAt = SystemClock.elapsedRealtime()
        runCatching {
            val cs = commandServer.get() ?: run {
                Log.w(TAG, "serviceReload: commandServer == null, treating as fresh start")
                notification.stop()
                tunFd.allow()
                setStatus(VpnStatus.Starting)
                serviceScope.launch { startSingbox(ledger.generation, guarded = false) }
                return@runCatching
            }
            val config = ConfigManager.load()
            if (config.isBlank() || config == "{}") {
                Log.e(TAG, "serviceReload: empty config")
                return@runCatching
            }
            val seq = reloadSeq.incrementAndGet()
            val limitJob = armReloadLimit(seq, config)
            val result = runCatching { cs.startOrReloadService(config, buildOverrideOptions(config)) }
            limitJob.cancel()
            if (hungReload == seq) {
                // Брошен по сроку: служба уже остановлена с причиной, процесс
                // уходит. Ни Started-хвостов, ни второй остановки.
                Log.w(TAG, "serviceReload: returned after its limit (ok=${result.isSuccess}) — ignored")
                appLogLine("WARN [vpn] core restart returned after its limit — ignored")
                return@runCatching
            }
            result
                .onSuccess {
                    TunnelState.reloadDone()
                    // §654 C — после reload прежний стрим статуса мог
                    // закончиться молча, а состав endpoint'ов — смениться.
                    runCatching { CoreSession.client?.syncOpenConnectStatus(config) }
                    // 605 — потоки соединений и DNS закончились вместе с
                    // прежним экземпляром ядра: запись Profiler и Statistics.
                    runCatching { ScreenCoreSession.client?.resubscribeAfterReload() }
                        .onFailure { Log.w(TAG, "resubscribe after reload failed: ${it.message}") }
                    // Состав автогрупп Направлений мог смениться (AutoSwitch).
                    runCatching {
                        CoreSession.client?.syncAutoSwitchWatch(config, BootReceiver.directionAutoTags(service), coreRestarted = true)
                    }
                    // Выбор групп, сделанный без VPN, — ядру (PendingGroupPicks).
                    applyPendingGroupPicks()
                    // §707 итер. 7 — узел с Allow Taildrop появился или
                    // пропал: пункты и кнопка уведомления — следом.
                    runCatching {
                        if (TaildropClip.onConfig(service, config) && status == VpnStatus.Started) {
                            serviceScope.launch(Dispatchers.Main) {
                                if (status == VpnStatus.Started) {
                                    notification.show(
                                        ConfigManager.notificationTitle,
                                        ConfigManager.notificationText.ifEmpty {
                                            L10n.str(service, R.string.status_connected)
                                        },
                                    )
                                }
                            }
                        }
                    }.onFailure { Log.w(TAG, "taildrop clip surfaces failed: ${it.javaClass.simpleName}") }
                }
                .onFailure {
                    // Ядро при перезапуске уже закрыло прежний экземпляр, новый
                    // не поднялся: ядра нет. Раньше служба оставалась Started с
                    // открытым туннелем — VPN «включён», весь трафик в никуда.
                    // Теперь — как неудачный старт: туннель закрыт, причина в
                    // уведомлении и на плашке окна ([LastCoreStop]).
                    Log.e(TAG, "serviceReload failed", it)
                    val core = it.message ?: ""
                    serviceScope.launch {
                        stopAndAlert(
                            L10n.str(service, R.string.stop_alert_start_failed, core),
                            coreError = core,
                        )
                    }
                }
        }.onFailure { Log.e(TAG, "serviceReload: unexpected error (swallowed)", it) }
    }

    override fun serviceStop() { doStop() }

    /// §124 — «тень» поверх конфига: докрутки, которых НЕ должно быть в
    /// сохранённом конфиге (диагностируемом через `GET /config`). OverrideOptions
    /// модифицирует только in-memory parsed options ядра (`daemon/instance.go`
    /// `parseConfig` → append), сам `singbox_config.json` не трогает.
    ///
    /// Что кладём:
    /// - **self** (`com.leadaxe.lxbox`) → `includePackage`, **ТОЛЬКО в allow-режиме**.
    ///   В allow наш UID иначе выпадает из tun по whitelist'у; добавляем себя,
    ///   чтобы egress ядра (вместе с `protect(fd)`) гарантированно проходил.
    ///   ⛔ В deny self НЕ добавляем: иначе include(self из override) +
    ///   exclude(юзер из конфига) в одном tun → Android `Builder` получит и
    ///   `addAllowedApplication`, и `addDisallowedApplication` →
    ///   `UnsupportedOperationException`. Режим выводим из самого конфига:
    ///   наличие `include_package` = allow (его пишет post-step `tun_packages.dart`).
    /// - **autoRedirect** — root-only tproxy-фича (`auto_redirect` в sing-tun,
    ///   работает лишь на рутированном Android). Провод из persistent-флага
    ///   `BootReceiver.isAutoRedirect` (default false); UI-тоггла пока нет.
    private fun buildOverrideOptions(config: String): OverrideOptions {
        // §124 — autoRedirect: root-only tproxy. Провод из persistent-флага
        // (default false). UI-тоггла пока нет — флаг управляется через prefs/adb;
        // на не-root устройстве ядро вернёт ошибку, поэтому дефолт false безопасен.
        val autoRedirect = BootReceiver.isAutoRedirect(service)

        val isAllowMode = runCatching {
            val inbounds = JSONObject(config).optJSONArray("inbounds") ?: return@runCatching false
            for (i in 0 until inbounds.length()) {
                val inb = inbounds.optJSONObject(i) ?: continue
                if (inb.optString("type") == "tun") {
                    return@runCatching inb.has("include_package")
                }
            }
            false
        }.getOrDefault(false)

        if (isAllowMode) {
            Log.d(TAG, "[vpn] override: +self (${service.packageName}) — allow-mode")
        }
        return OverrideOptions(
            autoRedirect = autoRedirect,
            includePackage = if (isAllowMode) listOf(service.packageName) else emptyList(),
            excludePackage = emptyList(),
        )
    }

    /// §049 F17 — реальный state HTTP-proxy для Clash dashboard.
    /// Match reference: cast service → VPNService и читаем флаги (у нас
    /// `BoxVpnService` хранит их как `@JvmField`-properties).
    ///
    /// §141 P1.1a — JNI no-throw: геттер зовётся Go-ядром через
    /// `CommandServerHandler`. На любой сбой возвращаем пустой `SystemProxyStatus()`
    /// (available=false/enabled=false), а не даём исключению пролететь в JNI.
    override fun getSystemProxyStatus(): SystemProxyStatus = runCatching {
        val vpn = service as? BoxVpnService
        SystemProxyStatus(
            available = vpn?.systemProxyAvailable ?: false,
            enabled = vpn?.systemProxyEnabled ?: false,
        )
    }.getOrElse {
        Log.e(TAG, "getSystemProxyStatus failed (fail-safe empty)", it)
        SystemProxyStatus(available = false, enabled = false)
    }

    // §141 P1.1a — делегирует в serviceReload(), который теперь сам no-throw.
    override fun setSystemProxyEnabled(isEnabled: Boolean) { serviceReload() }

    // ─── libbox 1.14: новые методы CommandServerHandler ──────────────────
    // sing-box 1.14 влил SSH-агент и debug-хук намеренного краша. Для Android
    // VPN-клиента не используем.

    /** SSH-agent forwarding не поддерживаем на Android. Error-метод — gomobile
     *  ловит исключение, до JNI Runtime::Abort не доходит. */
    override fun connectSSHAgent(): Int =
        throw UnsupportedOperationException("SSH agent not supported on Android")

    /** Debug-хук намеренного краша ядра — нам не нужен, no-op. */
    override fun triggerNativeCrash() {}

    /// §043: sing-box log lines проходят сюда независимо от `log.level`
    /// в конфиге. INFO+ уходят в окно (EventChannel "lxbox/coreLog").
    ///
    /// §747 — окно в другом процессе: строки идут каналом событий
    /// ([BgEventPipe]). Свойства прежнего конвейера (F22) сохранены там же:
    /// - поток ядра не блокируется: строка кладётся в ограниченную очередь
    ///   (4096), при переполнении отбрасывается;
    /// - в Dart строки уходят пачками `List<String>` до 200 за кадр.
    override fun writeDebugMessage(message: String) {
        // §747 — никто не слушает (окно не подписано на лог или его процесса
        // нет) — не форматировать: гейт первой строкой, как раньше.
        if (!BgEventPipe.logActive) return
        val plain = ansiEscapeRe.replace(message, "")
        if (!coreLogsVerbose && traceDebugRe.containsMatchIn(plain)) return
        BgEventPipe.logLine(plain)
    }

    /// Пары [PendingGroupPicks] — ядру новой сессии. Сразу после `Started`
    /// ядро может ещё не отвечать на список групп: короткие повторы, пока
    /// туннель запущен. Старт не ждёт.
    private fun applyPendingGroupPicks() {
        val dir = service.filesDir
        if (!java.io.File(dir, PendingGroupPicks.FILE).exists()) return
        serviceScope.launch {
            repeat(PENDING_PICKS_ATTEMPTS) {
                if (status != VpnStatus.Started) return@launch
                val cc = CoreSession.client ?: return@launch
                val r = runCatching {
                    PendingGroupPicks.applyIn(dir, PendingGroupPicks.coreOf(cc), fresh = true) {
                        // logcat — всегда; журнал приложения — если окно его слушает.
                        Log.i(TAG, it)
                        appLogLine("INFO [vpn] $it")
                    }
                }.getOrElse {
                    Log.w(TAG, "pending group picks failed: ${it.message}")
                    return@launch
                }
                // Ядро о `selectOutbound` кадра групп не шлёт: окну, если оно
                // подключено, — свежий снимок.
                if (r > 0) runCatching { ScreenCoreSession.client?.pushGroupsSnapshot() }
                if (r != PendingGroupPicks.NOT_READY) return@launch
                delay(PENDING_PICKS_STEP_MS)
            }
        }
    }

    /// §668 — своя строка в журнал приложения тем же каналом, что core-лог,
    /// но без ANSI-strip и без фильтра TRACE/DEBUG: в стеках горутин эти
    /// слова не должны глушить запись.
    private fun appLogLine(text: String) {
        BgEventPipe.appLine(text)
    }

    private val ansiEscapeRe = Regex("\\u001B\\[[0-9;]*[A-Za-z]|\\u001B")
    private val traceDebugRe = Regex("\\b(TRACE|DEBUG)\\b")

    /// `sendNotification` (spec §036) — system notification с clickable ссылкой.
    /// Sing-box зовёт `sendNotification` через PlatformInterface (на BoxVpnService),
    /// который форвардит сюда.
    fun sendNotification(notification: io.nekohasekai.libbox.Notification) {
        val context = service.applicationContext
        // §707 — приём Taildrop: свой канал, своё id на файл, тап открывает
        // вкладку Network узла. Тело несёт имена файла и устройства — в
        // журнал не пишется.
        if (Taildrop.isCoreNotification(notification.identifier)) {
            sendTaildropNotification(context, notification)
            return
        }
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        // Канал — на вид уведомления, без тега узла (`…/<тег>`): иначе в
        // настройках Android был бы свой канал на каждый узел.
        val channelId = notification.identifier.substringBefore('/')
            .ifBlank { "lxbox-core" }
        val channelName = notification.typeName.ifBlank {
            L10n.str(context, R.string.core_channel_fallback_name)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                channelId,
                channelName,
                NotificationManager.IMPORTANCE_HIGH,
            )
            nm.createNotificationChannel(channel)
            // До 2.27.6 канал заводился на каждый узел — лишние убрать.
            nm.notificationChannels.map { it.id }
                .filter { it.startsWith("$channelId/") }
                .forEach(nm::deleteNotificationChannel)
        }

        val pendingIntent: PendingIntent? = if (notification.openURL.isNotBlank()) {
            runCatching {
                val intent = Intent(Intent.ACTION_VIEW, Uri.parse(notification.openURL)).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                PendingIntent.getActivity(
                    context,
                    notification.typeID,
                    intent,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                )
            }.getOrNull()
        } else null

        val builder = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setContentTitle(notification.title)
            .setContentText(notification.body)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
        if (notification.subtitle.isNotBlank()) {
            builder.setSubText(notification.subtitle)
        }
        if (pendingIntent != null) {
            builder.setContentIntent(pendingIntent)
        }

        runCatching {
            nm.notify(notification.identifier, notification.typeID, builder.build())
        }.onFailure {
            Log.e(TAG, "sendNotification.notify failed", it)
        }

        Log.d(TAG, "Notification: ${notification.title} → ${notification.openURL}")
        commandServer.get()?.writeMessage(
            0,
            "platform notification: ${notification.title} (${notification.openURL})",
        )
    }

    /// `cancelNotification` — парный к [sendNotification] (появился в
    /// PlatformInterface ядра lx.27-rc.2 вслед за апстримом). Снимаем ровно то
    /// уведомление, которое поставил `sendNotification`: адрес — пара
    /// `identifier` + `typeID`. `typeID` — вид уведомления, один на все узлы
    /// (вход в Tailscale — 10), узлы различает `identifier`
    /// (`tailscale-authentication/<тег>`): два узла друг друга не затирают.
    fun cancelNotification(identifier: String, typeID: Int) {
        val context = service.applicationContext
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Taildrop.isCoreNotification(identifier)) {
            runCatching { nm.cancel(Taildrop.coreNotificationId(identifier)) }
            return
        }
        runCatching {
            nm.cancel(identifier, typeID)
        }.onFailure {
            Log.e(TAG, "cancelNotification failed", it)
        }
        Log.d(TAG, "Notification cancelled: $identifier/$typeID")
    }

    /// §707 — уведомление приёма Taildrop от ядра: кнопки Cancel / Save /
    /// Delete и автосохранение узла с включённым переключателем — в [Taildrop].
    private fun sendTaildropNotification(
        context: Context,
        notification: io.nekohasekai.libbox.Notification,
    ) {
        Taildrop.onCoreNotification(
            context,
            notification.identifier,
            notification.openURL,
            Taildrop.NoteText(notification.title, notification.body, notification.subtitle),
        )
    }
}
