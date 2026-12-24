---
title: VPN and Tailscale battery drain on Android: what to set
desc: A VPN or Tailscale drains the battery on Android? What to turn off in L×Box first, what each setting costs you, and how to compare results on your phone.
card: Which settings reduce the work of a VPN in the background and what you give up for each.
route: screen off → fewer checks → tunnels asleep → less work
topic: stability
kind: article
order: 740
date: 2026-12-22
related: vpn-drops-traffic-leak-android, auto-switch-vpn-servers, tailscale-exit-node-android
---
# Why does a VPN or Tailscale drain the battery on Android, and what can I set?

All traffic passes through the VPN app, so it works whenever the phone uses the network. Server
checks and tunnels kept open add to that. In L×Box you can remove the extra checks at no cost to
notifications. Stopping the tunnel with the screen off saves more work, but messages then arrive
late. We have no battery measurements, so this article has no percentages.

## First, see what the phone says

1. Open the battery usage list in Android settings; phone makers name it differently. For general
   steps, not about VPN, see [Google's battery page](https://support.google.com/android/answer/7664692).
2. Compare two similar nights: one with the VPN on, one with it off. Use the same network, because
   weak mobile signal drains the battery too.
3. Change one setting at a time. Otherwise you will not know which one helped.

## Settings that do not affect notifications

**Fewer server checks.** A direction with **Include auto (urltest)** tests its servers every 15
minutes while traffic goes through it. Open **Routing → Directions**, tap the direction and raise
**Interval**. A narrower server filter helps as well: ten servers mean fewer requests than two
hundred. How the choice works is in
[Automatic server switching](case:auto-switch-vpn-servers).

**No ping of the whole list on connect.** Turn off **Auto-ping after connect** in
[App Settings → General](guide:general-controls-vpn-startup-and-update-checks). It is on by default
and tests every server of the current direction.

**Idle WireGuard tunnels asleep.** In **VPN Settings → Core → WireGuard** keep
[the defaults](guide:wireguard-puts-idle-wireguard-tunnels-to-sleep): **Suspend idle tunnels** at 30
seconds, **Suspend active-route tunnels** at 5 minutes, **Lazy tunnel build** on. If you changed
them, put them back.

**MASQUE closed when idle.** In **VPN Settings → Core → QUIC** set **MASQUE idle timeout** to 5
minutes. [It is off by default](guide:quic-closes-idle-masque-tunnels).

**Logs off.** Detailed core logs are for finding a fault. Return **Log level** to `warn` after that.

**Memory limit on Auto.** A limit close to what the core really uses
[makes it clean memory constantly](guide:memory-limit-is-a-threshold-for-the-cores-own-memory), and
the phone gets warm.

## The setting that costs you messages

**Tunnel sleep mode** is in **VPN Settings → System → Optimization** and applies from the next
connection.

| Mode | When the tunnel stops | What you lose |
|---|---|---|
| **Never sleep (recommended)** | Never | Nothing; this is the default |
| **Lazy sleep** | In deep [Doze](https://developer.android.com/training/monitoring-device-state/doze-standby), when the phone lies still for a long time | Network through the VPN until the phone leaves Doze |
| **Aggressive battery saving** | Every time the screen goes off | Notifications, calls and sync until the screen is on |

Start with **Lazy sleep**. The
[guide](guide:tunnel-sleep-mode-pauses-the-whole-tunnel-on-a-screen-event) describes all three modes.

## If Tailscale is the one that drains

Tailscale has [a page about battery drain](https://tailscale.com/docs/reference/troubleshooting/mobile/battery-drains).
It calls this a known issue and most often links it to a phone that sends all its traffic through an
exit node. For a Tailscale node in L×Box:

- Leave **Exit node** empty if you only need your own devices. When you do need one, see
  [Tailscale exit node](case:tailscale-exit-node-android).
- Turn the node off when you do not use it: **Node enabled** on its **Network** tab. The VPN itself
  keeps running, and
  [the node stays off](guide:a-tailscale-node-adds-the-phone-to-your-tailscale-network) until you turn
  it on or stop the VPN.

## How to check

- Repeat the same night with one setting changed and compare the numbers in Android.
- Send yourself a message with the screen off. If it arrives late, return to **Never sleep**.
- After half an hour with the screen off, open a site. The first page may take longer: a sleeping
  tunnel has to wake up.

## Limits and common mistakes

**Lifting the battery restriction does not save power.** The **Battery optimization** row in **App
Settings → Diagnostics** keeps Android from stopping the VPN. Do not take it away to save power, or
the VPN [may drop](case:vpn-drops-traffic-leak-android).

**One night proves little.** App updates, a weak signal and photo backup change the result.

**An app that does not need the VPN** can go past it: put it on the **Deny-list** in **Routing →
Tunnel apps**. Its traffic then does not pass through L×Box.

## If the VPN still drains the phone

Write to [L×Box issues](https://github.com/Leadaxe/LxBox/issues). Name the model, the Android version, the protocols you use, the
number of servers and the figures from the battery screen.
