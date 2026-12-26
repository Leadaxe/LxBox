package com.leadaxe.lxbox.vpn

import android.net.DnsResolver
import android.net.Network
import android.os.Build
import android.os.CancellationSignal
import androidx.annotation.RequiresApi
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/// Задача 822 — один DNS-запрос серверу сети телефона мимо туннеля: что
/// отвечает оператор или Wi-Fi. Пакет собирает и разбирает Dart
/// (`lib/services/diagnostics/dns_message.dart`). Исполняется в `:bg`: сеть
/// под туннелем знает [DefaultNetworkMonitor].
internal object SystemDnsProbe {
    private const val TYPE_A = 1
    private const val TYPE_AAAA = 28
    private const val TIMEOUT_MS = 5000L

    fun query(name: String, type: Int, message: ByteArray?): Map<String, Any?> {
        val net = PathMtuProbe.physicalNetwork()
            ?: return mapOf("error" to "no network")
        val server = serverOf(net)
        val answer = try {
            when {
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && message != null -> raw(net, message)
                type == TYPE_A || type == TYPE_AAAA ->
                    mapOf("addresses" to net.getAllByName(name).mapNotNull { it.hostAddress })
                else -> mapOf("error" to "Android 10 or newer is needed for this record type")
            }
        } catch (t: Throwable) {
            mapOf("error" to (t.message ?: t.javaClass.simpleName))
        }
        return answer + ("server" to server)
    }

    /// Частный DNS системы, иначе первый сервер сети.
    private fun serverOf(net: Network): String {
        val lp = BoxApplication.connectivity.getLinkProperties(net) ?: return ""
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            lp.privateDnsServerName?.let { return "tls://$it" }
        }
        return lp.dnsServers.firstOrNull()?.hostAddress?.substringBefore('%').orEmpty()
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun raw(net: Network, message: ByteArray): Map<String, Any?> {
        val done = CountDownLatch(1)
        val out = AtomicReference<Map<String, Any?>>(mapOf("timeout" to true))
        val signal = CancellationSignal()
        DnsResolver.getInstance().rawQuery(
            net, message, DnsResolver.FLAG_EMPTY, { it.run() }, signal,
            object : DnsResolver.Callback<ByteArray> {
                override fun onAnswer(answer: ByteArray, rcode: Int) {
                    out.set(mapOf("answer" to answer))
                    done.countDown()
                }

                override fun onError(error: DnsResolver.DnsException) {
                    out.set(mapOf("error" to (error.cause?.message ?: error.message ?: "no answer")))
                    done.countDown()
                }
            },
        )
        if (!done.await(TIMEOUT_MS, TimeUnit.MILLISECONDS)) signal.cancel()
        return out.get()
    }
}
