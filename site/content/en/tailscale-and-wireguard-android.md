---
title: Tailscale and WireGuard at the same time on Android
desc: How to run a WireGuard tunnel to work and a Tailscale network together on Android in one VPN slot: AllowedIPs, one switch in L×Box, checks and mistakes.
card: The office over WireGuard, your own machines over Tailscale, everything else on its usual route.
route: phone → WireGuard → office | phone → tailnet | phone → internet
topic: combos
kind: case
order: 20
date: 2026-12-22
related: two-tailscale-networks-android, wireguard-and-warp-android, android-one-vpn-three-networks
---
# Can I use Tailscale and WireGuard at the same time on Android?

The office gave you a WireGuard config. Your home server is in Tailscale. On the
phone you can turn on one or the other: opening the WireGuard app drops Tailscale, and
the other way round. You want the office network, the home server and ordinary
internet at the same moment.

## Why two apps cannot do it

Android has [one active VPN service per user or profile](https://developer.android.com/develop/connectivity/vpn).
The Tailscale documentation on
[other VPNs](https://tailscale.com/docs/reference/faq/other-vpns) names the same limit for iOS
and Android. The protocols themselves do not conflict: Tailscale is built on
[WireGuard](https://www.wireguard.com/), and two tunnels can live side by side when
one program manages both.

L×Box is that program. Its core holds the WireGuard peer and the Tailscale node, and
each takes only its own addresses.

```
phone → L×Box core
 ├ WireGuard → 192.168.50.0/24
 ├ Tailscale → your machines
 └ default exit → internet
```

## Steps in L×Box

**Add the tailnet.**

1. Create an [auth key](https://tailscale.com/docs/features/access-control/auth-keys) in the Tailscale
   admin console.
2. In L×Box open **≡ → Subscriptions & proxy**, tap **⋮ → Add server…**, open the
   **Tailscale** tab, paste the key into **Auth key** and tap **Add**.

**Add the WireGuard tunnel.**

3. Copy the text of the `.conf` file and tap **⋮ → Paste from clipboard** on the
   **Servers** screen. A `wireguard://` link works the same way, and a QR code goes
   through **⋮ → Scan QR code**.
4. Tap the new server and open the **WireGuard** tab. Find `AllowedIPs`. If it says
   `0.0.0.0/0`, the tunnel asks for all traffic. Replace it with the networks you need,
   for example `192.168.50.0/24, 10.8.0.0/24`, and save.
5. On the **Node** tab turn on **Only its own networks**. From now on L×Box sends to
   this tunnel only the addresses listed in `AllowedIPs`.

**Keep the tunnel out of the general exit.**

6. Open **Routing → Directions**, tap `VPN ①`, type the name of the WireGuard server
   into **Node filter (regex)** and turn on the `!` toggle to the left of the field.
   The [direction](guide:2-directions-sets-the-exits) now holds every server except
   this one.
7. Look at the last row of **Routing → Rules**, **Default traffic (no rule matched)**.
   It decides where everything else goes. If WireGuard and Tailscale are the only
   entries you have, set it to `direct`: a tunnel to the office has no way to the
   internet for the rest of the phone.
8. In the same list check that **Tunnel routes** and **Tailscale networks** are on. A
   fresh install has both.
9. Tap **Start** on the home screen.

## How to check

- Home screen, list of directions, **NETWORKS**: the Tailscale node is `running`.
- Open an office address, for example `192.168.50.10`. Then open a machine of the
  tailnet by name. Then any website.
- In **Statistics** tap each of the three connections. The first shows the WireGuard
  server, the second the Tailscale node, the third your general exit. The **All rules**
  card on the **Stats** tab lists **Tunnel routes** and **Tailscale networks** among the
  rules that matched.
- `no route` in place of a ping next to the WireGuard server is normal. The ping is a
  request to the internet, and a tunnel with only office networks cannot carry it.

## Limits and common mistakes

**The warning "This tunnel announces the default route, so it takes all traffic."**
appears under **Only its own networks** when `AllowedIPs` still contains
`0.0.0.0/0`. Go back to step 4.

**Office names do not open.** For WireGuard the ready-made rule sends addresses, not
names. Open machines by IP, or add the office DNS server in **Routing → DNS** and
[assign it to the office domain](guide:dns-rules-assign-a-dns-server-to-a-domain).
Tailscale names work without this.

**The same subnet on both sides.** If a Tailscale
[subnet router](https://tailscale.com/docs/features/subnet-routers) announces a range that is also in
`AllowedIPs`, WireGuard gets it, because **Tunnel routes** stands above **Tailscale
networks** in the list. [Rules are read from top to bottom](guide:3-rules-sets-exceptions-and-the-default-exit);
drag them to change the order.

**The same keys on two devices.** A WireGuard server knows a client by its key. If the
laptop already uses this config, ask for a separate one for the phone.

**Connections from the office to the phone** are rejected by the **Tunnel ingress**
rule. The switches that let them in are in the settings of the WireGuard server.

Where to read more: [ready-made rules](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules),
[adding a single server](guide:standalone-server--one-entry-added-by-hand),
[the Tailscale node](guide:a-tailscale-node-adds-the-phone-to-your-tailscale-network).
If you have two tailnets, see
[Two Tailscale networks at once](case:two-tailscale-networks-android).
