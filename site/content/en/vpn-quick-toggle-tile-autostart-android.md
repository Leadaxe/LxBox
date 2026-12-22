---
title: Turn a VPN on without opening the app: Android tile, autostart
desc: Turn the VPN on and off from Android quick settings, the app icon or the notification, start it after a reboot, and choose between autostart and Always-on.
card: A tile in the shade, a shortcut on the icon, buttons in the notification and start after a reboot. What to pick for your habit.
route: Quick Settings tile → VPN on|Phone restart → VPN on
topic: availability
kind: article
order: 1010
date: 2026-12-22
related: automate-vpn-tasker-wifi, vpn-drops-traffic-leak-android, vpn-battery-drain-android
---
# How do I turn the VPN on and off without opening the app on Android?

Add the [L×Box](https://github.com/Leadaxe/LxBox) tile to the quick settings panel. One tap turns the
VPN on with your current servers and rules, another tap turns it off. If you want the VPN after each
restart of the phone, turn on **Auto-start on boot** or Android's own Always-on VPN.

## What to choose

| You want | Use |
|---|---|
| One tap from any screen | Quick Settings tile |
| A switch on the home screen | long press on the L×Box icon |
| To stop or restart a running VPN | buttons in the notification |
| The VPN after a reboot | **Auto-start on boot** |
| The system to keep the VPN on | Always-on VPN in Android settings |
| The VPN by Wi-Fi network or by time | [Tasker or MacroDroid](case:automate-vpn-tasker-wifi) |

## Add the tile

1. In L×Box open **App Settings → General → Quick connect**.
2. In the **Quick Settings tile** row press **Add**. On Android 13 and newer the system asks for a
   confirmation. On older versions the app shows how to do it by hand.
3. By hand: pull the shade down twice, press the pencil and drag the L×Box tile up. Google shows it
   [in its help](https://support.google.com/android/answer/9083864).
4. Tap the tile. The first time it opens the app, because Android has to ask for the VPN permission.
   After that the app stays closed.

The tile starts the last built config. Changes you make in the settings reach the VPN at the next start.

## The icon and the notification

**Icon.** Hold a finger on the L×Box icon. The menu has **Connect** or **Disconnect**, depending on the
state. This works on Android 11 and newer. You can drag the item to the home screen as a separate icon
if your launcher supports it.

**Notification.** While the VPN is on, the notification shows the active server or group and has
**Stop** and **🔄 Restart**. With a Tailscale node that allows Taildrop there is also **📋 Send** for
[sending text to a computer](case:send-files-phone-computer-tailscale-taildrop). Choose the buttons in
**App Settings → General → Quick connect**.

## Start after a reboot

There are two ways, and they do different things.

**In the app.** Turn on **App Settings → General → Auto-start on boot**. It is off by default. L×Box
brings the VPN up after the phone boots. If you later stop the VPN, it stays off.

**In Android.** Open the system VPN settings, press the gear next to L×Box and turn on **Always-on
VPN**. Android then [starts the VPN at boot and keeps it running](https://developer.android.com/develop/connectivity/vpn).
Next to it is **Block connections without VPN**: with it on, traffic does not leave the phone while the
VPN is off. The path to this screen depends on the phone;
[Google describes it here](https://support.google.com/android/answer/9089766).

If your main worry is traffic leaving past the VPN when it drops, read
[what to do about leaks on disconnect](case:vpn-drops-traffic-leak-android). It covers the block switch
in detail.

## How to check

- Close L×Box, lock and unlock the phone, tap the tile. The key icon appears in the status bar.
- Open [browserleaks.com/ip](https://browserleaks.com/ip). The page shows the address of your server.
- Restart the phone and unlock it. Do not open L×Box. The notification should appear by itself.

## Limits and common mistakes

- **The VPN does not start after a reboot.** Open **App Settings → Diagnostics** and look at the
  battery optimization row. Some phones stop background apps;
  [dontkillmyapp.com](https://dontkillmyapp.com/) has the steps by manufacturer.
- **The tile opens the app instead of connecting.** Android has no VPN permission for L×Box. This
  happens on the first start and after another VPN app was used. Confirm the request once.
- **Another VPN app turns L×Box off.** Android runs one VPN at a time, and Always-on belongs to one app.
  Turn it off in the other app.
- **With the block switch on, some apps have no internet.** These are the apps you excluded from the
  VPN. Turn the block off or remove them from the list:
  [choosing apps for the VPN](case:split-tunneling-android).
- **The notification disappeared.** On Android 14 and newer it can be swiped away. L×Box 2.26.0 and
  newer shows it again at once.
- **There is no speed in the notification.** It shows the server name only. Speed is on the main screen.
- **The tile connects through the wrong server.** The tile has no server choice. It uses the one chosen
  in the app.

All the switches are listed in the guide:
[quick connect](guide:quick-connect-the-vpn-turns-on-without-opening-the-app) and
[startup settings](guide:general-controls-vpn-startup-and-update-checks).
