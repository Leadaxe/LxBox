package com.leadaxe.lxbox.vpn

/// Предупреждение о сбое, который повторяется на каждом соединении: первый
/// раз сразу, дальше не чаще раза в [periodMs] и с числом промолчанных.
internal class RareWarning(
    private val periodMs: Long = 60_000,
    private val nowMs: () -> Long,
    private val write: (String) -> Unit,
) {
    private var lastMs: Long? = null
    private var skipped = 0

    fun report(text: () -> String) {
        val line = synchronized(this) {
            val now = nowMs()
            val last = lastMs
            if (last != null && now - last < periodMs) {
                skipped++
                return
            }
            val more = skipped
            lastMs = now
            skipped = 0
            if (more == 0) text() else "${text()} ($more more since the last warning)"
        }
        write(line)
    }
}
