package com.leadaxe.lxbox.vpn

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

/// Что из разрешений Android дано приложению: без них не работают правила по
/// Wi-Fi и не видны уведомления. Только чтение.
object PermissionFacts {
    fun read(context: Context): Map<String, Boolean> {
        fun granted(name: String) =
            ContextCompat.checkSelfPermission(context, name) == PackageManager.PERMISSION_GRANTED
        val out = LinkedHashMap<String, Boolean>()
        out["notifications"] = NotificationManagerCompat.from(context).areNotificationsEnabled()
        out["location_precise"] = granted(Manifest.permission.ACCESS_FINE_LOCATION)
        out["location_always"] = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            granted(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
        } else {
            granted(Manifest.permission.ACCESS_FINE_LOCATION)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            out["nearby_wifi"] = granted(Manifest.permission.NEARBY_WIFI_DEVICES)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            lm?.let { out["location_switch_on"] = it.isLocationEnabled }
        }
        return out
    }
}
