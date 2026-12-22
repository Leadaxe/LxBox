---
title: sing-box for iPhone: clients and what moves from L×Box
desc: There is no L×Box for iPhone yet. Which open clients on the sing-box core exist for iOS, and which links, subscriptions and .conf files move from Android.
card: No L×Box on iOS yet. Three clients on the sing-box core, and the links, subscriptions and .conf files that move over from Android.
route: L×Box on Android → link, subscription or .conf → sing-box client on iPhone | iPhone → your server → internet
topic: availability
kind: article
order: 540
date: 2026-12-22
related: sing-box-client-macos, vless-over-warp-android, wireguard-and-warp-android
---
# Is there a sing-box client for iPhone, and can I move my L×Box setup to it?

There are sing-box clients for iOS. L×Box is not one of them: it runs on Android. Your servers and
subscriptions can still move, as links, subscription URLs and WireGuard `.conf` files. Routing rules
and server chains do not move and have to be set up again on the iPhone.

## Clients on the sing-box core

The facts below come from the projects' own pages, checked on 22 December 2026.

| Client | What it accepts | iOS |
|---|---|---|
| [sing-box for Apple](https://sing-box.sagernet.org/en/docs/clients/apple/) | sing-box configuration files, local or by URL | 15.0+ |
| [Hiddify](https://github.com/hiddify/hiddify-app) | Sing-box, V2Ray and Clash subscriptions, server links | see its App Store page |
| [Karing](https://github.com/KaringX/karing) | Sing-box, V2Ray, Clash and Shadowsocks subscriptions | 15+ |

- **sing-box for Apple** is made by the authors of sing-box, and its
  [source is on GitHub](https://github.com/SagerNet/sing-box-for-apple). It expects a complete sing-box
  configuration, so a single `vless://` link is not enough. The documentation links to the App Store
  page and says you need an Apple account outside mainland China.
- **Hiddify** describes itself as built on sing-box. Its list includes VLESS, Reality, Hysteria2, TUIC
  and WireGuard. It is free [in the App Store](https://apps.apple.com/us/app/id6596777532).
- **Karing** uses a modified sing-box. It is free
  [in the App Store](https://apps.apple.com/us/app/id6472431552).

For a plain WireGuard server you do not need sing-box: there is the official
[WireGuard app](https://apps.apple.com/us/app/wireguard/id1441195209). For AmneziaWG there is
[AmneziaWG](https://apps.apple.com/us/app/amneziawg/id6478942365).

## What to take from L×Box

Button names are from the English interface of L×Box on Android.

**A subscription.** This is the first thing to try.

1. In **Servers**, open the subscription, tab **Settings**.
2. Copy the address with **Copy URL**.
3. Add it in the iPhone client as a new subscription or profile.

**One server.**

1. Long-press the server and choose
   [**Copy URI**](guide:the-server-list-filters-labels-and-copies-servers-as-links).
2. If the link contains a private key, L×Box warns you. Choose **Copy anyway** only to move it to your
   own device.
3. Import the link from the clipboard in the iPhone client.

**A WireGuard or AmneziaWG server.**

1. Open the server, tab **INI**.
2. Choose **Share .conf** and send the file to your iPhone.
3. Import it in the WireGuard or AmneziaWG app. If the tab shows "Not in INI", those settings have no
   place in a `.conf` and stay behind.

| In L×Box | On the iPhone |
|---|---|
| Subscription URL | Moves if the client reads this format |
| Server link | Moves if the client knows the protocol and transport |
| WireGuard `.conf` | Moves |
| AmneziaWG `.conf` | Moves to a client that supports AmneziaWG |
| Rules, Directions, server chains | Do not move |
| [Backup file](guide:backup-moves-settings-to-another-device) | Does not move: only L×Box reads it |

## How to check

1. Connect on the iPhone and open a page that shows your IP. It should be the server's address.
2. Compare it with the address the same server gives on Android.
3. If one server fails and the others work, look for its protocol and transport in the client's
   documentation.

## Limits and common mistakes

- **One protocol, different transports.** A client may support VLESS and still not know the transport
  your server uses. We did not test every combination on iOS.
- **The subscription is empty on the iPhone.** Some providers count devices. Ask the provider whether a
  second one is allowed.
- **The same WireGuard key on two devices at once.** The server sees one client and
  [replies to the address that wrote last](https://www.wireguard.com/). Ask for a separate key for the iPhone.
- **A link is a password.** Whoever has it can use your server. Send it to yourself, not to a group
  chat.

## On a Mac

L×Box has no iPhone version. For a Mac there is [Sing-Box Launcher](case:sing-box-client-macos).
