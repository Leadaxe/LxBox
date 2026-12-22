---
title: How to check a list of VPN keys and remove dead ones
desc: Test VLESS, Trojan, Shadowsocks and WireGuard keys on Android: put them in an L×Box folder, measure them with the VPN off and remove the ones that fail.
card: Dozens of keys have piled up, and you cannot tell which still work. One folder, one test with the VPN off, two taps to clean up.
route: list of keys → L×Box folder → test with the VPN off → working servers
topic: stability
kind: case
order: 1150
date: 2026-12-23
related: several-vpn-subscriptions-one-app, free-vpn-android-without-server, auto-switch-vpn-servers
---
# How do I test all my VPN keys at once and remove the dead ones?

Put the keys into one L×Box folder and tap the speedometer above the list. The app sends a real request
through each server and shows the response time or an error. The VPN stays off during the test. Then one
command disables or deletes the servers that did not answer.

This is for keys you collected yourself. A list behind a provider's link gets updated and is cleaned in
another way: see [several subscriptions in one app](case:several-vpn-subscriptions-one-app).

## Put the keys into a folder

1. Open **≡ → Subscriptions & proxy**, then **⋮ → New folder…**, and name the folder.
2. Copy the keys, one per line. `vless://`, `trojan://`, `ss://` and
   [other formats](https://github.com/Leadaxe/LxBox/blob/main/docs/PROTOCOLS.md) will do.
3. In the folder tap **+ → Add from clipboard**. Each key becomes a separate server.
4. Add [WireGuard](https://www.wireguard.com/) `.conf` files with **+ → Import from files…**. You can
   pick several at once.

If the servers are already on the screen one by one, hold a row and choose **Move to folder…**. The
guide has [more about folders](guide:folder--a-group-of-servers-assembled-by-hand).

## Run the test

Tap the speedometer. If the VPN is on, a **VPN is running** window offers **Stop VPN**: inside a working
tunnel the numbers would be wrong. A second tap stops the test.

| Mark | What it means |
|---|---|
| `123 ms` | the server completed the request; the color shows how fast it was |
| `err` | the request failed; tap the mark to see why |
| `broken` | the key cannot be read: it is cut off or damaged |

The number is the time of
[a request through the server](guide:ping-is-a-request-through-the-node-not-a-tcp-check), not a port
check. The default address is `https://www.gstatic.com/generate_204`. This kind of test also catches a
server whose port is open but which no longer accepts the key.

The test covers all servers of the folder, including disabled ones. To skip those, use
**⋮ → Test enabled only**.

## Clean up

The **⋮** menu next to the speedometer works with the results of the last test:

| Command | What it does |
|---|---|
| **Disable slower than…** | disables servers slower than your limit |
| **Disable unreachable** | disables the ones that failed |
| **Delete unreachable** | removes them from the folder after a confirmation |
| **Sort by ping** | puts fast servers first and errors last |

A safe sequence:

1. Choose **Disable unreachable**. The servers turn pale but stay in the folder.
2. A few hours later, or on another network, tap the speedometer again.
3. Switch the ones that came back on, and remove the rest with **Delete unreachable**.
4. Finish with **Sort by ping**.

A disabled server does not appear on the home screen, and one tap brings it back. A deleted key has to be
added again.

## How to check

1. Open the home screen: only the enabled servers of the folder are in the list.
2. Pick the top one, tap **Start** and open
   [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace). The `ip` line shows the
   server's address.
3. If the server passed the test but sites do not open, send requests from its
   [Diagnostics tab](guide:the-diagnostics-tab-sends-a-test-request-through-one-node).

## Limits and common mistakes

**Every server shows `err`.** The keys are probably not the reason. Check the internet without a VPN.
Then hold the speedometer, open **Ping URL & timeout…** and set another address: some servers do not open
the default one. The guide lists
[other causes](guide:common-problems-symptom-cause-action).

**Slow servers ended up among the errors.** The time limit ran out before the answer. Raise it in the
same window.

**The menu items are gray.** There has been no test yet. Results last while the folder screen is open. If
you come back later, tap the speedometer again.

**The test stopped halfway.** It runs while the app is on the screen. Do not switch away from it.

**The command touched more servers than you see.** The folder filter only changes the view. The menu
commands apply to every tested server.

**A low number does not promise speed.** The test measures one short request. It says nothing about
download speed or about how a particular site works.

**You would rather not test by hand.** Put the working servers into an
[auto group](case:auto-switch-vpn-servers), and it moves to another one when the current server goes
silent. If none are left, start with [free servers](case:free-vpn-android-without-server).
