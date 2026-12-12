package com.leadaxe.lxbox.vpn

import android.content.Context
import org.json.JSONObject
import java.io.File

/// VPN остановлен, потому что ядро не поднялось (старт или перезапуск
/// отказал). Причина живёт на диске до следующего удачного старта: окно,
/// открытое позже (тапом по уведомлению об ошибке, с иконки), показывает её
/// плашкой сверху. Без записи причина доходила только до окна, живого в момент
/// остановки, — broadcast статуса никто больше не хранит.
///
/// Файл `files/last_core_stop.json` (запись — через временный файл и
/// `rename`). Пишет и читает только процесс VPN (`:bg`): окно спрашивает через
/// `BgMethods` (`getLastCoreStop` / `clearLastCoreStop`).
object LastCoreStop {
    private const val FILE = "last_core_stop.json"
    private val lock = Any()

    private fun file(ctx: Context) = File(ctx.applicationContext.filesDir, FILE)

    fun save(ctx: Context, message: String, core: String?) {
        runCatching {
            val json = JSONObject()
                .put("message", message)
                .put("core", core ?: "")
                .put("at", System.currentTimeMillis())
                .toString()
            synchronized(lock) {
                val target = file(ctx)
                val tmp = File(target.parentFile, "$FILE.tmp")
                tmp.writeText(json)
                if (!tmp.renameTo(target)) {
                    target.writeText(json)
                    tmp.delete()
                }
            }
        }
    }

    fun clear(ctx: Context) {
        runCatching { synchronized(lock) { file(ctx).let { if (it.exists()) it.delete() } } }
    }

    /// `null` — записи нет.
    fun read(ctx: Context): Map<String, Any>? = runCatching {
        val f = file(ctx)
        if (!f.exists()) return@runCatching null
        val o = JSONObject(synchronized(lock) { f.readText() })
        val message = o.optString("message")
        if (message.isEmpty()) return@runCatching null
        mapOf(
            "message" to message,
            "core" to o.optString("core"),
            "at" to o.optLong("at"),
        )
    }.getOrNull()
}
