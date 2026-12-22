---
title: See which servers an Android app connects to, without root
desc: How to see the domains and IP addresses an Android app uses without root, with the Conns list and the Profiler in L×Box, and turn them into a rule.
card: Record an app's connections and DNS queries, then write a rule from what you see.
route: app → L×Box → your server | L×Box → list of domains, addresses and rules
topic: flexibility
kind: case
order: 910
date: 2026-12-22
related: split-tunneling-android, site-not-opening-through-vpn-android, ad-blocking-with-vpn-android
---
# How can I see which servers and domains an Android app connects to without root?

Turn on the VPN in L×Box and open **Statistics**. The **Conns** tab shows live connections with the
app and the address. The **Profiler** tab records connections and DNS queries over time. Root is
not needed: Android hands app traffic to a VPN app through
[the VpnService interface](https://developer.android.com/develop/connectivity/vpn). You can then
send the domains you found out directly, through another server, or reject them.

## Quick look: the Conns tab

1. Connect the VPN and open **≡ → Statistics → Conns**.
2. Open the app you are interested in and do what you want to examine.
3. Look at the rows. Each has the app, the host, the rule that matched and the chain of exits.
4. Tap a row for details. The **Detour** and **Chain** lines
   [name the servers the connection went through](guide:statistics-shows-which-servers-a-connection-went-through).

A closed connection stays in the list for 30 seconds. For short requests, turn on keeping all of
them, or use the Profiler.

Two buttons sit above the list, **Connections** and **DNS**. Tap **DNS** to add the queries: the
app, the name, the answer or the reason of the failure, such as `NXDOMAIN`, and the server that was
asked. DNS is off when the tab opens, and recording starts at your tap.

## Full record: the Profiler

1. Close the app you are examining. An app that already holds a connection does not open it again,
   and the record will miss it.
2. Open **Statistics → Profiler** and tap **START**.
3. Launch the app and use it for a minute or two.
4. Tap **STOP**. The list freezes.
5. Tap **Filter** and pick your app under App. You can also filter by protocol, rule and outbound,
   or search by domain and IP.
6. Switch the grouping to **by Domain**. You get a list of names instead of a stream of events.
   **by IP** helps with connections that have no name.

The Profiler keeps the last 10 minutes by default; you can choose 1 minute or 1 hour. The record
lives in memory: the next **START** clears it, and an app restart erases it. To keep it, export it
as JSON before that.

## How to turn the result into a rule

1. Write down the domains you need. In `api.eu.example.com` the useful part is
   usually `example.com`: a domain suffix covers the name and all its subdomains.
2. Open **Routing → Rules → Add rule**.
3. Choose **Action**: `direct`, a direction, or **Reject**.
4. Tap **+ Condition → Destination / Rule sets** and enter the domain suffixes, one per line, without
   `*.`.
5. To limit the rule to one app, add the **Apps** condition as well.
   [The conditions join with "and"](guide:a-rule-fires-when-all-its-conditions-match), so the rule
   then catches only that app's connections to those domains.
6. Drag the rule above the broad ones. [The first match wins](guide:3-rules-sets-exceptions-and-the-default-exit).
7. Restart the VPN and look at **Conns** again: the rule's name should be in the row.

If the app connects to a bare IP address, a domain rule will not catch it. Use an IP subnet, or a
rule by app.

## How to check that you saw everything

- Compare **Conns** and the Profiler with the VPN's app list. An app outside
  [Tunnel apps](guide:1-tunnel-apps-decides-which-apps-enter-lbox) does not enter L×Box and is not
  in either list.
- Look at the **Unattributed (no owner)** item in the filter. It holds traffic for which L×Box
  could not find an app.
- Repeat the record on another network and after signing in. Apps ask different servers at
  different steps.

## Limits and common mistakes

**You see where, not what.** The lists hold names, addresses, ports and volume. They do not show
the text of requests. Most apps use
[encrypted connections](https://developer.android.com/privacy-and-security/security-config).

**A DNS name is missing.** The app may use its own
[DNS over HTTPS](https://datatracker.ietf.org/doc/html/rfc8484) or the phone may have
[Private DNS](https://support.google.com/android/answer/9654714) set. Such queries do not reach the
L×Box DNS, but the connections themselves are still in the list.

**The domain says little.** One content network serves many apps, so its name in the list does not
prove whose data it is. Rejecting it can break unrelated apps.

**Something stopped working after Reject.** Turn the rule off and add domains one at a time. The
order of steps is in [why one site does not open](case:site-not-opening-through-vpn-android).

**You only wanted to remove ads.** There is
[a ready-made list for that](case:ad-blocking-with-vpn-android), so you do not need to collect
domains by hand.

**You need packets rather than a list.** That is a job for a capture tool such as
[PCAPdroid](https://github.com/emanuele-f/PCAPdroid). It also uses VpnService, and Android runs one
VPN app at a time, so turn L×Box off first.

For the reverse task, choosing which apps go through the VPN at all, see
[split tunneling on Android](case:split-tunneling-android).
