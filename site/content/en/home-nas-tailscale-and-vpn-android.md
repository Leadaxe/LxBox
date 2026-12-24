---
title: Tailscale for a home NAS plus your own VPN on Android
desc: How to open a home NAS and computers from anywhere over Tailscale while the phone's internet goes through your own VPN server: steps in L×Box, checks, limits.
card: The NAS opens over Tailscale from any network, and the internet still goes through your server.
route: phone → tailnet → NAS and home computers | phone → your VPN server → internet
topic: combos
kind: case
order: 220
date: 2026-12-22
related: tailscale-and-wireguard-android, two-tailscale-networks-android, work-vpn-anyconnect-and-personal-vpn-android
---
# How do I reach my home NAS over Tailscale while another VPN is on?

The NAS and the home computer are in Tailscale. The phone's internet goes through your own
VPN server. On Android only one of the two apps can be connected, so every look at the NAS
means switching the VPN off and back on.

Tailscale's own page about
[other VPNs](https://tailscale.com/docs/reference/faq/other-vpns) names the reason, and it is
[an Android rule](https://developer.android.com/develop/connectivity/vpn): one active VPN
service at a time. L×Box takes that single slot and runs both connections inside it. The phone
joins your tailnet as a device of its own, and your server stays the exit to the internet.

## What you get

- Files, the NAS web page and remote desktop at home open from mobile data or a café.
- No port is opened on the home router for this.
- Sites see the address of your VPN server.

## At home

If the NAS runs Tailscale itself, nothing else is needed there.

If it cannot, make a computer that is always on into a
[subnet router](https://tailscale.com/docs/features/subnet-routers). It announces the home
network, for example `192.168.1.0/24`, and the NAS becomes reachable by its usual address.
Approve the route in the Tailscale admin console.

## Steps in L×Box

1. In the Tailscale admin console create an
   [auth key](https://tailscale.com/docs/features/access-control/auth-keys).
2. In L×Box open **≡ → Subscriptions & proxy**, tap **⋮ → Add server…** and go to the
   **Tailscale** tab. Paste the key into **Auth key**.
3. If you use a subnet router, turn on **Accept routes**. Leave
   **Exit node (optional)** empty: with an exit node the entry would also compete for your
   internet traffic.
4. Tap **Add**.
5. Copy the link of your VPN server and tap **⋮ → Paste from clipboard** on the same screen.
   VLESS, Hysteria2, Trojan, WireGuard and other links are accepted.
6. In **Routing → Rules** check that **Tailscale networks** is on; in a fresh install it is.
   The last row, **Default traffic (no rule matched)**, should point to `VPN ①`.
7. Tap **Start**.

The Tailscale server does not appear among the servers of `VPN ①`. Without an exit node it does
not lead to the internet, so the
[Direction](guide:2-directions-sets-the-exits) leaves it out.

## How to check

- On the home screen, in the list of Directions, find **NETWORKS**. The Tailscale node should
  read `running`.
- Turn Wi-Fi off so that the phone is really outside the home network. Open the NAS by its
  tailnet name or by its `100.x.y.z` address.
- Open any site that shows your IP. It should show the VPN server.
- The node's **Network** tab lists the devices of the tailnet. Tap the NAS there and use
  **Ping**.
- **Statistics** names the Tailscale node for the NAS connection and your server for the site.

Names work because the node's DNS answers them; Tailscale calls this
[MagicDNS](https://tailscale.com/docs/features/magicdns), and it has to be on in the tailnet.

## Limits and common mistakes

**The café uses the same subnet as your home.** Both are `192.168.1.0/24`, so one address can
mean two devices. With Tailscale on the NAS itself, use its tailnet name or `100.x.y.z`
address: the clash does not concern them.

**The NAS opens by its tailnet address but not by `192.168.1.x`.** Either **Accept routes** is
off or the route has not been approved in the console. If you added the **Private IPs** rule and
pointed it to `direct`, see where it stands:
[rules are read top to bottom](guide:3-rules-sets-exceptions-and-the-default-exit), and one
placed above **Tailscale networks** takes the home address first.

**The key no longer works.** A one-time key is spent at the first sign-in. The app keeps the
registration after that. Clearing the app's data erases it, and the phone needs a new key.

**A detour does not hide tailnet traffic.** **Detour server** on a Tailscale node carries only
its connection to the control server. Files from the NAS do not pass through that
server, so its speed does not limit a large copy.

**Tailscale's app and L×Box together.** They still share one slot. Turn the Tailscale app off
on this phone; on the other devices nothing changes.

## What else the node can do

With **Allow Taildrop** on, the phone exchanges files with your tailnet devices through the
Share menu. A self-hosted [Headscale](https://github.com/juanfont/headscale) goes into
**Control URL (optional)**. Both are described in the guide's section on the
[Tailscale node](guide:a-tailscale-node-adds-the-phone-to-your-tailscale-network).

If your second tunnel is a WireGuard office, read
[Tailscale and WireGuard at the same time](case:tailscale-and-wireguard-android). For a home and
a work tailnet, read [Two Tailscale networks at once](case:two-tailscale-networks-android).
