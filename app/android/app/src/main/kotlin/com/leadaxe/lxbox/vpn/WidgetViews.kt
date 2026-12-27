package com.leadaxe.lxbox.vpn

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import com.leadaxe.lxbox.R

// Launchers report the available width in dp, not the number of grid cells.
internal fun compactWidgetLayout(widthDp: Int): Int =
    if (widthDp >= 100) R.layout.vpn_widget_wide else R.layout.vpn_widget

internal class WidgetViews(
    private val ctx: Context,
    private val id: Int,
    private val state: TunnelState.Snapshot,
) {
    // Replacing a page must invalidate its old buttons rather than retargeting a late tap.
    private val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_CANCEL_CURRENT
    private val strings = L10n.ctx(ctx)
    private val connected = state.status == VpnStatus.Started
    private val status = strings.getString(when (state.status) {
        VpnStatus.Stopped -> R.string.tile_status_disconnected
        VpnStatus.Starting -> R.string.tile_status_connecting
        VpnStatus.Started -> R.string.status_connected
        VpnStatus.Stopping -> R.string.tile_status_stopping
    })

    // Widget id + action (including cell or arrow) identify a PendingIntent. Extras do not.
    private fun broadcast(action: String, extras: Intent.() -> Unit = {}): PendingIntent {
        val intent = Intent(ctx, VpnWidgetProvider::class.java).setAction(action)
            .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id).apply(extras)
        return PendingIntent.getBroadcast(ctx, id, intent, flags)
    }

    fun compact(widthDp: Int): RemoteViews {
        val layout = compactWidgetLayout(widthDp)
        return RemoteViews(ctx.packageName, layout).apply {
            if (layout == R.layout.vpn_widget) powerButton(R.id.widget_power) else powerBar()
        }
    }

    private fun RemoteViews.powerButton(target: Int) {
        val button = when (state.status) {
            VpnStatus.Stopped -> PendingIntent.getActivity(ctx, id, Intent(ctx, WidgetConnectActivity::class.java), flags)
            VpnStatus.Started -> broadcast(VpnWidgets.STOP)
            else -> null
        }
        val label = if (connected) R.string.qc_disconnect_label else R.string.qc_connect_label
        setOnClickPendingIntent(target, button)
        setContentDescription(target, if (button == null) status else "$status. ${strings.getString(label)}")
        val icon = when (state.status) {
            VpnStatus.Stopped -> R.drawable.widget_off
            VpnStatus.Starting -> R.drawable.widget_connecting
            VpnStatus.Started -> R.drawable.widget_on
            VpnStatus.Stopping -> R.drawable.widget_stopping
        }
        setImageViewResource(R.id.widget_power, icon)
    }

    private fun RemoteViews.powerBar() {
        powerButton(R.id.widget_switch)
        setTextViewText(R.id.widget_status, status)
        setTextColor(R.id.widget_status, if (connected) 0xFF54E3BD.toInt() else 0xFFC5D1DF.toInt())
    }

    fun large(servers: WidgetServers, height: Int): RemoteViews = RemoteViews(ctx.packageName, R.layout.server_widget).apply {
        powerBar()
        setOnClickPendingIntent(R.id.widget_refresh, broadcast(VpnWidgets.ACTION + "refresh"))
        setContentDescription(R.id.widget_refresh, strings.getString(R.string.widget_refresh))
        setContentDescription(R.id.widget_previous, strings.getString(R.string.widget_previous))
        setContentDescription(R.id.widget_next, strings.getString(R.string.widget_next))
        setChronometer(R.id.widget_time, state.startedElapsedMs, null, connected)
        setViewVisibility(R.id.widget_time, if (connected) View.VISIBLE else View.GONE)
        removeAllViews(R.id.widget_rows)
        val group = servers.group(NativeCache.widgetGroup(ctx, id))
        setViewVisibility(R.id.widget_empty, if (group == null) View.VISIBLE else View.GONE)
        setTextViewText(R.id.widget_empty, if (state.status.canToggle) strings.getString(R.string.widget_empty) else status)
        val page = WidgetPage(group?.members.orEmpty(), NativeCache.widgetPage(ctx, id), height)
        navigation(servers, group, page)
        if (group == null) return@apply
        for ((index, pair) in page.rows.withIndex()) {
            val row = RemoteViews(ctx.packageName, R.layout.widget_row)
            for ((column, member) in pair.withIndex()) {
                val cell = if (column == 0) R.id.widget_left else R.id.widget_right
                val selected = member == group.selected
                row.setTextViewText(cell, member)
                row.setContentDescription(cell, if (selected) strings.getString(R.string.widget_selected, member) else member)
                row.setInt(cell, "setBackgroundResource", if (selected) R.drawable.widget_selected else 0)
                row.setOnClickPendingIntent(cell, broadcast(VpnWidgets.PICK + (2 * index + column)) {
                    putExtra("group", group.tag)
                    putExtra("member", member)
                    putExtra("config", servers.configSha)
                })
            }
            addView(R.id.widget_rows, row)
        }
    }

    private fun RemoteViews.navigation(servers: WidgetServers, group: WidgetGroup?, page: WidgetPage) {
        val cycle = group != null && servers.groups.size > 1
        val title = group?.tag ?: strings.getString(R.string.widget_servers)
        setTextViewText(R.id.widget_group, if (cycle) "$title  ▾" else title)
        setContentDescription(R.id.widget_group, if (cycle) strings.getString(R.string.widget_group, title) else title)
        setOnClickPendingIntent(R.id.widget_group, if (group != null && cycle) {
            broadcast(VpnWidgets.BROWSE + "group") { putExtra("group", servers.nextGroup(group)) }
        } else null)
        val visible = if (page.count > 1) View.VISIBLE else View.GONE
        setViewVisibility(R.id.widget_previous, visible)
        setViewVisibility(R.id.widget_page, visible)
        setViewVisibility(R.id.widget_next, visible)
        if (group == null || page.count == 1) return
        setTextViewText(R.id.widget_page, "${page.index + 1} / ${page.count}")
        fun go(offset: Int) = broadcast(VpnWidgets.BROWSE + offset) {
            putExtra("group", group.tag)
            putExtra("page", (page.index + offset + page.count) % page.count)
        }
        setOnClickPendingIntent(R.id.widget_previous, go(-1))
        setOnClickPendingIntent(R.id.widget_next, go(1))
    }
}
