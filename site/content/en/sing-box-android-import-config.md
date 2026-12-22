---
title: sing-box on Android: import a link, subscription or JSON
desc: How to use sing-box on Android without writing a config: paste a server link, a subscription or ready JSON into L×Box. What is imported and what is not.
card: Paste a link, a subscription or a ready config. The app builds the sing-box JSON itself.
route: link, subscription or JSON → L×Box → sing-box config → internet
topic: setup
kind: case
order: 440
date: 2026-12-22
related: openvpn-wireguard-vless-one-app-android, auto-switch-vpn-servers, vpn-android-tv-setup-from-phone
---
# How do I use sing-box on Android without editing JSON?

Copy what you were given, a server link, a subscription address or a JSON config, and paste it into
L×Box. The app recognises the format, takes the servers and builds the
[sing-box config](https://sing-box.sagernet.org/en/docs/configuration/) from your settings. Rules,
DNS and server choice are edited on screens.

The core inside is [sing-box-lx](https://github.com/Leadaxe/sing-box-lx), our fork of sing-box.

## Which app to choose

The project's own client,
[sing-box for Android](https://sing-box.sagernet.org/en/docs/clients/android/), runs configuration files.
Take it if you have a complete config and want it to run exactly as written. L×Box suits you if you have
servers and want to set up the rest on the phone.

## Import in three steps

1. Copy the link, the address or the JSON text.
2. In L×Box open **≡ → Subscriptions & proxy** and tap **⋮ → Paste from clipboard**. A code goes through
   **⋮ → Scan QR code**, a file through **⋮ → Import from file…**.
3. The window says what was detected. Confirm, return to the home screen and tap **Start**.

| What you paste | What you get |
|---|---|
| `vless://`, `vmess://`, `trojan://`, `ss://`, `hysteria2://`, `tuic://`, `wireguard://` and others | one [server](guide:standalone-server--one-entry-added-by-hand) |
| An `https://` address of a subscription | a [list of servers](guide:subscription--a-providers-server-list-that-updates-itself) that updates itself |
| One outbound of sing-box JSON | one server |
| An array of outbounds or a whole config | all its servers |
| The text of a WireGuard `.conf` | one server |

A subscription may answer with links, Base64, sing-box JSON or Xray JSON. The app detects this by itself.
It updates at the interval set by the provider, or once in 24 hours if none is set. If a download
fails, the previous list stays.

## What happens to a whole config

From a complete config L×Box takes the servers in `outbounds` and `endpoints`, their `detour` chains and
the `urltest` groups. The sections `route`, `dns`, `inbounds`, `log` and `experimental` are not taken.
The window lists them in the line `Not imported:`.

These parts have their own screens:

| In the config | In L×Box |
|---|---|
| `selector` | [**Routing → Directions**](guide:2-directions-sets-the-exits) |
| `route.rules` | [**Routing → Rules**](guide:3-rules-sets-exceptions-and-the-default-exit) |
| `route.final` | the last row of Rules, **Default traffic (no rule matched)** |
| `dns` | [**Routing → DNS**](guide:4-dns-decides-which-server-resolves-each-name) |
| `inbounds` | **VPN Settings → Mode** |

You do not have to give up JSON. A rule can be written as **Raw JSON** in the rule editor. For
something the screens lack, add a
[mixin](guide:mixins-keep-your-edits-through-rebuilds): a small JSON edit that is applied on every
build.

## How to check

- The servers are on the home screen after **Start**. Tap the speedometer to ping them. The ping is a
  [real request through the server](guide:ping-is-a-request-through-the-node-not-a-tcp-check).
- Open any site that shows your IP.
- **≡ → Config Editor** shows the finished sing-box JSON that the core received. It is also a convenient
  sample if you want to learn the format.

## Limits and common mistakes

**An edit in Config Editor disappeared.** It lives until
[the next rebuild](guide:config-editor-edits-the-core-config-until-the-next-rebuild): a change in the
settings or a subscription update. Use a mixin or a Raw JSON rule. The whole file can be pinned with
**Lock config (debug)** in **App Settings → Diagnostics**; the switch is visible when Debug API is on.
While it is on, changes made on the screens do not reach the VPN.

**The config saves but the VPN does not start.** **Save** checks only the JSON syntax. The core
reports a wrong field when it starts.

**The rules from my config are missing.** They are not imported. Before you write them again, look into
the [ready-made rules](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules): common ones
are already there.

**Some servers were skipped.** A server of a type that L×Box does not support is not added, and a
neighbouring server gets a warning about it.

**Comments are gone.** In the JSON of a single server they are kept. A whole config is split into servers,
and its comments are lost.

**An `.ovpn` file.** It is not read directly. The server is described in JSON; there is an
[example](case:openvpn-wireguard-vless-one-app-android).

Do not paste a config from a stranger into the app without reading it: its servers will see where your
connections go.
