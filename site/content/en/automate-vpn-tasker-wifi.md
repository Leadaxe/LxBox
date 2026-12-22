---
title: Turn a VPN on and off with Tasker or MacroDroid on Android
desc: How to disable a VPN on home Wi-Fi and enable it elsewhere with Tasker or MacroDroid: the L×Box plugin, intents, events and typical failures.
card: Commands and events for Tasker and MacroDroid: VPN by Wi-Fi, by app, on an error.
route: home Wi-Fi connected → macro → L×Box: Stop VPN | home Wi-Fi lost → macro → L×Box: Start VPN
topic: setup
kind: case
order: 640
date: 2026-12-22
related: vpn-off-home-wifi-on-public-wifi-android, vpn-drops-traffic-leak-android, auto-switch-vpn-servers
---
# How do I disable my VPN on home Wi-Fi with Tasker or MacroDroid?

L×Box accepts commands from automation apps. You create a macro with a Wi-Fi trigger and
choose **L×Box: Stop VPN** or **L×Box: Start VPN** as its action. The plugin works in Tasker
and in MacroDroid. If all you want is a direct route at home, there is also a way without
automation, and the VPN stays on.

## Macro or rule by Wi-Fi

| | Macro turns the VPN off | L×Box rule by Wi-Fi |
|---|---|---|
| VPN at home | off | on, sites go direct |
| Tailscale nodes and other private networks in L×Box | unavailable at home | available |
| Ad list and other rules | do not work at home | work |
| Extra app | Tasker or MacroDroid | not needed |

The rule is described in
[direct at home, VPN on public Wi-Fi](case:vpn-off-home-wifi-on-public-wifi-android). Choose a
macro when another VPN app needs the slot at home, or when the trigger is not a network: an
app, a time, a Bluetooth device.

## Prepare L×Box

1. Press **Start** in L×Box once and accept the Android request. Automation cannot accept it
   for you.
2. Open **App Settings → Automation** and turn on **Accept automation commands**.
3. Read the dialog **Enable command receiver?** and confirm.

While this switch is on, any app on the phone can send commands to L×Box. If you stop using
automation, turn it off. The tab is described in
[the advanced guide](https://github.com/Leadaxe/LxBox/blob/main/docs/ADVANCED_USER_GUIDE.md#automation-opens-the-vpn-to-commands-from-other-apps).

## MacroDroid: off at home, on elsewhere

1. Create a macro with the trigger
   [Wifi State Change](https://wiki.macrodroid.com/wiki/index.php?title=Trigger%3A_Wifi_State_Change),
   option **Connected to network**, and choose your home network.
2. Add an action: **Tasker/Locale plugin → L×Box: Stop VPN**.
3. Create a second macro with the option **Disconnected from network** for the same network and
   the action **L×Box: Start VPN**.

## Tasker: the same

1. Create a profile with the state **Wifi Connected** and enter the name of your home network.
2. Add a task with the action **Plugin → L×Box: Stop VPN**.
3. Add an [exit task](https://tasker.joaoapps.com/userguide/en/activity_main.html) with
   **L×Box: Start VPN** to the profile. It runs when the phone leaves the network.

**L×Box: Toggle VPN** reverses the current state. For Wi-Fi, use the separate Start and Stop:
they give the same result however many times they run.

## Commands without the plugin

An app that can send an Android broadcast can control L×Box too. In Tasker this is
[Send Intent](https://tasker.joaoapps.com/userguide/en/intents.html). Set the target to
**Broadcast Receiver** and enter the action:

```
com.leadaxe.lxbox.START_VPN
com.leadaxe.lxbox.STOP_VPN
com.leadaxe.lxbox.TOGGLE_VPN
```

**L×Box: Custom…** in the plugin list offers more: switch the server, change the group,
refresh subscriptions, test the group. All commands and their parameters are in
[the automation reference](https://github.com/Leadaxe/LxBox/blob/main/docs/AUTOMATION.md).

## VPN status in a macro

- The plugin has a condition **VPN is up**. The automation app asks for it from time to time, so
  the reaction is not instant.
- L×Box can send events by itself. Turn on **Lifecycle** in the outbound events section, and
  your macro will receive `com.leadaxe.lxbox.event.VPN_CONNECTED`, `VPN_DISCONNECTED` and
  `VPN_ERROR`. All event categories are off by default.

A useful macro: on `VPN_ERROR`, show a notification with the text of the error.

## How to check

1. Run the macro by hand. The VPN status in L×Box should change.
2. Turn Wi-Fi off and on, and wait for the macro to run.
3. If the macro ran and the VPN did not change, check **Accept automation commands** first. Then
   check that the intent goes to a **Broadcast Receiver** and that its action has no typos.
4. Commands from **L×Box: Custom…** leave a line with `ok` or `ERROR` in the L×Box log. Filter it
   by `automation`. Start, Stop and Toggle do not appear there.

## Limits and common mistakes

**The macro does not see the network.** Android ties Wi-Fi data to
[location and nearby-device permissions](https://developer.android.com/develop/connectivity/wifi/wifi-permissions).
MacroDroid needs the location permission and location switched on for this trigger.

**Start and Stop work, other commands do not.** Only Start, Stop and Toggle work with the
L×Box window closed. For the rest, and for events, keep the app open or leave it with the Home
button, without swiping it away.

**The internet disappeared after Stop VPN.** Android's **Block connections without VPN** is on.
It holds the traffic while the VPN is off, as
[this article explains](case:vpn-drops-traffic-leak-android). Use the rule by Wi-Fi instead of
a macro.

**A macro is more than you need.** L×Box has a Quick Settings tile and
[other ways to connect without opening the app](guide:quick-connect-the-vpn-turns-on-without-opening-the-app).
