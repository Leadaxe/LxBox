---
title: VPN IP keeps changing and sites log you out: how to fix it
desc: Your VPN changes its IP mid-session and sites ask you to sign in again. How to hold one server on Android and spread load without splitting a site.
card: The VPN picks another server, the address changes and the site signs you out. How to hold one server.
route: bank tab → held server → same IP all session | other apps → server pool → internet
topic: stability
kind: case
order: 860
date: 2026-12-22
related: auto-switch-vpn-servers, banking-app-direct-rest-vpn-android, android-one-vpn-three-networks
---
# Why does my VPN IP address keep changing, and how do I stop it?

The app picks the server by itself and moves to another one when that one measures faster. The new
server has another address, and some sites end the session. In L×Box set the mode to **hold until
failure**: the server changes only when it stops working.

## Why sites sign you out

A site can tie your session to the address you signed in from. The billing system WHMCS has such
a check and lists a [VPN among the causes of logouts](https://docs.whmcs.com/troubleshooting/troubleshoot-authentication/frequent-logouts).
OWASP advises sites to ask for a
[new sign-in from a new or suspicious address](https://cheatsheetseries.owasp.org/cheatsheets/Session_Management_Cheat_Sheet.html).
The site works as designed, so the fix is on the VPN side: keep the address.

## Pick a mode for the job

| What you need | Mode | When the address changes |
|---|---|---|
| Accounts, payments, admin panels | **hold until failure** | Only after the server fails |
| One main server and a spare | **priority failover** | On failure, and again when the main one is back |
| Downloads and many apps at once | **load balance pool** | Different apps and sites use different servers |
| The lowest latency right now | **fastest node** | Whenever another server measures faster |

In a fresh install the automatic row of `VPN ①` uses **fastest node**. This is the usual source of a
changing address.

## Hold one server

1. Open **Routing → Directions → VPN ①**.
2. Check that **Include auto (urltest)** is ticked.
3. Set **Mode** to **hold until failure** and save.
4. On the home screen restart the VPN and choose the automatic row of `VPN ①`.

After a failure the group moves to the live server with the lowest latency and stays there. It does
not go back by itself. The simplest variant needs no mode at all: tap one server in the list, and it
stays fixed. Then nothing takes over when it fails.

You can hold a server only for the sites that need it. Create a second
[direction](guide:2-directions-sets-the-exits) in this mode and send the site there with a
[rule](guide:3-rules-sets-exceptions-and-the-default-exit). Everything else keeps the fast mode.

## Many servers, but one site stays on one

**load balance pool** spreads connections over several servers, three by default. A site still sees
one address, because the group remembers its choice. The **Sticky session by** chips decide what is
remembered. By default these are `process` and `domain+`: the pages `auth.site.com` and
`api.site.com` of one site go through the same server. If you clear all the chips, servers alternate
freely and sign-ins break.

Long-press the group and tap **View pool** to see the servers in use. The rules of each mode are in the
[core documentation](https://github.com/Leadaxe/sing-box-lx/blob/lx/docs-lx/lx-urltest.md). They extend
the [URLTest group of sing-box](https://sing-box.sagernet.org/configuration/outbound/urltest/).

A group of your own can mix single servers, folders and whole subscriptions:
**≡ → Subscriptions & proxy → ⋮ → Add auto group…**. The steps are in
[auto-switching servers](case:auto-switch-vpn-servers).

## How to check

1. Open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace) and note the `ip=`
   line.
2. Use the phone as usual for an hour and reload the page. In **hold until failure** the address is
   the same while the server works.
3. If it changed, open **View details** in the group's long-press menu. The server in use is in bold,
   and failing ones carry a `penalties` mark.
4. [Statistics](guide:statistics-shows-which-servers-a-connection-went-through) shows which server a
   particular connection used.

## Limits and common mistakes

**You ran URLTest by hand.** **Run URLTest** in the group's menu tests everything and picks the
fastest server, so the held one is dropped.

**The address changes on one and the same server.** Then the provider rotates exit addresses. L×Box
cannot change that; ask the provider about a static address.

**The address changes when the VPN goes off and on.** Between the two the site sees your own address.
Do not turn the VPN off during a payment.

**The bank dislikes any VPN address.** Send it past the VPN:
[a banking app directly, the rest through the VPN](case:banking-app-direct-rest-vpn-android).

**Old connections stay on the old server.** After a switch live connections finish where they
started. To close them at once, use
[**Interrupt connections on switch**](guide:interrupt-connections-on-switch--two-checkboxes-for-two-events).
