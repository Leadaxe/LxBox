package com.leadaxe.lxbox.vpn

/// Автосмена узла в автогруппе Направления — источник события автоматизации
/// `ACTIVE_NODE_CHANGED` с `reason=urltest` и счётчика переключений Auto (952)
/// статистики. Сравнивает снимки групп ядра в `:bg`: событие и счётчик
/// работают и без окна (закрыто, свёрнуто, экран погашен). Окно смену больше
/// не ловит — источник один.
///
/// Подписку на группы держит [ServiceCommandClient], пока VPN запущен и в
/// конфиге есть автогруппа Направления. Ядро шлёт кадр групп только после
/// проверки группы (и при смене состояния службы), без таймера: пока ядро
/// ничего не проверяет, процесс не будится.

/// Смена выбранного узла у автогруппы [group]: [from] → [to].
data class AutoGroupSwitch(val group: String, val from: String, val to: String)

internal object AutoSwitch {
    const val AUTO_SUFFIX = "-auto"

    /// Смены выбранного узла у автогрупп Направлений ([autoTags]) между двумя
    /// снимками «тег группы → выбранный узел». Считается только автогруппа, на
    /// которую указывает её Направление в обоих снимках (выбран Auto): при
    /// узле, выбранном руками, автогруппа переключается вхолостую, трафик её
    /// не видит. Пустой выбор (группа ещё не проверена) не в счёт.
    fun switches(
        before: Map<String, String>,
        after: Map<String, String>,
        autoTags: Set<String>,
    ): List<AutoGroupSwitch> {
        val out = ArrayList<AutoGroupSwitch>()
        for (tag in autoTags) {
            if (!tag.endsWith(AUTO_SUFFIX)) continue
            val dir = tag.substring(0, tag.length - AUTO_SUFFIX.length)
            if (before[dir] != tag || after[dir] != tag) continue
            val was = before[tag] ?: continue
            val now = after[tag] ?: continue
            if (was.isEmpty() || now.isEmpty()) continue
            if (was != now) out.add(AutoGroupSwitch(tag, was, now))
        }
        return out
    }

    /// Автогруппы Направлений, которые есть в конфиге [configJson]: urltest
    /// `<тег>-auto` при селекторе `<тег>`. [directionAutoTags] — теги
    /// Направлений из окна (`null` — окно их ещё не присылало: тогда все пары
    /// «селектор + его urltest-двойник» конфига). Пусто — следить не за чем.
    fun watchedTags(configJson: String, directionAutoTags: Set<String>?): Set<String> = runCatching {
        val arr = org.json.JSONObject(configJson).optJSONArray("outbounds")
            ?: return@runCatching emptySet<String>()
        val selectors = HashSet<String>()
        val urltests = HashSet<String>()
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val tag = o.optString("tag", "")
            if (tag.isEmpty()) continue
            when (o.optString("type")) {
                "selector" -> selectors.add(tag)
                "urltest" -> urltests.add(tag)
            }
        }
        urltests.filter { t ->
            t.endsWith(AUTO_SUFFIX) &&
                t.removeSuffix(AUTO_SUFFIX) in selectors &&
                (directionAutoTags == null || t in directionAutoTags)
        }.toSet()
    }.getOrDefault(emptySet())
}

/// Гейт событий State из текста файла настроек окна (`lxbox_settings.json`,
/// `vars.automation_emit_state` = `"true"`/`"false"`): переменной нет —
/// `false` (умолчание окна); текст не разобран — `null`.
internal fun AutoSwitch.emitStateFromSettings(json: String): Boolean? = runCatching {
    val vars = org.json.JSONObject(json).optJSONObject("vars")
    vars?.opt("automation_emit_state")?.toString() == "true"
}.getOrNull()

/// Условие Tasker «Active node» (`AutomationCache`): окно пишет туда
/// показанное Направление и узел, через который оно идёт. При автосмене в
/// автогруппе этого же Направления узел — новый сервер; автогруппа другого
/// Направления кэш не трогает. Возвращает новый узел или `null` — не писать.
internal fun AutoSwitch.cachedNodeAfter(activeGroup: String?, s: AutoGroupSwitch): String? {
    val dir = s.group.removeSuffix(AutoSwitch.AUTO_SUFFIX)
    return if (activeGroup == dir) s.to else null
}

/// Снимок прошлого кадра групп одного туннеля и сравнение с новым. Кадр
/// заменяет снимок целиком (пустой кадр — ядро перезапускает службу — тоже):
/// смена через перезапуск автосменой не считается. [reset] — туннель
/// остановлен.
internal class AutoSwitchWatch {
    private var last: Map<String, String> = emptyMap()

    @Synchronized
    fun onFrame(selected: Map<String, String>, autoTags: Set<String>): List<AutoGroupSwitch> {
        val out = AutoSwitch.switches(last, selected, autoTags)
        last = selected
        return out
    }

    @Synchronized
    fun reset() {
        last = emptyMap()
    }
}
