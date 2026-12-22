---
title: sing-box on OpenWrt or a VPS: a GUI on your computer
desc: Run sing-box on an OpenWrt router and manage it in a desktop GUI: a separate VPN Wi-Fi network, one-time pairing, Deploy with rollback to the last config.
card: The core runs on the router or VPS, the window runs on your computer. Pair once, edit the config with the mouse, press Deploy.
route: home devices → VPN Wi-Fi on the router → your server → internet | computer → Sing-Box Launcher → router or VPS
topic: flexibility
product: launcher
kind: article
order: 520
date: 2026-12-22
related: sing-box-client-macos, sing-box-gui-windows, home-nas-tailscale-and-vpn-android
---
# How do I manage sing-box on a router without editing JSON over SSH?

Put the core on the router and the window on your computer.
[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher) for Windows and macOS has a **Remote**
tab. It connects to the `sing-box lxd` service on an OpenWrt router or a VPS, builds a config for that
machine and sends it over.

This is a GUI for sing-box on OpenWrt that lives outside the router. It adds no page to LuCI. The core
is [sing-box-lx](https://github.com/Leadaxe/sing-box-lx), the fork the launcher itself uses.

## What you get on the router

The installer creates a separate Wi-Fi network. Everything that joins it goes through sing-box. Your
main network does not depend on the core, so a broken config cannot cut off SSH or the home LAN.

You need:

- [OpenWrt](https://openwrt.org/) 22.03 or newer with nftables and dnsmasq;
- 100 MB of free space; on aarch64 and mipsel the installer can offer a packed 17 MB core;
- SSH access as root;
- the launcher on a computer in the same network.

## Set up the router

1. Connect with `ssh root@ROUTER` and run the
   [installer](https://github.com/Leadaxe/sing-box-lx/blob/lx/scripts-lx/openwrt/README.md):

   ```bash
   wget -O /tmp/lxd-setup.sh https://raw.githubusercontent.com/Leadaxe/sing-box-lx/lx/scripts-lx/openwrt/lxd-openwrt-setup.sh && sh /tmp/lxd-setup.sh
   ```

2. Answer its questions: the Wi-Fi password, the network name, addresses. Before any change it saves
   a full backup to `/root/backup-pre-lxd-<date>.tar.gz`. Copy that file to your computer.
3. Keep the summary it prints. You need the **Pair invite** line, the tun name, the tun address and
   `include_interface`.

Right after this the new Wi-Fi works but goes out directly. The VPN starts once you send your config.

## Pair the launcher and send a config

1. In the launcher open **Remote → + Add**.
2. Fill in **Name**, paste the whole invite line into **Invite**, choose **Platform** `linux` and your
   router's **Architecture** (aarch64 is `arm64`). Press **Add**, then **Connect**.
3. Press **Configure**. This opens a Configurator that belongs to this machine only.
4. On the **Target** tab turn on **Gateway mode (share to LAN)** and put `br-lxdvpn` into
   **LAN interfaces**.
5. In **Settings → TUN** enter the values from the summary: interface name `lxd-tun0`, address
   `172.16.0.1/30`, strict route off, stack `system`.
6. Add your subscription or server on **Sources**, choose the rules, press **Save**.
7. Press **Deploy** in the machine's row.

The router checks the config before switching to it. If the new one does not start, the last working
config comes back.

## On a VPS

There is no automatic installer for other Linux systems. `sing-box lxd --service=install` prints the
exact commands for your system, and you run them yourself. Then create an invite on the machine with
`sing-box lxd client add --name laptop` and paste it into the same **+ Add** window. The service setup
is described in the
[lxd daemon guide](https://github.com/Leadaxe/sing-box-lx/blob/lx/docs-lx/lxd-daemon.md). Do not expose
the control port to the internet unless you need to.

## How to check

- Join the new Wi-Fi with a phone and open a page that shows your IP. It should be your server's.
- Open the same page from the main network. The address there stays the provider's.
- Expand the machine's row with the **▾** arrow. **Traffic profiler** shows connections by client, and
  **Host telemetry** shows CPU, memory and storage.

## Limits and common mistakes

- **The router does not refresh subscriptions itself.** The launcher does it. Turn on
  **✎ → Auto-deploy subscription updates**; it checks once an hour while the launcher is running and
  the computer is awake.
- **`enroll: no active enrollment code`.** The code works once and disappears when the service
  restarts. Create a new invite.
- **The invite contains `127.0.0.1`.** Replace it with an address your computer can reach, for example
  `192.168.10.1:19091`.
- **The core stopped, and the VPN Wi-Fi has no internet.** This is by design: devices there do not go
  out past the VPN.
- **Deploy and Restart** drop the connections of the VPN network for a moment.
- **A firmware update erases the core** unless its files are listed in `/etc/sysupgrade.conf`.
- **Deleting a machine in the launcher does not revoke access.** Run `sing-box lxd client remove` on
  the machine.
- **The Windows 7 build** has no **Remote** tab.
- The installer was checked on a RouteRich AX3000 with an OpenWrt 24.10 fork. If yours behaves
  differently, [open an issue](https://github.com/Leadaxe/sing-box-lx/issues).

Details on the tab are in
[Daemon mode and remote machines](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/DAEMON_AND_REMOTE.md).
To install the launcher first, see [macOS](case:sing-box-client-macos) or
[Windows](case:sing-box-gui-windows).
