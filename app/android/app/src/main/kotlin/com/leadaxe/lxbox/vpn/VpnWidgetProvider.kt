package com.leadaxe.lxbox.vpn

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.widget.Toast
import com.leadaxe.lxbox.R
import java.util.concurrent.Executors

class ServerWidgetProvider : VpnWidgetProvider()

open class VpnWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        VpnWidgets.refresh(context, done = goAsync()::finish)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context, manager: AppWidgetManager, id: Int, options: Bundle,
    ) = onUpdate(context, manager, intArrayOf(id))

    override fun onDeleted(context: Context, ids: IntArray) {
        for (id in ids) NativeCache.setWidgetPage(context, id, null)
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action?.startsWith(VpnWidgets.ACTION) == true) {
            VpnWidgets.refresh(context, intent, goAsync()::finish)
        } else {
            super.onReceive(context, intent)
        }
    }
}

internal object VpnWidgets {
    const val ACTION = "com.leadaxe.lxbox.widget."
    const val STOP = ACTION + "stop"
    const val BROWSE = ACTION + "browse"
    const val PICK = ACTION + "pick"

    // Serialize taps and service updates. File reads and core calls stay off the main thread.
    private val worker = Executors.newSingleThreadExecutor()

    fun refresh(context: Context, tap: Intent? = null, done: (() -> Unit)? = null) {
        val app = context.applicationContext
        BgLifecycle.hold()
        worker.execute {
            try {
                update(app, tap)
            } catch (e: Exception) {
                Log.w("VpnWidgets", "Widget update failed", e)
                if (tap != null) showError(app)
            } finally {
                done?.invoke()
                BgLifecycle.release(app)
            }
        }
    }

    private fun update(ctx: Context, tap: Intent?) {
        val manager = AppWidgetManager.getInstance(ctx) ?: return
        val compact = manager.getAppWidgetIds(ComponentName(ctx, VpnWidgetProvider::class.java))
        val large = manager.getAppWidgetIds(ComponentName(ctx, ServerWidgetProvider::class.java))
        if (compact.isEmpty() && large.isEmpty()) return

        val id = tap?.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, -1) ?: -1
        val action = tap?.action.orEmpty()
        if (action == STOP && (id in compact || id in large) && TunnelState.status == VpnStatus.Started) {
            BoxVpnService.stop(ctx)
        }
        val state = TunnelState.snapshot
        for (widget in compact) {
            val options = manager.getAppWidgetOptions(widget)
            val width = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH)
            manager.updateAppWidget(widget, WidgetViews(ctx, widget, state).compact(width))
        }
        if (large.isEmpty()) return

        var servers = loadServers(ctx, state.status)
        if (id in large && tap != null) {
            val group = tap.getStringExtra("group")
            if (group != null && action.startsWith(BROWSE)) {
                NativeCache.setWidgetPage(ctx, id, group, tap.getIntExtra("page", 0))
            }
            if (group != null && action.startsWith(PICK) && state.status.canToggle) {
                val member = tap.getStringExtra("member").orEmpty()
                if (servers.configSha != tap.getStringExtra("config") || !servers.contains(group, member) ||
                    !select(ctx, state.status, servers, group, member)
                ) {
                    showError(ctx)
                }
                servers = loadServers(ctx, state.status)
            }
        }
        if (state.status != TunnelState.status) return // A newer refresh is queued.
        for (widget in large) {
            val options = manager.getAppWidgetOptions(widget)
            val height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 250)
            val views = WidgetViews(ctx, widget, state).large(servers, height)
            manager.updateAppWidget(widget, views)
        }
    }

    private fun loadServers(ctx: Context, status: VpnStatus): WidgetServers =
        runCatching { WidgetServers.load(ctx.filesDir, status) }.getOrElse {
            Log.w("VpnWidgets", "Cannot read server list", it)
            WidgetServers.empty
        }

    private fun select(
        ctx: Context, status: VpnStatus, servers: WidgetServers, group: String, member: String,
    ): Boolean {
        if (TunnelState.status != status) return false
        if (status == VpnStatus.Stopped) {
            val sha = servers.configSha ?: return false
            return PendingGroupPicks.queue(ctx.filesDir, sha, group, member)
        }
        val client = CoreSession.client ?: return false
        if (client.selectOutbound(group, member) != null) return false
        PendingGroupPicks.forget(ctx.filesDir, group)
        ScreenCoreSession.client?.pushGroupsSnapshot()
        return true
    }

    private fun showError(ctx: Context) {
        Handler(Looper.getMainLooper()).post {
            Toast.makeText(ctx, L10n.str(ctx, R.string.widget_error), Toast.LENGTH_SHORT).show()
        }
    }
}
