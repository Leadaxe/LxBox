---
title: Several VPN subscriptions in one Android app without the mess
desc: Keep several VPN subscriptions in one list on Android: tell providers apart, drop dead servers, filter on every update and fold a provider into one row.
card: Three providers and hundreds of servers in one list. How to label, filter, test and fold them.
route: provider A → one server list → internet | provider B → one server list → internet
topic: flexibility
kind: case
order: 850
date: 2026-12-22
related: auto-switch-vpn-servers, flutter-6000-servers, subscription-app-not-supported-empty-list
---
# How do I use several VPN subscriptions in one app?

Add every subscription link to L×Box. Their servers go into one list, and you switch between
providers without switching apps. To keep the list readable, give each provider a prefix, turn off
what you never use and fold a long subscription into one row.

## Add and label them

1. Copy the first link, open **≡ → Subscriptions & proxy** and tap **⋮ → Paste from clipboard**.
   Repeat for the others. **Scan QR code** in the same menu reads a link from a picture.
2. Open a subscription, go to **Settings → Tag prefix** and enter a short label, for example `work-`.
   An emoji in the subscription's name becomes the prefix by itself.
3. On the home screen open the filter above the list. The **Sources** tab leaves only the chosen
   subscriptions, and **Regex** searches by name.

The prefix is useful later too. A [direction](guide:2-directions-sets-the-exits) with the filter
`^work-` contains the servers of this provider only, and rules can send one app there. The pattern
language is explained in [Regular expressions](guide:regular-expressions-regex).

## Remove what you do not need

| What bothers you | What to do |
|---|---|
| One server you never use | Turn off its switch on the **Nodes** tab |
| Servers that do not answer | Test, then **Test actions → Disable unreachable** |
| Slow servers | Test, then **Test actions → Disable slower than…** |
| Whole countries, on every update | An import rule on the **Filters** tab |
| Two hundred rows from one provider | **Settings → Replace with a group** |

A server switched off by hand stays off after updates, even if the provider renames it.

**The test** is the speedometer above the server list of a subscription. It works with the VPN off.
If the VPN is on, L×Box offers to stop it, because a test inside a running tunnel would be wrong. The
number is the time of a [request through the server](guide:ping-is-a-request-through-the-node-not-a-tcp-check),
not a check of an open port.

**An import rule** has a condition and an action: disable, enable or replace a value. The rules run
in order, and the last match wins. So “disable everything”, then “enable names with NL” leaves the
Netherlands only. The **Matches** tab shows the result before you save. The syntax is in the
[advanced guide](https://github.com/Leadaxe/LxBox/blob/main/docs/ADVANCED_USER_GUIDE.md#import-rules-on-a-subscriptions-filters-tab).

**Replace with a group** turns the provider into one row on the home screen. **Auto** picks the
server itself, **Manual** lets you pick, **Both** gives you the two rows. More in
[the guide](guide:replace-with-a-group-folds-a-subscription-or-folder-into-one-group).

## Updates

L×Box checks subscriptions when it opens, when you return to it and once an hour. Each one updates
at its own interval: the one the provider sent, or 24 hours. The ⟳ button updates all of them now. If
a download fails, the previous servers stay in the list.

The provider can send remaining traffic and the expiry date in
[subscription headers](https://github.com/Leadaxe/LxBox/blob/main/docs/PROTOCOLS.md#0-subscription-http-headers).
L×Box shows them for each subscription, so you see which one runs out first.

## How to check

1. Open **≡ → Subscriptions & proxy**: every subscription has its own row with a server count.
2. On the home screen choose a server of provider A and open
   [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace). The `ip=` line shows the
   address of the exit.
3. Choose a server of provider B and reload the page. The address changes.

## Limits and common mistakes

**The same server in two subscriptions appears twice.** L×Box merges repeats inside one subscription,
not between them. The line `N duplicates merged into K nodes` is about one subscription. Turn one of
the copies off.

**The provider counts devices.** Every app where you add the link may take a place in the limit. If
one stub came instead of a list, see
[“App not supported”](case:subscription-app-not-supported-empty-list).

**Servers came back after an update.** An **Enable** rule on the **Filters** tab turns on matching
servers, including those switched off by hand or by a test.

**The VPN still uses the old list.** With the default **On update** setting the new list is applied
at the next start. Choose **Rebuild and reload core** if it should apply at once; the connection
then drops for a few seconds.

**You want a spare provider to take over by itself.** Put both subscriptions into an
[auto group](case:auto-switch-vpn-servers). For very long lists see
[how L×Box handles 6000 servers](case:flutter-6000-servers).

**On a computer** the same links work in
[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher).
