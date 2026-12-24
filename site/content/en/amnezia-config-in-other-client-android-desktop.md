---
title: Amnezia config in another client: Windows, macOS, Android
desc: Use an Amnezia vpn:// key or AmneziaWG .conf outside AmneziaVPN: where to paste it in Sing-Box Launcher and L×Box, what is read and what stays behind.
card: Paste a vpn:// key or an AmneziaWG file, and the server stands next to your other servers.
route: vpn:// key or .conf → Sing-Box Launcher or L×Box → AmneziaWG server → internet
topic: setup
product: launcher
kind: article
order: 1110
date: 2026-12-23
related: amneziawg-wireguard-obfuscation-android, sing-box-gui-windows, transfer-vpn-settings-new-phone-desktop
---
# How do I use an Amnezia config in another VPN client?

Paste the `vpn://` key into [Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher) on
Windows and macOS or into L×Box on Android. Both read the key without conversion, and both open an
AmneziaWG `.conf` file. They take WireGuard and AmneziaWG servers from the key. OpenVPN, Cloak and
XRay parts are skipped.

## Which file you have

| What you have | Sing-Box Launcher | L×Box |
|---|---|---|
| a `vpn://…` key as text | paste | paste |
| a `.vpn` file: the same key in a file | **Add from file** | **Import from file…** |
| a `.conf` file, AmneziaWG or WireGuard | **Add from file** or paste the text | **Import from file…** or paste the text |
| a `.backup` file of AmneziaVPN | no | no |

If the server is yours, AmneziaVPN makes both kinds. In its
[sharing screen](https://docs.amnezia.org/documentation/instructions/share-connection) the format
“For the AmneziaVPN app” gives a `vpn://` key, and “AmneziaWG native format” gives a `.conf`. The same
page says that each guest connection is for one device, so create one for the computer and another for
the phone.

## Windows and macOS

1. Install the launcher. The [Windows](case:sing-box-gui-windows) and
   [macOS](case:sing-box-client-macos) pages show which file to download.
2. Press **⚙️ Configurator** and open the **Sources** tab.
3. Paste the `vpn://` key or the text of the `.conf` into the field and press **Add**. For a file use
   **⋮ → Add from file**: it accepts `.conf`, `.vpn` and `.txt`.
4. Look at the list. If the key holds several WireGuard or AmneziaWG configs, each becomes a server
   of its own.
5. Press **Save**, return to **Local** and press **Start**.

The [protocol page of the launcher](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/Protocols.md)
describes how the key is unpacked. The format itself is open: Amnezia publishes a
[decoder](https://github.com/amnezia-vpn/config-decoder).

## Android

1. In L×Box open **≡ → Subscriptions & proxy**.
2. Copy the key and tap **⋮ → Paste from clipboard**, or choose **⋮ → Import from file…** for a
   `.conf` or `.vpn` file.
3. Go back to the home screen, choose the server and tap **Start**.

The obfuscation fields and QR codes are described in
[AmneziaWG on Android](case:amneziawg-wireguard-obfuscation-android). Other ways to bring servers in
are in the [migration guide](https://github.com/Leadaxe/LxBox/blob/main/docs/MIGRATION.md#from-amneziavpn).

## What is read and what is not

**Read:** the keys, the addresses, the server, `AllowedIPs`, the MTU and the
[AmneziaWG fields](https://docs.amnezia.org/documentation/amnezia-wg/): `Jc`, `Jmin`, `Jmax`,
`S1`–`S4`, `H1`–`H4`, `I1`–`I5`.

**Not used in the launcher:** the `DNS` line of the config. The launcher shows a note about it and
resolves names through its own **DNS** tab. If you need that address, add it there.

**Set up again by hand:** the lists of sites and apps from AmneziaVPN. In the launcher this is done on
the **Rules** tab, in L×Box in [Routing → Rules](guide:3-rules-sets-exceptions-and-the-default-exit).

## How to check

- In the launcher open a site from **Diagnostics → IP Check Services**. In L×Box open
  [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace) in the browser. The address
  must be the address of your server.
- Open a page with many pictures. If small pages load and this one hangs, look at the MTU below.

## Limits and common mistakes

**`vpn:// profile has no WireGuard/AmneziaWG config`.** The key was made for another protocol, and the
message lists what is inside. Create the connection again and choose AmneziaWG as the protocol. The
steps are in the
[troubleshooting guide](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.md#a-wireguard--warp-conf-or-an-amnezia-vpn-link-adds-nothing).

**The key was added to AmneziaVPN long ago, and you do not have it.** For a server added by key the
app shows neither the key nor the config, and its `.backup` file is encrypted. Look for the original
message with the key, or ask the owner of the server for a new one.

**Connected, but pages hang or do not load.** Configs often say `MTU = 1420`. The launcher keeps this number and
warns when it is above 1360, because AmneziaWG adds bytes to packets. Change the line in the `.conf` to
1360, or to 1280 if that does not help, and add the file again. If there is no MTU in the file, 1360 is used.

**The phone and the computer push each other out.** They use one config. A WireGuard server remembers
[the last address of each key](https://www.wireguard.com/#built-in-roaming), so two devices with one
key take the connection from each other. Make a config for each device.

**AmneziaVPN is still connected.** Turn it off before **Start**. Android keeps
[one VPN active at a time](https://developer.android.com/develop/connectivity/vpn). On a computer both
programs would change the routes.

**The key is a password.** Whoever has it can use your server. Do not post it in a public chat when you
ask for help.
