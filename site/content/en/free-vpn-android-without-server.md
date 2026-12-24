---
title: Free VPN on Android without a server: Cloudflare WARP setup
desc: How to get a working VPN on Android with no server of your own and no payment: a free Cloudflare WARP account created in L×Box, how to check it, its limits.
card: One button registers Cloudflare WARP, tests addresses on your network and keeps the ones that answer.
route: phone → Cloudflare WARP → internet
topic: availability
kind: case
order: 200
date: 2026-12-22
related: wireguard-and-warp-android, vless-over-warp-android, android-one-vpn-three-networks
---
# How do I get a free VPN on Android without my own server?

You have no server, no subscription link and no wish to pay for one. You need the
traffic encrypted on hotel Wi-Fi, or a mobile network handles some sites badly.

Cloudflare runs a free service for this called
[WARP](https://developers.cloudflare.com/warp-client/). L×Box can register a WARP account
from the phone and add it as an ordinary server. The wizard does not ask for an email
address or a card.

## What you get

A tunnel from the phone to Cloudflare's network. Your Wi-Fi owner or mobile operator sees
an encrypted connection to Cloudflare. Sites see a Cloudflare address in place of yours:
the [WARP FAQ](https://developers.cloudflare.com/warp-client/known-issues-and-faq/) says
that this address represents your approximate location.

L×Box connects in two ways. One is AmneziaWG, which is
[WireGuard](https://www.wireguard.com/) with extra padding traffic. The other is MASQUE,
which looks like ordinary HTTPS. The wizard tries both, because a network that cuts one of
them may let the other through.

## Steps in L×Box

1. Install L×Box from [Google Play](https://play.google.com/store/apps/details?id=com.leadaxe.lxbox),
   [F-Droid](https://f-droid.org/packages/com.leadaxe.lxbox/) or the
   [releases page on GitHub](https://github.com/Leadaxe/LxBox/releases/latest). It needs
   Android 7.0 or later and no root.
2. Turn off any other VPN. The wizard tests servers over your real network and stops with a
   message if a tunnel is up.
3. On the empty home screen tap **Get free WARP servers**. If you already have servers, open
   **≡ → Subscriptions & proxy**, then **⋮ → Get WARP**, and tap **Get WARP** on the
   **Auto** tab.
4. Wait for the four steps to finish: two registrations, **Testing candidates** and
   **Adding servers**. The app tries up to 10 addresses for each of the two ways and keeps
   one that works for each.
5. Tap **Connect**. If the result is **Partly ready**, only one of the two ways works on this
   network. Tap **OK**, then **Start** on the home screen.

The servers land in a new folder called `WARP`, with automatic selection between them. The
private key is generated on the phone and never leaves it.

## How to check

- Open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace) in the
  browser. The line `warp=on` means the page was requested through WARP. The `ip` line shows
  the address that sites see.
- In **Statistics**, tap a connection. The server named there should be one of the two from
  the `WARP` folder.

One thing can confuse this check. A fresh install has the **Ru internet segment** rule on,
which sends Russian sites and apps directly. If you need them in the tunnel too, switch the
rule off in **Routing → Rules**.

## If no WARP server answers

**"Not ready: no working WARP server on this network".** Try again on another network first:
Wi-Fi in place of mobile data, or the other way round. Then open the **Manual** tab and tap
**Make experiment**. It creates a `WARP GENERATOR` folder with variants across Cloudflare's
address ranges. The variants are not tested on creation: open the folder and tap the
speedometer icon. Those that answer work on your network.

**"Not ready: couldn't register with Cloudflare".** The window names the step that failed
and the address. Registration and the tunnel use different addresses, so WARP itself may
still work here. Register on another network and come back.

**QUIC does not get through.** MASQUE runs over UDP by default. On the **Manual** tab the
HTTP version can be set to HTTP/2, which runs over TCP.

## Limits

- You cannot pick a country. Cloudflare's
  [description of WARP modes](https://developers.cloudflare.com/warp-client/warp-modes/)
  says WARP does not let you appear to be in a different country and does not provide
  anonymity.
- Streaming services and games that check location may refuse a Cloudflare address. The FAQ
  lists this as a known issue.
- Cloudflare sees your phone's address and the addresses you connect to. You move trust from
  your operator to Cloudflare, and by using WARP you accept
  [its terms](https://www.cloudflare.com/application/terms/).
- Your home or office network is not reachable through WARP. That takes a tunnel of its own,
  which can run [next to WARP](case:wireguard-and-warp-android).

## Where to go from here

If you get a server later, WARP does not have to go. It can stand in front of that server or
behind it: see [VLESS through WARP, both ways](case:vless-over-warp-android). The guide covers
[the Get WARP wizard](guide:get-warp-adds-a-server-without-a-subscription),
[setting up from scratch](guide:setting-up-from-scratch) and
[common problems](guide:common-problems-symptom-cause-action).
