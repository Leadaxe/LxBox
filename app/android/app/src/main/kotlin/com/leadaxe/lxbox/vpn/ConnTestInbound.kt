package com.leadaxe.lxbox.vpn

import android.content.Context

/// Inbound, через который проверка соединения ядра (URL Check, проверка URL
/// ассистента) входит в роутер — как настоящий трафик этого режима.
///
/// Проверка с `appDNS` подключается к IP из ответа DNS, домен даёт только
/// sniff, а правило sniff шаблона привязано к inbound (`tun-in` в режимах vpn
/// и vpn_proxy, `mixed-in` в proxy, `wizard_template.json`). Без inbound sniff
/// не срабатывал, доменное правило проходило мимо, и проверка показывала путь
/// по `route.final` вместо пути правила (QA задачи 790).
///
/// Режим — зеркало `has_tun` из Dart ([BootReceiver.hasTun]): vpn/vpn_proxy →
/// TUN есть, proxy → нет.
internal object ConnTestInbound {
    const val TUN = "tun-in"
    const val MIXED = "mixed-in"

    fun forHasTun(hasTun: Boolean): String = if (hasTun) TUN else MIXED

    fun current(context: Context): String = forHasTun(BootReceiver.hasTun(context))
}
