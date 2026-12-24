---
title: Hysteria2, TUIC, NaiveProxy, AnyTLS: one Android client
desc: A Hysteria2 client for Android that also runs TUIC, NaiveProxy and AnyTLS. Which link each one needs, UDP or TCP, and how to test every server.
card: Four proxy protocols in one server list, with automatic switching between UDP and TCP.
route: phone → Hysteria2 or TUIC over UDP → internet | phone → NaiveProxy or AnyTLS over TCP → internet
topic: protocols
kind: article
order: 310
date: 2026-12-22
related: vless-reality-xhttp-android, amneziawg-wireguard-obfuscation-android, openvpn-wireguard-vless-one-app-android
---
# Which Android client runs Hysteria2, TUIC and NaiveProxy together?

L×Box runs Hysteria2, TUIC v5, NaiveProxy and AnyTLS in one core. You paste a link or a
subscription, and the servers appear in one list next to VLESS or WireGuard. Hysteria2 and
TUIC travel over UDP, AnyTLS and the usual `naive+https` over TCP. It helps to keep one of
each kind: when a network drops UDP, the TCP server still connects.

## What each protocol needs

| Protocol | Runs over | Link |
|---|---|---|
| [Hysteria2](https://v2.hysteria.network/) | QUIC (UDP) | `hysteria2://password@host:443?sni=example.com#Name` |
| [TUIC v5](https://sing-box.sagernet.org/configuration/outbound/tuic/) | QUIC (UDP) | `tuic://UUID:password@host:443?sni=example.com#Name` |
| [NaiveProxy](https://github.com/klzgrad/naiveproxy) | HTTPS (TCP) | `naive+https://user:password@host#Name` |
| [AnyTLS](https://github.com/anytls/anytls-go) | TLS (TCP) | `anytls://password@host:443?sni=example.com#Name` |

The short form `hy2://` works as well. For `naive+https` and `anytls` the port may be left
out, and 443 is used. L×Box also reads `naive+quic` links; those need UDP. A sing-box JSON
config can be pasted instead of a link.

## Add the servers

1. Open **≡ → Subscriptions & proxy**.
2. Put the link into **Subscription URL or proxy link** and tap **+**. A provider's
   subscription address goes into the same field, and
   [its list updates itself](guide:subscription--a-providers-server-list-that-updates-itself).
3. Repeat for the other servers.
4. Return to the home screen and tap **Start**.

A protocol is a property of the server, so you need a server that runs it. The app does
not turn a VLESS server into a Hysteria2 one.

## Let the app switch between UDP and TCP

1. Open **Routing → Directions** and tap `VPN ①`. A
   [direction](guide:2-directions-sets-the-exits) is a named exit that holds a set of
   servers.
2. In **Node filter (regex)** leave the servers you want: `^(Hy2|Naive)` matches names that start with Hy2 or Naive. An
   empty filter takes all of them. The line under the field counts the matches.
3. Check that **Include auto (urltest)** is on, and choose the **Mode**. **Fastest** uses
   the server with the lowest latency. **Priority failover** uses the first live one in
   list order, which suits "Hysteria2 while UDP works, NaiveProxy otherwise".
4. Tap **Save**, then select the auto entry of this direction on the home screen.

## How to check

- With the VPN on, tap the speedometer above the server list. The ping is
  [a request through each server](guide:ping-is-a-request-through-the-node-not-a-tcp-check),
  not a check of an open port.
- Open **Diagnostics** on the server's screen and tap **Run**. The trace shows the address
  that sites see through [this one server](guide:the-diagnostics-tab-sends-a-test-request-through-one-node).
- In the same tab run **STUN [UDP]**. It tells whether UDP from your apps passes through
  the server, which matters for calls and games.
- Test on mobile data and on Wi-Fi separately. UDP may pass on one and not on the other.

## Limits and common mistakes

**Hysteria2 and TUIC give `ERR`, AnyTLS and VLESS work.** The network probably drops UDP,
or the one port. For a port, Hysteria2 has
[port hopping](https://v2.hysteria.network/docs/advanced/Port-Hopping/): the link carries a
range, for example `host:443,20000-30000`, and the server must be set up for it. If UDP is
dropped as a whole, port hopping does not help, as the Hysteria docs say. Take a server
over TCP.

**The obfuscation password.** If the Hysteria2 server uses `salamander`, the link needs
both `obfs=salamander` and `obfs-password`. Without them the server does not answer.

**`fp` and `pbk` in a Hysteria2 or TUIC link have no effect.** A browser fingerprint and
REALITY belong to TLS over TCP. L×Box drops them and leaves a note on the server. AnyTLS
does accept both.

**TLS fragmentation.** It splits the TLS handshake inside TCP, so there is nothing for it to
split in QUIC, and it is not applied to NaiveProxy. The exceptions are in
[the TLS section](guide:tls-fragmentation-splits-the-first-hops-tls-handshake) of the
guide.

**A single word before `@` in a Naive link is the password.** With a user name write
`user:password`.

**One server through another.** Hysteria2 and TUIC placed after an HTTP proxy do not
connect, because that proxy carries no UDP. The guide lists
[which hops fit together](guide:a-chain-needs-a-recent-core-and-compatible-hops).

**Clash YAML is not read.** Ask the provider for a list of links or a sing-box or Xray
config. All fields of each link are in the
[protocol reference](https://github.com/Leadaxe/LxBox/blob/main/docs/PROTOCOLS.md).
