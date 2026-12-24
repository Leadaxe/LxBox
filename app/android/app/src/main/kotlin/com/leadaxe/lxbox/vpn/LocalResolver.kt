package com.leadaxe.lxbox.vpn

import android.net.DnsResolver
import android.os.Build
import android.os.CancellationSignal
import android.system.ErrnoException
import androidx.annotation.RequiresApi
import io.nekohasekai.libbox.LocalDNSExchangeResult
import io.nekohasekai.libbox.LocalDNSLookupResult
import io.nekohasekai.libbox.LocalDNSTransport
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.net.InetAddress
import java.net.UnknownHostException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/// §049 F26 fix: полноценный LocalResolver, портированный 1:1 из reference
/// (`bg/LocalResolver.kt` 1.13.11).
///
/// Старый impl использовал `InetAddress.getAllByName(domain)` — это идёт через
/// system resolver, который при `tun.auto_route = true` мог рекурсивно
/// пройти ЧЕРЕЗ tun → sing-box → LocalResolver → loop. На SDK ≥ Q (Android 10+)
/// `DnsResolver.getInstance().query(defaultNetwork, ...)` использует **underlying
/// network** (не tun) — DNS-запрос гарантированно идёт мимо нашего tun, без
/// recursion-риска.
///
/// `raw()` теперь true на API ≥ Q — sing-box может отдавать raw DNS-байты
/// для transport'ов которые требуют точный байтовый ответ (DoH wire-format,
/// etc). Старый impl всегда возвращал errorCode(1) на raw exchange.
object LocalResolver : LocalDNSTransport {
    private const val RCODE_NXDOMAIN = 3

    /// §151 F3 — DNS RCODE SERVFAIL (RFC 1035 §4.1.1). Отдаём ядру при
    /// отсутствии underlying-сети (`defaultNetwork == null`) вместо throw.
    private const val RCODE_SERVFAIL = 2

    override fun raw(): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q

    // Ядро 1.15 (sing-ffi): запрос — suspend-функция, ответ и коды уходят
    // результатом, а отмена контекста ядром отменяет корутину.

    private fun exchangeCode(rcode: Int = 0, errno: Int = 0) =
        LocalDNSExchangeResult(message = ByteArray(0), rcode = rcode, errno = errno)

    private fun lookupCode(rcode: Int = 0, errno: Int = 0) =
        LocalDNSLookupResult(addresses = emptyList(), rcode = rcode, errno = errno)

    @RequiresApi(Build.VERSION_CODES.Q)
    override suspend fun exchange(message: ByteArray): LocalDNSExchangeResult {
        // §151 F3 — `defaultNetwork` штатно null в окне смены/потери сети, а
        // exchange() зовётся на каждый DNS-запрос. Отдаём ядру корректный
        // SERVFAIL, а не исключение: оно дало бы шумную ошибку на каждый резолв.
        val defaultNetwork = DefaultNetworkMonitor.defaultNetwork
            ?: return exchangeCode(rcode = RCODE_SERVFAIL)
        return suspendCancellableCoroutine { continuation ->
            val signal = CancellationSignal()
            continuation.invokeOnCancellation { signal.cancel() }
            val callback = object : DnsResolver.Callback<ByteArray> {
                override fun onAnswer(answer: ByteArray, rcode: Int) {
                    continuation.resume(
                        if (rcode == 0) {
                            LocalDNSExchangeResult(message = answer, rcode = 0, errno = 0)
                        } else {
                            exchangeCode(rcode = rcode)
                        },
                    )
                }

                override fun onError(error: DnsResolver.DnsException) {
                    val cause = error.cause
                    if (cause is ErrnoException) {
                        continuation.resume(exchangeCode(errno = cause.errno))
                    } else {
                        continuation.resumeWithException(error)
                    }
                }
            }
            DnsResolver.getInstance().rawQuery(
                defaultNetwork,
                message,
                DnsResolver.FLAG_NO_RETRY,
                Dispatchers.IO.asExecutor(),
                signal,
                callback,
            )
        }
    }

    override suspend fun lookup(network: String, domain: String): LocalDNSLookupResult {
        // §151 F3 — см. exchange(): null defaultNetwork → SERVFAIL ядру, не throw.
        val defaultNetwork = DefaultNetworkMonitor.defaultNetwork
            ?: return lookupCode(rcode = RCODE_SERVFAIL)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            // Pre-Q fallback: defaultNetwork.getAllByName() binds к underlying
            // network тоже (Network class это умеет с API 21+).
            return withContext(Dispatchers.IO) {
                try {
                    lookupAnswer(defaultNetwork.getAllByName(domain).asList())
                } catch (_: UnknownHostException) {
                    lookupCode(rcode = RCODE_NXDOMAIN)
                }
            }
        }
        return suspendCancellableCoroutine { continuation ->
            val signal = CancellationSignal()
            continuation.invokeOnCancellation { signal.cancel() }
            val callback = object : DnsResolver.Callback<Collection<InetAddress>> {
                override fun onAnswer(answer: Collection<InetAddress>, rcode: Int) {
                    continuation.resume(
                        if (rcode == 0) lookupAnswer(answer) else lookupCode(rcode = rcode),
                    )
                }

                override fun onError(error: DnsResolver.DnsException) {
                    val cause = error.cause
                    if (cause is ErrnoException) {
                        continuation.resume(lookupCode(errno = cause.errno))
                    } else {
                        continuation.resumeWithException(error)
                    }
                }
            }
            val type = when {
                network.endsWith("4") -> DnsResolver.TYPE_A
                network.endsWith("6") -> DnsResolver.TYPE_AAAA
                else -> null
            }
            if (type != null) {
                DnsResolver.getInstance().query(
                    defaultNetwork,
                    domain,
                    type,
                    DnsResolver.FLAG_NO_RETRY,
                    Dispatchers.IO.asExecutor(),
                    signal,
                    callback,
                )
            } else {
                DnsResolver.getInstance().query(
                    defaultNetwork,
                    domain,
                    DnsResolver.FLAG_NO_RETRY,
                    Dispatchers.IO.asExecutor(),
                    signal,
                    callback,
                )
            }
        }
    }

    /// Платформа может прислать null внутри списка, хотя тип этого не говорит.
    private fun lookupAnswer(answer: Collection<InetAddress?>) =
        LocalDNSLookupResult(
            addresses = answer.mapNotNull { it?.hostAddress },
            rcode = 0,
            errno = 0,
        )
}
