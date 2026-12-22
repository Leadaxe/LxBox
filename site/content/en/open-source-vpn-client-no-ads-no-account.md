---
title: Open source VPN client for Android: no ads, no account
desc: What L×Box knows about you: no ads, trackers or account, a statistics choice at first run, a device ID for the subscription panel, where to install it.
card: What the app sends, to whom, how to turn it off, and how to verify it yourself.
route: phone → L×Box → your own server | L×Box → no account, no ads, no trackers
topic: security
kind: article
order: 950
date: 2026-12-22
related: vpn-drops-traffic-leak-android, dns-leak-android-vpn, free-vpn-android-without-server
---
# Is there an open source VPN client for Android with no ads and no account?

L×Box is one. It is free, has no ads, trackers or third-party analytics, and does not ask you to
register. The code is open under
[GPL-3.0](https://github.com/Leadaxe/LxBox/blob/main/LICENSE). You bring the server yourself: a
subscription, a link or your own machine. The developer runs no servers that carry your traffic. The
app does send a few things of its own; the main ones are listed below with their switches.

## What L×Box sends and to whom

| What | To whom | How to turn it off |
|---|---|---|
| Your traffic | the server you added | choose the route in the rules |
| Usage statistics, at most once a day, if you agreed | the developer's statistics server | App Settings → General |
| A device identifier with subscription downloads | the owner of the subscription panel | App Settings → Subscriptions → **Send HWID** |
| Update check, at most once in 24 hours | GitHub | [App Settings → General](guide:general-controls-vpn-startup-and-update-checks) |
| A request for the support feed, donation options and the public-server list | GitHub | no switch is given in the privacy policy |

The full list, with the requests you start yourself, is in
[the privacy policy](https://github.com/Leadaxe/LxBox/blob/main/docs/PRIVACY_POLICY.md).

## Usage statistics: your choice at first run

At the first start L×Box asks once, in a window called **Help improve L×Box**. The box **Share
anonymous usage statistics** is ticked in the Google Play and GitHub versions and unticked in the
F-Droid version. Leave the window with Back, and statistics stay off.

A summary holds the app version and where it was installed from, the Android version, the languages and
the region from the phone settings, the install date, the days the VPN was on, the features in use and
the failures. It never holds server addresses, domains, subscription links, rule values, Wi-Fi names, app package
names or keys. The random ID is not derived from the device.

To change the choice later, open **App Settings → General → Usage statistics**:

- **Share usage statistics** turns them on and off;
- **See what is sent** shows the data itself;
- **Send only through the VPN or proxy** is on: the server then sees the address of your VPN
  server, unless your own rules send this request out directly;
- **Delete my data** erases what was sent. Tap it before you turn statistics off.

## Device identifier for the panel

Some subscription panels limit the number of devices. For them L×Box sends headers with the
download: a random identifier, the system, its version and the phone model. The setting is on by
default. The panel's owner sees them, not the developer.

1. Open [App Settings → Subscriptions](guide:subscriptions-sets-when-subscriptions-download-and-which-client-fetches-them).
2. Turn **Send HWID** off, or tap **Regenerate** for a new identifier.
3. To change it for one subscription, open its **Settings** tab and set the identity to Custom.

With the identifier off, some panels return a placeholder instead of servers. If the list is empty
after the change, turn it back on for that subscription.

## Nothing listens on the phone by default

A local proxy open on the phone can be found by any other app. In the default mode L×Box works as a
tunnel and opens no SOCKS5 or HTTP proxy on `localhost`. The debug interface is off until you turn it
on, and then it asks for a token. Commands from automation apps are not accepted until you allow
them. The details are in
[the security document](https://github.com/Leadaxe/LxBox/blob/main/docs/SECURITY.md).

If you need a proxy for other devices, you
[switch the operating mode](guide:operating-mode-tunnel-local-proxy-or-both) yourself.

## Where to install

- [Google Play](https://play.google.com/store/apps/details?id=com.leadaxe.lxbox): updates come from
  the store.
- [F-Droid](https://f-droid.org/en/packages/com.leadaxe.lxbox/): F-Droid builds the app from source,
  compares the result with the developer's APK and publishes it if they match. This is a
  [reproducible build](https://f-droid.org/docs/Reproducible_Builds/).
- [GitHub](https://github.com/Leadaxe/LxBox/releases): the APK of each release.

Android 7.0 or newer is required.

## How to check it yourself

1. Open [the Exodus Privacy report](https://reports.exodus-privacy.eu.org/en/reports/com.leadaxe.lxbox/latest/).
   Exodus looks for the code of known trackers in the APK. In version 2.26.2 from F-Droid it found
   none.
2. Read [the source code](https://github.com/Leadaxe/LxBox).
3. Tap **See what is sent** and compare it with the policy.

## Limits and common mistakes

**The app is private, but your server sees traffic.** The owner of the VPN server sees where you
connect, as with every VPN. Choose a server you trust, or
[add WARP if you have none](case:free-vpn-android-without-server).

**DNS is separate from the tunnel.** By default queries go encrypted to public resolvers:
[how to check for a DNS leak](case:dns-leak-android-vpn).

**Location permission looks odd.** L×Box needs it only to read the name of the Wi-Fi network for
rules such as "at home, go direct". Android ties the network name to this permission.

**Keys are stored without extra encryption.** Server keys lie in the app's private storage, which
other apps cannot read. A backup or a debug dump contains them, so do not post those files publicly.

**When the VPN is off, nothing is protected.** Android can
[hold traffic until the tunnel is back](case:vpn-drops-traffic-leak-android).
