package com.leadaxe.lxbox.vpn

import com.leadaxe.lxbox.bgupdate.mergeCoreReject
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/// Фича 478 — старт, который ядро отвергло, без страховки окна: одна починка
/// и одна новая попытка.
class StartRepairTest {

    private val refused = Exception("start or reload service: outbound[bad]: bad key")
    private var repairs = 0
    private var retries = 0

    private fun run(
        error: Throwable = refused,
        guarded: Boolean = false,
        alive: () -> Boolean = { true },
        outcome: StartRepairOutcome = StartRepairOutcome.Repaired,
        retry: () -> Unit = {},
    ): RepairedStart = runBlocking {
        repairStartOnce(
            error, guarded, alive,
            repair = { _, _ -> repairs++; outcome },
            retry = { retries++; retry() },
        )
    }

    @Test
    fun `repaired config is started once`() {
        assertSame(RepairedStart.Up, run())
        assertEquals(1, repairs)
        assertEquals(1, retries)
    }

    @Test
    fun `the core refuses the repaired config too - no second repair`() {
        val second = Exception("listen: address already in use")
        val end = run(retry = { throw second })
        assertSame(second, (end as RepairedStart.Refused).error)
        assertEquals(1, repairs)
        assertEquals(1, retries)
    }

    @Test
    fun `not repaired - no retry, the last core error wins`() {
        val same = run(outcome = StartRepairOutcome.Failed(""))
        assertSame(refused, (same as RepairedStart.Refused).error)
        val last = run(outcome = StartRepairOutcome.Failed("other"))
        assertEquals("other", (last as RepairedStart.Refused).error.message)
        assertEquals(0, retries)
    }

    @Test
    fun `the window guard and the cache lock are left alone`() {
        assertTrue(run(guarded = true) is RepairedStart.Refused)
        assertTrue(run(error = Exception("initialize cache-file: timeout")) is RepairedStart.Refused)
        assertEquals(0, repairs)
    }

    @Test
    fun `stop during the repair - the start is not repeated`() {
        assertSame(RepairedStart.NotOurs, run(alive = { repairs == 0 }))
        assertEquals(0, retries)
        assertSame(RepairedStart.Cancelled, run(outcome = StartRepairOutcome.Cancelled))
        assertEquals(0, retries)
    }

    @Test
    fun `waiting ends at stop and at the limit`() = runBlocking {
        val never = CompletableDeferred<StartRepairOutcome>()
        var polls = 0
        assertSame(StartRepairOutcome.Abandoned, StartRepairClient.await(never, { ++polls < 2 }))
        assertTrue(StartRepairClient.await(never, { true }, limitMs = 1) is StartRepairOutcome.Failed)
        val done = CompletableDeferred<StartRepairOutcome>(StartRepairOutcome.Repaired)
        assertSame(StartRepairOutcome.Repaired, StartRepairClient.await(done, { true }))
    }

    @Test
    fun `the watchdog does not repeat a start that ended in an error`() {
        // Отказ и после починки → Stopped → желание снято: будильник молчит.
        assertEquals(false, vpnDesiredAfter(VpnStatus.Stopped))
        assertEquals(null, vpnDesiredAfter(VpnStatus.Starting))
        // Починка идёт — будильник второго старта не даёт.
        assertEquals(WatchdogStep.Rearm, watchdogStep(VpnStatus.Starting) { error("not counted") })
        // Процесс гибнет в каждом старте — предел рестартов держит.
        var n = 0
        val steps = List(BootReceiver.STICKY_RESTART_LIMIT) { watchdogStep(VpnStatus.Stopped) { ++n } }
        assertEquals(WatchdogStep.GiveUp, steps.last())
        assertTrue(steps.dropLast(1).all { it == WatchdogStep.Restart })
    }

    @Test
    fun `an unseen notice keeps its servers`() {
        val old = """{"disabled":[{"tag":"a"},{"tag":"b","n":1}],"start":true}"""
        val new = """{"disabled":[{"tag":"b","n":2},{"tag":"c"}]}"""
        val got = JSONObject(mergeCoreReject(old, new)).getJSONArray("disabled")
        assertEquals(listOf("a", "b", "c"), (0 until got.length()).map { got.getJSONObject(it).getString("tag") })
        assertEquals(2, got.getJSONObject(1).getInt("n"))
        assertEquals(new, mergeCoreReject(null, new))
    }
}
