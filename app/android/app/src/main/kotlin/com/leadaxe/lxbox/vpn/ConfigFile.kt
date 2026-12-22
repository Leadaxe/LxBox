package com.leadaxe.lxbox.vpn

import android.content.Context
import android.util.Log
import java.io.File

/// §747 — файл конфига ядра `files/singbox_config.json`: чтение и атомарная
/// запись. Общий для обеих сторон: пишет `:ui` (`saveConfig`), читает `:bg`
/// (`ConfigManager` с кэшем) и `:ui` (`getConfig`). Конфиг бывает больше
/// предела Binder, поэтому между процессами идёт файлом, а не вызовом.
///
/// Запись — во временный файл рядом и `rename`: читатель другого процесса
/// видит либо прежний файл, либо новый целиком.
object ConfigFile {
    private const val TAG = "ConfigManager"
    private const val CONFIG_FILE = "singbox_config.json"
    private const val VERSION_FILE = "singbox_config.version"   // §768
    private const val START_AFTER_REBUILD_FILE = "start_after_rebuild"   // §768
    private val writeLock = Any()

    private fun file(ctx: Context) = File(ctx.filesDir, CONFIG_FILE)

    /// Очищенный текст, если запись удалась; иначе null.
    fun write(ctx: Context, json: String): String? {
        return try {
            // §122 — гарантируем что в файл/кэш не попадёт clash_api (rc.2 без него).
            val clean = stripClashApi(json)
            synchronized(writeLock) {
                val target = file(ctx)
                val tmp = File(target.parentFile, "$CONFIG_FILE.tmp")
                tmp.writeText(clean)
                if (!tmp.renameTo(target)) {
                    // rename поверх существующего файла атомарен; отказ — редкость
                    // (нет места, чужой владелец). Запасной путь — прямая запись.
                    target.writeText(clean)
                    tmp.delete()
                }
                // §768 — какая версия приложения собрала конфиг. Сбой записи
                // метки оставит прежнюю — это одна лишняя пересборка.
                runCatching { versionFile(ctx).writeText(appVersionCode(ctx).toString()) }
                    .onFailure { Log.w(TAG, "Failed to write config version: ${it.message}") }
            }
            Log.d(TAG, "Config saved (${clean.length} bytes)")
            clean
        } catch (e: Exception) {
            Log.e(TAG, "Failed to save config", e)
            null
        }
    }

    /// [json] после обычной обработки записи — тот же текст, что в файле.
    fun matches(ctx: Context, json: String): Boolean = stripClashApi(json) == read(ctx)

    /// Текст конфига; файла нет или чтение не удалось (запись в лог) — null.
    fun read(ctx: Context): String? {
        return try {
            val f = file(ctx)
            if (f.exists()) stripClashApi(f.readText()) else null
        } catch (e: Exception) {
            Log.e(TAG, "Failed to load config", e)
            null
        }
    }

    /// §768 — конфиг собран другой версией приложения: файл конфига есть, а
    /// метки версии нет (записан до §768) или в ней другой `versionCode`.
    /// После обновления такой конфиг может не принять новое ядро
    /// (2.25.x → 2.26.0: `lx.wg.idle_suspend`). Нет конфига — false.
    fun isFromOtherVersion(ctx: Context): Boolean {
        return try {
            if (!file(ctx).exists()) return false
            val stamp = versionFile(ctx)
            if (!stamp.exists()) return true
            stamp.readText().trim() != appVersionCode(ctx).toString()
        } catch (e: Exception) {
            Log.w(TAG, "isFromOtherVersion failed: ${e.message}")
            false
        }
    }

    /// §768 — фоновый старт отказал из-за конфига другой версии: окно после
    /// пересборки поднимет VPN само ([takeStartAfterRebuild]).
    fun markStartAfterRebuild(ctx: Context) {
        runCatching { File(ctx.filesDir, START_AFTER_REBUILD_FILE).writeText("1") }
            .onFailure { Log.w(TAG, "markStartAfterRebuild failed: ${it.message}") }
    }

    /// §768 — забрать пометку (файл удаляется): true, если фоновый старт ждал
    /// пересборки.
    fun takeStartAfterRebuild(ctx: Context): Boolean {
        return runCatching {
            val f = File(ctx.filesDir, START_AFTER_REBUILD_FILE)
            f.exists() && f.delete()
        }.getOrDefault(false)
    }

    private fun versionFile(ctx: Context) = File(ctx.filesDir, VERSION_FILE)

    private fun appVersionCode(ctx: Context): Long {
        val info = ctx.packageManager.getPackageInfo(ctx.packageName, 0)
        return androidx.core.content.pm.PackageInfoCompat.getLongVersionCode(info)
    }

    /// §122 Фаза 1b / §6.2 — defensive: вырезать блок `experimental.clash_api`
    /// из ЛЮБОГО конфига перед стартом ядра. rc.2 собран без with_clash_api →
    /// наличие блока даёт фатальный отказ старта ("clash api is not included").
    /// Покрывает старые сохранённые конфиги и импорт (builder его уже не пишет).
    /// JSON-парсинг через org.json — надёжнее regex по вложенному объекту.
    private fun stripClashApi(json: String): String {
        return try {
            val root = org.json.JSONObject(json)
            val exp = root.optJSONObject("experimental") ?: return json
            if (!exp.has("clash_api")) return json
            exp.remove("clash_api")
            Log.d(TAG, "stripClashApi: removed experimental.clash_api (rc.2 has no with_clash_api)")
            root.toString()
        } catch (e: Exception) {
            // Не валидный JSON / что-то пошло не так — отдаём как есть, не ломаем старт.
            Log.w(TAG, "stripClashApi failed, passing through: ${e.message}")
            json
        }
    }
}
