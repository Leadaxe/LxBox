---
title: Send files between Android and PC over Tailscale, no cloud
desc: Send files and clipboard text between an Android phone and a computer through your own Tailscale network with Taildrop, with no cloud and no Tailscale app.
card: Files, links and copied text go between your phone and computer over your own Tailscale network. The VPN stays on.
route: Phone → your Tailscale network → computer|Other traffic → your VPN server → internet
topic: combos
kind: article
order: 1000
date: 2026-12-22
related: home-nas-tailscale-and-vpn-android, tailscale-and-wireguard-android, tailscale-without-app-headscale
---
# How do I send files and clipboard between my Android phone and PC without a cloud?

Put both devices into your own Tailscale network and use Taildrop. In
[L×Box](https://github.com/Leadaxe/LxBox) on the phone and
[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher) on the computer Tailscale is one of
the servers, so the separate Tailscale app is not needed. The rest of the traffic can go through your
usual VPN at the same time.

[Taildrop](https://tailscale.com/docs/features/taildrop) is Tailscale's way to send files between your
own devices. Files go from device to device over an encrypted connection and are not stored in a cloud.

## What works where

| | L×Box on Android | Sing-Box Launcher |
|---|---|---|
| Send a file | **Share → Taildrop** in any app | device menu **… → Send file…** |
| Receive a file | **Inbox** on the node's Network tab | **Files** on the node's Network tab |
| Send text | **📋 Send** in the VPN notification, **Send to device** in the text menu | **… → Send text…**, double copy |
| Receive text | clipboard; a link comes as a notification | clipboard; a link opens in the browser |

The other end can also be a device with the regular Tailscale app: files work with it. Sending text to
the clipboard is a feature of L×Box and the launcher.

## Set up the phone

1. In L×Box open **Servers → ⋮ → Add server… → Tailscale** and enter an
   [auth key](https://tailscale.com/kb/1085/auth-keys). Without a key, start the VPN and press **Sign
   in** on the node's **Network** tab.
2. Turn on **Allow Taildrop (send and receive files)** and save.
3. Restart the VPN. The core reads this switch only at the start.

Two switches under it are on by default: **Accept clipboard and links from my devices** and **Save
received files to Downloads**. The second needs Android 10 or newer.

## Set up the computer

1. Switch the launcher to the Daemon engine. Taildrop needs it on macOS and on 64-bit Windows.
   [How to do it](case:vpn-stays-on-after-closing-app-mac-windows).
2. In **Configurator → Sources** open **⋮ → Add server → Tailscale** and add a node of the same
   Tailscale network. The key and the sign-in work the same way.
3. Turn on **Allow Taildrop (send and receive files)** in the node settings, save and restart the VPN.

If the computer already runs the Tailscale app, you can leave it as it is and use its own Taildrop menu
for files.

## Send

**A file from the phone.** Open the file in any app, press **Share**, choose **Taildrop** and pick a
device that is online. The notification shows the progress and has **Cancel**.

**A file from the computer.** On the **Servers** tab choose **NETWORKS**, open the node's **Network** tab, find the phone, press **…** and choose
**Send file…**.

**Text from the phone.** Copy it, open the shade and press **📋 Send** in the VPN notification. Or
select the text and choose **Send to device** in the menu.

**Text from the computer.** Choose **… → Send text…**. For frequent use set **Send double copy to** on
the node's **Settings** tab: copying the same text twice within a second sends it to that device. Text
from a password manager is not sent this way.

## How to check

- The phone's name appears in the device list of the launcher, and the computer's name in L×Box.
- Send a photo from the phone. It should appear in **Files** on the computer.
- Copy a word on the phone, press **📋 Send**, and paste it on the computer.
- Send a link from the computer. The phone shows `Link from <device>`; a tap opens it.

## Limits and common mistakes

- **The tab reads `Taildrop is off for this node.`** Turn on **Allow Taildrop** and restart the VPN.
  The switch is off by default on both sides.
- **The device is not in the list.** It has to be online with the VPN on, in the same Tailscale
  account.
- **Tailscale itself refuses the file.** Sending files can be turned off for the whole network. Look at
  **Send Files** in the [admin console](https://login.tailscale.com/admin/settings/general).
- **A friend's device does not receive the file.** Taildrop works between your own devices. A device
  [shared with you](https://tailscale.com/docs/features/sharing) by another person does not count.
- **The launcher does not show Files.** Check the engine: the Process engine has no Taildrop. On Linux
  use the regular Tailscale client.
- **There is no 📋 Send button.** It appears while a Tailscale node with Allow Taildrop is running. The
  set of buttons is in **App Settings → General → Quick connect**.
- **Taildrop itself is a public alpha.** That is the status Tailscale gives it. Keep the original until
  the file has arrived.
- **The clipboard does not sync by itself.** Each transfer is something you start: a button or a double
  copy.
- **You need a shared folder, not single files.** Open your network storage through the same node:
  [home NAS and VPN together](case:home-nas-tailscale-and-vpn-android).

Node settings are described [in the guide](guide:a-tailscale-node-adds-the-phone-to-your-tailscale-network).
If you run your own control server, see
[Tailscale without the app and Headscale](case:tailscale-without-app-headscale).
