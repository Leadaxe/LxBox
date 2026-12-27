package com.leadaxe.lxbox.vpn

enum class VpnStatus {
    Stopped,
    Starting,
    Started,
    Stopping;

    val nativeName: String get() = name

    val canToggle: Boolean get() = this == Started || this == Stopped
}

// Even calling prepare in proxy mode can displace another app's VPN.
internal inline fun <T> vpnConsent(hasTun: Boolean, prepare: () -> T?): T? =
    if (hasTun) prepare() else null
