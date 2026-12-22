package com.leadaxe.lxbox.vpn

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import java.net.Inet6Address
import java.net.NetworkInterface

/// 802 — сети телефона для диагностики: адреса, маршруты по умолчанию, DNS.
/// Адреса здесь как есть; внешние прячет сторона Dart перед отправкой.
object NetworkFacts {
    fun read(context: Context): List<Map<String, Any>> {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        @Suppress("DEPRECATION")
        return cm.allNetworks.mapNotNull { net ->
            runCatching { describe(cm, net) }.getOrNull()
        }
    }

    private fun describe(cm: ConnectivityManager, net: Network): Map<String, Any>? {
        val lp = cm.getLinkProperties(net) ?: return null
        val caps = cm.getNetworkCapabilities(net) ?: return null
        val out = HashMap<String, Any>()
        out["name"] = lp.interfaceName.orEmpty()
        out["type"] = when {
            caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
            else -> "other"
        }
        out["default"] = net == cm.activeNetwork
        out["internet"] = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        out["validated"] = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        out["metered"] = !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            out["roaming"] = !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_ROAMING)
            lp.privateDnsServerName?.let { out["private_dns"] = it }
        }
        mtu(lp).let { if (it > 0) out["mtu"] = it }
        out["addresses"] = lp.linkAddresses.mapNotNull { a ->
            a.address.hostAddress?.let { "${it.substringBefore('%')}/${a.prefixLength}" }
        }
        // Маршрут по умолчанию по каждой семье; пустой шлюз — прямо в интерфейс.
        val routes = HashMap<String, String>()
        for (r in lp.routes) {
            if (!r.isDefaultRoute) continue
            val family = if (r.destination.address is Inet6Address) "ipv6" else "ipv4"
            val gateway = r.gateway?.takeUnless { it.isAnyLocalAddress }?.hostAddress
            routes.putIfAbsent(family, gateway?.substringBefore('%').orEmpty())
        }
        out["default_routes"] = routes
        out["dns"] = lp.dnsServers.mapNotNull { it.hostAddress?.substringBefore('%') }
        return out
    }

    private fun mtu(lp: LinkProperties): Int {
        val told = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) lp.mtu else 0
        if (told > 0) return told
        val name = lp.interfaceName ?: return 0
        return runCatching { NetworkInterface.getByName(name)?.mtu ?: 0 }.getOrDefault(0)
    }
}
