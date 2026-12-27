package com.leadaxe.lxbox.vpn

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Bundle
import android.widget.Toast
import com.leadaxe.lxbox.R

// A direct activity PendingIntent lets Android show the system dialog on a user tap.
// Never launch Flutter or try to start an activity from a background receiver.
class WidgetConnectActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState != null) return // Still waiting for the permission result.
        try {
            if (TunnelState.status != VpnStatus.Stopped) return close()
            val consent = vpnConsent(BootReceiver.hasTun(this)) { VpnService.prepare(this) }
            if (consent == null) connect() else startActivityForResult(consent, REQUEST_VPN)
        } catch (_: Exception) {
            close(R.string.widget_error)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_VPN) return
        if (resultCode == RESULT_OK) connect() else close(R.string.qc_consent_denied)
    }

    private fun connect() {
        // Another surface may have started the tunnel while the dialog was open.
        if (TunnelState.status == VpnStatus.Stopped) {
            try {
                BoxVpnService.start(applicationContext)
            } catch (_: Exception) {
                return close(R.string.widget_error)
            }
        }
        close()
    }

    private fun close(message: Int? = null) {
        if (message != null) Toast.makeText(this, L10n.str(this, message), Toast.LENGTH_SHORT).show()
        VpnWidgets.refresh(this)
        finish()
    }

    private companion object {
        const val REQUEST_VPN = 1
    }
}
