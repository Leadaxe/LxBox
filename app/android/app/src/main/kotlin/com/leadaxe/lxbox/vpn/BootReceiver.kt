package com.leadaxe.lxbox.vpn

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

class BootReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "BootReceiver"
        private const val PREF_NAME = "boxvpn_boot"
        private const val KEY_AUTO_START = "auto_start_vpn"
        private const val KEY_KEEP_ON_EXIT = "keep_vpn_on_exit"
        private const val KEY_BACKGROUND_MODE = "background_mode"
        /// §043: forwarding sing-box логов в Flutter EventChannel (см.
        /// `BoxApplication.initialize` где `SetupOptions.debug = ...`
        /// читается из этой prefs). Default false — opt-in для диагностики.
        /// Изменение применяется только после restart Service'а
        /// (Libbox.setup вызывается один раз).
        private const val KEY_CORE_LOGS = "core_logs_enabled"
        // §345 — live-переключаемый verbose (снятие TRACE/DEBUG-фильтра)
        private const val KEY_CORE_LOGS_VERBOSE = "core_logs_verbose"

        /// §049 F15 fix: разрешать app'ам обходить tun (Android `Builder.allowBypass()`).
        /// Default false — без bypass'а весь трафик уходит в tun (наша цель —
        /// strict tunnel). С bypass = true — app может явно через
        /// `ConnectivityManager.bindProcessToNetwork(network)` обойти VPN.
        /// Для большинства юзеров не нужно; opt-in для разработчиков.
        private const val KEY_ALLOW_BYPASS = "allow_bypass"

        /// §124 — root-only tproxy через nftables/iptables (`auto_redirect` в
        /// sing-tun). Работает ТОЛЬКО на рутированном Android (`redirect_linux.go`
        /// требует `su` + `/system/bin/iptables`); на не-root ядро вернёт ошибку.
        /// Default false. Проброс заведён (helper `BoxService.buildOverrideOptions`
        /// читает getter), UI-тоггла пока НЕТ — выставить можно через prefs/adb;
        /// полноценный UI + `auto_route` — отдельная таска.
        private const val KEY_AUTO_REDIRECT = "auto_redirect"

        /// §192 — есть ли TUN-inbound в текущем конфиге (производное от §119
        /// vpn_mode: vpn/vpn_proxy → true, proxy → false). Зеркало из Dart
        /// (§189 native_prefs). Гейтит `VpnService.prepare()`: в proxy-режиме
        /// (port-only, без TUN) prepare НЕ нужен и его вызов ЗРЯ забирает
        /// системный VPN-слот → отзывает чужой активный VPN (onRevoke).
        /// Default TRUE — безопасно: если ключа ещё нет (старый юзер / до
        /// первого sync), ведём себя как раньше (prepare вызывается, vpn-режим
        /// не ломается). proxy-фикс активируется только при явном has_tun=false.
        private const val KEY_HAS_TUN = "has_tun"

        /// §271/§705 — memory limit ядра (SetupOptions.oomMemoryLimit). Wire-значения:
        /// "auto" (без порога, oom-killer в Available-режиме), legacy "off" (то же,
        /// принимается на чтении), либо число мегабайт строкой ("200"/"384"/"512"/"768")
        /// — порог по RSS всего процесса. Default "auto".
        /// Разрешение в байты — BoxApplication.resolveMemoryLimitBytes.
        private const val KEY_MEMORY_LIMIT = "memory_limit"

        const val MEMORY_LIMIT_AUTO = "auto"
        const val MEMORY_LIMIT_OFF = "off"

        /// §279 — язык приложения ("system" | "en" | "ru"). Derived cache от
        /// var `app_language` в lxbox_settings.json (истина — Dart-сторадж,
        /// спека 279 §6.5): пишется MethodChannel-handler'ом setAppLanguage и
        /// пере-пушится bootstrapAndSyncNativePrefs на каждом старте. Читается
        /// L10n.ctx в момент рендера нативных поверхностей (без Flutter).
        private const val KEY_APP_LANGUAGE = "app_language"

        /// §707 итер. 9 (контракт 1.1.159) — производные множества итоговых
        /// тегов узлов, у которых функция Taildrop ВЫКЛЮЧЕНА
        /// (`disable_taildrop_commands` / `disable_taildrop_autosave` записи
        /// узла). Тега нет в множестве — включено. Зеркало из Dart (§189),
        /// заменяется целиком каналом setTaildropTags.
        private const val KEY_TAILDROP_COMMANDS_OFF_TAGS = "taildrop_commands_off_tags"
        private const val KEY_TAILDROP_AUTOSAVE_OFF_TAGS = "taildrop_autosave_off_tags"

        /// §707 итер. 9 — кнопки уведомления VPN (native_prefs), дефолт true.
        private const val KEY_NOTIFICATION_STOP = "notification_stop"
        private const val KEY_NOTIFICATION_RESTART = "notification_restart"
        private const val KEY_NOTIFICATION_SEND = "notification_send"
        // §721 — тумблер «AI assistant control» (var appfunctions_enabled).
        private const val KEY_APPFUNCTIONS_ENABLED = "appfunctions_enabled"
        /// Автосмена узла ([AutoSwitch]) — теги автогрупп Направлений
        /// (`<тег>-auto`, производное от Направлений, как теги Taildrop) и
        /// зеркало var `automation_emit_state` (события State наружу).
        /// Пишет окно вызовом `:bg`, читает служба.
        private const val KEY_DIRECTION_AUTO_TAGS = "direction_auto_tags"
        private const val KEY_AUTOMATION_EMIT_STATE = "automation_emit_state"

        /// §428 — окно предохранителя от шторма `START_STICKY`-рестартов.
        /// Счётчик, начало окна и «туннель желателен» — в [NativeCache].
        const val STICKY_RESTART_WINDOW_MS = 5 * 60 * 1000L
        const val STICKY_RESTART_LIMIT = 3

        /// Три режима фоновой работы tunnel'а. По умолчанию "never" — максимум
        /// стабильности, минимум экономии батареи. VPN-пользователи обычно
        /// выбирают надёжность (пуши, длинные TCP-сокеты), поэтому default
        /// именно такой.
        /// - "never": pause/wake не вызывается никогда, tunnel всегда активен
        /// - "lazy": pause при deep Doze (текущее поведение sing-box-android)
        /// - "always": pause при screen off (максимум экономии)
        const val BG_MODE_NEVER = "never"
        const val BG_MODE_LAZY = "lazy"
        const val BG_MODE_ALWAYS = "always"

        /// §279 — см. KEY_APP_LANGUAGE. Писать только через L10n.applySetting
        /// (pref + LocaleManager + relabel поверхностей одним путём).
        fun setAppLanguage(context: Context, value: String) {
            prefs(context)
                .edit().putString(KEY_APP_LANGUAGE, value).apply()
        }

        fun getAppLanguage(context: Context): String {
            return prefs(context)
                .getString(KEY_APP_LANGUAGE, "system") ?: "system"
        }

        /// Зеркало `boxvpn_boot` — единственное место открытия файла (§740):
        /// им пользуются все геттеры/сеттеры здесь и NativeCache (одноразовая
        /// чистка ключей состояния, переехавших в кэш).
        internal fun prefs(context: Context) =
            context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)

        /// §747 — дождаться записи на диск всего, что уже применено через
        /// `apply()` в трёх файлах настроек: пустой `commit()` встаёт в ту же
        /// очередь записи и возвращается после неё. Зовёт `:bg` перед
        /// самозавершением (завершение процесса фоновую запись не ждёт).
        fun flushPrefs(context: Context) {
            runCatching { prefs(context).edit().commit() }
            runCatching { NativeCache.flush(context) }
            runCatching { AutomationCache.prefs(context).edit().commit() }
        }

        /// §279 — последнее значение, которое МЫ запушили в LocaleManager (33+):
        /// "" = пустой список (system), "en"/"ru" — явный выбор; null = ещё не
        /// пушили. Нужен трёхстороннему reconciliation на Dart-старте (спека 279
        /// §6.4). Хранится в [NativeCache].
        fun setLastPushedLocale(context: Context, value: String) {
            NativeCache.setLastPushedLocale(context, value)
        }

        fun getLastPushedLocale(context: Context): String? = NativeCache.lastPushedLocale(context)

        /// §279 — updateShortcuts отработал под rate-limit (locale-change в
        /// background) → гарантированный retry из MainActivity.onResume.
        /// Хранится в [NativeCache].
        fun setShortcutRelabelPending(context: Context, pending: Boolean) {
            NativeCache.setShortcutRelabelPending(context, pending)
        }

        /// §428 — зафиксировать sticky-рестарт; возвращает номер рестарта в
        /// текущем окне (1 = первый). Окно старше STICKY_RESTART_WINDOW_MS
        /// открывается заново. Сбрасывается успешным `Started`.
        fun noteStickyRestart(context: Context, now: Long = System.currentTimeMillis()): Int {
            val windowStart = NativeCache.stickyRestartWindowStart(context)
            val inWindow = windowStart > 0L && now - windowStart < STICKY_RESTART_WINDOW_MS
            val count = if (inWindow) NativeCache.stickyRestartCount(context) + 1 else 1
            NativeCache.setStickyRestarts(context, count, if (inWindow) windowStart else now)
            return count
        }

        /// §428 — «туннель желателен»: true с момента Started до явного
        /// setStatus(Stopped). Читает VpnWatchdogReceiver в свежем процессе.
        fun setVpnDesired(context: Context, desired: Boolean) {
            NativeCache.setVpnDesired(context, desired)
        }

        fun isVpnDesired(context: Context): Boolean = NativeCache.isVpnDesired(context)

        fun resetStickyRestarts(context: Context) {
            NativeCache.resetStickyRestarts(context)
        }

        fun isShortcutRelabelPending(context: Context): Boolean =
            NativeCache.isShortcutRelabelPending(context)

        /// §707 итер. 9 — заменить оба множества выключенных целиком.
        /// Возвращает `true`, если из autosave_off ушёл хоть один тег (у узла
        /// автосохранение включили) — вызывающий досохраняет входящие.
        fun setTaildropTags(
            context: Context,
            commandsOff: Collection<String>,
            autosaveOff: Collection<String>,
        ): Boolean {
            val before = taildropAutosaveOffTags(context)
            val newAutosaveOff = autosaveOff.toSet()
            prefs(context).edit()
                .putStringSet(KEY_TAILDROP_COMMANDS_OFF_TAGS, commandsOff.toSet())
                .putStringSet(KEY_TAILDROP_AUTOSAVE_OFF_TAGS, newAutosaveOff)
                .apply()
            return !newAutosaveOff.containsAll(before)
        }

        /// Копия: множество из getStringSet менять нельзя.
        fun taildropCommandsOffTags(context: Context): Set<String> =
            prefs(context)
                .getStringSet(KEY_TAILDROP_COMMANDS_OFF_TAGS, null)?.toSet() ?: emptySet()

        fun taildropAutosaveOffTags(context: Context): Set<String> =
            prefs(context)
                .getStringSet(KEY_TAILDROP_AUTOSAVE_OFF_TAGS, null)?.toSet() ?: emptySet()

        fun setDirectionAutoTags(context: Context, tags: Collection<String>) {
            prefs(context).edit().putStringSet(KEY_DIRECTION_AUTO_TAGS, tags.toSet()).apply()
        }

        /// Копия; `null` — окно тегов ещё не присылало.
        fun directionAutoTags(context: Context): Set<String>? =
            prefs(context).getStringSet(KEY_DIRECTION_AUTO_TAGS, null)?.toSet()

        fun setAutomationEmitState(context: Context, enabled: Boolean) {
            prefs(context).edit().putBoolean(KEY_AUTOMATION_EMIT_STATE, enabled).apply()
        }

        /// Default false — как гейт в окне (события выключены, пока их не включили).
        /// Копии ещё нет (обновление, VPN поднят плиткой или при загрузке, окно
        /// не открывали) — один раз прочитать var из файла настроек окна (только
        /// чтение, пишет его только окно) и запомнить копию до пуша окна.
        fun isAutomationEmitState(context: Context): Boolean {
            val p = prefs(context)
            if (p.contains(KEY_AUTOMATION_EMIT_STATE)) return p.getBoolean(KEY_AUTOMATION_EMIT_STATE, false)
            val read = runCatching {
                val f = java.io.File(context.applicationInfo.dataDir, SETTINGS_FILE)
                if (f.isFile) AutoSwitch.emitStateFromSettings(f.readText()) else null
            }.getOrNull()
            if (read != null) p.edit().putBoolean(KEY_AUTOMATION_EMIT_STATE, read).apply()
            return read ?: false
        }

        /// Файл настроек окна: `getApplicationDocumentsDirectory()` Flutter на
        /// Android — `<dataDir>/app_flutter`.
        private const val SETTINGS_FILE = "app_flutter/lxbox_settings.json"

        /// §721 — зеркало var `appfunctions_enabled` (тумблер «AI assistant
        /// control»). Default false: пока Dart не включил, функции отказывают.
        fun setAppFunctionsEnabled(context: Context, enabled: Boolean) {
            prefs(context)
                .edit().putBoolean(KEY_APPFUNCTIONS_ENABLED, enabled).apply()
        }

        fun isAppFunctionsEnabled(context: Context): Boolean {
            return prefs(context)
                .getBoolean(KEY_APPFUNCTIONS_ENABLED, false)
        }

        /// §707 итер. 9 — кнопки уведомления VPN, зеркало native_prefs.
        /// Default true. После записи уведомление обновляет вызывающий.
        fun setNotificationStop(context: Context, enabled: Boolean) {
            prefs(context)
                .edit().putBoolean(KEY_NOTIFICATION_STOP, enabled).apply()
        }

        fun isNotificationStop(context: Context): Boolean {
            return prefs(context)
                .getBoolean(KEY_NOTIFICATION_STOP, true)
        }

        fun setNotificationRestart(context: Context, enabled: Boolean) {
            prefs(context)
                .edit().putBoolean(KEY_NOTIFICATION_RESTART, enabled).apply()
        }

        fun isNotificationRestart(context: Context): Boolean {
            return prefs(context)
                .getBoolean(KEY_NOTIFICATION_RESTART, true)
        }

        fun setNotificationSend(context: Context, enabled: Boolean) {
            prefs(context)
                .edit().putBoolean(KEY_NOTIFICATION_SEND, enabled).apply()
        }

        fun isNotificationSend(context: Context): Boolean {
            return prefs(context)
                .getBoolean(KEY_NOTIFICATION_SEND, true)
        }

        fun setMemoryLimit(context: Context, value: String) {
            prefs(context)
                .edit().putString(KEY_MEMORY_LIMIT, value).apply()
        }

        fun getMemoryLimit(context: Context): String {
            return prefs(context)
                .getString(KEY_MEMORY_LIMIT, MEMORY_LIMIT_AUTO) ?: MEMORY_LIMIT_AUTO
        }

        fun setBackgroundMode(context: Context, mode: String) {
            prefs(context)
                .edit().putString(KEY_BACKGROUND_MODE, mode).apply()
        }

        fun getBackgroundMode(context: Context): String {
            return prefs(context)
                .getString(KEY_BACKGROUND_MODE, BG_MODE_NEVER) ?: BG_MODE_NEVER
        }

        fun setEnabled(context: Context, enabled: Boolean) {
            prefs(context)
                .edit().putBoolean(KEY_AUTO_START, enabled).apply()
        }

        fun isEnabled(context: Context): Boolean {
            return prefs(context)
                .getBoolean(KEY_AUTO_START, false)
        }

        fun setKeepOnExit(context: Context, enabled: Boolean) {
            prefs(context)
                .edit().putBoolean(KEY_KEEP_ON_EXIT, enabled).apply()
        }

        fun isKeepOnExit(context: Context): Boolean {
            // §188 — дефолт ON (было false). keep-alive ожидаем пользователями
            // (VPN живёт при закрытии). Затрагивает существующих без явного ключа.
            return prefs(context)
                .getBoolean(KEY_KEEP_ON_EXIT, true)
        }

        /// §043: forwarding sing-box логов в наш PlatformInterface.writeDebugMessage
        /// callback. Read by `BoxApplication.initialize` для `SetupOptions.debug`.
        /// Default false — opt-in для диагностики (сотни строк/мин на busy traffic).
        fun setCoreLogsEnabled(context: Context, enabled: Boolean) {
            prefs(context)
                .edit().putBoolean(KEY_CORE_LOGS, enabled).apply()
        }

        fun isCoreLogsEnabled(context: Context): Boolean {
            return prefs(context)
                .getBoolean(KEY_CORE_LOGS, false)
        }

        /// §345: verbose-режим core-логов — снимает TRACE/DEBUG-фильтр в
        /// `BoxService.writeDebugMessage`. Применяется на лету (volatile в
        /// BoxService), здесь — только persist для переживания рестарта.
        fun setCoreLogsVerbose(context: Context, enabled: Boolean) {
            prefs(context)
                .edit().putBoolean(KEY_CORE_LOGS_VERBOSE, enabled).apply()
        }

        fun isCoreLogsVerbose(context: Context): Boolean {
            return prefs(context)
                .getBoolean(KEY_CORE_LOGS_VERBOSE, false)
        }

        /// §049 F15 fix: opt-in toggle для VPN bypass. Reference (`Settings.allowBypass`).
        /// Default false — strict tunnel.
        fun setAllowBypass(context: Context, enabled: Boolean) {
            prefs(context)
                .edit().putBoolean(KEY_ALLOW_BYPASS, enabled).apply()
        }

        fun isAllowBypass(context: Context): Boolean {
            return prefs(context)
                .getBoolean(KEY_ALLOW_BYPASS, false)
        }

        /// §124 — см. KEY_AUTO_REDIRECT. Default false (strict / не-root безопасно).
        fun setAutoRedirect(context: Context, enabled: Boolean) {
            prefs(context)
                .edit().putBoolean(KEY_AUTO_REDIRECT, enabled).apply()
        }

        fun isAutoRedirect(context: Context): Boolean {
            return prefs(context)
                .getBoolean(KEY_AUTO_REDIRECT, false)
        }

        /// §192 — зеркало has_tun из Dart (§189). Default true (см. KEY_HAS_TUN).
        fun setHasTun(context: Context, enabled: Boolean) {
            prefs(context)
                .edit().putBoolean(KEY_HAS_TUN, enabled).apply()
        }

        fun hasTun(context: Context): Boolean {
            return prefs(context)
                .getBoolean(KEY_HAS_TUN, true)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        if (!isEnabled(context)) return

        Log.d(TAG, "Boot completed — auto-starting VPN")
        BoxApplication.initialize(context)
        BoxVpnService.start(context)
    }
}
