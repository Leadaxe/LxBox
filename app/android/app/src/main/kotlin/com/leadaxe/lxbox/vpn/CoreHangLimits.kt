package com.leadaxe.lxbox.vpn

import android.content.Context
import org.json.JSONObject
import java.io.File

/// Сроки, за которые ядро должно подняться на старте и на перезапуске
/// (`startOrReloadService`), считая в процессе VPN. Зависший вызов ничем
/// больше не ограничен: на перезапуске статус всё время `Started`, а порог
/// `connecting` окна живёт в окне, которого при старте с плитки, автозапуске
/// и фоновом обновлении может не быть.
///
/// База — та же формула, что у порога `connecting` окна
/// (`HomeController._effectiveConnectingTimeout`): `max(15 с, 0,1 с × узлы) +
/// 10 с × endpoint'ы`, не выше 4 мин. Узлы — все `outbounds` и `endpoints` с
/// тегом, endpoint'ы — все `endpoints`, как в окне.
object CoreHangLimits {
    const val BASE_MS = 15_000L
    const val PER_NODE_MS = 100L
    const val PER_ENDPOINT_MS = 10_000L
    const val CAP_MS = 240_000L

    /// Перезапуск сначала закрывает прежний экземпляр: при многих WG это
    /// 10–17 с, потолок закрытия в обычной остановке — 20 с.
    const val RELOAD_CLOSE_MS = 20_000L

    /// Старт: при открытом окне первым срабатывает его порог (он же без
    /// надбавки), срок службы — для старта без окна.
    const val START_MARGIN_MS = 10_000L

    /// Debug API (`set-core-hang-limit`): точный срок для обоих случаев.
    /// Файл, а не память: процесс VPN без туннеля и окна завершается за
    /// секунды, а проверке нужен старт с плитки при закрытом окне.
    private const val OVERRIDE_FILE = "core_hang_limit_ms"

    /// Подмена срока, `null` — по формуле.
    fun overrideMs(ctx: Context): Long? = runCatching {
        File(ctx.filesDir, OVERRIDE_FILE).takeIf { it.exists() }
            ?.readText()?.trim()?.toLongOrNull()?.takeIf { it > 0 }
    }.getOrNull()

    /// [ms] > 0 — подмена, иначе снять. Возвращает действующее значение (0 — формула).
    fun setOverride(ctx: Context, ms: Long): Long {
        val f = File(ctx.filesDir, OVERRIDE_FILE)
        if (ms > 0) f.writeText(ms.toString()) else f.delete()
        return overrideMs(ctx) ?: 0L
    }

    fun baseMs(nodes: Int, endpoints: Int): Long {
        val byNodes = maxOf(BASE_MS, PER_NODE_MS * nodes)
        return minOf(byNodes + PER_ENDPOINT_MS * endpoints, CAP_MS)
    }

    fun reloadMs(nodes: Int, endpoints: Int, overrideMs: Long? = null): Long =
        overrideMs ?: (baseMs(nodes, endpoints) + RELOAD_CLOSE_MS)

    fun startMs(nodes: Int, endpoints: Int, overrideMs: Long? = null): Long =
        overrideMs ?: (baseMs(nodes, endpoints) + START_MARGIN_MS)

    /// (узлы, endpoint'ы) конфига. Не разобрался — (0, 0): срок по базе.
    fun count(configJson: String): Pair<Int, Int> = runCatching {
        val root = JSONObject(configJson)
        fun tagged(key: String): Int {
            val arr = root.optJSONArray(key) ?: return 0
            return (0 until arr.length()).count { i ->
                arr.optJSONObject(i)?.opt("tag") is String
            }
        }
        val endpoints = tagged("endpoints")
        Pair(tagged("outbounds") + endpoints, endpoints)
    }.getOrDefault(Pair(0, 0))

    /// Секунды для текста причины, с округлением вверх.
    fun seconds(ms: Long): Long = (ms + 999) / 1000
}
