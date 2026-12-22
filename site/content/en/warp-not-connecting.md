---
title: WARP not connecting on Android: endpoint, masking, MASQUE
desc: WARP not working on Android? Test Cloudflare endpoints on your network, turn on WireGuard masking or switch to MASQUE over TCP, step by step in L×Box.
card: Find a Cloudflare address that answers on your network, mask WireGuard or go over TCP.
route: phone → WARP over AmneziaWG (UDP) → internet | phone → WARP over MASQUE (TCP 443) → internet
topic: stability
kind: article
order: 330
date: 2026-12-22
related: amneziawg-wireguard-obfuscation-android, mtu-mobile-network, vless-over-warp-android
---
# WARP is not connecting on my phone. What do I do?

If WARP is not working on Android, change one of three things: the address it connects to
(the endpoint), the look of its packets, or the transport. In L×Box the **Get WARP** wizard
tries them for you. It registers a free WARP account, tests Cloudflare addresses on your
current network and keeps the servers that answered.

## Why it fails on one network and works on another

WARP over WireGuard uses UDP. For its business client Cloudflare lists
[UDP 2408 and the fallback ports 500, 1701 and 4500](https://developers.cloudflare.com/cloudflare-one/team-and-resources/devices/cloudflare-one-client/deployment/firewall/).
A mobile operator or an office network may drop these ports, one address range, or packets
that look like WireGuard. MASQUE, the second transport, runs over QUIC on port 443 and can
fall back to TCP. It carries IP packets inside HTTP, as described in
[RFC 9484](https://www.rfc-editor.org/rfc/rfc9484).

## Step 1. Let the wizard test

1. Turn the VPN off. The test does not run while it is on.
2. Open **≡ → Subscriptions & proxy → ⋮ → Get WARP**.
3. On the **Auto** tab tap **Get WARP**. The app tests up to 10 candidates per transport:
   WireGuard with obfuscation (AmneziaWG) and MASQUE.
4. On `Ready` or `Partly ready` tap **Connect**. The servers are in the `WARP` folder, and
   the app picks between them.

If you see `Not ready: no working WARP server on this network`, go on to step 2.

## Step 2. Look for an endpoint yourself

In the same wizard open the **Manual** tab and tap **Make experiment**. It works as a WARP endpoint scanner:

1. Set **Number of nodes**, from 1 to 200, and tap **Create**. A folder `WARP GENERATOR`
   appears with WireGuard, AmneziaWG and MASQUE variants on different Cloudflare addresses.
2. Open the folder and tap the speedometer. The app does not test the variants until you do.
3. Those that show a number work on this network. Keep them and remove the rest.

## Step 3. Set the transport by hand

The **Manual** tab adds one server with your settings.

| What to try | Where |
|---|---|
| Masking for WireGuard | **WireGuard → Add Amnezia obfuscation** |
| Another address and port | **WireGuard → Advanced → Endpoint** |
| MASQUE over TCP | **MASQUE**, HTTP version `HTTP/2 (TCP)` |
| MASQUE with a choice | `Auto (h3 → h2)`: 3 seconds for HTTP/3, then HTTP/2 |

HTTP/3 answers on a few Cloudflare addresses, HTTP/2 on the whole block, so with a custom
**Endpoint IP** choose HTTP/2 first. What masking does to the packets is explained in
[WireGuard obfuscation on Android](case:amneziawg-wireguard-obfuscation-android).

## How to check

Open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace) in the
browser. `warp=on` means that the page came through WARP. If it says `warp=off`, the
browser's traffic takes another exit: look at
[your directions](guide:2-directions-sets-the-exits).

To test one server alone, open its **Diagnostics** tab and tap **Run**. It
[works with the VPN off too](guide:the-diagnostics-tab-sends-a-test-request-through-one-node).

## Limits and common mistakes

**`Registration is blocked on this network`.** The phone could not get keys from
Cloudflare. WARP itself may still work here. Run the wizard on another network, then come
back and test the servers.

**It worked yesterday.** Networks change what they drop. Test the folder again, or repeat
step 2.

**Connected, but pages hang.** Then the address is fine and the packets may be too large.
WARP servers made by the wizard have an MTU of 1280, and some mobile networks need less:
see [MTU on mobile networks](case:mtu-mobile-network).

**Nothing answers at all.** The network may drop both UDP and the Cloudflare addresses. If
you have your own server, send WARP
[through it](case:vless-over-warp-android): the phone then connects only to your server.

**WARP does not let you pick a country.** Cloudflare gives an address for
[your approximate location](https://developers.cloudflare.com/warp-client/known-issues-and-faq/).
For another country you need a server there.

**No guarantee.** WARP is Cloudflare's service with
[its own terms](https://www.cloudflare.com/application/terms/), and on some networks none
of these variants will connect. All fields of the wizard are described in
[the guide](guide:get-warp-adds-a-server-without-a-subscription).
