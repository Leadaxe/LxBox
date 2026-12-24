---
title: AmneziaWG on Android: WireGuard obfuscation, vpn:// import
desc: WireGuard obfuscation on Android in L×Box: import an AmneziaWG .conf, QR code or vpn:// key, or add decoy packets to a plain WireGuard server.
card: Bring an AmneziaWG config or vpn:// key to the phone, or mask the WireGuard server you already have.
route: phone → decoy packets + WireGuard → your server | phone → AmneziaWG → AmneziaWG server
topic: protocols
kind: article
order: 300
date: 2026-12-22
related: warp-not-connecting, mtu-mobile-network, wireguard-and-warp-android
---
# How do I set up AmneziaWG and WireGuard obfuscation on Android?

L×Box imports an AmneziaWG server from a `.conf` file, a QR code, an `awg://` link or a
`vpn://` key from AmneziaVPN. A plain WireGuard server can be masked from the phone alone:
its **Masquerade** setting sends decoy packets before the handshake, and the server needs
no changes.

## What obfuscation changes

WireGuard has fixed packet headers and handshake sizes, so a traffic classifier (DPI) can
recognise it. Hiding that is outside the protocol's goals: the WireGuard authors list it
under [known limitations](https://www.wireguard.com/known-limitations/).
[AmneziaWG](https://docs.amnezia.org/documentation/amnezia-wg/) keeps WireGuard's
cryptography and changes what the packets look like.

| Fields in the config | What they do | Server must match |
|---|---|---|
| `Jc`, `Jmin`, `Jmax` | junk packets before the handshake | no |
| `I1`–`I5` | decoy packets that imitate another UDP protocol | no |
| `S1`, `S2`, `H1`–`H4` | padding of the handshake, custom packet headers | yes |
| `S3`, `S4`, ranges in `H1`–`H4` | AmneziaWG 2.0: padding of data packets, changing headers | yes |
| `HeaderProtectionKey` | AmneziaWG 3: hides the service part of packets | yes |

L×Box reads all of these. The field list is in the
[protocol reference](https://github.com/Leadaxe/LxBox/blob/main/docs/PROTOCOLS.md#85-amneziawg-awg-awg2).

## Import an AmneziaWG server

1. Open **≡ → Subscriptions & proxy**.
2. Pick the way that fits what you have:
   - a `.conf` file: **⋮ → Import from file…**;
   - the text of the config, an `awg://` link or a `vpn://` key:
     **⋮ → Paste from clipboard**;
   - a QR code: **⋮ → Scan QR code**.
3. Tap the server. The **WireGuard** tab shows the source text, and **INI** shows the same
   server as a config. Compare the `S` and `H` values with the server.
4. Go back to the home screen and tap **Start**.

A `vpn://` key can describe several protocols of one server. L×Box takes WireGuard and
AmneziaWG from it and skips the rest. For a server that was added by key, AmneziaVPN does
not show the key again, and its `.backup` file is encrypted, so look for the original key
in the message or email it came in. The
[migration guide](https://github.com/Leadaxe/LxBox/blob/main/docs/MIGRATION.md) has
screenshots of the whole move.

## Mask a plain WireGuard server

1. Import the server. The WireGuard app gives its tunnels as a zip archive
   (**⋮ → Settings → Export tunnels to zip file**). L×Box does not open archives, so
   extract the `.conf` first and then use **Import from file…**.
2. Tap the server and open **Node → Masquerade**.
3. Choose a protocol. **QUIC** needs a domain, which becomes the server name inside the
   decoy. **STUN** does not need one. **DNS** and **SIP** are also there.
4. The choice is saved at once. Tap **Start** on the home screen.

A plain WireGuard server drops the decoys and answers the normal handshake that follows.
The app labels such a server AmneziaWG. If the config already has its own `I1`, the
section is off, because the decoy is set by hand.

## How to check

- With the VPN on, tap the speedometer above the server list. The ping is
  [a request through the server](guide:ping-is-a-request-through-the-node-not-a-tcp-check),
  so a number means that data passes both ways.
- Open the server's **Diagnostics** tab and tap **Run**. The
  [Cloudflare trace](guide:the-diagnostics-tab-sends-a-test-request-through-one-node) shows
  the address that sites see. It must be the address of your server.
- Compare two copies of one server, with masquerade and without it, on the same network.
  If both answer, the network does not need the masking.

## Limits and common mistakes

**Connected, but no data.** Check that the `S` and `H` values are the same as on
the server. AmneziaWG reports no error when they differ. Copy the config from the server again.

**Small pages open, large ones hang.** This is a question of packet size. `S4` adds bytes
to every data packet, so such a server needs a lower MTU. See
[MTU on mobile networks](case:mtu-mobile-network).

**The network drops UDP.** WireGuard and AmneziaWG work over UDP only, and masking does not
change that. Use a server over TCP:
[VLESS](case:vless-reality-xhttp-android), or
[NaiveProxy and AnyTLS](case:hysteria2-tuic-naive-android).

**`HeaderProtectionKey` and short padding.** The key needs `S1`–`S4` of at least 12 each.
With smaller values L×Box does not add the server.

**The tunnel sleeps when idle.** L×Box suspends unused WireGuard tunnels and wakes them on
the first request. The timings are in
[VPN Settings → Core → WireGuard](guide:wireguard-puts-idle-wireguard-tunnels-to-sleep).

**No guarantee for a given network.** Which decoy passes depends on the operator. If
Cloudflare WARP is what you are masking, the wizard can build a folder of variants to
compare: see [WARP does not connect](case:warp-not-connecting).
