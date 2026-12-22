---
title: Per-app VPN on Android: banking app direct, the rest via VPN
desc: Per-app split tunnel in L×Box on Android: send a bank app outside the VPN with a Deny-list or a direct rule, and check which way each app goes.
card: Chosen apps use the ordinary network, and the rest of the phone goes through your server.
route: bank app → ordinary network → bank | other apps → L×Box → your server → site
topic: flexibility
kind: case
order: 100
date: 2026-12-22
related: vpn-off-home-wifi-on-public-wifi-android, site-not-opening-through-vpn-android, android-one-vpn-three-networks
---
# How do I exclude a banking app from the VPN on Android?

A bank app may ask for extra confirmation or refuse to log in when the request comes from
the address of your VPN server. Turning the VPN off each time is a nuisance, and it is easy
to forget to turn it back on. L×Box can send the chosen apps over the ordinary network
while the VPN stays on for the rest.

## Which of the two ways do you need?

| | Deny-list in Tunnel apps | Rule with the action direct |
|---|---|---|
| Where the app's traffic goes | outside L×Box | through L×Box, then out over the ordinary network |
| Statistics and rules | do not see the app | see the app |
| Android's "Block connections without VPN" is on | the app has no internet | the app works |
| When the change applies | after a VPN restart | after a VPN restart |

Take the Deny-list if the app should not touch the VPN at all. Take the rule if you use
the Android block or want to see the app's connections.

## Way 1: Deny-list

1. Open **Routing → Tunnel apps**.
2. Choose **Deny-list**. All apps go through L×Box except the ones on the list.
3. Tap **Add app** and select the bank app. System apps are hidden; to see them, use
   **⋮ → Show system apps**.
4. Restart the VPN.

The guide describes the modes in
[Tunnel apps](guide:1-tunnel-apps-decides-which-apps-enter-lbox). Android offers the same
two lists to every VPN app: an app on the
[disallowed list](https://developer.android.com/develop/connectivity/vpn) uses the system
network as if the VPN were not running.

## Way 2: a rule

1. Open **Routing → Rules → Add rule**.
2. Set **Action** to `direct`.
3. Tap **+ Condition**, choose **Apps** and select the bank app. Save.
4. A new rule lands at the end of the list. Drag it above the broader rules: L×Box reads
   the list from top to bottom, and
   [the first match wins](guide:3-rules-sets-exceptions-and-the-default-exit).
5. Check that **Default traffic (no rule matched)** says `VPN ①`, and restart the VPN.

The same condition can do more than `direct`. A work app can go to its own
[direction](guide:2-directions-sets-the-exits), and a **Package regex** covers all apps of
one vendor with one line. In sing-box these are the `package_name` and
`package_name_regex` fields of a
[route rule](https://sing-box.sagernet.org/configuration/route/rule/).

## The reverse: only a few apps through the VPN

Choose **Allow-list** in **Tunnel apps** and add the apps that need the server. The rest of
the phone does not notice the VPN. Leave **Default traffic (no rule matched)** on `VPN ①`:
with `direct` there the chosen apps enter L×Box and leave with your ordinary address, as if
the VPN did not work. L×Box itself does not have to be on the list.

## How to check

- Open **Statistics → Conns** and use the bank app. With the rule you see its connections
  with the exit `direct`. With the Deny-list the app does not appear there.
- Open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace) in a browser
  that is not on the list. The `ip` line shows the server's address.
- With the rule, run **≡ → Diagnostics → URL Check** and choose the bank app in the **App**
  field. The check follows the rules for that app and
  [marks the step that failed](guide:if-something-goes-wrong--where-to-look).

## Limits and common mistakes

**The app has no internet after you put it on the Deny-list.** Look at the Android VPN
settings. **Block connections without VPN** cuts off every app that goes around the tunnel, and
[Android's documentation](https://developer.android.com/develop/connectivity/vpn) warns about
this for both lists. Take the app off the list and use a rule with `direct`.

**The app still knows that a VPN is on.** Neither way is meant to hide that. What
changes is the address the bank sees. If the bank refuses to work whenever Android reports an
active VPN, a split tunnel does not help.

**Two apps moved together.** Android tells apps apart by UID, and some packages
[share one](https://developer.android.com/guide/topics/manifest/manifest-element). L×Box
shows `Shared with N other apps — they are routed together`.

**The app opens a browser to confirm a payment.** The page then belongs to the browser and
goes the browser's way. Add a rule with the bank's domains and the action `direct`.

**The lists do nothing in Proxy mode.** Without a tunnel L×Box does not know which app a
connection comes from. See
[operating modes](guide:operating-mode-tunnel-local-proxy-or-both).

**An app can look for the tunnel by itself.** An excluded app is able to bind to the VPN
interface. The **Unknown traffic** preset, on by default, sends such connections `direct`, so
the app does not learn the server's address. The mechanism is described in
[SECURITY.md](https://github.com/Leadaxe/LxBox/blob/main/docs/SECURITY.md).

Neighbouring tasks: choosing the route
[by Wi-Fi network](case:vpn-off-home-wifi-on-public-wifi-android) and
[several networks in one VPN](case:android-one-vpn-three-networks).
