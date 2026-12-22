---
title: Two Tailscale networks (tailnets) at once on Android
desc: How to stay connected to two or more tailnets on one Android phone: a node per network in L×Box, MagicDNS for each, no account switching. Steps and limits.
card: A home tailnet and a work tailnet, both reachable by machine name, with no account switching.
route: phone → home tailnet | phone → work tailnet | phone → internet
topic: combos
kind: case
order: 10
date: 2026-12-22
related: tailscale-and-wireguard-android, android-one-vpn-three-networks, wireguard-and-warp-android
---
# How do I connect to two Tailscale networks at the same time on Android?

You have a tailnet at home with a NAS and another one at work with a Git server.
Both accounts are in the Tailscale app, and every time you need the other network
you switch. You want both open: the NAS and the Git server in two tabs of one
browser.

## Why switching accounts is not enough

The Tailscale app keeps several accounts and uses one at a time. Its documentation
on [fast user switching](https://tailscale.com/docs/features/client/fast-user-switching) says:

> A device is not able to transmit packets on multiple tailnets simultaneously.

A second VPN app does not help, because Android runs
[one active VPN service per user or profile](https://developer.android.com/develop/connectivity/vpn).

L×Box takes that single slot and runs Tailscale as a node inside its core. The core
can hold more than one such node. Each node has its own sign-in, its own state
folder and its own [MagicDNS](https://tailscale.com/docs/features/magicdns), so each
tailnet sees the phone as a separate device.

```
phone → L×Box core
 ├ ts-home → home tailnet
 ├ ts-work → work tailnet
 └ default exit → internet
```

## What you need

- L×Box from any of the three stores (links at the end of the page).
- An [auth key](https://tailscale.com/docs/features/access-control/auth-keys) from each tailnet. It is
  created on the Keys page of the admin console. In a company network an
  administrator has to give you one.

## Steps in L×Box

1. Open **≡ → Subscriptions & proxy**. This is the **Servers** screen.
2. Tap **⋮ → Add server…** and open the **Tailscale** tab.
3. Type `ts-home` into **Tag (optional)**. The tag is the name you will see in
   rules and lists, so give each network its own.
4. Paste the key of the home tailnet into **Auth key**.
5. Turn on **Accept routes** if the tailnet has
   [subnet routers](https://tailscale.com/docs/features/subnet-routers).
6. Leave **Exit node (optional)** empty and tap **Add**.
7. Repeat steps 2–6 with the tag `ts-work` and the key of the work tailnet. If this
   network runs on your own [Headscale](https://headscale.net/) server, put its
   address into **Control URL (optional)**.
8. Open **Routing → Rules** and check that **Tailscale networks** is in the list and
   turned on. A fresh install has it that way.
9. Go back to the home screen and tap **Start**.

You do not write a rule per network. **Tailscale networks** is one
[ready-made rule](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules)
that covers every Tailscale node in the list. For each connection the core asks the
running nodes whose address or name it is, and the owner takes it.

## How to check that both work

- On the home screen open the list of directions and choose **NETWORKS**. Both nodes
  are there with the state `running`. The state `sign-in needed` means that the
  tailnet did not accept the device.
- Tap a node and open its **Network** tab. **Devices** lists the machines of that
  tailnet, and **Ping** checks one of them.
- Open a machine from each network by its full name, for example
  `nas.tail1234.ts.net`.
- Open **Statistics** and tap the connection. The details show which node carried it.
  The guide explains [how to read that screen](guide:statistics-shows-which-servers-a-connection-went-through).

## Limits and common mistakes

**Short names can collide.** If both networks have a machine called `nas`, the first
node in the config answers. The full name with the tailnet domain is unambiguous.

**Subnets can collide too.** Two offices with `192.168.1.0/24` behind subnet routers
look the same to the phone, and the first node takes the traffic. Turn off **Accept
routes** on one node, or advertise different subnets.

**Exit nodes.** A node with an [exit node](https://tailscale.com/docs/features/exit-nodes)
set also appears in directions as a way to the internet. One connection leaves
through one exit; which one is decided by your
[directions](guide:2-directions-sets-the-exits) and
[rules](guide:3-rules-sets-exceptions-and-the-default-exit).

**Keys and expiry.** A one-off auth key connects one device once. The sign-in is then
kept on the phone, separately for each node. The device's own
[key expiry](https://tailscale.com/docs/features/access-control/key-expiry) still applies: L×Box warns
seven days ahead, and **Replace key** on the **Network** tab takes a new auth key.

**The first seconds after Start.** The rule begins to match once a node has
connected. Until then a request to a tailnet machine follows the rules below it.

**The Tailscale app stays off.** Starting it takes the VPN slot away from L×Box.

The full description of the form and of the **Network** tab is in the user guide:
[A Tailscale node adds the phone to your Tailscale network](guide:a-tailscale-node-adds-the-phone-to-your-tailscale-network).
To put a WireGuard tunnel next to the two tailnets, continue with
[Tailscale and WireGuard together](case:tailscale-and-wireguard-android).
