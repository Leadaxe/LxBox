package com.leadaxe.lxbox.vpn

import android.content.Context
import android.os.SystemClock
import android.util.Log
import java.io.File
import java.util.Calendar
import java.util.TimeZone

/// Статистика использования, этап 1 — журнал работы туннеля для суточных
/// счётчиков. Пишет только сервис (`:bg`), окно его читает и сводит по дням
/// (`lib/services/usage_stats/usage_counters.dart`); один писатель на файл.
///
/// Строки журнала `sessions.log`:
///   `s <wall_ms> <elapsed_ms>` — туннель поднялся (`Started`; в режиме
///   «только прокси» — заработал локальный прокси: это тот же статус сервиса);
///   `e <wall_ms> <elapsed_ms>` — туннель остановлен;
///   `c <wall_ms> <elapsed_ms>` — сессия, начатая до окна хранения, с границы
///   окна (не старт: запусков не добавляет);
///   `W|M|O|N <wall_ms> <elapsed_ms>` — вид сети под туннелем с этого момента
///   (Wi-Fi, мобильная, прочая, нет сети; этап 2, записи 950/951): пишется
///   после старта и при смене вида, только пока сессия открыта. Только вид —
///   ни имени сети, ни адресов.
/// Файл `alive` — строка `a <wall_ms> <elapsed_ms>` и под ней процессорное
/// время службы по суткам ([UsageCpu]), переписывается раз в минуту, пока
/// туннель поднят: процесс, убитый без `Stopped`, теряет не больше минуты. `elapsed_ms` — `SystemClock.elapsedRealtime()`: длительность
/// берётся по нему, поэтому перевод часов не даёт отрицательного периода.
///
/// Каталог — `noBackupFilesDir`: системный бэкап и перенос на другое
/// устройство его не берут; бэкап, перенос и дамп самого приложения собраны
/// из явных списков и этот каталог не читают.
object UsageJournal {
    private const val TAG = "UsageJournal"
    const val DIR = "usage_stats"
    const val LOG = "sessions.log"
    const val ALIVE = "alive"

    const val WINDOW = "window"

    /// Сколько полных прошлых суток хранится (плюс текущие): 2, а при
    /// включённой статистике — число из отметки `window` окна (30).
    @Volatile var WINDOW_DAYS = 2
        private set

    /// Окно для любого процесса (окно пишет свои события, журнал — сервис).
    fun windowDays(ctx: Context): Int = readWindow(dir(ctx))

    private fun readWindow(d: File): Int =
        runCatching { File(d, WINDOW).readText().trim().toInt() }.getOrNull()?.coerceIn(2, 30) ?: 2

    private fun dir(ctx: Context) = File(ctx.noBackupFilesDir, DIR)

    @Synchronized
    fun onStarted(ctx: Context) = write(ctx) { log, alive, wall, el ->
        val lines = readLines(log).toMutableList()
        val dangling = closeDangling(lines, readAlive(alive))
        lines.add("s $wall $el")
        // Этап 2: вид сети с начала сессии (950/951).
        val net = UsageEvents.markOf(UsageEvents.netKind(ctx))
        lines.add("$net $wall $el")
        val kept = trim(lines, wall, WINDOW_DAYS, TimeZone.getDefault())
        log.writeText(kept.joinToString("\n", postfix = "\n"))
        writeAlive(ctx, alive, wall, el, up = true)
        lastNet = net
        if (dangling != null) countDangling(ctx, dangling, el)
        markFirstStart(ctx, log.parentFile!!, wall)
    }

    /// Сеть под туннелем сменилась (колбэк [DefaultNetworkMonitor]): отметка
    /// вида сети дописывается, только если вид другой и сессия открыта.
    @Volatile private var lastNet: Char? = null

    @Synchronized
    fun onNetwork(ctx: Context) = write(ctx) { log, _, wall, el ->
        // Только при поднятом туннеле: монитор сети работает и у пробы.
        if (TunnelState.status != VpnStatus.Started) return@write
        val net = UsageEvents.markOf(UsageEvents.netKind(ctx))
        if (net == lastNet) return@write
        val lines = readLines(log)
        if (lastSession(lines)?.opens != true) return@write
        lastNet = net
        log.appendText("$net $wall $el\n")
    }

    @Synchronized
    fun onStopped(ctx: Context) = write(ctx) { log, alive, wall, el ->
        val lines = readLines(log).toMutableList()
        // Остановка без старта (повторный Stopped) журнал не трогает.
        if (lastSession(lines)?.opens != true) return@write
        lastNet = null
        lines.add("e $wall $el")
        val kept = trim(lines, wall, WINDOW_DAYS, TimeZone.getDefault())
        log.writeText(kept.joinToString("\n", postfix = "\n"))
        writeAlive(ctx, alive, wall, el, up = false)
    }

    /// Раз в минуту, пока туннель поднят. С переходом через полночь журнал
    /// подрезается: туннель может работать неделями без старта и остановки.
    @Synchronized
    fun onAlive(ctx: Context) = write(ctx) { log, alive, wall, el ->
        val prev = readAlive(alive)
        writeAlive(ctx, alive, wall, el, up = true)
        val tz = TimeZone.getDefault()
        if (prev == null || cutoff(prev.wall, 0, tz) != cutoff(wall, 0, tz)) {
            rewriteTrimmed(log, wall)
        }
    }

    /// При запуске процесса сервиса: дни старше окна стираются и тогда, когда
    /// туннель давно не включали.
    @Synchronized
    fun trimNow(ctx: Context) = write(ctx) { log, alive, wall, _ ->
        rewriteTrimmed(log, wall)
        // Этап 2: старые сутки событий стираются и без новых событий.
        UsageEvents.trimNow(ctx)
        val a = readAlive(alive)
        if (a != null && a.wall < cutoff(wall, WINDOW_DAYS, TimeZone.getDefault())) {
            alive.delete()
        }
    }

    /// Отметка «жив» и под ней процессорное время службы — одной записью.
    private fun writeAlive(ctx: Context, alive: File, wall: Long, el: Long, up: Boolean) {
        val cpu = runCatching { UsageCpu.service(ctx, alive, up, WINDOW_DAYS) }
            .onFailure { Log.w(TAG, "service cpu time not read: ${it.message}") }
            .getOrDefault(emptyList())
        alive.writeText((listOf("a $wall $el") + cpu).joinToString("\n", postfix = "\n"))
    }

    private fun rewriteTrimmed(log: File, wall: Long) {
        if (!log.exists()) return
        val lines = readLines(log)
        val kept = trim(lines, wall, WINDOW_DAYS, TimeZone.getDefault())
        if (kept == lines) return
        if (kept.isEmpty()) log.delete() else log.writeText(kept.joinToString("\n", postfix = "\n"))
    }

    private inline fun write(
        ctx: Context,
        block: (log: File, alive: File, wall: Long, elapsed: Long) -> Unit,
    ) {
        runCatching {
            val d = dir(ctx)
            d.mkdirs()
            WINDOW_DAYS = readWindow(d)
            block(
                File(d, LOG),
                File(d, ALIVE),
                System.currentTimeMillis(),
                SystemClock.elapsedRealtime(),
            )
        }.onFailure { Log.w(TAG, "usage journal write failed: ${it.message}") }
    }

    /// Для процесса окна (будильник фонового прохода): туннель, по журналу,
    /// поднят — последняя отметка сессии открывает её, и сессия начата в этом
    /// включении телефона (после перезагрузки незакрытая сессия — не туннель).
    /// Свежесть отметки «жив» не требуется: её пишет таймер сервиса, а он в
    /// спящем телефоне стоит. Сессию, брошенную убитым сервисом, отсекает
    /// будильник по живому процессу сервиса. Без вызова `:bg`: проверка не
    /// поднимает процесс сервиса. Точный ответ даёт проход.
    fun tunnelLikelyUp(ctx: Context): Boolean = runCatching {
        val last = lastSession(readLines(File(dir(ctx), LOG)))
        last != null && last.opens && sameBoot(last)
    }.getOrDefault(false)

    /// Отметка этого включения телефона: время с загрузки не меньше её и
    /// момент загрузки, посчитанный по ней, совпадает с нынешним (запас —
    /// на подводку часов).
    private fun sameBoot(m: Mark): Boolean {
        val el = SystemClock.elapsedRealtime()
        if (el < m.elapsed) return false
        val bootNow = System.currentTimeMillis() - el
        return kotlin.math.abs(bootNow - (m.wall - m.elapsed)) <= BOOT_SLACK_MS
    }

    private const val BOOT_SLACK_MS = 10 * 60 * 1000L

    private fun readLines(f: File): List<String> =
        if (f.exists()) f.readLines().filter { it.isNotBlank() } else emptyList()

    private fun readAlive(f: File): Mark? =
        f.takeIf { it.exists() }?.readLines()?.firstOrNull()?.let(::parse)

    data class Mark(val kind: Char, val wall: Long, val elapsed: Long) {
        val opens get() = kind == 's' || kind == 'c'

        /// Отметка сессии (старт, продолжение, остановка), не вида сети.
        val session get() = kind == 's' || kind == 'c' || kind == 'e'

        /// Отметка вида сети: `W` Wi-Fi, `M` мобильная, `O` прочая, `N` нет.
        val net get() = kind == 'W' || kind == 'M' || kind == 'O' || kind == 'N'
    }

    /// Последняя отметка сессии (отметки вида сети пропускаются).
    fun lastSession(lines: List<String>): Mark? =
        lines.asReversed().asSequence().mapNotNull(::parse).firstOrNull { it.session }

    fun parse(line: String): Mark? {
        val p = line.trim().split(' ')
        if (p.size != 3 || p[0].length != 1) return null
        val wall = p[1].toLongOrNull() ?: return null
        val el = p[2].toLongOrNull() ?: return null
        return Mark(p[0][0], wall, el)
    }

    /// Прошлый старт без остановки (процесс убит): закрыть его последней
    /// отметкой «жив», если она того же запуска, иначе — нулевой длиной.
    /// Возвращает открытую отметку закрытой сессии (`null` — закрывать нечего).
    fun closeDangling(lines: MutableList<String>, alive: Mark?): Mark? {
        val last = lastSession(lines) ?: return null
        if (!last.opens) return null
        val end = if (alive != null && alive.elapsed >= last.elapsed && alive.wall >= last.wall) {
            alive
        } else {
            last
        }
        lines.add("e ${end.wall} ${end.elapsed}")
        return last
    }

    /// Этап 2: туннель, оставшийся открытым в журнале, — процесс сервиса
    /// умер с поднятым туннелем: «туннель остановился сам» (1100), в сутки
    /// начала сессии, без вида сети (момент смерти неизвестен). Не считается,
    /// когда это заведомо не сбой: перезагрузка телефона (монотонные часы
    /// начались заново), обновление приложения, принудительная остановка
    /// человеком в настройках системы, падение (его считает 1400) — две
    /// последние различимы только на Android 11+ (`ApplicationExitInfo`).
    private fun countDangling(ctx: Context, start: Mark, elapsedNow: Long) {
        runCatching {
            // Перезагрузка: момент загрузки (настенное − монотонное) другой.
            val bootThen = start.wall - start.elapsed
            val bootNow = System.currentTimeMillis() - elapsedNow
            if (elapsedNow < start.elapsed || kotlin.math.abs(bootNow - bootThen) > 60_000) return
            val updated = ctx.packageManager.getPackageInfo(ctx.packageName, 0).lastUpdateTime
            if (updated >= start.wall) return
            if (ExitMarks.bgDeathIsNotFailure(ctx, start.wall)) return
            UsageEvents.count(ctx, 1100, at = start.wall)
        }
    }

    // ───────────── первое подключение (958/959) ─────────────

    /// Файл стороны окна: `1` — первый запуск окна был запуском этой
    /// установки (установка не обновлялась), `0` — нет. Пишется один раз.
    const val NEWBIE = "newbie"

    /// Файл сервиса: `<wall_ms> <install_ms>` первого поднятого туннеля
    /// новичка, `-` — первое подключение не узнать (установка старше счёта).
    /// Пишется один раз и окном хранения не подрезается.
    const val FIRST_START = "first_start"

    /// Сторона окна при старте процесса.
    fun markInstall(ctx: Context) {
        runCatching {
            val d = dir(ctx)
            val f = File(d, NEWBIE)
            if (f.exists()) return
            d.mkdirs()
            val pi = ctx.packageManager.getPackageInfo(ctx.packageName, 0)
            f.writeText(if (pi.firstInstallTime == pi.lastUpdateTime) "1\n" else "0\n")
        }.onFailure { Log.w(TAG, "install mark failed: ${it.message}") }
    }

    private fun markFirstStart(ctx: Context, d: File, wall: Long) {
        runCatching {
            val f = File(d, FIRST_START)
            if (f.exists()) return
            val newbie = File(d, NEWBIE).takeIf { it.exists() }?.readText()?.trim() == "1"
            val installed = ctx.packageManager.getPackageInfo(ctx.packageName, 0).firstInstallTime
            f.writeText(if (newbie) "$wall $installed\n" else "-\n")
        }
    }

    /// Начало локальных суток [windowDays] дней назад от суток [nowWall].
    fun cutoff(nowWall: Long, windowDays: Int, tz: TimeZone): Long {
        val c = Calendar.getInstance(tz)
        c.timeInMillis = nowWall
        c.set(Calendar.HOUR_OF_DAY, 0)
        c.set(Calendar.MINUTE, 0)
        c.set(Calendar.SECOND, 0)
        c.set(Calendar.MILLISECOND, 0)
        c.add(Calendar.DAY_OF_MONTH, -windowDays)
        return c.timeInMillis
    }

    /// Оставить только отметки с начала окна: текущие сутки и [windowDays]
    /// полных прошлых. Сессия, начатая до окна и закончившаяся в нём,
    /// начинается с границы окна. Нечитаемые строки выбрасываются.
    fun trim(lines: List<String>, nowWall: Long, windowDays: Int, tz: TimeZone): List<String> {
        val from = cutoff(nowWall, windowDays, tz)
        val out = mutableListOf<String>()
        // Сессия, начатая до окна, и вид сети в ней на границу окна.
        var open: Mark? = null
        var net: Mark? = null
        fun carry() {
            val s = open ?: return
            val el = s.elapsed + (from - s.wall)
            out.add("c $from $el")
            net?.let { out.add("${it.kind} $from $el") }
            open = null
            net = null
        }
        for (line in lines) {
            val m = parse(line) ?: continue
            if (m.wall >= from) carry()
            when {
                m.opens -> {
                    if (m.wall >= from) out.add(line)
                    open = if (m.wall >= from) null else m
                    net = null
                }
                m.kind == 'e' -> {
                    if (m.wall >= from) out.add(line)
                    open = null
                    net = null
                }
                m.net -> {
                    if (m.wall >= from) out.add(line) else if (open != null) net = m
                }
            }
        }
        // Сессия, начатая до окна и ещё идущая.
        carry()
        // В начале окна — только старт или продолжение сессии.
        while (out.firstOrNull()?.let(::parse)?.opens == false) out.removeAt(0)
        return out
    }
}
