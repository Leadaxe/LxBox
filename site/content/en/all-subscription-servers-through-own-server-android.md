---
title: Route all subscription servers through your own server
desc: Send a whole VPN subscription or folder through your own first server in L×Box on Android: one setting for all servers, a switchable hop, a route check.
card: One setting on the subscription, and each of its servers connects through your VPS. You can change the first server from the home screen.
route: phone → your own server → any server of the subscription → site
topic: combos
kind: case
order: 1140
date: 2026-12-23
related: double-hop-vpn-android, vless-over-warp-android, several-vpn-subscriptions-one-app
---
# How do I send every server of a subscription through my own server?

Open the subscription in L×Box, go to its **Settings** tab and pick your server in the **Detour server**
row. From then on every server of the subscription connects through it, including the ones that arrive
with the next update. The subscription's servers see the address of your server instead of the phone's.
Sites see the address of the subscription's server.

The article on [double VPN](case:double-hop-vpn-android) does the same for a single server. This one is
about a whole subscription or folder.

## When you need this

- You do not want the VPN provider to see your home or mobile address.
- The subscription's servers are reachable from your VPS but work poorly from your network.
- The provider expects connections from one address, while your phone keeps changing networks.

No server of your own? [Cloudflare WARP](case:vless-over-warp-android) can take the first place.

## Set it up

1. Add your server on its own: **≡ → Subscriptions & proxy → ⋮ → Paste from clipboard**. Make sure it
   works by itself.
2. Tap the subscription and open the **Settings** tab.
3. In the **Detour** section tap **Detour server** and choose your server under **Standalone servers**.
   The route appears below: `Phone → … → Nodes → Internet`.
4. Restart the VPN and pick any server of the subscription on the home screen.

A folder of your own servers has the same **Settings** tab and works the same way. The whole chain runs
[inside one tunnel](guide:the-whole-detour-chain-runs-inside-one-tunnel), so you do not need a second
VPN app. In the sing-box core this is
[the `detour` field](https://sing-box.sagernet.org/configuration/shared/dial/).

### If the subscription already has intermediate servers

Then you see a **Detour servers** block instead of a single row. Choose **Add detour**, set your server
in **Outbound** and decide what happens to the provider's intermediate servers:

| Mode | What happens |
|---|---|
| **Replace all** | the provider's intermediate servers are dropped, and everything goes through yours |
| **Fill missing** | the provider's intermediate servers stay |

Take **Replace all** if every server should follow the same path.

In a folder **Fill missing** works differently: a server with its own **Detour server** keeps it and
does not get the folder's server. The others connect through the folder's server.

## A first hop you can switch

If you have two or three servers of your own, point the subscription at a Direction instead of one of
them:

1. In **Routing → Directions** create a Direction that contains only your first-hop servers. A
   [name pattern](guide:regular-expressions-regex) selects them.
2. Under **Behavior** turn on **Use as detour** and save. The name gets a ⚙ mark.
3. In the subscription settings open **Detour server** and choose this Direction under **Directions**.

You can now change the first server from the home screen: switch to that Direction and tap another
server. The whole subscription follows. The user guide explains
[switchable intermediate servers](guide:a-direction-with-use-as-detour-serves-as-a-switchable-intermediate-server)
in detail.

## How to check

1. Open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace). The `ip` line should
   show the address of the subscription's server.
2. Open **Statistics** and tap any connection. The **Detour** row lists
   [both servers](guide:statistics-shows-which-servers-a-connection-went-through).
3. Pick another server of the subscription and repeat. Your server should still be in the row.

## Limits and common mistakes

**Your server is off, and the others connect directly.** This is the main risk: the subscription sees
your address again. L×Box shows ⚠ and the text
`Not applied: the detour is unavailable, nodes connect directly.` If you delete your server, the setting
is cleared and the app tells you.

**An empty Direction behaves differently.** If no server matches the pattern of the first-hop Direction,
traffic stops. It does not go out directly. Fix the pattern.

**Use as detour was turned off.** Subscriptions that went through this Direction go back to `None`.
Turning the switch on again does not restore the link, so choose the Direction once more.

**The server you want is not offered.** Servers from subscriptions are not listed there, because they
change with updates. Use **Copy URI** on the server and add it separately.

**A server is gray and says `leads back here`.** It already goes through the item you are editing. That
would make [a loop](guide:detours-form-a-chain-but-not-a-loop), so it cannot be chosen.

**WireGuard servers of the subscription do not connect.** [WireGuard](https://www.wireguard.com/) runs
over UDP, and the first server has to pass UDP. The guide lists
[compatible hops](guide:a-chain-needs-a-recent-core-and-compatible-hops).

**Only one server of the subscription needs another path.** The setting covers the subscription as a
whole. Add a copy of that server as a separate entry and set **Detour server** on the copy.

**It got slower.** Traffic now passes two servers. Choose a first server that is close to you and has
bandwidth to spare, since everything goes through it.
