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

    /// Пакет проверки «Any app» (приложение не выбрано): настоящий трафик в
    /// TUN всегда чей-то, а запрос без пакета ловит пресет Unknown traffic
    /// (`invert package_name_regex "^"` → direct) — проверка показала бы
    /// путь мимо VPN, которого у приложения нет. Имя не совпадает ни с одним
    /// установленным пакетом, поэтому правила по приложениям его не задевают:
    /// «какое-то приложение без своих правил».
    const val ANY_APP_PACKAGE = "lxbox.connection-test.any-app"

    fun packageFor(chosen: String): String = chosen.ifEmpty { ANY_APP_PACKAGE }
}
