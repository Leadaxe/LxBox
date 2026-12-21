package com.leadaxe.lxbox.bgupdate

import android.app.job.JobParameters
import android.app.job.JobService
import android.net.ConnectivityManager
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.leadaxe.lxbox.MainActivity
import com.leadaxe.lxbox.vpn.BgClient
import com.leadaxe.lxbox.vpn.ConfigFile
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Будильник обновления при закрытом окне (спека 027F, «Фоновый проход при
 * закрытом окне»). Процесс `:ui`, главный поток.
 *
 * 1. Окно живо (в том числе свёрнуто) — окно делает свой проход, движок не
 *    поднимаем.
 * 2. Ближайший срок не наступил — конец за доли секунды.
 * 3. Конфиг от другой версии приложения — окно ещё не открывали после
 *    обновления, миграции хранилища не прошли: ждём окна.
 * 4. Иначе — Flutter-движок без окна с точкой входа `backgroundUpdateMain`.
 *    Конец — по `passDone` из Dart, по остановке системой или по сроку.
 */
class BackgroundUpdateJobService : JobService() {

    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var params: JobParameters? = null
    private val deadline = Runnable {
        Log.w(TAG, "pass took too long — stopping")
        BackgroundUpdate.haltPass()
        main.postDelayed({ finish(reschedule = false) }, HALT_GRACE_MS)
    }

    override fun onStartJob(params: JobParameters): Boolean {
        if (BackgroundUpdate.passRunning) return false
        // Разовый запуск (при подъёме туннеля или к сроку статистики) сработал
        // по крайнему сроку, а сети нет: запрос упал бы и отложил отправку на
        // час. Часовое задание (ждёт сеть) подберёт.
        if ((params.jobId == BackgroundUpdate.KICK_JOB_ID || params.jobId == BackgroundUpdate.DUE_JOB_ID) &&
            params.isOverrideDeadlineExpired &&
            getSystemService(ConnectivityManager::class.java)?.activeNetwork == null
        ) {
            Log.i(TAG, "one-off usage run at its deadline with no network — left to the hourly job")
            MainActivity.exitIfWindowless()
            return false
        }
        val subs = BackgroundUpdate.subsDueNow(this)
        val usage = BackgroundUpdate.usageDueNow(this)
        if (!subs && !usage) {
            Log.d(TAG, "nothing due")
            // Статистика могла не пойти из-за роуминга: задание к сроку
            // переставляется ждать сети не в роуминге (иначе — как было).
            // После возврата: перепостановка идущего задания его остановила бы.
            main.post { BackgroundUpdate.ensureUsageJob(applicationContext) }
            MainActivity.exitIfWindowless()
            return false
        }
        if (MainActivity.hasLiveWindow()) {
            Log.i(TAG, "window is alive — it runs its own pass (subs: $subs, usage: $usage)")
            BackgroundUpdate.tickWindow(subs, usage)
            return false
        }
        if (ConfigFile.isFromOtherVersion(this)) {
            Log.i(TAG, "config from another app version — waiting for the window")
            MainActivity.exitIfWindowless()
            return false
        }
        this.params = params
        BackgroundUpdate.passStarting(subs, usage, params.jobId)
        startEngine()
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        Log.i(TAG, "stopped by the system — halting the pass")
        BackgroundUpdate.haltPass()
        main.postDelayed({ finish(reschedule = false) }, HALT_GRACE_MS)
        return false
    }

    private fun startEngine() {
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationCompleteAsync(applicationContext, null, main) {
            val e = runCatching { FlutterEngine(applicationContext) }.getOrElse {
                Log.e(TAG, "engine failed: ${it.message}")
                finish(reschedule = false)
                return@ensureInitializationCompleteAsync
            }
            engine = e
            val channel = MethodChannel(e.dartExecutor.binaryMessenger, BackgroundUpdate.CHANNEL)
            BackgroundUpdate.attach(applicationContext, channel, window = false) {
                finish(reschedule = false)
            }
            // Канал VPN окна (`VpnPlugin`) движку прохода не нужен и вреден:
            // плагин один на процесс и выдал бы себя `:bg` за окно. Проходу
            // из него нужен только каталог конфига.
            MethodChannel(e.dartExecutor.binaryMessenger, VPN_METHODS_CHANNEL)
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getFilesDir" -> result.success(filesDir.path)
                        // Статистика: те же ответы, что у окна, — тело
                        // сводки прохода равно тому, что показывает окно.
                        "getUsageDeviceFacts" -> result.success(
                            com.leadaxe.lxbox.vpn.UsageDeviceFacts.read(applicationContext),
                        )
                        "usageState" -> {
                            val key = call.argument<String>("key")
                            val value = call.argument<Int>("value")
                            if (key != null && value != null) {
                                // Ответ — после записи: движок закроется сразу
                                // после отправки.
                                com.leadaxe.lxbox.vpn.UsageState.put(
                                    applicationContext, key, value,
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
                            applicationContext, call.method, call.arguments, result,
                        )
                        "getVpnStatus" -> BgClient.onLane {
                            val snap = runCatching {
                                BgClient.call(applicationContext, "tunnelSnapshot") as? Map<*, *>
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
                                    applicationContext, n, split = call.argument<Boolean>("split") == true,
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
                        result.success(MainActivity.installerPackageName(applicationContext))
                    } else {
                        result.notImplemented()
                    }
                }
            BackgroundUpdate.passStarted(channel)
            main.postDelayed(deadline, PASS_BUDGET_MS)
            Log.i(TAG, "background pass started")
            e.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), BackgroundUpdate.ENTRYPOINT),
            )
        }
    }

    /** Идемпотентно: конец по `passDone`, по остановке и по сроку. */
    private fun finish(reschedule: Boolean) {
        main.removeCallbacks(deadline)
        val e = engine
        val p = params
        if (e == null && p == null) return
        engine = null
        params = null
        if (e != null) runCatching { e.destroy() }
        BackgroundUpdate.passFinished()
        Log.i(TAG, "background pass finished")
        p?.let { runCatching { jobFinished(it, reschedule) } }
        // Срок статистики, пришедший во время прохода задания к сроку, — после
        // его конца: перепостановка идущего задания остановила бы проход.
        if (p?.jobId == BackgroundUpdate.DUE_JOB_ID) BackgroundUpdate.ensureUsageJob(applicationContext)
        // Процесс поднят ради задачи и окна в нём нет — завершиться тем же
        // путём, что после закрытия окна.
        MainActivity.exitIfWindowless()
    }

    companion object {
        private const val TAG = "BgUpdate"

        /** Имя канала `VpnPlugin` (окна). */
        private const val VPN_METHODS_CHANNEL = "com.leadaxe.lxbox/methods"

        /** Имя служебного канала окна (`MainActivity`). */
        private const val UTILS_CHANNEL = "com.leadaxe.lxbox/utils"

        /** Задаче системой отпущено ~10 мин; проход укладывается в 9. */
        private const val PASS_BUDGET_MS = 9 * 60 * 1000L

        /** Запас на остановку прохода между подписками (≈ ¼ с) и запись. */
        private const val HALT_GRACE_MS = 5_000L
    }
}
