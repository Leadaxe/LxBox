package com.leadaxe.lxbox.vpn

import android.content.Context

/// VPN остановлен, потому что ядро не поднялось (старт или перезапуск
/// отказал). Причина живёт на диске до следующего удачного старта: окно,
/// открытое позже (тапом по уведомлению об ошибке, с иконки), показывает её
/// плашкой сверху. Без записи причина доходила только до окна, живого в момент
/// остановки, — broadcast статуса никто больше не хранит.
///
/// Пишет и читает только процесс VPN (`:bg`): окно спрашивает через
/// `BgMethods` (`getLastCoreStop` / `clearLastCoreStop`), поэтому кэш
/// SharedPreferences у двух процессов не расходится.
object LastCoreStop {
    private const val PREF_NAME = "lxbox_last_core_stop"
    private const val KEY_MESSAGE = "message"
    private const val KEY_CORE = "core"
    private const val KEY_AT = "at"

    private fun prefs(ctx: Context) =
        ctx.applicationContext.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)

    fun save(ctx: Context, message: String, core: String?) {
        runCatching {
            prefs(ctx).edit()
                .putString(KEY_MESSAGE, message)
                .putString(KEY_CORE, core ?: "")
                .putLong(KEY_AT, System.currentTimeMillis())
                .apply()
        }
    }

    fun clear(ctx: Context) {
        runCatching {
            val p = prefs(ctx)
            if (p.contains(KEY_MESSAGE)) p.edit().clear().apply()
        }
    }

    /// `null` — записи нет.
    fun read(ctx: Context): Map<String, Any>? = runCatching {
        val p = prefs(ctx)
        val message = p.getString(KEY_MESSAGE, null) ?: return@runCatching null
        mapOf(
            "message" to message,
            "core" to (p.getString(KEY_CORE, "") ?: ""),
            "at" to p.getLong(KEY_AT, 0L),
        )
    }.getOrNull()
}
