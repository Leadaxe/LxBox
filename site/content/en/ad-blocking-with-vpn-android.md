---
title: Ad blocker and VPN at the same time on Android, no root
desc: Android runs one VPN app at a time. How to reject ad domains inside L×Box, make exceptions, check the result, and what this method cannot remove.
card: Ad domains are rejected by a rule inside the VPN app, so a second VPN is not needed.
route: app → ad domain → rejected | app → other sites → your server → internet
topic: security
kind: case
order: 630
date: 2026-12-22
related: two-vpns-at-once-android, dns-leak-android-vpn, site-not-opening-through-vpn-android
---
# Can I use an ad blocker and a VPN at the same time on Android?

Not if the blocker itself works as a VPN app.
[Android keeps one VPN service active](https://developer.android.com/develop/connectivity/vpn):
starting the second one stops the first. You can do both jobs in one app. L×Box rejects
connections to ad domains by a list and sends the rest through your server. It does not remove
ads that come from the same domain as the content.

## What this method covers

| Ads | Result |
|---|---|
| banners and trackers from separate ad domains | rejected in browsers and apps |
| ads from the same domain as the video or the feed | stay |
| an empty space on the page where a banner was | stays |

L×Box works with connections and does not look inside HTTPS. It does not edit pages. For that
you need a browser with its own blocker. It works together with L×Box, because an extension in
the browser does not take the VPN slot.

## Turn on the Block Ads preset

1. Open **Routing → Presets** and find **Block Ads**.
2. Tap **Add to Rules**. The preset is copied to the Rules tab and stays off.
3. Go to the **Rules** tab and turn the rule on with its switch. L×Box downloads the list of ad
   domains first and then enables the rule.
4. Place it above the rules that send traffic to servers or direct. L×Box reads the list from
   top to bottom, and
   [the first match wins](guide:3-rules-sets-exceptions-and-the-default-exit).
5. Restart the VPN.

The list is updated every seven days. How presets differ from their copies is described in
[the guide's section on presets](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules).

## Your own list

1. Open **Routing → Rules → Add rule** and set **Action** to **Reject**.
2. Tap **+ Condition → Destination / Rule sets**.
3. Enter domains in **Domain suffixes**, or paste a link to a
   [rule set in the `.srs` format](https://sing-box.sagernet.org/configuration/rule-set/).
4. Save and drag the rule above the general ones.

In sing-box this is [the `reject` action](https://sing-box.sagernet.org/configuration/route/rule_action/).

## Filter by DNS

A second way is a DNS server that does not give out addresses of ad domains. If you have one,
add it in **Routing → DNS → + → Custom server** and choose it in **DNS Final**. The queries then
go to the owner of that server, who sees the names of the sites you open. The path of a query is
described in [DNS leaks on Android](case:dns-leak-android-vpn), and the fields are in
[the DNS section of the guide](guide:4-dns-decides-which-server-resolves-each-name).

## How to check

1. Open a page that used to have banners.
2. Open **Statistics → Stats → All rules**. The counter of Block Ads should grow.
3. Run **≡ → Diagnostics → URL Check** for a domain from the list. The result names the rule
   that rejected it. The eye icon next to the cloud in the Rules list shows what the list
   contains.

## Limits and common mistakes

**A site or an app stopped working.** It may need an answer from a domain on the list. Find
the rejected domain in **Statistics → Conns**, add a rule for it with the action `VPN ①` or
`direct`, and place that rule above Block Ads.

**The counter does not grow.** There are three things to check:

- the app is in the Deny-list of
  [Tunnel apps](guide:1-tunnel-apps-decides-which-apps-enter-lbox), so L×Box does not see it;
- a broader rule stands above Block Ads;
- the site hides its name with ECH. Add the **Block HTTPS/SVCB records** preset.

**The switch does not turn on.** The list has not been downloaded yet. Tap the cloud icon next
to the rule and wait.

**Ads in a video app stayed.** If they come from the same domains as the video, a list of
domains cannot tell them apart.

## What this method does not do

L×Box rejects ads by domain only. It has no filtering of page content and no HTTPS filtering.
