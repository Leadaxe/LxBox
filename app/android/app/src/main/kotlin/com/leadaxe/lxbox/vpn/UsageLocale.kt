package com.leadaxe.lxbox.vpn

import android.app.LocaleManager
import android.content.Context
import android.content.res.Resources
import android.os.Build
import androidx.annotation.RequiresApi
import java.util.Locale

/// Статистика использования — язык и регион из настроек телефона (поля
/// `sys_lang` и `region` шапки отчёта).
///
/// Берётся первая локаль СИСТЕМЫ, а не приложения: L×Box сам ставит себе язык
/// через `LocaleManager.applicationLocales` (Android 13+), и тогда
/// `Locale.getDefault()`, `LocaleList.getDefault()` и конфигурация приложения
/// отдают язык приложения. Поэтому на 33+ — `LocaleManager.systemLocales`
/// (системный список без языка приложения), ниже 33 языка приложения в системе
/// нет — `Resources.getSystem()`. SIM, сеть, часовой пояс и место не читаются.
object UsageLocale {
    private val LANG = Regex("^[a-z]{2,3}$")
    private val REGION = Regex("^([A-Z]{2}|[0-9]{3})$")

    /// Язык и регион [locale]; значение, не прошедшее проверку формата, —
    /// `null`. Script, variant и расширения не берутся.
    fun parts(locale: Locale?): Pair<String?, String?> {
        if (locale == null) return null to null
        // Подтег из toLanguageTag: там современные коды (he, id, yi), а
        // `language` на старых Android отдаёт iw, in, ji.
        val lang = locale.toLanguageTag().substringBefore('-')
            .takeIf { it != "und" && LANG.matches(it) }
        val region = locale.country.takeIf { REGION.matches(it) }
        return lang to region
    }

    /// Ключи `sysLang` и `sysRegion` ответа `getUsageDeviceFacts`; чего нет —
    /// ключа нет.
    fun facts(context: Context): Map<String, String> {
        val (lang, region) = parts(runCatching { systemLocale(context) }.getOrNull())
        val out = HashMap<String, String>()
        if (lang != null) out["sysLang"] = lang
        if (region != null) out["sysRegion"] = region
        return out
    }

    private fun systemLocale(context: Context): Locale? {
        if (Build.VERSION.SDK_INT >= 33) return systemLocale33(context)
        val list = Resources.getSystem().configuration.locales
        return if (list.isEmpty) null else list[0]
    }

    // Отдельный @RequiresApi-хелпер: на старых API класс не должен ссылаться
    // на LocaleManager (как в L10n.pushApplicationLocales).
    @RequiresApi(33)
    private fun systemLocale33(context: Context): Locale? {
        val list = context.getSystemService(LocaleManager::class.java)?.systemLocales
            ?: return null
        return if (list.isEmpty) null else list[0]
    }
}
