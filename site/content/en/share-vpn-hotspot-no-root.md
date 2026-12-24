---
title: How to share a phone VPN over hotspot or Wi-Fi without root
desc: Share a VPN over an Android hotspot with no root: L×Box opens a proxy with a password, a laptop or second phone uses it. What works and what does not.
card: The phone opens a proxy with a password, and a laptop or second phone goes out through its VPN. No root, with clear limits.
route: laptop or second phone → proxy on the phone → L×Box → your server → internet
topic: availability
kind: article
order: 530
date: 2026-12-22
related: vpn-android-tv-setup-from-phone, vpn-off-home-wifi-on-public-wifi-android, android-one-vpn-three-networks
---
# How do I share my phone's VPN over a hotspot without root?

Share it as a proxy. L×Box on Android can open a proxy port with a password for the local network. A
laptop or a second phone enters the phone's address in its proxy settings and goes out through the
same VPN. Root is not needed, and nothing is installed on the second device.

The limit comes with the method: only programs that use a proxy go through the VPN. An ordinary
hotspot, with nothing set on the client, sends its clients past the VPN.

## Set up the phone

1. Turn on the [hotspot](https://support.google.com/android/answer/9059108), or connect both devices to
   the same home Wi-Fi.
2. In L×Box open **VPN Settings → Mode** and choose **VPN + Proxy**. The tunnel keeps working for the
   phone, and the proxy opens next to it. The other choice, **Proxy**, opens only the port and leaves
   Android's VPN slot free. The modes are compared
   [in the guide](guide:operating-mode-tunnel-local-proxy-or-both).
3. In **Local proxy** set:

| Option | Value | Why |
|---|---|---|
| Local proxy protocol | Mixed | HTTP and SOCKS5 on one port |
| Listen address | `0.0.0.0` | Makes the port visible to other devices |
| Listen port | `2080` | The default; 1024 to 65535 are allowed |
| Require auth | on | Cannot be turned off with this address |

4. Note **Proxy username** and **Proxy password**. The app creates the password itself.
5. Start the VPN.
6. Find the phone's address. On home Wi-Fi it is in Android Settings → Wi-Fi → the current network. On
   a hotspot it is the address the client shows as its gateway or router.

## Set up the second device

- **Android.** Open the Wi-Fi network, choose to modify it, set Proxy to manual, enter the phone's
  address and the port.
- **Windows.** Use the manual proxy in
  [Windows network settings](https://support.microsoft.com/en-us/windows/use-a-proxy-server-in-windows-03096c53-0554-4ffe-b6ab-8b1deee8dae1).
- **Mac.** Use [Proxies in the network settings](https://support.apple.com/guide/mac-help/change-proxy-settings-on-mac-mchlp2591/mac).
  There is a field for the username and password.
- **One browser only.** Enter the proxy in the browser if it has its own proxy settings.

When the device or browser asks for a login, enter the username and password from step 4.

## How to check

1. On the second device open a page that shows your IP. It should be the address of your VPN server.
2. Turn the proxy off on that device and reload the page. The address changes to the carrier's or the
   home provider's.
3. If the page does not open, check the phone's address first. It can change after reconnecting.

Your routing rules apply to these connections too. With the INBOUND condition in a rule, guests from
the proxy can go to a separate Direction. The full recipe is
[in the guide](guide:share-the-vpn-with-other-devices-over-wi-fi).

## Limits and common mistakes

- **Not all traffic is covered.** Browsers and part of the apps follow the system proxy. Games,
  messengers and everything that ignores it go out directly.
- **A TV or console with no proxy field cannot use this.** On Android TV, install L×Box on the TV
  itself and [send the settings from the phone](case:vpn-android-tv-setup-from-phone).
- **Listen address is still `127.0.0.1`.** Then only the phone itself can reach the port.
- **A café or hotel network.** Do not open the proxy there: everyone in that network sees the port.
- **The phone's address does not work from outside.** Both devices have to be in one local network.
- **You need the whole hotspot in the VPN today.** The open-source
  [VPN Hotspot](https://github.com/Mygod/VPNHotspot) does that, and its page states that root is
  required.

## If the device does not connect

Write to [L×Box issues](https://github.com/Leadaxe/LxBox/issues). Name the device you connect, whether it
has a proxy field, and what its screen shows.
