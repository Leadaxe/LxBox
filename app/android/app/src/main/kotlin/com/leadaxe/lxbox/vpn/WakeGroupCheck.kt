package com.leadaxe.lxbox.vpn

import android.util.Log

/// Проверка авто-групп при пробуждении ядра (задача 795, доработка 11.12).
///
/// Пока ядро на паузе (Always — экран выключен, Lazy — Doze), таймер проверки
/// urltest-группы стоит, а на wake ядро заводит его на полный интервал от
/// момента пробуждения. При частом включении экрана плановая проверка
/// откладывается снова и снова. Ядро не правим: после wake сервис сам просит
/// ядро проверить группы, у которых проверка опоздала.
///
/// Кого проверяем — только группы режима fastest (без удержания): ручная
/// проверка ядра обнуляет штрафы и переизбирает узел принудительно; в hold и
/// balancer она меняла бы их поведение.
///
/// Активный путь и простой группы ядро наружу не отдаёт. Признак — трафик:
/// группа есть в цепочке хотя бы одного соединения из снимка ядра (открытые и
/// закрытые за последние минуты). Группа без трафика (простой, вне пути) не
/// проверяется — ядро само проверит её при первом соединении после простоя.
/// Время с последней проверки здесь не годится: ручная проверка (при
/// подключении, наша при пробуждении) выглядит так же, как плановая.

/// Бодрствует ли ядро: запущено и не на паузе.
internal class CoreAwakeLog {
    @Volatile private var isStarted = false
    @Volatile private var isPaused = false

    fun started() { isStarted = true; isPaused = false }
    fun stopped() { isStarted = false; isPaused = false }
    fun paused() { if (isStarted) isPaused = true }
    fun woke() { isPaused = false }

    /// Ядро сейчас бодрствует (и запущено).
    fun awake(): Boolean = isStarted && !isPaused
}

/// Состояние проверки группы из `getGroup` (форма `serializeGroup`).
internal data class WakeGroupState(
    val tag: String,
    val intervalSeconds: Long,
    val lastCheckTime: Long,
    val checkRunning: Boolean,
    val hold: Boolean,
) {
    companion object {
        fun fromMap(m: Map<String, Any>): WakeGroupState = WakeGroupState(
            tag = m["tag"]?.toString() ?: "",
            intervalSeconds = (m["intervalSeconds"] as? Number)?.toLong() ?: 0L,
            lastCheckTime = (m["lastCheckTime"] as? Number)?.toLong() ?: 0L,
            checkRunning = m["checkRunning"] == true,
            hold = m["hold"] == true,
        )
    }
}

internal object WakeGroupCheck {
    private const val TAG = "WakeGroupCheck"

    /// Сколько ждать снимка соединений от ядра.
    const val SNAPSHOT_TIMEOUT_MS = 3_000L

    /// Через сколько после wake решать: сеть после экрана / Doze поднимается
    /// не сразу, а ручная проверка без сети провалит все узлы.
    const val DELAY_MS = 5_000L

    val log = CoreAwakeLog()

    /// Теги urltest-групп режима fastest без удержания из конфига ядра.
    fun fastestTags(configJson: String): Set<String> = runCatching {
        val out = HashSet<String>()
        val arr = org.json.JSONObject(configJson).optJSONArray("outbounds")
            ?: return@runCatching out
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            if (o.optString("type") != "urltest") continue
            val mode = o.optString("mode", "")
            if (mode.isNotEmpty() && mode != "fastest") continue
            if (o.opt("tolerance") == false) continue // удержание
            val tag = o.optString("tag", "")
            if (tag.isNotEmpty()) out.add(tag)
        }
        out
    }.getOrDefault(emptySet())

    /// Группы, которым нужна проверка сейчас: fastest без удержания, через неё
    /// идёт трафик ([traffic] — теги из цепочек соединений), проверка не идёт,
    /// уже была и с неё прошло больше интервала.
    fun overdue(
        groups: List<WakeGroupState>,
        fastest: Set<String>,
        now: Long,
        traffic: Set<String>,
    ): List<String> = groups.filter { g ->
        g.tag in fastest &&
            g.tag in traffic &&
            !g.hold &&
            !g.checkRunning &&
            g.intervalSeconds > 0 &&
            g.lastCheckTime > 0 &&
            now - g.lastCheckTime > g.intervalSeconds
    }.map { it.tag }

    /// После wake: прочитать группы и попросить ядро проверить опоздавшие.
    /// Блокирующие вызовы ядра — звать вне главного потока и вне полосы
    /// pause/wake.
    fun runAfterWake(
        client: ServiceCommandClient,
        configJson: String,
        now: Long,
    ): List<String> {
        val fastest = fastestTags(configJson)
        if (fastest.isEmpty()) return emptyList()
        // снимка нет — трафик неизвестен, не проверяем ничего
        val traffic = client.connectionChainTags(SNAPSHOT_TIMEOUT_MS) ?: return emptyList()
        val candidates = fastest.intersect(traffic)
        if (candidates.isEmpty()) return emptyList()
        val states = candidates.mapNotNull { tag -> client.group(tag)?.let(WakeGroupState::fromMap) }
        val due = overdue(states, fastest, now, traffic)
        for (tag in due) {
            val ok = client.urlTestGroup(tag)
            Log.d(TAG, "[wake] overdue group check requested ok=$ok")
        }
        return due
    }
}
