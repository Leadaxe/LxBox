---
title: Printer or NAS not reachable with VPN on? Fix it on Android
desc: Can't reach your printer, NAS or smart home with the VPN on? Send local addresses direct in L×Box: the Private IPs preset, an address range or one app.
card: The printer, the NAS and the router answer again while the rest of the traffic stays in the VPN.
route: 192.168.x.x → direct → your home network | everything else → your server → internet
topic: flexibility
kind: case
order: 1040
date: 2026-12-23
related: home-nas-tailscale-and-vpn-android, android-auto-chromecast-with-vpn, split-tunneling-android
---
# Why can't I access my printer or NAS when the VPN is on?

With a VPN on, a request to `192.168.1.50` can go to the VPN server, and the server has no such
printer. Tell L×Box to send local addresses direct. The quickest way is the **Private IPs** preset:
your printer, NAS and router answer again, and the rest stays in the VPN.

## First, make sure it is the VPN

1. Connect the phone to the same Wi-Fi network as the device.
2. Turn the VPN off and open the device by its IP address, for example `http://192.168.1.50`.
3. If it does not open, the cause is elsewhere. If it opens, turn the VPN on and read on.

The router's page lists the addresses of connected devices. Home networks use
[three ranges set aside for private use](https://www.rfc-editor.org/info/rfc1918/): `10.0.0.0/8`,
`172.16.0.0/12` and `192.168.0.0/16`.

## The usual fix: Private IPs

1. Open **Routing → Presets** and find
   [**Private IPs**](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules).
2. Tap **Add to Rules**.
3. In **Rules**, check that the preset is on and its exit is `direct`.
4. Restart the VPN.

The preset covers all private addresses, so you do not type any ranges. The traffic enters L×Box and
leaves straight into your network, and you can see it in Statistics.

## Two other ways

| Way | When it fits | What you lose |
|---|---|---|
| Private IPs preset | most homes | nothing |
| Address range outside the tunnel | large copies to a NAS, media streaming | rules and Statistics do not see it |
| One app outside the tunnel | a printing or camera app that searches for devices | all of the app's traffic leaves the VPN |

**Address range.** Open **VPN Settings → Core →**
[**TUN**](guide:tun-sets-the-addresses-and-parameters-of-the-virtual-interface) and find the field
with ranges that skip the tunnel. `192.168.0.0/16` is among the suggestions. The core does not touch
this traffic, so big transfers do not load it.

**One app.** Open **Routing → Tunnel apps**, choose
[**Deny-list**](guide:1-tunnel-apps-decides-which-apps-enter-lbox) and add the app. System apps show
up after **⋮ → Show system apps**.

The last two apply after a full VPN restart.

## Open the NAS by name

A name like `nas.home` can lead to an address without a DNS server at home:

1. Open **Routing → Rules → Add rule**, choose `direct` and enter `nas.home` in **Domains**.
2. On the **DNS** tab of the rule, set **Answer** to
   [**Fixed IP**](guide:dns--resolve-decides-how-a-rules-domains-resolve) and enter `192.168.1.10`.
3. Save and restart the VPN.

Give the device a permanent address in the router, or the name will point to the wrong place one day.

## How to check

1. With the VPN on, open the router or NAS page in a browser by IP address.
2. Open **Statistics → Conns**. With the preset, the connection shows
   [the Private IPs rule](guide:statistics-shows-which-servers-a-connection-went-through).
3. Open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace). The `ip` line should
   still show the server's address.

## Limits and common mistakes

**The page opens by address, but the app finds nothing.** Many apps search for devices with
[multicast DNS](https://www.rfc-editor.org/info/rfc6762/), which sends a question to the whole local
network. We have not tested this search through the tunnel. Type the address into the app by hand, or
put the app in the Deny-list.

**A recent Android asks for permission.** Starting with Android 17, apps built for it need
[a separate permission for the local network](https://developer.android.com/privacy-and-security/local-network-permission).
Without it the app cannot reach the device, VPN or no VPN.

**The app in the Deny-list has no network.** Android's **Block connections without VPN** cuts off apps
outside the tunnel. Use the preset instead of the Deny-list.

**You are away from home.** Direct leads to the network you are in now. To reach the NAS from outside
you need a tunnel home, for example
[Tailscale next to your VPN](case:home-nas-tailscale-and-vpn-android). In that case do not add the home
range to the field in TUN.

**A TV or a car.** Casting and Android Auto have their own quirks, covered in
[Android Auto and Chromecast with a VPN](case:android-auto-chromecast-with-vpn).

**Public Wi-Fi.** The preset works in any network, including a café. Traffic to private addresses goes
outside the VPN there too.
