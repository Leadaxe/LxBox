package com.leadaxe.lxbox.vpn

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/// §747 — дамп различает штатный выход процесса и убийство.
///
/// Оба процесса штатно выходят через `Process.killProcess(myPid())`, а это для
/// системы SIGKILL самому себе: `ApplicationExitInfo` пишет `SIGNALED`/9, как
/// при убийстве. Перед таким выходом процесс ставит метку
/// `setProcessStateSummary` (`self:…`), система кладёт её в запись о смерти.
///
/// Системный журнал хранит не больше 16 записей на приложение, закрытия окна
/// вытесняют из него настоящее убийство VPN-процесса. Поэтому смерти `:bg` без
/// метки `self:` копируются в своё кольцо `files/bg_exit_journal.json`.
/// Пишет кольцо только `:bg` (при старте процесса).
object ExitMarks {
    private const val TAG = "ExitMarks"
    const val SELF_PREFIX = "self:"
    private const val JOURNAL_FILE = "bg_exit_journal.json"
    const val JOURNAL_SIZE = 20
    /// Больше система не хранит (`config_app_exit_info_history_list_size`).
    const val SYSTEM_MAX = 16

    const val UI_WINDOW_CLOSED = "self:ui-window-closed"
    const val UI_QUIT = "self:ui-quit"

    /// Метка `:bg` по причине `BgLifecycle.exit`: `self:bg-<причина>`,
    /// короткая ASCII.
    fun bg(reason: String): String {
        val label = when {
            reason == "idle" -> "idle"
            reason == "quitApp" -> "quit"
            reason.startsWith("drop the core") -> "recycle-core"
            else -> reason.lowercase().replace(Regex("[^a-z0-9]+"), "-").trim('-').take(40)
        }
        return "${SELF_PREFIX}bg-$label"
    }

    /// Поставить метку перед штатным самозавершением. API < 30 — no-op.
    fun mark(ctx: Context, label: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        runCatching {
            val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            am.setProcessStateSummary(label.toByteArray(Charsets.US_ASCII).copyOf(minOf(label.length, 128)))
        }.onFailure { Log.w(TAG, "setProcessStateSummary failed: ${it.message}") }
    }

    @androidx.annotation.RequiresApi(Build.VERSION_CODES.R)
    private fun readSystem(ctx: Context): List<ApplicationExitInfo> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return emptyList()
        val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
            ?: return emptyList()
        return runCatching {
            am.getHistoricalProcessExitReasons(ctx.packageName, 0, SYSTEM_MAX)
        }.getOrElse {
            Log.w(TAG, "getHistoricalProcessExitReasons failed: ${it.message}")
            emptyList()
        }
    }

    @androidx.annotation.RequiresApi(Build.VERSION_CODES.R)
    private fun summaryOf(info: ApplicationExitInfo): String? =
        info.processStateSummary?.takeIf { it.isNotEmpty() }
            ?.toString(Charsets.US_ASCII)

    /// Журнал выходов для дампа: до 16 записей, имя процесса, pid, метка.
    /// `trace` — только для падений и ANR, чтобы дамп не распухал.
    fun readExitInfo(ctx: Context): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return emptyList()
        return readSystem(ctx).map { info ->
            val withTrace = info.reason == ApplicationExitInfo.REASON_CRASH ||
                info.reason == ApplicationExitInfo.REASON_CRASH_NATIVE ||
                info.reason == ApplicationExitInfo.REASON_ANR
            mapOf(
                "timestamp" to info.timestamp,
                "process" to info.processName,
                "pid" to info.pid,
                "reason" to reasonName(info.reason),
                "status" to info.status,
                "summary" to summaryOf(info),
                "description" to info.description,
                "importance" to info.importance,
                "pss" to info.pss,
                "rss" to info.rss,
                "trace" to if (withTrace) runCatching {
                    info.traceInputStream?.use { it.bufferedReader().readText() }
                }.getOrNull() else null,
            )
        }
    }

    // ───────────── кольцо смертей `:bg` ─────────────

    private fun journalFile(ctx: Context) = File(ctx.filesDir, JOURNAL_FILE)

    /// Отбор системных записей в кольцо: процесс `:bg` и без метки `self:`.
    private fun bgDeaths(ctx: Context): List<JSONObject> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return emptyList()
        return readSystem(ctx)
            .filter { it.processName?.endsWith(ProcessRole.BG_SUFFIX) == true }
            .filter { summaryOf(it)?.startsWith(SELF_PREFIX) != true }
            .map { info ->
                JSONObject()
                    .put("timestamp", info.timestamp)
                    .put("process", info.processName)
                    .put("pid", info.pid)
                    .put("reason", reasonName(info.reason))
                    .put("status", info.status)
                    .put("summary", summaryOf(info) ?: JSONObject.NULL)
                    .put("description", info.description ?: JSONObject.NULL)
                    .put("importance", info.importance)
            }
    }

    private fun readJournal(ctx: Context): List<JSONObject> = runCatching {
        val arr = JSONArray(journalFile(ctx).readText())
        (0 until arr.length()).map { arr.getJSONObject(it) }
    }.getOrDefault(emptyList())

    /// Слить и обрезать: дедупликация по timestamp+pid, старые впереди,
    /// последние [JOURNAL_SIZE].
    internal fun merge(old: List<JSONObject>, fresh: List<JSONObject>): List<JSONObject> {
        val seen = HashSet<String>()
        return (old + fresh)
            .filter { seen.add("${it.optLong("timestamp")}:${it.optInt("pid")}") }
            .sortedBy { it.optLong("timestamp") }
            .takeLast(JOURNAL_SIZE)
    }

    /// `:bg` при старте: дописать новые смерти `:bg` в кольцо.
    @Synchronized
    /// Возвращает моменты новых (впервые попавших в кольцо) падений `:bg`
    /// (`CRASH`, `CRASH_NATIVE`) — статистика использования считает их (1400).
    fun collectBgDeaths(ctx: Context): List<Long> {
        val crashes = mutableListOf<Long>()
        runCatching {
            val old = readJournal(ctx)
            val merged = merge(old, bgDeaths(ctx))
            if (merged.size == old.size && merged == old) return crashes
            val known = old.map { "${it.optLong("timestamp")}:${it.optInt("pid")}" }.toHashSet()
            for (o in merged) {
                val r = o.optString("reason")
                if ((r == "CRASH" || r == "CRASH_NATIVE") &&
                    "${o.optLong("timestamp")}:${o.optInt("pid")}" !in known
                ) crashes += o.optLong("timestamp")
            }
            val f = journalFile(ctx)
            val tmp = File(f.parentFile, "$JOURNAL_FILE.tmp")
            tmp.writeText(JSONArray(merged).toString())
            if (!tmp.renameTo(f)) f.writeText(JSONArray(merged).toString())
        }.onFailure { Log.w(TAG, "collectBgDeaths failed: ${it.message}") }
        return crashes
    }

    /// Статистика использования (1100): смерть `:bg` после [since] — не сбой
    /// туннеля, а остановка человеком в настройках системы, обновление
    /// приложения, своё завершение (сюда же выход ядра Go после паники) или
    /// падение (его считает 1400). До Android 11 причин не узнать — `false`.
    fun bgDeathIsNotFailure(ctx: Context, since: Long): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return false
        return runCatching {
            val info = readSystem(ctx)
                .filter { it.processName?.endsWith(ProcessRole.BG_SUFFIX) == true }
                .filter { it.timestamp >= since }
                .maxByOrNull { it.timestamp } ?: return false
            info.reason in setOf(
                ApplicationExitInfo.REASON_USER_REQUESTED,
                ApplicationExitInfo.REASON_USER_STOPPED,
                ApplicationExitInfo.REASON_PACKAGE_UPDATED,
                ApplicationExitInfo.REASON_EXIT_SELF,
                ApplicationExitInfo.REASON_CRASH,
                ApplicationExitInfo.REASON_CRASH_NATIVE,
            )
        }.getOrDefault(false)
    }

    /// Для дампа (`:ui`): кольцо плюс свежие системные записи того же отбора,
    /// в памяти, без записи в файл.
    fun readBgJournal(ctx: Context): List<Map<String, Any?>> = runCatching {
        merge(readJournal(ctx), bgDeaths(ctx)).map { o ->
            o.keys().asSequence().associateWith { k -> o.get(k).takeIf { it != JSONObject.NULL } }
        }
    }.getOrDefault(emptyList())

    @androidx.annotation.RequiresApi(Build.VERSION_CODES.R)
    fun reasonName(code: Int): String = when (code) {
        ApplicationExitInfo.REASON_UNKNOWN -> "UNKNOWN"
        ApplicationExitInfo.REASON_EXIT_SELF -> "EXIT_SELF"
        ApplicationExitInfo.REASON_SIGNALED -> "SIGNALED"
        ApplicationExitInfo.REASON_LOW_MEMORY -> "LOW_MEMORY"
        ApplicationExitInfo.REASON_CRASH -> "CRASH"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "CRASH_NATIVE"
        ApplicationExitInfo.REASON_ANR -> "ANR"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "INITIALIZATION_FAILURE"
        ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "PERMISSION_CHANGE"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "EXCESSIVE_RESOURCE_USAGE"
        ApplicationExitInfo.REASON_USER_REQUESTED -> "USER_REQUESTED"
        ApplicationExitInfo.REASON_USER_STOPPED -> "USER_STOPPED"
        ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "DEPENDENCY_DIED"
        ApplicationExitInfo.REASON_OTHER -> "OTHER"
        ApplicationExitInfo.REASON_PACKAGE_UPDATED -> "PACKAGE_UPDATED"
        else -> "CODE_$code"
    }
}
