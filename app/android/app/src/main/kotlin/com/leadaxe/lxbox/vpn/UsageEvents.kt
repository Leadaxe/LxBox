package com.leadaxe.lxbox.vpn

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.VpnService
import android.os.Build
import android.util.Log
import java.io.File
import java.util.Calendar
import java.util.TimeZone
import java.util.concurrent.Executors

/// Статистика использования, этап 2 — суточные счётчики событий: «номер
/// словаря → число за локальные сутки».
///
/// Файл на процесс, один писатель: `events.bg` пишет сервисная сторона
/// (`:bg`), `events.ui` — сторона окна (`:ui`: сам Kotlin окна и Dart окна и
/// фонового прохода подписок через канал `usageEvent`). Окно сводит оба при
/// сборке отчёта (`usage_events.dart`).
///
/// Строка: `<yyyy-MM-dd> <номер> <число>`. Хранятся только номер и число —
/// ни текстов ошибок, ни адресов, ни имён. Файл переписывается целиком через
/// временный файл и `rename`; нечитаемые строки выбрасываются, так что
/// испорченный файл считается пустым и при следующей записи перезаписывается.
/// Окно хранения — то же, что у журнала туннеля ([UsageJournal.windowDays]).
///
/// Счёт — одна строка в месте события ([count]): не бросает, не ждёт диска
/// (запись — в своём потоке, события между записями копятся в памяти и
/// уходят одной записью).
object UsageEvents {
    private const val TAG = "UsageEvents"
    const val FILE_BG = "events.bg"
    const val FILE_UI = "events.ui"

    /// Вид сети в момент события: для сбоев номер +1 — Wi-Fi, +2 — мобильная.
    enum class Net { Wifi, Cell, Other }

    private val io = Executors.newSingleThreadExecutor { r ->
        Thread(r, "usage-events").apply { isDaemon = true }
    }
    private val pending = HashMap<String, HashMap<Int, Int>>()
    private var flushQueued = false
    @Volatile private var appCtx: Context? = null

    /// Событие номера [n]. [split] — сбой: ещё +1 (Wi-Fi) или +2 (мобильная
    /// сеть) по виду сети сейчас; прочие виды сети — только в [n]. [at] —
    /// момент события (смерть процесса, найденная позже), по умолчанию сейчас;
    /// у такого события вид сети неизвестен, [split] не действует.
    fun count(ctx: Context, n: Int, split: Boolean = false, at: Long? = null) {
        runCatching {
            val nums = mutableListOf(n)
            if (split && at == null) {
                when (netKind(ctx)) {
                    Net.Wifi -> nums += n + 1
                    Net.Cell -> nums += n + 2
                    else -> {}
                }
            }
            val day = dayOf(at ?: System.currentTimeMillis(), TimeZone.getDefault())
            synchronized(pending) {
                appCtx = ctx.applicationContext
                val m = pending.getOrPut(day) { HashMap() }
                for (x in nums) m[x] = (m[x] ?: 0) + 1
                if (flushQueued) return@runCatching
                flushQueued = true
            }
            io.execute { flush() }
        }.onFailure { Log.w(TAG, "count failed: ${it.javaClass.simpleName}") }
    }

    /// Подрезать файл событий своего процесса окном хранения (старт
    /// процесса): старые сутки стираются и без новых событий.
    fun trimNow(ctx: Context) {
        runCatching {
            synchronized(pending) { appCtx = ctx.applicationContext }
            io.execute { flush(force = true) }
        }
    }

    private fun flush(force: Boolean = false) {
        runCatching {
            val adds: Map<String, Map<Int, Int>>
            val ctx: Context
            synchronized(pending) {
                flushQueued = false
                ctx = appCtx ?: return@runCatching
                adds = pending.mapValues { HashMap(it.value) }
                pending.clear()
            }
            if (adds.isEmpty() && !force) return@runCatching
            val dir = File(ctx.noBackupFilesDir, UsageJournal.DIR)
            dir.mkdirs()
            val name = if (ProcessRole.isBg) FILE_BG else FILE_UI
            val target = File(dir, name)
            val old = if (target.exists()) target.readLines() else emptyList()
            val keepFrom = dayOf(
                UsageJournal.cutoff(System.currentTimeMillis(), UsageJournal.windowDays(ctx), TimeZone.getDefault()),
                TimeZone.getDefault(),
            )
            val out = merge(old, adds, keepFrom)
            if (old.isEmpty() && out.isEmpty()) return@runCatching
            val tmp = File(dir, "$name.tmp")
            tmp.writeText(out.joinToString("\n", postfix = if (out.isEmpty()) "" else "\n"))
            if (!tmp.renameTo(target)) {
                target.writeText(tmp.readText())
                tmp.delete()
            }
        }.onFailure { Log.w(TAG, "flush failed: ${it.javaClass.simpleName}") }
    }

    /// Строки файла + новые события → строки файла: только сутки с
    /// [keepFrom] (`yyyy-MM-dd`, строки так сравниваются по датам), по одной
    /// строке на сутки и номер; нечитаемое выброшено.
    fun merge(old: List<String>, adds: Map<String, Map<Int, Int>>, keepFrom: String): List<String> {
        val all = sortedMapOf<String, java.util.TreeMap<Int, Int>>()
        for (line in old) {
            val p = line.trim().split(' ')
            if (p.size != 3 || !isDay(p[0])) continue
            val n = p[1].toIntOrNull() ?: continue
            val c = p[2].toIntOrNull() ?: continue
            if (n <= 0 || c <= 0) continue
            val m = all.getOrPut(p[0]) { java.util.TreeMap() }
            m[n] = (m[n] ?: 0) + c
        }
        for ((day, m) in adds) {
            if (!isDay(day)) continue
            val t = all.getOrPut(day) { java.util.TreeMap() }
            for ((n, c) in m) t[n] = (t[n] ?: 0) + c
        }
        val out = mutableListOf<String>()
        for ((day, m) in all) {
            if (day < keepFrom) continue
            for ((n, c) in m) out += "$day $n $c"
        }
        return out
    }

    private fun isDay(s: String) = s.length == 10 && s[4] == '-' && s[7] == '-' &&
        s.filterIndexed { i, _ -> i != 4 && i != 7 }.all { it.isDigit() }

    fun dayOf(wall: Long, tz: TimeZone): String {
        val c = Calendar.getInstance(tz)
        c.timeInMillis = wall
        return "%04d-%02d-%02d".format(
            c.get(Calendar.YEAR), c.get(Calendar.MONTH) + 1, c.get(Calendar.DAY_OF_MONTH),
        )
    }

    // ───────────── вид сети ─────────────

    /// Вид сети под туннелем сейчас: сеть VPN (своя или чужая) не в счёт.
    /// Сервис с поднятым туннелем знает её сам ([DefaultNetworkMonitor]); без
    /// неё — сеть по умолчанию, если это не VPN, иначе любая сеть с
    /// интернетом (Wi-Fi впереди мобильной — так выбирает и система).
    /// `null` — сети нет.
    fun netKind(ctx: Context): Net? = runCatching {
        val cm = ctx.getSystemService(ConnectivityManager::class.java) ?: return null
        fun capsOf(n: Network?) = n?.let { runCatching { cm.getNetworkCapabilities(it) }.getOrNull() }
        fun kindOf(c: NetworkCapabilities): Net = when {
            c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> Net.Wifi
            c.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> Net.Cell
            else -> Net.Other
        }
        fun usable(c: NetworkCapabilities?) = c != null &&
            !c.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
            c.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        val known = if (ProcessRole.isBg) DefaultNetworkMonitor.defaultNetwork else null
        capsOf(known)?.takeIf(::usable)?.let { return kindOf(it) }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            capsOf(cm.activeNetwork)?.takeIf(::usable)?.let { return kindOf(it) }
        }
        @Suppress("DEPRECATION")
        val all = cm.allNetworks.mapNotNull { capsOf(it) }.filter(::usable)
        val kinds = all.map(::kindOf)
        when {
            Net.Wifi in kinds -> Net.Wifi
            Net.Cell in kinds -> Net.Cell
            kinds.isNotEmpty() -> Net.Other
            else -> null
        }
    }.getOrNull()

    /// Буква отметки журнала туннеля: `W` Wi-Fi, `M` мобильная, `O` прочая,
    /// `N` сети нет.
    fun markOf(net: Net?): Char = when (net) {
        Net.Wifi -> 'W'
        Net.Cell -> 'M'
        Net.Other -> 'O'
        null -> 'N'
    }
}

/// Статистика использования, этап 2 — последние значения стороны окна
/// (`state.ui`, строки `<ключ> <число>`): выбор сервера (10) и доля
/// неотвечающих серверов (953) — снимок в момент события, откуда первый
/// сервер (958) — один раз. Окном хранения не подрезается: значений
/// немного, и каждое — последнее, а не сумма. Пишет только процесс окна.
object UsageState {
    const val FILE = "state.ui"
    private val io = Executors.newSingleThreadExecutor { r ->
        Thread(r, "usage-state").apply { isDaemon = true }
    }

    /// [once] — значение не перезаписывается, если ключ уже есть. [after] —
    /// после записи (в главном потоке): тот, кто ждёт, пока файл записан.
    fun put(ctx: Context, key: String, value: Int, once: Boolean = false, after: (() -> Unit)? = null) {
        if (!key.matches(Regex("[a-z0-9_]{1,24}"))) {
            after?.invoke()
            return
        }
        val app = ctx.applicationContext
        val done = after?.let { a -> { android.os.Handler(android.os.Looper.getMainLooper()).post { a() }; Unit } }
        runCatching {
            io.execute {
                runCatching {
                    val dir = File(app.noBackupFilesDir, UsageJournal.DIR)
                    dir.mkdirs()
                    val target = File(dir, FILE)
                    val old = if (target.exists()) target.readLines() else emptyList()
                    val out = apply(old, key, value, once) ?: return@runCatching
                    val tmp = File(dir, "$FILE.tmp")
                    tmp.writeText(out.joinToString("\n", postfix = "\n"))
                    if (!tmp.renameTo(target)) {
                        target.writeText(tmp.readText())
                        tmp.delete()
                    }
                }
                done?.invoke()
            }
        }.onFailure { done?.invoke() }
    }

    /// Строки файла с новым значением; `null` — менять нечего. Нечитаемые
    /// строки выбрасываются.
    fun apply(old: List<String>, key: String, value: Int, once: Boolean): List<String>? {
        val m = linkedMapOf<String, Int>()
        for (line in old) {
            val p = line.trim().split(' ')
            if (p.size != 2 || !p[0].matches(Regex("[a-z0-9_]{1,24}"))) continue
            m[p[0]] = p[1].toIntOrNull() ?: continue
        }
        if (m[key] == value || (once && key in m)) return null
        m[key] = value
        return m.map { "${it.key} ${it.value}" }
    }
}

/// Статистика использования — факты об устройстве для отчёта (записи
/// 954–957, язык и регион телефона). Один код для окна (`VpnPlugin`) и для
/// прохода без окна (`BackgroundUpdateJobService`): тело сводки одно.
object UsageDeviceFacts {
    /// Поднята ли сеть VPN этого приложения: `NetworkCapabilities.getOwnerUid`
    /// (API 29+) отдаёт UID только самому владельцу VPN.
    @androidx.annotation.RequiresApi(Build.VERSION_CODES.Q)
    @Suppress("DEPRECATION")
    private fun ownVpnUp(context: Context): Boolean {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as android.net.ConnectivityManager
        val uid = android.os.Process.myUid()
        return cm.allNetworks.any { n ->
            val caps = cm.getNetworkCapabilities(n) ?: return@any false
            caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_VPN) && caps.ownerUid == uid
        }
    }

    /// Статистика использования — факты об устройстве для отчёта.
    ///
    /// - `tv`: режим телевизора (`UI_MODE_TYPE_TELEVISION` или
    ///   `FEATURE_LEANBACK`, как у окна); `smallestWidthDp` — для «планшет».
    /// - `memTotal` — `ActivityManager.MemoryInfo.totalMem` (без памяти ядра),
    ///   `memAdvertised` — `MemoryInfo.advertisedMem` (API 34+, номинал).
    /// - `batteryUnrestricted` — `PowerManager.isIgnoringBatteryOptimizations`
    ///   (API 23+, всегда при minSdk 24).
    /// - `alwaysOn` — `VpnService.isAlwaysOn()` (API 29+): системный
    ///   «Always-on VPN» выбран на это приложение. Система отвечает «да»
    ///   только владельцу поднятого VPN, поэтому ключ есть лишь при поднятом
    ///   туннеле L×Box ([ownVpnUp]); ниже API 29, без туннеля и при отказе
    ///   ключа нет.
    fun read(context: Context): Map<String, Any> {
        val out = HashMap<String, Any>()
        try {
            val ui = context.getSystemService(Context.UI_MODE_SERVICE) as? android.app.UiModeManager
            out["tv"] = ui?.currentModeType == android.content.res.Configuration.UI_MODE_TYPE_TELEVISION ||
                context.packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_LEANBACK)
            out["smallestWidthDp"] = context.resources.configuration.smallestScreenWidthDp
        } catch (_: Throwable) {}
        try {
            val am = context.getSystemService(Context.ACTIVITY_SERVICE) as android.app.ActivityManager
            val mi = android.app.ActivityManager.MemoryInfo()
            am.getMemoryInfo(mi)
            if (mi.totalMem > 0) out["memTotal"] = mi.totalMem
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && mi.advertisedMem > 0) {
                out["memAdvertised"] = mi.advertisedMem
            }
        } catch (_: Throwable) {}
        try {
            val pm = context.getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
            out["batteryUnrestricted"] = pm.isIgnoringBatteryOptimizations(context.packageName)
        } catch (_: Throwable) {}
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                // Ответ достоверен только при поднятом туннеле L×Box: без него
                // система отвечает «нет» при любой настройке.
                if (ownVpnUp(context)) out["alwaysOn"] = object : VpnService() {}.isAlwaysOn
            } catch (_: Throwable) {}
        }
        // Язык и регион из настроек телефона (шапка отчёта: sys_lang, region).
        try {
            out.putAll(UsageLocale.facts(context))
        } catch (_: Throwable) {}
        return out
    }
}
