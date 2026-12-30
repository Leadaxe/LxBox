package com.leadaxe.lxbox.vpn

import android.content.Context
import android.util.Log
import io.nekohasekai.libbox.setAllowedSecurityFeatures
import java.io.File
import java.io.IOException

/// Возможности конфига, которые ядро на Android не включает без разрешения
/// человека (`Libbox.setAllowedSecurityFeatures`). Наружу выведена одна —
/// SSH-сервер Tailscale.
///
/// Разрешение — свойство устройства, а не настроек: пустой файл в
/// `noBackupFilesDir`. В `lxbox_settings.json` его нет, поэтому резервная
/// копия, импорт, снимок, рабочее пространство и системный перенос на другое
/// устройство его не несут и не ставят. Читает и пишет только `:bg`.
object SecurityFeatures {
    private const val TAG = "SecurityFeatures"
    private const val FILE = "allow_tailscale_ssh"
    private const val TAILSCALE_SSH = "tailscale.ssh_server"

    private fun marker(ctx: Context) = File(ctx.noBackupFilesDir, FILE)

    fun isTailscaleSshAllowed(ctx: Context): Boolean = marker(ctx).exists()

    /// `false` — не записалось: прежнее значение осталось. Загруженное ядро
    /// берёт новый список со следующего старта, перезагрузки или проверки.
    @Synchronized
    fun setTailscaleSshAllowed(ctx: Context, allowed: Boolean): Boolean {
        val stored = store(marker(ctx), allowed)
        if (!stored) Log.w(TAG, "cannot store the permission: allowed=$allowed")
        if (BoxApplication.libboxLoaded) push(ctx)
        return stored
    }

    /// Есть файл — разрешено. `true` — на диске то, что просили.
    internal fun store(file: File, allowed: Boolean): Boolean {
        try {
            if (allowed) file.createNewFile() else file.delete()
        } catch (_: IOException) {
            // Итог — ниже, по диску.
        }
        return file.exists() == allowed
    }

    /// Ядро загружено в новый процесс: его список пуст. [loaded] отмечает
    /// загрузку под тем же замком, что и запись, — правка посреди загрузки не
    /// теряется.
    @Synchronized
    fun onCoreLoaded(ctx: Context, loaded: () -> Unit) {
        push(ctx)
        loaded()
    }

    private fun push(ctx: Context) {
        try {
            setAllowedSecurityFeatures(if (isTailscaleSshAllowed(ctx)) TAILSCALE_SSH else "")
        } catch (t: Throwable) {
            Log.e(TAG, "the core refused the list of allowed features", t)
        }
    }
}
