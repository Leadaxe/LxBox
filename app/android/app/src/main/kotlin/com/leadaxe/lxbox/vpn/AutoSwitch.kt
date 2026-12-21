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

/// Условие Tasker «Active node» (`AutomationCache`): окно пишет туда
/// показанное Направление и узел, через который оно идёт. При автосмене в
/// автогруппе этого же Направления узел — новый сервер; автогруппа другого
/// Направления кэш не трогает. Возвращает новый узел или `null` — не писать.
internal fun AutoSwitch.cachedNodeAfter(activeGroup: String?, s: AutoGroupSwitch): String? {
    val dir = s.group.removeSuffix(AutoSwitch.AUTO_SUFFIX)
    return if (activeGroup == dir) s.to else null
}

/// Снимок прошлого кадра групп одной сессии ядра и сравнение с новым.
///
/// Сессия ядра — старт туннеля, перезапуск ядра (reload; ядро шлёт пустой
/// кадр, пока служба не запущена) или новая подписка. В начале сессии выбор
/// автогруппы восстановлен ядром (кэш или первый узел), а стартовая проверка
/// меняет его по ходу раунда: срочный выбор по первому ответившему узлу, затем
/// по всем членам, когда досчитаются медленные. Это первый выбор, не автосмена.
///
/// Автогруппа становится опорной, когда ядро закончило в этой сессии раунд
/// проверки ([roundDone]: по `getGroup` время конца последнего раунда не
/// раньше начала сессии и раунд сейчас не идёт). Опорный выбор — выбор группы
/// в этот момент ([settle]). Сменой считается только смена опорной группы
/// относительно уже увиденного выбора; кадры до опоры лишь обновляют снимок.
///
/// Время — секунды Unix (`lastCheckTime` ядра).
internal class AutoSwitchWatch(startSec: Long) {
    private var last: Map<String, String> = emptyMap()
    private var sessionStartSec = startSec
    private val settled = HashSet<String>()

    /// Кадр групп: [selected] — тег группы → выбранный узел.
    @Synchronized
    fun onFrame(selected: Map<String, String>, autoTags: Set<String>, nowSec: Long): List<AutoGroupSwitch> {
        if (selected.isEmpty()) { // ядро перезапускает службу — новая сессия
            newSession(nowSec)
            return emptyList()
        }
        val out = AutoSwitch.switches(last, selected, autoTags).filter { it.group in settled }
        last = selected
        return out
    }

    /// Автогруппы из [autoTags], которые ещё не опорные.
    @Synchronized
    fun unsettled(autoTags: Set<String>): Set<String> = autoTags.filterTo(HashSet()) { it !in settled }

    /// Раунд проверки группы закончен в этой сессии: [lastCheckSec] — конец
    /// последнего раунда (0 — раундов не было), [running] — раунд идёт.
    @Synchronized
    fun roundDone(lastCheckSec: Long, running: Boolean): Boolean =
        !running && lastCheckSec > 0 && lastCheckSec >= sessionStartSec

    /// Сделать [tag] опорной с выбором [selectedNow] (из того же ответа ядра,
    /// что и [roundDone]): следующий кадр сравнивается с ним.
    @Synchronized
    fun settle(tag: String, selectedNow: String) {
        if (!settled.add(tag)) return
        if (selectedNow.isNotEmpty() && last.isNotEmpty()) last = last + (tag to selectedNow)
    }

    /// Новая сессия ядра: снимок и опорные автогруппы забыты.
    @Synchronized
    fun newSession(nowSec: Long) {
        last = emptyMap()
        settled.clear()
        sessionStartSec = nowSec
    }
}
