---
title: Direct on home Wi-Fi, VPN on public Wi-Fi on Android
desc: A Wi-Fi rule in L×Box sends traffic direct at home and through your server on any other network. Which permissions Android needs and how to check.
card: One rule by Wi-Fi name: direct at home, through the server on any other network.
route: phone on home Wi-Fi → direct → site | phone on any other network → your server → site
topic: flexibility
kind: case
order: 110
date: 2026-12-22
related: banking-app-direct-rest-vpn-android, vpn-drops-traffic-leak-android, android-one-vpn-three-networks
---
# How do I use a VPN only on public Wi-Fi and not at home?

At home you trust the network and want full speed and access to the printer. In a café, a
hotel or an airport the traffic should go through your server. Switching the VPN by hand
works until the first time you forget. In L×Box this is one rule: the VPN stays on all the
time, and the route depends on the network the phone is connected to.

## What you get

| Where the phone is | Where the traffic goes |
|---|---|
| your home Wi-Fi | direct, with your home address |
| any other Wi-Fi | through your server |
| mobile network | through your server |

The unknown network gets the protected route. You list the networks you trust, and a new
café needs no action from you.

## Preparation: permissions

Android treats the name of a Wi-Fi network as location data, so an app needs permission to
read it. Open **App Settings → Diagnostics → System setup** and check two rows:

- **Location (background)**: allow it all the time, with precise location. The rule has to
  work while the app window is closed.
- **Nearby Wi-Fi devices**: needed on Android 13 and later.

Location itself must be switched on in the phone. The guide lists
[what each permission does](guide:diagnostics-shows-android-permissions-and-turns-on-debugging),
and Android explains its side in
[Wi-Fi permissions](https://developer.android.com/develop/connectivity/wifi/wifi-permissions).

## Steps

1. Connect to your home Wi-Fi.
2. Open **Routing → Rules** and set **Default traffic (no rule matched)** to `VPN ①`. This is
   the route for every network you do not list. Ready-made
   [presets](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules) keep their own exits:
   if one of them is set to `direct`, its sites go direct in a café too.
3. Tap **Add rule**. Set **Action** to `direct`.
4. Tap **+ Condition → Wi-Fi**, then **Add current**. L×Box fills in the network name (SSID)
   and the address of the access point (BSSID).
5. Save. If a permission is missing, the editor says which one.
6. The new rule lands at the end of the list. Decide what should still go through the server
   at home, leave those rules above it, and
   [drag it above the rest](guide:3-rules-sets-exceptions-and-the-default-exit).
7. Restart the VPN.

You are not at home right now? **Pick saved** offers networks the app has recorded, and
**Manual** lets you type the name.

## Name or access point address?

SSID is the name people see. BSSID is the address of one access point. When a rule has both,
[both must match](guide:a-rule-fires-when-all-its-conditions-match).

- One router at home: keep both. A stranger's network with the same name does not match,
  because its access point has another address.
- A mesh system, several access points, or separate 2.4 and 5 GHz radios: each has its own
  BSSID. Add them all, or delete the BSSID lines and keep the name alone.

A name alone is weaker protection: anyone can give a network the same name as yours, and the
phone will go direct there. The fields are described in the sing-box documentation as
[`wifi_ssid` and `wifi_bssid`](https://sing-box.sagernet.org/configuration/route/rule/).

## Without permissions: by network type

If you do not want to give access to location, use the condition **Network type**. It tells
Wi-Fi, cellular and Ethernet apart and needs no permission. It cannot tell home Wi-Fi from
café Wi-Fi, so it suits another task: for example, direct on the mobile network and through
the server on all Wi-Fi. The **Metered network** switch is in the same condition.

## How to check

1. At home open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace). The
   `ip` line shows your home address.
2. Turn Wi-Fi off and reload the page on the mobile network. The line shows the server's
   address.
3. Open **Statistics → Conns**. Each connection shows the
   [rule and the exit](guide:statistics-shows-which-servers-a-connection-went-through).

If the page shows the old address, open it in a new tab: a connection opened before the
switch can stay on its old route.

## Limits and common mistakes

**The rule never fires.** The usual cause is a permission: without it Android gives
`<unknown ssid>` instead of the name. Check that location is on and allowed all the time.

**DNS has its own settings.** The rule changes the route of connections. Which server resolves
the names is set on the [DNS tab](guide:4-dns-decides-which-server-resolves-each-name).

**The VPN icon stays on at home.** This is expected: L×Box keeps running and sends the traffic
direct. If you want the VPN to turn off completely, an automation app such as Tasker can do it
through the
[commands of L×Box](https://github.com/Leadaxe/LxBox/blob/main/docs/ADVANCED_USER_GUIDE.md#automation-the-vpn-turns-on-by-events).
L×Box accepts them after you turn on **App Settings → Automation → Accept automation commands**.

**More than one thing changes at home.** If the home setup differs in servers and rules and not
only in the exit, keep two sets of settings in
[Workspaces](guide:workspaces--named-sets-of-settings).

See also: [chosen apps direct on any network](case:banking-app-direct-rest-vpn-android) and
[what happens when the VPN drops](case:vpn-drops-traffic-leak-android), which matters most on
someone else's Wi-Fi.
