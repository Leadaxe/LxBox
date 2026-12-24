package com.leadaxe.lxbox.vpn

import android.net.IpPrefix
import android.os.Build
import androidx.annotation.RequiresApi
import io.nekohasekai.libbox.RoutePrefix
import java.net.InetAddress

/// Ядро 1.15 (sing-ffi): у сессий и подписок ядра `close()` только отпускает
/// ссылку на Go-объект, а останавливает его метод Go — в Kotlin `goClose()`
/// ([stop]). После `close()` любой вызов бросает, поэтому порядок строго такой.
inline fun <T : AutoCloseable> T.stopAndClose(stop: T.() -> Unit) {
    try {
        stop()
    } finally {
        close()
    }
}

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
fun RoutePrefix.toIpPrefix(): IpPrefix = IpPrefix(InetAddress.getByName(address), prefix)
