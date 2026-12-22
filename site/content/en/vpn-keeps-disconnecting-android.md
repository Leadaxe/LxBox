---
title: VPN keeps disconnecting on Android: battery, Always-on, slot
desc: Why Android stops a VPN app in the background, which battery and autostart settings to change, and how L×Box brings the tunnel back after a stop.
card: Battery settings, Always-on, a second VPN app: how to find what stops the tunnel.
route: phone → L×Box keeps running → your server → site | phone → firmware stops L×Box → tunnel is down
topic: stability
kind: case
order: 600
date: 2026-12-22
related: vpn-drops-traffic-leak-android, mtu-mobile-network, auto-switch-vpn-servers
---
# Why does my VPN keep disconnecting on Android?

Usually one of three things is behind it: the phone's battery saver stopped the app, another
VPN app took its place, or the tunnel is up and the server does not answer. Start with the
L×Box status at the moment of the failure. It tells you which of the three you have.

## Find your case

| What you see | What happened | Where to go |
|---|---|---|
| VPN is off, you did not touch it | the firmware stopped the process | the four settings below |
| `Another VPN app took the system VPN slot` | a different VPN app started | "Another VPN app" below |
| VPN is on, no site opens | the server or the network is at fault | "Connected, but no internet" below |
| VPN is on, notifications arrive only after you unlock | Tunnel sleep mode is on | "Pauses with the screen off" below |

## Four settings that keep the VPN running

Xiaomi, Samsung, Oppo and Huawei phones add their own battery rules on top of Android. The site
[dontkillmyapp.com](https://dontkillmyapp.com/) has instructions for each manufacturer. In
L×Box, check these four places:

1. **App Settings → Diagnostics → Battery optimization**. The row should be green. If it is
   red, tap it and accept the system prompt.
2. **App Settings → Diagnostics → App info (OEM power settings)**. Open the battery section
   there and remove the restrictions. On Xiaomi, also allow Autostart.
3. Open the recent apps screen and lock L×Box, if your phone has such a lock.
4. **VPN Settings → Mode → Keep VPN on exit**. It is on by default. When it is off, swiping
   the app away stops the VPN.

The **Notifications** row on the same Diagnostics tab matters too. Without that permission
Android may restrict the VPN service. The guide describes
[every row of this tab](guide:diagnostics-shows-android-permissions-and-turns-on-debugging).

## What L×Box does when the process is killed

Since [version 2.23.1](https://github.com/Leadaxe/LxBox/releases/tag/v2.23.1) L×Box starts the
tunnel again after the system kills its process. A timer checks every two minutes whether the
VPN should be running. The timer does not wake a sleeping phone, so the check may wait until
you pick the phone up. After two automatic restarts within five minutes L×Box stops trying and
posts a notification. A **Stop** you pressed yourself is never undone.

## Turn on Always-on VPN

Android can [start a VPN at boot and keep it running](https://developer.android.com/develop/connectivity/vpn).
Open the VPN section of the phone's settings, tap the gear next to L×Box and turn on
**Always-on VPN**. The switch **Block connections without VPN** next to it leaves apps with no
network while the tunnel is down. Read about it in
[what happens to traffic when a VPN drops](case:vpn-drops-traffic-leak-android) before you
turn it on.

If you only need the VPN to come up after a reboot, use **Auto-start on boot** in the
[General settings](guide:general-controls-vpn-startup-and-update-checks). It is off by default.

## Another VPN app

Android runs one VPN app at a time. Starting a second one stops the first. If the other app
has Always-on enabled, it can take the slot back without any action from you. Turn Always-on
off for that app. If you need both networks, put them
[inside one app](case:two-vpns-at-once-android).

## Connected, but no internet

- **The server stopped answering.** Let an auto group
  [switch to a live server](case:auto-switch-vpn-servers).
- **Some pages open and others hang, mostly on mobile data.**
  [Lower the MTU](case:mtu-mobile-network).
- **It started after you turned IPv6 on.** Turn off **Enable IPv6** in VPN Settings → Core →
  TUN.
- **Connections break when you leave home.** The phone moves from Wi-Fi to mobile data, and
  L×Box closes the connections tied to the old network. Apps open new ones. A call or a
  download may be cut at that moment.

## Pauses with the screen off

**Tunnel sleep mode** pauses the whole tunnel. With **Aggressive battery saving** it does so
every time the screen turns off, and messages, calls and sync wait until you unlock the phone.
Choose **Never sleep (recommended)** and reconnect. The three options are
[compared in the guide](guide:tunnel-sleep-mode-pauses-the-whole-tunnel-on-a-screen-event).

## How to check

1. Connect, lock the phone and leave it for an hour.
2. Unlock it and look at the L×Box home screen. The VPN should still be on.
3. If it is off, open the **Crashes** section of the Debug screen. An empty list means no
   core crash was recorded, so look at the phone's battery settings again.

## Limits and common mistakes

**The notification disappeared, so the VPN must be off.** Android 14 and later let you swipe it
away. The tunnel keeps working, and L×Box shows the notification again.

**The VPN restarts when I change settings.** Look at **Auto-restart VPN on settings change**.
While it is on, changing a setting stops the VPN for a few seconds and closes all connections.

**The four settings are right, but the VPN still stops.** Compare the stop reason with the
[common problems table](guide:common-problems-symptom-cause-action).
