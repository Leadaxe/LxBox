---
title: sing-box GUI for Windows: install and add your first server
desc: Install a sing-box GUI on Windows 10, 11 or 7, get past the SmartScreen notice, paste a VLESS link or subscription and check which program uses the VPN.
card: An installer with the core inside, a window for links and subscriptions, and a choice between a system VPN and a proxy without admin rights.
route: Windows → Sing-Box Launcher → your server → internet
topic: setup
product: launcher
kind: article
order: 510
date: 2026-12-22
related: sing-box-client-macos, manage-sing-box-openwrt-remote, free-vpn-android-without-server
---
# How do I run sing-box on Windows with a normal window?

[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher) is a free open-source sing-box GUI
for Windows. The installer already contains the core and the network driver. You paste a link or a
subscription, press **Save**, press **Start**, and there is no JSON to write.

## Pick the file

All files are on the [latest release page](https://github.com/Leadaxe/singbox-launcher/releases/latest).

| Windows | File | What is inside |
|---|---|---|
| 10 / 11 x64 | `…-win64-setup.exe` | Installer with everything included |
| 10 / 11 x64 | `…-win64-full.zip` | Portable copy with everything included |
| 10 / 11 x64 | `…-win64.zip` | Portable copy, the core downloads from the window |
| 7, x86 or x64 | `…-win7-32.zip` | Separate build, always runs as administrator |

The installer asks for administrator rights once. The program goes to `C:\Program Files`, your
settings to `%LOCALAPPDATA%\singbox-launcher`. Unpack a portable copy into a folder you can write to:
its settings stay next to the program.

## Install

1. Run the installer. It is not code-signed yet, so Windows may show "Windows protected your PC".
2. Before you continue, compare the file with `checksums.txt` from the same release:

   ```powershell
   Get-FileHash .\singbox-launcher-<version>-win64-setup.exe
   ```

3. If the hash matches, choose **More info → Run anyway**.
4. Open the launcher. With `…-win64.zip`, press **Download** on the **Local** tab, then
   **Download wintun.dll**. [Wintun](https://www.wintun.net/) is the driver that creates the VPN
   network adapter.

## Add the first server

1. Press **⚙️ Configurator** and open the **Sources** tab.
2. Paste a subscription URL, a server link (`vless://`, `trojan://`, `hysteria2://`, `ss://`) or the
   text of a WireGuard `.conf`, and press **Add**.
3. To fill in a form instead, use **⋮ → Add server**.
4. Look through **Rules** and **DNS**. The ready-made rule sets are described
   [in the README](https://github.com/Leadaxe/singbox-launcher#declarative-routing-with-preset-bundles).
5. Press **Save**, return to **Local** and press **Start**.

With no server at hand, press **Get free WARP servers** on the empty **Sources** tab. The launcher
registers a Cloudflare WARP account and adds its servers.

## System VPN or proxy

By default the launcher uses TUN: a network adapter that takes traffic from every program. Windows
lets only administrators create it. If the launcher runs without these rights, **Start** opens a
dialog:

- **Restart as administrator** keeps TUN. Windows asks for confirmation, and the launcher restarts
  with the same settings.
- **Switch to proxy mode** works without administrator rights. Browsers and other programs that
  follow the Windows system proxy go through the VPN. The rest connect directly.

To start with the computer, use **Settings → Connection → Start with Windows** and
**Connect VPN at sign-in**.

## How to check

- The left column of **Local** shows the servers and their ping.
- Open a site from **Diagnostics → IP Check Services**. It should show your server's address.
- Press **Traffic profiler** under Start/Stop. It shows which process opened a connection, where it
  goes and through which server. A program missing here in proxy mode does not follow the system proxy.

## Limits and common mistakes

- **The antivirus removed `sing-box.exe`.** Restore it from quarantine and exclude the program and
  data folders. The steps are
  [in the troubleshooting guide](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.md#the-antivirus-deletes-or-blocks-the-launcher-or-sing-boxexe).
- **Start asks about administrator rights.** This is the TUN dialog described above. More detail is
  [in the same guide](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.md#start-shows-tun-needs-administrator-rights).
- **`set ipv6 address: Element not found`.** IPv6 is turned off in Windows. The launcher offers
  **Start without IPv6**.
- **The core stops at once.** Open **Diagnostics → Log window** and find the
  [line with `FATAL`](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.md#the-core-does-not-start-the-log-says-fatal).
- **The subscription loads empty.** The provider may count devices. Check **Send device ID** in
  the launcher's settings.
- **Windows 7** has no installer and no start with Windows.

The launcher also runs [on a Mac](case:sing-box-client-macos) and can manage
[sing-box on an OpenWrt router](case:manage-sing-box-openwrt-remote). Bug reports go to
[GitHub issues](https://github.com/Leadaxe/singbox-launcher/issues).
