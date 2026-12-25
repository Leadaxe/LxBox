package com.leadaxe.lxbox.bgupdate

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.leadaxe.lxbox.MainActivity
import com.leadaxe.lxbox.vpn.BgClient
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter-движок без окна с точкой входа `backgroundUpdateMain`: проход
 * обновления по будильнику ([BackgroundUpdateJobService]) и починка старта VPN
 * ([StartRepair]). Процесс `:ui`, главный поток. Одновременно живёт не больше
 * одного — за этим следит [BackgroundUpdate.passRunning].
 */
class HeadlessEngine(context: Context) {

    private val ctx = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var destroyed = false

    /** [onStarted] — точка входа вот-вот запустится; [onDone] — проход кончился
     *  (`passDone`) или движок не поднялся. После [destroy] не зовётся ни то,
     *  ни другое. */
    fun start(onStarted: () -> Unit, onDone: () -> Unit) {
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(ctx)
        loader.ensureInitializationCompleteAsync(ctx, null, main) {
            if (destroyed) return@ensureInitializationCompleteAsync
            val e = runCatching { FlutterEngine(ctx) }.getOrElse {
                Log.e(TAG, "engine failed: ${it.message}")
                onDone()
                return@ensureInitializationCompleteAsync
            }
            engine = e
            val channel = MethodChannel(e.dartExecutor.binaryMessenger, BackgroundUpdate.CHANNEL)
            BackgroundUpdate.attach(ctx, channel, window = false) { if (!destroyed) onDone() }
            // Канал VPN окна (`VpnPlugin`) движку прохода не нужен и вреден:
            // плагин один на процесс и выдал бы себя `:bg` за окно. Проходу
            // из него нужны каталог конфига, версия ядра и состав наборов правил.
            MethodChannel(e.dartExecutor.binaryMessenger, VPN_METHODS_CHANNEL)
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getFilesDir" -> result.success(ctx.filesDir.path)
                        // Версия ядра — сборке конфига: от неё зависит форма
                        // узлов (WARP MASQUE на ядре 1.15).
                        // Состав набора правил — ей же: по нему DNS-правило
                        // из одних IP-адресов не попадает в конфиг (692).
                        "getCoreVersion", "inspectRuleSet" -> BgClient.forward(
                            ctx, call.method, call.arguments, result, long = true,
                        )
                        // Статистика: те же ответы, что у окна, — тело
                        // сводки прохода равно тому, что показывает окно.
                        "getUsageDeviceFacts" -> result.success(
                            com.leadaxe.lxbox.vpn.UsageDeviceFacts.read(ctx),
                        )
                        "usageState" -> {
                            val key = call.argument<String>("key")
                            val value = call.argument<Int>("value")
                            if (key != null && value != null) {
                                // Ответ — после записи: движок закроется сразу
                                // после отправки.
                                com.leadaxe.lxbox.vpn.UsageState.put(
                                    ctx, key, value,
                                    once = call.argument<Boolean>("once") == true,
                                ) { result.success(null) }
                            } else {
                                result.success(null)
                            }
                        }
                        // Путь отправки «только через туннель»: состояние
                        // у `:bg`. Проход статистики будят, только когда
                        // журнал говорит «туннель поднят».
                        // Конфиг работающего ядра — для пути статистики (вид
                        // и порт локального прокси). Тот же вызов `:bg`, что у
                        // окна; клиента экрана без окна нет, и служба берёт
                        // конфиг разовым клиентом ядра. Большой ответ служба
                        // отдаёт файлом-посылкой (`BgControlProvider.putBytes`).
                        // Туннель не поднят или ядро не ответило — `null`,
                        // Dart берёт файл конфига.
                        "ccGetRunningConfig" -> BgClient.forward(
                            ctx, call.method, call.arguments, result,
                        )
                        "getVpnStatus" -> BgClient.onLane {
                            val snap = runCatching {
                                BgClient.call(ctx, "tunnelSnapshot") as? Map<*, *>
                            }.getOrNull()
                            BgClient.onMain {
                                result.success(mapOf("status" to (snap?.get("status")?.toString() ?: "")))
                            }
                        }
                        // Статистика использования: события прохода (710,
                        // 1200, 1300) — в файл стороны окна этого процесса.
                        "usageEvent" -> {
                            val n = call.argument<Int>("n")
                            if (n != null) {
                                com.leadaxe.lxbox.vpn.UsageEvents.count(
                                    ctx, n, split = call.argument<Boolean>("split") == true,
                                )
                            }
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            // Канал установки (`ch` сводки) — тем же ответом, что у окна.
            MethodChannel(e.dartExecutor.binaryMessenger, UTILS_CHANNEL)
                .setMethodCallHandler { call, result ->
                    if (call.method == "installSource") {
                        result.success(MainActivity.installerPackageName(ctx))
                    } else {
                        result.notImplemented()
                    }
                }
            BackgroundUpdate.passStarted(channel)
            onStarted()
            e.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), BackgroundUpdate.ENTRYPOINT),
            )
        }
    }

    fun destroy() {
        destroyed = true
        val e = engine ?: return
        engine = null
        runCatching { e.destroy() }
    }

    private companion object {
        const val TAG = "BgUpdate"

        /** Имя канала `VpnPlugin` (окна). */
        const val VPN_METHODS_CHANNEL = "com.leadaxe.lxbox/methods"

        /** Имя служебного канала окна (`MainActivity`). */
        const val UTILS_CHANNEL = "com.leadaxe.lxbox/utils"
    }
}
