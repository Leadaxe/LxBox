---
title: VPN on the home router: how to cover the phone when away
desc: The router's VPN covers the phone only at home. Set up L×Box for other networks, avoid a double tunnel on home Wi-Fi and keep access to the home network.
card: At home the router does the work. Outside, the phone goes through its own server and still reaches the home network.
route: phone at home → router with VPN → internet | phone outside → L×Box → your server → internet
topic: setup
kind: case
order: 1120
date: 2026-12-23
related: vpn-off-home-wifi-on-public-wifi-android, home-nas-tailscale-and-vpn-android, tailscale-exit-node-android
---
# My router runs the VPN. What do I do with the phone outside the house?

The router's VPN covers the devices connected to the router. Once the phone is on mobile data, it
does not pass through the router, so it needs a VPN of its own. Put L×Box on it, add a server and one
rule: on home Wi-Fi the traffic goes `direct`, that is, to the router. The app stays on all the time,
and there is no second tunnel inside the first one at home.

## What you get

| Where the phone is | What L×Box does | Address that sites see |
|---|---|---|
| home Wi-Fi | sends traffic to the router as is | the VPN of the router |
| mobile data | sends traffic through your server | your server |
| any other Wi-Fi | sends traffic through your server | your server |

`direct` in L×Box means “without a server of this app”. At home the packets still reach the router, and
the router handles them by its own settings, like the packets of a TV or a laptop.

## Which server to give the phone

- **The same one as on the router.** Get a separate key or config for the phone. With WireGuard this
  is required: the server keeps
  [one current address per key](https://www.wireguard.com/#built-in-roaming), so the phone and the
  router would take the connection from each other.
- **The home itself.** If a computer at home is always on, it can become a
  [Tailscale exit node](case:tailscale-exit-node-android), and the phone goes to the internet
  through your home.
- **Nothing yet.** You can start with
  [free servers](case:free-vpn-android-without-server).

## Set up the phone

1. Open **≡ → Subscriptions & proxy** and add the server: **⋮ → Paste from clipboard** for a link,
   **⋮ → Import from file…** for a `.conf`.
2. On the home screen choose `VPN ①`, tap the server and then **Start**.
3. In **Routing → Rules** the last row, **Default traffic (no rule matched)**, should say `VPN ①`.

The phone is now covered outside. At home, until you add the rule below, the traffic goes through a
tunnel inside the router's tunnel.

## Remove the double tunnel at home

1. Connect to your home Wi-Fi.
2. In **Routing → Rules** tap **Add rule** and set **Action** to `direct`.
3. Tap **+ Condition → Wi-Fi → Add current** and save.
4. Drag the rule up. Everything above it keeps
   [its own exit](guide:3-rules-sets-exceptions-and-the-default-exit) at home as well.
5. Restart the VPN.

To read the name of a Wi-Fi network, the app needs two Android permissions. They and the case of
several access points are described in
[direct at home, VPN on public Wi-Fi](case:vpn-off-home-wifi-on-public-wifi-android).

## Reach the home network from outside

The VPN server on the internet does not lead to your NAS or printer. For that, add a **Tailscale**
server to the same app, next to the first one. The steps are in
[Tailscale for a home NAS plus your own VPN](case:home-nas-tailscale-and-vpn-android). For devices
that cannot run Tailscale you need a
[subnet router](https://tailscale.com/docs/features/subnet-routers) at home. The router can take this
role if Tailscale runs on it.

The order of rules matters here. Keep the preset **Tailscale networks** above the home rule. Then the
devices of your tailnet open by the same addresses at home and outside.

## How to check

1. At home open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace). The `ip` line
   shows the VPN address of the router, the same as on a laptop at home.
2. Turn Wi-Fi off, wait a few seconds and reload the page. The line shows the phone's server.
3. At home open **Statistics → Conns**. The connections show
   [the home rule and `direct`](guide:statistics-shows-which-servers-a-connection-went-through).

## Limits and common mistakes

**At home the page shows the phone's server.** The home rule did not fire. Check the permissions and
the place of the rule in the list.

**At home the page shows the address of your provider.** L×Box handed the traffic to the router, and
the router sent it without a VPN. Look at the router: L×Box does not see whether its tunnel is up. If
the router has a list of devices for the VPN, the phone may be missing from it.

**The guest network.** It has another name, and on some routers other VPN settings. For L×Box it is
one more foreign network, so traffic goes through the server until you add this name to the rule.

**The VPN icon stays on at home.** The app is running and applies its rules. If another program needs
the VPN slot at home, [Tasker or MacroDroid](case:automate-vpn-tasker-wifi) can turn L×Box off by the
Wi-Fi name.

**Traffic must not leave without a VPN outside.** Android has
[Always-on VPN](https://developer.android.com/develop/connectivity/vpn#always-on) and a switch that
blocks connections without it. See
[what happens when the VPN drops](case:vpn-drops-traffic-leak-android).
