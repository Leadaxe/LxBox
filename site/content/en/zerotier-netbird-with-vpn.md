---
title: ZeroTier or NetBird together with a VPN on Android
desc: L×Box has no ZeroTier or NetBird node. Three ways to reach your devices and keep a VPN on Android today, what each one costs, and where to ask for support.
card: There is no such node in L×Box today. Three workarounds and what each one costs.
route: phone → ZeroTier or NetBird → your devices | phone → L×Box → internet
topic: combos
kind: article
order: 720
date: 2026-12-22
related: two-vpns-at-once-android, home-nas-tailscale-and-vpn-android, tailscale-without-app-headscale
---
# Can I use ZeroTier or NetBird and a VPN at the same time on Android?

Not as two ordinary VPN apps: Android keeps one of them connected. L×Box puts several networks
into one app, but it has no ZeroTier or NetBird node. The sing-box core it is built on has no such
protocols. Today there are three ways round. We have not tested any of them with ZeroTier or
NetBird, so check each one with your own network.

The limit is described in the
[Android documentation](https://developer.android.com/develop/connectivity/vpn). ZeroTier says the
same in [its FAQ](https://docs.zerotier.com/faq/android-badtoggle/): both apps can be installed, and
starting one stops the other.

## Which way fits you

| Way | Suits you if | The cost |
|---|---|---|
| L×Box as a local proxy | only a browser or a few apps need the VPN | each app needs its own proxy setting |
| WireGuard to a machine inside the network | you have a computer that is always on | you set up a server on it |
| Tailscale instead | you can change the network | every device has to be moved |

## 1. L×Box as a local proxy

ZeroTier or NetBird takes the VPN slot, and L×Box works without a tunnel.

1. In L×Box open **VPN Settings → Mode** and choose **Proxy**.
2. Tap **Start** on the home screen. L×Box opens a proxy at `127.0.0.1:2080` for HTTP and SOCKS5.
3. Turn on ZeroTier or NetBird.
4. Enter the proxy address in the apps that need the VPN.

Only those apps go through L×Box. Apps without a proxy setting use the plain network. More in
[operating mode](guide:operating-mode-tunnel-local-proxy-or-both).

## 2. WireGuard to a machine inside the network

The phone connects by WireGuard to your home computer or server, and that machine is a member of the
ZeroTier or NetBird network. L×Box keeps the VPN slot and holds this tunnel next to your other
servers.

1. Set up a [WireGuard](https://www.wireguard.com/quickstart/) server on that machine and make a
   config for the phone.
2. On the same machine allow forwarding from WireGuard into the ZeroTier or NetBird interface, with
   address translation. ZeroTier shows the principle in its article on
   [routing between networks](https://docs.zerotier.com/route-between-phys-and-virt/).
3. In the phone's config set `AllowedIPs` to the address range of your ZeroTier or NetBird network.
   The range is shown in the network's console.
4. Copy the config, and in L×Box tap **Servers → ⋮ → Paste from clipboard**.
5. On the server's **Node** tab turn on **Only its own networks**.
6. In **Routing → Rules** check that **Tunnel routes** is on. A fresh install has it on.
7. Restart the VPN.

The preset sends the range into this tunnel, and everything else goes by your usual rules. The same
layout with an office network is in
[Tailscale and WireGuard](case:tailscale-and-wireguard-android).

## 3. Tailscale instead

L×Box has a [Tailscale node](guide:a-tailscale-node-adds-the-phone-to-your-tailscale-network). It works
next to VLESS, WireGuard and other servers, and the Tailscale app is not needed. Devices without
Tailscale can be reached through a
[subnet router](https://tailscale.com/docs/features/subnet-routers). If you want your own control
server, the node accepts the address of a Headscale server:
[how to connect it](case:tailscale-without-app-headscale). You can try it on two devices before you
move the rest.

## How to check

- Open a device of your network by its IP address, then any website.
- With ways 2 and 3 open **Statistics** and tap the connection: it
  [names the server](guide:statistics-shows-which-servers-a-connection-went-through) that carried it.
- With way 1 open an IP page in the app with the proxy and in one without. The addresses should
  differ.

## Limits and common mistakes

**One of the apps does not start.** **Always-on VPN** in Android settings reserves the slot for one
app. Turn it off for the app you are not using.

**The machine answers, the other devices do not.** With way 2 this points to forwarding or address
translation on the machine. L×Box has done its part when Statistics shows the WireGuard server on the
connection.

**Names do not open.** The preset routes addresses, not names. Use IP addresses or give the domain
[its own DNS server](guide:dns-rules-assign-a-dns-server-to-a-domain).

**Device discovery does not work.** Broadcast traffic does not pass through a routed tunnel, so open
devices by address.

## What is not there

L×Box has no ZeroTier or NetBird node, and none is planned. If the network can be built on Tailscale or WireGuard, it already runs in L×Box next to your other servers.
