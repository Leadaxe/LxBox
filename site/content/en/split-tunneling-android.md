---
title: Split tunneling on Android: by app, domain and IP address
desc: How to choose what goes through the VPN on Android: app lists, rules by domain and IP address, the order of rules, and how to check the route.
card: Two levels of split tunneling: a list of apps, then rules by domain and address.
route: chosen apps and sites → your server → internet | everything else → direct → internet
topic: flexibility
kind: case
order: 610
date: 2026-12-22
related: banking-app-direct-rest-vpn-android, site-not-opening-through-vpn-android, vpn-off-home-wifi-on-public-wifi-android
---
# How do I set up split tunneling on Android?

Split tunneling sends one part of the traffic through the VPN and the rest through your
ordinary connection. In L×Box there are two levels. **Tunnel apps** decides which apps enter
the VPN. **Rules** decide where each connection goes: by app, domain, IP address, port or
network.

## Which level you need

| Task | Tool |
|---|---|
| Only two or three apps use the VPN | Tunnel apps, **Allow-list** |
| One app must not touch the VPN | Tunnel apps, **Deny-list** |
| A site goes direct, the rest through the server | a rule by domain |
| An office subnet goes through the office server | a rule by IP address |
| Two apps go through two different servers | two rules by app |

Android gives every VPN app the first level. Its lists are
[either allowed or disallowed apps, not both](https://developer.android.com/develop/connectivity/vpn).
Rules work inside L×Box, so there can be many of them.

## By app: Tunnel apps

1. Open **Routing → Tunnel apps**. The mode is **Off** by default: all apps use the VPN.
2. Choose **Allow-list** or **Deny-list**.
3. Tap **Add app** and tick the apps. **⋮ → Show system apps** adds system ones to the list.
4. Restart the VPN. Android accepts the list only when the tunnel starts.

An app outside the VPN does not appear in Statistics, and rules do not see it. Some apps share
one Android user ID. L×Box marks them `routed together`, because Android cannot separate them.
More on this is in
[the guide's section on Tunnel apps](guide:1-tunnel-apps-decides-which-apps-enter-lbox).

## By domain: a rule

This example sends one site direct and leaves the rest on the server.

1. Open **Routing → Rules → Add rule**.
2. Set **Action** to `direct`.
3. Tap **+ Condition → Destination / Rule sets**. Enter `example.com` in **Domain suffixes**.
   A suffix covers the domain and all its subdomains, so do not add `*.`.
4. Save. The rule lands at the end of the list. Drag it above broader rules.
5. Check that **Default traffic (no rule matched)** is set to `VPN ①`.
6. Restart the VPN.

For the opposite scheme, set the default traffic to `direct` and give the rule the action
`VPN ①`. Then only the listed sites use the server. For long lists there are
[ready-made presets](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules) and
[rule sets in the `.srs` format](https://sing-box.sagernet.org/configuration/rule-set/), which
you add by link.

## By IP address: a rule

The steps are the same, but fill in **IP addresses / CIDR**, for example `10.20.0.0/16`. For
the router, a printer and a NAS on your own network, use the **Private IPs** preset with the
direct exit. Without it, requests to local addresses may go to the server, which knows nothing
about your home.

## How rules are read

- L×Box reads the list from top to bottom, and
  [the first match wins](guide:3-rules-sets-exceptions-and-the-default-exit).
- Values inside one condition mean "any of". Two different conditions in one rule mean
  ["both together"](guide:a-rule-fires-when-all-its-conditions-match).
- An app and a domain in one rule match only that app on that domain. For "this app or this
  site", make two rules or a **Rule group**.

The sing-box documentation has
[the full list of conditions](https://sing-box.sagernet.org/configuration/route/rule/).

## How to check

1. Open **Statistics → Conns** and find the app or the site. Each connection shows the rule
   that matched and [the servers it went through](guide:statistics-shows-which-servers-a-connection-went-through).
2. Open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace) in a browser.
   The `ip` line shows the address other sites see.
3. Run **≡ → Diagnostics → URL Check** for the site. In the **App** field choose the app you
   want to test for. The result names the rule and the exit.
4. Look at **Never matched** in **Statistics → Stats → All rules**. A rule listed there is not
   needed or stands below a broader one.

## Limits and common mistakes

**A domain rule does not match.** The app may connect to a bare IP address, or the site may
hide its name with ECH. In the first case use a rule by app or IP address. In the second, turn
on the **Block HTTPS/SVCB records** preset. The steps are in
[one site does not open through a VPN](case:site-not-opening-through-vpn-android).

**An app from the Deny-list lost its connection.** Android's **Block connections without VPN**
cuts off apps that are outside the tunnel. Take the app off the list and
[write a rule with `direct`](case:banking-app-direct-rest-vpn-android).

**The Allow-list is on, but the address did not change.** Look at the default traffic. If it
is `direct`, the chosen apps enter L×Box and leave with your ordinary address.

**Android TV.** The app is the same there. You can
[prepare the setup on a phone](case:vpn-android-tv-setup-from-phone) and move it to the TV.

**The route should depend on the Wi-Fi network.** That is a separate condition, described in
[direct at home, VPN on public Wi-Fi](case:vpn-off-home-wifi-on-public-wifi-android).
