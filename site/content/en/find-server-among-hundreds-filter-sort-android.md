---
title: How to find the right server among hundreds in a VPN list
desc: Search and sort a long server list in L×Box on Android: filter by name, flag, protocol, subscription and ping, or drag your favorite servers to the top.
card: Three hundred servers in the subscription, and you need two. Filter by flag, protocol and ping, then set your own order.
route: hundreds of servers → filter by name and protocol → order by ping → the server you need
topic: flexibility
kind: case
order: 1130
date: 2026-12-23
related: several-vpn-subscriptions-one-app, auto-switch-vpn-servers, flutter-6000-servers
---
# My subscription has hundreds of servers. How do I find the one I need?

Open the filter above the server list in L×Box and tap a country flag. The emoji from the names of
your servers are already under the search field, so there is nothing to type. Then switch the order to
**Ping**, and the servers that answered faster move to the top. You can also drag your favorites up by
hand, and the app remembers their places.

## Search by name or flag

1. On the home screen tap the filter icon to the right of **Nodes**.
2. On the **Regex** tab tap a flag under the field. A second flag adds a second country.
3. Or type part of a name: `amsterdam`, `premium`, `nl`. Case does not matter, and the text can be
   [anywhere in the name](guide:the-filter-ignores-case-and-matches-anywhere-in-the-name).
4. The `!` button to the left of the field reverses the condition: `test` with `!` removes trial
   servers.

The field accepts [regular expressions](guide:regular-expressions-regex). Some useful patterns:

- `🇩🇪|🇳🇱` finds Germany or the Netherlands;
- `^work-` finds names that start with `work-`;
- `[123]$` finds names that end with 1, 2 or 3.

The user guide has [more examples](guide:examples-by-task), and MDN describes
[the full syntax](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Regular_expressions).
If the pattern has an error, the field is highlighted and the list stays as it was.

## Narrow by protocol, source and ping

| Tab | What it selects |
|---|---|
| **Protocol** | the protocol, and in the second row transport and security: `ws`, `grpc`, `TLS`, `Reality` |
| **Sources** | subscriptions and folders |
| **Settings** | servers no slower than a limit: **Test ≤ N ms** |

Conditions from different tabs apply together. Within one group any match is enough. For example, the
flags of Germany and the Netherlands plus `Reality` give servers of both countries, but only those with
Reality.

The **Sources** tab recognizes a source by the prefix in the name. If a subscription has none, set its
**Tag prefix** in the subscription settings. The article on
[several subscriptions](case:several-vpn-subscriptions-one-app) shows what else the prefix is good for.

By default the other servers do not disappear: they turn pale and move down. To hide them, clear
**Show non-matching (dimmed)** on the **Settings** tab.

## Choose the order

The sort button is next to the filter. Each tap switches to the next order:

| Order | How the servers stand |
|---|---|
| **Default** | as the subscription lists them |
| **Ping** | fast to slow, then errors, then servers not measured yet |
| **A–Z** | by name |
| **Custom** | the way you arranged them |

In **Custom**, drag a server by the strip at its left edge. You can also start from any other order:
hold the left edge of a row and move it, and the list switches to **Custom** by itself. All Directions
share this order. It survives a switch to **Ping** and back. New servers from the subscription go to
the end.

A long press on the sort button opens **Sort options**. There you decide whether `DIRECT` and `AUTO`
stay on top and whether the list is sorted again after a manual ping.

## Refresh the numbers

The speedometer on the home screen measures servers while the VPN is on. The number is the time of
[a request through the server](guide:ping-is-a-request-through-the-node-not-a-tcp-check). With the VPN
off, test a subscription or a folder on its own screen. For your own keys, see
[how to check a list of keys](case:check-vpn-keys-list-remove-dead-android).

## How to check

1. Turn a filter on. Its button gets a dot, and the chosen conditions are shown under the tabs.
2. Tap a server, start the VPN and open
   [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace). The `ip` line shows the
   server's address, and `loc` shows the country code.
3. If the country differs from the flag, read
   [why that happens](case:check-vpn-server-ip-location-android).

## Limits and common mistakes

**Some servers are gone.** Most likely an old filter is still on: it is kept even after the app
restarts. Look for the dot on the button and remove the condition with its ✕.

**Another Direction has another filter.** This is by design. The pattern, protocols, sources and ping
limit are remembered separately for each Direction.

**The filter does not change the route.** It only affects how the list looks. To use only matching
servers, move the pattern into a [Direction](guide:2-directions-sets-the-exits) with the floppy disk
button and save it. To have the app pick a server for you, set up an
[auto group](case:auto-switch-vpn-servers).

**Servers without a number pass the ping limit.** They have not been measured, and the app does not
drop them. Tap the speedometer.

**There is a `~` next to the number.** The server was measured from another Direction, with other test
settings. Run the test here before you compare.

**The current server is always on top.** It is pinned, and sorting does not move it.

**The list is very long.** Scrolling is built for thousands of rows; see
[the article about 6000 servers](case:flutter-6000-servers).
