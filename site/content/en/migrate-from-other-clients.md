---
title: Move to L×Box from v2rayNG, NekoBox, Hiddify or WireGuard
desc: What moves to L×Box from v2rayNG, NekoBox, Hiddify and WireGuard: subscriptions, links, .conf files. What to set up again and how to check the result.
card: Subscriptions, links and .conf files move. Routing rules and backups of other apps do not.
route: old app → link or .conf → L×Box → your server
topic: setup
kind: article
order: 700
date: 2026-12-22
related: sing-box-android-import-config, openvpn-wireguard-vless-one-app-android, two-vpns-at-once-android
---
# How do I move from v2rayNG, NekoBox, Hiddify or WireGuard to L×Box?

Move the servers, not the app's settings. From v2rayNG, NekoBox and Hiddify take the subscription
address or the server links. From the WireGuard app take the `.conf` files. Nothing changes on the
server side: the same links and keys keep working. Routing rules have to be set up again.

## What moves

| In the old app | In L×Box |
|---|---|
| Subscription address | Moves; the server list is downloaded again |
| Server link: `vless://`, `vmess://`, `trojan://`, `ss://`, `hysteria2://`, `tuic://` and others | Moves |
| WireGuard or AmneziaWG `.conf` | Moves with its keys |
| sing-box or Xray JSON | Servers move; the `route` and `dns` sections do not |
| Clash YAML | Not read |
| Routing rules, app lists, DNS settings | Set up again |
| The other app's backup file | Not read |

## From v2rayNG, NekoBox or Hiddify

Menu names below come from the source code of each app and may differ in your version.

1. Copy the subscription address if you have one. It keeps the list up to date, while single links
   stay as they are.
   - [v2rayNG](https://github.com/2dust/v2rayNG): share the subscription and choose **Export to
     clipboard**.
   - [NekoBox](https://github.com/MatsuriDayo/NekoBoxForAndroid): open the settings of the group and
     copy the address. **Share Subscription** makes an `sn://` link, which L×Box does not read.
   - [Hiddify](https://github.com/hiddify/hiddify-app): share the profile without the lock and
     without the disguise, then tap **Copy**.
2. No subscription? Copy the server links. In v2rayNG it is **Export configs to clipboard** for the
   whole list or **Copy profile link** for one server. In NekoBox it is **Export to Clipboard**, and
   for a single server the **Standard** format.
3. In L×Box open **≡ → Subscriptions & proxy**, then **⋮ → Paste from clipboard**. A list of links
   can be pasted in one go.
4. A QR code works too: **⋮ → Scan QR code**.

## From the WireGuard app

1. In WireGuard open **⋮ → Settings → Export tunnels to zip file**. The archive
   `wireguard-export.zip` lands in Download.
2. Extract the `.conf` files in the phone's file manager. L×Box does not open the archive itself.
3. In L×Box open **Servers → ⋮ → Import from file…** and pick the files. Several files can go into
   one folder. Each server takes its name from its file.

The [migration guide](https://github.com/Leadaxe/LxBox/blob/main/docs/MIGRATION.md) shows these steps
with screenshots and covers AmneziaVPN as well.

## Set up again

- Apps outside the VPN: **Routing → Tunnel apps**, see
  [Tunnel apps](guide:1-tunnel-apps-decides-which-apps-enter-lbox).
- Sites with their own route: **Routing → Rules**. The
  [catalog of presets](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules) saves typing.
- The server choice: servers carry traffic through
  [directions](guide:2-directions-sets-the-exits). A fresh install already has `VPN ①`.

Then switch the old app off. Android keeps
[one active VPN per user or profile](https://developer.android.com/develop/connectivity/vpn), so
starting L×Box stops the other one. If the old app has **Always-on VPN** turned on in Android
settings, turn that off first.

## How to check

- The server list shows as many servers as the old app did.
- [Ping](guide:ping-is-a-request-through-the-node-not-a-tcp-check) returns a number. In L×Box it is
  a request through the server, so the number may differ from what the old app showed.
- Tap **Start** and open a page that shows your IP. It should be the server's address.

Keep the old app installed until all three are true.

## Limits and common mistakes

**The subscription returns an empty or a strange list.** Some panels look at the client's name or
count devices. Check **Send HWID** and **Custom User-Agent** in
[App Settings → Subscriptions](guide:subscriptions-sets-when-subscriptions-download-and-which-client-fetches-them).
With a device limit the panel may count L×Box as one more device.

**A link is rejected.** L×Box says so when it does not know the scheme. Copy the server in its
standard form instead of the app's own format.

**One WireGuard key on two phones.** If the old phone stays in use, ask for a second config. The
server recognises a client by its key, and two devices with one key take the connection from each
other.

**Moving to another phone with L×Box.** That needs no links:
[Backup](guide:backup-moves-settings-to-another-device) carries servers, rules and settings.

The full list of formats is in
[Import a sing-box config on Android](case:sing-box-android-import-config). If a link from your old
app is not accepted, report it in [L×Box issues](https://github.com/Leadaxe/LxBox/issues) with the
server address and the keys replaced.
