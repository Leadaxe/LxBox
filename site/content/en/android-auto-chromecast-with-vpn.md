---
title: Android Auto and Chromecast with a VPN on
desc: Android Auto or Chromecast stops working when a VPN is on? What to try in L×Box, from a deny-list to the home network range, and what we have not tested.
card: What you can try today when the car or the TV does not see a phone with a VPN on.
route: Android Auto → car | cast → TV in the home network | other apps → VPN
topic: flexibility
kind: article
order: 710
date: 2026-12-22
related: banking-app-direct-rest-vpn-android, vpn-off-home-wifi-on-public-wifi-android, vpn-android-tv-setup-from-phone
---
# Why do Android Auto and Chromecast stop working with a VPN, and what can I do?

Both talk to a device next to you: a car or a TV. A VPN changes the phone's network, and that
connection can fail. In L×Box you can take the app out of the tunnel or keep the home network
outside it. We have not tested Android Auto or Chromecast with L×Box. The steps below use settings
that exist, but we cannot promise the result in your car or with your TV.

## Find out whether the VPN is the cause

1. Stop the VPN in L×Box and connect the car or the TV again.
2. If it still fails, the cause is elsewhere. Google has a page for
   [Android Auto problems](https://support.google.com/androidauto/answer/6348190) and one for
   [casting](https://support.google.com/chromecast/answer/3249268).
3. If it works without the VPN, go on.

Google's casting page itself advises disconnecting from VPNs and proxy servers. For Android Auto
there is a [long thread in Google's community](https://support.google.com/androidauto/thread/84100312?hl=en)
about a VPN and the wireless connection.

## Android Auto: take it out of the tunnel

1. Open **Routing → Tunnel apps** and choose **Deny-list**.
2. In the app picker tap **⋮ → Show system apps** and find **Android Auto**, package
   [`com.google.android.projection.gearhead`](https://play.google.com/store/apps/details?id=com.google.android.projection.gearhead).
3. Restart the VPN. Android reads the list when the tunnel is created.
4. Connect to the car.

Apps from the [deny-list](guide:1-tunnel-apps-decides-which-apps-enter-lbox) use the network as if
there were no VPN. Maps and music keep going through the tunnel unless you add them too.

Still failing on a wireless connection? Try a USB cable: it does not depend on the Wi-Fi link
between the phone and the car. The last resort is to stop the VPN for the trip.

## Chromecast: keep the home network outside the tunnel

First check that the phone and the Chromecast are on the same Wi-Fi network. Then choose one way.

**By app.** Add the app you cast from to the same **Deny-list**. All of its traffic then goes
without the VPN, the internet part included.

**By address.** Open **VPN Settings → Core → TUN** and find the field with address ranges that skip
the tunnel. Its suggestions include `192.168.0.0/16` for a home network. Add the range of your
network and restart the VPN completely. The
[TUN section](guide:tun-sets-the-addresses-and-parameters-of-the-virtual-interface) of the guide
describes the field. Rules and statistics do not see traffic to these addresses.

**By rule.** In **Routing → Presets** find **Private IPs** and add it to your rules with `direct` as
the exit. Traffic still enters L×Box and leaves it straight to the home network, so you can see it in
[Statistics](guide:statistics-shows-which-servers-a-connection-went-through).

If you watch at home only, you may not need the VPN there at all:
[turn it off on home Wi-Fi](case:vpn-off-home-wifi-on-public-wifi-android).

## How to check

- With the VPN on, open the cast menu in the app. The TV should be in the list.
- Start a video and wait a minute.
- Open an IP page in an app that is not on the deny-list. It should show the server's address: the
  VPN still works for the rest.
- For the car, disconnect and connect again. One successful start does not prove the next one.

## Limits and common mistakes

**The list was changed, but nothing happened.** Both the deny-list and the address field take effect
after the VPN restarts.

**The app has no network at all.** Android's **Block connections without VPN** also applies to apps
outside the tunnel, as the
[Android documentation](https://developer.android.com/develop/connectivity/vpn) says. Turn it off if
you use a deny-list.

**An app may react to the VPN itself.** An app outside the tunnel can still notice that the phone
has an active VPN. In that case a list of exceptions does not help.

**The TV does not get your VPN.** The phone's tunnel serves the phone's apps. For a TV on Android
there is [a separate installation](case:vpn-android-tv-setup-from-phone).

**You use the home network through the VPN.** If `192.168.x.x` is reached through a server or
Tailscale, do not put that range in the address field.

## If the steps did not help

Write to [L×Box issues](https://github.com/Leadaxe/LxBox/issues). Name the phone, the Android version, the car or the TV, the
connection type (cable or wireless) and what helped or did not.
