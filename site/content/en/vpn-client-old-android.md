---
title: VPN client for old Android: version 7.0, APK and F-Droid
desc: L×Box installs on Android 7.0 and newer. Which APK to take for an old phone, what to set for Android 7 and little memory, and what needs a newer version.
card: Which file to install on an old phone, two settings for Android 7, and what will not work there.
route: old phone → APK or F-Droid → L×Box → your server
topic: availability
kind: article
order: 730
date: 2026-12-22
related: sing-box-android-import-config, migrate-from-other-clients, vpn-android-tv-setup-from-phone
---
# Is there a VPN client for an old phone with Android 7?

L×Box installs on Android 7.0 and newer. We test it on Android 11 and newer. On versions from 7.0 to
10 the app installs and the basic VPN should work, but we do not test each version. Below 7.0 it does
not install.

## Which file to take

| Where | What to choose |
|---|---|
| [Google Play](https://play.google.com/store/apps/details?id=com.leadaxe.lxbox) | The store picks the build itself |
| [F-Droid](https://f-droid.org/en/packages/com.leadaxe.lxbox/) | For phones without Google services |
| [GitHub](https://github.com/Leadaxe/LxBox/releases) | An APK, chosen by the processor |

For GitHub look at the end of the file name:

- `armeabi-v7a`: 32-bit processors, which means most old and budget phones. 47.7 MB in version
  2.26.6.
- `arm64-v8a`: 64-bit phones. 47.9 MB.
- `universal`: fits any phone. 135.8 MB, so take it when you do not know the processor.

Android's documentation explains [these names](https://developer.android.com/ndk/guides/abis). The
Google Play build has a different signature from the GitHub and F-Droid builds, so one does not
install over the other. To change the source, save
[a backup](guide:backup-moves-settings-to-another-device) first.

## Set up an old phone

1. Install the app and add a server:
   [Import a sing-box config](case:sing-box-android-import-config) lists the formats.
2. On Android 7 open **VPN Settings → Core → General** and set **Certificate store** to `mozilla` or
   `chrome`. The system certificate set there is outdated, and servers with TLS may not connect.
   [More about the setting](guide:general-sets-the-core-log-and-root-certificates).
3. Keep the server list short. One subscription is easier on the memory than five.
   [**Node budget**](guide:general-controls-vpn-startup-and-update-checks) in **App Settings →
   General** limits how many servers the app holds; the default is 1000.
4. If you have many WireGuard servers, open **VPN Settings → Core → WireGuard**. Set **Built tunnels
   limit** to 3 and **Datagrams per read** to 1 or 2. Each open tunnel then
   [takes less memory](guide:wireguard-puts-idle-wireguard-tunnels-to-sleep).
5. Leave **Memory limit** in **VPN Settings → System** at **Auto**.
6. Allow the app to work in the background: **App Settings → Diagnostics → Battery optimization**.
   Phone makers add their own limits, and [dontkillmyapp.com](https://dontkillmyapp.com/) lists them
   by brand.

## How to check

- The server list shows a ping for your server. A TLS error on Android 7 means step 2.
- Tap **Start** and open a page that shows your IP. It should be the server's address.
- Turn the screen off for ten minutes and open a site again. If the VPN has stopped, return to step 6.

## What does not work on older versions

| Feature | Needs |
|---|---|
| [**System HTTP proxy**](guide:mode-selects-the-operating-mode-and-tunnel-options) | Android 10 |
| Saving files received over Tailscale to Downloads automatically | Android 10 |
| Connect and Disconnect [shortcuts](guide:quick-connect-the-vpn-turns-on-without-opening-the-app) on the app icon | Android 11 |

Servers, subscriptions, rules and directions have no separate version requirement.

## Limits and common mistakes

**"App not installed".** Either the file is for another processor or a build with a different
signature is already on the phone. Take `universal` to rule out the first cause.

**The app is slow to open.** Reduce the server list: turn off subscriptions you do not use.

**A new phone feature is missing.** Look at the table above first, then at the
[common problems](guide:common-problems-symptom-cause-action).

**Security updates.** L×Box does not replace them. A phone that no longer gets updates keeps the
holes of its system, with a VPN or without.

**A TV box with old Android.** The same version limit applies.
[Setup from a phone](case:vpn-android-tv-setup-from-phone) saves typing on the remote.

## If L×Box does not work on your old phone

A version for Android 6 and older does not exist: the tools the app is built with do not support
it. On Android 7 and newer, write to [L×Box issues](https://github.com/Leadaxe/LxBox/issues). Name the model, the Android version, the
file you installed and what happened.
