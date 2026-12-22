---
title: Alternative to NekoRay for Windows, macOS and Linux
desc: NekoRay is archived on GitHub. How to move server links, subscriptions and JSON configs to Sing-Box Launcher, and which settings you have to enter again.
card: The NekoRay repository is read-only. What moves to another sing-box client as is, and what you set up again.
route: NekoRay links and subscriptions → Sing-Box Launcher → internet
topic: availability
product: launcher
kind: article
order: 820
date: 2026-12-22
related: vless-client-windows, split-tunneling-desktop, sing-box-gui-linux
---
# What can I use instead of NekoRay, and how do I move my servers?

[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher) is a free open-source desktop client
for Windows and macOS; on Linux you build it from source. Like NekoRay, it runs on sing-box. Server
links and subscriptions move by copy and paste. Routing rules have to be set up again.

## What happened to NekoRay

The [NekoRay repository](https://github.com/MatsuriDayo/nekoray) was archived by its owner on
17 March 2025 and is read-only. Its description says in Chinese that the project is no longer
maintained and asks users to find a replacement. The program was also called NekoBox For PC. Copies
that are already installed are not affected by the archive notice, but new fixes are not published there.

## What moves and what does not

| In NekoRay | In Sing-Box Launcher |
|---|---|
| Subscription address | Paste into **Sources**, press **Add** |
| Links to SOCKS, HTTP, Shadowsocks, VMess, VLESS, Trojan, TUIC, Hysteria2, NaïveProxy servers | Paste into the same field, several at once, one per line |
| A server you have as sing-box JSON | Paste the JSON into the same field |
| WireGuard `.conf` | Paste the text, or **⋮ → Add from file** |
| Routing rules | Set up again in **Rules** |
| Program settings and the profile database | Not imported |

Every accepted protocol and format is in the
[protocol reference](https://github.com/Leadaxe/singbox-launcher/blob/main/contract/docs/generated/index.md).

## Move your servers

1. Collect the subscription addresses and server links. Take them from NekoRay's own profiles or from
   your provider's page.
2. Install the launcher: [Windows 10, 11 and 7](case:sing-box-gui-windows),
   [macOS](case:sing-box-client-macos) or [Linux, from source](case:sing-box-gui-linux).
3. Quit NekoRay, so that only one program controls the system proxy and the routes.
4. In the launcher, press **⚙️ Configurator**, open **Sources**, paste the addresses and links, and
   press **Add**.
5. Press **Save**, return to the **Local** tab and press **Start**.
6. Keep NekoRay's folder until every server you need answers in the launcher.

## Set up the rules again

Open **⚙️ Configurator → Rules**.

- **📚 Add from library** has ready-made rules for the local network, ads, BitTorrent, messengers and
  games. They are listed
  [in the README](https://github.com/Leadaxe/singbox-launcher#declarative-routing-with-preset-bundles).
- **➕ Add Rule** makes your own rule by domain, address, port or program.
- **Default direction:** decides where the remaining traffic goes: `proxy-out` is the VPN,
  `direct-out` is the ordinary connection.

The steps with examples are in [split tunneling on the desktop](case:split-tunneling-desktop).

If your traffic passes two servers in a row, create the route with **⋮ → Add hop chain** on
**Sources**. To let the launcher choose among several servers, use **⋮ → Add auto group**.

## How to check

- The list on **Local** shows a ping for each server that answers.
- **Diagnostics → IP Check Services** opens sites that show your address. It should be the server's.
- **Traffic profiler** shows the program, the rule and the server for each connection. Go through the
  sites you had rules for.

## Limits and common mistakes

- **The provider gives only a Clash file.** The launcher reads link lists, sing-box and Xray JSON,
  WireGuard `.conf` and Amnezia links. Clash YAML is not on this list. Ask the provider for a link in
  the v2rayN or sing-box format.
- **The subscription is empty.** Some panels count devices. Check that **Send device ID** is on.
- **A NaïveProxy server is missing.** This protocol needs a library next to the core. Press
  **Local → Download** to reinstall both, as described
  [in the troubleshooting guide](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.md#naive-nodes-are-missing-from-the-config).
  The Windows 7 core and the core for Intel Macs with macOS older than 13 do not have this protocol.
- **Start asks about administrator rights on Windows.** The system VPN needs them. Choose
  **Restart as administrator**, or **Switch to proxy mode** to work without them.
- **No ready-made package for Linux.** Today you build the program yourself.

Something from your NekoRay setup has no place here? Describe it in
[GitHub issues](https://github.com/Leadaxe/singbox-launcher/issues).
