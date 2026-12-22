---
title: WireGuard and Cloudflare WARP together on Android
desc: How to keep a home WireGuard tunnel and Cloudflare WARP connected at the same time on Android: free WARP keys, AllowedIPs and one switch in L×Box.
card: The home network over your own WireGuard server, the rest of the internet over free WARP.
route: phone → WireGuard → home | phone → WARP → internet
topic: combos
kind: case
order: 30
date: 2026-12-22
related: vless-over-warp-android, tailscale-and-wireguard-android, android-one-vpn-three-networks
---
# How do I run WireGuard and Cloudflare WARP at the same time on Android?

At home you have a WireGuard server on the router: cameras, a NAS, a printer. For
everything else you use WARP. Both are VPN apps, so on the phone you keep choosing. You
want cameras through your own tunnel and the browser through Cloudflare, without
touching a switch.

## Why two apps cannot do it

Android has [one active VPN service per user or profile](https://developer.android.com/develop/connectivity/vpn):
the app started last takes it. L×Box holds both tunnels in one core. Home addresses go
to your server, the rest goes to
[Cloudflare WARP](https://developers.cloudflare.com/warp-client/).

```
phone → L×Box core
 ├ WireGuard → 192.168.1.0/24
 └ WARP → Cloudflare → internet
```

## Steps in L×Box

**Get WARP.** Do this first, with the VPN off: the wizard tests servers.

1. Open **≡ → Subscriptions & proxy** and tap **⋮ → Get WARP**.
2. On the **Auto** tab tap **Get WARP**. The phone creates the keys, registers a free
   WARP account and tests up to 10 addresses per transport. By using WARP you agree to
   the [Cloudflare terms](https://www.cloudflare.com/application/terms/).
3. A folder named `WARP` appears. It holds one server over AmneziaWG (WireGuard with
   obfuscation) and one over MASQUE (a tunnel over QUIC), and picks between them by
   itself.

**Add your WireGuard server.**

4. Copy the text of the `.conf` file and tap **⋮ → Paste from clipboard**.
5. Tap the server and open the **WireGuard** tab. In `AllowedIPs` leave only the home
   networks, for example `192.168.1.0/24, 10.0.0.0/24`. The value `0.0.0.0/0` would
   take all traffic away from WARP. Save.
6. On the **Node** tab turn on **Only its own networks**.

**Point the rest at WARP.**

7. Open **Routing → Directions**, tap `VPN ①` and type `^WARP$` into **Node filter
   (regex)**. The line under the field shows how many entries matched. Tap **Save**.
   A [direction](guide:2-directions-sets-the-exits) is a named exit, and this one now
   holds only WARP.
8. In **Routing → Rules** check that **Tunnel routes** is on and that the last row,
   **Default traffic (no rule matched)**, says `VPN ①`. Both are set that way on a fresh
   install.
9. Tap **Start** on the home screen.

## A variation: WARP for a few apps only

If you want WARP for a browser and nothing else, make a separate direction, for example
`cloudflare` with the filter `^WARP$`, and a rule: **Routing → Rules → Add rule**, the
direction in **Action**, then **+ Condition → Apps**. The step-by-step version is in
[one VPN for three networks](case:android-one-vpn-three-networks), and the guide
describes [how conditions combine](guide:a-rule-fires-when-all-its-conditions-match).

## How to check

- Open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace) in the
  browser. The line `warp=on` means that the page was loaded through WARP.
- Open a home device by its address, for example `192.168.1.10`, on mobile data and not
  on the home Wi-Fi.
- In **Statistics** tap both connections: one shows the `WARP` folder with the server it
  chose, the other your WireGuard server.

## Limits and common mistakes

**WARP does not connect.** On some networks the standard address does not answer. The
**Manual** tab of the wizard takes your own address and port, and **Make experiment**
builds a folder of variants to test. The guide covers both in
[Get WARP](guide:get-warp-adds-a-server-without-a-subscription).

**`no route` next to the home server** is normal. The ping is a request to the internet,
and a tunnel limited to home networks has no route there.

**Someone else's Wi-Fi uses the same range.** If a café network is also
`192.168.1.0/24`, those addresses go into your tunnel. A less common range at home
removes the overlap.

**Some traffic goes direct.** A fresh install also has the rules **Ru internet segment**
and **BitTorrent**, which send their traffic past WARP. Turn them off in
[Rules](guide:3-rules-sets-exceptions-and-the-default-exit) if you do not need them.

**Separate keys.** The WARP keys and the keys of your server are unrelated. For your own
server create a separate peer for the phone, as the
[WireGuard quick start](https://www.wireguard.com/quickstart/) shows.

**One after the other is another task.** Here each connection takes one tunnel. To pass
through a server first and leave through WARP after it, see
[VLESS through WARP](case:vless-over-warp-android); the technique is the same for a
WireGuard server. The setting behind it is
[Detour](guide:detour-sends-a-server-to-the-internet-through-another-server).
