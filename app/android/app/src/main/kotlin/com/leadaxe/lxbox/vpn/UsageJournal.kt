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
///   окна (не старт: запусков не добавляет).
/// Файл `alive` — одна строка `a <wall_ms> <elapsed_ms>`, переписывается раз в
/// минуту, пока туннель поднят: процесс, убитый без `Stopped`, теряет не
/// больше минуты. `elapsed_ms` — `SystemClock.elapsedRealtime()`: длительность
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

    /// Сколько полных прошлых суток хранится (плюс текущие). Пока статистика
    /// не включена (а в этом этапе включить её нельзя) — 2.
    const val WINDOW_DAYS = 2

    private fun dir(ctx: Context) = File(ctx.noBackupFilesDir, DIR)

    @Synchronized
    fun onStarted(ctx: Context) = write(ctx) { log, alive, wall, el ->
        val lines = readLines(log).toMutableList()
        closeDangling(lines, readAlive(alive))
        lines.add("s $wall $el")
        val kept = trim(lines, wall, WINDOW_DAYS, TimeZone.getDefault())
        log.writeText(kept.joinToString("\n", postfix = "\n"))
        alive.writeText("a $wall $el\n")
    }

    @Synchronized
    fun onStopped(ctx: Context) = write(ctx) { log, alive, wall, el ->
        val lines = readLines(log).toMutableList()
        // Остановка без старта (повторный Stopped) журнал не трогает.
        if (lines.lastOrNull()?.let(::parse)?.opens != true) return@write
        lines.add("e $wall $el")
        val kept = trim(lines, wall, WINDOW_DAYS, TimeZone.getDefault())
        log.writeText(kept.joinToString("\n", postfix = "\n"))
        alive.writeText("a $wall $el\n")
    }

    /// Раз в минуту, пока туннель поднят. С переходом через полночь журнал
    /// подрезается: туннель может работать неделями без старта и остановки.
    @Synchronized
    fun onAlive(ctx: Context) = write(ctx) { log, alive, wall, el ->
        val prev = readAlive(alive)
        alive.writeText("a $wall $el\n")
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
        val a = readAlive(alive)
        if (a != null && a.wall < cutoff(wall, WINDOW_DAYS, TimeZone.getDefault())) {
            alive.delete()
        }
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
            block(
                File(d, LOG),
                File(d, ALIVE),
                System.currentTimeMillis(),
                SystemClock.elapsedRealtime(),
            )
        }.onFailure { Log.w(TAG, "usage journal write failed: ${it.message}") }
    }

    private fun readLines(f: File): List<String> =
        if (f.exists()) f.readLines().filter { it.isNotBlank() } else emptyList()

    private fun readAlive(f: File): Mark? =
        if (f.exists()) parse(f.readText().trim()) else null

    data class Mark(val kind: Char, val wall: Long, val elapsed: Long) {
        val opens get() = kind == 's' || kind == 'c'
    }

    fun parse(line: String): Mark? {
        val p = line.trim().split(' ')
        if (p.size != 3 || p[0].length != 1) return null
        val wall = p[1].toLongOrNull() ?: return null
        val el = p[2].toLongOrNull() ?: return null
        return Mark(p[0][0], wall, el)
    }

    /// Прошлый старт без остановки (процесс убит): закрыть его последней
    /// отметкой «жив», если она того же запуска, иначе — нулевой длиной.
    fun closeDangling(lines: MutableList<String>, alive: Mark?) {
        val last = lines.lastOrNull()?.let(::parse) ?: return
        if (!last.opens) return
        val end = if (alive != null && alive.elapsed >= last.elapsed && alive.wall >= last.wall) {
            alive
        } else {
            last
        }
        lines.add("e ${end.wall} ${end.elapsed}")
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
        var open: Mark? = null
        for (line in lines) {
            val m = parse(line) ?: continue
            when (m.kind) {
                's', 'c' -> {
                    if (m.wall >= from) out.add(line)
                    open = if (m.wall >= from) null else m
                }
                'e' -> {
                    val s = open
                    if (s != null && m.wall >= from) {
                        out.add("c $from ${s.elapsed + (from - s.wall)}")
                    }
                    open = null
                    if (m.wall >= from) out.add(line)
                }
            }
        }
        // Сессия, начатая до окна и ещё идущая.
        open?.let { out.add("c $from ${it.elapsed + (from - it.wall)}") }
        // Остановка в начале окна без своего старта не нужна.
        while (out.firstOrNull()?.startsWith("e ") == true) out.removeAt(0)
        return out
    }
}
