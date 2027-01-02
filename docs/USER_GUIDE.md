# L×Box — how it works

A user guide: what is what, and what each part is responsible for. Not about the
code — about the logic and the order in which to set things up.

> Русская версия: [USER_GUIDE.ru.md](USER_GUIDE.ru.md)

> First time with L×Box: the setup takes seven steps —
> [Setting up from scratch](#setting-up-from-scratch). When something does
> not work: [Common problems](#common-problems-symptom-cause-action).

> Advanced tools — Lock config, Raw JSON rules, import rules, Debug API,
> Automation API, mixins — are described in the
> [Advanced user guide](ADVANCED_USER_GUIDE.md).

## Contents

- [What is what](#what-is-what)
- [Traffic passes four stages](#traffic-passes-four-stages)
- [Operating mode: tunnel, local proxy or both](#operating-mode-tunnel-local-proxy-or-both)
- [1. Tunnel apps decides which apps enter L×Box](#1-tunnel-apps-decides-which-apps-enter-lbox)
  - [Allow VPN bypass lets apps go past the tunnel](#allow-vpn-bypass-lets-apps-go-past-the-tunnel)
- [Setting up from scratch](#setting-up-from-scratch)
- [Servers come from three sources: server, subscription, folder](#servers-come-from-three-sources-server-subscription-folder)
  - [Standalone server — one entry added by hand](#standalone-server--one-entry-added-by-hand)
  - [Subscription — a provider's server list that updates itself](#subscription--a-providers-server-list-that-updates-itself)
  - [A link on a page adds a subscription or a server](#a-link-on-a-page-adds-a-subscription-or-a-server)
  - [Folder — a group of servers assembled by hand](#folder--a-group-of-servers-assembled-by-hand)
  - [Auto node — one list entry with a pool of servers inside](#auto-node--one-list-entry-with-a-pool-of-servers-inside)
  - [Servers carry traffic only through directions](#servers-carry-traffic-only-through-directions)
  - [The subscription screen has four tabs: Nodes, Settings, Source, Filters](#the-subscription-screen-has-four-tabs-nodes-settings-source-filters)
  - [Replace with a group folds a subscription or folder into one group](#replace-with-a-group-folds-a-subscription-or-folder-into-one-group)
- [2. Directions sets the exits](#2-directions-sets-the-exits)
  - [Interrupt connections on switch — two checkboxes for two events](#interrupt-connections-on-switch--two-checkboxes-for-two-events)
- [3. Rules sets exceptions and the default exit](#3-rules-sets-exceptions-and-the-default-exit)
  - [A rule fires when all its conditions match](#a-rule-fires-when-all-its-conditions-match)
  - [Rules move to another device as a file or a link](#rules-move-to-another-device-as-a-file-or-a-link)
  - [Presets — a catalog of ready-made rules to copy into Rules](#presets--a-catalog-of-ready-made-rules-to-copy-into-rules)
  - [DNS & Resolve decides how a rule's domains resolve](#dns--resolve-decides-how-a-rules-domains-resolve)
  - [Raw JSON and the View tab cover fields the form lacks](ADVANCED_USER_GUIDE.md#raw-json-and-the-view-tab-cover-fields-the-form-lacks)
- [4. DNS decides which server resolves each name](#4-dns-decides-which-server-resolves-each-name)
  - [Group and Shield DNS combine several servers under one tag](#group-and-shield-dns-combine-several-servers-under-one-tag)
  - [DNS Rules assign a DNS server to a domain](#dns-rules-assign-a-dns-server-to-a-domain)
- [Detour sends a server to the internet through another server](#detour-sends-a-server-to-the-internet-through-another-server)
  - [Detour is set on a server, subscription or folder](#detour-is-set-on-a-server-subscription-or-folder)
  - [Handshake detour opens WARP through a jump server](#handshake-detour-opens-warp-through-a-jump-server)
  - [Detours form a chain but not a loop](#detours-form-a-chain-but-not-a-loop)
  - [A direction with Use as detour serves as a switchable intermediate server](#a-direction-with-use-as-detour-serves-as-a-switchable-intermediate-server)
  - [The whole detour chain runs inside one tunnel](#the-whole-detour-chain-runs-inside-one-tunnel)
  - [Statistics shows which servers a connection went through](#statistics-shows-which-servers-a-connection-went-through)
  - [A node with a ping error flags its dependents with ⚠](#a-node-with-a-ping-error-flags-its-dependents-with-)
  - [The Dependents tab shows who goes out through the node](#the-dependents-tab-shows-who-goes-out-through-the-node)
  - [The Diagnostics tab sends a test request through one node](#the-diagnostics-tab-sends-a-test-request-through-one-node)
  - [Path MTU on the direct node tells which MTU to set on a tunnel](#path-mtu-on-the-direct-node-tells-which-mtu-to-set-on-a-tunnel)
- [Hop chains — a route you build yourself](#hop-chains--a-route-you-build-yourself)
  - [A chain builds a route; a detour adds an intermediate server in front of one server](#a-chain-builds-a-route-a-detour-adds-an-intermediate-server-in-front-of-one-server)
  - [Positions follow packet order](#positions-follow-packet-order)
  - [The editor refuses to save a chain that breaks four rules](#the-editor-refuses-to-save-a-chain-that-breaks-four-rules)
  - [One server or direction has one path through chains](#one-server-or-direction-has-one-path-through-chains)
  - [A chain replaces the detour of a server past position 1](#a-chain-replaces-the-detour-of-a-server-past-position-1)
  - [The Diagnostics tab shows which hop breaks the chain](#the-diagnostics-tab-shows-which-hop-breaks-the-chain)
  - [A chain needs a recent core and compatible hops](#a-chain-needs-a-recent-core-and-compatible-hops)
- [IPv6 in the tunnel is off; turn it on only if your network supports it](#ipv6-in-the-tunnel-is-off-turn-it-on-only-if-your-network-supports-it)
- [VPN Settings configures the core and the tunnel, not servers and routes](#vpn-settings-configures-the-core-and-the-tunnel-not-servers-and-routes)
  - [System controls core memory and tunnel sleep](#system-controls-core-memory-and-tunnel-sleep)
  - [Core passes settings to the sing-box core](#core-passes-settings-to-the-sing-box-core)
  - [Mode selects the operating mode and tunnel options](#mode-selects-the-operating-mode-and-tunnel-options)
- [App Settings controls the app's behavior, not the traffic path](#app-settings-controls-the-apps-behavior-not-the-traffic-path)
  - [General controls VPN startup and update checks](#general-controls-vpn-startup-and-update-checks)
  - [Appearance changes the theme, layout and language](#appearance-changes-the-theme-layout-and-language)
  - [Subscriptions sets when subscriptions download and which client fetches them](#subscriptions-sets-when-subscriptions-download-and-which-client-fetches-them)
  - [Diagnostics shows Android permissions and turns on debugging](#diagnostics-shows-android-permissions-and-turns-on-debugging)
  - [Automation opens the VPN to commands from other apps](ADVANCED_USER_GUIDE.md#automation-opens-the-vpn-to-commands-from-other-apps)
- [The app runs as two processes: the window and the VPN](#the-app-runs-as-two-processes-the-window-and-the-vpn)
- [Common problems: symptom, cause, action](#common-problems-symptom-cause-action)
- [If something goes wrong — where to look](#if-something-goes-wrong--where-to-look)
- [Speed Test measures speed to a test server over the current route](#speed-test-measures-speed-to-a-test-server-over-the-current-route)
- [Config Editor edits the core config until the next rebuild](#config-editor-edits-the-core-config-until-the-next-rebuild)
  - [Mixins keep your edits through rebuilds](#mixins-keep-your-edits-through-rebuilds)
  - [Lock config pins a manual config](ADVANCED_USER_GUIDE.md#lock-config-pins-a-manual-config)
- [Recipes](#recipes)
  - [Share the VPN with other devices over Wi-Fi](#share-the-vpn-with-other-devices-over-wi-fi)
  - [ByeDPI and other local proxies connect as an ordinary server](#byedpi-and-other-local-proxies-connect-as-an-ordinary-server)
  - [Double hop: the last server does not see your IP](#double-hop-the-last-server-does-not-see-your-ip)
  - [A service closed in your country goes through its own direction](#a-service-closed-in-your-country-goes-through-its-own-direction)
  - [SIP calls through your own WireGuard need the same address in TUN](#sip-calls-through-your-own-wireguard-need-the-same-address-in-tun)
- [Get WARP adds a server without a subscription](#get-warp-adds-a-server-without-a-subscription)
- [A Tailscale node adds the phone to your Tailscale network](#a-tailscale-node-adds-the-phone-to-your-tailscale-network)
  - [Devices shows how the phone is connected to each device](#devices-shows-how-the-phone-is-connected-to-each-device)
- [The server list filters, labels and copies servers as links](#the-server-list-filters-labels-and-copies-servers-as-links)
  - [Ping is a request through the node, not a TCP check](#ping-is-a-request-through-the-node-not-a-tcp-check)
- [Regular expressions (regex)](#regular-expressions-regex)
  - [The ! toggle negates the whole pattern](#the--toggle-negates-the-whole-pattern)
  - [Patterns use JavaScript syntax](#patterns-use-javascript-syntax)
  - [Examples by task](#examples-by-task)
  - [Lookahead and lookbehind negate part of a condition](#lookahead-and-lookbehind-negate-part-of-a-condition)
  - [The filter ignores case and matches anywhere in the name](#the-filter-ignores-case-and-matches-anywhere-in-the-name)
- [AI chat: an assistant sets up the app and finds problems](#ai-chat-an-assistant-sets-up-the-app-and-finds-problems)
- [The L×Box chat: news and messages to us](#the-lbox-chat-news-and-messages-to-us)
- [Quick connect: the VPN turns on without opening the app](#quick-connect-the-vpn-turns-on-without-opening-the-app)
- [Automation: the VPN turns on by events](ADVANCED_USER_GUIDE.md#automation-the-vpn-turns-on-by-events)
- [App language](#app-language)
- [Workspaces — named sets of settings](#workspaces--named-sets-of-settings)
- [Backup moves settings to another device](#backup-moves-settings-to-another-device)
  - [Export saves the chosen categories to a file](#export-saves-the-chosen-categories-to-a-file)
  - [Import shows the file's contents before applying](#import-shows-the-files-contents-before-applying)
  - [Set up a TV from your phone](#set-up-a-tv-from-your-phone)
  - [Transfer to desktop moves the shared part of settings to the desktop launcher](#transfer-to-desktop-moves-the-shared-part-of-settings-to-the-desktop-launcher)

---

## What is what

The terms people mix up most often:

| Term | In one line |
|---|---|
| Server | A single exit point you can connect to. One server can belong to several directions. |
| Subscription / folder | A source of servers: a provider's list (subscription) or one built by hand (folder). On their own they carry no traffic until their servers land in a direction. |
| Auto node | One list entry that holds a pool of servers and selects between them automatically. |
| Direction | A set of servers built for a task: it picks servers with a filter and switches between them. L×Box splits traffic across directions. |
| Hop chain | A route through several servers in order: "you → hop 1 → hop 2 → destination". A source, like a subscription, not a group. |
| Tunnel apps | Which phone apps enter L×Box. |
| Detour | A setting of a server, subscription or folder: exit through another server. Other clients call the same thing a jump server, relay or chain. Not a separate server and not a direction. |
| Rules (routing / DNS) | Exceptions: which traffic goes to which direction and which DNS resolves it. |

---

## Traffic passes four stages

App traffic passes four stages, and each answers its own question:

```
   Apps on the phone
            │
            ▼
 ┌─────────────────────────┐
 │ 1. Tunnel apps          │   Which apps enter L×Box.
 │                         │   Anything left out goes direct, as without a VPN.
 └─────────────────────────┘
            │  (traffic of admitted apps)
            ▼
 ┌─────────────────────────┐
 │ 2. Directions           │   Which directions exist: the exits
 │                         │   and the servers behind each one.
 └─────────────────────────┘
            │
            ▼
 ┌─────────────────────────┐
 │ 3. Rules                │   Which domain or app goes to which direction;
 │    (Default traffic)    │   the rest goes by default: a direction,
 │                         │   direct or block.
 └─────────────────────────┘
            │
            ▼
   Direction (server) · direct · block
            │
            ▼
 ┌─────────────────────────┐
 │ 4. DNS                  │   How site names turn into IP addresses.
 └─────────────────────────┘
```

The stages do not replace one another: an app left out of L×Box at the first
stage never reaches Directions, Rules or DNS.

---

## Operating mode: tunnel, local proxy or both

The **Mode** setting decides how traffic reaches L×Box: through the system
tunnel, through a local proxy or through both at once. Where: VPN Settings →
Mode. Three options:

| Option | What it does |
|---|---|
| **VPN** (default) | L×Box takes the Android VPN slot and receives all app traffic. This guide describes this mode. |
| **Proxy** | No tunnel and no key icon. L×Box starts a local proxy, and only apps with the proxy set by hand send traffic to it. The Android VPN slot stays free: the mode coexists with another VPN app. |
| **VPN + Proxy** | The tunnel and the proxy port at the same time. |

You configure the proxy on the same tab, with four options:

| Option | Default | What it does |
|---|---|---|
| Local proxy protocol | Mixed | Mixed — HTTP and SOCKS5 on one port; HTTP only; SOCKS5 only. |
| Listen address | `127.0.0.1` | `127.0.0.1` — the proxy is reachable from this device only; `0.0.0.0` — from the whole local network: a TV or a second phone goes out through L×Box on this phone. |
| Listen port | `2080` | The proxy port. |
| Require auth | off | Username and password from the Proxy username and Proxy password fields. With any Listen address other than `127.x`, it is on and cannot be turned off. |

In the proxy modes Tunnel apps has no effect: the tab controls the tunnel only,
and the proxy receives traffic from the apps configured to use it. In routing
rules the INBOUND condition separates tunnel traffic from proxy traffic.

---

## 1. Tunnel apps decides which apps enter L×Box

The **Tunnel apps** tab decides which phone apps come under L×Box control.
Where: Routing → Tunnel apps. Three modes:

| Mode | What it does |
|---|---|
| **Off** (default) | All apps go through L×Box. |
| **Allow-list** | Only the selected apps go through L×Box; the rest go direct. |
| **Deny-list** | All apps go through L×Box except the selected ones. |

An app left out of L×Box (not in the Allow-list, or in the Deny-list) goes out
directly, as without a VPN; L×Box does not see it, and Rules do not apply to it.
Statistics shows only connections that pass through L×Box. With an
Allow-list, the direct traffic of apps outside the list is missing from
Statistics; the direct connections of listed apps, sent to direct by a rule,
are there.

The app picker hides system apps; ⋮ → **Show system apps** shows them. In
Proxy mode there is no tunnel, and the list has no effect. Android reads the
list when it creates the tunnel, so a change applies after a VPN restart.

A row in the app picker and in the Tunnel apps list reads `package · UID n`.
Android lets several packages share one UID, and both the core and Android's
per-app VPN tell apps apart by UID, not by package. A choice of one package
therefore applies to every package with its UID. Such a row carries the line
`Shared with N other apps — they are routed together`; a tap on it lists
those apps. The other packages of the group are not ticked in the list.

L×Box itself does not need to be in the Allow-list: its service connections and
DNS go past the tunnel over the physical network, and the entry changes
nothing. If the VPN started working after you added L×Box to the Allow-list,
the entry did not fix it; Default traffic, changed at the same time, did.

### Allow VPN bypass lets apps go past the tunnel

This setting allows apps to go out to the network past the tunnel if they ask
the system for it themselves. Banking clients, carrier apps and dialers with
VoLTE/VoWiFi behave this way: under a VPN they stop working; with this
permission they work again, but the privacy of their traffic is no longer
guaranteed.

Where: VPN Settings → Mode → Tunnel options → **Allow VPN bypass**; the switch
is visible in the VPN and VPN + Proxy modes. Off by default: a strict tunnel,
all admitted traffic goes through the VPN, and an app cannot get around it. On:
an app that asks Android (ConnectivityManager) for the physical network itself
goes out past the tunnel. After switching, restart the VPN.

The switch is a permission, not a route: by itself it moves no app past the
tunnel; only apps that can do this go around it. A Deny-list, by contrast,
forces the selected apps out of the VPN, whatever the app.

| Situation | What to choose |
|---|---|
| Take a specific app out of the VPN regardless of its behaviour | Deny-list |
| The app conflicts with a VPN on its own and can request a bypass | Allow VPN bypass |

---

## Setting up from scratch

Sections open from the side menu: swipe from the left edge or tap the ≡ icon
on the home screen. Servers holds servers, subscriptions and folders; Routing
holds directions, rules, DNS and Tunnel apps.

1. A source of servers. Servers → add the source that fits the situation:
   - one config — a standalone server: link, QR or file;
   - a provider's link — a subscription by URL, updates itself;
   - your own set of servers — a folder.

   Without a subscription, Get WARP provides a working server (see below).
2. **Directions** (Routing → Directions). To send all traffic through the
   tunnel by default, check that Default traffic = VPN: Routing → Rules, the
   last row.
3. **Tunnel apps** (Routing → Tunnel apps), optional. Off — all apps go through
   L×Box; Allow-list — only the selected ones.
4. **Rules** (Routing → Rules). Exceptions: ads → Block, local domains →
   Direct; ready-made sets are in Presets.
5. **DNS** (Routing → DNS). The default is the Shield DNS group, which survives
   the failure of any single resolver. Change anything here only if you need
   strictly encrypted DNS or your own resolvers.
6. Detour, optional. Set an exit through a chain of servers in the settings of
   a server, subscription or folder (see the detour section).
7. **Start** on the home screen. The VPN connects, and the button changes to
   Stop.

---

## Servers come from three sources: server, subscription, folder

The **Servers** screen gathers every place the app gets servers from. Where:
≡ → Servers (the menu label reads Subscriptions & proxy). There are three
sources; they look alike but behave differently:

| Source | What it is | Servers | Updates | When to create |
|---|---|---|---|---|
| Standalone server | One server added by hand | 1 | Never: the entry is static | You have one config |
| Subscription | A provider's list of servers behind a link | Many | On its own, on a schedule, or via Update | You have a link from a provider |
| Folder | A group of servers assembled by hand under one name | As many as you put in | Never: you manage the contents | A set of your own `.conf` and `.ovpn` files and links you want to keep together: "my Mullvad" |

Sources do not touch the traffic stages: they only supply servers, and
directions carry the traffic (section below).

### Standalone server — one entry added by hand

You add a standalone server by link (`vless://…`, `vmess://…`, `wg://…`),
QR code or file. It has nothing to update: the entry is static.

Links the app reads: `vless`, `vmess`, `trojan`, `ss`,
`hysteria2`/`hy2`, `tuic`, `anytls`, `ssh`, `masque`, `socks`/`socks5`,
`proxy-http`/`proxy-https`, `naive+https`/`naive+quic`, `wireguard`/`wg`,
`awg`/`amneziawg`, TrustTunnel `tt://` and Amnezia `vpn://`. WireGuard
`.conf` files, OpenVPN `.ovpn` profiles and sing-box or Xray JSON go in as
text or a file. Service
lines such as `happ://routing/…` in a subscription are skipped. Other
schemes are rejected with a note on the entry. A uTLS fingerprint like
`hellochrome_120` is shortened to `chrome`; an unknown one becomes `chrome`
with a warning.

A WireGuard entry of an Xray config that dials through a `freedom` entry with
`settings.noises` (the config of the WARP generator, for example) becomes a
node with AmneziaWG fields: fixed `hex` packets become `i1`…`i5`, random
packets become `jc`, `jmin` and `jmax`. Delays and text noise have no
AmneziaWG counterpart, and the node says so in a note; values outside the
AmneziaWG limits are left out with a warning. Such a server keeps the entries
it dials through, so it also works in a folder.

In versions up to 2.26.0 an Amnezia link with a name, `vpn://<base64>#name`,
gives no node, and **Save** in the editor of a node added from `vpn://`
answers `Could not parse server config`. Version 2.26.1 reads the name
after `#` as it does for `awg://` and saves such a node. The name of your own
server is then kept next to its source, so renaming leaves the link text
unchanged.

A TrustTunnel subscription is the address a TrustTunnel server gives out
(`https://user:password@host/path`): add it as any subscription URL, the login
and password from the address are sent to the server. A `tt://` link that
carries only such an address is added as that subscription.

The **Masquerade** section of your own WireGuard or AmneziaWG server adds
decoy packets before the handshake: the client sends packets that look like
QUIC, DNS, STUN or SIP. Where: server screen → Node → Masquerade.
Options:

| Option | Domain |
|---|---|
| Off (default) | No decoys |
| QUIC | Required: becomes the SNI in the decoy ClientHello |
| DNS | Visible on the wire; left empty, the core makes one up |
| STUN | Not set |
| SIP | Visible on the wire; left empty, the core makes one up |

The app saves the choice at once, as it does for the detour server: it
writes the `ip`/`id`/`ib` keys into the server's source — link, `.conf` or
JSON — and leaves the rest of the source text unchanged. A plain WireGuard
server drops the decoys, so masquerade does not break it; the node is then
labelled AmneziaWG.

If the source sets `I1` itself, the section is off: `I1` takes priority.

The **INI** tab of a WireGuard or AmneziaWG server shows it as a `.conf`
file, whatever the source: link, `.conf` or JSON. Copy puts the text on the
clipboard, Share .conf sends it as a file named after the tag. Every peer
gets its own `[Peer]` section; masquerade and AmneziaWG keys are kept.
A JSON body can hold keys a `.conf` has no place for; the tab lists them
under the text as "Not in INI". **Edit INI** makes this text the server's
source and opens Source; the tag and the detour server stay as they are.

The tabs of a server screen are **Node** (tag, detour, TLS and the other
settings), a tab named after the protocol (**VLESS**, **WireGuard**,
**OpenConnect**, **OpenVPN**…) with the server's source, **JSON** and **Diagnostics**.
On OpenConnect the protocol tab holds the connection form (server
certificate and the rest) above the source text. Under **Pinned
fingerprint**, **Fetch from server** connects to the server address, shows
who the certificate is issued to, who issued it, the expiry date and the
fingerprint; **Use** puts that fingerprint into the field. An OpenConnect server
also has a **Network** tab before Diagnostics: while the VPN is on it shows
the connection to the gateway: state and since when, gateway and protocol
flavor, transport (DTLS or TLS), the address and DNS servers the gateway
gave, MTU. If the connection failed, the tab shows the core's error. Tap a
row to copy its value.

An OpenConnect server is added on the **OpenConnect** tab of Add server:
Tag, Gateway (FortiGate, Cisco AnyConnect, GlobalProtect, F5, Pulse, Juniper;
FortiGate by default), Server, Username, Password, and the Security and
Advanced blocks. When the gateway asks for a second factor, the notification
`Sign-in required: <tag>` opens a dialog with the gateway's fields:
**Submit** sends them, **Request a new code** asks the gateway for a new
code. Until the sign-in, the server's row reads `Waiting for sign-in`. For a
FortiGate sign-in through SAML the dialog shows the link: **Open** opens it
in the browser, and after the sign-in the browser returns to the app. For a
gateway type without browser sign-in the dialog reads
`SSO for this gateway type is not supported yet`.

An OpenVPN server is added from its `.ovpn` profile: pick the file, or paste
the text of the profile. The other way is the **OpenVPN** tab of Add server:
**Load .ovpn file…** fills the form from a profile, or fill it in yourself. If
the profile asks for a login and password but does not hold them, the server is
added with a warning; enter both on its **OpenVPN** tab. That tab holds the
basic settings: address, login, certificates, control channel, encryption.
Saving the form replaces the profile text with JSON. Not accepted: TAP
profiles, a profile whose certificates or keys lie in separate files, a private
key with a passphrase, PKCS#12, `scramble`, and servers that ask for a one-time
code. The app names the reason. Scripts from a profile are never run.

A profile with several `remote` lines gives one server. The lists and the
server screen show the first address; the rest are in the **Backup servers**
field, Advanced block of the form. The core goes through the addresses by itself
when one does not answer.

A subscription link may return an `.ovpn` profile instead of a list: the
subscription then holds one server and updates as usual.

The protocol tab of your own server and of a folder's server shows the
text it came from: a link, a `.conf`, an `.ovpn` profile or JSON. Comments in JSON — `//`,
`/* */` and `#` to the end of the line — are kept with the text: your notes
on a server stay on Source after pasting, saving and restoring a backup.
If you paste a whole config, only its nodes (`outbounds`, `endpoints`) are
kept; the text is then rebuilt and has no comments. The same happens when
the JSON text is rewritten by the app: Edit JSON on the JSON tab, the
masquerade section, the Tailscale exit node.

### Subscription — a provider's server list that updates itself

A subscription is a link from a VPN provider that stands for a whole list
of servers. L×Box looks after that list this way:

- downloads it on its own on a schedule: the Update interval setting, by
  default As subscription — the interval the provider sends with the list,
  24h when it sends none; by hand — the **Update** item in the subscription
  menu. With the app window closed, Android wakes the app about once an
  hour to check, see
  [When subscriptions and rule sets update](#subscriptions-sets-when-subscriptions-download-and-which-client-fetches-them);
- on a failed update, keeps the old list and goes on working with it;
- shows the provider's details when the provider sends them: traffic left,
  expiry date, a link to the site or support, the provider's description (up
  to 4 lines under the expiry date; a tap shows the whole text).

A file subscription is a server list imported from a file instead of a
link. It behaves like a subscription: many servers under one name. It does
not update on its own; you supply a new file through **Edit source**.
A backup keeps your sources' settings, not their contents: after a restore a
URL subscription downloads its servers on the first update, and a file
subscription needs its file picked again through **Edit source** — Android
does not let the app keep reading a file from the phone. Such a subscription
is marked "Choose the file again" in the list.

The **Get WARP** item in the ⋮ menu of the Servers screen registers
Cloudflare WARP for free and adds it as a server — for those without a
subscription of their own. Details at the end of the guide.

### A link on a page adds a subscription or a server

A tap on a link that starts with `lxbox://sub/` (a subscription) or
`lxbox://node/` (one or several servers) opens L×Box and shows what it adds:
the full address of the subscription or the list of servers. Nothing is added
or downloaded until you tap **Add**, and the VPN is not touched. Check the
address: it is the site the servers will come from.

If the app you got the link in does not make it tappable, copy the link and
tap **+** on the Servers screen, or scan its QR code. If the link is damaged,
L×Box says so and adds nothing. A link to a subscription you already have adds
it a second time, as pasting its address does.

For those who make such links: put the subscription address, with an optional
name after `#`, or the server link into base64url and write it after the last
slash: `https://example.com/s#My VPN` becomes
`lxbox://sub/aHR0cHM6Ly9leGFtcGxlLmNvbS9zI015IFZQTg`. The
[full format](../app/contract/docs/BACKUP.md) is in section 13 of the contract
(in Russian).

### Folder — a group of servers assembled by hand

A folder gathers servers you added yourself under a shared name, with a
shared on/off switch and an order you change by dragging. A folder answers
where the servers are kept; a direction answers which servers to use for a
job (Directions section).

You enable, disable and reorder each server in a folder (the settings label
it member) separately and can give it its own detour (detour section). A
subscription does not go into a folder: folders hold only servers added by
hand.

Every server has its own name, in all folders and outside them, even when it
is off. If you save a server under a taken name, a window shows who has it and
offers a free one, such as `NL #2`. A server you add, paste, move or bring in
from a backup gets a free name by itself, and the rules that use it follow. The
same happens when a new folder prefix gives a server a name that is already
taken. A free name is the next number: `NL` becomes `NL #2`, `NL #4` becomes
`NL #5` (older versions wrote `NL-2`). Repeated names inside one subscription
get the same numbers on its next update, and the subscription screen shows each
such node under that name.

To copy one server, long-press it and choose **Duplicate**: on the Servers
screen for a standalone server, on the folder screen for a server in a folder.
The copy appears right below the original, turned off, named `NL #2` (`NL #3`
if that is taken). On the subscription screen the item is **Duplicate to
servers**: the copy becomes a standalone server right below the subscription,
made from the node's link; later updates of the subscription do not change it.
Turn a copy on when it is ready: turned on, it joins every direction and group
next to the original.

To make a second folder like the first one (for example one for Wi-Fi and
one for mobile data), long-press the folder on the Servers screen and choose
**Duplicate…**. The window asks for the copy's name and **Tag prefix**, both
filled in by the same rule (`Home` → `Home #2`, `Home #4` → `Home #5`) and both
editable. The copy appears right below, turned off, with the same servers,
auto nodes and settings; with its own prefix the servers keep their names.
Turn the copy on when it is ready. A detour or
auto node that points at a server of the folder points at the same server of
the copy. Replace with a group and hop chains are not copied, and a Tailscale
server of the copy signs in as a new machine.

### Auto node — one list entry with a pool of servers inside

An auto node is one list entry that holds several servers and automatic
selection between them. It appears in two ways.

The first way is a subscription. Providers put an entry like "Auto | Best
server" in it — a pool of many servers. In the list this entry is one node,
and its row shows the mode and contents: `🚦 [15/7]` — a pool of 15 with 7
in use (load-balance mode), `🎯 [3]` — the single fastest of three. A
server picked by hand in a provider's manual group or in a folder's auto node
of the manual kind, on the home screen or in the group's View details, stays
picked after a config rebuild and a VPN restart.

The second way is your own auto group: **Add auto group…** in the ⋮ menu of
the Servers screen, right under **Add hop chain…**. A group is a row next to
your servers; its members are links to nodes anywhere, whole folders,
subscriptions or Directions, top to bottom. A new group starts in priority
failover: the first live member is used, `direct-out` as the last row is the
reserve. Tapping the row opens the group: name, mode, members (drag to
reorder, ✕ to remove, **Add member** opens a tree of targets). A member that
is gone or leads back into the group is marked ⚠. A folder or subscription
with more than 50 rows opens in the tree with the first 50 and **Show all
N…**, which searches the tree by its name; in View details of a group with
more than 50 members, Members shows the members in use first, 50 in all,
and **View all N…** opens the full list.
To delete a group, long-press its row on the Servers screen → **Delete**, or
use ⋮ → **Delete auto group** on the group screen; both ask the same
question.

The group screen has two tabs: **Settings** (Name, Enabled, Mode) and **Members ·
N**. In the Add member tree, a folder or subscription has the row **Nodes of
this folder…** or **Nodes of this subscription…**: it opens a window with a
regex on the node name, the `!` toggle that inverts it, a full-screen node
picker and a count of matches. Only matching nodes join the group. A filter
that matches nothing or is not a valid regex drops the member instead of
taking all its nodes. Disabled nodes are listed dimmed and do not join. A tap
on such a member in the list opens the same window.

While the VPN is on, View details of an auto group shows the check under
Mode: **Last check** (`just now`, `N s ago`, `N min ago`) and **Next check**
(`in N s`, `Checking…`, or `Overdue` when the check is more than 30 s late).
While the check runs, a small spinner turns next to `Checking…`.
A Fastest group whose check came due while the screen was off is checked a
few seconds after the screen comes on (background mode Always, or Lazy after
deep sleep); a group without traffic or not on the route in use is left
alone. In Members each row shows the
member's last ping. The node in use is in bold with a dot. In the Fastest and
Hold until failure modes a member through which connections keep failing gets
penalties, shown as `N penalties`; from 3 penalties the row turns red with ⚠.
The screen updates these values while it is open.

Auto nodes made inside a folder by earlier versions keep working and are
edited in their card; new ones are not created there any more. Their
membership is one of three kinds (an "All" node was removed once on update —
an auto group replaces it):

| Method | What goes into the auto node |
|---|---|
| All | Every server in the folder |
| Rule | Servers matched by include/exclude regex; a live preview shows `12 of 37 servers` |
| Pick | Servers you tick by hand |

The Mode field sets the selection mode; in Load balance mode, Sticky session
by appears below it — session stickiness. While the `domain` chip is on, a
checkbox under the chips reads `+ no domain → by app, no app → by address`:
ticked (the default), the chip shows `domain+` and a site keeps one server —
`auth.site.com` and `api.site.com` go together, a connection without a domain
falls back to the app, and one without an app to the address
(`base_domain|process|dest_ip`); unticked, the chip shows `domain` and only the
site counts (`base_domain`). A group saved earlier with the full host name
(`domain`) shows the chip without the tick and is written by site on its next
save. The test interval and the
Interrupt connections on switch checkbox sit in the Advanced section. The
app has two checkboxes with that name; which one fires when is covered in
[Directions](#interrupt-connections-on-switch--two-checkboxes-for-two-events).

A server switched off in the folder stays in the preview with the ⏻ icon
and is not counted: `5 of 6 servers · 1 off`. In Pick you can tick it; it
joins the pool once you switch it on.

To change an existing auto node, tap it in the folder. Settings holds the
same form, Source holds the auto node as stored (JSON), and Save writes the
changes.

An auto node admits servers by the same rules as a direction: a Tailscale
node without an exit node never gets in, and a detour link (a server marked
⚙) gets in only when its source has Register detour servers on (see
[Detour](#detour-is-set-on-a-server-subscription-or-folder)).

An auto node without members does not go into the config: an empty group
would stop the core. This happens with an empty folder or a Rule that matches
nothing. The build warns `Auto node "…" was skipped: it has no members…`, and
the Rule editor shows `No servers match, the auto node stays out of the
config until one does` under the counter. If the folder is folded with
[Replace with a group](#replace-with-a-group-folds-a-subscription-or-folder-into-one-group)
in Auto mode, its auto nodes stay unreachable: the Auto group does not include
them, and the build warns that the auto node is unreachable.

A direction's auto twin (`<direction>-auto`, Directions section) is a
different object: it collects the direction's nodes by the direction's
filter, while an auto node lives in the general server list alongside the
others.

### Servers carry traffic only through directions

Servers from subscriptions, folders and standalone servers carry no traffic
on their own. They go into a common pool, and directions pick the ones they
need from the pool by filter and connect to them. Hence the order: first add
a subscription, folder or server, then a direction picks them up.

The **Tag prefix** setting adds a short label to the names of all servers in
a subscription or folder. Where: subscription or folder screen → Settings →
Tag prefix. A new subscription whose name contains an emoji gets that emoji
as the prefix: `Liberty VPN 🗽` → `🗽`, and `🗽2` if another source already
has `🗽`; otherwise the prefix is empty. Direction filters rely on the prefix: give a
folder the prefix `mullvad-`, and a direction with the filter `^mullvad-`
collects exactly its servers. Without direction filters you do not need the
prefix.

### The subscription screen has four tabs: Nodes, Settings, Source, Filters

A tap on a subscription on the Servers screen opens its screen: here you
disable individual nodes, change update parameters and see what exactly the
provider sent. The tabs split these jobs: Nodes holds the nodes, Settings
holds updates and how the subscription presents itself to the provider,
Source holds the raw response, and Filters holds the rules that change
nodes on import.

The **Nodes** tab shows the node list, and each node has its own switch.
You switch off an unwanted node and the subscription stays on: a disabled
node appears dimmed and does not reach the config. The choice survives
subscription updates and provider-side renames. The master switch at the
left of the bar above the list turns all nodes on or off at once. A group
that came in the subscription itself, such as "Auto | Best server", has a
switch too and turns off like a node, also after an update and a restart; its
members keep their own switches.

The block with the address, the traffic, the provider's description and the
buttons, and the bar under it scroll away together with the nodes; the title
and the tabs stay in place.

A provider sometimes lists the same server several times under different
names. The app keeps the first entry and drops the repeats: two entries are
one server when everything except the name matches — address, port, keys,
transport, TLS settings and the detour. The same server with another SNI or
transport stays a separate node. Merging works inside one subscription only,
and there is no switch to turn it off. The line `N duplicates merged into K
nodes` above the list opens a sheet with a card for every kept server: how
many repeats it absorbed and under which names.

A short tap on a node opens its breakdown. The JSON tab shows how the node
goes into the config; the Source tab shows the original subscription
fragment the node was built from. If import rules changed the node, a
Replacements tab appears and shows what exactly they changed.

A mark under a node appears when the app finds something in it worth
reporting: a field the core does not know; a value outside the allowed
range; a setting the app had to clean up or drop. There are three levels:

| Mark | Meaning | How the node list shows it |
|---|---|---|
| ✖ red | Error: the node will most likely not work as it came | As text |
| ⚠ yellow | Something was cleaned up or substituted; worth a look | As text |
| ⓘ blue | Information; nothing to do | A dimmed icon without text |

The node list shows only red and yellow notifications as text: a short
headline of the most severe one and a `(+N more)` counter, which also counts
only those. This way the lines that need attention do not drown among the
rest. The dimmed ⓘ sits at the start of the protocol line if the node has
nothing else, and at the end of the warning line if the node also has a
yellow or red one. The node's name stays clean, and the node gets no third
line.

A tap on the warning line or on the ⓘ opens the node's **Notifications**.
The top shows counters by level (`✖ 1 · ⚠ 2 · ⓘ 3`; levels without
notifications are left out), followed by the Errors, Warnings and Info
sections. A notification is a one-line headline; a tap expands it into the
field it concerns, What happened, Why it happens, What you can do and a
Details link to the full page about that code. The same list appears as the
Notifications section at the bottom of the Diagnostics tab on the node's own
screen; a node without notifications has no such section. Most often a
notification does not mean the node is broken: usually it reports a setting
the app quietly dropped because the core would have rejected the whole
config over it.

The red line "The core rejected this server" is the only one after which
the server is switched off rather than marked. The core checks the whole
configuration and refuses to start on the first server it cannot accept;
otherwise one broken line would cut off every server. So the app switches
that server off, quotes the core's reply word for word and starts again. If
several servers are bad, a banner on the main screen says how many, and the
**Show** button lists them.

This works however VPN is started: with **Start** in the app, from the Quick
Settings tile, when the phone boots, or from an automation app. With the app
closed VPN stays in "Starting…" a little longer while the server is switched
off, and the banner waits until you open the app. When a subscription updates
itself, the app asks the core before restarting VPN, so a bad server does not
interrupt it.

If the core refuses the configuration for a reason other than a server, or
switching servers off did not help within a minute, VPN turns off rather than
staying on with no traffic. The notification gives the core's reply; open the
app (a tap on the notification does it) and the same reason is shown at the
top of the main screen.

The same happens when the core does not come up in time — on a start, or on a
restart after a settings or subscription change. The time allowed grows with
the profile: 15 seconds, or 0.1 s per server if that is more, plus 10 seconds
per WireGuard / WARP / AmneziaWG server, at most 4 minutes; a start gets 10
seconds more, a restart 20 seconds more. Past that, VPN turns off with
"Core start did not finish in N s" or "Core restart did not finish in N s".
If the core did not close either, the app's VPN process closes itself, so
the next **Start** begins clean.

You can bring such a server back in two ways. The first is to turn it on
with its switch: the core checks the server at the next start and, if it
refuses again, the server goes off again with the same explanation. The
second is to update the subscription: the provider may have fixed the server
already, and a server whose contents changed turns back on by itself. None
of this affects servers you switched off by hand.

The speedometer icon in the bar above the node list pings the subscription's
nodes without starting the VPN. With the VPN running, a dialog appears with
**Stop VPN** and Cancel buttons: on top of a live tunnel the measurements
would be wrong. A folder has the same icon. A second tap stops the test and
cuts the measurements already under way; until the test session closes, the
summary reads `Stopping…` and the icon is inactive. Closing takes at most
3 seconds, then the test can be started again.

When the subscription or folder has a detour, a line under the bar says how
the test treats it. A detour that points at one specific node (a single
server's node, or a node of a subscription or folder) is used: the nodes are
tested through it, as in the tunnel, and the line reads `Tested through
<node>.` If that node is off, is itself sent through another detour, or the
detour points at a Direction, its auto node, a chain or a group, the test
cannot follow it: the line reads `Detour is not applied in the test — nodes
are checked directly.` In a folder, members' own detours count
the same way as in the tunnel; when only some of them can be followed, the
line gives the count. The Diagnostics tab of a node, run with the VPN off,
follows the same rule and shows the same line under the response.

The **Test actions** button (⋮ next to the speedometer) acts on the results
of the last test; its items stay grey until a test has produced results.
**Disable slower than…** turns off the nodes slower than the number you enter
(Slower than, ms; the orange threshold by default). **Disable unreachable**
turns off the nodes that failed the test. A folder's menu also has **Delete
unreachable**, which removes failed members from the folder, and **Sort by
ping**. Disabled nodes stay in the list dimmed; turn a node back on with its
switch. Enable rules on the Filters tab turn such nodes back on at the next
update, and the dialog warns about it.

**Clear folder…** at the bottom of a folder's Test actions menu does not need
a test: it deletes all servers of the folder after a confirmation. The folder
keeps its name, settings, auto nodes and its place in directions. The Delete
folder? dialog has the same **Clear folder** button.

The test uses the Test URL and timeout of the home-screen ping (see
[Ping](#ping-is-a-request-through-the-node-not-a-tcp-check)); a folder can set
its own. A long press on the speedometer of a subscription opens the same Ping
Settings with the values shared by all tests, a long press in a folder — Ping
URL & timeout…. Until a timeout is set, a subscription or folder test waits
3000 ms.
How many nodes are tested at once is set by **Parallel checks** in App
Settings → General: 10 by default.

The **Settings** tab holds Tag prefix, detour, Update interval, Replace
with a group (section
[Replace with a group](#replace-with-a-group-folds-a-subscription-or-folder-into-one-group))
and the two settings below. The On update setting decides what to do when an
update brings a new set of nodes:

| Option | What it does |
|---|---|
| Rebuild config (default) | The app rebuilds the config; you apply it |
| Rebuild and reload core | Applies at once; the connection drops for a few seconds |
| Do nothing | The new set applies at the next config rebuild |

A subscription update and a rule-set download show neither the `Settings
changed — tap to rebuild config` banner nor `Config changed — restart VPN to
apply`. The running VPN keeps the old node set until its next start, unless
Rebuild and reload core or Auto-restart VPN on settings change is on. A
change you make yourself shows both banners. A manual update (⟳ on the
Servers screen, Update in a subscription's menu) ends with a short message:
`Subscriptions updated: N servers`, `Subscriptions are up to date` or `Could
not update subscriptions`; for one subscription the same in the singular, such
as `Subscription is up to date`. A manual rule-set download on the Routing
screen reports `Downloaded "…"`. These messages last 5 seconds and have a
close button.

An automatic update (on schedule, at app or VPN start, on return to the app)
that changed something shows a blue banner on the home screen:
`Subscriptions updated: N servers`, `Rule sets updated`, or `Subscriptions and
rule sets updated: N servers`. A tap or the close button hides it; it also
goes away when the VPN starts, since the update is applied then. If the VPN
restarted by itself to apply the update, there is no banner: a 5-second
message at the bottom says `Subscriptions updated, VPN reloaded` or `Rule sets
updated, VPN reloaded`. An automatic update that changed nothing or failed
shows nothing.

The **Fetch identity** section sets which client the subscription presents
itself as when it downloads from the provider. With the Custom identity
switch off, the subscription sends the global User-Agent, HWID and device
headers; with it on, a set of its own for this subscription only. A custom
set helps when you have several panels, each with its own HWID limit or
User-Agent-dependent response format.

A subscription that brings a single "App not supported" node instead of a
list is not broken: the provider's panel requires a device identifier
(HWID) and returns a placeholder node until it gets one. **Send HWID** is on
by default; if it was turned off — globally (App Settings → Subscriptions) or
in this subscription's Fetch identity — turn it on and update the
subscription.

The **Source** tab shows the provider's raw response. If the body is
base64-encoded, the Decode base64 checkbox expands it into the form the
subscription parser works with. A response header sent as `base64:…`
(`profile-title`, `announce`) is shown decoded; the `base64` label under the
header name switches between the decoded and the raw value.

The **Filters** tab holds import rules: they disable, enable or change nodes
on every update — [Advanced user guide → Import rules](ADVANCED_USER_GUIDE.md#import-rules-on-a-subscriptions-filters-tab).

### Replace with a group folds a subscription or folder into one group

The **Replace with a group** setting turns all servers of a subscription or
folder into one group: directions and rules see it as one entry instead of
each server. Where: Servers → subscription or folder → Settings → Replace
with a group; a standalone server has no such setting. Off by default: each
server of the source enters the common pool on its own.

Folding fits when the source is one choice, not a set of servers: a
provider's subscription with 200 servers has to sit in a direction as one
line with its own auto-selection, or you switch between two providers with
one choice in the direction.

| Option | What it does | Default |
|---|---|---|
| Replace with a group | Turns folding on. | Off |
| Group name | The group's name; directions show it under this name. | Subscription or folder name |
| Manual / Auto / Both | Manual — you pick the server in the group. Auto — the group picks a server by latency. Both — you pick, and the first option `<name>-auto` picks by latency. | Both |
| Test URL, Interval, Tolerance (ms), Idle timeout | Latency test parameters; visible in Auto and Both modes. Tolerance (ms) is shown only in the Fastest auto-select mode, the only mode that uses it. | `https://cp.cloudflare.com/generate_204`, `15m`, `50`, `30m` |
| Mode | Auto-selection method: Fastest, Load balance, Hold until failure or Priority failover — as in a direction's auto twin. | Hold until failure |
| Pool size, Pool tolerance (ms), Sticky session by | Load balance mode parameters. | `3`, `0`, `process` and `domain+` |
| Interrupt connections on switch | Visible in Auto and Both modes. Drops connections when the auto group switches server. Picking a server in the group by hand always drops connections. | Off |

Section [2. Directions](#2-directions-sets-the-exits)
describes the auto-selection modes, and section
[Interrupt connections on switch](#interrupt-connections-on-switch--two-checkboxes-for-two-events)
describes the Interrupt connections on switch box. The group's
auto-selection leaves out the provider's auto nodes from the same
subscription; manual selection lists them. Detour links of the source join
the group's auto-selection only with Register detour in auto group on (see
[Detour](#detour-is-set-on-a-server-subscription-or-folder)).

A replaced folder or subscription can be the target of a rule and of a DNS
server: in the picker window its row is the group, and the arrow shows the
servers of the folder. When you turn the replacement on, the group joins the
directions its servers were in, even if their filter does not match its name.
When you turn it off or delete the source while rules use the group, the app
asks where to move them.

When you rename the group, directions, rules, DNS servers, detours and chains
that use it follow the new name. If the new name is already taken, they keep
the old one.

The group name must not match a name already taken. The editor warns but
still lets you save:

| Warning | What happens at build |
|---|---|
| `A server already has this name — it will get a numeric suffix.` | The server with the same name gets a numeric suffix; the group keeps the name. |
| `A direction already has this name.` | The group does not build: the source enters the pool unfolded. |
| `Another replace group already has this name.` | The name goes to the group higher in the list; the other one enters the pool unfolded. |

The editor warns about a clash with a direction name; at build time the app
also checks other reserved tags. If the group does not build, the app moves
the rules that pointed to it to the default exit or deletes them.

If the source has no working server left, the app creates no group: the core
rejects an empty group. Nothing from such a source reaches a direction.

---

## 2. Directions sets the exits

The **Directions** tab lists the exits traffic takes to the outside. Where:
Routing → Directions. Which exit works by default is set on the Rules tab, in
Default traffic.

There are three kinds of exit:

| Exit | Where it takes traffic |
|---|---|
| Direction | Out through a server picked from the server group of your subscriptions and folders |
| direct | Straight out, past the tunnel but through L×Box |
| block | Nowhere: the connection is dropped |

A fresh install lists two directions: `vpn-1` is on, `vpn-2` is off. You can
neither turn off nor delete `vpn-1`. Deleting another direction always asks
first: the confirmation lists what refers to it, and rules, Default traffic
and DNS servers that pointed at it switch to one target you pick there
(`vpn-1` unless you change it), so a working exit always exists. Detours,
chain positions, auto group members and other directions' options lose the
link. The **Add direction** button adds
directions: for example, different servers for different jobs.

A direction does not store servers; it selects them from the common pool: all
subscriptions, folders and standalone servers. The **Node filter (regex)**
field in the direction editor sets the selection:

- empty field — every server enters the direction;
- text or regex (`🇩🇪`, `^mullvad-`) — only servers whose name matched;
- the `!` toggle left of the field — every server except the matches.

Under the field the editor shows how many servers the filter matched. The
count comes from the config the app builds, not from the running core, so it
works with the VPN off too. When nothing matches, the line reads
`No nodes match`. The count covers the same entries the direction's selector
gets: servers, source groups (provider auto nodes, folded sources) and hop
chains.

The button to the right of the field opens the filter on a full screen: the
pattern field with `!`, the emoji found in server names with a count for
each, and the whole server list, matches on top marked ✓ and the rest marked
✗. A tap on an emoji adds it to the pattern, a second tap removes it. ✓ in
the top bar puts the pattern back into the editor.

Pattern syntax, examples and negation are in
[Regular expressions](#regular-expressions-regex).

One server belongs to several directions at once: a direction is a rule for
selecting servers for a job, not a place to keep them. A "Streaming" direction
with the filter `🇩🇪` collects German servers from every source, and they stay
available in `vpn-1`.

An auto twin picks a node of the direction by itself and gets the tag
`<direction>-auto`. The **Include auto (urltest)** box in the direction editor
controls it. On `vpn-1` and `vpn-2` the box is ticked out of the box; on a
direction you add, you tick it yourself. The **Mode** switch sets how the node
is chosen: `vpn-1` and `vpn-2` ship with Fastest, and when you turn on Include
auto on your own direction, the form sets Hold until failure. There are four
options:

| Mode | How the node is chosen |
|---|---|
| **Fastest** | All traffic goes to the single node with the lowest measured latency. |
| **Load balance** | Connections spread across a pool of several live nodes. A session stays on one node by the keys in Sticky session by, by default by app and site, so rotation does not break connections. With no keys ticked, nodes alternate freely. Only the pool is health-checked; the other nodes in the list show latencies from Auto-ping after connect or the core's own measurements, marked `~`. **View pool** in the auto node's long-press menu lists the pool's slots with their nodes and latencies. When the pool repairs itself, the same list shows it: `quarantine` on a node taken out of rotation for dropping connections, the slot's connections and confirmed failures, and above the slots — how many sticky keys were moved to another slot, how many addresses were marked as the problem, and a freeze with the seconds left — for 15 s after the device wakes, the network changes or the clock jumps the group draws no conclusions. |
| **Hold until failure** | The current node stays while it works; after a failure the choice moves to the fastest live one. Auto-ping after connect does not move it. |
| **Priority failover** | The first live node in list order is used. When a node higher in the list recovers, the choice returns to it; the last node is the reserve. Under the switch the editor shows the order the nodes will be tried in. |

Which mode suits which case:

| Case | Mode |
|---|---|
| One server at a time is enough, and it should be the fastest of the list | **Fastest** |
| Many similar servers and many connections at once: several apps, downloads | **Load balance** |
| The exit IP should not change while the server works: accounts, payments, sites that sign you out on a new IP | **Hold until failure** |
| One preferred server, and the others only while it is down | **Priority failover** |

How Load balance fills its pool depends on Pool tolerance (ms):

- **0** (the default) — after connecting, the first Pool size nodes enter the
  pool without tests; afterwards only the pool's nodes are tested, and the
  others are tested when a pool slot dies and needs a replacement;
- **above 0** — every node is tested, and the pool holds the fastest ones; a
  pool node gives way only to a node faster by more than the tolerance.

After Auto-ping after connect (App Settings → General), the app re-selects
the node only in Fastest groups; Load balance and Hold until failure keep
their choice. **Run URLTest** in a group's menu on the home screen tests
every node of the group and picks the fastest one; in Hold until failure this
drops the held node.

You set the direction's tag: `ru-exit`, `streaming`, `vpn-1`. There is no cap
on the number of directions. A direction created without a name gets the next
free tag `vpn-N`. The form refuses a tag that is empty, reserved (`direct`,
`block`, `reject`), already taken or equal to someone's auto twin tag
`<tag>-auto`, and names the reason.

The tag is set once, when you create the direction, and does not change. The
**Title** field in the editor changes the name the app shows: in the
notification shade, in the node list, in Statistics. The tag stays next to
the title in small print or in brackets, `Germany (vpn-1)`, so it can be
matched against rules and the Debug API. Positions of a hop chain show tags.

Besides the selected servers, a direction can offer direct, block and other
directions as options. The boxes sit in the **What goes into this direction**
section of the editor. Only directions listed above can be included: this
order rules out loops. Reorder the list and you change both what can be
included and the order of directions in the config.

With both direct and block on, a direction created in 2.27.5 or later starts
with block until you choose a server on the home screen. A direction created
earlier starts with direct.

You reorder directions by dragging a row by its handle; `vpn-1` moves like
any other. While you drag, the rows where the direction cannot be dropped are
tinted in the error color: below — the first direction that includes the
dragged one, and everything under it; above — the last direction the dragged
one includes, and everything over it. A drop there changes nothing and shows
a hint such as `Cannot move: "Streaming" includes "Germany"`. The Debug API
refuses such an order the same way, with code 409.

### Interrupt connections on switch — two checkboxes for two events

**Interrupt connections on switch** moves open connections to the new server
as soon as the node changes; in a direction it is on by default. With the
option off, open connections
keep running through the old server until they close on their own: a download
finishes through the same exit, a messenger's long-lived socket stays where it
is. Usually that is what you want.

The option exists in two places, and each one answers its own event:

| Where | What it reacts to | How it works |
|---|---|---|
| Direction editor → Behavior (on by default) | The direction's choice changes from any source: a tap on a node on the home screen, Quick connect, an automation action, the API | Goes into the direction in the config; the core drops the connections. |
| Direction editor → Include auto (urltest), and the same box in an [auto node](#auto-node--one-list-entry-with-a-pool-of-servers-inside) (off by default) | The auto group changes node by itself: a faster node appeared or the current one failed | Goes into the auto group in the config; the core drops the connections. |

From the table:

- for a manual node change inside a direction, the first checkbox works;
- for an automatic change, only the second one works;
- to drop connections in both cases, turn on both.

Each direction and auto node has its own copy of these checkboxes. You can
keep a work direction gentle and make a streaming one strict.

Earlier versions also had a switch in VPN Settings → System. It duplicated the
direction checkbox and is gone. If it was on, the update turns the checkbox on
in every direction where it was off.

---

## 3. Rules sets exceptions and the default exit

The **Rules** tab sets which traffic goes to which direction and where the
rest goes. Where: Routing → Rules → Add rule.

A rule consists of an action and conditions. The **Action** list at the top
of the editor sets where matched traffic goes: direct, any enabled direction
or Reject. For a rule with domains the list also has **Resolve only**: the
rule only resolves the domain, and later rules or Default traffic pick the
route. Resolve only is for advanced setups.

The Action list can also send traffic to one server. It has three groups:
System (direct, Reject, Resolve only), Directions and Servers. Servers stays
collapsed until tapped and offers standalone servers, Tailscale nodes, auto
groups and hop chains, with the protocol or kind on the right of each row.
Below Servers each folder that is on has its own collapsed branch with its
servers. A rule follows its server when you rename it, change the folder's
prefix or move the server to another folder; deleting it asks where the rule
should go. A folder server is not offered when another server of yours has the
same name. Subscription servers are not offered: their tags change on
refresh. The exit of a preset rule offers the same groups.

The **Conditions / Raw JSON** switch picks how the rule is set: with form
fields or with a config fragment. In Conditions mode the **+ Condition**
button adds a condition from a list:

| Condition | What it checks |
|---|---|
| Destination / Rule sets | Where the connection goes: domains (exact name, suffix, substring, Domain regex), IP subnets (CIDR), local network addresses (Private addresses), links to `.srs` lists (Rule sets). The app downloads the lists itself and updates them at the interval in Check for updates, with the app window closed too — see [When subscriptions and rule sets update](#subscriptions-sets-when-subscriptions-download-and-which-client-fetches-them). |
| Apps | Apps and a package name pattern (Package regex), one per line: `^com\.oplus\.` catches every app of that vendor. |
| Port | Ports and port ranges. |
| Source | Where the connection comes from: IP subnets and local network addresses (Private source addresses). |
| Network | TCP, UDP or ICMP. |
| Protocol | The protocol the app recognised from the first packets: tls, quic, bittorrent, dns and others. |
| Network type | Wi-Fi, cellular or Ethernet. With Metered network checked — only networks marked as metered in Android. |
| Wi-Fi | Network name (SSID) or BSSID: "at home → direct". |
| Inbound | The entrance through which the packet reached L×Box: the VPN tunnel or the local proxy. The proxy exists in the Proxy and VPN + Proxy modes. |

The **Rule group** item in the same list adds a group of conditions. In all
of mode the group matches when all its conditions match; in any of mode one
is enough. With Not checked the rule fires when the group does not match.

The **DNS** tab sets how the rule's domains resolve, see
[DNS & Resolve](#dns--resolve-decides-how-a-rules-domains-resolve).

Typical rules:

- ads and trackers → block;
- Russian domains (`.ru`, `.рф`) → direct: they do not need the tunnel;
- BitTorrent → the direction you need;
- a specific app → a specific direction;
- UDP (games, calls) → direct, TCP through the tunnel.

Rules apply top to bottom; the first match wins. If none matched, traffic goes
to **Default traffic (no rule matched)**, the last row of the tab. It is the
last, implicit rule: it always sits under the rules and does not move with
them. The options are direct, any enabled direction and block. On a fresh
install `vpn-1` is selected.

> ⚠️ An app in the Allow-list with Default traffic = direct goes out
> directly, and the VPN looks broken. The Allow-list decides whether traffic
> enters L×Box; Default traffic decides where it goes next. To send traffic
> through the tunnel, choose a direction in Default traffic.

### A rule fires when all its conditions match

The conditions of a rule join with "and"; the values inside one condition
join with "or". A rule with Apps and Destination / Rule sets conditions
catches only the chosen app's connections to the listed domains. To send an
app or domains through a direction, create two rules with the same action
or add a Rule group in any of mode.

Domains and `.srs` links sit in one condition, so one match is enough. A
rule with the domain `sponsor.ajay.app` and the list `youtube.srs` catches
both that domain and everything in the list; a separate rule for the list is
not needed.

Besides domains, an `.srs` file can carry its own conditions. A list of
"YouTube domains on port 443" matches only connections to port 443. A Port
condition in the rule itself applies to both the domains and the lists.

To see what a downloaded list holds, tap the eye next to the cloud in the
rule's Rule sets block (a preset rule has the same row). The window shows the
number of rules and entries of each kind, whether the list is flat (any entry
matches) or has rules that need several conditions at once, and the list
itself with every long list cut to its first 100 entries. With several lists
in a rule, pick one by name first.

Three more facts decide whether a rule catches the traffic you expect:

- Domain suffix `youtube.com` covers `youtube.com` and all its subdomains;
  the field does not accept `*.` and a leading dot is dropped.
- The first matching rule wins, so a narrow rule goes above a broad one: a
  rule that sends one Russian site through the tunnel sits above Ru internet
  segment.
- Domain conditions need the domain. Traffic Processing detects it from the
  first packets; an app that connects by bare IP matches only IP rules.

### Rules move to another device as a file or a link

Routing → Rules → ⋮ → **Export rules...** saves the rules you pick to a file;
the sheet of ways also has **Copy as link**, which puts them into one
`lxbox://rules/…` link of up to 4000 characters, short enough for a chat
message. The DNS servers the rules use go with them. **Import rules...** asks
**From file** or **From link**; a link field also takes the `https://` address
of a rules file. A tap on such a link on a web page opens L×Box with the same
check. The launcher reads the same files and links. Links made by earlier
versions (`lxbox://rules:…`) still work here; L×Box 2.26.6 does not read the
new ones.

Nothing changes before you confirm: the preview lists the rules with
checkboxes, what does not come in and why, and what is adjusted. A rule whose
name you already have comes in as `X #2` (`X #3` if that is taken) instead of
being skipped. A rule whose target does not exist here is sent to `vpn-1` and
comes turned off. Presets are not transferred.

### Presets — a catalog of ready-made rules to copy into Rules

The **Presets** tab is a catalog of ready-made rules: ads, BitTorrent,
Russian domains, Google push notifications and other common tasks. Where:
Routing → Presets. A preset in the catalog changes nothing: the Add to Rules
button copies it to the Rules tab, and that copy sets the routing.

After copying, the button in the catalog turns into an inactive **In Rules**
label with a check mark: each preset enters Rules once. The copy takes its
place in the rule list by preset order, not at the end. The app adds a
preset that needs a downloadable rule list (`.srs`) turned off and shows
`Added "…" — tap ☁ to download, then enable`. Turn the rule on with its
switch: the switch downloads the list and turns the rule on once it loads.

A fresh install has seven presets in Rules, turned on: Traffic Processing,
BitTorrent, Tunnel ingress, Tunnel routes, Tailscale networks, VoWiFi (carrier
calling) and Unknown traffic. One more depends on the
[Usage region](#general-controls-vpn-startup-and-update-checks): Ru internet segment in Russia, China internet
segment in China. Changing the region later does not turn them on or off. The app does not add a deleted preset back; you can return it
from the catalog.

Catalog presets, in the order the tab shows them:

| Preset | What it does | On a fresh install |
|---|---|---|
| Traffic Processing | Traffic pre-processing: detects the protocol and domain from the first packets, intercepts apps' DNS queries and resolves destinations so that IP rules match. | In Rules, on |
| Block Ads | Rejects connections to ad domains by a downloadable 1 MB list; the list updates every 7 days. | No |
| Ru internet segment | Sends Russian domain zones (`.ru`, `.su`, `.рф` and others), domains of Russian services, Russian IP ranges and Russian apps by package name direct. The Yandex DNS server group `dns_ru` resolves the domains. | Region RU: in Rules, direct. Others: no |
| China internet segment | Sends Chinese sites, the Chinese servers of Microsoft, Apple and games, and Chinese IP ranges direct, by downloadable lists. A Chinese DNS server resolves these sites. | Region CN: in Rules, direct. Others: no |
| FakeIP | DNS answers at once with a substitute address from `198.18.0.0/15`, and the name resolves inside the tunnel. DNS answers arrive faster, and DNS queries do not reach the network ahead of the tunnel. Does not help against DPI. | No |
| Russia-only services | Routes services available only from Russia by a downloadable list. Direct by default; from abroad, change the exit to a Russian direction. | No |
| BitTorrent | Sends traffic detected as BitTorrent to the chosen exit. | In Rules, direct |
| Tunnel ingress | Rejects connections and DNS queries that peers open from the other side of a WireGuard, AmneziaWG, OpenVPN, OpenConnect or MASQUE server. A server lets them in with its own switches in Node Settings, block Incoming connections from this tunnel: Allow access to this device, Expose local network, Allow as gateway; all three are off by default. Tailscale servers are not covered. | In Rules |
| Tunnel routes | Sends to a WireGuard, AmneziaWG, OpenVPN or OpenConnect server only the networks it announces: WireGuard allowed IPs, routes pushed by the OpenVPN or OpenConnect server; everything else follows the other rules. Acts on a server with the Only its own networks switch in Node Settings; such a server does not have to be chosen in a direction. | In Rules |
| Tailscale networks | Sends each Tailscale network's traffic through its Tailscale node; that node's DNS resolves the network's names. Works when the servers include a Tailscale node. | In Rules |
| Private IPs | Routes local network addresses: router, NAS, printer. Direct gives access to your own network; a direction gives access to a remote network over the VPN. | No |
| Unknown traffic | Sends tunnel traffic that belongs to no installed app (system background processes) out directly, past the VPN, so a process bound to the tunnel cannot learn the server address. The Reject option drops it instead. | Yes |
| VoWiFi (carrier calling) | Lets carrier Wi-Fi calls out past the VPN: the domains `pub.3gppnetwork.org` and UDP ports 500 and 4500. Through the VPN, voice gets delay, and the carrier sees the registration come from a foreign address. | In Rules, direct |
| Google push (FCM) | Lets only Google push notifications out past the VPN: ports 5228–5230 and the FCM hosts. Notifications arrive with the screen off, and the Google Play region does not change. | No |

> ⚠️ With DNS through the tunnel, Google push (FCM) needs a matching direct
> DNS rule for the same hosts in Routing → DNS. Without it the hosts resolve
> to a foreign region, and notifications do not arrive.

#### A preset's parameters change in its copy on the Rules tab

The **Params** tab of a preset copy shows the preset's parameters. Where:
Routing → Rules → tap the preset → Params. At the top sits the Based on
preset banner with the preset's name and description. The Name field is
read-only: the name comes from the preset. Next to it is the copy's on/off
switch; on Traffic Processing the switch is inactive. A preset that adds a
DNS server or a DNS rule carries a DNS chip and the line
`This rule changes DNS settings`: its entries appear on the DNS tab.

The **Outbound** parameter sets the exit for matching traffic: direct, block
or a direction. Ru internet segment, Russia-only services, BitTorrent,
Private IPs, VoWiFi and Google push have it, with direct as the default. On
Unknown traffic the parameter label is lowercase — `outbound` — and the
default is direct too; Reject is the strict option. The same exit changes right in the preset's row on the
Rules tab, without opening the editor.

The other parameters:

| Preset | Parameter | Default | What it does |
|---|---|---|---|
| Traffic Processing | Packet sniffing | On | Detects the protocol and domain from packets. Turning it off disables protocol conditions (BitTorrent, TLS, QUIC), and without FakeIP domain conditions as well. |
| Traffic Processing | Sniff timeout | `300ms` | How long to wait for the domain in a packet: `100ms`, `300ms`, `500ms`, `1s`, `3s`. |
| Traffic Processing | Hijack DNS | On | Sends all DNS queries to the L×Box DNS engine. Turning it off disables FakeIP and all DNS rules: apps ask their own DNS directly. |
| Traffic Processing | Resolve destination IP | On | Resolves the domain to an IP before choosing a route, so that IP and GeoIP rules match. |
| Traffic Processing | Resolve strategy | Not set | Which addresses to take in that resolution; Not set: both IPv4 and IPv6, IPv4 tried first; for the link with IPv6, see [IPv6 in the tunnel](#ipv6-in-the-tunnel-is-off-turn-it-on-only-if-your-network-supports-it). |
| Ru internet segment | DNS | On | The preset's DNS group resolves the preset's domains; without it IPv4 only does not work. |
| Ru internet segment | UDP server IP | `77.88.8.8 · Base` | The address of the Yandex UDP server; the address sets the profile (Base, Safe, Family). Off: plain UDP is not used. |
| Ru internet segment | DoT server IP, DoH server IP | `77.88.8.88 · Safe` | The same for the encrypted servers. Off: that server is not used. With all three servers Off the preset's DNS works as with the DNS switch off. |
| Ru internet segment | GeoIP IP-range fallback | On | Also checks the IP against Russian ranges: catches connections where the domain is not detected. Downloads a 150 KB list. |
| Ru internet segment | Russian apps by package | On | Routes Russian apps (banks, marketplaces, Gosuslugi, Yandex, VK) by package name, whatever domains they open. Downloads a 4 KB list. |
| Ru internet segment, Russia-only services, VoWiFi (carrier calling), Google push (FCM) | IPv4 only | On | Resolves the preset's domains to IPv4 only: on a network without working IPv6, connections do not hang. Turn it off if your network has working IPv6. The box changes only the address family; Ru internet segment resolves its domains through its Yandex DNS group either way. |
| China internet segment | DNS | On | The preset's DNS server resolves the preset's domains; without it IPv4 only does not work. |
| China internet segment | DNS server | `AliDNS DoH` | AliDNS DoH, DNSPod DoH or AliDNS UDP. Queries go to it directly. |
| China internet segment | IPv4 only | Off | Resolves the preset's domains to IPv4 only. |
| FakeIP | DNS | On | Turns on substitute addresses; turning it off removes FakeIP without deleting the preset. |
| FakeIP | Block HTTPS records | On | Answers HTTPS and SVCB DNS records with an empty response, and apps fall back to plain A and AAAA. |
| FakeIP | IPv4 pool | `198.18.0.0/15` | The range substitute IPv4 addresses come from. Change it when the network already uses this range or excludes it from the tunnel. |
| FakeIP | Fake IPv6 addresses | On | Off: AAAA queries get an answer with no address, and only the IPv4 pool is used. |
| FakeIP | IPv6 pool | `2001:2::/48` | The range substitute IPv6 addresses come from. |
| Tunnel ingress | Incoming from tunnels | `reject` | What happens to connections the server's switches did not let in: `reject` and `drop` close them, an exit forwards them. |
| Tunnel ingress | Device and local network go to | direct | The exit for peers allowed to reach this device or the local network. |
| Tunnel ingress | Gateway traffic goes to | `vpn-1` | The exit for peers allowed to use this device as a gateway. |
| Tunnel routes | DNS | On | The tunnel's own DNS resolves the names the tunnel announces. |
| Tailscale networks | DNS | On | The node's DNS resolves the Tailscale network's names. |
| VoWiFi | Match IKE ports (500/4500) | On | Catches calls by port as well: a modem can get the carrier gateway address without a DNS query. |
| Google push (FCM) | Limit to Google Play Services | Off | Limits the preset to the `com.google.android.gms` app. The app condition works only in VPN mode. |

Presets affect one another: FakeIP turned on with the DNS box ticked
automatically turns off Resolve destination IP in Traffic Processing, and turning FakeIP off
brings it back. FakeIP sits below Ru internet segment: Russian domains first
get addresses from Yandex DNS, not substitute ones, and the rules by Russian
IP ranges match. A copy from the catalog takes this order on its own.

#### Traffic Processing cannot be turned off, deleted or moved

The Traffic Processing preset stays first in the rule list: the rest of the
routing depends on its pre-processing. The switch in its row is inactive,
the row has no long-press menu, you cannot drag it, and the editor has no
delete button. Its parameters change as in other presets.

A preset missing from the installed app version opens with the message
Preset not found: the config build skips the rule. Delete it with the Delete
rule button or update the app to a version that has this preset.

### DNS & Resolve decides how a rule's domains resolve

The **DNS & Resolve** section at the bottom of the rule editor sets which
answer apps get for the rule's domains. The section appears when the rule has
a condition DNS can check: a domain, an app, a source address, a network or
an inbound. A rule of bare IP subnets has no DNS section: a DNS query carries
no destination IP to match.

**Answer** has three modes:

- **Default — queries go to DNS Final**: the rule does not touch DNS.
- **Dedicated server**: DNS queries for the rule's domains go to the chosen
  server, `google_udp` by default. The app builds the paired DNS rule itself.
  The choice also turns on Resolve before routing with the same server: with
  FakeIP above the rule, the DNS rule alone never sees the query. Clear the
  box if you do not want that.
- **Fixed IP**: the rule answers its domains with the given addresses, like
  a line in a hosts file. The field takes one IPv4 or IPv6 address; the + button
  turns it into a list, one address per line. With only IPv4 given, AAAA
  queries get an empty answer, and the other way round.

Fixed IP is the way to point a name at an address: `nas.home` → `192.168.1.10`,
or a site → the address of a server you trust. The DNS tab lists such a rule in
the From routing rules group. To remove the address, open the rule and set
Answer to Default.

**IP version** sets which addresses the rule's domains resolve to: Not set
(default), IPv4 only, IPv6 only, Prefer IPv4, Prefer IPv6. IPv4 only and IPv6
only also answer DNS queries for the other version with an empty reply, so
IPv4 only helps on networks with broken IPv6. It needs no dedicated server and
a domain condition in the rule.

**Block HTTPS/SVCB records** answers HTTPS and SVCB queries for the rule's
domains with an empty response. Chrome and other browsers take the ECH key
from these records and hide the real site name behind a shared one such as
`cloudflare-ech.com`; the rule then never sees its domain, and the traffic
leaves by the default route. With the box on, the browser sends the name in
the clear and the rule matches. The box ticks itself when you fill in
domains; it is unavailable without a domain condition. To block these records
for every site, add the **Block HTTPS/SVCB records** preset (Routing → Rules →
+). Apps that run their own DNS-over-HTTPS (a fixed Secure DNS provider in
Chrome, DoH in Firefox) ask past the tunnel's DNS and are not affected.

**Resolve before routing** looks up the domain's address before the rule
picks a route, so IP rules apply; the address family is the rule's **IP
version**.
The collapsed **Advanced** block holds the DNS server for this lookup (auto —
by the route), Disable cache, Disable optimistic cache, Rewrite TTL, Query
timeout and Client subnet.

Limitations the editor itself warns about:

- with port, protocol or network filters the DNS options still work, but on
  the rule's domains on any port and protocol: a DNS query carries neither;
- with a rule-set they work by the domains of the list; its IP addresses do not
  affect DNS. A list of IP addresses alone gets no DNS rules, and the DNS tab
  says so.

A rule can also be written as a raw sing-box JSON fragment (Raw JSON in
Source): [Advanced user guide → Raw JSON](ADVANCED_USER_GUIDE.md#raw-json-and-the-view-tab-cover-fields-the-form-lacks).

---

## 4. DNS decides which server resolves each name

The **DNS** tab of the Routing screen sets how a site name becomes an IP. It
has its own server list and its own rules, separate from the routing rules.
Where: Routing → DNS, after the Rules tab.

The DNS server catalog includes Google, Cloudflare, OpenDNS, Quad9 and Yandex
over UDP, DoT and DoH. Each server has an IP or profile and a direction it
travels through — the **Outbound (detour)** field. To send DNS queries through
the tunnel so the resolver sees the server's IP rather than your ISP's,
set the server's Outbound to your VPN direction. The Outbound field has the
same System, Directions, Servers and folder groups as a rule's Action, so a DNS
server can also travel through one server. By default the catalog's plain
UDP servers go through `vpn-1`, and its DoT and DoH servers go direct.

### The server list is yours: delete, add back from the catalog

The list is filled with the template's servers once, on the first launch.
After that the app does not add or return servers by itself.

- **Delete a server**: long-press its row → **Delete**, or the trash icon in
  the server editor. Template and custom servers can be deleted; a preset's
  server lives and goes with its preset.
- **Add a server**: the **+** next to **DNS Servers** opens **Add DNS server**.
  **Custom server** opens the editor for your own server. Below, **From
  template** lists the template's servers: **Add** puts one back into the list
  (with the template's on/off state), the ones you already have show
  **Added**. The **⋮** menu → **Add all defaults** adds every template server
  missing from the list. Servers that a new app version brings appear here,
  not in your list.
- **Reorder servers**: drag a row by the strip on its left, as with DNS
  rules. The order is kept; locked servers move too.
- **Copy a template or preset server**: **Duplicate** in the long-press
  menu or ⋮ → **Duplicate** in the server editor opens a new custom server
  with the original's settings and the tag `<tag>_copy`; nothing is written until
  Save. In the editor of a template or preset server, a changed Tag turns
  Save into **Save as copy**, and the original stays in the list.
- **Locked servers**: a server something depends on shows **used by …** with
  a lock — Delete is unavailable, and so is its switch, unless the only
  thing holding it is a group. It is held by a preset, a routing rule's DNS
  option, a group in the list, the **DNS Final** or **Default Domain
  Resolver** choice, or another server's name resolver. With several sources
  the label names two and adds "+N". Remove the reference (delete the group,
  pick another DNS Final) and the server is free.
- **A group member can be turned off.** The group skips a member that is
  off and uses the rest. If no member of an enabled group is on, the group
  is left out of the config: DNS Final and Default Domain Resolver that
  point at it go to the first suitable server of your own DNS list (servers
  that presets bring are skipped) for as long as
  that lasts (your choice stays saved), and DNS rules that point at it are
  left out. The row of such a group shows ⚠ «No enabled servers in this
  group: it is not written to the config.» Turn a member back on and
  everything returns to the group.

### Group and Shield DNS combine several servers under one tag

The **Group** DNS server type combines several servers under one tag. The
group picks who answers by one of three strategies:

| Strategy | How the server is chosen |
|---|---|
| **Stable** | Sticks to a working server until it fails. |
| **Fastest** | Races the servers, then stays with the winner. |
| **Parallel** | Races all servers on every query. |

The group remembers a member's error for a limited time: a server that works
again returns to service on its own. A group goes anywhere a single server
goes: as the default resolver, as the target of a DNS rule.

You build your own group in the DNS server editor: among the types UDP, DoT,
DoH, DoQ, DoH3 and Tailscale there is Group. Instead of an address, you tick
members — any of your DNS servers. Next to them you pick the **Selection mode**
and how long errors and wins are remembered: Error TTL and Win TTL, the latter
shown only for Fastest. A disabled or deleted member does not break the group:
the editor marks it as skipped, and once you re-enable it, it returns to its
place. The editor's JSON tab shows the group as the build will emit it:
disabled members are left out, and a line under the preview lists them,
`Disabled, skipped at build: …`. A member that a DNS rule or a preset refers
to stays in the group even when disabled. In the server list a group carries
the badge
`group · mode · member count`; with the tunnel up, it shows the current target
and each member's state: errors, RTT.

The **Hosts** type holds names with fixed addresses, like a hosts file:
**Add host** opens a dialog for a name and its IPv4 or IPv6 addresses. A
group has a **Hosts** block under its members: names that the ticked hosts
servers know get their answer first, and every other name goes to the
members. Such a group as Default Domain Resolver resolves a server address
like `wg.home` to your own address. A hosts server that a group uses cannot
be turned off or deleted.

Shield DNS is the ready-made `dns_shield` group of six servers from five
providers: Google, Cloudflare, OpenDNS, Quad9 and Yandex, in Fastest mode.
Every server in the group is encrypted (DoT and DoH) and goes direct, so
resolution does not depend on the tunnel. A provider that fails does not turn
resolution off: the others answer.

The **DNS Final** setting sets the resolver for app queries that no DNS rule
matched. On a fresh install it is `dns_shield`. Installs upgraded from older
versions may still have `cloudflare_udp`; you can select the group yourself.
For encrypted DNS, use `google_doh`, `cloudflare_dot` or a server with
Outbound = VPN direction.

The **Default Domain Resolver** setting sets the resolver for sing-box itself:
server addresses and domains in routing rules. On a fresh install it is
`dns_shield`.

An orange ⚠ at the right of the Default Domain Resolver header means the
chosen server, or every server of the chosen group, goes through a tunnel. A
tap opens `Resolver goes through a tunnel`: the resolver looks up server
addresses before the tunnel is up, so these lookups can fail and the VPN may
not connect. The app changes neither the choice nor the config.

> ⚠️ `local_dns_resolver` in Default Domain Resolver sends queries to the
> system DNS past the VPN, and your ISP sees them. Choose `dns_shield` or
> another server from the catalog.

### DNS Rules assign a DNS server to a domain

The **DNS Rules** list on the DNS tab sets which server resolves
which domains. Like routing rules, DNS rules apply in order: you can drag
them, and each has a switch. Rules in the list come from four sources:

- your own — the **Add user rule** button; you write the rule as a sing-box
  `dns.rules` JSON fragment, an advanced-level tool;
- from presets — an enabled routing preset brings its own DNS rules;
- from the template — the baseline configuration rules;
- mirrors of routing rules — rules whose DNS & Resolve section sets
  Dedicated server, Fixed IP or Force IPv4; they appear as the From routing rules group, and you edit
  them in the parent rule.

The Ru internet segment preset resolves ru domains with its own `dns_ru` group
of three paths: UDP through the preset's direction, DoT through `vpn-1`, DoH
direct. A failed node on one path does not stop ru sites.

For the task "these domains → that DNS", Dedicated server in the DNS & Resolve
section of a routing rule is simpler than writing a DNS rule by hand.

---

## Detour sends a server to the internet through another server

The **Detour server** setting makes L×Box connect to a server through another
server instead of directly. Other clients call the same thing a jump server,
relay or chain.

```
  you → [Server A] → [Server B] → internet
         ▲
  detour of server B = A: B is reached through A; sites see B's IP
```

The server picked in **Detour server** is the first hop. The server whose
setting you change is the exit: sites see its IP.

Detour solves three problems:

- exit with an IP from the country you need: you enter through the nearby
  server A and exit with the IP of server B;
- reach a server whose IP your network cannot reach directly: A is reachable,
  and A can see B;
- split knowledge of the route: no single server sees both you and the final
  site.

Detour is a property of a server, subscription or folder, not a separate
server and not a direction. It has three kinds of target:

| Target | What happens |
|---|---|
| **None (direct)** (default) | The server goes out to the internet directly. |
| Another server | A standalone server or a folder member: a fixed intermediate server. |
| A direction | The server goes out through whichever server the direction selects at the moment; by default the direction picks by speed. This target is called a detour direction. |

### Detour is set on a server, subscription or folder

You pick a detour in the same **Detour server** window every time; you open it
from the settings of whatever you assign the detour to.

| Assigning to | Where | Applies to |
|---|---|---|
| One server | Node Settings (tap the server) | This server only |
| A whole subscription | Subscription → **Settings** tab | All servers of the subscription |
| A whole folder | Folder → **Settings** tab | All folder members |
| One folder member | Folder → the member | This member only |

The window has these sections:

- **None (direct)** — no detour;
- **This folder** — members of the same folder; the section appears in the
  settings of a folder and of its members;
- **Directions** — detour directions; the section appears when such
  directions exist;
- **Standalone servers** — standalone servers;
- one collapsed row per other folder, with the folder name and the number of
  its servers — tap it to see the servers of that folder. A folder or a
  subscription replaced with a group (Replace with a group) is picked by its
  own row; the arrow on the right shows the servers of the folder. The group
  of the source you are assigning the detour to is not shown. Disabled folders
  and disabled servers are not listed.

A server whose path would come back to the one you are setting up (for
example, its folder goes out through that very server) is shown grey with
"leads back here" and cannot be picked. If you later rename the chosen
server or move it to another folder, the detour follows it; if you delete
it, the detour is cleared and the app tells you; if you disable it or its
folder, the server connects without the detour until you enable it again.

The same window opens in the centre of the screen wherever you choose where
traffic goes or through what: the target of a rule and of a DNS server, Default
traffic, a hop chain position, an auto group member, and Through in the
STUN [UDP] and Network Quality tabs of Diagnostics. Direction on the home
screen is a drop-down list under its field.
The search field is under the title. The search matches the name and the
line under it (protocol, address, kind, source) and ignores case; sections
without a match are hidden, and `No matches` shows when nothing is found.

The window does not offer servers of a subscription or auto nodes. A
subscription's servers change with every update, and a detour through a
rotating pool gives an unpredictable path. The Directions
section lists only enabled directions with Use as detour. To go out through
such a server anyway, add it as a standalone server (Copy URI in its
long-press menu, then add the link), or select it in a direction with Use as
detour and pick that direction. To go out through a whole subscription,
replace it with a group and pick its row.

If some servers of a subscription or folder already go out through another
server, its Settings tab shows the **Detour servers** block instead of one
Detour server row. It decides what to do with those detours:

| Choice | The server already has a detour | The server has none |
|---|---|---|
| **Use subscription detour servers** (default; in a folder, **Use servers' own detours**) | you → its detour → server | you → server |
| **Add detour** → **Replace existing** | you → your pick → server | you → your pick → server |
| **Add detour** → **Add to all** (default for Add detour) | you → your pick → its detour → server | you → your pick → server |
| **Add detour** → **Only where missing** | you → its detour → server | you → your pick → server |
| **Don't use detour servers** | you → server | you → server |

Your pick is the server or direction chosen in the **Outbound** row. In a
folder, a member whose Detour server you set yourself keeps it with Add to all
and Only where missing; Replace existing overrides it.

The block also has two boxes for intermediate links; Replace existing and
Don't use detour servers hide them. A link is a server another server of the
same source goes out through, marked ⚙. By default links work only as
intermediate hops and are not offered as exits.

| Box | What it does | Default |
|---|---|---|
| Register detour servers | Links become selectable exits in directions. | Off |
| Register detour in auto group | Links also join the direction's auto twin. Active only while the first box is on. | Off |

A folder shows both boxes only when it has links: a member that another
member of the same folder goes out through. A detour to an outside server,
such as WARP or a subscription server, does not make a link.

### Handshake detour opens WARP through a jump server

A WARP server over MASQUE has a second line in the **Detour** section of the
**Node** tab, **Handshake detour**. The usual **Detour server** sends all traffic
through another server. Handshake detour sends only the opening of the tunnel:
after that the traffic goes directly, and websites see the country of the picked
server. Such a server is called a jump server.

How it works with a jump server in Germany:

1. The tunnel to Cloudflare opens through it over HTTP/3, that is over UDP.
   Cloudflare sees a tunnel opened from Germany and gives a German exit.
2. The core starts to send the packets of the tunnel directly. Cloudflare takes it
   for a change of network, as from Wi-Fi to mobile. The country stays.

If UDP does not get through the jump server, the app opens a temporary tunnel over
HTTP/2, that is over TCP, and the main tunnel inside it; the temporary one then closes.
So a jump server without UDP, such as a plain HTTP proxy, will do too. The way that
worked is remembered for an hour or until the network changes.

The line **Mode** under Handshake detour sets the way: **Auto** is as described,
**UDP only** has no fallback, **Over HTTP/2** opens the temporary tunnel at once.
Versions before 2.27.7 always opened the temporary tunnel and had no such line.

If the connection breaks or the network changes, the tunnel opens again through
the jump server, so it has to stay available. When it is turned off or deleted, WARP
is left out of the VPN and the reason is shown under the line: by itself it never goes
out with its own country instead. If the jump server is a Direction where Direct is
selected, WARP exits in your country, and the line says so. A new choice in a group or
a Direction acts the next time WARP opens; to open it at once, restart the VPN.

| Condition | What is needed |
|---|---|
| Server | WARP over MASQUE. WARP over WireGuard and other protocols do not have this line |
| Server address | The list in **Server** has a note for every address. The ones with HTTP/3 only work through a jump server with UDP, the ones with HTTP/2 only do not work here. With IPv6, both the phone and the jump server need it, and the first connection sometimes takes a couple of seconds longer |
| Your network | Lets UDP through: once open, the tunnel runs over HTTP/3 |
| Jump server | A standalone server, a server in a folder, a group of servers or a Direction without Block. Copy a subscription node first: long press → **Duplicate to servers** |
| Detour server | Not set: the two lines do not work together |

Whether the tunnel is open and through which server is shown while the VPN is on:
long press the server on Home → **View details** → the **Tunnel** section. It also shows
the step while the tunnel opens; with a far jump server this can take about 11 seconds. If
WARP does not connect, the section says why and what to change. If it is connected
but sites do not open, try another name in the **SNI** line. If the tunnel
opens and then goes silent, set **Warm up the direct path** under Handshake detour to
**Always**; **Auto**, the default, tries with the warm-up and without it in turn;
[the next steps](explained/handshake-detour.md#if-it-is-connected-but-sites-do-not-open).

Why the country stays, what it costs in speed, how to check it and what the error texts
mean is explained in
[Handshake detour: WARP exits in the country of another server](explained/handshake-detour.md).

### Detours form a chain but not a loop

Detours can form a chain: C through B, B through A (the detour of C is B, the
detour of B is A), and traffic goes `you → A → B → C → internet`. This is a chain of detours; the
[Hop chain](#hop-chains--a-route-you-build-yourself) source is a different
thing, compared in its own section. Inside a folder such chains link its
members: a member goes out through another member of the same folder. A member
that serves as an intermediate link for another carries the ⚙ icon.

L×Box will not start a loop of detours. When it builds the config, the app
finds the cycle, the VPN does not start, and the **Routing loop — VPN not
started** window opens with the list of culprits. Tapping a culprit takes you
to its source: change or remove the detour there, and the loop breaks.

If the detour target is unavailable — the direction is turned off, the server
was deleted, renamed, or disappeared from its subscription after an update —
L×Box builds the config without that detour. The server stays in the list and
connects directly, and a ⚠ `Hop <target> unavailable: hop removed` appears in
the source list on its subscription, folder or server and on the node's own
card. To get the path through the detour back, turn the direction on, restore
the server or pick another target; if a direct connection is fine, remove the
detour.

Inside a folder the ⚠ line also sits on the server's own row; a tap explains
what happened. On the Settings tab the path line under **Detour server**
(`Phone → … → Internet`) is struck through, and a ⚠ line under it reads `Not
applied: the detour is unavailable, traffic goes directly to this server.` A
subscription or folder shows `Not applied: the detour is unavailable, nodes
connect directly.` The chosen detour stays selected, and both lines return to
normal after the next build once the target is back.

### A direction with Use as detour serves as a switchable intermediate server

The **Use as detour** checkbox in the direction editor lets you pick this
direction as a detour target. Any server can then go out through the
direction, and the direction's own selection decides which server inside it
carries the traffic: by default, the fastest one. The detour is no longer
pinned to one server.

The checkbox takes no other role away from the direction: it stays a target
for rules and for Default traffic. Pickers mark it with the ⚙ icon.

`vpn-1` has the checkbox too. It stays the main direction: the default
exit and the place where references go when another direction is deleted.
A server that goes through `vpn-1` and also belongs to it is left out of
`vpn-1` in the built config and keeps its detour. A detour on a server,
folder, subscription or chain position is not saved if every server in
`vpn-1` would then go through `vpn-1` itself: keep at least one server in
it that does not use it as detour.

### The whole detour chain runs inside one tunnel

Detour does not start a second VPN on top of the first at the Android level:
the whole chain lives inside one L×Box tunnel, and the phone spends no
resources on a second tunnel.

### Statistics shows which servers a connection went through

**Statistics** opens from ≡, with a tap on the right part of the traffic bar
under the status on the home screen (the connection counters and the time) or
with a long press anywhere on the bar; all of them work while the VPN is on. A
tap on ↑/↓ switches the bar between the session volume and the current speed;
the choice is remembered.

The **All rules** card on the Stats tab lists every rule that matched since
the VPN started: ⚡ — connections the rule decided, `DNS N` — DNS queries its
DNS entries matched, ↑/↓ — traffic. A rule stays in the card after its connections close;
the **Open now, by rule** block above it shows only the connections open right
now. A tap on the numbers of any row switches all rows
to percent and back. **Never matched (N)** lists the rules of the running
config that have not fired once: a rule that never fires is either not needed
or shadowed by a rule above it. If the rules changed after the VPN started, the
card asks to reconnect instead of showing numbers.

To check a detour, open Statistics. In a connection's details, the Detour line shows the chain of exits
(`A → B → …`), and the Chain line sits next to it. Together they show whether
traffic went through the intermediate server.

### A node with a ping error flags its dependents with ⚠

A node with an ERR ping that other nodes or DNS servers go out through gets
the **⚠** icon next to its name. The app counts dependencies both direct and
through a direction where this node is selected. Tapping the icon opens the
list of affected nodes with the dependency path: you see who this link takes
down with it.

If DNS servers depend on the node, a banner appears as well. Domains of such a
DNS server stop resolving without an error message, and without the banner
this looks like the internet has gone.

### The Dependents tab shows who goes out through the node

The **Dependents** tab lists the servers and DNS servers that go out to the
internet through this node. Where: home screen → long press on the node →
View details → Dependents. The tab appears only if the node has dependents.

What the tab shows depends on the node's state:

| Node | Header | Who is listed |
|---|---|---|
| Working | `These route through this node:` | Servers and DNS servers whose detour points straight at this node. Row label: `Node — direct detour` or `DNS server — direct detour`. |
| Ping ERR in all directions | `These depend on dead node "<node>" and are not working:` | Everyone that stopped working with the node, including those that go out through an intermediate node or a direction: `Node — via "<node or direction>"`, `DNS server — via "<node or direction>"`. Tapping the ⚠ icon leads here too, see [A node with a ping error flags its dependents with ⚠](#a-node-with-a-ping-error-flags-its-dependents-with-). |

A node counts as not working only if it has measurements and all of them
fail in every direction; one successful measurement in any direction clears
the alarm. Through a direction, only those that go out through a direction
with this node currently selected count as affected. An auto direction (auto
twin `<direction>-auto`) is affected only if none of its members works.

DNS servers come first in the list. Tapping a server opens its owner — the
subscription, folder, standalone server, direction or chain — where you
change the detour. DNS server rows do not respond to taps: a DNS server's
exit changes in Routing → DNS → server → Params → Outbound (detour).

The tab sees only detour. A hop chain that contains this node does not
appear in the list: a chain position is not a detour. For a working node,
the list also leaves out those that go out through a direction with this
node.

### The Diagnostics tab sends a test request through one node

The **Diagnostics** tab sends an HTTP request to the chosen service through
this node and shows the raw response: the node's external IP and whatever
else the service sends. Where: on three node screens — Node Settings (tap a
standalone server or a folder member), the subscription node breakdown (tap
a node on the Nodes tab) and View details. The request goes through this
node even if the direction has a different one selected.

Pick the service with ▾ in the **Endpoint** field, or type your own
`http://` / `https://` address; the field shows the address before the run:
this service will see the node's exit IP.

| Endpoint | Address |
|---|---|
| Cloudflare trace (default) | `https://1.1.1.1/cdn-cgi/trace` — by IP, without DNS |
| Cloudflare trace (hostname) | `https://cloudflare.com/cdn-cgi/trace` — by name |
| IP & location | `https://api.ip2location.io/` |
| IP info | `https://ipinfo.io/json` |
| IP & provider (ip.wtf) | `https://ip.wtf/` — asks for JSON |

The **Run** button starts the request; the app waits 10 seconds for a
response. The Response section shows the status code and time
(`200 · 143ms`), with the response body and a copy button below. An empty
body shows as `(empty response)`. The app cuts a body longer than 64 KiB and
labels it `Response was longer and got cut off.` The line
`Connected to <address> from inside the tunnel` under the response names
the address the core connected to from inside the tunnel, not the node's
exit IP. The request goes through the node like ordinary traffic; per the
core documentation, an idle WireGuard node wakes up on it.

The request path depends on the VPN:

| VPN | How the request goes | Label above the response |
|---|---|---|
| On | Through the node in the running core | `Through this node in the running core — not through your current route` |
| Off | Through the node in a temporary core session; available on Node Settings and in the subscription node breakdown | `Through this node in a temporary core session` |

Limits:

- In View details with the VPN off, the request does not go out: the screen
  knows the node only from the built config. Turn on the VPN or open the node
  from its subscription.
- An auto node has no connection of its own. With the VPN off, the tab shows
  `This is an auto-select node — it has no connection of its own. Open a
  member to diagnose it.` With the VPN on, the request goes through the auto
  group, and the response comes from the node the group picked.
- A Tailscale node without internet exit has no check on Node Settings or in
  the subscription node breakdown: the Network tab shows the network's
  devices. View details has the check.

If the node has notifications, the Diagnostics tab ends with a Notifications
section, and the tab name carries a dot: yellow, red on an error, dimmed when only ⓘ notes are there. The
layer-by-layer probe of a hop chain is in
[The Diagnostics tab shows which hop breaks the chain](#the-diagnostics-tab-shows-which-hop-breaks-the-chain).

The **STUN [UDP]** block of the same tab sends a STUN request over UDP
through the node and shows the external address, the latency and, with the
servers marked (NAT type), the NAT type. For a group the request goes
through the group's current selection.

### Path MTU on the direct node tells which MTU to set on a tunnel

Some mobile operators silently drop packets above roughly 1300 bytes. Then
WireGuard, AWG and MASQUE nodes with the default MTU connect but everything
hangs. To check, open View details of the `direct-out` node, the
**Diagnostics** tab, the **Path MTU** island. It shows the interface and its
MTU at once; **Run** sends ping packets of different sizes that may not be
fragmented, straight over the phone's network past the tunnel, so it works
with the VPN on or off. The **Target** field is `8.8.8.8` by default; put
your server's address there to measure the path to it.

The result is the largest whole packet that got an answer, for example
`Path MTU 1340` and `Network drops packets above 1340`. Under it,
**Recommended tunnel MTU**: set the node's MTU not above the WireGuard / AWG
number (`Path MTU − 60`) or the MASQUE one (`Path MTU − 82`). `Nothing is
cut on the way` means the network passes full-size packets.
`Target does not answer ping` means the target ignores ping or the network
forbids bypassing the VPN — try another target. **Probes** lists every size
tried; the copy button copies the whole report.

---

## Hop chains — a route you build yourself

A hop chain (in the app, **Hop chain**) is a source of servers, like a
subscription or a standalone server; it holds a route of several servers in
the order you set. Where: Servers → ⋮ menu → Add hop chain….

```
  you → [hop 1] → [hop 2] → [hop 3] → internet
```

L×Box builds one exit from this order. In the common source list a chain is an
ordinary row: you can switch it off, drag it and pick it with a direction's
filter.

### A chain builds a route; a detour adds an intermediate server in front of one server

A chain and a detour solve the same problem from opposite ends:

| | Hop chain | Detour |
|---|---|---|
| What it is | A route, a source in its own right | A property of one server |
| What you set | This route goes through these servers in this order | This server goes out through that one |
| Where you edit it | In the chain editor | On the server, subscription or folder |
| When to choose it | You need the route itself | One server needs an intermediate server |
| Can traffic exit through the last server directly | No: since 2.26.0 a server at position 2 or further goes out only through the chain, also when a direction selects it | No: the detour belongs to the server, and no direct path to it remains |

Since 2.26.0 the core gives each server one path, so in both cases the last
server is not reached directly. A chain fits when you need the route itself;
a detour fits when one server needs an intermediate server, such as WARP
behind Proton; see the recipe
[Double hop: the last server does not see your IP](#double-hop-the-last-server-does-not-see-your-ip).

### Positions follow packet order

Position 1 is the first hop from you; the last position is where traffic exits
to the internet. Drag positions to reorder them.

The editor offers two kinds of position:

| Position | What it does |
|---|---|
| Server (Servers section) | A fixed hop. |
| Direction (Directions section) | The hop switches on the fly: when the direction's selection changes, the hop changes. The list holds only directions with the Use as detour checkbox. |

The editor does not offer a group or another chain as a new position.
Existing positions of these kinds keep working and go through the checks
below.

### The editor refuses to save a chain that breaks four rules

The core passes these mistakes during its config check and fails only at
start-up, so the editor catches them before saving:

- At least two positions. One hop is not a chain. A chain left with fewer
  than two positions is not built until you fix it.
- No empty, duplicate or self-referencing positions.
- A nested chain only at position 1. A chain can start with another chain but
  cannot hold one in the middle.
- References only upwards. A chain points only at a chain listed above it.
  This order rules out loops.

Deleting a server or subscription removes its positions from every chain, and
the app reports how many positions dropped out: the route does not get shorter
unnoticed. A subscription update leaves positions alone.

To delete a chain, long-press its row on the Servers screen → **Delete**, or
use the trash icon in the chain editor. Both ask the same question; if rules
or DNS point at the chain, you pick where they go instead.

### One server or direction has one path through chains

Since 2.26.0 the core does not copy servers for a chain: it sends every
server at position 2 or further through the chain by rewriting its detour.
A server or direction therefore has one path, and two more mistakes block
saving:

- A ring. A server at position 1 is also inside a direction further down the
  same chain, or the detour of the server at position 1 leads back into the
  chain. The typical chain of older versions, `[server, direction with all
  servers]`, is a ring of this kind.
- A conflict. A server or direction at position 2 or further is used again
  at another such position or in another chain. Two chains that share
  position 1 do not conflict.

A server at position 2 or further with a fixed local port breaks the chain
too, also when it sits inside a direction at that position. The ports are
`listen_port` of WireGuard and AmneziaWG, `listen_port` and
`relay_server_port` of Tailscale, `dtls_local_port` of OpenConnect. The app
does not remove the port; the message offers to remove it from the server or
to put a copy of the server without the port at this position. A WireGuard
server with `ListenPort` in its `.conf` is such a server.

The editor names the server, the chain, the positions and the copy to make;
a copy of a WireGuard server needs its own keys. An editor with such a chain
can be left without saving. A chain saved earlier, or one that became a ring
after a subscription update, is dropped when the config is built, with the
same hint. The home screen then shows the banner `Hop chain "…" is not
built` with **Open chain**; when more chains are dropped, the banner adds
`More chains are not built: N.` **Dismiss** hides the banner until the
config changes.

The chain settings `idle_timeout`, `strip` and `strip_evasion` are gone: a
saved chain or a backup is read without them, and the editor has no
Advanced block.

### A chain replaces the detour of a server past position 1

A server at position 2 or further, or a server inside a direction at such a
position, gets the previous position as its detour. Its own detour stops
working everywhere, not only inside the chain: a direction, the auto twin's
test and the ping reach the server through the previous position too. A
server at position 1 keeps its own detour.

The app warns when a server loses its own detour this way. It does not warn
when the detour already points at the previous position, because the path
stays the same. The warning does not block saving. It shows in two places:

- the chain editor, one line per server:
  `"<server>" has its own detour "<detour>"; in this chain it goes through
  position N ("<previous>") instead.` If the server sits inside a direction
  at that position, the line names the direction too;
- the server's View details → Overview, above Route:
  `Chain "<chain>" (position N) replaces this node's detour "<detour>":
  traffic goes through "<previous>" on every route, not only in the chain.`

A server at position 2 or further that has no detour of its own gets one
from the chain too. The chain editor says nothing about it, because giving
positions a detour is what a chain does. The server's View details →
Overview shows a note above Route instead:
`Chain "<chain>" (position N) sets this node's detour: traffic goes through
"<previous>" on every route, not only in the chain.`

With the VPN on, Route on the Overview tab shows the path the core actually
runs, with the chain's detour in place of the server's own one. The hop at a
chain position carries the label `chain <name>, position N`. With the VPN
off, Route shows the path from the app's config.

The JSON tab of View details shows the node as the running core holds it.
When the core changed the node, an **Effective** / **Original** switch
appears, and the Changed by the core list gives each change as `field: from →
to` with the reason, for example the chain and the position. With the VPN off
or a node missing from the running config, the tab says `No data from the
core: the tunnel is not running or the node is not in the running config.`
The Copy buttons copy the node from the app's config.

### The Diagnostics tab shows which hop breaks the chain

The **Diagnostics** tab on the chain's node screen measures each hop as part
of the route so far and shows the hop's own cost. The Probe by position button
starts the measurement; Probe again repeats it.

```
  hop 1   67 ms
  hop 2   91 ms  (+24)
  hop 3   96 ms  (+5)
```

The number in brackets is the difference from the previous hop: you cannot
measure a hop apart from the path that leads to it. If a hop does not answer,
the core's error text appears next to it, and the hops behind it show
`not reached`. You see where the route breaks at once, without trial and
error.

The measurement needs the VPN on: the per-hop measuring points exist only in a
running core.

### A chain needs a recent core and compatible hops

- Core version. Chains build on the sing-box-lx core
  `v1.14.0-lx.27-rc.5` and newer; L×Box 2.26.0 ships with
  `v1.14.4-lx.37`. On an older core a chain does not build.
- MASQUE after a TCP hop needs `vhttp: auto`. With a fixed `h3`, a MASQUE hop
  behind a TCP hop sends QUIC datagrams with no handshake budget and runs into
  a timeout. `Auto (h3 → h2)` gives HTTP/3 3 seconds, then switches to HTTP/2
  over TCP.
- WireGuard behind a TCP hop needs a server that proxies UDP. WireGuard works
  only over UDP and has no fallback transport. You cannot spot the bad case in
  advance: the connection looks successful, and the server either forwards the
  datagrams or drops them without a word.
- An HTTP proxy carries only TCP connections. Nodes with a TCP transport
  (VLESS, Trojan, VMess) work behind it fully, including the UDP of apps that
  they wrap inside their own stream. Nodes that speak UDP themselves
  (Hysteria2, TUIC, WireGuard) do not connect behind it. The same note stands
  under Server on the settings screen of an HTTP node.

---

## IPv6 in the tunnel is off; turn it on only if your network supports it

The **Enable IPv6** setting gives the tunnel an IPv6 address. It is off by
default. It does not decide which addresses a domain resolves to: the IP
version settings below do that, and by default none of them forces a
version. On a network where
global IPv6 half-works, the device gets an address, but connections over it
hang: sites with an IPv6 address stop opening while the VPN is on. If you are
not sure IPv6 works on your network, leave the switch off.

Turn it on only if you need IPv6. Even on a network with working IPv6, the
connection may break because of a proxy protocol on the way: the server, or a
node between you and it, may not let IPv6 through. The app cannot tell such a
refusal from an address that is unreachable over the network, so the
connection drops or a download stops halfway. One such case: WARP over MASQUE
on HTTP/3 with Enable IPv6 on, where sites hang but open over HTTP/2 or IPv4.
If sites hang or downloads break with the VPN on, turn **Enable IPv6** off and
restart the VPN.

IPv6 settings sit on several screens:

| Setting | Where | Default | What it does |
|---|---|---|---|
| **Enable IPv6** | VPN Settings → Core → TUN | Off | Gives the tunnel an IPv6 address. Off: an app may still get an IPv6 answer, but Android blocks the IPv6 connections of apps that go through the VPN; they do not leave around it. |
| **IPv6 address** | VPN Settings → Core → TUN | `fdfe:dcba:9876::1/126` | The tunnel's IPv6 address. Applies only when Enable IPv6 is on. |
| **Strategy** | Routing → DNS | Not set | IP version of DNS answers for every domain at once. Not set: an app gets the address type it asked for. Values: `prefer_ipv4`, `prefer_ipv6`, `ipv4_only`, `ipv6_only`. |
| **Resolve strategy** | Routing → Rules → Traffic Processing → Params | Not set | IP version when the core resolves a destination before routing. Not set: both IPv4 and IPv6, IPv4 tried first. You cannot turn the preset off, but you can change the value in it. |
| **IPv4 only** | Routing → Rules → preset → Params: Ru internet segment, Russia-only services, VoWiFi (carrier calling), Google push (FCM) | On | Resolves the preset's domains to IPv4 only. |
| **IP version** | Your own rule's editor → DNS tab | Not set | Which addresses the rule's domains resolve to; IPv4 only and IPv6 only answer queries for the other version with an empty reply. |

Enable IPv6 does not change the other settings: each IP version setting is
set by hand, on its own screen. To limit one group of sites, use IPv4 only
in its preset or IP version in your rule, not Strategy (Routing → DNS) or Resolve
strategy, which apply to every domain at once.

Order of enabling:

1. Check the network: resources reachable only over IPv6 open without the VPN.
2. Turn on VPN Settings → Core → TUN → **Enable IPv6**.
3. Restart the VPN: Stop, then Start; re-saving is not enough. Android flushes
   its system DNS cache only when the tunnel restarts; otherwise old addresses
   keep coming back for a while.
4. If sites start hanging, turn **Enable IPv6** off again. If you need IPv6
   for the domains of a direct preset (Ru internet segment and others), clear
   its **IPv4 only** checkbox in Routing → Rules → preset → Params; if not,
   leave it on.

---

## VPN Settings configures the core and the tunnel, not servers and routes

The **VPN Settings** screen holds the settings of the VPN itself: how much
memory the core takes, when tunnels go to sleep, which parameters the virtual
interface comes up with and in which mode L×Box receives traffic. Servers,
directions and rules are not configured here: they live on the Servers and
Routing screens, DNS on the DNS tab of Routing. Where: main menu ≡ → VPN
Settings.

The screen has three tabs:

| Tab | What it configures |
|---|---|
| System | Core memory, tunnel pause while the screen is off |
| Core | sing-box core parameters: log, certificates, network, virtual interface, TLS fragmentation, sniff guard, WireGuard tunnel sleep, MASQUE idle timeout |
| Mode | Operating mode, local proxy, tunnel options |

The defaults work without changes; the sign that a group needs changing is
named under each group below. Changes take effect at different times:

| What you changed | When it applies |
|---|---|
| Memory limit, Keep VPN on exit | Immediately |
| The Core tab, local proxy options, System HTTP proxy | After a VPN restart. These changes alter the config, and while the VPN runs the home screen shows the banner `Config changed — restart VPN to apply`. |
| Tunnel sleep mode, Allow VPN bypass, Allow Tailscale SSH server | After a VPN restart that you make yourself: the home screen shows the same banner, but Auto-restart VPN on settings change does not apply these settings. |

You can leave the restart after config changes to the app: App Settings →
General → **Auto-restart VPN on settings change**. The app then restarts the
running VPN itself whenever the new config differs from the running one.

### System controls core memory and tunnel sleep

The **System** tab decides how much of the phone's resources the VPN spends
while traffic is low or absent. Where: VPN Settings → System. The tab holds
one group, Optimization, with two settings: Memory limit and Tunnel sleep
mode. WireGuard tunnel sleep is on the Core tab:
[WireGuard](#wireguard-puts-idle-wireguard-tunnels-to-sleep).

#### Memory limit is a threshold for the core's own memory

The **Memory limit** setting is a memory threshold the VPN core watches.
The number is compared with the memory of the core itself (its Go runtime),
not with the whole app process: the process that runs the core also holds
the loaded libraries, about 140 MB, so the figure on the Statistics card is
never the core's alone. The core's own
figure is in Statistics → Memory → **Core memory**, with the threshold next
to it when a number is chosen. Where: VPN Settings → System → Optimization →
Memory limit. The default is Auto (recommended); a change applies to the
running core at once, without a restart.

Auto sets no threshold: the core watches the free memory of the system
instead and drops its connections only when the phone is actually running
out of memory. 200, 384, 512 and 768 MB set the threshold explicitly: above
it the core drops its connections and frees memory, and close to it the
garbage collector keeps the processor busy, so the phone heats up. With a
number the core still watches the system's free memory as well. A value
just above the usual Core memory figure causes reconnects while you use the
phone. Leave Auto
unless you know what the number is for; a value chosen earlier stays as it
was. If the phone heats up under the VPN or core memory snapshots appear in
Debug → OOM, set Auto first; what else to check is described in
[If something goes wrong](#if-something-goes-wrong--where-to-look).

#### Tunnel sleep mode pauses the whole tunnel on a screen event

The **Tunnel sleep mode** setting decides when the core pauses the tunnel to
save battery. Unlike the WireGuard settings, it acts on the whole tunnel and
fires not on idle time but when the screen turns off or Doze starts. Where:
VPN Settings → System → Optimization → Tunnel sleep mode. Applies from the
next VPN connection.

| Mode | When the tunnel is paused | Cost |
|---|---|---|
| **Never sleep (recommended)**, default | Never | Higher battery use; push notifications and long-lived connections do not break |
| **Lazy sleep** | Only in deep Doze: the screen has been off for a long time and the phone lies still. The pause ends when the phone leaves Doze. | While the phone is in Doze, the tunnel stands still |
| **Aggressive battery saving** | Every time the screen turns off. The pause ends when the screen turns on. | Push notifications, incoming calls and background sync do not arrive while the screen is off |

Aggressive battery saving suits a phone that lies with its screen off for
long periods when incoming messages are not needed. If messenger
notifications go missing, switch back to Never sleep (recommended).

### Core passes settings to the sing-box core

The **Core** tab shows the sing-box core parameters as seven cards: General,
Network, TUN, TLS Fragmentation, Sniff guard, WireGuard and QUIC. Where: VPN Settings →
Core. The app saves the values when you leave the screen and rebuilds the
config on the home screen. What it reports depends on two conditions:

- the VPN is off, or the config does not differ from the running one —
  `Config rebuilt: N nodes`;
- the VPN runs, the config differs, Auto-restart VPN on settings change is
  on — `Config rebuilt: N nodes — reloading VPN`;
- the VPN runs, the config differs, Auto-restart VPN on settings change is
  off — `Config rebuilt: N nodes — restart VPN to apply`.

#### General sets the core log and root certificates

The **General** section sets what the core writes to its log and which
certificates it trusts. Where: VPN Settings → Core → General.

The **Log level** setting sets the level from which the core writes events to
the log: trace, debug, info, warn, error, fatal, panic. The default is `warn`:
warnings and errors only. The core log shows in Debug → Log when App
Settings → Diagnostics → Forward sing-box logs is on (off by default). The app
drops DEBUG and TRACE lines while Verbose (TRACE/DEBUG) in the same place is
off. To see them, you need both conditions: Log level `debug` or `trace`, and
Verbose (TRACE/DEBUG) on.

The **Certificate store** setting picks the root certificates the core uses
to verify TLS servers: `system` (default), `mozilla`, `chrome`. On Android 7.x
and older the system store is outdated: it lacks Let's Encrypt and other
current certificate authorities, and nodes with TLS do not connect. On such
phones pick `mozilla` or `chrome`: a certificate set built into the app.

#### Network sets interface selection and the wait for direct connections

The **Network** section sets which phone network interface the core uses to
go out and how long it waits for direct connections. Where: VPN Settings →
Core → Network.

The **Auto-detect interface** setting is on by default: the core detects the
default network interface by itself.

The **Direct connect timeout** setting sets how long the core waits for a TCP
connection through direct before it gives up. The default is `15s`; the
options run from `5s` to `2m`, and you can type your own value in the form
`15s`, `1m`, `1m30s`. The sing-box core's own value, without L×Box, is `5s`,
and on a mobile network that loses connection setup packets it is not enough.
If sites through direct on a mobile network do not open on the first try,
raise the value to `20s` or `30s`.

The **Align MTU to the path** setting picks the packet size for a node that
runs over a tunnel: behind a detour or in a chain. **Clamp** (default) sets
the size where the node has none and lowers values that do not fit; **Fill**
only sets it where it is missing; **Off** leaves node values as they are.
The core never raises a value.

#### TUN sets the addresses and parameters of the virtual interface

The **TUN** section describes the virtual network interface through which the
phone's apps hand traffic to L×Box. Where: VPN Settings → Core → TUN. IPv6 is
turned on here too, but the decision and the order of steps are described in
[IPv6 in the tunnel](#ipv6-in-the-tunnel-is-off-turn-it-on-only-if-your-network-supports-it).

| Option | What it does | Default |
|---|---|---|
| **IPv4 address** | The tunnel's IPv4 address in CIDR form; for SIP through WireGuard see [the recipe](#sip-calls-through-your-own-wireguard-need-the-same-address-in-tun) | `172.16.0.1/30` |
| **Enable IPv6** | Gives the tunnel an IPv6 address; see the IPv6 section | Off |
| **IPv6 address** | The tunnel's IPv6 address; applies only when Enable IPv6 is on | `fdfe:dcba:9876::1/126` |
| **Split default route** | Sends all traffic into the tunnel as two half-ranges per address family instead of one default route. The traffic is the same; the setting adds no routes of its own. | Off |
| **Bypass the tunnel** | Address ranges (CIDR) that skip the tunnel and the core entirely. Suggestions: `192.168.0.0/16` home LAN, `10.0.0.0/8`, `169.254.0.0/16`, `fe80::/10`. | Empty |
| **TUN interface** | The system name of the interface | `lxbox` |
| **MTU** | The largest packet size on the tunnel interface; 9000 is the sing-box default and fits any network, since the core re-sends TCP at the real network MTU | `9000` |
| **Auto route** | The core manages the routing table by itself | On |
| **Strict route** | The on-screen hint warns: `May break connectivity on some devices` | Off |
| **Stack** | The tunnel's network stack: `go` — the core's own TCP/IP stack, `system` — the stack of Android. `gvisor` and `mixed` chosen in earlier versions now read `go` | `go` |

Turn on Split default route only if the device ignores the VPN's default
route.

**Bypass the tunnel** suits a home NAS or a media server on the local
network: large transfers go straight to the network and do not load the
core. Traffic to these addresses goes without the VPN, and routing rules,
DNS hijack and Statistics do not see it. Do not add networks you reach
through a VPN server, the FakeIP pool (`198.18.0.0/15`) or the tunnel's own
address: the app drops an entry that is not a CIDR or covers the tunnel
address. Such an entry gets a warning sign under the field with the reason,
and a line in the build report. The list applies after a full VPN restart.

#### TLS Fragmentation splits the first hop's TLS handshake

The **TLS Fragmentation** section changes the start of a TLS connection to the
server so that no single packet carries a recognisable signature. The
technique targets DPI behaviour: a traffic classifier that looks for the whole
signature in one packet does not recognise such a connection. All options are
off by default. Where: VPN Settings → Core → TLS Fragmentation.

| Option | What it does | Default |
|---|---|---|
| **TLS Fragment** | Cuts the ClientHello into small TCP segments | Off |
| **TLS Record Fragment** | Splits the handshake into several TLS records. The on-screen hint advises starting with this one. | Off |
| **Fallback delay** | The wait time when automatic detection fails. Applies only if TLS Fragment or TLS Record Fragment is on. The app replaces a value the core cannot parse with `500ms`. | `500ms` |
| **Mixed-case SNI** | Changes the letter case in the server name: `WwW.gOoGle.CoM`. Servers accept any case (RFC 6066); it helps only against letter-by-letter name matching. | Off |

The options act only on servers the phone connects to directly. A server
with a detour runs its TLS inside the hop, where the classifier does not see
it; there [Sniff guard](#sniff-guard-hides-the-server-name-from-relays-that-redirect-by-it)
decides. Exceptions:

- REALITY nodes do not get Mixed-case SNI: the server matches the name byte
  for byte. Fragmentation applies to them like to other nodes; if a REALITY
  server stops accepting the split handshake, set the option to **Off** on
  that server or its subscription;
- NaiveProxy and MASQUE nodes over HTTP/3 do not get fragmentation;
- Mixed-case SNI leaves Punycode parts of the name (`xn--…`) untouched.

The app chooses the letter case for Mixed-case SNI once, when it builds the
config, and keeps it while the tunnel runs.

The section sets the default for all servers. The same four options can be
overridden for one subscription or folder (its settings tab, **TLS** section)
and for one server (the server's Node tab, **TLS** section, under
Detour). Each option is resolved on its own: server, then
subscription or folder, then the global section; **Default** takes the value
from the level above, and the row shows which one. **Off** on a server turns
the option off for it even when it is on globally. A server behind a detour
gets nothing — its section says so.

#### Sniff guard hides the server name from relays that redirect by it

The **Sniff guard** section protects a node behind a relay or router that
reads the server name (SNI) from the first handshake packet and redirects
the connection by that name. Such a relay sends a node with a masked SNI
(REALITY, WARP, a fake SNI) to the wrong address, and the node looks dead.
The core hides the first packet and learns from connection outcomes which
paths need it. Where: VPN Settings → Core → Sniff guard.

| Option | What it does | Default |
|---|---|---|
| **TLS method** | Record fragment — several TLS records, no delay; Fragment — TCP segments with a pause; Delay — two pieces with a 300 ms pause; Off — no protection. | Record fragment |
| **QUIC method** | For MASQUE, Hysteria2, TUIC, XHTTP over HTTP/3 and AWG with QUIC masquerade. Decoy byte — one junk byte before the first packet, servers drop it; Delay — the second handshake packet waits 300 ms; Off. | Decoy byte |
| **Only nodes with a masked SNI** | Protects only nodes whose SNI differs from the server address. Off: every node that supports the protection gets it. | On |
| **Remember relays across restarts** | Keeps what the core has learned about each relay across restarts and config changes. Off: every start learns again. | Off |

Paths through direct, SSH and SOCKS start unprotected; paths through other
relays start protected. The core switches a path when a node fails one way
and connects the other. The decoy byte is never sent through a SOCKS relay.
Node checks use the same protection as the tunnel.

#### WireGuard puts idle WireGuard tunnels to sleep

The **WireGuard** card puts WireGuard and AmneziaWG tunnels to
sleep when no traffic has passed through them for a while, and wakes them on
the first request. Sleep frees memory and saves battery; the cost is that the
first connection through a woken tunnel waits longer than usual. Where: VPN
Settings → Core → WireGuard.

The card splits tunnels into two kinds. A tunnel on the active route is the
node selected in a direction, or a node in the pool of an auto twin: the group
that picks the direction's node by itself when the Include auto (urltest)
checkbox is on in the direction editor (see
[Directions](#2-directions-sets-the-exits)). The other
WireGuard nodes from subscriptions and folders are off the route: no traffic
goes to them until someone selects them.

| Option | What it does | Default |
|---|---|---|
| **Suspend idle tunnels** | Puts off-route tunnels to sleep after idle time. Options: Off, 30 seconds, 2 minutes, 5 minutes. | 30 seconds |
| **Suspend active-route tunnels** | Also puts tunnels on the active route to sleep after a long silence, for example at night. Options: Off, 5, 15, 30 minutes, 1 hour. The first connection after sleep takes one extra round trip to the server. | 5 minutes |
| **Lazy tunnel build** | Builds a tunnel on the first request to the node, not at VPN start. With dozens of WireGuard nodes it saves memory; the first connection to a node waits for the build. | On |
| **Built tunnels limit** | How many tunnels stay built at the same time: 0 (no limit), 3, 5, 8, 12. The core tears down the extra ones and builds them again on request. | 5 |

The three lower options work only while Suspend idle tunnels is on. At Off
their rows grey out, tunnels do not sleep, and the app does not pass lazy
build to the core: the core builds tunnels by its own rules. Built tunnels
limit also requires Lazy tunnel build to be on. A greyed row shows a switch as
off and a list as `Not in effect`; the saved value comes back when the row is
active again.

One more option works whether or not tunnels sleep. It applies to tunnels
without a detour:

| Option | What it does | Default |
|---|---|---|
| **Connected tunnel socket** | More upload speed for a tunnel with one peer, a fixed server address and no listen port. A server that moves to a new address is heard only after the next handshake retry. Not yet tested on a phone that switches between Wi-Fi and mobile data. | Off |

A direction's auto twin has its own node check. Where: direction editor →
Include auto (urltest). The group tests the pool's nodes once per Interval
(`15m` by default). Idle timeout (`30m` by default) is the time without
traffic through the group after which the tests stop. If Suspend active-route
tunnels is shorter than Idle timeout, a test wakes a sleeping tunnel for one
handshake. With the defaults this is what happens: pool tunnels fall asleep
after 5 minutes of silence and wake for every test while traffic goes through
the group.

| Situation | What to do |
|---|---|
| The first connection through a WireGuard node after a pause waits noticeably longer | Suspend active-route tunnels → Off: the selected node does not sleep |
| There are dozens of WireGuard nodes, and the core hits Memory limit | Built tunnels limit → 3 |
| Every new node answers with a delay when you switch | Lazy tunnel build → off: the app stops passing lazy build to the core, and the core builds tunnels by its own rules |
| Tunnels must not sleep at all | Suspend idle tunnels → Off |

#### QUIC closes idle MASQUE tunnels

The **QUIC** card holds **MASQUE idle timeout**: a MASQUE tunnel that
carried no traffic for this long closes and reconnects on next use. Options:
Off (default), 2, 5, 15 and 30 minutes. It applies to all
MASQUE nodes. With Off, the longest of the nodes' own idle timeouts is used; if a
node has none, tunnels stay up.
Where: VPN Settings → Core → QUIC.

### Mode selects the operating mode and tunnel options

The **Mode** tab sets how traffic reaches L×Box. Where: VPN Settings → Mode.
The VPN / Proxy / VPN + Proxy selector and the local proxy options are
described in
[Operating mode](#operating-mode-tunnel-local-proxy-or-both), the Allow VPN
bypass switch in
[Allow VPN bypass](#allow-vpn-bypass-lets-apps-go-past-the-tunnel).

In Proxy mode the **Tunnel options** group holds only Allow Tailscale SSH
server: without a tunnel the other options have nothing to apply to.

| Option | What it does | Default |
|---|---|---|
| **Keep VPN on exit** | The VPN keeps running when the app is swiped away from the recent apps list. Off: a swipe stops the VPN. | On |
| **Allow VPN bypass** | See the Allow VPN bypass section | Off |
| **System HTTP proxy** | Tells apps on the VPN network the address of the local HTTP proxy. Apps that honour the system proxy (Chrome, Play) connect through it to the core over TCP, without QUIC. | Off |
| **Allow Tailscale SSH server** | Lets people in your tailnet log in to this device over SSH, if your own Tailscale server has `ssh_server` turned on in its JSON. The setting stays on this device: a backup does not carry it. | Off |

System HTTP proxy works on Android 10 and later; on Android 9 and older the
switch toggles, but apps do not receive the proxy address. Apps that do not
read the system proxy go through the tunnel as usual.

---

## App Settings controls the app's behavior, not the traffic path

The **App Settings** screen gathers the settings of L×Box itself: startup and
updates, appearance, subscription downloads, Android permissions, debugging
and automation. Routes, DNS and the operating mode live on other screens —
Routing and VPN Settings. Where: main menu ≡ → App Settings. The screen has
five tabs: General, Appearance, Subscriptions, Diagnostics, Automation.

The defaults work without any setup. Open the screen when the VPN has to
come up and restart on its own, when a subscription returns no nodes, or
when the developer asks for a core log.

### General controls VPN startup and update checks

The **General** tab decides what the app does without you: brings up the
VPN after the phone boots, applies edits, checks for new versions. Where:
App Settings → General.

| Option | What it does | Default |
|---|---|---|
| Usage region | The country where you use the app. Get WARP picks the SNI name by it: a new WARP server over MASQUE starts with a known site of your country. On a fresh install it also turns on Ru internet segment (RU) or China internet segment (CN). | Auto |
| Auto-start on boot | Brings up the VPN after the phone boots. | off |
| Auto-restart VPN on settings change | Applies every config change to the running tunnel by itself. | off |
| Quick Settings tile | The Add button adds the L×Box tile to the notification shade. | — |
| Home-screen shortcut | A hint without a switch: shortcuts on the app icon. | — |
| Check for updates on launch | Asks github.com for a new version once every 24 hours. | set by your answer to the question on first launch |
| Auto-ping after connect | Pings the nodes of the current direction 5 seconds after connecting. | on |
| Parallel checks | How many servers the ping and Test servers measure at once, 1 to 100. Fewer requests look quieter to the network; more finish faster. | 10 |
| Node budget | How many nodes the app holds in all: manual servers and folder members first, the rest is shared between enabled subscriptions. A subscription above its share keeps its first nodes and shows «N of M nodes» with ⚠; the reason appears on a tap on ⚠ and on the subscription screen. Above 1000 the app may freeze or be killed by the system. | 1000 |
| Haptic feedback | Vibrates when you tap the connect button, pick a node, refresh a subscription by hand, and when the core stops responding. | on |
| Backup & restore | Opens the screen that moves settings through a file. | — |

To have an edit in Routing, DNS or on a server reach the tunnel without
tapping the banner, turn on **Auto-restart VPN on settings change**. The
cost is a drop: per the on-screen hint, each apply stops the tunnel for
about 3 seconds and closes open connections. Without the option, edits wait
for a VPN restart, and the home screen shows the banner Config changed —
restart VPN to apply.

The restart runs inside the running VPN service: L×Box does not hand the
system VPN back to Android, and the core starts again with the new config and
a new virtual interface. Open connections close, and apps open new ones once
the tunnel is back. When the VPN stops completely (Stop, a crash, a kill by
the system), apps go out over the plain network. Android closes that gap with
its own settings: the gear next to L×Box in Android's VPN settings →
"Always-on VPN" and "Block connections without VPN". With the second one,
apps on the Deny-list lose the internet; see
[Common problems](#common-problems-symptom-cause-action).

| Situation | What to choose |
|---|---|
| The edit must work at once; dropped connections are acceptable | Auto-restart VPN on settings change on |
| Edits pile up; the restart happens at a moment you choose | Option off; you restart the VPN from the banner |

While the option is on, subscriptions hide their On update setting: the new
node set after a subscription refresh also applies at once. Turning the
option off gives each subscription back its own choice — see
[The subscription screen](#the-subscription-screen-has-four-tabs-nodes-settings-source-filters).

**Auto-start on boot** brings up the VPN after the phone boots, so a reboot
does not leave the phone without a tunnel. To keep Android from stopping
the VPN while idle, also check the Battery optimization row on the
Diagnostics tab.

**Usage region** sets the country for which Get WARP picks SNI domains for
WARP servers. A new server over MASQUE starts with a known site of the country, and
the automatic setup tries well-known names first, then two names of the country, then others. Tapping the row opens a list:

| Choice | What it does |
|---|---|
| Auto (default) | The mobile network's country; without one, the SIM card's country; without one, the country from the phone's language settings. The row shows the result: `Auto · RU` or Auto · country not detected. |
| Not set | No region: the common domain set. |
| RU, BY, KZ, CN, IR, TR | The set of this country. For WireGuard only RU has its own. |
| Other country code… | Any two-letter country code. A country without its own set gets the common one. |

The **Quick connect** section adds a tile to the notification shade and
reminds you of the icon shortcuts; how to use them is in
[Quick connect](#quick-connect-the-vpn-turns-on-without-opening-the-app).
On Android 13 and later, the Add button on the Quick Settings tile row
brings up the system prompt to add the tile. On older versions, L×Box shows
how to drag the tile into the shade by hand. The Connect and Disconnect
shortcuts on the icon work on Android 11 and later.

**Check for updates on launch** asks github.com for the latest version
number once every 24 hours. If a new one is out, a message about it appears
at the bottom of the screen on the next app launch, not on top of the
running app. Tapping the message opens the release page where the app was
installed from: GitHub, Google Play or F-Droid. The Later button closes the
message until the next launch; Ignore closes it for this version for good.
Below the switch are the time of the last check (Last check) and the Check
now button: it checks at once, regardless of the switch and the interval.
A long press on the version on the About screen copies it together with where
the app was installed from: put this line in a bug report.

The default is set by the Check for updates? question on first launch:
Enable turns the check on, Skip turns it off. If you close the question with
the Back button, the check turns on for a GitHub install and stays off for a
Google Play or F-Droid install: the store installs updates there. While the
option is off, the app contacts GitHub neither for updates nor for the
news of the L×Box chat: they come from a copy inside the app.

**Auto-ping after connect** pings the nodes of the direction selected on the
home screen 5 seconds after connecting: during this pause the core brings up
the exits. The ping repeats after the core reloads with a new node set. Each
node is checked once: a direction with 200 nodes means 200 checks on every
connect. WARP (MASQUE), OpenVPN, OpenConnect, IKEv2 and SSTP servers that did
not answer are checked once more in 10 seconds: they need time to connect.
Turn the option off if you want pings only on the button.

**Haptic feedback** vibrates when you tap the connect button and when you
pick a node. A manual subscription refresh gives different vibrations for
success and failure. A separate vibration fires when the core stops
responding and the app considers the tunnel dead. If Touch feedback is off
in Android, there is no vibration whatever the option's value.

The **Backup & restore** row opens the screen for moving settings — see
[Backup moves settings to another device](#backup-moves-settings-to-another-device).

### Appearance changes the theme, layout and language

The **Appearance** tab sets how the interface looks. Options apply at once,
without restarting the app. Where: App Settings → Appearance.

| Option | What it does | Default |
|---|---|---|
| Appearance: System, Light, Dark | The theme. System follows the Android theme. | System |
| System colors | Takes the accent color from the wallpaper palette (Material You). Shown where Android provides the palette: Android 12 and later, not on TV. | off |
| Allow rotation | Allows landscape orientation when the device rotates. Respects the system auto-rotate setting. Off — the screen stays in portrait. | off |
| Two columns on wide screens | Shows the node list in two columns if the window is at least 600 dp wide and manual sorting is off: tablet, landscape, split screen. | on |
| Language | The interface language. | System default |

Turn on Allow rotation on a tablet or on a phone in a dock, where the app
stays in landscape. The Language choices and what gets translated are in
[App language](#app-language).

When the node list on the home screen would show fewer than 5 rows — a phone
in landscape, a large font, split screen — the header scrolls away with the
list: the title, Start/Stop, Direction, traffic and the Nodes line move up
together with the nodes. On a wide screen Start/Stop and Direction then share
one line. Otherwise the header stays in place.

### Subscriptions sets when subscriptions download and which client fetches them

The **Subscriptions** tab sets how subscriptions update and which client
L×Box presents itself as to the provider when downloading. The values are
shared by all subscriptions; a single subscription sets its own in the Fetch
identity section of its screen — see
[The subscription screen](#the-subscription-screen-has-four-tabs-nodes-settings-source-filters).
Where: App Settings → Subscriptions.

| Option | What it does | Default |
|---|---|---|
| Auto-update subscriptions | Updates subscriptions on events and on a timer. | on |
| Update disabled subscriptions | Updates disabled subscriptions too. Active only while Auto-update subscriptions is on. | off |
| Custom User-Agent | The User-Agent string for subscription downloads. | `LxBox-android/<version>` |
| Send HWID | Sends the device identifier and headers about the device. | on |

**Auto-update subscriptions** checks subscriptions when the app launches,
when the app returns from the background, 2 minutes after the VPN connects
and after the VPN disconnects. While the app runs, the check repeats once an
hour. Only a subscription whose Update interval has expired gets updated:
24 hours by default, or the period the provider sent. A subscription with
`Don't auto-update (manual only)` selected in Update interval never updates
automatically. The ⟳ button on the Servers screen updates subscriptions
whatever the option's value.

**When subscriptions and rule sets update.** While the app window is open,
subscriptions are checked:

- when the app window opens;
- when you return to a minimized app;
- 2 minutes after the VPN connects;
- right after the VPN disconnects;
- once an hour;
- by the ⟳ button and the **Update** item, at any time.

Rule sets (`.srs` lists in rules and presets) are checked 30 seconds after the
app window opens and 30 seconds after the VPN connects, while the window is on
screen. After a check without errors, they are not checked again until the
window is opened anew; a failed check is retried once after 20 seconds,
and then when the network comes back or changes.

With the window closed or minimized, Android wakes the app about once an hour
when a network is available. If the Update interval of a subscription or the
Check for updates interval of a rule set has passed, the app downloads it
without opening the window and without a notification, then rebuilds the
config. The next VPN start, including from the quick settings tile, uses the
new config. A running VPN restarts on it only if On update of the subscription
is Rebuild and reload core or Auto-restart VPN on settings change is on; for
rule sets, only the second. When you open the app, a blue banner says what
was updated. If the core does not accept the new config, the VPN stops and its
notification gives the reason. With Auto-update subscriptions off, the app is
not woken at all, for subscriptions and rule sets alike.

Limits of the update with the window closed:

- a subscription that failed 5 times in a row is not downloaded until it
  updates from the window or with ⟳;
- a rule set that failed to download is tried again after a day;
- Android postpones the wake-up in battery saving, and the firmware of Xiaomi,
  Huawei, Oppo and similar phones may delay or skip it; then the update runs
  when you open the app;
- after the app itself is updated, the first update runs when you open the
  app.

If 5 attempts to update a subscription fail in a row, it stops updating
automatically until the app restarts. A retry for one subscription comes 15
minutes or more after the previous attempt. The ⟳ button lifts these limits.
Automatic updates download subscriptions one at a time with a pause. The ⟳
button downloads up to 10 at a time, up to 4 from one host, without a pause,
and rebuilds the config once at the end.

**Update disabled subscriptions** keeps the node list of disabled
subscriptions fresh: when you enable such a subscription, it has the current
node set at once. Nodes of a disabled subscription do not enter the config.

Some panels choose the response format by User-Agent and give the full
config only to specific clients. If a subscription loads but its nodes do
not work, change **Custom User-Agent** and refresh the subscription. The
Client presets icon in the dialog fills in the string of a popular client:
Happ, v2RayTun, Streisand, Karing, v2rayNG, Hiddify, sing-box. The LxBox
(default) choice and an empty field restore the standard string.

**Send HWID** sends the device identifier (HWID) and three headers about the
device with every subscription download. Panels with a device limit require
it, Remnawave for example: without the HWID, such a panel returns a single
node instead of the list, with a name the panel sets, for example "App not
supported". Once the option is on, four rows appear below the switch:

| Row | Default value |
|---|---|
| HWID · x-hwid | A UUID; the app creates it at start while the option is on and no HWID is stored yet. The Regenerate button creates a new one. |
| x-device-os | `android` |
| x-ver-os | The phone's Android version |
| x-device-model | The phone's model |

Each row is edited with the pencil. An empty field restores the default:
`android` for `x-device-os`, the phone's data for `x-ver-os` and
`x-device-model`.

Send HWID has been on by default since 2.25.16. An install updated from an
older version where the switch was never touched starts sending the HWID with
the next subscription update; a switch turned off by hand stays off. A panel
with a device limit then sees the install once more, now with a name; the old
nameless device is removed in the panel.

### Diagnostics shows Android permissions and turns on debugging

The **Diagnostics** tab shows whether Android interferes with the VPN in the
background and turns on logs for troubleshooting. It has two sections:
System setup — Android permissions; Developer — logs and the Debug API.
Where: App Settings → Diagnostics.

The rows of the **System setup** section are not switches but permission
states: a green icon means the permission is granted, a red one means it is
not. Tapping a row leads to where the permission is granted; when you return
to the screen, the app re-reads the state.

| Row | What it checks | If red |
|---|---|---|
| Battery optimization | Whether L×Box is excluded from battery optimization | Android may suspend the VPN while idle. A tap brings up the system prompt to exclude L×Box; on some firmware, the general optimization list opens instead. |
| Notifications | Whether notifications are allowed | Android may restrict the VPN service. A tap requests the permission; after a refusal, it opens the app settings. |
| Location (background) | Background location access | Rules that list Wi-Fi networks in the NETWORK section cannot see the network name. The caption names the cause: Precise location permission missing — precise location is not selected; Location is turned off — location is off. |
| Nearby Wi-Fi devices | Access to nearby Wi-Fi devices, required on Android 13 and later | The network name and BSSID are unavailable. |
| App info (OEM power settings) | Nothing: the row leads to the system App info screen | — |

If the VPN disconnects when the screen is off, check Battery optimization
and App info (OEM power settings). Before opening App info, the app shows
the Find these toggles hint: allow autostart and background activity, remove
battery restrictions. Where these switches are depends on the manufacturer:
Xiaomi, Samsung, Oppo, Huawei and Google Pixel hide them in different
places.

Location (background) and Nearby Wi-Fi devices are required by rules that
list Wi-Fi networks by name and by recording of visited networks: without
them, Android returns `<unknown ssid>` instead of the network name. A rule
that checks only the network type (Wi-Fi, Cellular, Ethernet) or Metered
networks only needs neither permission. The NETWORK section is described in [Rules](#3-rules-sets-exceptions-and-the-default-exit).

The **Developer** section is for troubleshooting — your own or at the
developer's request in an issue:

| Option | What it does | Default |
|---|---|---|
| Debug API | An HTTP server for debugging from a computer over adb. | off |
| Lock config (debug) | Actions in the interface do not rebuild the config. Visible while Debug API is on. | off |
| Forward sing-box logs | Writes the core log to Debug → Log, Core filter. Applies after an app restart. | off |
| Verbose (TRACE/DEBUG) | Adds the detailed TRACE and DEBUG levels to the core log. The switch is active while Forward sing-box logs is on; no lines appear until the app restarts after Forward sing-box logs is turned on. | off |
| Auto-record visited Wi-Fi networks | Remembers Wi-Fi networks for the NETWORK section of rules. | off |

**Debug API** and **Lock config (debug)** serve debugging from a computer:
the server, token, port and config pin — [Advanced user guide → Debug API](ADVANCED_USER_GUIDE.md#debug-api).

**Forward sing-box logs** writes the core log into the app's common log.
The core reads this option once, when the process starts, so a VPN restart
is not enough: the app has to restart. The Quit & reopen app button below
the options does this: it closes the app process and stops the VPN; you
open the app again by tapping its icon.

**Verbose (TRACE/DEBUG)** fills the log fast on live traffic. Turn it on
while you reproduce the problem and turn it off right after.

#### A core log for an issue takes six steps

1. App Settings → Diagnostics → turn on **Forward sing-box logs**. The
   message Saved. Force-stop & reopen app to apply. appears.
2. Tap **Quit & reopen app** → Quit. The app closes and the VPN stops.
3. Open the app by tapping its icon and connect the VPN.
4. If the details are not enough, turn on **Verbose (TRACE/DEBUG)**.
5. Reproduce the problem and open Debug → Log, Core filter. Core lines
   appear in the log.
6. Copy the log with Copy log in the Debug screen menu and turn off
   Verbose (TRACE/DEBUG).

**Auto-record visited Wi-Fi networks** builds the network list for the
NETWORK section of rules. A network where the phone stayed for 5
minutes or longer enters the Pick saved list of the rule editor: Routing →
Rules → rule → NETWORK → Wi-Fi → Pick saved. Short connections in passing are
not recorded. The list is stored only on the phone. Without the option, only
the Add current and Manual buttons add to it.

> ⚠️ Turning off Auto-record visited Wi-Fi networks does not delete the
> recorded networks. Remove a network with the Remove from history cross in
> the Pick saved list.

The **Automation** tab opens the VPN to commands and events of Tasker,
MacroDroid and other apps: [Advanced user guide → Automation tab](ADVANCED_USER_GUIDE.md#automation-opens-the-vpn-to-commands-from-other-apps).
The AI assistants section of the same tab lets an AI assistant check why an
address does not open, route an app and switch connections:
[AI assistants and your network](AI_ASSISTANT.md).

---

## The app runs as two processes: the window and the VPN

Since 2.25.23 L×Box is two Android processes, and each one ends when it is no
longer needed. A loaded library cannot be unloaded from a live process; only
ending the process returns its memory. Before the split, the interface stayed
in memory next to the tunnel after the window was closed.

| Process | What lives in it |
|---|---|
| `com.leadaxe.lxbox:bg` | The VPN service and the sing-box core, the notification, the Quick Settings tile, automation, the Taildrop windows. |
| `com.leadaxe.lxbox:ui` | The window: every screen of the app. It does not load the core and gets its data from `:bg`. |

Which process is alive depends on two things: whether the VPN is on and
whether the window is open.

| State | Processes | Memory, MB |
|---|---|---|
| VPN on, window never opened (started from the tile or by automation) | `:bg` | about 105 |
| VPN on, window open | `:ui` + `:bg` | about 220 |
| VPN on, window closed | `:bg` | about 110 |
| VPN off, window open | `:ui` + `:bg` without the core | about 115 |
| VPN off, window closed | none | 0 |

The figures were measured on an Android 16 emulator; on a phone they differ
with the config and the load. While the window is open, two processes take
more than one did. The gain comes when the window is closed: memory returns
to the `:bg` figure, where it used to stay at about 240 MB.

Swiping the app away from the recent apps closes the window and leaves the
VPN running. Stop and then swipe frees everything.

**What the memory of `:bg` consists of.** The core takes most of it: its code
(the `libbox` library, about 29 MB) and its working memory — connections, DNS
cache, rules — shown as **Core memory** in Statistics → Memory. The rest is
the Android runtime and the system libraries every process loads; the app's
own service code is about 1.5 MB. Memory limit is compared with Core memory,
not with the process figure (see
[Memory limit](#memory-limit-is-a-threshold-for-the-cores-own-memory)).

**What the Memory sheet shows.** A tap on the memory card in Statistics opens
the Memory sheet. Every figure belongs to `:bg`, the process that runs the
core, not to the window. A tap on a row copies its value.

| Group, row | What it means |
|---|---|
| Process → RSS | All physical memory of the process; the same figure as on the card. Libraries shared with other apps are counted in full, so it is the largest number. |
| Process → Core memory | The core's own memory, reported by its Go runtime. With a Memory limit set, the threshold stands next to it: `42 MB / 200 MB`. |
| Process → Total PSS | The process memory with shared libraries divided among the apps that use them. Android's Running services shows this figure. |
| Process → Swap | Memory the system moved to compressed swap. Shown only when above zero. |
| Breakdown → Native heap | Memory of native code. The core's working memory is here: WireGuard buffers, connections, caches. |
| Breakdown → Java/Dalvik heap | Memory of the app's own service code. |
| Breakdown → Graphics | Graphics buffers; close to zero, since `:bg` has no interface. |
| Breakdown → Code | Loaded code: the core library `libbox` and system libraries. |
| Breakdown → Stack, System, Other | Thread stacks, memory the system attributes to the process, and what fits no other category. |
| Native heap → Allocated | Native memory in use right now. |
| Native heap → Reserved | Native memory taken from the system; larger than Allocated, the spare is kept for the next requests. |
| Core runtime → Goroutines | Parallel tasks inside the core; grows with connections and tunnels. |
| Core runtime → Connections in / out | Open connections: incoming from apps, outgoing to servers. |

"How much the app takes" is Total PSS; "how much the core takes" is Core
memory. If Core memory is small while Native heap and RSS keep growing,
send a dump (Debug → Share dump): it looks like a leak or too many WireGuard
tunnels.

**How to check.** Android Settings → Developer options → Running services →
L×Box lists the live processes by name. With the VPN on and the window
closed it shows "1 process and 1 service" and the process
`com.leadaxe.lxbox:bg`. The line "Main process in use" under it is Android's
standard caption for the process that holds the service; it does not mean
the window is still alive. A live window is a second row,
`com.leadaxe.lxbox:ui`.

---

## Common problems: symptom, cause, action

**The app is in the Allow-list, but the VPN does not affect it.**
The Allow-list only admits traffic into L×Box; Default traffic in Routing →
Rules decides where it goes. With Default traffic = Direct, admitted apps
go out directly. Set **Default traffic** = VPN.

**The VPN started working after you added L×Box to the Allow-list.**
That was not the cause: Default traffic = VPN was, if it changed at the same
time. L×Box's own service traffic and DNS bypass the tunnel; L×Box does not
need the tunnel.

**You picked a direction or a server on the home screen, but traffic goes elsewhere.**
The direction list on the home screen chooses which direction you see and
which server that direction uses; it does not send traffic there. Traffic
goes where Rules send it, and the rest goes to Default traffic. A tap on a
server changes the server of the direction shown, and traffic reaches it
only if a rule or Default traffic points to that direction. To move all
traffic, change **Default traffic** (Routing → Rules, the last row). The
list opens on the direction picked last, after an app or VPN restart too; if
that direction is gone, on the first one in the list.

**Different apps need to go through different servers.**
Make one direction per exit: Routing → Directions → Add direction, then pick
its server on the home screen or limit it with Node filter (regex). Then add
one rule per app in Routing → Rules: the app in APPS, Action = its
direction. Apps without a rule follow Default traffic.

**Only the browser needs the VPN; everything else goes direct.**
Tunnel apps → Allow-list with only the browser in the list; Default traffic =
VPN. L×Box does not see the other apps.

**Everything needs the VPN, but without ads and with `.ru` direct.**
Tunnel apps → Off; Default traffic = VPN; two rules in Rules: ads → Block,
`.ru` → Direct.

**After a node switch, a download or call keeps going through the old server.**
Open connections stay on the server where they started until they close,
unless **Interrupt connections on switch** breaks them. There are two
checkboxes: in a direction for any switch (on by default), in an auto group
for automatic switches (off by default). If connections stay on the old
server after a manual switch, check that the box in the direction was not
turned off. Details are in the
[Directions](#interrupt-connections-on-switch--two-checkboxes-for-two-events)
section.

**DNS queries are visible to the ISP or bypass the VPN.**
By default, app DNS queries do not go through the ISP's resolver: DNS Final =
the `dns_shield` group, six encrypted resolvers that go direct.
To hide domains from everyone on the path, set **DNS Final** to an encrypted
server (`google_doh`, `cloudflare_dot`) or to a server with Outbound = the VPN
direction. For internal resolution, Default Domain Resolver must not be
`local_dns_resolver`.

**Servers of a new subscription or folder get no traffic.**
A subscription and a folder are sources of servers; they carry no traffic by
themselves (see [What is what](#what-is-what)). Check that their servers land
in the active direction (the direction's filter is empty or matches their
names) and that **Default traffic** = VPN.

**Sites stopped opening after you turned IPv6 on, Russian ones more often.**
A network with broken IPv6 behaves this way: a domain resolves to an IPv6
address, and the connection hangs. Turn off **Enable IPv6** (VPN Settings →
Core → TUN) and restart the VPN. Details are in the IPv6 section above.

**Settings changed, but behaviour did not.**
Changes reach the running tunnel after the config is rebuilt and the VPN
restarts; a banner on the home screen reminds you. The banner checks against
the running core: if there is nothing to apply, it does not appear. To make
the VPN restart by itself, turn on App Settings → General → **Auto-restart VPN
on settings change**.

**The banner `Config changed — restart VPN to apply` keeps coming back, although nothing was changed.**
In versions up to 2.26.0, with the VPN on, every config rebuild showed the
banner: a subscription update, saving settings without changes. With
Auto-restart VPN on settings change on, each such rebuild also restarted the
tunnel. The cause is a known error: the saved config was compared with the
running one in a different form. Version 2.26.1 compares them in the same
form, and the banner shows only after a real change.

**The subscription holds a single "App not supported" node instead of servers.**
The provider's panel requires a device identifier (HWID) and returns a
placeholder until it gets one. **Send HWID** is on by default; if it was
turned off, in App Settings → Subscriptions or in the subscription's
settings, Fetch identity section, turn it on and update the subscription.

**After a direction switch, pings disappeared or turned grey with `~`.**
Each direction has its own measurements: directions have different test
addresses and timeouts. A dimmed number with `~` is the latest measurement from
another direction or from the core's check of an auto group, shown for
reference. Run a mass ping in the current
direction, and the numbers become its own.

**The subscription's "Auto | Best server" entry shows as a single row.**
This is an auto node: one entry with a pool of servers inside and automatic
selection. The row shows the mode and contents, for example `🚦 [15/7]`. You
do not need to expand it into separate servers: the core keeps to the live
ones by itself.

**All servers show ERR, yet the same servers work in another client.**
L×Box resolves server names with **Default Domain Resolver** (Routing →
DNS). A resolver that goes through the tunnel cannot answer before the tunnel
is up, and the tunnel needs the server's address first: no node connects.
Set Default Domain Resolver to a server that goes direct and works on this
network: `dns_shield` (default), `google_doh` or `cloudflare_dot`. Plain UDP
servers go through the tunnel and do not fit there. If names resolve, check
the ping itself:
[Ping is a request through the node](#ping-is-a-request-through-the-node-not-a-tcp-check).

**An OpenVPN profile is not accepted.**
The app shows the reason; what to do depends on it:

| Message | Cause | Action |
|---|---|---|
| `The profile refers to a separate file: …` | A certificate or key lies in a file next to the profile | Ask for a profile with the certificates inside, or fill in the **OpenVPN** tab of Add server and load each file with **From file…** |
| `TAP profiles are not supported, only TUN` | The profile is for a TAP device | Ask the administrator for a TUN profile |
| `The private key is protected by a passphrase` | The core cannot open such a key | Remove the passphrase: `openssl pkey -in client.key -out client-plain.key`, put the result into the `<key>` block |
| `PKCS#12 keys are not supported` | The certificate and key are packed into one `.p12` or `.pfx` file | Unpack it with `openssl pkcs12 -nodes` and put the parts into the `<ca>`, `<cert>` and `<key>` blocks |
| `The profile uses XOR obfuscation (scramble)` | The server expects masked packets, and the core cannot send them | Ask the provider for a profile without `scramble` |
| `The profile asks for a one-time code` | The account has two-factor sign-in | Ask the administrator for a profile without a one-time code |
| `This is a server profile, a client one is needed` | The server's settings file was taken | Take the client profile: it has the lines `client` and `remote` |
| `The profile has more than one of tls-auth, tls-crypt and tls-crypt-v2` | The profile was put together from several | Leave the block the server uses, delete the rest |
| `The profile is damaged: line …` | A block or a quote is not closed: the file was cut short | Copy or download the profile again |
| `This file is not an OpenVPN profile.` | **Load .ovpn file…** was given another file | Pick the `.ovpn` file |

**An OpenVPN server is added with the warning `The profile asks for a username and password`.**
The profile does not hold them, and the server refuses the connection without
them. Enter both on the server's **OpenVPN** tab. Many providers have a separate
username and password for manual setup, different from the account ones. For a
server from a subscription, first make your own copy with **Duplicate to
servers**, enter them there and turn the copy on.

**An OpenVPN server connects, but HTTPS pages stall.**
The packets may be too large for the path. On the server's **OpenVPN** tab,
Advanced block, set a lower **MTU** (576 to 1500; empty means the value from
the server).

**The VPN stops in the background on Xiaomi, Samsung, Oppo, Huawei and similar phones.**
The manufacturer's firmware closes background apps on top of Android's battery
optimization. Check four things:

1. App Settings → Diagnostics → **Battery optimization** is green.
2. App Settings → Diagnostics → **App info (OEM power settings)** → battery:
   no restrictions. On Xiaomi and HyperOS also turn on Autostart.
3. Lock L×Box in the recent apps list, so the firmware cleaner does not close
   it.
4. VPN Settings → Mode → **Keep VPN on exit** is on: without it a swipe from
   the recent apps stops the VPN.

An empty Debug → Crashes after such a stop points at the firmware: the list
records only crashes of the core, and a kill by the system leaves no report.
The stop reason `Another VPN app took the system VPN slot` means something
else: another VPN app, often one with Always-on, took the only system VPN
slot.

**The VPN does not start: `validate dns rule[N]: Legacy Address Filter Fields in DNS rules is deprecated`.**
The core got a DNS rule whose rule-set has only IP addresses. The app leaves
such rules out of the config by itself; the error remains when the core could not
read the list or the rule comes from a mixin. In that rule set Answer = Default
and IP version = Not set, or delete the DNS rule or the mixin.

**The VPN does not start: `initialize cache-file: timeout`.**
The previous core instance has not released its cache file yet. The app
deletes the cache file and tries once more by itself; FakeIP addresses,
nodes chosen in groups and the cache of downloaded rule lists start over.
If the start still fails, stop L×Box from Android settings (App info → Force
stop) and start the VPN again. Routing → DNS → **Clear DNS cache** drops
the cached answers of the running core, including those kept after a restart;
the connection stays up, and FakeIP addresses and nodes chosen in groups stay.
With the VPN off the button only says that the cache can be cleared while the
VPN is running.

**Rules for apps do not work in Proxy mode.**
In Proxy mode apps connect to the local proxy, and the core does not learn
which app opened the connection. Conditions in APPS and the Tunnel apps list
have no effect there. Use VPN or VPN + Proxy mode for rules by app. To tell
proxy traffic apart, use the INBOUND section of a rule. A second proxy port
is added with a mixin: [Mixins](#mixins-keep-your-edits-through-rebuilds).

**Apps on the Deny-list have no internet while Android's "Block connections without VPN" is on.**
A Deny-list app goes past the tunnel, and with this Android setting nothing
goes past the VPN. Remove the app from the Deny-list and add a rule for it
in Routing → Rules with Action = direct: its traffic enters L×Box and goes
out directly.

**A foreign site goes direct through Ru internet segment.**
The preset also checks the address against Russian IP ranges (GeoIP
IP-range fallback): a site hosted in Russia matches even with a foreign
domain. Add a rule with the site's domains and the direction you need, and
drag it above Ru internet segment. Turning off GeoIP IP-range fallback in
the preset's Params removes the check for every site.

**A leak test shows the address 172.16.0.1.**
It is the address of the tunnel interface on the phone itself (VPN Settings
→ Core → TUN → IPv4 address), not your public IP. Browsers reveal local
addresses over WebRTC. To stop WebRTC from reaching STUN servers past the
proxy, add a rule with protocol `stun` in NETWORK & PROTOCOL and Action =
Reject.

**Statistics shows 400 MB and more, while Memory limit is lower.**
The Statistics card shows the memory of the whole app process. Memory limit
is compared with the core's own memory: Statistics → Memory → Core memory.
The VPN runs in the process `com.leadaxe.lxbox:bg`, and the window in
`com.leadaxe.lxbox:ui`; closing the window ends the second one. Details:
[The app runs as two processes](#the-app-runs-as-two-processes-the-window-and-the-vpn).

**A new version does not install: "App not installed" or signatures do not match.**
The Google Play build is signed with Google's key; builds from GitHub and
F-Droid are signed with the developer's key and replace each other freely.
One cannot be installed over the other. To change the channel: Backup &
restore → Export, remove the app, install it from the other source and
import the file.

**After updating to 2.26.0, the first Start fails, and the VPN does not come up after a reboot.**
In 2.26.0 the app starts the VPN with the config written by the previous
version, and the new core rejects it. The failed Start rebuilds the config,
so the second Start works. Auto-start after a reboot does not bring the VPN
up; in the app opened afterwards the first Start fails once more, and the
second works. Version 2.26.1 rebuilds a config written by another version
before it starts; a start in the background with such a config shows a
notification instead.

**After an update, every Start stops with `L×Box was updated. Open the app once to finish the update`, although the app is open.**
After an update the app rebuilds the config before the first start. With
**Lock config (debug)** on (App Settings → Diagnostics, visible while
Debug API is on) the app does not rebuild it, and up to 2.26.4 the start then
stopped with this message every time. The switch is set by hand or through
the Debug API (`PUT /settings/config_locked`), for example by an AI assistant
or a script working with the Debug API. Turning Lock config off, or Debug API
off, lets the next Start rebuild the config and connect. Since 2.26.4 a locked
config starts as it is, and Start shows `Config locked (Debug API): started
without rebuild`. If the rebuild itself fails, Start shows `Config rebuild
failed` with the reason and does not start the old config; the reason is also
in Debug → Log.

**After updating to 2.26.0, a hop chain stopped working, and the home screen shows `Hop chain "…" is not built`.**
Since 2.26.0 a server or direction has one path through chains. A chain
where a server is also inside a direction further down the same chain, a
server past position 1 that is used again in another chain, or a server at
position 2 or further with a fixed local port (`listen_port` of WireGuard)
is not built. **Open chain** in the banner opens the editor, which names the
server and the copy to make. Details:
[One server or direction has one path through chains](#one-server-or-direction-has-one-path-through-chains).

**An older version of L×Box does not install over the current one.**
Android does not install an older version of an app over a newer one. To go
back, export a backup (Backup & restore → Export), remove the app, install
the older version and import the file. Removing the app deletes its settings.
A backup made by 2.26.0 or later is format 3, and L×Box before 2.26.0
refuses such a file as a whole: after going back to 2.25.x, only a backup
made by 2.25.x restores.

**The VPN notification disappears from the shade while the VPN works.**
Two things look alike here. The key icon in the status bar belongs to
Android: it is there while any VPN holds the system VPN slot, and the app
does not control it. The notification with **Stop** and **🔄 Restart** belongs
to L×Box. On Android 14 and later the notification of a running VPN can be
swiped away or cleared with the rest of the shade. Since 2.26.0 it comes back
at once while the VPN is on; after Stop it does not come back. On HyperOS the
notification could also disappear by itself, and in versions up to 2.26.0 it
stayed gone until the app was opened. Version 2.26.1 shows it again each
time the screen turns on, and within a minute if it is missing. The tunnel
keeps working in all these cases.

**Save on a node added from a `vpn://` link answers `Could not parse server config`.**
A known error in versions up to 2.26.0; a `vpn://` link with a name after `#`
gives no node at all there. Version 2.26.1 fixes both: see
[Standalone server](#standalone-server--one-entry-added-by-hand).

**After an app crash, the VPN does not start.**
After a core crash, the app resets the core's service caches on the next start:
a corrupted cache often causes a crash right at start-up. Configs,
subscriptions and settings stay untouched. If that does not help, the crash
report is in Debug → **Crashes**; you can send it to the developer.

---

## If something goes wrong — where to look

Diagnostic tools, from simple to detailed:

| Tool | Where | What it shows |
|---|---|---|
| Ping and the ⚠ icon | Home screen | ERR: the node does not answer. ⚠: other servers go out through the node and fail with it; tap to see which ones. `no route`: a tunnel without a route to the internet (WireGuard whose allowed IPs cover less than half of the address space, for example a couple of private networks; OpenVPN or OpenConnect with Only its own networks); the ping goes to an internet address, so such a node is not pinged. |
| Stats | Statistics, while the VPN is on | Traffic per direction: where the bytes go. |
| Conns | Statistics | Live connections: app, host, rule, chain of exits. Connections with traffic in one direction only are highlighted: replies get lost on the way, for example when the carrier cuts the protocol. A connection that reached L×Box not through the tunnel, from the local proxy or from a tunnel peer, also shows its source and entrance: `ip:port / inbound`. |
| Address check | ≡ → Diagnostics, with the VPN on | Type a site or an IP address and press Check the site. Where it goes shows the rule that takes it, the rule set it matched by, the other sets that hold it, the Direction and the server. Below are the steps of a real request to the address through the current routing, from any app or a chosen one: DNS, connection, TLS and the HTTP answer; the step that failed is marked. After the request Where it goes shows the way it really took, and the arrow opens how the way was chosen. From scratch skips the DNS cache and opened connections. History at the bottom keeps the last 20 checks until the app restarts; tap one to see its saved result without a new request, Check again repeats it. The ▾ at the end of the Site field puts a recent address into the field. App sets the app the request is made for, so rules by app apply. Headers adds request headers, one `Name: value` per line; a ready-made check fills in its own. The depth is Full, Connection only, Route or DNS; Route gives only the rule and the server and DNS only the address, without opening the site. At Full the Response block under the steps shows the status, headers and body of the reply the test got; a redirect is shown, not followed. Connection only sends no data, so rules by domain are not matched, and a line says so. Copy puts the trace on the clipboard as text. |
| Which server opens it | ≡ → Diagnostics | Type a site: it is tried directly and through the servers of the selected group, up to 20, the selected one first, then the fastest. A server that opens the site shows its answer and time, the others the step that failed. Stop the check keeps what is ready. The selected server does not change. With the VPN on, the direct try goes past it, and your operator sees the name of the site. |
| Which rule set holds it | ≡ → Diagnostics | Type a site or an IP: the downloaded rule sets that hold it, by its name or by its address, and the rules that use them. Which rule wins is shown by Address check. A set that is not downloaded or was not read in full is listed as not checked. |
| DNS and WHOIS | ≡ → Diagnostics | Type a site or an IP: the DNS answers of the phone's network past the VPN, of the VPN and of a server you choose, side by side; tap a row for all records. Different answers are usual for large sites; Looks like tampering appears only with a clear sign, which is named. Below, who owns the site or the address, as its registry says. With the VPN on, the query to the phone's network goes past it, and your operator sees the name of the site. |
| Exact time | ≡ → Diagnostics | How far the phone's clock is off. 30 seconds and more stops some servers. |
| WireGuard keys, UUID | ≡ → Diagnostics | A new pair of keys, a public key from a private one, a new identifier. These screens save them nowhere: copy them before you leave. A key made in the AI chat stays in that conversation on the phone until you delete it. |
| NAT and UDP | ≡ → Diagnostics, with the VPN on | A STUN request over UDP: the external address, latency and, with the servers marked (NAT type), the NAT type. Through picks a node or `Core: routing rules`; by the routing rules the tab also shows the route stages. A test that does not finish in 30 seconds keeps what it got and names what is missing. History keeps the last 20 checks until the app restarts. |
| Network Quality | ≡ → Diagnostics, with the VPN on | The core's network quality test: download and upload speed, responsiveness under load (Download RPM, Upload RPM) and idle latency; `low accuracy` marks a value the core is unsure of. Through defaults to `Core: routing rules`, the way your traffic goes; Through also lists the servers of the group selected on Home, and a test through one of them goes through that server. RPM by the routing rules is lower than through a node and is not comparable with it. Config offers the Apple and Cloudflare test servers or your own address. The test runs up to 20 seconds; Stop ends it earlier. History keeps the last 20 checks until the app restarts. |
| Profiler | Statistics | A real-time recording of connections and DNS resolves, with filters by app, domain and IP: which domain fails to resolve, which direction a request took, where an app connects. For DNS groups you see which members answered and which stayed silent. |
| Log | Debug (side menu) | The app and core log. **Verbose (TRACE/DEBUG)** in App Settings → Diagnostics turns on the detailed log; the switch is inactive until Forward sing-box logs is on, and the lines appear after the app restarts. The Log tab links there. |
| Crashes, OOM, Profiling | Debug | Core crash reports, core memory snapshots on low memory, pprof profiles for the developer. |

For an issue, the **Share dump** button in the top bar of the Debug screen
sends one file with the config, settings, subscriptions and the log. The file
holds server keys and subscription links as they are: send it only to the
developer, not to a public chat.

If the phone gets hot or uses too much memory, open VPN Settings → System →
Optimization → **Memory limit**: Auto sets no threshold and is the right
choice in most cases; a number there is compared with the core's own
memory, shown as Core memory in Statistics → Memory. The Core → WireGuard card puts idle
WireGuard tunnels to sleep.

---

## Speed Test measures speed to a test server over the current route

The **Speed Test** screen measures latency, download speed and upload speed
between the phone and a test server. Where: ≡ → Diagnostics → Speed Test. With the VPN on,
requests go through the tunnel and the routing rules decide where each one
exits; with it off, they go directly. The line above the results shows the
route:

- `Direct (no VPN)` — the VPN is off.
- `Route depends on your rules, shown after the test` — the VPN is on and the
  selected server has not been tested yet.
- `Via: <outbound>` — after a test: the outbound the core used for the
  requests to the server, taken from the core's connection list. A node
  name means the requests went through that node; `direct-out` means a rule
  sent them directly, past the node.
- `Route depends on your rules` — the test ran, but the core did not report
  a connection to the server.

To run a test:

1. Pick **Server** — the test server; Cloudflare by default. To measure a
   node, take a server in the node's exit country or near it.
2. Pick **Streams** — the number of parallel downloads: 1, 4 or 10; 4 by
   default.
3. Tap **Start Test**. The line under the gauges shows the stage: Testing
   ping..., Testing download..., Testing upload... (only on servers that
   measure Upload), and Complete at the end.

Each of the three results has its own method:

| Result | How the app measures it | How to read it |
|---|---|---|
| Ping | Five HTTP requests to the server; a response with a status below 400 counts as a success. With three or more successes, the app drops the fastest and the slowest and averages the rest; with fewer, it averages all of them. Each request includes connection setup and TLS. | The number is higher than an ICMP ping to the same server. `Failed` means no request finished successfully; each request gets 5 seconds. |
| Download | Streams parallel downloads of one file: 25 MB from Cloudflare, 10 MB from the others. The measurement stops after 15 seconds. | Mbit/s. One stream shows the speed of a single download; 4 and 10 come closer to the link capacity. |
| Upload | Two parallel 5 MB uploads to the server's upload address, 30 seconds at most. A request counts only when the server answers with a status below 400. Hostkey servers accept at most 1 MB per request, so the app sends them 1 MB requests one after another. | Mbit/s. `n/a` — the server has no upload address, and the app does not measure Upload there. `Failed` — the server accepted no request. |

A run uses traffic: with Cloudflare and 4 streams it downloads up to 100 MB.
On mobile data, pick 1 stream.

The **Session History** list under the button keeps the last 10 runs: time,
VPN icon, route, test server, ping, ↓ and ↑. The route is the outbound
from the core, `Direct` without VPN, or `—` if the core did not report it.
The list records a failed ping as `-1ms`, a failed Download as `↓0.0`, a
server without Upload as `↑n/a`, and an Upload the server rejected as `↑—`.
The list lasts
until the app restarts. To compare nodes, switch the node on the home screen
and run the test with the same Server and the same Streams: the rows line
up next to each other.

> ⚠️ The Hostkey (Moscow) and Selectel (RU) servers sit in the `.ru` zone.
> With the Ru internet segment preset on, requests to
> them go direct, past the node, and after the test the screen shows
> `Via: direct-out`. To measure a node, pick servers outside `.ru`.

Measurement limits:

- Upload is measured on the servers with a published upload address:
  Cloudflare, Tele2 (EU), Hostkey (Moscow), Hostkey (Frankfurt), Hostkey
  (Helsinki) and Hostkey (New York). Selectel (RU), Hostkey (Amsterdam), OVH
  (France) and ThinkBroadband (UK) only serve files, so Upload there is
  `n/a`.
- If the selected server does not serve the file, Download comes from the
  first server from the top of the list that serves it, other than the
  selected one. Session History records the selected one.

---

## Config Editor edits the core config until the next rebuild

The **Config Editor** screen shows the sing-box config that L×Box built from
the settings and passes to the core when the VPN starts, and lets you edit
it by hand. Where: ≡ → Config Editor; the screen title is Config. A manual
edit lasts until the next rebuild: a settings change in the interface or a
subscription update builds the config again, and the edit is lost.

The screen serves to see what exactly the core received, to check a field
the forms lack, or to attach the config to an issue. For rule fields the
form lacks, the rule editor has Raw JSON, see
[Raw JSON and the View tab cover fields the form lacks](ADVANCED_USER_GUIDE.md#raw-json-and-the-view-tab-cover-fields-the-form-lacks);
such an edit survives a rebuild.

| Element | What it does |
|---|---|
| Editor field | JSON with indents, line numbers and sticky block headers. Accepts JSON5: `//` and `/* */` comments, and `#` to the end of the line, as the core reads it. |
| Find | Searches the text; Previous match and Next match move between matches. |
| Copy | Copies the whole text. |
| Undo, Redo | Above the field: undo and redo an edit. |
| More options (⋮ above the field) | Go to line, Replace with clipboard (one edit, Undo brings the old text back), Line numbers, Text size − / + (kept for all editors), Magnifier, Lock editing (the field is read-only until you untick it). |
| Delete in the selection menu | The bin icon before Cut erases the selected text without putting it on the clipboard. |
| Wrap lines | Wraps long lines; the button is highlighted while wrapping is on. Each opening of the screen starts with it off; while it is on, block headers do not stick. |
| Save | Checks the syntax and writes the config. |
| ⋮ → Paste from clipboard, Load from file | Replace the editor text with the clipboard or a file. The text reaches the config only on Save. |
| ⋮ → Copy to clipboard, Share | Hand the text out; Share sends the file `lxbox_config.json` to another app. |

The same text field with its buttons opens wherever the app shows a source or
JSON: the protocol tab of a server, a subscription's Source tab, a mixin, the
JSON of a rule or a DNS server. Undo, Redo and Lock editing appear only where
the text can be edited; some of these screens add Format to the ⋮ menu for
JSON.

The saved config applies at the next VPN start. With the VPN running, the
home screen shows the banner `Config changed — restart VPN to apply`. After
Save the app reminds you that the next rebuild overwrites the edit, and that
pinning the config in App Settings → Diagnostics keeps it. Leaving the
screen with an unsaved edit asks Discard, Keep or Save.

> ⚠️ Save checks only the JSON syntax; it does not check sing-box fields.
> The core finds errors in them when the VPN starts. Before editing, save a
> copy: ⋮ → Copy to clipboard.

A config longer than 1,048,576 characters opens read-only, with the label
`Config is too large to edit on device. Share it, edit it elsewhere, then pick
the edited file in Load from file: it is saved right away.` Save is inactive
on such a screen. Share hands the file to an external editor. Here
⋮ → Load from file and ⋮ → Paste from clipboard save the loaded text at once,
without editing and without a size limit: the JSON check and the error are
the same as for Save. As with Save, Lock config does not block this save; with
Lock config on, the next rebuild does not overwrite the saved file. The
screen stays read-only until you open it again.

### Mixins keep your edits through rebuilds

The **Mixins** tab on the Config screen holds stored edits of the built
config. A mixin is a target path, an action and a JSON value; it is applied as
the last step of every build, so a rebuild does not lose it, unlike a manual
edit. Example: `inbounds → append` with a `direct` inbound on
`127.0.0.1:5354`, plus a `hijack-dns` rule for it, gives other apps a DNS
listener. The screen step by step, path syntax, actions and examples —
[Advanced user guide → Mixins](ADVANCED_USER_GUIDE.md#mixins).

**Lock config (debug)** pins a manually saved config so that rebuilds do not
overwrite it: [Advanced user guide → Lock config](ADVANCED_USER_GUIDE.md#lock-config-pins-a-manual-config).

---

## Recipes

### Share the VPN with other devices over Wi-Fi

The phone with L×Box shares its tunnel as a proxy: a laptop, a TV or a second
phone on the same network reach the internet through it. These devices need
no client of their own — a proxy in their Wi-Fi settings is enough.

On the phone with L×Box:

1. In VPN Settings → Mode pick **VPN + Proxy** or **Proxy**. VPN + Proxy keeps
   the tunnel as usual and opens a proxy port. Proxy runs without a tunnel and
   leaves the Android VPN slot free: the option for a phone that already runs
   another VPN.
2. In the **Local proxy** block set the options from the table:

| Option | Value | What it gives |
|---|---|---|
| Local proxy protocol | Mixed (default) | HTTP and SOCKS5 on one port: fits both Android devices and Wi-Fi proxy settings that understand only HTTP. |
| Listen address | `0.0.0.0` | The proxy is reachable from the whole local network. The default `127.0.0.1` opens the proxy to this phone only, and other devices cannot connect to it. |
| Listen port | `2080` (default) | 1024–65535 allowed. |
| Require auth | on | With any Listen address other than `127.x` it is on and cannot be turned off. The clients need the username and password from the Proxy username and Proxy password fields. |

3. Connect the VPN and find the phone's local IP: Android → Settings →
   Wi-Fi → current network → IP address. It usually looks like `192.168.x.y`.

On the client device open the Wi-Fi network → modify → Proxy: manual. The
address is the phone's IP, the port is `2080` or yours, the username and
password come from Proxy username and Proxy password. On a computer set the
same in the system proxy settings or in the browser.

Limitations of this approach:

- The phone and the client must share a network: one router, or a hotspot on
  this same phone. Over mobile internet from outside the `192.168.x.y` address
  is unreachable.
- The proxy does not receive all of the client's traffic. Browsers and some
  other apps use the system Wi-Fi proxy; games, messengers and everything else
  that bypasses the system proxy go out directly. This does not replace a VPN
  on the client itself.
- A hotspot does not tunnel traffic by itself: its clients go out past the VPN
  until they set the proxy by hand.
- Do not turn on the LAN proxy on someone else's or a public network: every
  device on that network sees the open port. For the same reason the password
  is mandatory with the `0.0.0.0` address.

Routing rules apply to proxy traffic. The INBOUND condition in the rule editor
separates traffic from the tunnel and traffic from the proxy: proxy guests can
go to a separate direction.

### ByeDPI and other local proxies connect as an ordinary server

ByeDPI (ByeByeDPI) is a separate app: it bypasses DPI restrictions on the
phone itself, without a server, and hands the result over through a local
SOCKS5 proxy. L×Box adds this proxy as an ordinary server, and from then on it
follows the common rules: it enters directions, serves as a detour, takes part
in automatic selection.

The pairing solves two tasks. Sites that ByeDPI alone gets through open
without a foreign server — faster and without spending VPS traffic. And in
front of your own VPN ByeDPI works as an extra masking layer.

Setup (verified):

1. In ByeDPI turn on proxy mode. It opens `127.0.0.1:1080`; the port may
   differ — ByeDPI's settings show it. A password in ByeDPI is advisable.
2. In L×Box open Routing → **Tunnel apps**, pick Deny-list mode and add
   ByeDPI. Without this step ByeDPI's own traffic returns into the tunnel and
   loops.
3. Add ByeDPI as a server: Servers → paste the link
   `socks5://127.0.0.1:1080#ByeByeDpi` into the input field → **+**. With a
   password the link reads `socks5://логин:пароль@127.0.0.1:1080#ByeByeDpi`.
   To add the server by hand, use Servers → ⋮ → Add server… → SOCKS5 tab.
4. From here the node works like any server, in three scenarios:
   - a separate direction: a filter on this node and a rule that sends the
     chosen domains (YouTube) into it, while the rest of the traffic goes
     through the foreign server;
   - detour: ByeDPI becomes the detour of the VPN server, and traffic passes
     through ByeDPI first, then enters the tunnel;
   - automatic selection: the node joins the pool alongside ordinary ones.

Limitations:

- A `127.0.0.1` node exists only on this phone. In a backup moved to another
  device it is useless, and here it fails if ByeDPI is off or has changed its
  port. A ping of such a node with ByeDPI stopped shows ERR.
- ByeDPI and ByeByeDPI are different builds, and the forum reported different
  behaviour: for one group of users the pairing worked only with the original
  ByeDPI, for another both builds worked the same. If traffic does not flow,
  try the other build before looking for the cause in L×Box.
- Any local proxy on the phone connects the same way — another service's
  SOCKS5 or HTTP client: a `socks://` or `socks5://` link to its address plus
  Deny-list, so the traffic does not loop.

### Double hop: the last server does not see your IP

The scheme `you → server A → server B → internet` serves when B must not be
reached from your IP. The typical case: Proton, Mullvad or your own VPS as A,
WARP as B — Cloudflare must see A's exit IP, not yours.

The detour goes on B itself. A detour changes B, and the config keeps no
direct path to it: manual selection, the auto twin's test and the ping in the
server list reach B through A. Since 2.26.0 a chain `[A, B]` has the same
effect, because the core sends B through A wherever B is used; in versions
before 2.26.0 such a chain left B reachable directly as well.

1. Detour on B: Servers → tap B → Node tab → **Detour server** → A →
   Save.
2. Only B in the direction: Routing → Directions → VPN ① (`vpn-1`) →
   **Node filter (regex)** — a pattern that matches B's name and nothing else:
   `WARP` (see [Regular expressions](#regular-expressions-regex)). Turn
   Include auto (urltest) off: one server leaves nothing to choose from.
   Without the filter A lands in the direction too. That is not a leak, but
   traffic may leave through A instead of B.
3. Default traffic = VPN ①. DNS servers with Outbound `vpn-1` take the same
   route.
4. Check: with the VPN on, open **Statistics** → any connection; the Detour
   line lists both A and B.

If a chain `[A, B]` already exists next to the detour, one of them is
enough: the chain replaces B's own detour everywhere, not only inside the
chain. When B's detour points at a server other than A, the app warns on the
chain editor and on B's View details; see
[A chain replaces the detour of a server past position 1](#a-chain-replaces-the-detour-of-a-server-past-position-1).

### A service closed in your country goes through its own direction

Services such as Gemini, AI Studio, ChatGPT and Claude check the country of
the address they see and refuse some countries. Send only them through a
server in a country where they work; the rest keeps its usual route.

1. Routing → Directions → Add direction, for example `ai`. On the home screen
   pick a server in a suitable country for it.
2. Routing → Rules → Add rule: Action = `ai`, + Condition → Destination /
   Rule sets → Domain suffixes — the service's domains, one per line:
   `gemini.google.com`,
   `aistudio.google.com`, `generativelanguage.googleapis.com` for Google;
   `chatgpt.com`, `openai.com` for ChatGPT; `claude.ai`, `anthropic.com` for
   Claude.
3. Drag the rule above Ru internet segment and other broad rules.
4. For the service's app add a second rule: the app in APPS, Action = `ai`.
   One rule with both the app and the domains would catch only that app's
   connections to those domains.

If a page loads only in part, Statistics → Conns shows which hosts it opens:
add the missing ones to the rule. A service can refuse a server's address
even in the right country; then try a server of another provider.

### SIP calls through your own WireGuard need the same address in TUN

A SIP app (Linphone and others) works badly through your own WireGuard or
AmneziaWG server: it does not register, incoming calls do not arrive, or sound
goes one way. The server sees requests from the WireGuard address, but answers
to another one, `172.16.0.1` by default.

Apps on the phone see the address of the TUN interface; the core holds the
WireGuard address. The core replaces the sender's address in packets, not the
text inside them, and SIP writes its own address into that text. Active FTP and
other protocols that send their address inside messages behave the same way.

Give the tunnel the address the phone has in WireGuard:

1. Find that address: the `Address` line in the `[Interface]` section
   of the WireGuard config, for example `172.16.123.222/32`.
2. VPN Settings → Core → TUN → **IPv4 address**: the same address with the mask
   `/30`, here `172.16.123.222/30`. Leave Stack at `go`.
3. If the last number plus one is divisible by 4 (`.223`, `.227`), use `/24`
   instead of `/30`. The phone takes the next address for DNS, and that address
   has to fit under the mask. With `/32` the VPN does not start while Enable
   IPv6 is off.
4. Turn the VPN off and on, then close the SIP app fully and open it again.
5. Check registration, an incoming call and sound both ways.

The two addresses do not conflict: Android does not see the WireGuard one. The
mask matters only on the phone; on the server the peer stays `/32`.

Limitations:

- Traffic to the home network has to go into this server. If it does not, add a
  rule with the network's addresses and Action = this server's direction.
- The address matches one WireGuard server. For another server, or after the
  server gives the phone a new address, change the field by hand.
- The next address is taken by DNS: another device of your network with that
  address is unreachable from the phone.
- An ordinary proxy server (VLESS, Trojan, Shadowsocks) has no address of its
  own on the phone, and this setting does not help there.

A user confirmed that Linphone works with siproxd at `/30`; other SIP apps were
not checked.

---

## Get WARP adds a server without a subscription

The **Get WARP** wizard registers a free Cloudflare WARP account and adds it
as a server. The phone generates the private key, and the key never leaves it.
Where: Servers → ⋮ → Get WARP. Two transports are available: WireGuard and
MASQUE (Cloudflare QUIC/CONNECT-IP). MASQUE gets through more often on networks
that cut plain WireGuard.

The wizard opens on the **Auto** tab; the rest of this section describes the
**Manual** tab. **Get WARP** on the Auto tab registers the device with
Cloudflare, tests up to 15 candidates per transport and keeps one working
AmneziaWG node and one working MASQUE node in a new `WARP` folder. Then it adds
up to three servers with another exit country, through a public NAT64 gateway
(Amsterdam, London, Helsinki or Chicago):

| Server | How it goes |
|---|---|
| WARP MASQUE with a flag | opens through the gateway, then goes directly; auto-select uses it |
| WARP NAT64, WARP MASQUE + NAT64 | all traffic goes through the gateway; choose them by hand |

**WARP auto** in the folder is auto-select. A server that did not work is not
added, and the tab says why. The test needs the VPN off. In the Test of the
folder a server that goes through a gateway may not answer at the first try:
tap Test again. The empty home screen and the
empty Servers screen have a **Get free WARP servers** button that opens the
wizard and starts this run. Both tabs show the line `By using WARP you agree
to the Cloudflare terms.` with a link.

If the standard WARP address is unreachable directly on your network or loses
packets, set the endpoint by hand or search for one:

- for WireGuard — your own `IP:port` endpoint in the wizard's Advanced;
- for MASQUE — the **Endpoint IP** and Port fields in the MASQUE block;
- the Make experiment button creates the WARP GENERATOR folder with WARP
  variants (WireGuard, AWG, MASQUE) across Cloudflare's address ranges. The
  button does not test them: start the test with the speedometer icon in that
  folder. The variants that answer are working endpoints on your network.

A WARP server you already have is changed in its settings: type into **Server** and
**Port** or pick from their lists, the dice picks at random. A network in the list, such
as `162.159.192.0/24`, gives a random address of it. **Through a NAT64 gateway** in the
Server list changes the exit country. The gateway is reached only over IPv6: if
your network has none, set another WARP server in **Detour** — the line under
Detour says where IPv6 comes from and offers a server.

A WARP server over MASQUE also has the line **HTTP version**. **Auto** tries HTTP/3 and
moves to HTTP/2 if it does not connect; **HTTP/3** goes only over UDP, **HTTP/2** only over
TCP: try it where UDP is blocked. HTTP/2 does not work together with a handshake detour. If
the server does not connect over HTTP/2, try another address.

---

## A Tailscale node adds the phone to your Tailscale network

A Tailscale node puts the phone into your Tailscale network (tailnet) and
works next to the other servers in the same Android VPN slot. Where:
Servers → ⋮ → Add server… → **Tailscale** tab. The form takes the tag, an
**Auth key**, **Control URL (optional)**, **Hostname (optional)**,
**Ephemeral**, **Accept routes**, **Allow Taildrop (send and receive files)**
and **Exit node (optional)**.

An empty Control URL means Tailscale's own control server. A self-hosted
Headscale server goes into **Control URL (optional)** as its address. L×Box
has no ZeroTier, NetBird or EasyTier node: the sing-box core has no such
protocols.

**Allow Taildrop** and **Advertise this device as exit node** take effect
after a VPN restart: the core reads them only when the VPN starts. Both
switches sit on the **Network** tab, which a Tailscale node has in two places:
the node's own screen and View details (long press on the node). In versions
up to 2.26.0, View details showed the value of the running core, so a switch
just turned on looked off there again until the VPN restart, while the node's
own screen showed the saved value. Version 2.26.1 shows the saved value on
both, with `Applies after VPN restart.` until the restart.

**Detour server** of a Tailscale node carries its connection to the control
server and the relay. Direct connections between the phone and the devices of the
tailnet bypass the detour, and the devices see the real address of the phone. To send
them through the same server, turn on **Direct connections via detour** under Detour
server (since 2.27.7, off by default). That server must carry UDP, and the connection
becomes slower; some devices may go to a relay. A detour is needed when the control server is unreachable
directly. The Detour server window does not offer servers of a subscription;
the way round is a direction with **Use as detour** whose filter picks those
servers: see
[Detour is set on a server, subscription or folder](#detour-is-set-on-a-server-subscription-or-folder).

The **Network** tab of a running Tailscale node has **Node enabled** and
**Restart node**. The switch turns the node off without stopping the VPN; it
stays off until you turn it on again or stop the VPN. Turn off and Turn on
in the node list work for a Tailscale node too.

With **Allow Taildrop** on, the node sends and receives files (Taildrop). To
send, pick **Taildrop** in another app's Share menu and one of your online
devices; progress and Cancel show in a notification. A tap on a device in
the Network tab's device list opens its page: Ping, **Send file…** and its
addresses, copied by a tap. Received files go to the **Inbox** block of the
node's Network tab, with Save (to Downloads) and Delete. With Allow Taildrop
off, the node refuses files, and the tab reads
`Taildrop is off for this node.`

Two switches under Allow Taildrop are on by default. With **Accept clipboard
and links from my devices**, text sent from the desktop launcher or another
L×Box goes to the clipboard, and a link comes as a `Link from <device>`
notification; devices shared by other users do not count as yours. With
**Save received files to Downloads**, every received file moves to
Downloads; this needs Android 10 or later.

Text goes the other way through **📋 Send** in the VPN notification and
**Send to device** in the text selection menu: see
[Quick connect](#quick-connect-the-vpn-turns-on-without-opening-the-app).

The **Skip Tailscale presets** switch in Node Settings of your own or a
folder's Tailscale server keeps presets from adding routing and DNS rules
for this node.

Two ports of a Tailscale node exist only in its JSON; the form has no fields
for them. `listen_port` is the UDP port for WireGuard and peer-to-peer
traffic; without it the port is chosen automatically. `relay_server_port` is
the port on which the node accepts relay connections from other Tailscale
nodes. A Tailscale node with either port cannot stand at position 2 or
further of a hop chain.

### Devices shows how the phone is connected to each device

The **Devices** list shows the path from the phone to each device of your
Tailscale network: direct or through a relay. Where it is: long press on the
Tailscale node → View details → Network → Devices. With the VPN off the tab
says `Start VPN to see the network.`

The path is the third line of a device:

| Line | Meaning |
|---|---|
| Green bolt, `direct 1.2.3.4:41641` | Packets go straight between the devices over UDP, to the address shown. |
| Orange cloud, `relay ams` | Packets go through a Tailscale relay server (DERP). The letters are the code of the region where this device's home relay is: `ams` is Amsterdam. |
| `relay` | Packets go through a relay; the app does not know its region. |
| `peer relay` | Packets go through another device of your Tailscale network. |
| No line | The phone has sent nothing to this device: Tailscale opens the tunnel with the first packet. |
| `last seen 33h ago` | The device is offline; the number is how long ago it was online. |

`key expired` is added to the line when the device's key has expired.

The exit in use in the **Exit node** block has the same path and the age of
the last WireGuard handshake: `relay ams · handshake 5 min ago`.

A tap on a device opens its page with the **Ping** button. Ping sends up to
five requests and writes a line for each: `12 ms, direct, 1.2.3.4:41641`,
`48 ms, relay ams`, or `No reply:` with the reason.

The online dot of a device means that the control server sees it. Whether
packets reach the device is what Ping shows. To talk to a device through a
relay, the phone connects to that device's home relay. If the phone's network
does not let it reach that relay, Ping answers `No reply:` and an exit through
that device opens no sites, although the device is online. The check: the
same Ping from another network.

L×Box has no `tailscale status`, `tailscale netcheck` or `tailscale ping`
commands: the Tailscale node runs inside the core, and no separate Tailscale
program is installed. The Devices list and Ping give the same information.

---

## The server list filters, labels and copies servers as links

The server list on the home screen filters by name, subscription, protocol and
transport: above it sit a text field for a pattern and chips. The **`!`**
toggle to the left of the text field inverts the filter, and the list shows
everything that did not match; each chip group has the same toggle. Filter
settings — the pattern, chips and the ping filter — are kept per direction; the
detour filter and Show non-matching (dimmed) are shared by all directions.
Both stay after the app restarts, and a backup does not carry them. While a
filter is on, the filter button above the list shows a dot. Pattern syntax is in
[Regular expressions](#regular-expressions-regex).

The app fills in the emoji label in a server's tag on adding, by country or
name. The emoji picker button in **Node Settings** changes it by hand.

The **Copy URI** item in the server menu (long press) copies the node's link to
the clipboard. If the link carries a private key — an SSH node with the key in
the link, any WireGuard or AmneziaWG, MASQUE — L×Box first shows the "Link
contains a private key" dialog. Whoever receives the link can use the key, so
Copy anyway is for moving the node to your own second device, not for sharing.
Cancel and a tap outside the dialog leave the clipboard untouched. The key
stays in the link: the node is stored in this same form, and without the key it
would not survive a restart.

### Ping is a request through the node, not a TCP check

The ping in the server list is the time of an HTTP request to the **Test
URL** made through the node: the core connects to the server, the server
opens the address, and the answer comes back. The default Test URL is
`https://www.gstatic.com/generate_204` with a 5000 ms timeout. A long press
on the speedometer button on the home screen opens **Ping Settings**: preset
addresses (Google 204, Cloudflare, Apple, Firefox, Yandex, YouTube), the Test
URL and Timeout (ms) fields, for all directions or only the current one.
The home-screen ping works while the VPN is on; with the VPN off, test nodes
with the speedometer of a subscription or folder.

`ERR` means the request did not finish within the timeout: the server did not
answer, refused the connection, or could not open the Test URL. Other clients
often show a TCP ping — the time to open a connection to the server's port.
That number is lower, and it is there even when the protocol behind the port
does not work. A node with `ERR` here can still carry traffic, and the other
way round:

- the server's side blocks the Test URL (some servers block Google) — every
  node shows `ERR`, yet sites open. Pick another preset in Ping Settings;
- the timeout is too short for a slow chain or mobile network — raise
  Timeout (ms);
- the server names of the nodes cannot be resolved — see
  [All servers show ERR](#common-problems-symptom-cause-action) in Common
  problems;
- a WireGuard or AmneziaWG node does not send the Test URL's name to the
  server: the core resolves it on the phone by L×Box's DNS Rules and DNS
  Final. If that DNS server does not answer at the moment, for example
  because it goes out through a direction that does not work, the ping shows
  `ERR` while the node works. A Test URL with an IP address instead of a name
  needs no DNS. The node's Diagnostics tab tells the two cases apart:
  Cloudflare trace (default) goes by IP, Cloudflare trace (hostname) by name;
  see [The Diagnostics tab](#the-diagnostics-tab-sends-a-test-request-through-one-node).

Latency measurements are stored per direction. Each direction has its own test
URL and timeout, so "180 ms" from different tests are different quantities.
Switching directions does not wipe the other results. If a node has no
measurement in the current direction yet, the row shows the latest
measurement from another direction or from the core's own checks of an auto
group — dimmed and marked `~`: the number exists, but a different test
produced it.

---

## Regular expressions (regex)

A regular expression (regex) is a pattern for searching text. L×Box takes a
regex in four places, and the syntax is the same everywhere:

| Where | What it filters |
|---|---|
| Node filter (regex) in the direction editor | which servers enter the direction |
| The search field above the server list | what the list shows |
| A folder auto node's membership rule: Include (regex) and Exclude (regex) | which servers enter the pool |
| The `matches` condition on a subscription's Filters tab | which nodes the rule applies to |

Plain text is already a working pattern: `Germany` finds every server with
that word in its name. Special characters serve when a plain match falls short.

### The `!` toggle negates the whole pattern

"Everything except this" is clumsy to write in the pattern itself, so negation
lives in the **`!`** toggle to the left of the input field. The toggle inverts
the result: the list or the direction gets everything that did not match the
pattern. The chip filters by subscription, protocol and transport carry the
same toggles, and each group inverts on its own.

The pattern `🇷🇺` with `!` on gives a direction with "everything except Russian
servers"; the same pattern with `!` off gives "Russian only".

On a subscription's Filters tab the **Not** checkbox on a condition plays the
toggle's role.

### Patterns use JavaScript syntax

The syntax is standard JavaScript- and Perl-style regex on the Dart RegExp
engine. The essentials:

| You write | It means | Example |
|---|---|---|
| `\|` | OR | `🇩🇪\|🇳🇱` — German or Dutch |
| `^` | start of the name | `^Premium` — the name starts with "Premium" |
| `$` | end of the name | `2$` — the name ends with "2" |
| `.` | any character | `A.1` — "A", anything, "1" |
| `.*` | any text, including none | `DE.*Fast` — "DE", then "Fast" somewhere |
| `\d` | any digit | `\d\d` — two digits in a row |
| `[abc]` | one of the listed characters | `[123]` — "1", "2" or "3" |
| `( )` | a group; needed for `$1` substitutions in subscription rules | `^(\w+)-` |
| `\.` | a dot as a literal character | `\.ru` — literally ".ru" |

Test a pattern on [regex101.com](https://regex101.com/) with the ECMAScript
(JavaScript) flavour.

> 📖 [Dart RegExp documentation](https://api.dart.dev/stable/dart-core/RegExp-class.html) —
> the full syntax description; the engine matches
> [ECMAScript regular expressions](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Regular_expressions).

### Examples by task

| Task | Pattern | `!` toggle |
|---|---|---|
| German and Dutch only | `🇩🇪\|🇳🇱` | off |
| Everything except trials and test nodes | `test\|trial\|пробн` | on |
| Only servers of your folder with the `mullvad-` prefix | `^mullvad-` | off |
| Servers numbered 1–3 at the end of the name | `[123]$` | off |
| Everything except servers with a lightning bolt in the name | `⚡` | on |
| Turn off several countries at once by name | `\b(?:Russia\|China\|Hong Kong\|Singapore)\b` | on |
| Finnish nodes except the `#2`, `#3`… duplicates | `🇫🇮(?!.*#)` | off |
| Premium nodes only, but not the trial ones | `^(?=.*Premium)(?!.*trial)` | off |

The last two examples use lookahead from the next section; for most tasks the
`!` toggle is enough.

### Lookahead and lookbehind negate part of a condition

The `!` toggle flips the whole result. It does not fit when only part of a
condition needs negating: in the task "German except trials" one condition is
positive ("has DE"), the other negative ("no trial"), and turning `!` on would
flip both.

Lookahead and lookbehind express such conditions. A lookaround checks what
stands next to a position and does not capture the text itself:

| Construct | It means | Example |
|---|---|---|
| `(?!…)` | what follows is not this | `^(?!.*trial)` — "trial" appears nowhere |
| `(?=…)` | what follows is this | `^(?=.*Premium)` — "Premium" appears somewhere |
| `(?<!…)` | what precedes is not this | `(?<!trial )DE` — "DE", but not after "trial " |
| `[^…]` | any character except the listed ones | `[^0-9]$` — the name does not end with a digit |

"German except trials" reads `^(?!.*trial).*DE`. The pattern first checks that
"trial" appears nowhere in the name, then looks for "DE". The `!` toggle stays
off: the negation already sits inside the pattern.

Conditions combine: `^(?=.*Premium)(?!.*trial)` means "has Premium and has no
trial". The engine does not support atomic groups `(?>…)` or possessive
quantifiers `X++` and rejects such a pattern.

The general form is "what we look for, and what must not follow":

```
(condition)(?!.*(forbidden))
```

Finnish nodes without the `🇫🇮 Finland #2`, `#3` duplicates look like
this:

```
🇫🇮(?!.*#)
```

Read the pattern as: the 🇫🇮 flag, and no hash sign later in the name. The `!`
toggle is off — the negation already sits inside the pattern.

A frequent mistake is a missing `.*` inside the parentheses. The pattern
`🇫🇮(?!2)` takes all Finnish nodes, `#2` included: `(?!2)` checks for a 2 right
after the flag (`🇫🇮2`), while the name has " Finland #" in between. No node has
that combination, so the condition holds for all of them.

| Pattern | Result |
|---|---|
| `🇫🇮(?!2)` | all Finnish: looks for `2` right after the flag |
| `🇫🇮(?!.*#)` | Finnish without a number: `#2`, `#3`, any |
| `🇫🇮(?!.*#2)` | Finnish except `#2` |

The same rule holds for positive lookahead: `(?=Premium)` requires Premium
right after, `(?=.*Premium)` — somewhere later in the name.

> ⚠️ Emoji in square brackets cut off extra servers. The pattern
> `^(?![✨⭐🏁🏳️🏴])(?:.*?\()` removes 🇩🇪, 🇫🇷, 🌍 and other flags along with the
> listed ones. The engine parses the pattern in 16-bit chunks, an emoji takes
> two such chunks, and the class `[…]` falls apart into halves; the half shared
> by all flags matches on its own. List emoji with `|`:
> `^(?!(?:✨|⭐|🏁|🏳️|🏴))(?:.*?\()`; a single emoji needs no brackets.

### The filter ignores case and matches anywhere in the name

- The filter ignores case in three places out of four: `warp`, `WARP` and
  `Warp` match the same. The auto node's membership rule is case-sensitive. On
  a subscription's Filters tab the **Case-sensitive** checkbox on a condition
  turns case matching on. The Dart engine does not support the `(?i)` prefix
  at the start of a pattern, and the prefix breaks the pattern.
- The filter matches anywhere in the name: `DE` finds both "DE-1" and
  "Nord-DE". `^` and `$` anchor the start and the end.
- An empty field means no filter: all servers enter the direction.
- The field flags a broken pattern with the message "Invalid regex". The config
  build ignores such a direction filter, and the direction gets all servers,
  not zero. Since 2.27.3 the app log names it when the config is built.
- If the filter finds no servers, the app shows the warning "Direction "…"
  matched no nodes": a direction without servers cannot carry traffic.
- The filter does not hide auto nodes and service rows. Auto-selection nodes
  (`🚦`/`🎯`), Block and similar service
  rows stay in the list under any pattern: they are switching points. If
  `Europe | Auto` and Block remain in the list after the filter "🇫🇮 only", the
  pattern does not apply to them.

The direction editor shows a preview under the field before saving:
`matched: 12 / 37 nodes` — how many servers the pattern caught; with `!` on,
the line starts with `excluded →`. The auto node's membership rule has its own
preview, `12 of 37 servers`; Exclude (regex) applies after Include (regex), and
negation there comes from the Exclude field, not the `!` toggle. The preview
"No node snapshot (connect to preview)" means the server list has not loaded
yet: connect to see the numbers.

---

## AI chat: an assistant sets up the app and finds problems

Menu → **Chats** → **Ask AI**. Describe the task or the problem in your own words, for example:
“YouTube does not open through the VPN, find out why”. The assistant reads the
settings and logs, finds the cause and offers the changes.

There are two ways to connect the chat:

- **Your own model** — **Connect your own model**. Pick Google and paste a Gemini API
  key, or pick **Custom address** and enter the address, the key and the models of any
  service with an OpenAI-compatible API; the address must start with `https://`. Leave
  the key empty if the address needs none. **Check connection** tells whether each model fits: it
  has to be able to call functions. The models are tried from top to bottom: if the
  first one does not answer, the request goes to the next.
  If Google does not answer from your country, turn on **Go through the L×Box
  server**: the server will ask it, and the key will pass through the server.
- **A promo code**, if you have one.

Every action is shown on a card. With your own model the assistant asks before every
change, with a promo code it makes them itself; the gear in the chat sets what it does without asking. The level icon and the lock at the top show
and change how smart the assistant is and whether it asks. It always asks before
deleting data. A change that would stop the VPN from starting is not saved: the
assistant gets the reason from the VPN core and can correct it.

| Button | What it does |
|---|---|
| **Undo these** | Takes back the last card of changes |
| **Undo all** | Returns the settings to how they were before the first change |
| The square in place of Send | Stops: the action in progress finishes, no new ones start |
| The gear → **Turn off AI chat** | Turns the chat off and erases all conversations and the key from the phone |

### Several conversations

**Chats** keeps the last 50 conversations on the phone. **Ask AI** starts a new one, the
others stay and go on: an answer comes to its own conversation. An orange dot marks what
you have not read yet: on the menu button, at **Chats** and at the conversation.

- The settings are changed by one conversation at a time, the others wait for their turn.
  **Undo all** is in the one that changed them last.
- Type `/` in the message field: the commands appear above it, **/compact** compresses the
  conversation, **/end** ends it. A command is not sent to the assistant. Both are also in
  the list, by a long press, together with **Delete conversation**.
- **Compress conversation** helps in a long talk: the assistant remembers the main things
  and forgets the details, the whole conversation stays on the screen. With your own model
  it is one request with your key.
- **End conversation** says that the task is solved. Write again, and the conversation is
  open again.
- The app asks the L×Box server for new messages when you start it and once a day while it is open, and
  more often until a conversation is ended. A message from the L×Box team comes to the conversation
  it is about, also to an ended one; if you have deleted it, to the **L×Box** chat with a line about
  which conversation it was.
- A conversation can only be read when its last message is more than 30 days old, when it
  was held with another promo code, or when the server no longer keeps it.

AI makes mistakes: check what matters. The requests are prepared by the L×Box chat
server, the key goes only to the service you chose. Keys and passwords are cut out of
the settings, logs go as they are. What is sent, who sees it and how long it is kept is
in the [AI Policy](AI_POLICY.md).

## The L×Box chat: news and messages to us

Menu → **Chats** → **L×Box**, the first line; it is always there, also without the AI
chat. News and tips come here one by one while you use the VPN, with an orange dot and no
pop-ups.

A person answers here, not an AI. To write, press **Write** and agree: your messages will
go to the L×Box server, and usage statistics will be turned on. An AI checks a message
before it is sent and rewrites a rude one politely; the chat shows what was sent. The
answer comes to the same chat, not at once.

- **Not sent** — there was no connection; **Try again** sends the same message.
- Do not send keys and passwords here: a person sees the message as it is.
- Sometimes writing is closed; the news and the answers still come.
- Turning **Share usage statistics** off closes writing, and an answer that has not come
  yet will not come. What was written stays on the phone.

## Quick connect: the VPN turns on without opening the app

The L×Box tile in the shade (Quick Settings) turns the VPN on and off with the
current configuration. Add the tile to the quick settings panel: shade → edit
tiles (pencil). A tap while VPN is starting cancels the start. On the first tap the tile opens the app so that Android can
request the VPN permission.

The app icon shortcut does the same: a long press on the icon shows
**Connect** or **Disconnect**, depending on the VPN state.
Shortcuts work on Android 11 and newer.

While connected, the notification carries **Stop** and **🔄 Restart** buttons.
With a running Tailscale node that allows Taildrop it also carries **📋 Send**: a
small window over the current app sends the clipboard text (or a link, to open
it there) to one of your devices. App Settings → General → Quick connect chooses
which buttons are shown; all by default. The notification text names the
active node or group; it has no speed counters.

Automation apps — Tasker, MacroDroid and others — turn the VPN on and off
and switch servers by events: [Advanced user guide → Automation](ADVANCED_USER_GUIDE.md#automation-the-vpn-turns-on-by-events).

---

## App language

The **Language** setting sets the interface language. Where: App Settings →
Appearance → Language.

| Option | What it does |
|---|---|
| System default (default) | The system language; English if the system language is not supported. |
| English, Русский, 中文（简体） | The chosen language regardless of the system. |

The language switches at once, without restarting the app or the VPN. System
surfaces are translated too: the VPN notification and its buttons,
the Quick Settings tile, the shortcuts. Logs, Debug API and automation events
stay in English under any choice.

---

## Workspaces — named sets of settings

A workspace is a saved copy of everything the app knows: subscriptions with
their node cache, directions, chains, rules, DNS, Tunnel apps, the operating
mode, app settings. "Home" and "Work" sets switch from the home screen: the
button to the right of "L×Box" shows the current workspace and opens the
**Workspaces** menu. It offers three actions:

| Action | What it does |
|---|---|
| Load — tap a workspace | The app saves the current state under its own name, so nothing is lost. It copies the chosen workspace in its place, re-reads the settings and rebuilds the config. A running VPN stops for the switch and comes back up with the new config — a few seconds without a tunnel. |
| Save as… | Saves the current state under a new name or overwrites an existing one. From then on the auto-save on Load goes to that name. |
| ⋮ on a workspace row | Rename or Delete. You cannot delete the current workspace: the auto-save goes into it. |

Until anything is saved, there is one workspace, Default, and nothing changes
on disk. A workspace holds the settings file, the subscription content cache
and the downloaded rule files; the core rebuilds its own cache after a load.
Workspaces stay on the device only. To move a workspace to another phone, load
it and make a Backup.

## Backup moves settings to another device

The **Backup & restore** screen saves L×Box settings to a JSON file and
restores them from a file. Where: App Settings → General → Backup &
restore. The screen serves to move to a new phone and to keep a copy before
a reinstall. The screen has three cards: Export, Import and Transfer to
desktop. A phone with a camera also shows Send to TV; an Android TV shows
Receive from phone as the first card.

| Task | What to choose |
|---|---|
| New phone, L×Box reinstall, a spare copy | Export, then Import |
| Empty home screen right after install | Restore from backup under the + button on the home screen |
| Moving settings to or from the desktop launcher | Transfer to desktop |
| Setting up L×Box on an Android TV | Receive from phone on the TV, Send to TV on the phone |

### Export saves the chosen categories to a file

The **Export** card writes five categories to the file; each has its own
check box. Where: Backup & restore → Export.

| Category | What it includes | Default |
|---|---|---|
| Server lists | Subscriptions, folders, standalone servers, hop chains. The file holds no subscription nodes: subscriptions download again. | On |
| Routing | Rules, directions, Default traffic, Tunnel apps, operating mode (Mode), DNS settings, WireGuard tunnel sleep parameters. | On |
| App settings | App settings and VPN Settings values, ping parameters, subscription auto-update, Wi-Fi network history, WARP accounts, node order. | On |
| VPN system toggles | Autostart, Keep on exit, background mode, Allow VPN bypass, Auto redirect, Memory limit, the core log and its verbose levels. | On |
| Debug API config | Debug API settings together with the access token. | Off |

> ⚠️ The Debug API token opens access to the app through Debug API. Do not
> forward or post a file exported with the Debug API config box ticked.

The **Export...** button offers three ways: Save to file — a folder on the
device, Save to Downloads — straight to Downloads, Share — send to another
app. The first two appear if the device supports them. The file name is
`lxbox-backup-v<version>-<YYYYMMDD-HHMM>.json`. After writing, the app shows
the result:

| Way | Line |
|---|---|
| Save to file | `Saved as … (N bytes)` |
| Save to Downloads | `Saved to Downloads: … (N bytes)` |
| Share | `Backup exported (N bytes)` |

The file gets the current workspace: to save another one, load it and repeat
Export. Details in
[Workspaces](#workspaces--named-sets-of-settings).

### Import shows the file's contents before applying

The **Pick file...** button in the Import card opens a file and shows the
Import backup window. Where: Backup & restore → Import. The window shows the
creation date (Created), the app version that made the file (App version),
and check boxes for the categories present in the file, with counters:
`12 server lists (3 subs, 9 custom)`, `Routing — 18 rules, final: vpn-1`.
An unticked box leaves its category untouched.

The mode sits below the list:

| Mode | What it does |
|---|---|
| **Merge with existing (recommended)** (default) | Adds what you don't have and keeps everything you do. Servers, chains, rules, directions, DNS servers and DNS rules from the file join yours; an entry you already have stays yours. New rules go after your own, so yours keep priority. A preset is on if it is on in either place. Tunnel apps: the app lists are joined, your mode stays unless it is Off. A setting you already have keeps your value; one you don't have comes from the file. The HWID comes from the file while the phone has no subscriptions. Under each category the window shows `new: 3, already here: 12`. Routing that was never changed on this phone (a new install: directions, rules, presets, DNS servers, Tunnel apps and the default outbound as installed) is taken from the file whole, as with Replace all: VPN ① gets the file's filter, a VPN ② removed in the file does not appear, presets off or removed in the file stay so. The window then shows `Not changed on this phone: taken from the file` under Routing. |
| **Replace all (destructive)** | The file's contents replace the ticked categories entirely; unticked ones stay untouched. Before applying, the app asks Replace all data?; the replacement cannot be undone. Debug API settings missing from the file stay yours. |

After import the app shows the summary: `Imported: 2 server lists,
routing (18 rules), 40 app settings`; after Merge — `Merged: 5 added,
40 already here`. The app skips settings this version does
not know or whose value it does not know, and counts them in the same summary:
`3 settings not applied`. Such a setting keeps your current value.
Language and automation apply at once. Since 2.26.0 the app rereads its
state right after the import and returns to the home screen: everything
imported is visible at once, and later changes keep it. The **Restart now**
button in the summary closes the app, and then you open it again; the restart
also rereads the VPN side. Subscription nodes appear after the subscriptions
update.

The file holds no downloaded rule lists (`.srs`). Until a list downloads, the
config is built without its rule, and the build warning says the rule is
skipped: `no cached file`. The app checks the lists of enabled rules once per
launch, 30 seconds after the start or after the VPN connects, while the app is
on screen, and downloads the missing ones; **Restart now** after an import
leads to such a check. The ☁ of a rule downloads its list at once.

Since 2.26.0 a backup is written as format 3. L×Box before 2.26.0 refuses
such a file as a whole.

The **Restore from backup** button on the empty home screen does the same
without the selection window: it restores all categories of the file in
Replace all mode and updates the subscriptions right away.

### Set up a TV from your phone

An Android TV gets the phone's settings over the local network: the TV
shows a QR code, the phone scans it and sends. Nothing is typed with the
remote. Both devices must be on the same network; a guest Wi-Fi often keeps
devices from seeing each other.

1. On the TV: Backup & restore → Receive from phone → **Show code**. On an
   empty home screen the same item sits above Restore from backup. The
   Receive settings screen shows the code, the device name, the address and
   the time left; a code lives 10 minutes, **New code** makes another one.
2. On the phone: Backup & restore → tick the categories in the Export card
   → Send to TV → **Scan code**, point the camera at the TV and confirm
   `Send to <TV name>?`.
3. On the TV the Import backup window opens, the same as for a file:
   choose categories and Merge or Replace all, apply, then **Restart now**.
   From the empty home screen subscriptions update right away.

The settings travel encrypted with a one-time key that only the QR code
carries; the code works for one transfer. The phone sends past its own
VPN, so the transfer works with the tunnel up. Debug API config stays off
unless ticked, as in Export.

| Line on the phone | What it means |
|---|---|
| `Sent. Confirm the restore on the TV.` | The TV accepted the settings; finish on the TV |
| `Cannot reach the TV…` | Different networks or a guest Wi-Fi |
| `The code has expired or was already used…` | Show a new code on the TV |
| `The TV did not accept the code…` | The code is from another session; show a new one and scan again |
| `This is not a LxBox transfer code` | The scanned QR code is something else |

After five sends with a wrong code the TV closes the code. The receive
item appears only on a TV, the send item only on a device with a camera.

### Transfer to desktop moves the shared part of settings to the desktop launcher

The **Transfer to desktop** card moves subscriptions, servers, rules and
settings between L×Box and the desktop launcher. It writes the file in a
shared format both sides understand; an Export file does not replace it, as
that file keeps a snapshot for L×Box itself. Where: Backup & restore →
Transfer to desktop.

The **Export** button saves the file in the same three ways. Settings that
have no place in the shared format stay out of the file, and after writing
the Not included in the file window lists them.

The **Import** button opens a file and, before applying, shows the Import
backup window: the app and version that made the file (`From …`), and how
many directions, chains, rules, subscriptions, servers, variables, DNS
entries and WARP accounts it holds. Below comes the Not applied as-is list:
what does not apply in the form it arrived in.

The Private IPs rule has a different name in the launcher. It still arrives
from a launcher file turned on and with the same outbound, so local network
traffic keeps going where it went on the desktop.

> ⚠️ Import in Transfer to desktop replaces the current rules entirely: the
> window warns about it with the line `Importing replaces the current rules`.
> A file without a `rules` key (one server, a folder) leaves the current
> rules as they were.
> Before importing, run Export in the Export card.
