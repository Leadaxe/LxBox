---
title: Android VPN: one server on Wi-Fi, another on mobile data
desc: One server for Wi-Fi and another for the mobile network in one Android VPN app: a network rule in L×Box, no location permission, how to check the switch.
card: The phone leaves Wi-Fi, and new connections go through the server you chose for the mobile network.
route: phone on Wi-Fi → server A → site | phone on mobile data → server B → site
topic: flexibility
kind: case
order: 1100
date: 2026-12-23
related: vpn-off-home-wifi-on-public-wifi-android, auto-switch-vpn-servers, automate-vpn-tasker-wifi
---
# How do I use different VPN servers for Wi-Fi and mobile data on Android?

Add one routing rule in L×Box: if the network is mobile, send traffic through server B.
Everything else keeps going through server A. The VPN stays connected, and the route changes
when the phone changes networks. The rule needs no location permission, because it looks at the
type of the network and not at its name.

## Rule or auto group?

A server that answers on home Wi-Fi may be silent on the operator's network. There are two ways
to deal with it, and they solve different problems.

| What you need | What to set up |
|---|---|
| Server B on mobile data, always | a rule by **Network type**, described below |
| Whichever server answers, on any network | an [auto group](case:auto-switch-vpn-servers) |
| A certain server in one certain Wi-Fi | a rule by Wi-Fi name, described below |
| No VPN server at home, a server everywhere else | [direct on home Wi-Fi](case:vpn-off-home-wifi-on-public-wifi-android) |

An auto group tests its servers again when the network changes. Its choice depends on the test
and on the mode of the group. A rule does not test anything: mobile data means server B.

## Server A for everything

1. Open **≡ → Subscriptions & proxy** and add both servers.
2. On the home screen choose `VPN ①` and tap server A.
3. In **Routing → Rules** check the last row, **Default traffic (no rule matched)**. It should
   say `VPN ①`.

## Server B for the mobile network

1. In **Routing → Rules** tap **Add rule**.
2. Tap **+ Condition → Network type** and choose the cellular network.
3. Open the **Action** list, expand **Servers** and choose server B.
4. Save the rule and restart the VPN.

The new rule stands at the end of the list, right above **Default traffic**. Rules are
[read from top to bottom](guide:3-rules-sets-exceptions-and-the-default-exit), and the first match
wins. An app or a site with its own rule above keeps its own exit on both networks. If mobile
data must win over those rules too, drag the new rule higher.

## If server B comes from a subscription

The **Action** list does not offer subscription servers: their names can change when the
subscription updates. Make a [direction](guide:2-directions-sets-the-exits) and point the rule to it.

1. In **Routing → Directions** tap **Add direction** and set the tag to `mobile`.
2. In **Node filter (regex)** type a part of the server names, for example `Germany`. The editor
   shows how many servers match.
3. Turn on **Include auto (urltest)** if L×Box should choose among them. Otherwise pick a server of
   `mobile` by hand on the home screen.
4. Choose `mobile` as the **Action** of the rule.

A direction has one more use: you change the mobile server on the home screen and do not open the
rule.

## A server for one Wi-Fi network

For a certain network use **+ Condition → Wi-Fi → Add current**. This condition reads the network
name, so Android asks for location and, from Android 13, for nearby devices. The switches are in
**App Settings → Diagnostics → System setup**, and the reason is in Android's page on
[Wi-Fi permissions](https://developer.android.com/develop/connectivity/wifi/wifi-permissions).

Put both conditions into separate rules. Inside one rule
[all conditions must match](guide:a-rule-fires-when-all-its-conditions-match), so a rule with a
cellular network and a Wi-Fi name together never fires.

The **Network type** condition also has **Metered network**. It matches networks that Android marks
as [metered](https://developer.android.com/reference/android/net/NetworkCapabilities#NET_CAPABILITY_NOT_METERED).

## How to check

1. On Wi-Fi open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace). The `ip`
   line shows the address of server A.
2. Turn Wi-Fi off, wait a few seconds and reload the page. The line shows server B.
3. Open **Statistics → Conns**. Each connection names
   [the rule and the server](guide:statistics-shows-which-servers-a-connection-went-through).

## Limits and common mistakes

**Calls and downloads break at the switch.** When the phone moves between Wi-Fi and mobile data,
L×Box closes the old connections, and apps open new ones by the new rule. Between two Wi-Fi networks
it does not do this, so an open connection can keep its old route until it closes.

**Sites do not open on mobile data, and the server is alive.** Look at **Routing → DNS**. A DNS
server whose **Outbound (detour)** is `vpn-1` still goes through server A. The default group,
Shield DNS, goes direct and
[does not depend on the tunnel](guide:group-and-shield-dns-combine-several-servers-under-one-tag).

**Server B is down.** The rule does not look for a replacement. Choose an auto group instead of a
single server as the **Action**, and put a spare into it.

**Wi-Fi from another phone.** A hotspot is Wi-Fi for this phone, although the traffic leaves over a
mobile network. The cellular rule does not fire there. **Metered network** can help if Android marks
the hotspot as metered.

**You wanted another set of settings, not another server.**
[Workspaces](case:vpn-profiles-home-work-android) hold whole sets, and you switch them by hand.

The fields behind these conditions are `network_type`, `network_is_expensive` and `wifi_ssid` in the
[sing-box documentation](https://sing-box.sagernet.org/configuration/route/rule/).
