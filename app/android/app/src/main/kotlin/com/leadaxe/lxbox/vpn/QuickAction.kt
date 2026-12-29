package com.leadaxe.lxbox.vpn

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build

/// Быстрое действие (плитка, ярлыки лаунчера, включение с запросом согласия на
/// VPN) — запуск окна с командой connect / disconnect / toggle.
///
/// Окно экспортировано ради рабочего стола и ссылок `lxbox://`, поэтому команду
/// оно выполняет, только если его открыло само приложение ([accepted]).
/// Ярлыки, в том числе закреплённые, лаунчер открывает через
/// `LauncherApps.startShortcut`: их интент система запускает от имени издателя
/// ярлыка, то есть L×Box.
object QuickAction {
    /// `activity-alias` на `MainActivity` в манифесте.
    const val ALIAS_CLASS = "com.leadaxe.lxbox.QuickActionActivity"

    const val EXTRA_ACTION = "action"

    const val CONNECT = "connect"
    const val DISCONNECT = "disconnect"
    const val TOGGLE = "toggle"

    /// Интент быстрого действия; флаги запуска добавляет вызывающий.
    fun intent(ctx: Context, action: String): Intent = Intent()
        .setComponent(ComponentName(ctx.packageName, ALIAS_CLASS))
        .putExtra(EXTRA_ACTION, action)

    /// Команда, которую окну выполнить, или null. Два признака своего запуска:
    ///
    ///  * окно открыли через псевдоним — [component], класс из интента (система
    ///    ставит туда имя, по которому окно нашла). Псевдоним не
    ///    экспортируется, чужому приложению он недоступен;
    ///  * интент пришёл прямо в окно, но запустил его [ownPackage] — так
    ///    устроены ярлыки, закреплённые прежними версиями. [launcher] — пакет,
    ///    который назвала система; с Android 11 она сверяет его с uid
    ///    вызывающего. Ниже Android 11 ярлыков у приложения нет, и этот
    ///    признак не принимается.
    fun accepted(
        action: String?,
        component: String?,
        launcher: String?,
        ownPackage: String,
        sdk: Int,
    ): String? = when {
        component == ALIAS_CLASS -> action
        sdk >= Build.VERSION_CODES.R && launcher == ownPackage -> action
        else -> null
    }
}
