# L×Box — sing-box VPN client for Android

**English** | [Русский](README.ru.md) | [简体中文](README.zh-CN.md)

[![GitHub](https://img.shields.io/badge/GitHub-Leadaxe%2FLxBox-blue)](https://github.com/Leadaxe/LxBox)
[![License](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)
[![Version](https://img.shields.io/github/v/release/Leadaxe/LxBox?label=version)](https://github.com/Leadaxe/LxBox/releases)
[![Dart](https://img.shields.io/badge/Dart-3.11%2B-blue)](https://dart.dev/)

**One button for a beginner, nearly limitless options for an expert.**

**L×Box** (also written *LxBox*) is a free, open-source **VPN and proxy client for Android**
built on the [sing-box-lx](https://github.com/Leadaxe/sing-box-lx) core, a [sing-box](https://sing-box.sagernet.org/) fork.

The first secure tunnel starts with a single tap, over free Cloudflare WARP. Nothing to
configure: install the app and start using it. A subscription goes in as a plain link and
is ready to use right away.

Experienced users get full control over their network traffic:

- 17 protocols running at the same time in any combination, including WireGuard ·
  AmneziaWG · Tailscale · VLESS (Reality, XHTTP) · Shadowsocks · Trojan · VMess · Hysteria2 ·
  TUIC · OpenVPN;
- any mix of servers, multi-hop tunnel chains, load balancing and automatic server
  selection;
- routing by app, domain, IP address and other criteria;
- fine-grained DNS control;
- tools for analysing and profiling network traffic.

How deep you go into the settings is up to you. No ads, no third-party analytics, no L×Box account; optional usage statistics, asked once at first run (ticked in the Google Play and GitHub versions, unticked in the F-Droid version) and can be turned off any time.
English and Russian UI.

<p align="center">
  <a href="https://f-droid.org/en/packages/com.leadaxe.lxbox/"><img src="https://f-droid.org/badge/get-it-on.png" alt="Get L×Box on F-Droid" height="80"></a>
  <a href="https://play.google.com/store/apps/details?id=com.leadaxe.lxbox"><img src="https://play.google.com/intl/en_us/badges/static/images/badges/en_badge_web_generic.png" alt="Get L×Box on Google Play" height="80"></a>
  <a href="https://github.com/Leadaxe/LxBox/releases/latest"><img src="docs/badges/get-it-on-github.png" alt="Download L×Box APK from GitHub" height="80"></a>
</p>

**[Download the latest APK](https://github.com/Leadaxe/LxBox/releases/latest)** | **[Документация на русском](README.ru.md)** | **[User Guide](docs/USER_GUIDE.md)** | **[Support the project](docs/DONATE.md)** | **[Public servers registry](docs/PUBLIC_SOURCES.md)**

Desktop (Windows, macOS): [Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher)

---

## What L×Box is for

- **Run VLESS + WARP + Tailscale at the same time.** Android allows only one active
  `VpnService`, so a VLESS app, the Cloudflare WARP app and the Tailscale app cannot run
  together — whichever starts last takes the tunnel. L×Box runs all three as outbounds
  and endpoints inside one core, with routing rules deciding what goes where.
- **Chain a proxy through WARP.** Send traffic out through your VLESS server and then
  through Cloudflare WARP, so the destination site never sees your VPS address. Build it
  as a **chain** (an explicit multi-hop route you assemble in the UI) or as a **detour**
  (one node set to go through another) — both are validated before the config is built,
  with a cycle detector and per-hop latency diagnostics.
- **Join your tailnet from the phone without the Tailscale app.** A `tailscale` endpoint
  runs inside the core, with MagicDNS, exit nodes and device ping.
- **Resilient protocols.** REALITY, XHTTP, TLS fragmentation, ECH, uTLS fingerprints,
  AmneziaWG 1.x/2.0 obfuscation and MASQUE-over-QUIC, all configurable per node.
- **Manage many subscriptions.** Import by URL, file, QR or pasted link; deduplicate
  nodes, disable individual servers, rewrite them with filter rules, auto-update on six
  triggers with anti-spam gates.
- **Set up an Android TV from your phone.** The TV shows a QR code, the phone scans it and
  sends subscriptions, servers and rules over the home network. Nothing to type with the
  remote. [How to do it](docs/USER_GUIDE.md#set-up-a-tv-from-your-phone).
- **Keep the battery.** The core suspends unreachable tunnels instead of retrying them
  in a loop, and subscription auto-update is gated against request spam.

## Installation

Get L×Box from [Google Play](https://play.google.com/store/apps/details?id=com.leadaxe.lxbox), [F-Droid](https://f-droid.org/en/packages/com.leadaxe.lxbox/) or take an APK from the [latest release](https://github.com/Leadaxe/LxBox/releases/latest): `arm64-v8a` fits most phones, `universal` fits any.

To update, install the new APK over the old one, without removing the app: settings and subscriptions stay. APKs from GitHub, Google Play and F-Droid may be signed with different keys, so update from the same place.

## Frequently asked questions

**Is L×Box free?** Yes — free and open source under GPL-3.0, with no ads, no trackers,
no third-party analytics and no account required. Optional usage statistics: the app asks once at first run, with the box ticked in the Google Play and GitHub versions and unticked in the F-Droid version; they can be turned off any time in App Settings → General.

**How is it different from sing-box for Android (SFA)?** SFA is the reference client from
the SagerNet team: you hand it raw JSON. L×Box has a full UI for subscriptions, nodes,
routing, DNS and diagnostics, and ships a fork of the core (`sing-box-lx`) that adds
AmneziaWG 2.0, native XHTTP, a MASQUE outbound, a round-robin load balancer and
idle-suspend. Raw JSON still works — there is a config editor and config pinning.

**How is it different from Hiddify, NekoBox or Karing?** In what the rules can point
to. In those clients a rule sends traffic to Proxy, Direct or Block. In L×Box a rule
sends traffic to a Direction — a named group of servers — and any number of Directions
are live at once, so different apps and sites leave through different servers at the
same time. A proxy, Cloudflare WARP, AmneziaWG and a Tailscale node work together in
one Android VPN slot, with chains between them and a per-connection view of which
rule and which exit were used.

L×Box ships its own core fork, [sing-box-lx](https://github.com/Leadaxe/sing-box-lx).
Other projects build on it too: Hiddify lists `Leadaxe/sing-box-lx` and
`Leadaxe/utls-lx` in its
[acknowledgements](https://github.com/hiddify/hiddify-app#️-acknowledgements) among the
projects whose work its own sing-box fork includes (as of November 2026).

**Does it need root?** No.

**Does it support Cloudflare WARP?** Yes — one tap on *Get WARP* registers an account and
generates the WireGuard or MASQUE keys on the device. The private key never leaves the
phone. WARP+ license keys are supported.

**Where can I download it?** [GitHub Releases](https://github.com/Leadaxe/LxBox/releases/latest),
[F-Droid](https://f-droid.org/en/packages/com.leadaxe.lxbox/) and
[Google Play](https://play.google.com/store/apps/details?id=com.leadaxe.lxbox).

---

## Purpose and terms of use

**L×Box is a professional tool for network security, routing and network health checks.**

Use of L×Box is allowed only in strict compliance with the laws of the country where the tool is used. Any use that violates those laws is prohibited. Full responsibility for compliance with the law lies with the user.

---

## Screenshots

<p align="center">
<img src="docs/screenshots/home.jpg" width="240" alt="L×Box home screen — node list with ping and one-tap VPN connect"/>
<img src="docs/screenshots/servers.jpg" width="240" alt="L×Box servers screen — subscriptions with traffic and expiry, folders, a hop chain and WARP"/>
<img src="docs/screenshots/get_warp.jpg" width="240" alt="L×Box Get WARP — a free Cloudflare WARP tunnel over WireGuard or MASQUE set up inside the app"/>
</p>
<p align="center">
<img src="docs/screenshots/hop_chain.jpg" width="240" alt="L×Box hop chain — one server through another, set in the interface"/>
<img src="docs/screenshots/routing.jpg" width="240" alt="L×Box routing rules and presets"/>
<img src="docs/screenshots/routing_rules.jpg" width="240" alt="L×Box routing rule editor — rule sets, domains, suffixes, IP ranges"/>
</p>
<p align="center">
<img src="docs/screenshots/app_picker.jpg" width="240" alt="L×Box per-app split tunneling"/>
<img src="docs/screenshots/dns_settings.jpg" width="240" alt="L×Box DNS servers over UDP, DoT and DoH"/>
<img src="docs/screenshots/workspaces.jpg" width="240" alt="L×Box workspaces — separate sets of servers and rules"/>
</p>
<p align="center">
<img src="docs/screenshots/statistics.jpg" width="240" alt="L×Box live connections with the rule and exit of each"/>
<img src="docs/screenshots/url_check.jpg" width="240" alt="L×Box URL check — every step of the route with its timing"/>
<img src="docs/screenshots/speed_test.jpg" width="240" alt="L×Box built-in speed test"/>
</p>
<p align="center">
<img src="docs/screenshots/vpn_settings.jpg" width="240" alt="L×Box VPN service settings"/>
<img src="docs/screenshots/config_editor.jpg" width="240" alt="L×Box config editor — the sing-box JSON as it runs"/>
<img src="docs/screenshots/home_dark.jpg" width="240" alt="L×Box dark theme"/>
</p>

### AI assistant

Describe what you want in plain words. The assistant reads the settings and logs, finds the cause and makes the changes; each one is shown on a card and can be undone. With your own model it asks before every change, and before deleting data it always asks. You decide in the chat settings what it does without asking.

<p align="center">
<img src="docs/screenshots/ai_checkup.jpg" width="240" alt="L×Box AI assistant — a checkup of the settings with what is worth fixing first"/>
<img src="docs/screenshots/ai_country.jpg" width="240" alt="L×Box AI assistant — one app through a chosen country, changes shown on a card before applying"/>
<img src="docs/screenshots/ai_verify.jpg" width="240" alt="L×Box AI assistant — after applying it checks the new route and reports what changed"/>
</p>
<p align="center">
<img src="docs/screenshots/ai_changes.jpg" width="240" alt="L×Box AI assistant — every change listed on a card with Apply and Cancel"/>
<img src="docs/screenshots/ai_delete.jpg" width="240" alt="L×Box AI assistant — deleting comes on a red card with a saved copy first"/>
<img src="docs/screenshots/ai_rules.jpg" width="240" alt="L×Box AI assistant — routing rules explained in plain words"/>
</p>

---

## Features

Every capability below is described as a black-box specification in the
**[feature catalogue](docs/spec/features/README.md)**: what it promises the
user, what it takes and gives, where it stops. Start there if you want the
precise behaviour; the sections below are the tour.

| Area | Feature spec |
|------|--------------|
| Subscriptions, file and pasted sources, auto-update, per-node disable | [001-SUBSCRIPTIONS](docs/spec/features/001-SUBSCRIPTIONS/FEATURE.md) |
| Importing share links and configs: VLESS, VMess, Trojan, Shadowsocks, Hysteria2, TUIC, AnyTLS, NaïveProxy, SSH, SOCKS, HTTP, WireGuard, AmneziaWG, MASQUE, Tailscale, OpenVPN `.ovpn` profiles, Xray and sing-box JSON | [002-NODE_IMPORT](docs/spec/features/002-NODE_IMPORT/FEATURE.md) |
| Building the sing-box config: template, variables, settings lifecycle | [003-CONFIG_BUILD](docs/spec/features/003-CONFIG_BUILD/FEATURE.md) |
| Routing rules, presets, rule-set cache, Directions | [004-ROUTING](docs/spec/features/004-ROUTING/FEATURE.md) |
| DNS servers, rules, groups, FakeIP, cache | [005-DNS](docs/spec/features/005-DNS/FEATURE.md) |
| Detour, hop chains, load balancing | [006-DETOUR_AND_BALANCE](docs/spec/features/006-DETOUR_AND_BALANCE/FEATURE.md) |
| Home screen: node list, filters, sorting, folders, active node | [007-NODE_LIST](docs/spec/features/007-NODE_LIST/FEATURE.md) |
| Custom nodes, node settings, add-server wizard | [008-NODE_EDITOR](docs/spec/features/008-NODE_EDITOR/FEATURE.md) |
| Ping, URLTest, node diagnostics, auto-disable, speed test | [009-NODE_HEALTH](docs/spec/features/009-NODE_HEALTH/FEATURE.md) |
| The VPN tunnel: start/stop, VPN and proxy modes, autostart, sleep, recovery | [010-VPN_SERVICE](docs/spec/features/010-VPN_SERVICE/FEATURE.md) |
| Split tunneling by app | [011-SPLIT_TUNNELING](docs/spec/features/011-SPLIT_TUNNELING/FEATURE.md) |
| Live status, connections, statistics, per-app traffic, DNS trace | [012-LIVE_STATE](docs/spec/features/012-LIVE_STATE/FEATURE.md) |
| Logs, crash reports, diagnostic dump, Debug API | [013-DIAGNOSTICS](docs/spec/features/013-DIAGNOSTICS/FEATURE.md) |
| Quick Connect, Intent API, Tasker integration | [014-AUTOMATION](docs/spec/features/014-AUTOMATION/FEATURE.md) |
| Cloudflare WARP: one-tap registration, WireGuard and MASQUE nodes | [015-WARP](docs/spec/features/015-WARP/FEATURE.md) |
| DPI bypass: TLS fragmentation, SNI tricks, ECH, REALITY, XHTTP | [016-DPI_HARDENING](docs/spec/features/016-DPI_HARDENING/FEATURE.md) |
| Backup, restore, desktop transfer, storage contract | [017-BACKUP_AND_STORAGE](docs/spec/features/017-BACKUP_AND_STORAGE/FEATURE.md) |
| Workspaces — named settings sets | [018-WORKSPACES](docs/spec/features/018-WORKSPACES/FEATURE.md) |
| Config editor and config pinning | [019-CONFIG_EDITOR](docs/spec/features/019-CONFIG_EDITOR/FEATURE.md) |
| App settings, theme, localization, first run, update check | [020-APP_SHELL](docs/spec/features/020-APP_SHELL/FEATURE.md) |
| The config template, its language and preset language; extending the client through the template | [024-TEMPLATE](docs/spec/features/024-TEMPLATE/FEATURE.md) |
| Contract registry: protocol schemas, node sanitizing, build gate, warning codes | [025-CONTRACT_REGISTRY](docs/spec/features/025-CONTRACT_REGISTRY/FEATURE.md) |
| Directions: the routing targets vpn-N, direct-out, block | [026-DIRECTIONS](docs/spec/features/026-DIRECTIONS/FEATURE.md) |
| Debug API: local HTTP control surface for automation and diagnostics | [027-DEBUG_API](docs/spec/features/027-DEBUG_API/FEATURE.md) |
| Traffic profiler: per-app connection log, attribution, DNS trace | [028-TRAFFIC_PROFILER](docs/spec/features/028-TRAFFIC_PROFILER/FEATURE.md) |
| Localization: languages, English-as-key model, translation workflow | [029-LOCALIZATION](docs/spec/features/029-LOCALIZATION/FEATURE.md) |
| Tailscale: the phone as a node of your tailnet inside the VPN | [030-TAILSCALE](docs/spec/features/030-TAILSCALE/FEATURE.md) |

<details>
<summary><strong>Servers & Subscriptions</strong> — every proxy source in one place</summary>

Add servers by subscription URL, direct proxy link, WireGuard URI/INI, OpenVPN `.ovpn` profile, Amnezia `vpn://` link, raw sing-box JSON — a single outbound or a **whole config**, from which nodes, auto-select groups and detour chains are imported — or **Import from file…** (a local `.txt`/`.json`/`.conf`/`.ovpn`; a file with more than one node becomes a file-backed subscription). The smart-paste dialog auto-detects the format and previews the content. Enable/disable subscriptions without deleting them. Offline rehydrate — nodes are restored from the body cache on app restart.

- **17 protocols**: VLESS (incl. post-quantum ML-KEM-768 encryption), VMess, Trojan, Shadowsocks, Hysteria2, **TUIC v5**, **NaïveProxy**, **AnyTLS**, SSH, SOCKS, HTTP, WireGuard (incl. **AmneziaWG / AWG 2.0** — `awg://` URI, AmneziaWG `.conf`, **Amnezia `vpn://` links**, JSON), **MASQUE** (Cloudflare WARP — `masque://`, QUIC/HTTP-3), **TrustTunnel** (`tt://`), **OpenVPN** (`.ovpn` profiles), **OpenConnect** (FortiGate, Cisco AnyConnect, GlobalProtect, F5, Pulse, Juniper), **Tailscale** (a sing-box endpoint that joins your tailnet; the Tailscale preset gives each node its MagicDNS server and routes tailnet traffic to it by `preferred_by`, without fixed `.ts.net` rules or `100.64.0.0/10` routes)
- Formats: Base64, Xray JSON Array (incl. dialerProxy chains and every protocol in the array), plain text, sing-box JSON — outbound, array, whole config or array of configs, with groups and `detour` chains
- **Node deduplication** — one server listed several times across a subscription collapses into a single node
- **Auto nodes** — a provider's "Auto | Best server" entry arrives as one node with a pool inside: the row shows mode and contents (`🔀 [15/7]` — load balance, `🎯 [3]` — single fastest). You can build your own inside a folder: "Add auto node…" — membership by regex rule, by checkbox list, or "all servers in this folder"
- **Disable individual nodes** — a switch on every subscription node; the choice is bound to a stable node hash, so it survives updates, restarts and provider-side renames
- **Filters — subscription processing rules** — applied on import and on every update: conditions are `path operator value` (contains/equals/regex, Not, AND/OR), actions are **Disable** / **Enable** (the last matching rule wins, so "disable all → enable NL" works as a whitelist) / **Replace** (write a new value at a path, with `$1`, `$2`… backreferences from regex capture groups). The **Matches** tab shows what a rule will do before you save it
- **Inspect node** — tap a subscription node: the JSON tab (what actually goes into the config) and the Source tab (the raw subscription fragment it was built from); Source has a **Decode base64** checkbox for encoded bodies
- **Fetch identity** — User-Agent / HWID / device headers configurable per subscription (Default = global values, Custom = its own set); panels behind an HWID gate return real nodes instead of an "App not supported" placeholder
- **On update** — what to do when an update brings a new node set: rebuild the config only (default), rebuild and reload the core, or do nothing; it fires only when the node set actually changed
- **Test servers** — ping the nodes of a subscription or folder without starting the VPN; while the VPN is running you get an explicit "Stop VPN / Cancel" gate instead of misleading numbers measured through the live tunnel
- **File subscription** — a multi-node local file lives as a subscription badged `file`; **Edit source…** changes the URL or switches online↔file without re-creating it
- Per-subscription update interval (1–168 h), `profile-update-interval` header honored; optional "update disabled subscriptions too"
- Subscription row subtitle: `124 nodes · 🔄 24h · 🕐 3h ago · (2 fails)`; title fallback from `Content-Disposition` (RFC 5987)
- **Get WARP** — one-tap Cloudflare WARP (WireGuard or MASQUE), see below
- **Tailscale** — the phone joins your tailnet as a node, see below
</details>

<details>
<summary><strong>Get WARP</strong> — one-tap Cloudflare WARP, keys generated on-device</summary>

Tap **Get WARP** on the servers screen → a tunnel to Cloudflare is registered and added as a node. No copy-pasting configs from third-party generator sites.

- **Transport**: **WireGuard** (default) or **MASQUE** (CONNECT-IP over QUIC/HTTP-3, HTTP/2 fallback — often exits from a foreign IP and looks like plain HTTPS to DPI). For MASQUE you also pick h3/h2, SNI and idle/keep-alive.
- **On-device registration**: the private key is generated on the phone and never leaves it — only the public key is sent to Cloudflare (`api.devices.cloudflare.com`; `api.cloudflareclient.com` is the fallback when the first host is unreachable — both are listed in the app's `warp_endpoints.json` asset). WireGuard uses X25519, MASQUE uses ECDSA P-256. Third-party generator workers are not used: they hand out a server-generated private key.
- **Add Amnezia obfuscation** (WireGuard transport): masks the WARP handshake from DPI with junk traffic mimicking a QUIC-Initial (default) or SIP template; SNI, level and Jc/Jmin/Jmax live under *Advanced*. Enable it when plain WARP is throttled or blocked.
- **Persistent keepalive** — a field under *Advanced* (25 s by default): without it the carrier drops the NAT UDP mapping while the node is idle and the node silently dies.
- **Custom endpoint** — a manual `IP:port` under *Advanced*; for MASQUE, a port picked from the known-working list.
- **SCAN WARP** — the **Make experiment** button in the wizard creates an experiment folder: it generates a pool of WARP variants (WireGuard / AWG / MASQUE h2/h3) across Cloudflare address ranges and pings them; dead nodes disable themselves. Finds a working endpoint on your specific network without manual trial and error.
- **WARP+** (optional): paste a license key under *Advanced* to bind WARP+ (Argo Smart Routing). Empty = free WARP.
- **Idempotent**: re-tapping reuses the cached account instead of registering a new device; *Re-register* forces a fresh one.
- See [WARP spec](docs/spec/tasks/025F-warp-integration/spec.md)
</details>

<details>
<summary><strong>Tailscale</strong> — the phone as a node of your tailnet</summary>

**Add server → Tailscale** builds a `tailscale` endpoint: auth key, hostname, control URL. The node runs inside the core, the Tailscale app is not needed.

- **Preset «Tailscale networks»**, on by default, serves every Tailscale node in the config: tailnet addresses go through the node, tailnet names are resolved by the node's own MagicDNS. A node is excluded by its **Skip presets** switch.
- **Exit node**: a node with `exit_node` set is an ordinary exit and appears in Directions and auto-select. A node without it gives access to the tailnet only.
- **NETWORKS** on Home lists the nodes without an exit and shows their state: `running`, `sign-in needed`, `stopped`.
- **Network tab** of the node: state, sign in and log out, this device, devices of the tailnet, exit node choice, ping of a device with the path (direct or relay).
- See the specs: [Tailscale preset](docs/spec/tasks/578-tailscale-preset-template-for-each.md), [NETWORKS on Home](docs/spec/tasks/579-networks-pseudo-direction.md), [Network tab](docs/spec/tasks/581-tailscale-network-tab.md)
</details>

<details>
<summary><strong>Subscription auto-update</strong> — 7 triggers, hard gates against spam</summary>

Subscriptions refresh on their own without spamming providers. Every request is gated; nothing runs off the rails. With the app window closed, Android wakes the app about once an hour, and subscriptions and rule sets whose interval has passed are downloaded and the config rebuilt without opening the window — see [When subscriptions and rule sets update](docs/USER_GUIDE.md#subscriptions-sets-when-subscriptions-download-and-which-client-fetches-them).

- **Triggers**: app start · app resumed from background · 2 min after VPN connected · every hour · immediately on VPN disconnected · manual ⟳ (force) · hourly wake-up with the window closed (JobScheduler, only when something is due)
- **Gates**: `minRetryInterval=15min` (persists via `lastUpdateAttempt`), `maxFailsPerSession=5`, `10s ± 2s` between subscriptions, dedup flags against concurrent runs and double-clicks
- Crash-safe init sweep: a stuck `inProgress` on disk resets to `failed`
- Rebuilding the config **never** triggers HTTP — only local assembly from already-loaded nodes
- See [auto-update spec](docs/spec/tasks/027F-subscription-auto-update/spec.md)
</details>

<details>
<summary><strong>Home Screen</strong> — connect and manage nodes</summary>

One-tap VPN start/stop with an animated status chip. Pick a direction, sort nodes by ping/name/manual order, mass-ping every server. The traffic bar shows real-time speed, connection count and uptime.

- **Node row**: `[ACTIVE] PROTOCOL · · · 50MS` — protocol label from the outbound type, ping right-aligned and coloured by latency; subtitle `PROTOCOL · transport · security` (`VLESS·xhttp·TLS`, `WG·awg2`) shows what is inside a node without opening JSON
- **Auto nodes in the list** — the row shows mode and the live pool (`🔀 [15/7]` with country flags); the node detail screen understands urltest modes
- **⚠ dependency graph** — if a node with an ERR ping is the detour for other nodes or DNS servers, a ⚠ appears next to its name; tapping it opens the list of affected entries with the dependency path, plus a banner for the DNS branch
- **Per-direction ping** — each direction keeps its own measurements (test URL and timeout are per-direction); a node not yet tested in this direction shows the measurement from another one, dimmed and marked `~`
- **Filter workspace**: a filter panel with **Regex · Protocol · Subscribes · Settings** tabs plus active-filter summary chips; each category has its own `!` inversion; transport/security chip row (`tcp`/`ws`/`grpc`/`quic`/`xhttp` + `TLS`/`Reality`/`awg`…); filters are remembered per direction; regex is case-insensitive at every point
- **Tri-state detour filter**: show all / hide detours / detours only
- **Directions** — any number of route groups with tags of your choosing (add/rename/delete; `vpn-1` is undeletable), each with a regex node filter, an optional auto twin (`<tag>-auto`, Fastest or Load balance), an optional Include block and other directions listed above it
- **Empty state** — with zero servers the home screen shows a full-screen guide linking to Servers and to backup restore, instead of a dead Start button
- Custom sort order survives restart; long-press: Ping · Use this node · View JSON · Copy URI; "Share URL" without an intermediate dialog
</details>

<details>
<summary><strong>Quick Connect</strong> — toggle the VPN without opening the app</summary>

- **Quick Settings tile** — tap to toggle, with a live `Connected` / `Connecting…` subtitle. Add it via App Settings → General → Quick connect (system prompt on Android 13+).
- **Long-press the launcher icon** → **Toggle VPN**.
- **Notification actions** — **Stop** / **Reconnect** buttons right in the persistent notification; fully native, they work even when the UI process has been killed.
- The first run briefly flashes the app for the system VPN consent dialog (an Android API requirement); afterwards there is no UI flash. The tile survives an OOM-kill of the service and won't falsely claim "Connected".
</details>

<details>
<summary><strong>Routing</strong> — one unified rule model</summary>

Block ads, route Russian domains directly, send BitTorrent through a chosen direction, route per-app, match private subnets. Every user rule is a single model with all match fields in parallel (OR within a category, AND across them — the sing-box default rule formula).

- **4 tabs**: Directions · Presets (read-only catalog → Copy to Rules) · Rules (your registry) · Tunnel apps (OS-level split tunneling)
- **Match fields**: domain / domain_suffix / domain_keyword, ip_cidr, ports and port ranges, packages (per-app), application protocols (tls/quic/bittorrent/…), **traffic type tcp/udp/icmp** (e.g. UDP direct, TCP through the tunnel), ip_is_private and source_ip_is_private, **inbound** (packet arrived via TUN or via the local proxy), **network type** Wi-Fi / Cellular / Ethernet with **Metered networks only** and **wifi_ssid / wifi_bssid**, **Domain regex** and **Package name regex**, remote .srs rule-set
- **Traffic Processing** — a pinned preset at the top of the rule list holding the traffic pre-processing the rest of routing depends on: sniff, Hijack DNS and destination resolution. It cannot be disabled, deleted or moved — you change its settings inside the preset
- **Action** — a direction, direct or Reject; **Resolve only** (for rules with domains) only resolves and lets later rules pick the route
- **DNS & Resolve** section — Answer: Default (DNS Final) / **Dedicated server** (a paired DNS rule resolves the rule's domains) / **Fixed IP** (answers the rule's domains with given addresses, like a hosts entry); **Force IPv4 (drop AAAA)**; **Resolve before routing** with Strategy and the full sing-box resolve option set (DNS server, cache, TTL, client subnet, timeout)
- **Raw-JSON rule** — a rule can be written as a raw `route.rules` fragment for fields the form doesn't expose; syntax is validated as you type
- **SRS is cached locally** — first download via the ☁ icon or the rule's switch, the rule stays disabled until it is cached; afterwards the list is re-checked at its Check for updates interval 30 s after the app window opens and 30 s after the VPN connects while the window is on screen, and by the hourly wake-up with the window closed
- Drag-reorder, long-press → Delete with confirmation, dirty-aware save ("Discard changes?"), a View tab with the exact sing-box fragment
- Default traffic fallback (`route.final`)
- See [custom rules spec](docs/spec/tasks/030F-custom-routing-rules/spec.md), [rule-set cache spec](docs/spec/tasks/011F-local-ruleset-cache/spec.md)
</details>

<details>
<summary><strong>Load balancing</strong> — spread traffic across a pool of servers</summary>

A direction's **auto** group can do more than pick the single fastest node. Switch it to **Load balance** and it spreads new connections across a **pool** of N servers (round-robin), while keeping sessions sticky to their server so TLS/auth don't bounce between IPs.

- **Four modes** in the direction editor → *Include auto*: **Fastest** (`least_test`) — one best node by latency; **Load balance** (`round_robin`) — connections rotate across a fixed-size pool of live nodes; **Hold until failure** — the current node stays until it fails; **Priority failover** — the first live node in list order, back to a higher one once it recovers
- **Pool size** — how many nodes sit in the pool; **Pool tolerance** — `0` keeps the pool full (speed-agnostic), `>0` evicts slower nodes in favour of faster ones
- **Sticky session by** — chip row (`process` / `domain` / `source ip` / `dest ip` / `dest port`); a key like `process + domain` lands every connection of one app to one site on the **same** pool server. Clear all chips → pure rotation
- **View pool** — long-press the auto node → the live pool: `slot · node · delay`
- Built on the sing-box-lx core balancer (fixed slots, lazy health-check, slot-hash stickiness — no per-connection state)
- See the [balancer spec](docs/spec/tasks/208-urltest-balancer-round-robin.md)
</details>

<details>
<summary><strong>Wi-Fi-aware routing</strong> — different rules on different networks</summary>

Declare rules like *"on this Wi-Fi → direct"* persistently — no temporary hacks. `wifi_ssid` / `wifi_bssid` AND-combine with every other match field:

- `wifi_ssid: [HomeWiFi] → direct` — bypass the VPN at home
- `wifi_ssid: [OfficeWiFi] AND domain: [*.bank.com] → direct` — banking direct only on the office network
- `rule_set: [geosite-ru] AND wifi_ssid: [HomeWiFi] → ru-direct` — country-specific routing per Wi-Fi

The rule editor offers chips with **Add current** (read the live SSID), **Pick saved** (history of visited networks) and **Manual**; Android permission gates are wired in. Network history is recorded only if you opt in (App Settings → Diagnostics), a network is stored after ≥5 minutes on it, and the history is capped at 50 entries.

- See [Wi-Fi conditions spec](docs/spec/tasks/051-custom-rule-wifi-conditions.md), [feature highlight](docs/spec/tasks/051-wifi-aware-routing-guide.md)
</details>

<details>
<summary><strong>Chains of hops</strong> — a route through several servers as a source</summary>

A chain is a **third kind of source**, next to subscriptions and servers: an explicit route `you → hop 1 → hop 2 → destination`, emitted as one outbound of type `chain`. Chains sit in the common source list as equal rows — toggled, dragged and filtered like everything else.

**Chain vs detour** — a chain is a **route (a source)**; detour is a **property of one node** ("this server goes through that one"). Reach for a chain when the route itself is the thing you are building; reach for detour when a single server needs a relay in front of it.

- **Positions are in packet order** — `[0]` is the first hop from you. A position is a node, a group or a **direction**; a direction as a hop makes that step switchable on the fly
- **Rules of composition** — at least two positions; no empty, duplicate or self-referencing ones; a nested chain only at position 0; a reference only to a chain **declared above** in the list (the order is what rules out cycles)
- **The editor is the only gate** — `sing-box check` passes this class of error and `run` dies on it, so the form validates the core's start-time invariants before the config is ever built
- **Layered diagnostics** — a chain's node → Diagnostics: every hop with cumulative latency and its own price (`67 ms → 91 ms (+24) → 96 ms (+5)`). A hop's price is the difference between neighbouring layers, never a measurement of its own. A dead layer shows the core's error text and marks everything behind it "not reached"
- **Deleting a source cleans its positions** out of chains, with a visible counter; a chain that drops below two positions stops being emitted until repaired. A subscription refresh never touches positions
- **Field notes** — MASQUE placed after a TCP hop needs `vhttp: auto`; WireGuard behind a TCP hop requires a server that actually proxies UDP
- Requires core **sing-box-lx v1.14.0-lx.27** or newer (pinned at `v1.14.9-lx.54`)
</details>

<details>
<summary><strong>Detour</strong> — proxy chains ("go through")</summary>

One server reaches the internet through another: `you → A → B → internet`. Why: exit from the IP of a specific country through a fast nearby server, punch through a block on the server itself, or take a double hop for privacy.

- **One target picker** — a detour is assigned to a single server (Node Settings), to a whole subscription or folder (Settings tab), or to an individual folder member; the target can be another server, a member of the same folder, or a **direction**
- **Detour directions** — the "Use as detour" checkbox turns a direction into a switchable relay layer: the core decides which server inside it is used, and the direction stays available to rules and route final (⚙ in its name)
- **Chains** — A through B, B through C; inside a folder chains are built directly between members, and the chain preview is shown in subscription and folder settings
- **Cycle detector** — a closed loop stops the config build and names the culprits; tapping a culprit navigates to the owner of that node
- **⚠ dependency graph** — a dead node that others route through is flagged on the home screen (see Home Screen)
- **AmneziaWG over a WireGuard detour** works (the kernel guard was removed after end-to-end verification)
- The whole chain lives inside a single L×Box tunnel — this is not OS-level VPN-over-VPN and is cheaper in resources
</details>

<details>
<summary><strong>DNS</strong> — server groups, failure-tolerant resolution</summary>

A catalog of DNS servers (Cloudflare, Google, Yandex, Quad9, AdGuard, OpenDNS — UDP/DoT/DoH) plus custom ones via JSON. Every server picks the direction it travels through (**Outbound/detour**): DNS can go either direct or through the tunnel.

- **DNS groups** — several servers under one tag with a selection strategy: **Stable** (stick to a working one), **Fastest** (race, then stick to the winner), **Parallel** (race every query). You build your own in the DNS server editor: type **Group** next to UDP/TLS/HTTPS, members by checkbox, strategy, plus **Error TTL / Win TTL**. Member errors are remembered with a TTL, so a revived path returns on its own; a disabled member doesn't break the config (it is skipped at build time with a warning and returns when re-enabled). The list shows a `GROUP · mode · N` badge, and with the tunnel up you see the current target and each member's state (errors, RTT)
- **Shield DNS** — the default on a fresh install: the `dns_shield` group spanning five providers, three transports (UDP/DoT/DoH) and two paths (direct and through the VPN) — no single failure takes resolution down
- **ru-DNS over three paths** — the "Ru internet segment" preset resolves ru domains through the `dns_ru` group (UDP via the preset's direction, DoT via `vpn-1`, DoH direct): a dead node in the direction no longer hangs ru sites
- **Group trace in the profiler** — a DNS event shows which group handled the query, which member answered and with what RTT
- **DNS Rules** — a separate reorderable list: your own rules (**Add user rule**, a `dns.rules` JSON fragment), rules from enabled presets and from the template, and mirrors of routing rules' DNS blocks — grouped together and edited on the parent rule's side
- DNS Final and Default Domain Resolver — the app-facing resolver and the core's internal resolver are set separately
</details>

<details>
<summary><strong>DPI bypass</strong> — tricks against blocking</summary>

Three orthogonal tricks — combinable on the same outbound.

- **TLS Fragment** — splits ClientHello over TCP segments
- **TLS Record Fragment** — splits the handshake into multiple TLS records
- **Mixed-case SNI** — randomises `server_name` case (`WwW.gOoGle.CoM`); bypasses naive exact-match DPI used by regional providers (per RFC 6066 the field is case-insensitive, so server behaviour doesn't change). Ineffective against GFW-class filtering
- All tricks apply to the first hop only (inner hops are inside the tunnel, local DPI can't see them)
- See [DPI bypass spec](docs/spec/tasks/020F-security-and-dpi-bypass/spec.md), [SNI obfuscation spec](docs/spec/tasks/028F-antidpi-sni-obfuscation/spec.md)
</details>

<details>
<summary><strong>Haptic feedback</strong> — vibration on VPN events</summary>

Short vibration on VPN transitions, errors and taps. Respects the Android system Touch feedback setting.

- Tap Start/Stop → light tick; connected → medium impact; user disconnect → light
- Revoked / heartbeat fail (first only, not per tick) → heavy
- Auto triggers don't vibrate; a 100 ms throttle prevents spam
- Toggle in App Settings → Feedback (default **on**)
</details>

<details>
<summary><strong>Speed Test</strong> — measure your connection</summary>

Built-in speed test with 10 servers worldwide. Per-server ping measures latency to the actual download server. Parallel download streams, upload test, session history.

- Servers: Cloudflare, Hostkey (5 cities), Selectel, Tele2, OVH, ThinkBroadband
- Configurable streams (1/4/10), upload method per server
- Session history with server name
</details>

<details>
<summary><strong>Statistics & Connections</strong> — see what's happening</summary>

Three tabs: **Stats** (real-time traffic per direction with expandable cards) · **Conns** (live connections) · **Profiler** (recording of every connection and DNS resolve).

- Every connection shows host, protocol, matched rule, traffic, duration, proxy chain and the owning app with its launcher icon; individual connections can be closed
- **Detail sheet** — tap a connection → full metadata plus **Copy JSON** for bug reports
- **Stuck one-way connections** — TCP with traffic in one direction only (↑>0, ↓0) is highlighted with a **One-way** badge — a common sign of blocking
- **Profiler** — system-wide recording: every TCP/UDP open and DNS resolve on the device in real time; filters by event kind / app / domain-IP; aggregation by domain or IP with CNAME chains, outbounds and bytes; issue detection (`dnsTimeout`, `tcpReset`); short-connection duration taken from core timestamps
- **DNS health detector** — a running monitor of resolve failure rates with a decisions banner
- DNS group trace in DNS event details
</details>

<details>
<summary><strong>Diagnostics</strong> — Debug screen, crash reports, pprof</summary>

Side menu → **Debug**, four tabs.

- **Log** — app and core log; a live verbose switch lifts the TRACE/DEBUG filter without a restart
- **Crashes** — core crash reports: the Go trace is saved to a file (it never reaches logcat — stderr goes to `/dev/null` on Android), and a banner appears on the home screen after a crash; the archive ships with "Share dump"
- **OOM** — snapshots from the core's memory watchdog: memstats, log and the config at trigger time; view, share, purge
- **Profiling** — Go pprof pulled from the live core on-device: CPU (10 s), Heap inuse, Allocations, Goroutines; `.pb` files open with `go tool pprof`
- **Self-healing** — if the previous run ended in a core crash, the app resets the core's caches before the next start (a corrupted `cache.db` is a common "crashes immediately" cause); configs and settings are left untouched
- The reason a start failed is in `last_start_error` (Debug API)
- For scripted diagnostics — the [Debug API](docs/api/debug-api-reference.md): an HTTP control surface (subscription and rule CRUD, start/stop, config, logs, profiler)
</details>

<details>
<summary><strong>VPN Settings</strong> — tune the engine</summary>

Three tabs:

- **Mode** — **VPN** (system-wide tunnel, default) / **Local proxy** (no tunnel: a local HTTP+SOCKS proxy that apps are pointed at manually; the Android VPN slot stays free, so it coexists with another VPN) / **VPN + Proxy** (both at once). The proxy port is configurable; reachable from this device only or from the LAN — the LAN variant strictly requires password auth. Tunnel and proxy traffic can be told apart by the rules' inbound matcher. `Allow VPN bypass`, `Keep VPN on exit` and `System HTTP proxy` live here too
- **System** — **Memory limit**: a threshold for the core's own memory (Go runtime), Auto = no threshold, or 200–768 MB, applied to the running core at once; **Tunnel sleep mode** (`never` / `lazy` Doze-only / `always` screen-off)
- **Core** — sing-box engine settings as cards: General, Network (incl. Align MTU to the path), TUN (incl. **Bypass the tunnel** CIDR list and Split default route), TLS Fragmentation (servers without a detour), **Sniff guard** (hides the first handshake packet from relays that redirect by SNI), **WireGuard** (Suspend idle tunnels 30 s / Suspend active-route tunnels 5 min, lazy build, built tunnels limit), QUIC (MASQUE idle timeout)

All changes autosave. URLTest parameters for auto node selection. The permissions block (Battery / Notifications / Location / Wi-Fi) lives in App Settings → Diagnostics.
</details>

<details>
<summary><strong>Config Editor</strong> — for power users</summary>

View and edit the raw sing-box JSON config. The editor is line-based: only visible lines are highlighted, line numbers are shown, and configs hundreds of kilobytes long no longer freeze the UI or the keyboard; JSON5 syntax errors on save are reported with coordinates. Configs above 1 MB open read-only with a hint (Share → external editor → Load from file). Save, paste from clipboard, load from file, share.
</details>

<details>
<summary><strong>App Settings</strong></summary>

- **Language** — System default / English / Русский; switches instantly, and native surfaces (notification shade, Quick Settings tile, launcher shortcuts) are translated too. Technical surfaces (logs, Debug API, automation events) stay English by design
- Theme: System / Light / Dark
- Auto-start VPN on boot; keep the tunnel alive when the app is closed
- **Auto-restart VPN on settings change** — no manual "Restart"; the "restart VPN" banner is checked against the *running* core and won't appear when there is nothing to apply
- **First-run wizard** — onboarding: notifications → battery optimization → Quick Settings tile
- **Battery optimization** and **App info (OEM power settings)** — status plus shortcuts into the system whitelists
- **Auto-ping after connect** — ping the active direction 5 s after the VPN comes up
- **Interrupt connections on switch** — drop the group's connections when you switch nodes so traffic moves immediately (default off); re-selecting the already-active node is a no-op
- Haptic feedback, Quick connect, Backup & restore (a snapshot of subscriptions, directions, chains, rules and settings, with a preview before restoring)
</details>

---

## Supported Protocols

| Protocol | URI scheme | Transport |
|----------|-----------|-----------|
| VLESS | `vless://` | TCP, WebSocket, gRPC, H2, HTTPUpgrade, **XHTTP**, REALITY; post-quantum **ML-KEM-768** encryption (`mlkem768x25519plus`) |
| VMess | `vmess://` (v2rayN base64) | TCP, WebSocket, gRPC, H2, HTTPUpgrade, **XHTTP** |
| Trojan | `trojan://` | TCP, WebSocket, gRPC |
| Shadowsocks | `ss://` (SIP002 + legacy + SS2022) | TCP, UDP, SIP003 plugins |
| Hysteria2 | `hy2://` / `hysteria2://` | QUIC, Salamander obfs |
| **TUIC v5** | `tuic://` | QUIC, BBR/CUBIC/NewReno, zero-RTT |
| **NaïveProxy** | `naive+https://` | Real Chrome TLS via cronet, `extra-headers` |
| **AnyTLS** | `anytls://` | TLS (incl. REALITY, uTLS, ALPN), idle sessions |
| SSH | `ssh://` | TCP, host key / password / private key |
| SOCKS | `socks://` / `socks5://` | TCP, auth |
| HTTP | `proxy-http://` / `proxy-https://` | TCP (CONNECT), auth; TLS with `proxy-https://` |
| WireGuard / **AmneziaWG** | `wireguard://`, `awg://`, INI / `.conf`, **Amnezia `vpn://`** | UDP, multi-peer, **AWG 1.x/2.0 obfuscation** (jc/jmin/jmax, s1–s4, h1–h4 incl. **`N-M` ranges**, i1–i5), auto-MTU 1280 |
| **MASQUE** (Cloudflare WARP) | `masque://` | QUIC / HTTP-3 (RFC 9484 CONNECT-IP), HTTP/2 fallback, ECDSA P-256 pinning |
| **TrustTunnel** (AdGuard) | `tt://` | HTTP/2 or HTTP/3 (QUIC) over TLS, Basic auth; the link may carry a self-signed certificate |
| **OpenVPN** | `.ovpn` profile, form, sing-box JSON | UDP or TCP, TUN only; tls-auth, tls-crypt, tls-crypt-v2 |
| **OpenConnect** | form, sing-box JSON | TLS, DTLS; FortiGate, Cisco AnyConnect, GlobalProtect, F5, Pulse, Juniper gateways |
| **Tailscale** | sing-box JSON, wizard | WireGuard mesh, MagicDNS, exit node, DERP relays |

**XHTTP** is a native transport (Xray splithttp: `mode` auto/packet-up/stream-up/stream-one) with the full client-side param set: session/seq/uplink placements (path/query/header/cookie), keys, upload method, X-Padding obfs mode (`repeat-x`/`tokenish`) and packet-up tuning — read both from flat query params and from the `extra` (URL-encoded JSON) parameter. Works with TLS and Reality, incompatible with XTLS-Vision (protocol limitation).

See [Protocol Documentation](docs/PROTOCOLS.md) for full URI format details and sing-box mapping.

---

## Architecture

Specifications live in [`docs/spec/`](docs/spec/README.md): black-box features in `features/`, implementation history in `tasks/`.

L×Box is built around a **3-layer parser/builder pipeline**:

```
UI / Controller
  │
  ▼
parseFromSource(source)  ← HTTP fetch + body_decoder + typed parser
  │                         returns: List<NodeSpec>, meta, rawBody
  ▼
ServerList (sealed)      ← SubscriptionServers | UserServer
  │ .build(ctx)            applies tagPrefix, detour policy, allocateTag
  ▼
buildConfig(lists, settings)  ← template + post-steps (DPI, DNS, rules)
  │                              returns: BuildResult{ config, validation, warnings }
  ▼
sing-box JSON
```

- **Bundled core** — [sing-box-lx](https://github.com/Leadaxe/sing-box-lx), a fork of the sing-box 1.14 branch with its own extensions: AmneziaWG 2.0, native XHTTP, the round-robin load balancer, idle-suspend for unreachable tunnels, a MASQUE / CONNECT-IP outbound, DNS groups, access to the running core's config, and crash/OOM reporting. The control channel runs over libbox `CommandClient` (no Clash API, no open port). The exact version is pinned in [`app/android/libbox.version`](app/android/libbox.version); the AAR is fetched from the fork's GitHub Releases by `scripts/fetch-libbox.sh` with SHA256 verification
- **Sealed `NodeSpec`** — typed protocol models, polymorphic `emit(vars)` / `toUri()` (round-trip invariant)
- **`EmitContext`** — passes template vars into per-node emit
- **`ValidationResult`** — typed issues: dangling refs, empty urltest, invalid selector default

See [Architecture](docs/ARCHITECTURE.md) for the full picture.

---

## Development

Spec-driven development — feature specifications document every capability.
Full documentation map: **[docs/README.md](docs/README.md)**.

| Document | Description |
|----------|-------------|
| [Documentation index](docs/README.md) | Full map of all docs — start here |
| [Support the project](docs/DONATE.md) | Ways to support: GitHub Sponsors, cryptocurrency, and how to help without money |
| [User Guide](docs/USER_GUIDE.md) | How it works: traffic stages, directions, chains, detour, DNS — not about code, about the logic. Plus recipes: sharing the VPN over Wi-Fi via proxy, pairing with ByeDPI, and a regex reference |
| [Automation](docs/AUTOMATION.md) | Automate L×Box from Tasker / MacroDroid via the Public Intent API (broadcast commands + events, Wi-Fi triggers) |
| [Debug API](docs/api/debug-api-reference.md) | Full HTTP control/diagnostics surface (subscriptions & rules CRUD, start/stop, config, logs, profiler) |
| [Security](docs/SECURITY.md) | Threat model — traffic-leak protection, local attack surface, on-device secrets |
| [Protocol Reference](docs/PROTOCOLS.md) | URI formats, parameters, sing-box mapping |
| [Architecture](docs/ARCHITECTURE.md) | 3-layer pipeline, data flows, native bridge |
| [Build](docs/BUILD.md) | Build instructions, CI, APK signing, local-build marker |
| [Development Guide](docs/DEVELOPMENT_GUIDE.md) | Principles, testing, spec organisation |
| [Changelog](CHANGELOG.md) | Release history |
| [Release Notes](docs/releases/) | Detailed per-version notes (EN + RU) |

### Local build

```bash
./scripts/build-local-apk.sh
```

The script wraps `flutter build apk --release` with `--dart-define`s that embed git describe info. The About screen shows a pink **🧪 LOCAL BUILD · N commits since vX.Y.Z** badge to distinguish it from CI builds.

---

## Security

- **TUN inbound only by default** — no proxy ports are opened on localhost until proxy mode is explicitly enabled; LAN access to the proxy always requires auth
- **Control channel** — libbox `CommandClient` in-process (no networked Clash API, no open port or secret)
- **VPN Service** is not exported (`android:exported="false"`)
- More in [SECURITY.md](docs/SECURITY.md)

---

## License

L×Box is licensed under the [GNU General Public License v3.0](LICENSE).

Commercial licensing from Leadaxe may be available for **Leadaxe's own code in L×Box**. Note that L×Box links against [`libbox`](https://github.com/Leadaxe/sing-box-lx) (sing-box, GPLv3), so any compiled L×Box build remains under GPLv3 regardless — a Leadaxe-only commercial license cannot authorize embedding L×Box into a proprietary product. Scope and limits: [LICENSING.md](LICENSING.md). Inquiries: [ledaxe@gmail.com](mailto:ledaxe@gmail.com).
