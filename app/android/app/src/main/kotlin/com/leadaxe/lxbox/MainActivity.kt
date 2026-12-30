package com.leadaxe.lxbox

import android.app.Activity
import android.app.UiModeManager
import android.content.ContentValues
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.telephony.TelephonyManager
import android.util.Log
import android.view.WindowManager
import android.widget.Toast
import com.leadaxe.lxbox.vpn.BgClient
import com.leadaxe.lxbox.vpn.BgEvents
import com.leadaxe.lxbox.vpn.BoxApplication
import com.leadaxe.lxbox.vpn.UsageEvents
import com.leadaxe.lxbox.vpn.PathMtuProbe
import com.leadaxe.lxbox.vpn.PermissionUtils
import com.leadaxe.lxbox.vpn.QuickAction
import com.leadaxe.lxbox.vpn.UiLaunchRequests
import com.leadaxe.lxbox.vpn.VpnPlugin
import com.leadaxe.lxbox.vpn.VpnStatus
import com.leadaxe.lxbox.vpn.WifiHistoryBridge
import com.leadaxe.lxbox.vpn.WifiInfoReader
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterShellArgs
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    companion object {
        /// §390 — package name того, кто установил приложение
        /// (`com.android.vending` для Play, `org.fdroid.fdroid` для F-Droid,
        /// null/менеджер файлов/`com.android.shell` для sideload'а).
        ///
        /// Возвращаем СЫРОЕ значение: маппинг в канал живёт на Dart-стороне одним
        /// местом и покрыт unit-тестами без device.
        ///
        /// minSdk проекта — 24, поэтому ветка с deprecated API обязательна:
        /// `getInstallSourceInfo` появился только в API 30.
        /// Общий для окна и прохода без окна (статистика: `ch` сводки).
        fun installerPackageName(ctx: android.content.Context): String? = try {
            val pm = ctx.packageManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                pm.getInstallSourceInfo(ctx.packageName).installingPackageName
            } else {
                @Suppress("DEPRECATION")
                pm.getInstallerPackageName(ctx.packageName)
            }
        } catch (e: Throwable) {
            // NameNotFoundException и пр. — канал неизвестен, Dart уйдёт в дефолт.
            Log.w("MainActivity", "installerPackageName failed", e)
            null
        }

        private const val TAG = "MainActivity"
        private const val VPN_REQUEST_CODE_QUICK = 7032
        private const val NOTIFICATION_PERMISSION_REQUEST = 7033
        private const val NEARBY_WIFI_PERMISSION_REQUEST = 7034
        private const val GET_CONTENT_REQUEST_CODE = 7035

        /// §747 G — запас между закрытием окна и завершением процесса `:ui`.
        private const val UI_EXIT_DELAY_MS = 300L

        /// Живые экземпляры окна (onCreate…onDestroy), главный поток.
        private var liveWindows = 0

        private val exitHandler = android.os.Handler(android.os.Looper.getMainLooper())

        /// В этом процессе окно создавалось хотя бы раз.
        private var hadWindow = false

        /// §747 — процесс `:ui` оказался без окна и окна в нём не было
        /// (система пересоздала его ради привязки `UiHold` уже после закрытия
        /// окна; привязку сняли): жить ему незачем. Процесс, в котором окно
        /// было, этим путём не завершается — его судьбу решает `onDestroy`.
        /// Окно есть (в том числе свёрнутое): фоновому обновлению поднимать
        /// свой движок незачем — проход делает окно (спека 027F).
        fun hasLiveWindow(): Boolean = liveWindows > 0

        fun exitIfWindowless() {
            exitHandler.post {
                if (!hadWindow && liveWindows == 0 &&
                    !com.leadaxe.lxbox.bgupdate.BackgroundUpdate.passRunning &&
                    !com.leadaxe.lxbox.bgupdate.StartRepair.bound) {
                    exitHandler.postDelayed(exitProcess, UI_EXIT_DELAY_MS)
                }
            }
        }

        private val exitProcess = Runnable {
            if (liveWindows > 0) return@Runnable
            // 027F — идёт обновление без окна в этом же процессе: не рвать.
            if (com.leadaxe.lxbox.bgupdate.BackgroundUpdate.passRunning) return@Runnable
            // Служба VPN ждёт починки старта (478) от этого процесса.
            if (com.leadaxe.lxbox.bgupdate.StartRepair.bound) return@Runnable
            Log.i(TAG, "window closed — ui process exits")
            // §747 — метка штатного выхода: в журнале выходов это SIGNALED/9,
            // как убийство; метка отличает.
            com.leadaxe.lxbox.vpn.ExitMarks.mark(
                com.leadaxe.lxbox.vpn.BoxApplication.application,
                com.leadaxe.lxbox.vpn.ExitMarks.UI_WINDOW_CLOSED,
            )
            android.os.Process.killProcess(android.os.Process.myPid())
        }
    }

    /// Если activity была открыта именно из tile/shortcut (через extras),
    /// после успешного consent'а закрываемся, чтобы юзер вернулся на хоум —
    /// он не просил открывать app, он просил подключить VPN.
    private var finishAfterConsent = false

    /// §383 — `MethodChannel.Result` незавершённого GET_CONTENT-пика.
    /// Ответ приходит асинхронно, в `onActivityResult`. Ненулевое значение =
    /// пик уже идёт: второй запрос отклоняем, чтобы не потерять первый result
    /// (Flutter падает на повторном ответе в один и тот же Result).
    private var pendingPickResult: MethodChannel.Result? = null

    /// 027F — канал будильника обновления этого окна.
    private var bgUpdateChannel: MethodChannel? = null

    /// §131 — Impeller crash на старых GPU (Adreno 3xx, Android 10).
    ///
    /// Flutter (stable, Dart 3.11) по умолчанию рендерит через Impeller. Его
    /// GLES-шейдеры валят драйвер `libsc-a3xx.so` на старых Adreno: SIGSEGV в
    /// потоке `1.raster` сразу при работе с UI (tombstone — см. §131). На API
    /// < 31 откатываемся на Skia, добавляя shell-флаг `--enable-impeller=false`
    /// — ровно тот аргумент, который штатно генерит manifest-флаг
    /// `EnableImpeller=false` (FlutterLoader.java:420), только условно по
    /// версии Android. На API ≥ 31 (primary-tier, современные GPU) Impeller
    /// остаётся включённым — поведение не меняется.
    ///
    /// Override `getFlutterShellArgs` вместо кастомного FlutterEngine: движок
    /// по-прежнему создаёт сам FlutterActivity (plugin registration, deep
    /// links, lifecycle — без изменений), мы лишь дописываем shell-флаг к тем,
    /// что активити и так передаёт в native init.
    ///
    /// Гейт по `SDK_INT`, а не по реальному GPU — у Flutter нет чистого
    /// рантайм-детекта GPU; на старом Android с хорошим GPU Impeller
    /// отключится «зря», но для простого UI (списки/тогглы/формы) разница
    /// Skia↔Impeller незначима.
    override fun getFlutterShellArgs(): FlutterShellArgs {
        val args = super.getFlutterShellArgs()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            Log.d(TAG, "API ${Build.VERSION.SDK_INT} < 31 — disabling Impeller (Skia renderer)")
            args.add("--enable-impeller=false")
        }
        return args
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        Log.d(TAG, "configureFlutterEngine — registering VpnPlugin")
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(VpnPlugin())

        // 027F — будильник обновления при закрытом окне: окно ставит его,
        // ждёт конца фонового прохода до первого чтения хранилища и делает
        // свой проход по просьбе будильника.
        bgUpdateChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            com.leadaxe.lxbox.bgupdate.BackgroundUpdate.CHANNEL,
        ).also { com.leadaxe.lxbox.bgupdate.BackgroundUpdate.attach(applicationContext, it, window = true) }

        // §051 Phase 3 — channel для auto-record wifi history. Native side
        // вызывает invokeMethod("onWifiSeen", ...) когда юзер пробыл на
        // сети ≥ 60 сек. Dart-side handler пишет в SettingsStorage.
        // Attach сразу в configureFlutterEngine — поскольку Dart будет
        // регистрировать handler через тот же channel name.
        val wifiHistoryChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.leadaxe.lxbox/wifi_history",
        )
        WifiHistoryBridge.attach(wifiHistoryChannel)

        // §725 — проба Path MTU мимо туннеля (ICMP-сокет на физической сети).
        PathMtuProbe.attach(
            applicationContext,
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PathMtuProbe.CHANNEL),
        )

        // §624 — нативный редактор JSON-полей (sora-editor) как platform view.
        flutterEngine.platformViewsController.registry.registerViewFactory(
            com.leadaxe.lxbox.editor.SORA_EDITOR_VIEW_TYPE,
            com.leadaxe.lxbox.editor.SoraEditorFactory(flutterEngine.dartExecutor.binaryMessenger),
        )

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.leadaxe.lxbox/utils")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openUrl" -> {
                        val url = call.argument<String>("url")
                        if (url != null) {
                            // §390 — `fallbackUrl` для custom-scheme ссылок:
                            // `market://` не резолвится на устройствах без
                            // Play (а это ровно наша аудитория) и роняет
                            // startActivity. Тогда открываем https-форму.
                            val fallback = call.argument<String>("fallbackUrl")
                            if (openUrlOrFallback(url, fallback)) {
                                result.success(null)
                            } else {
                                result.error("NO_ACTIVITY", "No handler for $url", null)
                            }
                        } else {
                            result.error("INVALID_URL", "URL is null", null)
                        }
                    }
                    "networkCountry" -> {
                        // §425 — страна текущей сети (MCC оператора), затем
                        // страна SIM; null без телефонии (Wi-Fi-only, TV).
                        result.success(networkCountryIso())
                    }
                    "installSource" -> {
                        // §390 — package name установщика (сырой; маппинг в
                        // канал живёт на Dart-стороне, одним местом).
                        result.success(installerPackageName(this@MainActivity))
                    }
                    "openAppSettings" -> {
                        // §050 — open Android Settings directly to App permissions.
                        val opened = openAppPermissions()
                        result.success(opened)
                    }
                    "hasRealFilePicker" -> {
                        // §372 — есть ли на устройстве НАСТОЯЩИЙ файловый пикер.
                        result.success(hasRealFilePicker())
                    }
                    "filePickerAction" -> {
                        // §383 — КАКОЙ action обслуживает реальный пикер:
                        // "android.intent.action.OPEN_DOCUMENT" (штатный путь
                        // через плагин), "…GET_CONTENT" (свой пик) или null.
                        result.success(filePickerAction())
                    }
                    "pickFileViaGetContent" -> {
                        // §383 — свой GET_CONTENT-пик для устройств, где
                        // OPEN_DOCUMENT не обслуживается (плагин умеет только его).
                        startGetContentPick(
                            call.argument<Boolean>("allowMultiple") ?: false,
                            result,
                        )
                    }
                    "hasCamera" -> {
                        // §375 — есть ли камера (для QR-сканера).
                        result.success(hasCamera())
                    }
                    "isTelevision" -> {
                        // §622 — режим телевизора: пункт приёма настроек только здесь.
                        result.success(isTelevision)
                    }
                    "processAgeMs" -> {
                        // Задача 772 — возраст процесса для строки времени
                        // старта (/proc/uptime закрыт SELinux; API 24+).
                        result.success(
                            android.os.SystemClock.uptimeMillis() -
                                android.os.Process.getStartUptimeMillis()
                        )
                    }
                    "systemAccentColor" -> {
                        // §735 — Material You: акцент палитры обоев (ARGB).
                        result.success(systemAccentColor())
                    }
                    "setKeepScreenOn" -> {
                        // §622 — экран приёма держит экран включённым.
                        val on = call.argument<Boolean>("on") ?: false
                        runOnUiThread {
                            if (on) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                        }
                        result.success(null)
                    }
                    "lanPost" -> {
                        // §622 — отправка на TV по физической сети мимо своего tun.
                        val host = call.argument<String>("host")
                        val port = call.argument<Int>("port")
                        val path = call.argument<String>("path")
                        val body = call.argument<ByteArray>("body")
                        if (host == null || port == null || path == null || body == null) {
                            result.error("INVALID_ARGS", "host/port/path/body is null", null)
                        } else {
                            LanTransferSender.post(
                                host, port, path, body,
                                call.argument<Int>("connectTimeoutMs") ?: 5000,
                                call.argument<Int>("readTimeoutMs") ?: 60000,
                                call.argument<String>("userAgent") ?: "",
                                result,
                            )
                        }
                    }
                    "canSaveToDownloads" -> {
                        // §374 — MediaStore-запись в Downloads без разрешений
                        // доступна с API 29 (scoped storage).
                        result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
                    }
                    "saveToDownloads" -> {
                        // §374 — fallback экспорта там, где нет SAF-диалога.
                        val name = call.argument<String>("fileName")
                        val content = call.argument<String>("content")
                        if (name.isNullOrEmpty() || content == null) {
                            result.error("INVALID_ARGS", "fileName/content is null", null)
                        } else {
                            result.success(saveToDownloads(name, content))
                        }
                    }
                    "checkNotificationPermission" -> {
                        // POST_NOTIFICATIONS — runtime permission на API 33+.
                        // На pre-33 концепта не было → implicit grant.
                        result.success(PermissionUtils.has(
                            this, "android.permission.POST_NOTIFICATIONS",
                            minSdk = 33,
                        ))
                    }
                    "requestNotificationPermission" -> {
                        // Trigger system permission dialog for POST_NOTIFICATIONS on API 33+.
                        // result.success(null) immediately — the user will see the dialog
                        // asynchronously. Re-check permission status afterward.
                        if (android.os.Build.VERSION.SDK_INT >= 33) {
                            requestPermissions(
                                arrayOf("android.permission.POST_NOTIFICATIONS"),
                                NOTIFICATION_PERMISSION_REQUEST,
                            )
                        }
                        result.success(null)
                    }
                    "checkNearbyWifiPermission" -> {
                        // API 33+ canonical permission для `WifiInfo.ssid`.
                        // Pre-33 → implicit grant (covered by location-perms).
                        result.success(PermissionUtils.has(
                            this, "android.permission.NEARBY_WIFI_DEVICES",
                            minSdk = 33,
                        ))
                    }
                    "checkBackgroundLocationPermission" -> {
                        // API 29+ требуется BACKGROUND_LOCATION для wifi info
                        // из background. Pre-Q → fallback на FINE_LOCATION
                        // (implicit чтение из foreground).
                        val name = if (android.os.Build.VERSION.SDK_INT >= 29) {
                            "android.permission.ACCESS_BACKGROUND_LOCATION"
                        } else {
                            "android.permission.ACCESS_FINE_LOCATION"
                        }
                        result.success(PermissionUtils.has(this, name))
                    }
                    "requestNearbyWifiPermission" -> {
                        // Trigger system runtime prompt for NEARBY_WIFI_DEVICES.
                        // Async — Flutter must re-check via `checkNearbyWifiPermission`.
                        if (android.os.Build.VERSION.SDK_INT >= 33) {
                            requestPermissions(
                                arrayOf("android.permission.NEARBY_WIFI_DEVICES"),
                                NEARBY_WIFI_PERMISSION_REQUEST,
                            )
                        }
                        result.success(null)
                    }
                    "getCurrentWifiInfo" -> {
                        // §051 Phase 2 — return current Wi-Fi SSID/BSSID для UI
                        // editor'а. Reuses `WifiManager.connectionInfo` (та же
                        // path что sing-box использует для match'а).
                        // Returns Map: {ssid?, bssid?, error?, missing?}.
                        // Errors: "permission_missing", "fine_location_missing",
                        // "location_disabled", "no_wifi", "unknown_ssid",
                        // "runtime_error". `missing` — полные имена разрешений
                        // через запятую (§567).
                        result.success(getCurrentWifiInfoMap())
                    }
                    "openLocationSettings" -> {
                        // §567 — системный экран геолокации (тумблер Location).
                        result.success(openLocationSettings())
                    }
                    "setAutoRecordWifi" -> {
                        // §051 Phase 3 — start/stop WifiNetworkObserver
                        // (auto-record history). Toggle гейтится storage
                        // var `auto_record_wifi_history`; Dart-side читает
                        // его на init и при tap toggle, синкает сюда.
                        val enable = call.argument<Boolean>("enable") ?: false
                        if (enable) {
                            BoxApplication.wifiObserver.start()
                        } else {
                            BoxApplication.wifiObserver.stop()
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // §747 G — новое окно: отложенное завершение процесса отменяется.
        liveWindows++
        hadWindow = true
        exitHandler.removeCallbacks(exitProcess)
        // §747 — прогрев `:bg` (раньше — в BoxApplication.onCreate стороны
        // окна; 027F: процесс окна поднимается и будильником без окна).
        (application as? com.leadaxe.lxbox.vpn.BoxApplication)?.warmUpBg()
        super.onCreate(savedInstanceState)
        // §430 — юзер открыл приложение, а в шторке уведомление от умершего
        // сервиса: короткий bounce сервиса, чтобы AMS его снял.
        // §747 — состояние туннеля знает `:bg`: проверку и bounce делает он.
        bg("clearStaleNotification")
        handleQuickAction(intent)
    }

    /// §747 G — окно закрыто (смахнули задачу, Back, `finish()` после быстрого
    /// действия): процесс `:ui` больше не нужен и завершается сам — Flutter
    /// и рантайм ядра для клиента возвращают память только так. Уход в фон
    /// (Home) и пересоздание активити системой (`isFinishing == false`)
    /// процесс не трогают.
    ///
    /// `super.onDestroy()` отсоединяет движок: `VpnPlugin` закрывает клиента
    /// ядра и шлёт `:bg` «окно закрыто». Завершение ставится в хвост полосы
    /// `BgClient` — после этого и всех ранее отправленных вызовов (команда
    /// старта перед `finish()`), плюс запас [UI_EXIT_DELAY_MS].
    override fun onDestroy() {
        val finishing = isFinishing
        bgUpdateChannel?.let { com.leadaxe.lxbox.bgupdate.BackgroundUpdate.detachWindow(it) }
        bgUpdateChannel = null
        super.onDestroy()
        liveWindows--
        if (finishing) {
            BgClient.onLane {
                BgClient.onMain { exitHandler.postDelayed(exitProcess, UI_EXIT_DELAY_MS) }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleQuickAction(intent)
    }

    // Статистика: процессорное время, пока окно на экране.
    override fun onStart() {
        super.onStart()
        com.leadaxe.lxbox.vpn.UsageCpu.window(this, open = true)
    }

    override fun onStop() {
        super.onStop()
        com.leadaxe.lxbox.vpn.UsageCpu.window(this, open = false)
    }

    override fun onResume() {
        super.onResume()
        // §279 — гарантированный retry relabel'а shortcuts, отложенного из-за
        // rate-limit'а (смена языка в background): foreground-вызовы
        // ShortcutManager rate-limit не применяет. No-op без pending-флага.
        bg("retryShortcutRelabel")
    }

    private fun handleQuickAction(intent: Intent?) {
        // §654 C — тап по «Sign-in required»: Dart заберёт тег при старте или
        // возврате и откроет диалог челленджа этого узла.
        intent?.getStringExtra(BgEvents.EXTRA_LAUNCH_OPENCONNECT_TAG)?.let { tag ->
            UiLaunchRequests.openConnectOpenRequest = tag
            intent.removeExtra(BgEvents.EXTRA_LAUNCH_OPENCONNECT_TAG)
        }
        // §707 — тап по уведомлению Taildrop: Dart заберёт тег и откроет
        // вкладку Network узла.
        intent?.getStringExtra(BgEvents.EXTRA_LAUNCH_TAILDROP_TAG)?.let { tag ->
            UiLaunchRequests.taildropOpenRequest = tag
            intent.removeExtra(BgEvents.EXTRA_LAUNCH_TAILDROP_TAG)
        }
        // Задача 819 — ссылка `lxbox://…` снаружи: Dart заберёт её и откроет
        // подтверждение. Данные снимаем с интента, иначе поворот
        // экрана или возврат открыли бы её снова.
        if (intent?.action == Intent.ACTION_VIEW && intent.data?.scheme.equals("lxbox", ignoreCase = true)) {
            UiLaunchRequests.rulesLinkRequest = intent.dataString
            intent.data = null
            intent.removeExtra(QuickAction.EXTRA_ACTION)
            return
        }
        val requested = intent?.getStringExtra(QuickAction.EXTRA_ACTION) ?: return
        // Один раз прочитали — счищаем extras, иначе любая ротация / возврат
        // на activity дёргает снова.
        intent.removeExtra(QuickAction.EXTRA_ACTION)
        // Команду даёт только своё приложение (и система от его имени); от
        // чужого окно просто открывается.
        val launcher = systemReferrer(intent)
        val action = QuickAction.accepted(
            requested,
            component = intent.component?.className,
            launcher = launcher,
            ownPackage = packageName,
            sdk = Build.VERSION.SDK_INT,
        )
        if (action == null) {
            Log.w(TAG, "quick action ignored: launched by $launcher")
            return
        }
        Log.d(TAG, "handleQuickAction action=$action")
        // Команду шлют плитка, ярлык и приёмники автоматизации — это не
        // обычный launcher-tap. Закрываемся после обработки, чтобы юзер
        // вернулся на хоум.
        finishAfterConsent = true

        // §747 — состояние туннеля, настройки и команды сервису — у `:bg`:
        // спрашиваем вызовом (вне главного потока), продолжаем на главном.
        // Окно закрывается только после ответа — команда успевает уйти.
        when (action) {
            QuickAction.CONNECT -> startVpnWithConsent()
            QuickAction.DISCONNECT -> bg("stopVpnNative") { finishIfQuick() }
            QuickAction.TOGGLE -> bg("tunnelSnapshot") { reply ->
                when (val s = (reply as? Map<*, *>)?.get("status") as? String) {
                    VpnStatus.Started.name -> bg("stopVpnNative") { finishIfQuick() }
                    VpnStatus.Stopped.name -> startVpnWithConsent()
                    else -> {
                        Log.d(TAG, "toggle ignored in transient state $s")
                        finishIfQuick()
                    }
                }
            }
            else -> Log.w(TAG, "Unknown quick action: $action")
        }
    }

    /// Пакет, который запустил окно этим [intent] (уже отдан `setIntent`), по
    /// данным системы. `getReferrer` сперва читает поля самого интента, их
    /// пишет отправитель, — поэтому они снимаются.
    private fun systemReferrer(intent: Intent): String? {
        intent.removeExtra(Intent.EXTRA_REFERRER)
        intent.removeExtra(Intent.EXTRA_REFERRER_NAME)
        return referrer?.takeIf { it.scheme == "android-app" }?.host
    }

    /// §747 — вызов `:bg` (`BgMethods`) с полосы `BgClient` и продолжение на
    /// главном потоке. [then] получает ответ или null при сбое вызова; после
    /// уничтожения окна не зовётся.
    private fun bg(method: String, args: Map<String, Any?>? = null, then: (Any?) -> Unit = {}) {
        val ctx = applicationContext
        BgClient.onLane {
            val reply = runCatching { BgClient.call(ctx, method, args) }
                .onFailure { Log.w(TAG, "bg call $method failed: ${it.message}") }
                .getOrNull()
            BgClient.onMain { if (!isDestroyed) then(reply) }
        }
    }

    private fun finishIfQuick() {
        if (finishAfterConsent) finish()
    }

    /// §279 — тост на языке приложения (может отличаться от системного):
    /// настройку языка хранит `:bg`, строку отдаёт он.
    private fun toastL10n(id: Int, then: () -> Unit = {}) {
        bg("l10nString", mapOf("id" to id)) { text ->
            Toast.makeText(
                applicationContext,
                (text as? String) ?: getString(id),
                Toast.LENGTH_SHORT,
            ).show()
            then()
        }
    }

    private fun startVpnWithConsent() {
        bg("getHasTun") { reply ->
            // §192 — proxy-режим без TUN: prepare не нужен (и зря рвёт чужой VPN).
            val hasTun = reply as? Boolean ?: true
            val prep = if (hasTun) VpnService.prepare(applicationContext) else null
            if (prep == null) {
                bg("startVpnService") { finishIfQuick() }
                return@bg
            }
            // Покажем тост ровно если activity «просто открылась» под consent —
            // обычный запуск через UI и так показывает диалог как часть flow.
            if (finishAfterConsent) toastL10n(R.string.qc_first_open)
            try {
                startActivityForResult(prep, VPN_REQUEST_CODE_QUICK)
            } catch (e: Exception) {
                Log.e(TAG, "VPN consent prepare failed: ${e.message}", e)
                finishIfQuick()
            }
        }
    }

    /// §050 — open Settings directly на App permissions screen.
    /// Try `MANAGE_APP_PERMISSIONS` first — this is the action used by
    /// PermissionController to show the permissions UI for a specific app.
    /// If that fails (very old OEMs without PermissionController), fall back
    /// to the generic App info page.
    /// §372 — есть ли на устройстве настоящий файловый менеджер.
    ///
    /// На Android TV DocumentsUI не ставится, но intent НЕ остаётся без
    /// обработчика: framework подкладывает заглушку
    /// `com.android.tv.frameworkpackagestubs/.Stubs$DocumentsStub` на
    /// OPEN_DOCUMENT / GET_CONTENT / CREATE_DOCUMENT. Она показывает тост и
    /// сразу finish'ится с RESULT_CANCELED — для приложения неотличимо от
    /// «юзер передумал», поэтому импорт выглядел как немая кнопка
    /// (жалоба 4PDA). `resolveActivity` тут не помогает: он находит заглушку
    /// и возвращает не-null.
    ///
    /// Поэтому проверяем не «есть ли обработчик», а «есть ли обработчик,
    /// который не является заглушкой». Устройство-verified на эмуляторе
    /// Android TV (API 31): единственный кандидат — frameworkpackagestubs;
    /// на телефоне — com.google.android.documentsui.
    private fun hasRealFilePicker(): Boolean = filePickerAction() != null

    /// §383 — какой intent-action обслуживает НАСТОЯЩИЙ (не-заглушка) пикер.
    ///
    /// §372 спрашивал только про `ACTION_OPEN_DOCUMENT` — это SAF, и
    /// регистрируются на него DocumentsProvider-приложения. Файловые
    /// менеджеры старой школы (Total Commander и аналоги, массовые на 7.x)
    /// объявляют себя обработчиками `ACTION_GET_CONTENT` и на OPEN_DOCUMENT
    /// не отвечают. На устройстве такого юзера детект возвращал «пикера нет»
    /// при установленном менеджере (репорт 4PDA, Android TV 7.1.1) — и импорт
    /// был закрыт наглухо, хотя рабочий обработчик в системе есть.
    ///
    /// Возвращает `ACTION_OPEN_DOCUMENT` (приоритет — постоянный доступ к Uri
    /// и штатный путь через плагин), иначе `ACTION_GET_CONTENT`, иначе null.
    /// Фильтр заглушек применяется к ОБОИМ спискам: TV-framework подкладывает
    /// `frameworkpackagestubs` и на GET_CONTENT (`Stubs$MediaStub`), без
    /// фильтра §372 сломался бы.
    private fun filePickerAction(): String? {
        for (action in listOf(Intent.ACTION_OPEN_DOCUMENT, Intent.ACTION_GET_CONTENT)) {
            val intent = Intent(action)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType("*/*")
            val candidates = packageManager.queryIntentActivities(intent, 0)
            if (candidates.any { !isStubHandler(it.activityInfo?.packageName) }) {
                return action
            }
        }
        return null
    }

    /// §383 — собственный `ACTION_GET_CONTENT`-пик.
    ///
    /// Нужен потому, что `file_picker` 11.0.2 для `FileType.any` жёстко
    /// строит `ACTION_OPEN_DOCUMENT` (`FileUtils.kt:202`, ветка else), а
    /// параметра для смены action у плагина нет: подбором аргументов
    /// `pickFiles` этот случай не чинится.
    ///
    /// Результат приводим к тому, что уже ждёт `pickFileSafely`: имя + байты.
    /// Читаем именно БАЙТЫ — у `content://` Uri реального пути, как правило,
    /// нет, а все наши call-site'ы и так зовут пик с `withData: true`.
    private fun startGetContentPick(allowMultiple: Boolean, result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("PICK_IN_PROGRESS", "Another pick is already running", null)
            return
        }
        val intent = Intent(Intent.ACTION_GET_CONTENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, allowMultiple)
        try {
            pendingPickResult = result
            startActivityForResult(intent, GET_CONTENT_REQUEST_CODE)
        } catch (e: Exception) {
            pendingPickResult = null
            Log.e(TAG, "startGetContentPick failed", e)
            result.error("PICK_FAILED", e.message, null)
        }
    }

    /// §383 — читает выбранный Uri в пару «имя + байты».
    /// null — прочитать не удалось (провайдер отдал закрытый поток и т.п.).
    private fun readPickedUri(uri: Uri): Map<String, Any>? {
        return try {
            val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                ?: return null
            var name: String? = null
            runCatching {
                contentResolver.query(uri, null, null, null, null)?.use { c ->
                    val idx = c.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0 && c.moveToFirst()) name = c.getString(idx)
                }
            }
            mapOf(
                "name" to (name ?: uri.lastPathSegment ?: "config"),
                "bytes" to bytes,
            )
        } catch (e: Exception) {
            Log.e(TAG, "readPickedUri failed", e)
            null
        }
    }

    /// §375 — есть ли на устройстве камера, пригодная для сканирования QR.
    ///
    /// FEATURE_CAMERA_ANY (API 17+) покрывает заднюю, фронтальную и внешнюю
    /// USB-камеру. На Android TV — false (камеры нет, пункт меню прячем);
    /// на приставке с подключённой веб-камерой — true, и сканер там работает.
    private fun hasCamera(): Boolean =
        packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY)

    /// §622 — устройство в режиме телевизора (Android TV, Google TV).
    ///
    /// `UI_MODE_TYPE_TELEVISION` или `FEATURE_LEANBACK`. Наличие файлового
    /// пикера признаком TV не считается: бывают телефоны без DocumentsUI.
    /// Режим за время жизни процесса не меняется — считаем один раз.
    private val isTelevision: Boolean by lazy {
        val ui = getSystemService(UI_MODE_SERVICE) as? UiModeManager
        ui?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_LEANBACK)
    }

    /// §735 — тон 50 первичной тональной палитры, которую Android 12+ строит
    /// из обоев (Material You). Ниже API 31 палитры нет; на TV ресурсы есть,
    /// но статичные, не из обоев, — тоже null (опция в UI скрыта).
    private fun systemAccentColor(): Int? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !isTelevision) {
            getColor(android.R.color.system_accent1_500)
        } else {
            null
        }

    /// Пакеты-заглушки, которыми TV-framework затыкает отсутствующие
    /// системные приложения. Матчим по префиксу — имя различается между
    /// Android TV и Google TV сборками.
    private fun isStubHandler(pkg: String?): Boolean =
        pkg != null && pkg.contains("frameworkpackagestubs")

    /// §425 — ISO-код страны сети в нижнем регистре. Разрешения не нужны:
    /// networkCountryIso/simCountryIso открыты любому приложению.
    private fun networkCountryIso(): String? = try {
        val tm = getSystemService(TELEPHONY_SERVICE) as? TelephonyManager
        val net = tm?.networkCountryIso?.takeIf { it.length == 2 }
        val sim = tm?.simCountryIso?.takeIf { it.length == 2 }
        (net ?: sim)?.lowercase()
    } catch (e: Throwable) {
        Log.w("MainActivity", "networkCountryIso failed", e)
        null
    }

    /// §390 — открывает [url], при отсутствии обработчика пробует
    /// [fallbackUrl]. Нужно для `market://`: на устройствах без Play intent не
    /// резолвится и `startActivity` бросает ActivityNotFoundException.
    ///
    /// Возвращает false, если не открылось ничем — Dart-сторона тогда
    /// копирует ссылку в буфер (существующий фолбэк `UrlLauncher.open`).
    private fun openUrlOrFallback(url: String, fallbackUrl: String?): Boolean {
        if (tryOpenUrl(url)) return true
        if (fallbackUrl != null && tryOpenUrl(fallbackUrl)) return true
        return false
    }

    private fun tryOpenUrl(url: String): Boolean = try {
        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
        true
    } catch (e: Throwable) {
        Log.w("MainActivity", "openUrl failed for $url", e)
        false
    }

    /// §374 — пишет текст в публичную папку Downloads через MediaStore.
    ///
    /// Fallback экспорта бэкапа для устройств, где системного диалога
    /// сохранения (SAF `ACTION_CREATE_DOCUMENT`) нет — на Android TV его
    /// перехватывает та же заглушка, что и пикер (§372).
    ///
    /// Только API 29+: до scoped storage запись в public Downloads требует
    /// WRITE_EXTERNAL_STORAGE, которое приложение сознательно не просит.
    /// Гейт — в `canSaveToDownloads`; здесь дублируется ранним возвратом.
    ///
    /// Возвращает фактическое DISPLAY_NAME сохранённого файла — MediaStore
    /// сам разводит коллизии, дописывая ` (1)` к имени, и юзеру в снекбаре
    /// надо показать то имя, которое он реально найдёт в папке.
    /// null — любой сбой (места нет, запись отклонена).
    private fun saveToDownloads(fileName: String, content: String): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        return try {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, "application/json")
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI, values,
            ) ?: return null
            resolver.openOutputStream(uri)?.use { it.write(content.toByteArray()) }
                ?: run {
                    resolver.delete(uri, null, null)
                    return null
                }
            // Снимаем IS_PENDING — до этого файл не виден другим приложениям.
            resolver.update(
                uri,
                ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) },
                null, null,
            )
            resolver.query(
                uri, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null,
            )?.use { c ->
                if (c.moveToFirst()) c.getString(0) else fileName
            } ?: fileName
        } catch (t: Throwable) {
            Log.w(TAG, "saveToDownloads failed: ${t.message}")
            null
        }
    }

    private fun openAppPermissions(): Boolean {
        // Strategy 1: direct permissions UI
        val direct = Intent("android.intent.action.MANAGE_APP_PERMISSIONS")
            .putExtra("android.intent.extra.PACKAGE_NAME", packageName)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (direct.resolveActivity(packageManager) != null) {
            runCatching { startActivity(direct); return true }
                .onFailure { Log.w(TAG, "MANAGE_APP_PERMISSIONS failed: ${it.message}") }
        }
        // Strategy 2: APP_PERMISSION (singular) — alternate action на некоторых OEM
        val singular = Intent("android.intent.action.MANAGE_PERMISSION_APPS")
            .putExtra("android.intent.extra.PACKAGE_NAME", packageName)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (singular.resolveActivity(packageManager) != null) {
            runCatching { startActivity(singular); return true }
                .onFailure { Log.w(TAG, "MANAGE_PERMISSION_APPS failed: ${it.message}") }
        }
        // Strategy 3: generic App info (юзеру нужно tap на Permissions)
        val fallback = Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
            .setData(Uri.fromParts("package", packageName, null))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        runCatching { startActivity(fallback); return true }
            .onFailure { Log.e(TAG, "openAppSettings (all strategies) failed: ${it.message}") }
        return false
    }

    /// §567 — открыть системные настройки геолокации.
    private fun openLocationSettings(): Boolean {
        val intent = Intent(android.provider.Settings.ACTION_LOCATION_SOURCE_SETTINGS)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return runCatching { startActivity(intent); true }
            .onFailure { Log.w(TAG, "openLocationSettings failed: ${it.message}") }
            .getOrDefault(false)
    }

    /// §051 Phase 2 — return current Wi-Fi info как Map для Flutter
    /// MethodChannel. Тонкая обёртка над `WifiInfoReader.read()` — same
    /// defensive логика что у sing-box callback и auto-record observer.
    private fun getCurrentWifiInfoMap(): Map<String, String> {
        return when (val r = WifiInfoReader.read(this)) {
            is WifiInfoReader.Result.Success ->
                mapOf("ssid" to r.ssid, "bssid" to r.bssid)
            is WifiInfoReader.Result.PermissionMissing -> {
                // §567: код = первое отсутствующее по приоритету
                // (NEARBY, FINE, BACKGROUND); FINE отдельным кодом, чтобы
                // UI вёл на «Use precise location», а не в общий диалог.
                val code = if (r.missing.firstOrNull() == WifiInfoReader.PERM_FINE) {
                    "fine_location_missing"
                } else {
                    "permission_missing"
                }
                mapOf("error" to code, "missing" to r.missing.joinToString(","))
            }
            is WifiInfoReader.Result.LocationDisabled ->
                mapOf("error" to "location_disabled")
            is WifiInfoReader.Result.NoWifi ->
                mapOf("error" to "no_wifi")
            is WifiInfoReader.Result.UnknownSsid ->
                mapOf("error" to "unknown_ssid")
            is WifiInfoReader.Result.RuntimeError ->
                mapOf("error" to "runtime_error")
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == GET_CONTENT_REQUEST_CODE) {
            // §383 — результат своего GET_CONTENT-пика. Result забираем ДО
            // ветвлений и обнуляем поле: любой выход обязан ответить ровно раз.
            val pending = pendingPickResult ?: return
            pendingPickResult = null
            if (resultCode != Activity.RESULT_OK || data == null) {
                // Отмена — не ошибка: Dart-сторона разберёт null как PickCancelled.
                pending.success(null)
                return
            }
            // Множественный выбор приходит в `clipData`, одиночный — в `data`.
            // Менеджер может проигнорировать EXTRA_ALLOW_MULTIPLE и ответить
            // одним файлом: это законный исход, а не ошибка.
            val uris = mutableListOf<Uri>()
            val clip = data.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) {
                    clip.getItemAt(i).uri?.let { uris.add(it) }
                }
            } else {
                data.data?.let { uris.add(it) }
            }
            if (uris.isEmpty()) {
                pending.success(null)
                return
            }
            val picked = uris.mapNotNull { readPickedUri(it) }
            if (picked.isEmpty()) {
                pending.error("PICK_READ_FAILED", "Cannot read the selected file", null)
            } else {
                pending.success(picked)
            }
            return
        }
        if (requestCode != VPN_REQUEST_CODE_QUICK) return
        if (resultCode == Activity.RESULT_OK) {
            bg("startVpnService") { finishIfQuick() }
        } else {
            // Статистика использования: старт без разрешения VPN (1030).
            UsageEvents.count(this, 1030, split = true)
            toastL10n(R.string.qc_consent_denied) { finishIfQuick() }
        }
    }
}
