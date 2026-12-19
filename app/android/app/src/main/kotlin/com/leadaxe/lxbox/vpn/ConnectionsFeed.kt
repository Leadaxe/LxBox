package com.leadaxe.lxbox.vpn

/// 605 — чей снимок соединений уходит окну. Экранный и профайлерный клиенты
/// подписаны на соединения порознь, их снимки расходятся на десятки
/// миллисекунд, а поток у окна один, и пропажу из снимка оно читает как
/// закрытие. Вперемешку одно соединение «закрывалось» и «открывалось» снова,
/// поэтому источник всегда один: профайлерный, пока он отдаёт снимки, иначе
/// экранный. Без libbox и Android — логику проверяет JVM-тест.
///
/// Снимок строится под замком: порядок выдачи совпадает с порядком построения,
/// а ненужный снимок не строится. `null` — отдавать нечего.
internal class ConnectionsFeed(private val emit: (Any) -> Unit) {
    private var profilerGen = NONE
    private var profilerLive = false

    /// Профайлерный клиент поколения [gen] подключается. До его первого снимка
    /// окну отдаёт экранный.
    @Synchronized
    fun profilerUp(gen: Int) {
        profilerGen = gen
        profilerLive = false
    }

    /// Профайлерный клиент снят: его запоздавшие снимки отбрасываются.
    @Synchronized
    fun profilerDown() {
        profilerGen = NONE
        profilerLive = false
    }

    /// Поток профайлерного клиента [gen] оборвался — отдаёт экранный, пока
    /// профайлерный не пришлёт снимок снова.
    @Synchronized
    fun profilerLost(gen: Int) {
        if (gen == profilerGen) profilerLive = false
    }

    @Synchronized
    fun fromProfiler(gen: Int, snapshot: () -> Any?) {
        if (gen != profilerGen) return
        profilerLive = true
        snapshot()?.let(emit)
    }

    @Synchronized
    fun fromScreen(snapshot: () -> Any?) {
        if (!profilerLive) snapshot()?.let(emit)
    }

    /// Повторить накопленное новому подписчику — от действующего источника.
    @Synchronized
    fun repeat(profiler: () -> Any?, screen: () -> Any?) {
        (if (profilerLive) profiler() else screen())?.let(emit)
    }

    private companion object {
        const val NONE = -1
    }
}
