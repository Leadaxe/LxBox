---
title: WireGuard MTU on Android: connected, but sites do not load
desc: Best WireGuard MTU for a mobile network: measure Path MTU on Android, subtract 60 for WireGuard or 79 for MASQUE and set the number in the config.
card: The tunnel is up and pages hang. Measure the packet limit of your network and set the MTU from it.
route: phone → packet of 1408 + 60 bytes → operator drops it | phone → packet of 1280 + 60 bytes → server
topic: stability
kind: article
order: 340
date: 2026-12-22
related: amneziawg-wireguard-obfuscation-android, warp-not-connecting, site-not-opening-through-vpn-android
---
# What MTU should WireGuard use on Android in a mobile network?

Take the largest packet your network passes and subtract 60 bytes. If the network passes
1340, the WireGuard MTU is 1280. L×Box measures that packet on the phone and shows the
number to set. If you want to try without measuring, start with 1280.

## How to recognise the problem

The tunnel is connected and the ping may even show a number, but pages hang or load
halfway. On Wi-Fi the same server works.

MTU is the largest packet a tunnel sends. WireGuard wraps each one and adds 60 bytes over
IPv4 or 80 over IPv6. Some mobile operators silently drop packets above roughly 1300 bytes.
[The handshake](https://www.wireguard.com/protocol/) consists of small packets and gets
through, while full-size data does not. The sender receives no error. RFC 8899 calls this a
[packet black hole](https://www.rfc-editor.org/rfc/rfc8899).

## Measure the network

You need L×Box [2.26.6](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.6) or later:
earlier versions showed 8 bytes too many. Turn Wi-Fi off, so that the test goes over mobile
data.

1. Open **≡ → Diagnostics → Path MTU**.
2. In **Target** put the address of your server. The default is `8.8.8.8`.
3. Tap **Run**. The app sends pings of different sizes that may not be split. They go past
   the tunnel, so the VPN can be on or off.
4. Read the result, for example `Path MTU 1340` and `Network drops packets above 1340`. The
   numbers to use are under **Recommended tunnel MTU**.

| Tunnel | How it is counted | With Path MTU 1340 |
|---|---|---|
| WireGuard, AmneziaWG | Path MTU − 60 | 1280 |
| WireGuard to an IPv6 address | Path MTU − 80 | 1260 |
| MASQUE | Path MTU − 79 | 1261 |

`Nothing is cut on the way` means that the network passes full-size packets.
`Target does not answer ping` says nothing about the MTU: try another target. The result
screen is described in
[the guide](guide:path-mtu-on-the-direct-node-tells-which-mtu-to-set-on-a-tunnel).

## Set the MTU

1. Open **≡ → Subscriptions & proxy** and tap the server.
2. On the **INI** tab tap **Edit INI**. In the `[Interface]` section write `MTU = 1280` with
   your number, and save. A MASQUE server has no INI tab: change `mtu=` in its link, on the
   tab named after the protocol.
3. Turn the VPN off and on.

A server from a subscription is copied first: long-press it, choose **Duplicate to
servers**, edit the copy and turn it on. Subscription updates do not change the copy.

The key means the same as in
[wg-quick](https://git.zx2c4.com/wireguard-tools/about/src/man/wg-quick.8). Without it
L×Box uses 1408 for WireGuard and 1360 for AmneziaWG. WARP servers from the wizard get 1280.

## How to check

- Open the page that was hanging, on the same mobile network.
- On the server's **Diagnostics** tab tap **Run**, first with the Cloudflare trace by
  address and then by host name. If only the second fails,
  [the cause is DNS](guide:the-diagnostics-tab-sends-a-test-request-through-one-node), not
  the MTU.
- Go back to Wi-Fi and open the page again. A lower MTU works there as well.

## Limits and common mistakes

**The wrong setting.** **VPN Settings → Core → TUN → MTU** is `9000` and belongs to the
interface inside the phone. It does not limit the packets of a WireGuard server. Leave it
as it is; the guide explains [what it does](guide:tun-sets-the-addresses-and-parameters-of-the-virtual-interface).

**AmneziaWG with `S4`.** `S4` extra bytes go into every data packet. Subtract that number
too. More about these fields is in
[AmneziaWG on Android](case:amneziawg-wireguard-obfuscation-android).

**A tunnel inside a tunnel.** If the server goes out through another server, the outer
tunnel takes its own bytes. Start with 1280 for the inner one and go down if pages still
hang.

**Lower than 1280.** IPv6 requires a link of
[at least 1280 bytes](https://www.rfc-editor.org/rfc/rfc8200). With a smaller MTU, IPv6
inside the tunnel may not work.

**No ping number at all.** Then it is not only a matter of size: the server or UDP itself
does not pass. For Cloudflare, go to [WARP does not connect](case:warp-not-connecting).

**One number for every network does not exist.** Another operator or a new SIM card means
another measurement. A smaller MTU costs a little speed, because the same data takes more
packets.
