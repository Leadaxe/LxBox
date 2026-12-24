---
title: Route one app or website through a different VPN server
desc: Send one service or website through a server in the location you need on Android and leave the rest as is: a direction, a domain or app rule, a check.
card: One service gets its own server, and the other traffic keeps its route.
route: one service → L×Box → direction ai → server in the right location | the rest → usual route
topic: flexibility
kind: case
order: 940
date: 2026-12-22
related: split-tunneling-android, two-vpns-at-once-android, site-not-opening-through-vpn-android
---
# How do I route one app or website through a different VPN server on Android?

In L×Box you create a second direction with its own server, then a rule that sends the service's
domains or its app there. The other traffic keeps its route. One VPN stays on, so you do not switch
servers by hand. Android allows
[one active VPN service per user](https://developer.android.com/develop/connectivity/vpn), and that is
why two servers have to work inside one app.

## What you need

- L×Box with servers in at least two locations: from a subscription, or added one by one.
- The domains of the service. If you do not know them, L×Box
  [shows which servers an app connects to](case:which-servers-android-app-connects-to).

## Step 1. Create a direction

A [direction](guide:2-directions-sets-the-exits) is an exit with its own choice of server. After a
fresh install `vpn-1` is on and carries the traffic.

1. Open **Routing → Directions → Add direction** and name it, for example, `ai`.
2. In **Node filter (regex)** enter part of the names of the servers you need, for example `🇩🇪`. An
   empty field takes all servers. The editor shows how many matched.
3. Save, go back to the home screen and pick a server for this direction.

A rule can also point at one server without a new direction. This works for a server you added by
hand, a server in a folder, a Tailscale node, an auto group and a hop chain. Subscription servers are
not on that list, because their names change on refresh. Use a direction for them.

## Step 2. Create a rule for the site

1. Open **Routing → Rules → Add rule**.
2. Set **Action** to your direction.
3. Tap **+ Condition → Destination / Rule sets** and enter domain suffixes, one per line. A suffix
   covers all subdomains, `*.` is not needed.
4. Drag the rule above the broad ones. [The first match wins](guide:3-rules-sets-exceptions-and-the-default-exit).

Domains the guide gives for popular AI services:

| Service | Domain suffixes |
|---|---|
| ChatGPT | `chatgpt.com`, `openai.com` |
| Claude | `claude.ai`, `anthropic.com` |
| Gemini and AI Studio | `gemini.google.com`, `aistudio.google.com`, `generativelanguage.googleapis.com` |

Where a service works is decided by the service. Read its terms before you choose a server.

## Step 3. Create a second rule for the app

An app can connect to addresses that are not in your list. Add one more rule with the same
**Action** and the **Apps** condition. Do not put the app and the domains in one rule: its conditions
[join with "and"](guide:a-rule-fires-when-all-its-conditions-match), and it will catch only that
app's connections to those domains. For a messenger a rule by app is usually enough.

## Step 4. Decide where the rest goes

The last row of the Rules tab is **Default traffic (no rule matched)**.

- `vpn-1`: the rest goes through your main server. This is the default.
- `direct`: the rest goes out without the VPN, and only the chosen service uses the server.

Then restart the VPN.

## How to check

1. Open the service, then **Statistics → Conns**. Its rows should show your rule and your server.
2. In **Statistics → Stats → All rules** the counter of the rule grows. If the rule is under
   **Never matched**, a rule above it took the traffic.
   [The guide explains the card](guide:statistics-shows-which-servers-a-connection-went-through).
3. To see the address a site gets from the server, open the node's **Diagnostics** tab and run
   [IP & location](guide:the-diagnostics-tab-sends-a-test-request-through-one-node).
4. **≡ → Diagnostics → URL Check** opens an address through the current rules and names the step that
   failed. In **App** choose the app the request is made for.

## Limits and common mistakes

**The page loads in part.** The service uses more domains than you listed. Find the missing hosts in
**Conns** and add them.

**The service still does not accept the address.** It may refuse the addresses of a particular
hosting provider. Try a server of another provider in the same location.

**The site worked, then went the old way.** Browsers can hide the site name with ECH. The box
**Block HTTPS/SVCB records** on the rule's **DNS** tab keeps the name visible to the rule. It ticks
itself when you enter domains; check that it is on.

**The rule by app does nothing.** The app may be outside
[Tunnel apps](guide:1-tunnel-apps-decides-which-apps-enter-lbox), and its traffic does not reach
L×Box.

A different task is to keep a work network and a personal server on together:
[two VPNs at once on Android](case:two-vpns-at-once-android). To leave a few apps without the VPN, see
[split tunneling](case:split-tunneling-android). The core behind these rules is documented in
[sing-box route rules](https://sing-box.sagernet.org/configuration/route/rule/).
