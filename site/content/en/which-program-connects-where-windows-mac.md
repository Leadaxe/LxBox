---
title: See which program connects to which address on Windows or Mac
desc: Find out which program opens which connections on a Windows PC or a Mac, whether they go through the VPN, and set a separate route for one program.
card: A live list of connections with the program, the address and the server used. Then one rule sends that program the way you need.
route: Program → rule → VPN server, direct or reject → internet
topic: flexibility
product: launcher
kind: article
order: 970
date: 2026-12-22
related: split-tunneling-desktop, vpn-stays-on-after-closing-app-mac-windows, sing-box-gui-windows
---
# How do I see which program is connecting to what address on Windows or Mac?

[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher) has a window called Traffic
Profiler. It lists connections as they happen: the program, the domain or IP address, and the server
each one went through. When you see something unwanted, one rule sends that program directly, through
another server, or refuses it.

## System tools and the profiler

If you do not use a VPN, the tools of the system are enough.
[TCPView](https://learn.microsoft.com/en-us/sysinternals/downloads/tcpview) from Microsoft shows
open connections with the process name, and
[netstat](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/netstat)
prints them in a terminal.

The profiler answers a different set of questions, because it reads the data from the core that
carries the traffic:

| Question | Where to look |
|---|---|
| Which program connects, and to which domain | **Live** tab |
| Did this connection go through the VPN or directly | the outbound next to the connection |
| Which domains does one program use | **Per-process → Domains** |
| Why does the program fail to load | the ⚠ mark and the **DNS×** filter |
| What did my reject rule refuse | **Rejected** filter |

## Watch everything at once

1. Start the VPN in the launcher.
2. On the **Local** tab press **Traffic profiler**, the button under Start/Stop. It opens a separate
   window you can keep next to the program.
3. Stay on **Live**. New events appear at the top.
4. Narrow the list with the filters **DNS**, **DNS×**, **TCP**, **UDP**, **Rejected**, or type a
   domain, an IP address or a program name into the search field.

## Record one program

1. Open the **Per-process** tab and press **Pick process & START**.
2. Choose the program. Those already producing traffic are at the top of the list.
3. Use the program for a minute: sign in, open a page, send a message.
4. Press **STOP**.

**Domains** sorts the addresses by traffic volume. **IPs** helps when a connection has no domain name.
**Connections** shows the rule and the server of every connection. The last 60 seconds before the
start are included, so you do not have to be quick.

To send a recording to someone, open **⋮** and choose **Copy session JSON** or **Export session
JSON…**. The file contains the addresses the program visited, so read it before sharing. The other
menu items are in
[the profiler guide](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TRAFFIC_PROFILER.md).

## Give the program its own route

1. Open **⚙️ Configurator → Rules** and press **➕ Add Rule**.
2. Press **+ Condition**, choose **Process**, then **Name**, and pick the program. For a group of
   files use **Path regex**, for example `.*steam.*`.
3. Set the direction: a VPN server, direct, or reject.
4. Save and restart the VPN if the launcher asks.

These conditions become `process_name` and `process_path_regex` in the
[sing-box route rule](https://sing-box.sagernet.org/configuration/route/rule/). Rules are read from
top to bottom, so a rule for one program should stand above the general ones. Rules by domain and by
country are described in [split tunneling on a computer](case:split-tunneling-desktop).

## How to check

- Start the program again and find it in **Live**. The new connections should show the direction you
  chose.
- With the Daemon engine open the **By rule** tab. Your rule should have matches. **Show never
  matched** lists the rules that did not fire.
- For a refused program turn on the **Rejected** filter. The row shows the address, the program, the
  number of refusals and the rule.

## Limits and common mistakes

- **The list is empty.** The profiler sees traffic that enters sing-box. In proxy mode a program that
  ignores the system proxy is not there. Turn on TUN.
- **The program name is missing.** The config was built with process search off. Open the
  Configurator and save it again: the current template turns
  [`find_process`](https://sing-box.sagernet.org/configuration/route/) on.
- **There are almost no DNS lines.** With the Process engine turn on **Verbose logs (debug)**. This
  reloads the core and drops active connections, including calls and downloads.
- **By rule and Rejected are unavailable.** They need the Daemon engine or a remote machine.
  [How to switch the engine](case:vpn-stays-on-after-closing-app-mac-windows).
- **The recording is gone.** The launcher keeps the last five recordings in memory and clears them on
  exit. Export what you need.
- **One recording holds up to 50,000 events or three hours.** Only one recording runs at a time.
- **On a router you see devices, not programs.** Open **Remote → More → Traffic Profiler**. The
  setup is in [managing sing-box on a router](case:manage-sing-box-openwrt-remote).
- **⚠ is a hint, not a verdict.** It marks a DNS timeout or a connection reset early. Try the same
  address through another server to compare.

The window is part of the launcher [for Windows](case:sing-box-gui-windows) and
[for the Mac](case:sing-box-client-macos).
