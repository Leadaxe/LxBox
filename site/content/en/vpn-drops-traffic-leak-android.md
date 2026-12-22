---
title: Kill switch on Android: what happens when the VPN drops
desc: What happens to app traffic when a VPN stops on Android, which system switch blocks it, and which L×Box settings to turn on against leaks and restarts.
card: What goes past the tunnel when the VPN stops, and which switches close the gap.
route: VPN is running → your server → site | VPN stopped, Android block is on → no connection
topic: security
kind: case
order: 130
date: 2026-12-22
related: double-hop-vpn-android, vpn-off-home-wifi-on-public-wifi-android, banking-app-direct-rest-vpn-android
---
# What happens to my traffic if the VPN drops on Android?

When a VPN app stops, Android gives the network back to the apps. They go on
working, now with your ordinary address. L×Box cannot hold this traffic by itself, because at
that moment it is not running. The block belongs to Android, and you turn
it on once.

## Three different events

| What happened | Where the traffic goes | What closes the gap |
|---|---|---|
| The VPN stopped: Stop, a crash, the system killed the app | over the ordinary network | Android's **Block connections without VPN** |
| L×Box restarts the tunnel to apply settings | open connections close; the system VPN is not handed back to Android | nothing to turn on |
| The VPN is on, and a rule sends the traffic `direct` | over the ordinary network, by your rule | the rules in L×Box |

## Step 1: turn on the Android block

1. Open the VPN list in the Android settings. The path differs between phones; Google's
   [help page](https://support.google.com/android/answer/9089766) describes the usual one.
2. Tap the gear next to L×Box.
3. Turn on **Always-on VPN**. Android then starts the VPN by itself.
4. Turn on **Block connections without VPN**. While there is no tunnel, apps have no network.

Android describes both switches in
[its VPN documentation](https://developer.android.com/develop/connectivity/vpn). In L×Box they
work together with the **VPN** [operating mode](guide:operating-mode-tunnel-local-proxy-or-both).
In **Proxy** mode there is no tunnel, and L×Box covers only the apps you point at the proxy.

## Step 2: move the excluded apps to a rule

With the block on, apps from the Deny-list lose the internet, because they go around the tunnel.
Take them off the list and add a rule with **Action** = `direct`: the traffic enters L×Box and
leaves over the ordinary network. The steps are in
[Banking app direct, the rest through VPN](case:banking-app-direct-rest-vpn-android).

## Step 3: make unwanted stops rare

- **VPN Settings → Mode → Tunnel options → Keep VPN on exit** is on by default. Without it a
  swipe from the recent apps stops the VPN.
- **App Settings → General → Auto-start on boot** is off by default. It starts the VPN
  [after the phone boots](guide:general-controls-vpn-startup-and-update-checks).
- **App Settings → Diagnostics** shows whether Android limits L×Box in the background. Allow it
  to ignore [battery optimization](guide:diagnostics-shows-android-permissions-and-turns-on-debugging).
  Some phones also have their own autostart permission.

## Step 4: decide what may go direct while the VPN is on

- **Default traffic (no rule matched)** is the exit for everything your rules do not mention. For a
  strict setup it must not be `direct`. It can also be a
  [block](guide:3-rules-sets-exceptions-and-the-default-exit).
- Rules and [presets](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules) above it can
  have the exit `direct` too. Some presets are on after installation: look through the list.
- The **Unknown traffic** preset handles connections with no known owner, for example from an app
  that attaches itself to the tunnel interface. By default they go `direct`, so that such an
  app does not learn the address of your server. The strict option is **Reject**.
- DNS: the default resolvers are encrypted and are reached directly, not through the VPN. To hide
  your address from them, set **Outbound** of the
  [DNS server](guide:4-dns-decides-which-server-resolves-each-name) to your VPN direction.

These settings act inside L×Box. When the VPN is off, they do nothing, and only step 1 protects
you.

## How to check

1. With the VPN on, open
   [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace). The `ip` line shows
   the server's address.
2. Tap **Stop** in L×Box and reload the page. With the block on it must not open. If it opens and
   shows your ordinary address, **Block connections without VPN** is off.
3. Tap **Start** and check that the page opens again.

The check of the **Unknown traffic** preset with one `curl` command is in
[SECURITY.md](https://github.com/Leadaxe/LxBox/blob/main/docs/SECURITY.md).

## Limits and common mistakes

**The VPN is off, and L×Box did not crash.** The stop reason
`Another VPN app took the system VPN slot` means that another VPN app started. Android keeps one
active VPN. Turn off Always-on in the other app. Other reasons are in
[Common problems](guide:common-problems-symptom-cause-action).

**A leak test shows `172.16.0.1`.** It is the address of the tunnel interface on the phone and not
your public address. A browser reports it over WebRTC. To stop WebRTC from reaching STUN
servers, add a rule with the protocol `stun` and **Action** = Reject.

**Settings change, and downloads break off.** **Auto-restart VPN on settings change** stops the
tunnel for about 3 seconds each time and closes open connections. It is off by default; without it
you choose the moment of the restart.

**A two-server route became a one-server route.** The VPN stays on, but the exit server now sees
your address. It happens when the first server is turned off; see
[double hop](case:double-hop-vpn-android).

On networks you do not control the block matters most. For a route that depends on the network,
see [home Wi-Fi direct, public Wi-Fi through VPN](case:vpn-off-home-wifi-on-public-wifi-android).
