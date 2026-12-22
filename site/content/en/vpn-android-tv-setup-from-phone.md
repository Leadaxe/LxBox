---
title: VPN on Android TV: VLESS or WireGuard, set up from a phone by QR
desc: How to set up a VPN on Android TV without typing with the remote: L×Box on the phone scans a QR code on the TV and sends servers and rules over Wi-Fi.
card: The TV shows a QR code, the phone scans it and sends servers and rules. Nothing is typed with the remote.
route: phone → home Wi-Fi → Android TV | Android TV → your servers → internet
topic: setup
kind: case
order: 230
date: 2026-12-22
related: free-vpn-android-without-server, android-one-vpn-three-networks, vless-over-warp-android
---
# How do I set up a VPN on Android TV without typing with the remote?

The VPN on your phone works. The TV needs the same one, and a server link is a few hundred
characters long. A TV has no camera to scan a code with, and usually no file manager to open a
file from.

L×Box turns the direction around. The TV shows the QR code, and the phone, which has a camera,
scans it and sends its settings over the home Wi-Fi.

## What you get

L×Box on the TV with the same subscriptions, servers and routing rules as on the phone. After
the transfer the TV works by itself: it connects to your servers directly, and the phone can
leave the house.

## Before you start

- Both devices run L×Box: the app is on
  [Google Play](https://play.google.com/store/apps/details?id=com.leadaxe.lxbox),
  [F-Droid](https://f-droid.org/packages/com.leadaxe.lxbox/) and
  [GitHub](https://github.com/Leadaxe/LxBox/releases/latest). Install the current version on
  both; the transfer appeared in
  [v2.25.16](https://github.com/Leadaxe/LxBox/releases/tag/v2.25.16).
- Both are on the same network. A TV on the cable and a phone on the Wi-Fi of the same router
  will normally do. A guest Wi-Fi often keeps devices from seeing each other.

## Steps in L×Box

**On the TV.**

1. Open L×Box. On an empty home screen choose **Receive from phone**. If the app already has
   servers, the same item is in **Backup & restore**.
2. Choose **Show code**. The screen shows a QR code, the device name, the address and the time
   left. A code lives 10 minutes; **New code** makes another.

**On the phone.**

3. Open **App Settings → General → Backup & restore**.
4. In the **Export** card tick what to send. **Server lists** and **Routing** are the two that
   make the TV work like the phone.
5. Tap **Send to TV**, then **Scan code**, and point the camera at the TV.
6. Confirm `Send to <TV name>?`. The phone answers
   `Sent. Confirm the restore on the TV.`

**On the TV again.**

7. The **Import backup** window opens. Choose the categories and **Merge with existing
   (recommended)** or **Replace all**, which erases what the TV had.
8. Apply, then choose **Restart now** if the app offers it.
9. Press **Start** on the home screen. Android asks once for permission to create a
   [VPN connection](https://developer.android.com/develop/connectivity/vpn).

## How to check

- The home screen of the TV lists the same servers as the phone.
- Start the VPN and open **Statistics**, then play something in the TV app you did this for.
  Tap its connection: the server it goes through is named there.
- If a video app should go directly and the rest through the VPN, that is
  [a rule](guide:3-rules-sets-exceptions-and-the-default-exit). It is easier to make it on the
  phone and send the settings again.

## Is it safe to send servers this way?

The settings travel over your local network, with no cloud in between. They are encrypted with a
one-time key that exists only in the QR code, so another device on the same Wi-Fi cannot read
them. A code works for one transfer. After five attempts with a wrong code the TV closes it.

The phone's own VPN can stay on: L×Box sends the settings past its tunnel.

## Limits and common mistakes

**`Cannot reach the TV…`** The devices are on different networks, or the router isolates them.
Move both to the main Wi-Fi.

**`The code has expired or was already used…`** Choose **New code** on the TV and scan again.

**There is no Send to TV item.** It is shown only on a device with a camera. The receiving item
is shown only on a TV.

**Only settings are sent.** The TV downloads subscriptions and rule lists by itself, so it needs
the internet right after the transfer.

**Personal keys on two devices.** A subscription can usually be used on both. A WireGuard server
tells clients apart by key, so give the TV [a config of its own](https://www.wireguard.com/quickstart/).
A one-time Tailscale key spent by the phone will not sign the TV in: make
[a new one](https://tailscale.com/docs/features/access-control/auth-keys).

**The remote.** The transfer screens and the import window are made for the arrows. Behaviour
has been checked on a TV emulator, and TVs differ; if a button cannot be reached on yours,
[tell us the model](https://github.com/Leadaxe/LxBox/issues).

## If the TV cannot run the app

If its network settings accept a proxy, the TV can use the phone's tunnel over the local network.
The phone then has to stay at home and switched on. The guide has the recipe:
[share the VPN over Wi-Fi](guide:share-the-vpn-with-other-devices-over-wi-fi).

The transfer itself is described in
[Set up a TV from your phone](guide:set-up-a-tv-from-your-phone). No server to send yet? Start
with [a free WARP account](case:free-vpn-android-without-server).
