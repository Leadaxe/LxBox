---
title: VLESS REALITY and XHTTP on Android: link, subscription, check
desc: VLESS client for Android with REALITY and XHTTP: add a vless:// link or a subscription in L×Box, read the link fields, check it and fix common errors.
card: Paste a VLESS link or subscription, see what each field means and check that the server answers.
route: phone → VLESS + REALITY → server → internet | phone → VLESS + XHTTP → server → internet
topic: protocols
kind: article
order: 320
date: 2026-12-22
related: vless-over-warp-android, hysteria2-tuic-naive-android, site-not-opening-through-vpn-android
---
# How do I connect VLESS with REALITY or XHTTP on Android?

Copy the `vless://` link or the subscription address and paste it into L×Box. REALITY and
XHTTP come from the link, so there is nothing to fill in by hand. The app is a VLESS client
on the [sing-box-lx](https://github.com/Leadaxe/sing-box-lx) core, which has XHTTP built in.

## Add a server or a subscription

1. Copy the link in the message from your provider or in your server panel.
2. In L×Box open **≡ → Subscriptions & proxy**.
3. Tap **⋮ → Paste from clipboard**. For a QR code choose **⋮ → Scan QR code**, for a file
   with a sing-box or Xray JSON config **Import from file…**.
4. Go back to the home screen, choose the server and tap **Start**.

A VLESS subscription goes into the same place by its `https://` address. The app downloads
the list, [updates it by itself](guide:subscription--a-providers-server-list-that-updates-itself)
and keeps the old list if an update fails. A single link becomes
[a standalone server](guide:standalone-server--one-entry-added-by-hand) that you can edit.

## What the link says

A link for VLESS REALITY over TCP looks like this:

```
vless://UUID@example.com:443?security=reality&pbk=KEY&sid=ab12
  &sni=site.example&fp=chrome&flow=xtls-rprx-vision&type=tcp#Home
```

The real link is one line. With XHTTP the end differs: `type=xhttp&path=/abc&mode=auto`,
without `flow`.

| Field | Meaning |
|---|---|
| `security=reality` | the server uses [REALITY](https://github.com/XTLS/REALITY) in place of ordinary TLS |
| `pbk`, `sid` | the server's public key and short ID |
| `sni` | the site name in the handshake; the server must allow it |
| `fp` | which browser's handshake to imitate |
| `flow` | `xtls-rprx-vision` for plain TCP, empty for other transports |
| `type` | transport: `tcp`, `ws`, `grpc`, `xhttp` |
| `path`, `host`, `mode` | [XHTTP](https://xtls.github.io/en/config/transports/xhttp.html) settings, the same as on the server |

To see or change them, tap the server and open the **VLESS** tab with the source link. A
server from a subscription is copied first: long-press it and choose
**Duplicate to servers**.

## How to check

- With the VPN on, tap the speedometer above the list. The ping is
  [a request through the server](guide:ping-is-a-request-through-the-node-not-a-tcp-check):
  a number means that REALITY and the transport both worked.
- Open **Diagnostics** on the server's screen and tap **Run**. The
  [answer](guide:the-diagnostics-tab-sends-a-test-request-through-one-node) shows the
  address that sites see. It must be the address of the server.
- Look at the end of that tab. If L×Box dropped or replaced a field of the link, it says so
  under **Notifications**.

## Limits and common mistakes

**`pbk` is damaged.** The key must decode to 32 bytes. If it does not, L×Box connects with
ordinary TLS and puts a warning on the server. Copy the link again.

**Vision together with XHTTP.** `xtls-rprx-vision` works on plain TCP. With XHTTP,
WebSocket or gRPC the app drops `flow` and warns you. If the link has no `flow` and the
server expects Vision, the app does not add it: fix the link.

**`headerType=http` in the link.** The core has no such camouflage for TCP, and L×Box does
not add this server. The provider has to give another transport.

**XHTTP behind a CDN does not answer.** Some servers expect their own request header. Up to
2.26.5 the `headers` block was lost on import, and
[2.26.6](https://github.com/Leadaxe/LxBox/releases/tag/v2.26.6) reads it from links and
from Xray JSON. Update the app and add the server again.

**REALITY connects on Wi-Fi but not on mobile data.** The handshake with a post-quantum key
takes two TCP segments, and some networks drop it. Add `&key_share=classical` to the link to
send the short one. The server has to accept it: new Xray versions can require the long
form, which is `key_share=hybrid`. The parameter is described in the
[protocol reference](https://github.com/Leadaxe/LxBox/blob/main/docs/PROTOCOLS.md#1-vless).

**The server stopped answering after TLS fragmentation was turned on.** Set it to **Off**
for this server: **Node → TLS**. How it works is in
[the TLS section](guide:tls-fragmentation-splits-the-first-hops-tls-handshake).

**The subscription shows "App not supported".** The provider wants a device ID. Check
that **Send HWID** is on and update the subscription.

**The server works, one site does not open.** Then the link is fine and the cause is
elsewhere: see [a site does not open through the VPN](case:site-not-opening-through-vpn-android).
