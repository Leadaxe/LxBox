package com.leadaxe.lxbox.vpn

import io.nekohasekai.libbox.checkConfig

internal object TailscaleAwgBridge {
    private const val PROBE = """{"endpoints":[{"type":"tailscale","tag":"__lxbox_awg_probe","control_url":"https://headscale.invalid","awg":{"version":2,"parameters":{"s1":64}}}]}"""

    /** Parse and instantiate a synthetic endpoint without starting it or using the network. */
    fun coreCapabilities(): Map<String, Boolean> = mapOf(
        "with_tailscale_awg" to runCatching {
            BoxApplication.ensureLibbox()
            checkConfig(PROBE)
            true
        }.getOrDefault(false),
    )

    /** The published AAR can predate the optional status methods. */
    fun transport(endpoint: Any): Map<String, Any>? = runCatching {
        if (endpoint.javaClass.getMethod("getHasTransport").invoke(endpoint) != true) {
            return@runCatching null
        }
        val transport = endpoint.javaClass.getMethod("getTransport").invoke(endpoint)
            ?: return@runCatching null
        fun string(name: String): String =
            transport.javaClass.getMethod(name).invoke(transport) as? String ?: ""
        mapOf(
            "configured_mode" to string("getConfiguredMode"),
            "applied_mode" to string("getAppliedMode"),
            "applied" to (transport.javaClass.getMethod("getApplied").invoke(transport) == true),
            "last_error" to string("getLastError"),
        )
    }.getOrNull()
}
