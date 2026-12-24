---
title: Share VPN config by link or QR: servers and routing rules
desc: Send your routing rules to family as one link or file, pass on a VPN server by link or QR code, and see what you give away together with it.
card: Send rules in one link, a server by link or QR code, and know which key goes with it.
route: your phone → link with rules → family phone | server panel → QR code → family phone
topic: setup
kind: case
order: 890
date: 2026-12-22
related: transfer-vpn-settings-new-phone-desktop, vpn-android-tv-setup-from-phone, split-tunneling-android
---
# How do I share my VPN config and rules by link or QR code?

In L×Box routing rules go out as one link: **Routing → Rules → ⋮ → Export rules... → Copy as link**.
A server goes out through **Copy URI** in its long-press menu. On the other phone L×Box takes a link
from the clipboard or reads a QR code with the camera.

## What to send

| You want to pass on | Send | What the other person gets |
|---|---|---|
| Your rules: which apps and sites go where | A rules link or file | Rules only, no servers |
| One server | The server's link or QR code | Access to this server |
| A paid subscription | A separate link from the provider | Their own place in the device limit |
| Everything, to your own second phone | A [backup](case:transfer-vpn-settings-new-phone-desktop) | A full copy |

## Send the rules

1. Open **Routing → Rules → ⋮ → Export rules...**.
2. Tick the rules and tap **Continue**. If they use DNS servers of their own, L×Box offers to add
   those too.
3. Tap **Copy as link** and paste the link into a chat. It starts with `lxbox://rules:` and holds up
   to 4000 characters. If the set is longer, send a file.

Look through the rules before you send them. The names of your home Wi-Fi networks, internal
addresses and apps are visible to whoever opens the link.

## Receive the rules

1. Tap the link in the chat, and L×Box opens. If the chat does not make it tappable, copy it and use
   **Routing → Rules → ⋮ → Import rules... → From link**.
2. Look at the preview: which rules come in, which do not and why. Untick what you do not need.
3. Tap **Import**. Nothing changes before that.

The **From link** field also takes the `https://` address of a rules file. Put the file on your own
site, and the whole family imports it from one address. The format is described in the
[guide](guide:rules-move-to-another-device-as-a-file-or-a-link).

The desktop client
[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher) reads the same links: **Copy as
link** and **Paste rules** are on its **Rules** tab.

## Send a server

**By link.** Long-press the server on the home screen and tap **Copy URI**. The other person copies
the link and opens **≡ → Subscriptions & proxy → ⋮ → Paste from clipboard**. Links such as
[`vless://`](https://github.com/XTLS/Xray-core/discussions/716) and
[`hysteria2://`](https://v2.hysteria.network/docs/developers/URI-Scheme/) are common formats, so other
clients read them too.

**By QR code.** Server panels show a code next to each user, and the WireGuard tools
[make one from a config file](https://serversideup.net/generating-wireguard-qr-codes-for-fast-mobile-deployments/).
On the other phone tap **⋮ → Scan QR code** in **≡ → Subscriptions & proxy** and point the camera.
L×Box shows what it read and asks before adding.

**One user, one key.** If the server is yours, create a separate user for each person. You will be able
to switch off one of them and leave the others. Panels such as
[3x-ui](https://github.com/MHSanaei/3x-ui) work this way.

## How to check

1. On the receiving phone the rules are in **Routing → Rules**. A rule with a grey switch is off and
   does nothing.
2. Start the VPN, open a site from a rule and look in
   [Statistics](guide:statistics-shows-which-servers-a-connection-went-through): the connection shows
   the server it used.

## Limits and common mistakes

**L×Box does not draw a QR code for a server.** It reads codes and copies links. Take the code from
the server panel or make it from the link with a tool that works offline: the link is a password.

**“Link contains a private key”.** WireGuard, AmneziaWG, MASQUE and SSH links with a key carry your
personal key. **Copy anyway** is for your own second device. Make a new key for another person: a
WireGuard server [remembers one address per key](https://www.wireguard.com/#built-in-roaming), so two
phones with the same key interrupt each other.

**A rule arrived switched off.** It points to an exit that this phone does not have. L×Box sends it to
`VPN ①` and turns it off. Open the rule, choose an exit and turn it on.

**A rule is called `X #2`.** A rule with this name already existed, and both are kept. Delete the
extra one.

**Presets are not in the link.** The other person adds them from
[the catalog](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules).

**The link does not open.** Rules by link need L×Box
[2.26.6](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.6) or newer on both phones.

**You sent your subscription link.** It opens your paid access and takes places in the device limit.
Ask the provider for a separate one.
