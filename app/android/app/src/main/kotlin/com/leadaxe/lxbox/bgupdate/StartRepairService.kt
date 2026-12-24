package com.leadaxe.lxbox.bgupdate

import android.app.Service
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.util.Log
import com.leadaxe.lxbox.MainActivity

/**
 * Вход для службы VPN (`:bg`) к починке старта ([StartRepair]). Не
 * экспортируется. Привязка поднимает процесс `:ui`, если его нет, и даёт ему
 * важность foreground-сервиса VPN: система не замораживает его посреди починки
 * и не откладывает её, как задание JobScheduler. Служба отвязалась — починка
 * отменяется.
 */
class StartRepairService : Service() {

    private val messenger = Messenger(object : Handler(Looper.getMainLooper()) {
        override fun handleMessage(msg: Message) {
            if (msg.what != MSG_BEGIN) return
            val reply = msg.replyTo ?: return
            StartRepair.begin(applicationContext, msg.data.getString(KEY_ERROR) ?: "") { ok, cancelled, error ->
                val m = Message.obtain(null, MSG_DONE)
                m.data = Bundle().apply {
                    putBoolean(KEY_OK, ok)
                    putBoolean(KEY_CANCELLED, cancelled)
                    putString(KEY_ERROR, error)
                }
                runCatching { reply.send(m) }
                    .onFailure { Log.w("StartRepair", "the vpn service is gone: ${it.message}") }
            }
        }
    })

    override fun onBind(intent: Intent?): IBinder {
        StartRepair.bound = true
        return messenger.binder
    }

    override fun onDestroy() {
        super.onDestroy()
        StartRepair.bound = false
        StartRepair.cancel()
        MainActivity.exitIfWindowless()
    }

    companion object {
        const val MSG_BEGIN = 1
        const val MSG_DONE = 2
        const val KEY_OK = "ok"
        const val KEY_CANCELLED = "cancelled"
        const val KEY_ERROR = "error"
    }
}
