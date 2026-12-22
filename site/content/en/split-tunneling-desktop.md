---
title: Split tunneling on Windows and macOS by domain and process
desc: Send chosen sites or programs through the VPN and the rest directly on Windows and macOS: rules by domain, IP and process, rule order and a way to check.
card: Choose by site or by program what goes through the VPN and what connects directly.
route: Browser → VPN server | Bank, LAN, games → directly
topic: flexibility
product: launcher
kind: article
order: 810
date: 2026-12-22
related: sing-box-gui-windows, sing-box-client-macos, vless-client-windows
---
# How do I send only some sites or programs through a VPN on Windows or macOS?

Use [Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher), a free open-source VPN client
for the desktop. In its **Rules** tab you say which domains, addresses or programs go through a server
and which connect directly. One VPN stays on, and each connection takes the route you gave it.

If the launcher is not installed yet, start with [Windows](case:sing-box-gui-windows) or
[macOS](case:sing-box-client-macos).

## Choose what happens by default

Open **⚙️ Configurator → Rules**. **Default direction:** at the bottom decides where traffic goes
when no rule matches it.

| You want | Default direction | Rules |
|---|---|---|
| Everything through the VPN, with exceptions | `proxy-out` | Exceptions → `direct-out` |
| Only chosen sites or programs through the VPN | `direct-out` | Chosen ones → `proxy-out` |

`proxy-out` is the VPN, `direct-out` is your ordinary connection. Rules are checked from top to
bottom. Drag a narrow rule above a broad one if both can match.

## Start from a ready-made rule

Press **📚 Add from library**. A copy of the rule goes into your list with a checkbox and its own
**Direction:**. The library includes:

- **Private IPs** and **Local/LAN domains** keep your printer, NAS and router reachable. Both are on in
  a new profile.
- **Messengers** covers Telegram, WhatsApp, Discord, Signal and Zoom by domain and by program.
- **AI services** covers Claude, ChatGPT, Perplexity and Gemini.
- **Games** and **Gaming ports** send game traffic directly.

The full table is
[in the README](https://github.com/Leadaxe/singbox-launcher#declarative-routing-with-preset-bundles).

## Add a rule by domain

1. Press **➕ Add Rule**, then **+ Condition → Destination / Rule sets**.
2. Enter the site in **Domain suffixes**. `example.com` there also covers `www.example.com`.
   **Domains** matches only the exact name.
3. For an office network, use **IP addresses / CIDR**, for example `10.0.0.0/8`.
4. Choose the direction and save the rule.

## Add a rule by program

1. Press **➕ Add Rule**, then **+ Condition → Process**.
2. Press **Select Processes...** and pick a running program. This way you get its exact name.
3. For a program with several processes, use **Path regex** instead. `.*steam.*` matches every
   program with `steam` in its path.
4. Choose the direction and save the rule.

Several conditions in one rule are joined with AND: a process plus a domain means "this program, and
only on this site". **Rule group** gives you "any of" and **Not**. The core's own list of conditions
is in the [sing-box rule reference](https://sing-box.sagernet.org/configuration/route/rule/).

When the rules are ready, press **Save**. Stop the VPN if it is running and press **Start**.

## How to check

1. Press **Traffic profiler** on the **Local** tab.
2. Open the site or program you wrote the rule for.
3. On the **Live** tab, type the site or program name into the search box and click a row. The details
   show **Process**, **Rule** (the rule that matched) and **Outbound** (the route).

The [profiler guide](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TRAFFIC_PROFILER.md)
explains the rest. You can also open **Diagnostics → IP Check Services** in a browser that has
a rule and in one that has none, then compare the addresses.

## Limits and common mistakes

- **In proxy mode some programs skip the rules.** They ignore the system proxy, so the launcher never
  sees them. Keep the system VPN (TUN) on: it takes the traffic of every program. On Windows it
  [needs administrator rights](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.md#start-shows-tun-needs-administrator-rights).
- **A domain rule does nothing.** Check that **Traffic Processing** is on and first in the list.
  Without it the launcher does not know the site name. In Chrome, **Block HTTPS/SVCB records** also
  helps: it stops the browser from encrypting the name.
- **A game ignores a domain rule.** Games often connect by IP address. Write the rule by program.
- **macOS sends its DNS queries past the tunnel.** Domain rules for connections still work, but DNS
  rules do not see those queries. The workaround is
  [in the troubleshooting guide](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.md#tun-is-up-but-dns-queries-go-past-the-tunnel).
- **A site opens only in part.** Pages load pictures and scripts from other domains. Find them in the
  profiler and add them to the same rule.

On Android the same idea works per app: see
[one app directly, the rest through the VPN](case:banking-app-direct-rest-vpn-android). Missing a
condition? Write to [GitHub issues](https://github.com/Leadaxe/singbox-launcher/issues).
