---
title: VPN subscription shows “App not supported” or an empty list
desc: One “App not supported” server instead of a list, or no servers at all. What the panel expects from the app, and how to read its raw answer on Android.
card: The provider sent one stub instead of a server list. How to see its answer and what the panel is waiting for.
route: app without a device ID → panel → one stub | app with a device ID → panel → full server list
topic: setup
kind: case
order: 840
date: 2026-12-22
related: sing-box-android-import-config, migrate-from-other-clients, site-not-opening-through-vpn-android
---
# Why does my VPN subscription show “App not supported” or an empty list?

The provider's panel did not recognise the app and sent a stub instead of the servers. Usually it
wants a device ID (HWID) or a particular User-Agent. In L×Box turn on **Send HWID** and update the
subscription. If that changes nothing, look at the raw answer on the **Source** tab.

## What the panel looks at

| In the request | Why the panel needs it | Where to change it |
|---|---|---|
| Device ID, the `x-hwid` header | It counts devices on a subscription | **App Settings → Subscriptions → Send HWID** |
| Client name, the [User-Agent](https://www.rfc-editor.org/rfc/rfc9110) header | It picks the list format for this client | **App Settings → Subscriptions → Custom User-Agent** |

Remnawave describes its
[device limit](https://docs.rw/docs/features/hwid-device-limit) like this: only `x-hwid` is
required, and without it the subscription is not given out. Users have asked
[PasarGuard](https://github.com/PasarGuard/panel/issues/260) for a limit of the same kind. The text
“App not supported” is set by the panel, so yours may word it differently.

## Fix it step by step

1. Open **App Settings → Subscriptions** and check **Send HWID**. It is on by default. If it was
   turned off by hand, it stays off.
2. Open **≡ → Subscriptions & proxy** and long-press the subscription, then tap **Update**.
3. Still one stub? Open the subscription, go to **Settings → Fetch identity** and look at **Custom
   identity**. When it is on, this subscription sends its own values, and the common ones do not
   apply.
4. The list loads and its servers do not work? Set another **Custom User-Agent**. The **Client
   presets** icon fills in the string of Happ, v2RayTun, Streisand, Karing, v2rayNG, Hiddify or
   sing-box. Update the subscription again.

An empty User-Agent field brings back the default `LxBox-android/<version>`. All four settings are
listed in the
[guide](guide:subscriptions-sets-when-subscriptions-download-and-which-client-fetches-them).

## Read what the provider sent

Open the subscription and go to the **Source** tab.

- **Response headers**: tap **Re-fetch live** to ask the panel again. **Show all** opens the full
  list. Remnawave marks its reasons here: `x-hwid-not-supported` means the ID did not arrive, and
  `x-hwid-max-devices-reached` means the device limit is used up.
- **Raw response**: the body as it came. Tick **Decode base64** if it is one long line of letters.
  An HTML page here means that the link leads to a site, not to a subscription.

**Copy headers** and **Copy source** put the text on the clipboard for the provider's support. The
body contains your server keys, so do not post it in a public chat. The headers L×Box reads, such as
remaining traffic and expiry, are in the
[protocol reference](https://github.com/Leadaxe/LxBox/blob/main/docs/PROTOCOLS.md#0-subscription-http-headers).

## The list came, but servers are missing

- **Duplicates were merged.** The line `N duplicates merged into K nodes` above the list opens the
  details. Only entries that match in everything except the name are merged.
- **An import rule disabled them.** Check the **Filters** tab and the
  [import rules](https://github.com/Leadaxe/LxBox/blob/main/docs/ADVANCED_USER_GUIDE.md#import-rules-on-a-subscriptions-filters-tab).
- **The core rejected a server.** It is switched off and marked “The core rejected this server”,
  with the core's own explanation.
- **They are in the subscription and not on the home screen.** A filter is on: the button above
  the list has a dot. See
  [how the list is filtered](guide:the-server-list-filters-labels-and-copies-servers-as-links).

## How to check

The **Nodes** tab shows the servers with their names. Tap the speedometer above the list with the VPN
off: L×Box tests every server without starting the VPN. The four tabs are described in
[The subscription screen](guide:the-subscription-screen-has-four-tabs-nodes-settings-source-filters).

## Limits and common mistakes

**The device limit is used up.** The app cannot raise it. Remove an old phone from the device list in
the provider's panel or ask support. Do not tap **Regenerate** next to the HWID without a reason: a
new ID looks like one more device to the panel.

**Is the ID my serial number?** No. It is a random UUID that L×Box creates. The phone model and the
Android version go next to it, and each value can be edited. You can turn **Send HWID** off, but
then a panel with a device limit may return the stub.

**The subscription stopped updating.** After five failures in a row automatic updates pause until the
app restarts. The ⟳ button tries at once. The servers from the last good update stay in place.

**The link opens in another client only.** The provider may support only its own app. Then the
right question to its support is which User-Agent the panel accepts. Other symptoms are in
[Common problems](guide:common-problems-symptom-cause-action).

**On a computer.** [Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher) also sends a
device ID and shows the raw response. For the first import see
[how to add a config on Android](case:sing-box-android-import-config).
