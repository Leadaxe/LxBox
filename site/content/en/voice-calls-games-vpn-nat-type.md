---
title: Voice calls and games lag over a VPN: check the NAT type
desc: Calls drop or games lag over a VPN on Android. Check the NAT type of the server by STUN, the response under load and the speed, then pick a route.
card: Three checks tell a bad NAT from a slow server, and a rule moves games off the tunnel.
route: STUN → your server → NAT type | calls + games → L×Box → direct or another server
topic: stability
kind: case
order: 920
date: 2026-12-22
related: mtu-mobile-network, route-one-service-through-another-server, auto-switch-vpn-servers
---
# Why do voice calls and games work badly over a VPN, and how do I check the NAT type?

Two causes are common. The VPN server changes the address and port of your traffic in a way that
keeps the other player or caller from reaching you, or the path delays packets under load. L×Box can
check both through the server you choose: **STUN [UDP]** shows the NAT type, and **Network Quality**
shows the response under load. If the server is the problem, choose another one or send calls and
games out directly.

## What the NAT type changes

Calls and many games try to connect two devices directly over UDP, a method called
[ICE](https://datatracker.ietf.org/doc/html/rfc8445). Each side asks a
[STUN server](https://datatracker.ietf.org/doc/html/rfc8489) which address and port it has from the
outside. With a VPN on, that is the address of the VPN server.

If the server gives a new port for every destination, the port learned from STUN is useless for the
other side. This is what people call symmetric or strict NAT. The call then goes
[through a relay](https://datatracker.ietf.org/doc/html/rfc8656), which adds a detour, or does not
connect at all. The behavior is described in
[RFC 4787](https://datatracker.ietf.org/doc/html/rfc4787), and the way to test it in
[RFC 5780](https://datatracker.ietf.org/doc/html/rfc5780).

## Step 1. Check the NAT type

1. Connect the VPN and open **≡ → Diagnostics → STUN [UDP]**.
2. In **Through** choose the server. `Core: routing rules` tests the way your traffic goes now.
3. Choose a STUN server marked **(NAT type)**. The others show only the external address and
   latency.
4. Tap **Run** and read the result:

| L×Box shows | What to do |
|---|---|
| Open NAT: peer-to-peer calls and games work. | NAT is fine, go to step 2 |
| Restricted NAT: calls and games usually work. | NAT is probably fine, go to step 2 |
| Symmetric NAT: peer-to-peer calls and games may fail or go through relays. | try another server or a direct route |
| No answer from the STUN server. | UDP may not pass; repeat with the second server |

A node's own [Diagnostics tab](guide:the-diagnostics-tab-sends-a-test-request-through-one-node) has
the same check, so you can compare several servers.

## Step 2. Check the response under load

Speed alone does not tell how a call will sound. Open **≡ → Diagnostics → Network Quality** and tap
**Run**. The test loads the connection and counts round trips per minute, RPM:
[more is better](https://support.apple.com/en-us/101942). It shows Download RPM, Upload RPM and Idle
latency. The method is
[an IETF draft](https://datatracker.ietf.org/doc/draft-ietf-ippm-responsiveness/).

- A high idle latency means that the server is far away. Choose a closer one.
- Low RPM with a normal idle latency means that packets queue under load. Pause downloads during a
  call or pick a less busy server.
- RPM by routing rules is lower than RPM through a node. Compare tests with the same **Through**.

The test takes up to 20 seconds and downloads and uploads all that time. On mobile data it is
noticeable.

## Step 3. Check the speed

Open [Speed Test](guide:speed-test-measures-speed-to-a-test-server-over-the-current-route) in the
same Diagnostics menu. The line above the result shows the route, for example `Via: vpn-1` or
`Direct (no VPN)`. Run it with the VPN on and off. With Cloudflare and 4 streams a run uses up to
100 MB, so on mobile data set **Streams** to 1.

## Step 4. Change the route

**Another server.** Pick it on the home screen and repeat step 1.

**Only this app through another server.** Create a direction and
[a rule for the app](case:route-one-service-through-another-server).

**The game or call goes directly.** Open **Routing → Rules → Add rule**, set Action to `direct`, and
add the **Apps** condition with the app. To leave its sign-in and chat in the tunnel, add **Network**
= UDP: then only voice and game packets go directly.
[Conditions join with "and"](guide:a-rule-fires-when-all-its-conditions-match). Your real address is
then visible to the server and, in a direct call, to the other side.

## How to check

Repeat the call or the match, and during it open **Statistics → Conns**. The app's UDP connections
should show your rule and exit. Rows with traffic in one direction only are highlighted: replies are
getting lost on the way.

## Limits and common mistakes

**L×Box does not change the server's NAT.** It is a property of the server and its network. L×Box
shows it and lets you choose another path.

**Open NAT, but the voice breaks up.** Check the packet size:
[the MTU on a mobile network](case:mtu-mobile-network) is a separate cause.

**The NAT type is bad without the VPN too.** Then the limit is in your router or your carrier's
network, and a server with open NAT can help.

**The test says "NAT type was not determined".** The server or the path does not support this test.
Choose the second server marked **(NAT type)**.

**The server changes in the middle of a game.** An auto group picked another one. For games choose a
fixed server, or read [how automatic switching works](case:auto-switch-vpn-servers).
