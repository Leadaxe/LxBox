package com.leadaxe.lxbox.vpn

import android.content.Context
import android.util.Log
import org.json.JSONObject
import java.io.File

/// §223 D — следы повторного показа уведомления VPN для дампа.
///
/// Пишет `:bg` (единственный писатель) в `files/notification_trace.json`:
/// последний повторный показ (время, повод, было ли уведомление среди
/// активных перед ним, состояние канала) и счётчики по поводам. Читает `:ui`
/// при сборке дампа. Файл переживает гибель `:bg` — дамп видит следы и без
/// работающего VPN.
object NotificationTrace {
    private const val TAG = "NotificationTrace"
    private const val FILE = "notification_trace.json"

    const val REASON_SCREEN_ON = "screen_on"
    const val REASON_TICK = "tick"
    const val REASON_DELETE = ServiceNotification.REASON_DELETE

    private fun file(ctx: Context) = File(ctx.filesDir, FILE)

    /// Записать событие. [shown] — уведомление выставлено заново (на тике при
    /// выключенном канале не выставляется, но пропажа пишется).
    @Synchronized
    fun record(
        ctx: Context,
        reason: String,
        wasPresent: Boolean,
        channel: ServiceNotification.ChannelState,
        shown: Boolean,
    ) {
        runCatching {
            val f = file(ctx)
            val root = runCatching { JSONObject(f.readText()) }.getOrDefault(JSONObject())
            val event = JSONObject()
                .put("at_ms", System.currentTimeMillis())
                .put("reason", reason)
                .put("was_present", wasPresent)
                .put("shown", shown)
                .put("notifications_enabled", channel.appEnabled)
                .put("channel_importance", channel.importance)
            root.put("last", event)
            if (!wasPresent) root.put("last_missing", event)
            val counters = root.optJSONObject("counters") ?: JSONObject()
            counters.put(reason, counters.optLong(reason) + 1)
            if (!wasPresent) {
                val k = "${reason}_missing"
                counters.put(k, counters.optLong(k) + 1)
            }
            root.put("counters", counters)
            if (!root.has("since_ms")) root.put("since_ms", System.currentTimeMillis())
            val tmp = File(f.parentFile, "$FILE.tmp")
            tmp.writeText(root.toString())
            if (!tmp.renameTo(f)) f.writeText(root.toString())
        }.onFailure { Log.w(TAG, "record failed: ${it.message}") }
    }

    /// Для дампа: файл следов плюс снимок на момент чтения.
    fun snapshot(ctx: Context): Map<String, Any?> {
        val channel = ServiceNotification.channelState(ctx)
        val trace = runCatching { file(ctx).takeIf { it.exists() }?.readText() }.getOrNull()
        return mapOf(
            "now_present" to ServiceNotification.isPresent(),
            "now_notifications_enabled" to channel.appEnabled,
            "now_channel_importance" to channel.importance,
            "trace" to trace,
        )
    }
}
