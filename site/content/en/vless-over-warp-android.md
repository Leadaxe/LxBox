---
title: VLESS through Cloudflare WARP on Android, both ways
desc: How to chain a VLESS server and Cloudflare WARP on Android: exit through WARP or enter through it, with Detour or a hop chain in L×Box, and per-hop checks.
card: Pass through your VLESS server and leave through WARP, or enter through WARP and leave through the server.
route: phone → VLESS server → WARP → site | phone → WARP → VLESS server → site
topic: protocols
kind: case
order: 40
date: 2026-12-22
related: wireguard-and-warp-android, android-one-vpn-three-networks, two-tailscale-networks-android
---
# How do I chain VLESS and WARP on Android?

You have your own VLESS server. You want websites to see a Cloudflare address and not
the address of your server. Or the reverse: the phone should reach the server through
WARP, so that the server does not see the address of your mobile network. In both cases
one tunnel has to run inside the other.

## Which order do you need?

| Route | Sites see | Who sees the phone's own address |
|---|---|---|
| phone → VLESS → WARP → site | a Cloudflare address | your VLESS server |
| phone → WARP → VLESS → site | your server's address | Cloudflare |

Separate apps cannot build either route: Android runs
[one active VPN service per user or profile](https://developer.android.com/develop/connectivity/vpn),
so the output of one app cannot be passed to another. L×Box has both protocols in one
core, and a server there has a **Detour** setting: which other server its connection
goes through. The sing-box core calls it
[`detour`](https://sing-box.sagernet.org/configuration/shared/dial/).

## Preparation

1. Get WARP with the VPN off: **≡ → Subscriptions & proxy → ⋮ → Get WARP**, then
   **Get WARP** on the **Auto** tab. A `WARP` folder appears. It works as one
   group with two servers: one over AmneziaWG (WireGuard with obfuscation), one over MASQUE.
2. Copy the `vless://` link of your server and tap **⋮ → Paste from clipboard**. Add the
   server by its own link and not as a part of a subscription: the detour window does
   not list subscription servers.

## Route 1: leave through WARP

1. On the **Servers** screen open the `WARP` folder and its **Settings** tab.
2. Tap **Detour server** and choose your VLESS server under **Standalone servers**. Both
   WARP servers now connect through it. The line below the setting shows the route.
3. Open **Routing → Directions**, tap `VPN ①`, type `^WARP$` into **Node filter (regex)**
   and tap **Save**. Without the filter the [direction](guide:2-directions-sets-the-exits)
   also holds the VLESS server, and part of the traffic may leave from it.
4. In **Routing → Rules** check that **Default traffic (no rule matched)** says `VPN ①`.
5. Tap **Start**.

The same recipe is in the guide under
[Double hop](guide:double-hop-the-last-server-does-not-see-your-ip).

## Route 2: enter through WARP

1. Clear the detour of the `WARP` folder if you set it before: the two settings together
   make a loop, and the VPN will not start.
2. Tap the VLESS server, then **Node → Detour server**. Choose `WARP` under **Replace groups**:
   the group picks one of its two servers by itself. To fix one of them, expand the row of
   the folder below. Save.
3. In **Routing → Directions → VPN ①** set a filter that matches only the name of the
   VLESS server.
4. Tap **Start**.

## Another way: a hop chain

If you want to see the route as a list, use **⋮ → Add hop chain…** on the **Servers**
screen and add positions in packet order. The first is the hop closest to you, the last
one is what the site sees. A chain and a detour do the same work, so one of them is
enough. The guide compares them in
[Hop chains](guide:a-chain-builds-a-route-a-detour-adds-an-intermediate-server-in-front-of-one-server).

The chain has a **Diagnostics** tab. With the VPN on, **Probe by position** measures the
route hop by hop and shows [where it breaks](guide:the-diagnostics-tab-shows-which-hop-breaks-the-chain).

## How to check

- Open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace). On
  route 1 the page says `warp=on`, and `ip` is not the address of your server. On
  route 2 it says `warp=off`, and `ip` is the address of your server.
- Open **Statistics** and tap any connection. The **Detour** line lists
  [both servers](guide:statistics-shows-which-servers-a-connection-went-through).

## Limits and common mistakes

**Route 1 needs UDP on the server, or MASQUE.** AmneziaWG works over UDP only. If your
server does not forward UDP, the connection looks established and no data arrives.
MASQUE has a way out: the wizard gives it the HTTP version `Auto (h3 → h2)`, which tries
HTTP/3 for 3 seconds and then goes to HTTP/2 over TCP. A MASQUE server made by hand with
a fixed `h3` times out behind a TCP hop. The guide lists
[what can stand after what](guide:a-chain-needs-a-recent-core-and-compatible-hops).

**The intermediate server disappeared.** If the server chosen as a detour is turned off, the
one behind it connects directly, and L×Box marks it with ⚠ and
`Hop … unavailable: hop removed`. If it is deleted, the detour is cleared and the app
says so. Look at the route line under **Detour server** after changing the server list.

**"Routing loop — VPN not started".** Two servers go through each other. The window lists
them; clear the detour of one.

**A server from a subscription.** Long-press it, tap **Copy URI** and paste the link as a
separate server. The other way is a direction with
[**Use as detour**](guide:a-direction-with-use-as-detour-serves-as-a-switchable-intermediate-server).

**Two layers cost time.** Each connection is encrypted twice and travels to both servers.
The ping in the list includes the whole route.

More about the parts: [Get WARP](guide:get-warp-adds-a-server-without-a-subscription),
the [VLESS outbound in sing-box](https://sing-box.sagernet.org/configuration/outbound/vless/).
If you need the two side by side and not one inside the other, see
[one VPN for three networks](case:android-one-vpn-three-networks).
