package com.leadaxe.lxbox.vpn

import android.net.NetworkCapabilities
import android.os.Build
import android.os.Process
import android.os.SystemClock
import android.system.OsConstants
import io.nekohasekai.libbox.ConnectionOwner
import io.nekohasekai.libbox.InterfaceTypeCellular
import io.nekohasekai.libbox.InterfaceTypeEthernet
import io.nekohasekai.libbox.InterfaceTypeOther
import io.nekohasekai.libbox.InterfaceTypeWIFI
import io.nekohasekai.libbox.InterfaceUpdateListenerRef
import io.nekohasekai.libbox.LocalDNSTransport
import io.nekohasekai.libbox.PlatformInterface
import io.nekohasekai.libbox.TunOptions
import io.nekohasekai.libbox.WIFIState
import java.net.Inet6Address
import java.net.InetSocketAddress
import java.net.InterfaceAddress
import java.net.NetworkInterface
import io.nekohasekai.libbox.NetworkInterface as LibboxNetworkInterface
import io.nekohasekai.libbox.findConnectionOwner as findConnectionOwnerByProcFs

private val ownerLookupWarning = RareWarning(
    nowMs = { SystemClock.elapsedRealtime() },
    write = { BoxService.appLogWarning(it) },
)

/// Поиск приложения сломался: без строки в журнале это выглядело как «правила
/// по приложениям не работают». «Не найден» — обычный ответ поиска по procfs.
private fun warnOwnerLookup(e: Exception) {
    if (e.message?.endsWith("not found") == true) return
    ownerLookupWarning.report {
        "the lookup of the app of a connection failed, rules by app do not " +
            "match it: ${e.javaClass.simpleName}: ${e.message}"
    }
}

interface PlatformInterfaceWrapper : PlatformInterface {

    override fun localDNSTransport(): LocalDNSTransport? = LocalResolver

    override fun usePlatformAutoDetectInterfaceControl(): Boolean = true

    override fun autoDetectInterfaceControl(fd: Int) {}

    override fun openTun(options: TunOptions): Int = error("invalid argument")

    override fun findConnectionOwner(
        ipProtocol: Int,
        sourceAddress: String, sourcePort: Int,
        destinationAddress: String, destinationPort: Int
    ): ConnectionOwner {
        // §128 (F12.3 generalization): этот callback зовётся Go на КАЖДОЕ
        // соединение (`find_process: true` — глобальный дефолт template). На
        // Android 10 без root `getConnectionOwnerUid` для недоступного владельца
        // бросает SecurityException; `getPackagesForUid` может бросить
        // RuntimeException. Без try/catch исключение пролетает через JNI →
        // Runtime::Abort (см. §050 findings F12.3). Fail-safe: вернуть owner с
        // INVALID_UID — sing-box трактует как «owner unknown», `find_process`
        // правило просто не матчит, routing продолжает работать.
        val uid = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                BoxApplication.connectivity.getConnectionOwnerUid(
                    ipProtocol,
                    InetSocketAddress(sourceAddress, sourcePort),
                    InetSocketAddress(destinationAddress, destinationPort)
                )
            } else {
                // До Android 10 `getConnectionOwnerUid` нет: владельца ищет ядро
                // по /proc/net. Ядро 1.14.4 сняло `useProcFS()` и зовёт этот
                // callback всегда, поиск по procfs — `findConnectionOwner` libbox.
                findConnectionOwnerByProcFs(
                    ipProtocol, sourceAddress, sourcePort, destinationAddress, destinationPort
                ).userId
            }
        } catch (e: Exception) {
            android.util.Log.w("PIW", "findConnectionOwner: getConnectionOwnerUid failed: ${e.message}")
            warnOwnerLookup(e)
            Process.INVALID_UID
        }
        if (uid == Process.INVALID_UID) {
            return connectionOwner(Process.INVALID_UID, emptyList())
        }
        // Sing-box 1.13 ушёл от двухступенчатого callback'а
        // (`packageNameByUid`/`uidByPackageName`) к одной структуре `ConnectionOwner`,
        // которую мы заполняем сразу: UID + список пакетов под ним. Process path и
        // username на Android неприменимы (нет /proc-доступа без root) — оставляем пустыми.
        val packages = try {
            BoxApplication.packageManager.getPackagesForUid(uid)?.toList() ?: emptyList()
        } catch (e: Exception) {
            android.util.Log.w("PIW", "findConnectionOwner: getPackagesForUid failed: ${e.message}")
            emptyList()
        }
        return connectionOwner(uid, packages)
    }

    private fun connectionOwner(uid: Int, packages: List<String>) = ConnectionOwner(
        userId = uid,
        // §049 F12.1: userName заполняется первым package'ом (как в reference
        // `PlatformInterfaceWrapper.kt:60` 1.13.11). Видно в Clash API
        // `/connections` endpoint.
        userName = packages.firstOrNull() ?: "",
        processPath = "",
        processPaths = emptyList(),
        androidPackageNames = packages,
    )

    override fun startDefaultInterfaceMonitor(listener: InterfaceUpdateListenerRef?) {
        DefaultNetworkMonitor.setListener(listener)
    }

    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListenerRef?) {
        DefaultNetworkMonitor.setListener(null)
    }

    override fun getInterfaces(): List<LibboxNetworkInterface> {
        // §128 (F12.3 generalization): зовётся Go ВСЕГДА при connect (init
        // маршрутизации). `allNetworks` / `getLinkProperties` /
        // `getNetworkCapabilities` могут бросить SecurityException на Android 10
        // без root / на кастомных прошивках; `getNetworkInterfaces` —
        // SocketException. Без try/catch → JNI Runtime::Abort (см. §050 F12.3).
        // Fail-safe: вернуть пустой список — sing-box деградирует к
        // auto-detect интерфейса без явного списка.
        return runCatching { buildInterfaces() }
            .getOrElse {
                android.util.Log.w("PIW", "getInterfaces failed, returning empty: ${it.message}")
                emptyList()
            }
    }

    private fun buildInterfaces(): List<LibboxNetworkInterface> {
        val networks = BoxApplication.connectivity.allNetworks
        val sysInterfaces = NetworkInterface.getNetworkInterfaces().toList()
        val result = mutableListOf<LibboxNetworkInterface>()
        for (network in networks) {
            val lp = BoxApplication.connectivity.getLinkProperties(network) ?: continue
            val caps = BoxApplication.connectivity.getNetworkCapabilities(network) ?: continue
            val ni = sysInterfaces.find { it.name == lp.interfaceName } ?: continue
            var flags = 0
            if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET))
                flags = OsConstants.IFF_UP or OsConstants.IFF_RUNNING
            if (ni.isLoopback) flags = flags or OsConstants.IFF_LOOPBACK
            if (ni.isPointToPoint) flags = flags or OsConstants.IFF_POINTOPOINT
            if (ni.supportsMulticast()) flags = flags or OsConstants.IFF_MULTICAST
            result.add(LibboxNetworkInterface(
                index = ni.index,
                mtu = runCatching { ni.mtu }.getOrDefault(0),
                name = ni.name,
                addresses = ni.interfaceAddresses.map { it.toPrefix() },
                flags = flags,
                type = when {
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> InterfaceTypeWIFI
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> InterfaceTypeCellular
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> InterfaceTypeEthernet
                    else -> InterfaceTypeOther
                },
                dnsServer = lp.dnsServers.mapNotNull { it.hostAddress },
                // Домены поиска и шлюз Android ядру не сообщает — как и прежде.
                dnsSearchDomain = emptyList(),
                gateway = emptyList(),
                metered = !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED),
            ))
        }
        return result
    }

    override fun underNetworkExtension(): Boolean = false
    /// Ядро 1.14.9-lx.54: признак сборки App Store (iOS/tvOS) — у Android всегда false.
    override fun underAppStore(): Boolean = false
    override fun includeAllNetworks(): Boolean = false
    override fun clearDNSCache() {}

    /// §049 F12.3 + §050 actual root cause fix:
    ///
    /// `WifiManager.connectionInfo` на API 29+ требует `ACCESS_BACKGROUND_LOCATION`
    /// permission. Без неё binder throws **`SecurityException`** через
    /// `Parcel.readException()`. У нас этой permission в Manifest нет.
    ///
    /// **Реальный crash mechanism (раскрыт в §050)**:
    /// 1. Sing-box (Go) → cgo → `cproxy_PlatformInterface_ReadWIFIState`
    /// 2. Java callback `readWIFIState()` invokes `WifiManager.connectionInfo`
    /// 3. SecurityException thrown без permission (API 29+)
    /// 4. Exception propagates through JNI boundary без handler в cproxy code
    /// 5. `Seq$RefTracker.incRefnum` пытается cleanup → JNI env corrupted
    /// 6. `ClassLinker::FindClass` fails → `Runtime::Abort`
    /// 7. abort message "Unknown reference: 42" — **misleading follow-up**
    ///    effect broken JNI state, не реальный refnum lookup issue.
    ///
    /// Reference SagerNet не падает потому что проверяет permission ДО
    /// `cs.startOrReloadService()` через `commandServer.needWIFIState() &&
    /// !hasPermission()` → stopAndAlert. Sing-box не запускается без permission.
    ///
    /// **Defensive fix**: try/catch SecurityException → return null. Sing-box
    /// получает null gracefully (как раньше когда readWIFIState всегда был null).
    ///
    /// Combined с permission check в `BoxService.startSingbox` (post-`startOrReloadService`
    /// `needWIFIState() && !hasPermission()` warning log) — F12.3 теперь
    /// fully functional когда permission granted, fails gracefully когда нет.
    /// Delegate to `WifiInfoReader` — single source of truth для defensive
    /// чтения wifi state. См. `WifiInfoReader.kt` docstring для детального
    /// контекста (3 call-sites consolidation, drift risk история).
    override fun readWIFIState(): WIFIState {
        // §747 — тип ядра `WIFIState` собирается здесь, а не в `WifiInfoReader`:
        // тем же читателем пользуется окно, а в его процессе ядра нет. null на
        // любую ошибку — sing-box обрабатывает gracefully (F12.3).
        val state = when (val r = WifiInfoReader.read(BoxApplication.application)) {
            is WifiInfoReader.Result.Success -> WIFIState(r.ssid, r.bssid)
            is WifiInfoReader.Result.UnknownSsid -> WIFIState("", "")
            else -> null
        }
        if (state == null) {
            android.util.Log.w("PIW",
                "readWIFIState: null (permission missing / location off / no wifi / runtime error)")
        } else if (state.ssid.isEmpty()) {
            android.util.Log.w("PIW",
                "readWIFIState: <unknown ssid> — see WifiInfoReader log for the reason")
        } else {
            android.util.Log.d("PIW",
                "readWIFIState: ssid='${state.ssid}' bssid='${state.bssid}'")
        }
        // Пустая структура для ядра — то же, чем раньше был null.
        return state ?: WIFIState(ssid = "", bssid = "")
    }

    // §179 (rc.6) — `systemCertificates()` УДАЛЁН из PlatformInterface ядром
    // (javap AAR rc.6: метода нет). sing-box 1.14 апстрим-мердж перенёс сбор
    // системных CA внутрь Go-рантайма (читает AndroidCAStore сам через
    // platform-bridge), наш Kotlin-сборщик §128 больше не нужен и не вызывается.
    // Оставлять `override fun systemCertificates()` = 'overrides nothing' →
    // ошибка компиляции. Удалён целиком. Если TLS к серверам с системными
    // (не встроенными) CA сломается на rc.6 — вернуть как НЕ-override хук через
    // отдельный binding (маловероятно: ядро берёт CA само).

    // ─── libbox 1.14: новые методы PlatformInterface ────────────────────
    // sing-box 1.14 влил Tailscale/SSH-сервер. Для Android VPN-клиента этот
    // функционал не нужен — отдаём безопасные заглушки. Контракт §050/§151:
    // методы БЕЗ `throws Exception` (registerMyInterface, *NeighborMonitor,
    // usePlatformShell) бросать НЕЛЬЗЯ → no-op; error-возвращающие — пустые
    // значения, чтобы ядро деградировало gracefully, а не валилось.

    /** Tailscale identity hook — на Android не используем. */
    override fun registerMyInterface(name: String) {}

    override fun usePlatformShell(): Boolean = false

    override fun checkPlatformShell() {}

    override fun lookupUser(username: String): io.nekohasekai.libbox.PlatformUser =
        io.nekohasekai.libbox.PlatformUser(
            username = "", uid = 0, gid = 0, homeDir = "", shell = "", groups = emptyList(),
        )

    override fun lookupSFTPServer(): String = ""

    override fun readSystemSSHHostKey(): String = ""

    override fun tailscaleHostname(): String = ""

    override fun openShellSession(
        user: io.nekohasekai.libbox.PlatformUser,
        command: String,
        env: List<String>,
        termType: String,
        width: Int,
        height: Int
    ): io.nekohasekai.libbox.ShellSession = throw UnsupportedOperationException("shell not supported on Android")

    override fun startNeighborMonitor(listener: io.nekohasekai.libbox.NeighborUpdateListenerRef?) {}

    override fun closeNeighborMonitor(listener: io.nekohasekai.libbox.NeighborUpdateListenerRef?) {}

    // ─── 1.14.0-lx.3 (rc.2): platform-bridge (upstream L3-forwarding) ────
    // Апстрим влил "bridge outbound" — платформенный L3-мост, где ОС отдаёт
    // ядру отдельный TUN-fd под egress. Android VPN-клиент его не использует
    // (весь трафик уже идёт через наш единственный VpnService-TUN). Контракт
    // §050/§151: `usePlatformBridge` БЕЗ `throws` → безопасный `false`, ядро
    // мост не строит; `createBridge` С `throws Exception` (как openShellSession)
    // — ядро его не позовёт при false, но контракт требует реализацию.

    /** Не используем platform-bridge — весь трафик через VpnService-TUN. */
    override fun usePlatformBridge(): Boolean = false

    /// `cancelNotification` — новый метод PlatformInterface в ядре lx.27-rc.2
    /// (пришёл из апстрима вместе с Taildrop). Дефолт — no-op: реализации без
    /// собственных уведомлений (ProbeSession) не обязаны его переопределять,
    /// а `BoxVpnService` форвардит в `BoxService.cancelNotification`.
    /// Сигнатура с `throws` (§151 F1: бросать отсюда безопасно), но нам нечего
    /// бросать — уведомлений мы не ставили.
    override fun cancelNotification(identifier: String, typeID: Int) {}

    /// Ядро 1.15: auto_redirect может отдать перехват платформе. Ядро
    /// спрашивает только при `tun.auto_redirect: true` (root-only tproxy,
    /// §124); false — ядро само ставит nftables/iptables, как на 1.14, и
    /// [createAutoRedirect] не зовёт.
    override fun usePlatformAutoRedirect(): Boolean = false

    override fun createAutoRedirect(
        options: ByteArray,
        handler: io.nekohasekai.libbox.AutoRedirectHandlerRef?
    ): io.nekohasekai.libbox.AutoRedirectSession =
        throw UnsupportedOperationException("platform auto-redirect not used on Android")

    override fun createBridge(
        options: io.nekohasekai.libbox.BridgeOptions
    ): io.nekohasekai.libbox.BridgeSession =
        throw UnsupportedOperationException("platform bridge not used on Android")
}

private fun InterfaceAddress.toPrefix(): String {
    return if (address is Inet6Address) {
        "${Inet6Address.getByAddress(address.address).hostAddress}/$networkPrefixLength"
    } else {
        "${address.hostAddress}/$networkPrefixLength"
    }
}

