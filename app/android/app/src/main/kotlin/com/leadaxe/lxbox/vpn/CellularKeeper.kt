package com.leadaxe.lxbox.vpn

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.Looper
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject

/// Wi-Fi + мобильная сеть одновременно (var `network_merge`): держит сотовую
/// сеть поднятой, пока работает ядро.
///
/// Android гасит мобильные данные, как только Wi-Fi стал сетью по умолчанию, —
/// узлы с `network_type: cellular` тогда некуда звонить. Запрос
/// `requestNetwork(TRANSPORT_CELLULAR)` оставляет сеть живой рядом с Wi-Fi
/// (разрешение `CHANGE_NETWORK_STATE` в манифесте уже есть).
///
/// Решение берётся из самого конфига, а не из настройки: сеть нужна ровно
/// тогда, когда какой-то узел просит `cellular` в `network_type` /
/// `fallback_network_type`. Так это работает и для конфига, собранного
/// сборкой, и для ручного JSON, и зеркало настроек (`boxvpn_boot`) не нужно.
///
/// Ядро читает список сетей (`getInterfaces`) при смене сети по умолчанию.
/// Сотовая сеть появляется и пропадает, не меняя сеть по умолчанию, поэтому
/// на каждое такое событие ядру повторно сообщается текущая сеть по умолчанию
/// ([DefaultNetworkMonitor.refreshInterfaces]): оно перечитывает список, а
/// соединения не сбрасываются (сеть по умолчанию та же).
object CellularKeeper {
    private const val TAG = "LxBoxNet"

    /// Пауза между событием сети и перепроверкой групп: ядру нужно перечитать
    /// список сетей, а Android шлёт события пачкой.
    private const val RETEST_DELAY_MS = 2_000L

    private var callback: ConnectivityManager.NetworkCallback? = null
    private var wifiCallback: ConnectivityManager.NetworkCallback? = null

    /// Балансировщики `T` над парами `T@wifi` / `T@cellular` текущего конфига.
    @Volatile
    private var groups: List<String> = emptyList()

    private val handler = Handler(Looper.getMainLooper())
    private val retest = Runnable { retestGroups() }

    /// Включить или выключить удержание по конфигу, который сейчас стартует.
    fun apply(config: String) {
        groups = mergeGroups(config)
        if (wantsCellular(config)) start() else stop()
    }

    @Synchronized
    fun start() {
        if (callback != null) return
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_CELLULAR)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .build()
        val cb = networkCallback("cellular")
        // SecurityException на прошивках, где запрос сети закрыт, — не повод
        // ронять VPN: узлы через Wi-Fi работают и без сотовой сети.
        runCatching { BoxApplication.connectivity.requestNetwork(request, cb) }
            .onSuccess {
                callback = cb
                log("keep-alive requested")
            }
            .onFailure { log("request failed: ${it.javaClass.simpleName}: ${it.message}") }

        // Wi-Fi только слушаем (не запрашиваем): его появление и пропажа —
        // такие же поводы перепроверить группы, как у сотовой сети.
        val wifiRequest = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .build()
        val wcb = networkCallback("wifi")
        runCatching { BoxApplication.connectivity.registerNetworkCallback(wifiRequest, wcb) }
            .onSuccess { wifiCallback = wcb }
            .onFailure { log("wifi listen failed: ${it.javaClass.simpleName}") }
    }

    @Synchronized
    fun stop() {
        handler.removeCallbacks(retest)
        wifiCallback?.let { cb ->
            runCatching { BoxApplication.connectivity.unregisterNetworkCallback(cb) }
        }
        wifiCallback = null
        val cb = callback ?: return
        callback = null
        runCatching { BoxApplication.connectivity.unregisterNetworkCallback(cb) }
        log("keep-alive released")
    }

    /// Сеть [kind] появилась или пропала: ядро перечитывает список сетей, а
    /// группы перепроверяются сразу. Иначе копия выпавшей сети (например,
    /// `@wifi`, пока VPN поднимался на одной сотовой) ждала бы плановой
    /// проверки группы до минуты, и весь трафик шёл бы по одной сети.
    private fun networkCallback(kind: String) =
        object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                val iface = runCatching {
                    BoxApplication.connectivity.getLinkProperties(network)?.interfaceName
                }.getOrNull() ?: "?"
                log("$kind available iface=$iface")
                DefaultNetworkMonitor.refreshInterfaces()
                scheduleRetest()
            }

            override fun onLost(network: Network) {
                log("$kind lost")
                DefaultNetworkMonitor.refreshInterfaces()
                scheduleRetest()
            }
        }

    private fun scheduleRetest() {
        handler.removeCallbacks(retest)
        handler.postDelayed(retest, RETEST_DELAY_MS)
    }

    /// URL-тест групп через сервисный клиент ядра ([CoreSession]: живёт, пока
    /// работает ядро, окно не нужно). Ядра ещё нет (событие пришло при
    /// старте) — тихо пропускаем: группа проверит себя сама.
    private fun retestGroups() {
        val gs = groups
        if (gs.isEmpty() || callback == null) return
        Thread({
            val client = CoreSession.client ?: return@Thread
            val ok = gs.count { client.urlTestGroup(it) }
            log("retest $ok/${gs.size} group(s)")
        }, "lxbox-cellular-retest").apply { isDaemon = true }.start()
    }

    /// Строка и в logcat, и в журнал приложения (Debug → Log, дамп): без неё
    /// по дампу не видно, держалась ли сотовая сеть.
    private fun log(text: String) {
        Log.i(TAG, "[cellular] $text")
        BgEventPipe.logLine("INFO [cellular] $text")
    }

    /// Просит ли какой-то узел конфига сотовую сеть. Битый JSON — нет.
    internal fun wantsCellular(config: String): Boolean {
        // Быстрый отсев: большинство конфигов слова не содержит вовсе.
        if (!config.contains("cellular")) return false
        return runCatching {
            val root = JSONObject(config)
            listOf("outbounds", "endpoints").any { key ->
                val list = root.optJSONArray(key) ?: return@any false
                (0 until list.length()).any { i ->
                    val o = list.optJSONObject(i) ?: return@any false
                    hasCellular(o.opt("network_type")) ||
                        hasCellular(o.opt("fallback_network_type"))
                }
            }
        }.getOrDefault(false)
    }

    /// Теги балансировщиков `T` над копиями `T@wifi` и `T@cellular` (шаг сборки
    /// `applyNetworkMerge`). Битый JSON — пусто.
    internal fun mergeGroups(config: String): List<String> {
        if (!config.contains("@cellular")) return emptyList()
        return runCatching {
            val list = JSONObject(config).optJSONArray("outbounds") ?: return emptyList()
            (0 until list.length()).mapNotNull { i ->
                val o = list.optJSONObject(i) ?: return@mapNotNull null
                if (o.optString("type") != "urltest") return@mapNotNull null
                val tag = o.optString("tag")
                val members = o.optJSONArray("outbounds") ?: return@mapNotNull null
                // Копии `T@wifi` / `T@cellular` и их повторы для веса (`T@wifi+2`).
                val tags = (0 until members.length()).map { members.optString(it) }
                val wifi = tags.count { it == "$tag@wifi" || it.startsWith("$tag@wifi+") }
                val cell = tags.count { it == "$tag@cellular" || it.startsWith("$tag@cellular+") }
                if (wifi > 0 && cell > 0 && wifi + cell == tags.size) tag else null
            }
        }.getOrDefault(emptyList())
    }

    private fun hasCellular(value: Any?): Boolean = when (value) {
        is String -> value == "cellular"
        is JSONArray -> (0 until value.length()).any { value.optString(it) == "cellular" }
        else -> false
    }
}
