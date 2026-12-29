package com.leadaxe.lxbox.vpn

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import android.util.Log
import java.io.File
import java.util.Calendar
import java.util.TimeZone

/// Статистика использования — процессорное время своего процесса по суткам
/// (записи 960–962). Система отдаёт его без разрешений; ни таймеров, ни
/// пробуждений здесь нет.
///
/// Счёт идёт отрезками между отметками [mark]. Отрезок «под условием» (у
/// службы — туннель поднят и экран погашен, у окна — окно на экране) копится
/// отдельно. Убитый процесс теряет отрезок целиком: и процессор, и часы.
///
/// Строки: `b <сутки>` — первые сутки счёта (неполные); `d <сутки> <процессор>
/// <часы под условием> <процессор под условием>`, всё в миллисекундах.
class UsageCpu(startElapsed: Long) {
    private class Day(var cpu: Long = 0, var on: Long = 0, var onCpu: Long = 0)

    private val days = sortedMapOf<String, Day>()
    private var began: String? = null

    // Отсчёт процессора — с нуля: он начинается вместе с процессом.
    private var lastCpu = 0L
    private var lastElapsed = startElapsed
    private var on = false

    fun load(lines: List<String>) {
        for (line in lines) {
            val p = line.trim().split(' ')
            if (p[0] == "b" && p.size == 2) began = p[1]
            if (p[0] != "d" || p.size != 5) continue
            val v = p.drop(2).map { it.toLongOrNull() ?: return@map -1L }
            if (v.all { it >= 0 }) days[p[1]] = Day(v[0], v[1], v[2])
        }
    }

    /// Закрыть отрезок и открыть следующий с условием [next]. Длина — по
    /// монотонным часам, сутки — по настенным на сейчас: перевод часов длину
    /// не меняет. Отрезок через полночь делится по времени.
    fun mark(cpu: Long, elapsed: Long, wall: Long, next: Boolean, tz: TimeZone) {
        val dCpu = (cpu - lastCpu).coerceAtLeast(0)
        val dEl = (elapsed - lastElapsed).coerceAtLeast(0)
        if (began == null) began = dayOf(wall, tz)
        var end = wall
        var elLeft = dEl
        var cpuLeft = dCpu
        while (true) {
            val part = minOf(elLeft, end - UsageJournal.cutoff(end, 0, tz))
            val last = part >= elLeft
            val c = if (last) cpuLeft else dCpu * part / dEl
            val d = days.getOrPut(dayOf(end, tz)) { Day() }
            d.cpu += c
            if (on) {
                d.on += part
                d.onCpu += c
            }
            if (last) break
            elLeft -= part
            cpuLeft -= c
            end -= part + 1
        }
        lastCpu = cpu
        lastElapsed = elapsed
        on = next
    }

    fun lines(wall: Long, windowDays: Int, tz: TimeZone): List<String> {
        val from = dayOf(UsageJournal.cutoff(wall, windowDays, tz), tz)
        days.headMap(from).clear()
        return listOfNotNull(began?.let { "b $it" }) +
            days.map { (k, d) -> "d $k ${d.cpu} ${d.on} ${d.onCpu}" }
    }

    companion object {
        private const val TAG = "UsageCpu"

        /// Файл процесса окна; служба пишет свои строки в отметку «жив».
        const val WINDOW_FILE = "cpu_ui"

        private fun dayOf(wall: Long, tz: TimeZone): String {
            val c = Calendar.getInstance(tz)
            c.timeInMillis = wall
            return "%04d-%02d-%02d".format(
                java.util.Locale.ROOT,
                c.get(Calendar.YEAR), c.get(Calendar.MONTH) + 1, c.get(Calendar.DAY_OF_MONTH),
            )
        }

        /// Счётчик этого процесса: у `:ui` и `:bg` он у каждого свой.
        private var own: UsageCpu? = null

        private fun mine(file: File): UsageCpu = own ?: UsageCpu(Process.getStartElapsedRealtime()).also {
            if (file.exists()) it.load(file.readLines())
            own = it
        }

        private fun UsageCpu.markNow(next: Boolean) = mark(
            Process.getElapsedCpuTime(), SystemClock.elapsedRealtime(),
            System.currentTimeMillis(), next, TimeZone.getDefault(),
        )

        // ── служба ──

        private var screen: BroadcastReceiver? = null

        /// Отметка службы: строки для файла «жив» [file]. [up] — туннель с
        /// этого момента поднят. Экран между отметками ведут его события,
        /// запись на диск — вместе с отметкой «жив».
        @Synchronized
        fun service(ctx: Context, file: File, up: Boolean, windowDays: Int): List<String> {
            val cpu = mine(file)
            cpu.markNow(up && !interactive(ctx))
            watchScreen(ctx, up)
            return cpu.lines(System.currentTimeMillis(), windowDays, TimeZone.getDefault())
        }

        private fun interactive(ctx: Context) =
            (ctx.getSystemService(Context.POWER_SERVICE) as PowerManager).isInteractive

        private fun watchScreen(ctx: Context, up: Boolean) {
            val app = ctx.applicationContext
            val r = screen
            if (up && r == null) {
                val fresh = object : BroadcastReceiver() {
                    override fun onReceive(c: Context, i: Intent) = onScreen(i.action == Intent.ACTION_SCREEN_OFF)
                }
                app.registerReceiver(fresh, IntentFilter(Intent.ACTION_SCREEN_OFF).apply {
                    addAction(Intent.ACTION_SCREEN_ON)
                })
                screen = fresh
            } else if (!up && r != null) {
                screen = null
                app.unregisterReceiver(r)
            }
        }

        @Synchronized
        private fun onScreen(off: Boolean) {
            if (screen != null) own?.markNow(off)
        }

        // ── окно ──

        private var windowOpen = false

        /// Окно показано или скрыто; [open] == null — конец фонового прохода
        /// без окна. На диск — когда окно скрыто.
        @Synchronized
        fun window(ctx: Context, open: Boolean?) {
            runCatching {
                val dir = File(ctx.noBackupFilesDir, UsageJournal.DIR)
                val file = File(dir, WINDOW_FILE)
                if (open != null) windowOpen = open
                val cpu = mine(file)
                cpu.markNow(windowOpen)
                if (windowOpen) return
                dir.mkdirs()
                val lines = cpu.lines(
                    System.currentTimeMillis(), UsageJournal.windowDays(ctx), TimeZone.getDefault())
                file.writeText(lines.joinToString("\n", postfix = "\n"))
            }.onFailure { Log.w(TAG, "window cpu time not written: ${it.message}") }
        }
    }
}
