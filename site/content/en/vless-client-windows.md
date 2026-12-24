---
title: VLESS REALITY and Hysteria2 client for Windows 10, 11 and 7
desc: Add a VLESS REALITY or Hysteria2 link on Windows 10, 11 or 7, test the server, and see why a REALITY server shows an error or Windows 7 shows no window.
card: One window for VLESS, Hysteria2 and other server links, with a separate build for Windows 7.
route: Windows → Sing-Box Launcher → VLESS / Hysteria2 → internet
topic: protocols
product: launcher
kind: article
order: 800
date: 2026-12-22
related: sing-box-gui-windows, split-tunneling-desktop, nekoray-alternative
---
# Which Windows client opens VLESS REALITY and Hysteria2 links?

[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher) is a free open-source program that
connects a Windows computer to your own or your provider's servers. You paste a `vless://` or
`hysteria2://` link, press **Start**, and see which server answers. Windows 7 has its own build,
and both protocols work there.

## What it can connect to

| You have | How to add it |
|---|---|
| A link: `vless://`, `hysteria2://`, `vmess://`, `trojan://`, `ss://`, `tuic://`, `anytls://` | Paste into **Sources**, press **Add** |
| A subscription address | Paste the URL into the same field |
| A WireGuard or AmneziaWG `.conf`, or an Amnezia `vpn://` link | Paste the text, or use **⋮ → Add from file** |
| An address and keys without a link | **⋮ → Add server**, then fill in the form |
| A sing-box or Xray JSON config | Paste the JSON into the same field |

The [protocol reference](https://github.com/Leadaxe/singbox-launcher/blob/main/contract/docs/generated/index.md)
lists every protocol and link parameter. VLESS, VMess and Trojan also work over the XHTTP transport.

## Connect

1. Install the launcher. The files, the SmartScreen notice and the checksum check are covered in
   [the Windows installation guide](case:sing-box-gui-windows).
2. Press **⚙️ Configurator** and open **Sources**.
3. Paste the link and press **Add**. Add a VLESS link and a Hysteria2 link together if your server
   offers both: VLESS REALITY runs over TCP, Hysteria2 over UDP, and a network may let only one through.
4. Press **Save**, return to the **Local** tab and press **Start**.
5. Choose the server in the list on the left.

By default the launcher takes the traffic of every program, which needs administrator rights on
Windows. If they are missing, **Start** offers **Restart as administrator** or **Switch to proxy mode**.

## What each link must contain

- **VLESS REALITY.** `pbk` is the server's public key, `sid` is the short ID, `sni` is the name of the
  site the server imitates, `fp` is the browser fingerprint. The core's own fields are described in the
  [sing-box VLESS reference](https://sing-box.sagernet.org/configuration/outbound/vless/).
- **Hysteria2.** The link holds the address, the UDP port and the password. It may also hold `sni` and
  the `obfs` settings. The protocol is described on the
  [Hysteria site](https://v2.hysteria.network/).

## Windows 7

Take `singbox-launcher-<version>-win7-32.zip` from the
[latest release](https://github.com/Leadaxe/singbox-launcher/releases/latest). It runs on 32-bit and
64-bit Windows 7. XHTTP and AmneziaWG work there too.

1. Unpack the archive into a folder you can write to. Settings stay next to the program.
2. Start the program and confirm the administrator prompt. This build asks for it at every start.
3. On the **Local** tab, press **Download** for the core and **Download wintun.dll** for the network driver.
4. Add the link as described above.

This build has no installer, does not start with Windows and has no NaïveProxy support.

If the tray icon appears but the window is empty or missing, the graphics driver offers only
OpenGL 2.0, and the window needs 2.1. Copy two Mesa3D files next to the program, as shown in the
[Windows 7 graphics guide](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/WIN7_OPENGL.md).

## How to check

- The server list on **Local** shows a ping for each server that answers.
- **Diagnostics → IP Check Services** opens sites that show your address. It should be the server's.
- **Traffic profiler** under Start/Stop shows each connection and the server it went through.

## Limits and common mistakes

- **REALITY shows "Error" and the log says `reality verification failed`.** The server answered but
  did not accept the client. Set the node's fingerprint to `chrome` first. Then compare `pbk` and `sid`
  with the server and check the computer's clock. The full order is
  [in the troubleshooting guide](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.md#a-reality-node-shows-error-the-core-log-says-reality-verification-failed).
- **Hysteria2 does not answer, VLESS does.** The network may drop UDP. Try a phone hotspot. If
  Hysteria2 works there, keep VLESS for the first network.
- **The VPN stops right after Start.** Open **Diagnostics → Log window** and look for the
  [line with `FATAL`](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.md#the-core-does-not-start-the-log-says-fatal).
- **A subscription gives no servers.** Some panels count devices. Check that **Send device ID** is on.
- **You still need a server.** The launcher is a client and sells no access. Without a server, the
  empty **Sources** tab offers **Get free WARP servers**.

To send only some sites or programs through the server, set up
[split tunneling](case:split-tunneling-desktop). If something does not work, write to
[GitHub issues](https://github.com/Leadaxe/singbox-launcher/issues).
