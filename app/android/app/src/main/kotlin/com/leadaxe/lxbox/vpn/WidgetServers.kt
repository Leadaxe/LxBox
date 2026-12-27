package com.leadaxe.lxbox.vpn

import org.json.JSONObject
import java.io.File

internal data class WidgetGroup(val tag: String, val members: List<String>, val selected: String?)

internal class WidgetServers(
    val groups: List<WidgetGroup>,
    val configSha: String? = null,
) {
    fun group(tag: String?): WidgetGroup? = groups.find { it.tag == tag } ?: groups.firstOrNull()

    fun nextGroup(current: WidgetGroup): String = groups[(groups.indexOf(current) + 1) % groups.size].tag

    fun contains(tag: String, member: String): Boolean =
        groups.any { it.tag == tag && member in it.members }

    companion object {
        val empty = WidgetServers(emptyList())

        fun load(dir: File, status: VpnStatus): WidgetServers = when (status) {
            VpnStatus.Started -> live(CoreSession.client)
            VpnStatus.Stopped -> {
                val config = ConfigManager.load()
                val sha = PendingGroupPicks.sha256Hex(config.toByteArray())
                val file = File(dir, PendingGroupPicks.FILE)
                val picks = if (file.exists()) PendingGroupPicks.parse(file.readText()) else null
                saved(config, sha, picks)
            }
            else -> empty
        }

        fun saved(config: String, sha: String, pending: PendingGroupPicks.Picks?): WidgetServers {
            val root = JSONObject(config)
            val outbounds = root.optJSONArray("outbounds") ?: return empty
            val picks = pending?.takeIf { it.configSha == sha }?.picks
            val groups = buildList {
                for (i in 0 until outbounds.length()) {
                    val outbound = outbounds.optJSONObject(i) ?: continue
                    if (outbound.optString("type") != "selector") continue
                    val tag = outbound.optString("tag")
                    val items = outbound.optJSONArray("outbounds") ?: continue
                    val members = (0 until items.length()).mapNotNull { items.opt(it) as? String }
                        .filter { it.isNotBlank() }
                    if (tag.isBlank() || members.isEmpty()) continue
                    val selected = picks?.get(tag) ?: outbound.optString("default")
                    add(WidgetGroup(tag, members, selected.takeIf { it in members }))
                }
            }
            val primary = root.optJSONObject("route")?.optString("final")
            return WidgetServers(groups.sortedByDescending { it.tag == primary }, sha)
        }

        private fun live(client: ServiceCommandClient?): WidgetServers {
            val groups = client?.groups() ?: return empty
            return fromCore(groups) { tag -> client.group(tag) }
        }

        // The core can truncate the member list in a group summary.
        fun fromCore(
            groups: List<Map<String, Any>>,
            fullGroup: (String) -> Map<String, Any>?,
        ): WidgetServers = WidgetServers(groups.mapNotNull { summary ->
            if (summary["selectable"] != true) return@mapNotNull null
            val tag = summary["tag"] as? String ?: return@mapNotNull null
            val count = (summary["itemsTotal"] as? Number)?.toInt() ?: 0
            val items = summary["items"] as? List<*> ?: return@mapNotNull null
            val all = if (items.size < count) fullGroup(tag)?.get("items") as? List<*> else items
            val members = all.orEmpty().mapNotNull { (it as? Map<*, *>)?.get("tag") as? String }
            if (members.isEmpty()) return@mapNotNull null
            WidgetGroup(tag, members, summary["selected"] as? String)
        })
    }
}

internal class WidgetPage(members: List<String>, page: Int, heightDp: Int) {
    // Two columns, with space reserved for the group header and the power bar.
    private val size = 2 * ((heightDp - 104) / 40).coerceIn(1, 6)
    val count = maxOf(1, (members.size + size - 1) / size)
    val index = page.coerceIn(0, count - 1)
    val rows = members.drop(index * size).take(size).chunked(2)
}
