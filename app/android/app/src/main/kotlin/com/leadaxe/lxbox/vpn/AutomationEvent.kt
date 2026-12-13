package com.leadaxe.lxbox.vpn

import android.content.Context
import android.content.Intent
import android.util.Log

/// §047 — исходящее событие автоматизации: broadcast
/// `com.leadaxe.lxbox.event.<action>` с extras-строками. Общая отправка двух
/// процессов: окна (`AutomationBridge`, события из Dart) и службы (`:bg`,
/// автосмена узла — `AutoSwitch`), где окна может не быть. Открыт всем
/// подписчикам — события не содержат секретов (только лейблы: теги нод,
/// группы, статус); см. §157 (permission-фильтр удалён вместе с нерабочей
/// галкой).
fun sendAutomationEvent(ctx: Context, action: String, extras: Map<String, Any?>) {
    val intent = Intent("com.leadaxe.lxbox.event.$action")
    for ((k, v) in extras) {
        when (v) {
            null -> {}
            is String -> intent.putExtra(k, v)
            is Boolean -> intent.putExtra(k, v)
            is Int -> intent.putExtra(k, v)
            is Long -> intent.putExtra(k, v)
            is Double -> intent.putExtra(k, v)
            else -> intent.putExtra(k, v.toString())
        }
    }
    // setPackage намеренно не выставляем — broadcast открыт всем
    // подписчикам (события без секретов, только лейблы).
    ctx.sendBroadcast(intent)
    // Тег лога прежний (`VpnPlugin`), чтобы фильтры logcat не поменялись.
    Log.d("VpnPlugin", "[automation] emit $action (${extras.size} extras)")
}
