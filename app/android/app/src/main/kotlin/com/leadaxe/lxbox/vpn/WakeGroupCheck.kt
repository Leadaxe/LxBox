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
/// Активный путь и простой группы ядро наружу не отдаёт. Косвенный признак:
/// группа активна, если её плановая проверка шла по расписанию до паузы —
/// после её последней проверки ядро ни разу не бодрствовало дольше интервала
/// (иначе тик бы пришёл). Простаивающая группа и группа вне пути перестают
/// проверяться, пока ядро бодрствует, и в проверку не попадают.

/// Журнал отрезков, когда ядро не на паузе. Время — unix-секунды (часы
/// устройства, те же, что у `lastCheckTime` ядра).
internal class CoreAwakeLog(private val maxSegments: Int = 64) {

    private class Segment(val start: Long, var end: Long = OPEN)

    private val segments = ArrayDeque<Segment>()

    /// Ядро запущено: журнал заново, ядро бодрствует.
    @Synchronized
    fun started(now: Long) {
        segments.clear()
        segments.addLast(Segment(now))
    }

    /// Ядро остановлено: журнал пуст, решений нет.
    @Synchronized
    fun stopped() = segments.clear()

    @Synchronized
    fun paused(now: Long) {
        val last = segments.lastOrNull() ?: return
        if (last.end == OPEN) last.end = maxOf(now, last.start)
    }

    @Synchronized
    fun woke(now: Long) {
        val last = segments.lastOrNull() ?: return // ядро не запущено
        if (last.end == OPEN) return
        segments.addLast(Segment(now))
        while (segments.size > maxSegments) segments.removeFirst()
    }

    /// Ядро сейчас бодрствует (и запущено).
    @Synchronized
    fun awake(): Boolean = segments.lastOrNull()?.end == OPEN

    /// После [since] был законченный отрезок бодрствования длиннее [limit]
    /// секунд. Время [since] раньше начала журнала — не знаем, отвечаем `true`.
    @Synchronized
    fun longAwakeSince(since: Long, limit: Long): Boolean {
        val first = segments.firstOrNull() ?: return true
        if (since < first.start) return true
        for (s in segments) {
            if (s.end == OPEN || s.end <= since) continue
            if (s.end - maxOf(s.start, since) > limit) return true
        }
        return false
    }

    private companion object {
        const val OPEN = -1L
    }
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

    /// Запас сверх интервала: длительность самой проверки и неточность моментов
    /// паузы. Плановая проверка, которой не было дольше интервала и запаса
    /// бодрствования, — признак простоя или группы вне пути.
    const val SLACK_SECONDS = 60L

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

    /// Группы, которым нужна проверка сейчас: fastest без удержания, проверка
    /// не идёт, уже была, с неё прошло больше интервала, и с неё ядро ни разу
    /// не бодрствовало дольше интервала и запаса.
    fun overdue(
        groups: List<WakeGroupState>,
        fastest: Set<String>,
        now: Long,
        log: CoreAwakeLog,
    ): List<String> = groups.filter { g ->
        g.tag in fastest &&
            !g.hold &&
            !g.checkRunning &&
            g.intervalSeconds > 0 &&
            g.lastCheckTime > 0 &&
            now - g.lastCheckTime > g.intervalSeconds &&
            !log.longAwakeSince(g.lastCheckTime, g.intervalSeconds + SLACK_SECONDS)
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
        val states = fastest.mapNotNull { tag -> client.group(tag)?.let(WakeGroupState::fromMap) }
        val due = overdue(states, fastest, now, log)
        for (tag in due) {
            val ok = client.urlTestGroup(tag)
            Log.d(TAG, "[wake] overdue group check requested ok=$ok")
        }
        return due
    }
}
