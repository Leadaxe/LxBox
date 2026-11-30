# 774 — Wi-Fi + mobile data together (network merge)

| Field | Value |
|-------|-------|
| Status | Done on a phone (local arm64 builds, 2026-11-30); a CI build of the branch is pending |
| Start date | 2026-11-29 |
| End date | 2026-11-30 |
| Commits | — |
| Related specs | [006-DETOUR_AND_BALANCE / balancing](../features/006-DETOUR_AND_BALANCE/FUNCTIONS/balancing.md) |

## Problem

A phone with both Wi-Fi and mobile data uses only one of them: Android routes
everything over the default network (Wi-Fi) and turns mobile data off while
Wi-Fi is up. Users who want the speed of both, such as on a slow public
Wi-Fi with good LTE, have no way to do it in L×Box.

Desktop tools like [net-merge](https://github.com/net-merge/net-merge) handle
this by connection: each new connection goes out over one of the links, and
apps that open many connections get the sum. No server is needed, because every
connection is an ordinary connection from one link.

## Diagnosis

The core already has everything needed for this:

- Dial fields `network_type` / `fallback_network_type`
  (`docs/contract/protocols/_dialer.md`) pin an outbound to `wifi` or
  `cellular`. This needs `route.auto_detect_interface`.
- `PlatformInterfaceWrapper.getInterfaces()` already reports every Android
  network with its transport type, so the core knows which interface is
  `cellular`.
- The fork's `urltest` with `mode: balancer` spreads connections over a
  pool and drops dead members after its checks
  (`sing-box-lx/docs/configuration/outbound/urltest.md`, `balancer`).

Two things are missing:

1. **The cellular network is down.** While Wi-Fi is the default, Android keeps
   mobile data up only if some app requests it. Nothing in L×Box does, so a
   `network_type: cellular` outbound has no interface to dial from.
2. **The core does not see cellular come and go.** It re-reads
   `getInterfaces()` when the default interface is reported
   (`InterfaceUpdateListener.updateDefaultInterface`). Cellular appearing next
   to Wi-Fi does not change the default network, so nothing is reported.

## Solution

**Setting:** the template var `network_merge` (bool, default `false`) in the
*Network* section, titled "Wi-Fi + mobile data together"
(`app/assets/wizard_template.json`, ru/zh in `assets/l10n/*/template.json`,
key list `SettingsStorage._configVarKeys`). It is not portable: it means
nothing to the desktop launcher, so it stays out of `registry/vars.json` and
the backup's portable list.

**Build step** `applyNetworkMerge`
(`app/lib/services/builder/post_steps/network_merge.dart`), called in
`build_config.dart` after `sanitizeOutboundGraph` and before the mixins. For
every outbound that:

- has a type from `kNetworkMergeTypes` (where each user connection is its own
  server connection: direct, socks, http, shadowsocks, vmess, trojan, vless,
  hysteria, hysteria2, tuic, anytls, naive, ssh),
- has no `detour`. The network belongs to the lowest hop, and the hop below is
  split itself.
- does not choose a network or interface itself (`network_type`,
  `network_strategy`, `fallback_network_type`, `bind_interface`,
  `inet4/6_bind_address`, `routing_mark`),

the outbound `T` becomes `T@wifi` (`network_type: ["wifi"]`) plus
`T@cellular` (`network_type: ["cellular"]`), and a `urltest` with tag `T` sits
over them: `mode: balancer`, `balancer {pool: 2, pool_tolerance: 0,
sticky_hash: ["none"]}`, `interval: 1m`, `idle_timeout: 30m`, `url` from
`urltest_url`. Every reference to `T` (selectors, Directions, rules, DNS
detours, other nodes' `detour`) keeps working and now reaches the balancer.
`direct-out` is split too, so traffic that goes direct also uses both networks.

**Weights** (`network_merge_weight`: `1:1` by default, `2:1`, `3:1`, `1:2`,
`1:3`, Wi-Fi : mobile): the core's balancer has no weights and rejects a tag
listed twice in a group (`duplicate tag`), so a weight above 1 adds members
that are `selector`s over the same copy (`T@wifi+2` → `T@wifi`). The tag is
different but the tunnel is the same, so no second session or registration
is needed. The pool covers all members, and round-robin over them gives the
share of new connections by weight. A dead copy takes its repeats down with
it, and everything goes over the other network. The weights are static,
chosen by the user. Weights that follow measured throughput, as in net-merge,
need a core change. The Statistics card shows each network's weight.

**Direct traffic** (`network_merge_direct`: `both` by default, `wifi`,
`cellular`): with `wifi` or `cellular`, `direct` outbounds are not split but
get `network_strategy: fallback`, `network_type` = the chosen network and
`fallback_network_type` = the other one. Direct traffic leaves from one
address and moves to the other network only while the first is down. Both
settings are greyed out while `network_merge` is off (`#enable`).

**Keeping cellular up:** `CellularKeeper.kt` calls
`requestNetwork(TRANSPORT_CELLULAR + INTERNET)` while the core runs.
`CHANGE_NETWORK_STATE` is already in the manifest. It decides from the config
being started (any outbound or endpoint asking for `cellular` in
`network_type` / `fallback_network_type`) rather than from a mirrored setting,
so hand-written JSON configs with `network_type: cellular` get the same fix
and `boxvpn_boot` needs no new key. Hooks in `BoxService`: `apply(config)`
before `startOrReloadService` (start and reload), `stop()` next to
`DefaultNetworkMonitor.stop()` (doStop, doForceStop, stopAndAlert).

**WARP over both networks:** a WARP node (a WireGuard endpoint whose only
peer has the key of the stored WARP account) is split too, but the `@cellular`
copy runs on a second WARP registration, so Cloudflare sees two devices and
two sessions. Before the build, `SubscriptionController._ensureCellularWarp`
registers it once when `network_merge` is on, a WARP account exists and a
node uses its peer. It is stored as `warp_account_cellular` (in the backup
next to `warp_account`) and passed in as `BuildSettings.cellularWarp`. The
copy keeps the node's server, port, MTU and AWG fields, and takes the
second account's private key and tunnel addresses. It drops `reserved`
(client_id of the first account) and `listen_port`. A failed registration
is retried after 10 minutes at the earliest. Until then the node stays on
one network.

The WARP copies choose their network by `detour`, not by `network_type` on
the endpoint: `@wifi` goes through `net-merge@wifi` and `@cellular` through
`net-merge@cellular`, two service `direct` outbounds with `network_type`. The
core ignores `network_type` on a WireGuard endpoint without `detour`: it opens
the UDP socket with `UDPListenerControl()`, which only protects the socket
and does not bind it to an interface (`transport/wireguard/endpoint.go`,
`common/dialer/default.go` in sing-box-lx). On a device both copies then went
over Wi-Fi: the core split connections 17/16, but Android counted about 15 KB
of mobile data for two 50 Mbit/s speed tests. With `detour` the endpoint uses
`ClientBind`, which opens the socket with the `direct` outbound's
`ListenPacket`, and that path binds to the chosen network. `listen_port` is
dropped from both copies, because it conflicts with `detour`.

**MASQUE over both networks** works the same way. A `masque` node with
`profile: cloudflare` and its own key gets a `@cellular` copy on a second
MASQUE registration (`masque_account_cellular`, `BuildSettings.cellularMasque`):
the second account's `private_key`, `public_key`, `ip` and `ipv6`, with the
node's server, port, `vhttp`, TLS, MTU and timeouts. The controller registers
it when a Cloudflare MASQUE node is in the lists. Both new keys are in the
storage allowlist (`allowedTopLevelKeys`, `docs/STORAGE.md`), so a restore
keeps them.

**Refreshing the interface list:** `DefaultNetworkMonitor.refreshInterfaces()`
reports the current default interface again when cellular becomes available
or is lost. The core re-reads `getInterfaces()`. The default interface is
unchanged, so connections are not reset and `maybeResetOnSwitch` is not
called.

**Statistics:** the Stats tab of the Statistics screen shows a "Wi-Fi + mobile
data" card when the feature is on, one row per network, like `net-merge
status`: the check state (copies that passed their group's last URL test and
the best delay), current and peak speed, traffic and its share, active and
total connections. A connection's network comes from its node chain (a copy
with `@wifi` or `@cellular`). Traffic is summed from per-connection
increments by id, so closed connections that age out of the core's list do
not lower the totals. The totals cover the time the screen is open, seeded
with the connections the core still lists. The current speed is measured
only while the screen is open. The peak is also rebuilt from the connection
history the core keeps (live and closed in the last ~5 min): a connection's
rate is its received bytes over its lifetime (at least 1 s), and the
network's rate at a moment is the sum over connections open then. So a speed
test run on another screen still shows its peak. Code:
`lib/screens/stats_screen/network_merge_stats.dart` (model, tested in
`test/screens/stats_screen/network_merge_stats_test.dart`) and
`network_merge_card.dart`.

## Risks and edge cases

- **One connection stays on one network**, as in net-merge: a single download
  over one connection does not get faster. Apps with many connections
  (browsers, download managers, torrents) do.
- **Tunnel nodes are not split:** WireGuard / AmneziaWG, MASQUE, OpenVPN,
  OpenConnect, Tailscale. One key is one session on the server, so two copies
  over different networks would keep taking the endpoint from each other. The
  build prints one warning with their count. Cloudflare WARP and MASQUE
  nodes are the exception: their `@cellular` copy runs on a second
  registration (see Solution).
- **Direct traffic leaves from two public IPs.** With `sticky_hash: ["none"]`,
  a site may see a session hop between IPs. Proxied traffic is not affected,
  because the exit IP is the server's. Domain stickiness would keep a
  multi-connection download from one site on one network, so it is off.
- **Config size:** every eligible node becomes three outbounds. The groups are
  lazy (`idle_timeout`), so unused nodes do not run checks. With
  hundreds of nodes the config grows about 3x.
- **Mobile data stays on** while the VPN runs. The tooltip says so.
- **Interface binding on old kernels.** The core binds the socket to the
  cellular interface. This works on the test phone (a recent kernel); it is
  **not verified on pre-5.x vendor kernels**, where unprivileged
  `SO_BINDTODEVICE` may be refused.
- **The `refreshInterfaces` assumption:** that `updateDefaultInterface` with
  unchanged values makes the core re-read `getInterfaces()` without
  callbacks. On the test phone the core logged the new network list
  (`network: updated available networks: rmnet_data3 (cellular), wlan0 (wifi)`)
  and did not reset connections.
- `auto_detect_interface` off: the step does nothing and warns.

## Verification

- `test/builder/network_merge_test.dart`: off means no change; split and group
  shape; `direct-out`; skipped cases (detour, own network choice, groups,
  tunnels); tag collision; no `auto_detect_interface`; a template build with
  the var on produces no fatal validation issues; the WARP split (second
  key and addresses, no `reserved` or `listen_port`, non-WARP WireGuard and a
  node already on the second key left alone, a template build with a WARP
  node passes validation); the MASQUE split (second keys and addresses,
  `vhttp` and TLS kept, a non-Cloudflare node and a node on the second key
  left alone).
- `flutter analyze` clean.
- **Checked on a phone** (Android, Wi-Fi + LTE, local release builds signed
  with a debug key, side-by-side package id). Results:
  - Before the `detour` fix the core split connections evenly but Android
    counted about 15 KB of mobile data for two 50 Mbit/s speed tests: the
    WireGuard copies ignored `network_type` (see Solution). After it, 89 MB
    of about 183 MB went over mobile data, and the first speed test gave
    104.5 Mbit/s against about 50 on Wi-Fi alone.
  - Connections split 15/15 to 20/19 between `WARP@wifi` and
    `WARP@cellular`; with weight 1:3 the split was 7/15.
  - `[cellular] retest N/N group(s)` shows the pool being rebuilt after a
    network comes or goes.
  - Direct traffic with "Wi-Fi first" goes through one `direct-out` with
    `network_type: wifi` and `fallback_network_type: cellular`.
  - MASQUE over mobile data failed on this carrier (QUIC and TCP 443 to the
    MASQUE address time out over `rmnet`), while `direct-out@cellular` and
    WARP over the same network worked: most likely the carrier blocks the
    MASQUE address.
  - In later runs the mobile link uploaded well but downloaded slowly (under
    2 Mbit/s through WARP) while its checks passed. Round-robin splits
    connections, not throughput, so a slow link drags its share down; the
    weight setting is the manual answer.
  - The Statistics card matched the totals (per-network traffic summed to
    the screen's upload and download).
- Acceptance steps on a device:
  1. Turn the setting on and connect over Wi-Fi with mobile data enabled. The
     log shows `[cellular] keep-alive requested` and `[cellular] available`.
  2. Connections show both `T@wifi` and `T@cellular`.
  3. A multi-connection download (browser speed test, ADM with several parts)
     is faster than Wi-Fi alone. Carrier counters show traffic on both.
  4. Turning mobile data off moves new connections to Wi-Fi within about a
     minute, and turning it back on brings them back.
  5. Turning the setting off: `[cellular] keep-alive released` on reconnect,
     and the config has no `@wifi` / `@cellular` copies.

## Unresolved / follow-up

- WARP+: the second registration is a free account. Applying the same
  license to it (a WARP+ key allows several devices) is not done.
- Weights that follow measured throughput (as net-merge's scheduler does)
  instead of the static ratio: needs a core change.
- A per-node or per-Direction toggle instead of a global one, if users ask.
