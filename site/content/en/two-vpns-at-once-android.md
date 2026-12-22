---
title: Two VPNs at once on Android without root
desc: Android keeps one VPN app connected at a time. How one app runs several tunnels side by side without root, which setup fits your pair, and what to check.
card: Android allows one VPN app. One app can still hold several tunnels and give each its own traffic.
route: phone → first tunnel → your apps and sites | phone → second tunnel → the rest
topic: combos
kind: case
order: 400
date: 2026-12-22
related: android-one-vpn-three-networks, work-vpn-anyconnect-and-personal-vpn-android, tailscale-and-wireguard-android
---
# Can I run two VPNs at the same time on Android without root?

Two VPN apps in one profile cannot be connected together. Two VPN tunnels can, when a single
app runs both. L×Box takes the one VPN slot that Android offers and keeps several servers in it:
a WireGuard server, a tailnet and a VLESS server can work in the same minute. Root is not
needed.

## Why the second app drops the first

The [Android documentation](https://developer.android.com/develop/connectivity/vpn) puts it in two
sentences:

> There's only one active service per user or profile. Starting a new service automatically stops
> an active service.

The limit counts apps that own the VPN interface. It does not count servers. After the phone's
traffic has entered the app, the app decides which server gets each connection.

## Which setup fits your pair

| What you want together | Where the steps are |
|---|---|
| Company AnyConnect, FortiGate or GlobalProtect and your own server | [Work VPN and personal VPN](case:work-vpn-anyconnect-and-personal-vpn-android) |
| Tailscale and a WireGuard network | [Tailscale and WireGuard](case:tailscale-and-wireguard-android) |
| Two Tailscale networks | [Two tailnets at once](case:two-tailscale-networks-android) |
| Tailscale for a home NAS and a VPN for the internet | [Home NAS and your VPN](case:home-nas-tailscale-and-vpn-android) |
| VLESS, WARP and Tailscale | [Three networks in one app](case:android-one-vpn-three-networks) |
| Two ordinary servers, different apps on each | the steps below |

## Two servers, different apps on each

The example has two servers named `berlin` and `tokyo`. The browser and everything else use the
first, and one chosen app uses the second.

1. Open **≡ → Subscriptions & proxy**. Copy the link or config of each server and tap
   **⋮ → Paste from clipboard**.
2. Open **Routing → Directions** and tap `VPN ①`. Type `berlin` into **Node filter (regex)**.
   The line under the field shows how many servers matched. Tap **Save**.
3. Tap **Add direction**, enter the tag `second`, set its filter to `tokyo` and save. A
   [direction](guide:2-directions-sets-the-exits) is a named exit. All of them are active while
   the VPN is on.
4. Open **Routing → Rules → Add rule**. Tap **+ Condition → Apps** and pick the app. Set
   **Action** to `second` and tap **Save**.
5. Look at the last row, **Default traffic (no rule matched)**. It should point to `VPN ①`.
6. Go back to the home screen and tap **Start**.

A rule can also match sites instead of apps; use the **Destination / Rule sets** condition. Rules
are read [from top to bottom](guide:3-rules-sets-exceptions-and-the-default-exit), and the first
match wins.

## How to check

- Open a page that shows your IP in the browser and in the chosen app, if it can open pages. The
  addresses should differ.
- In **Statistics** tap a connection. The details name
  [the server it went through](guide:statistics-shows-which-servers-a-connection-went-through).
- Android shows one key icon. That is how it should be: there is one VPN app.

## If you do need two apps

**One of them works without a tunnel.** In **VPN Settings → Mode** choose **Proxy**. L×Box then
leaves the VPN slot free and opens a local proxy at `127.0.0.1:2080`. Another VPN app can connect.
Only programs in which you enter that proxy address go through L×Box; see
[operating mode](guide:operating-mode-tunnel-local-proxy-or-both).

**A work profile.** Android gives each profile its own slot, so a VPN in the work profile and
a VPN in the personal one can be on together. Each serves only the apps of its profile.

## Limits and common mistakes

**L×Box does not join two other VPN apps.** You need the server data from them: a link, a `.conf`
file, a subscription or a login. An app that only signs in with an account and never shows its
config cannot be moved here.

**One connection uses one route.** Two tunnels side by side do not add up to double speed for a
download. They split connections between servers.

**Side by side is not one after the other.** If you want traffic to pass through both servers in
turn, you need a [double hop](case:double-hop-vpn-android).

**A corporate tunnel takes all traffic.** Its config may announce a route to the whole internet.
Turn on **Only its own networks** on the server's **Node** tab. For WireGuard with `0.0.0.0/0` in its config, first
replace that with the networks you need, as described in [Tailscale and WireGuard](case:tailscale-and-wireguard-android).

**The VPN stops by itself.** The reason `Another VPN app took the system VPN slot` means that the
second app is still installed and connected. Turn off its autostart and **Always-on VPN**.
