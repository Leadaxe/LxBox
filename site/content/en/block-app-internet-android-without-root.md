---
title: Block internet access for one app on Android, no root
desc: How to block internet access for one Android app without root: a Reject rule for the app in L×Box. It works while the VPN is on. Wi-Fi only works too.
card: One rule with the Reject action takes one app offline while the VPN is on. No root needed.
route: chosen app → Reject | other apps → your rules → internet
topic: flexibility
kind: case
order: 1020
date: 2026-12-23
related: split-tunneling-android, ad-blocking-with-vpn-android, which-servers-android-app-connects-to
---
# How do I block internet access for one app on Android without root?

Make a rule in L×Box: the condition is the app, the action is **Reject**. The app's connections are
refused and every other app keeps its route. Root is not needed, because Android hands app traffic
to L×Box through [its VPN interface](https://developer.android.com/develop/connectivity/vpn).

The condition: the rule works only while the VPN in L×Box is on. Turn the VPN off and the app is
online again.

## Make the rule

1. Open **Routing → Rules → Add rule**.
2. In **Action** choose **Reject**.
3. Tap **+ Condition → Apps** and pick the app under **Packages**. You can pick several: one rule
   covers them all.
4. Save, then drag the rule to the top, right under **Traffic Processing**.
5. Restart the VPN.

Step 4 matters because [the first matching rule wins](guide:3-rules-sets-exceptions-and-the-default-exit).
A new rule lands below ready-made ones such as BitTorrent and VoWiFi. Those send their traffic
direct, and the app could slip out through them.

To cover all apps of one vendor, use **Package regex** instead of a list. For example,
`^com\.oplus\.` matches every package whose name starts that way.

## Block only mobile data, or only some sites

Two conditions in one rule mean
["both at once"](guide:a-rule-fires-when-all-its-conditions-match). This gives finer rules:

| You want | Conditions in the Reject rule |
|---|---|
| No internet at all | Apps |
| No mobile data, Wi-Fi stays | Apps + **Network type**: cellular |
| No access to certain domains | Apps + **Destination / Rule sets**: domains |

To see which domains an app talks to before you choose, read
[which servers an Android app connects to](case:which-servers-android-app-connects-to). To refuse ad
domains for every app at once, take the
[Block Ads preset](case:ad-blocking-with-vpn-android).

## What the app sees

In sing-box, the core inside L×Box, this is the
[`reject` action](https://sing-box.sagernet.org/configuration/route/rule_action/). The core
answers a new connection with a refusal, or closes it if it has already read the first packets to find
the site's name. Either way nothing goes on to the server or to the internet, and the app behaves as it
does with no network: an error, an old feed, an endless spinner.

## How to check

1. Open the app and refresh something that needs the network.
2. Open **≡ → Diagnostics → URL Check**, choose the app in the **App** field and run a check for any
   site. The [route step shows the rule](guide:if-something-goes-wrong--where-to-look) that matched.
3. Run the same check for another app. It should go through.
4. Open **Statistics → Stats → All rules**. Your rule should have a count. If it is listed under
   **Never matched**, a rule above it takes the traffic.

## Limits and common mistakes

**The app is still online.** Look at **Routing → Tunnel apps**. An app in the **Deny-list**, or
missing from the **Allow-list**, goes out directly, and
[rules do not apply to it](guide:1-tunnel-apps-decides-which-apps-enter-lbox). It has to be inside
the tunnel for the rule to refuse it.

**The app works again after a reboot.** The VPN has not started yet. Android can hold all traffic
until it does: turn on always-on VPN and **Block connections without VPN** in the system settings.
The steps are in [when the VPN drops](case:vpn-drops-traffic-leak-android). That switch affects every
app on the phone.

**Another app went offline too.** Some apps share one Android user ID, and the system cannot tell
them apart. L×Box marks them with the line `Shared with N other apps — they are routed together`.

**A notification still arrives.** Many apps get push messages through
[Firebase Cloud Messaging](https://firebase.google.com/docs/cloud-messaging/fcm-architecture), and
Google Play services holds that connection. Play services is a separate app, so your rule leaves it
alone.

**A link still opens.** A page that opens in the browser is the browser's traffic.

**The proxy mode.** App rules need the tunnel. In
[Proxy mode](guide:operating-mode-tunnel-local-proxy-or-both) there is none, and the rule does
nothing.

**You already use a no-root firewall.** Android runs one VPN app at a time, and firewalls of this
kind use the same interface; NetGuard says so
[in its FAQ](https://github.com/M66B/NetGuard/blob/master/FAQ.md). With L×Box, the VPN and the app
rule live in one place.
