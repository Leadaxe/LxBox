---
title: VLESS, WARP and Tailscale at once in one Android VPN
desc: Android keeps one VPN active at a time. Where the limit comes from, and how one app runs VLESS, Cloudflare WARP and Tailscale together. Step-by-step setup.
card: Your own server for general traffic, WARP for chosen apps, tailnet machines by name.
route: phone → VLESS server | phone → WARP | phone → tailnet
topic: combos
kind: case
order: 5
date: 2026-12-22
related: two-tailscale-networks-android, wireguard-and-warp-android, vless-over-warp-android
---
# Why Android can't run three VPN apps at once, and how VLESS, Cloudflare WARP and Tailscale share one tunnel

Android keeps one VPN active at a time. Start a VLESS client, then the
Cloudflare WARP app, then Tailscale, and only the last one stays connected.
The way to have all three networks at once is one VPN app that speaks all three
protocols and decides, connection by connection, which one to use.

This article explains where the limit comes from and builds such a setup in
[L×Box](https://github.com/Leadaxe/LxBox), a free open-source VPN client for
Android. The result: your own VLESS server carries general traffic, a free WARP
account carries the apps you choose, and your tailnet (your private Tailscale
network) stays reachable by machine name.

## 1. Where the limit comes from

A VPN app on Android is built on the system class `VpnService`. The app asks the
system for a virtual network interface (TUN), and the system sends the phone's
traffic into it as IP packets. The app reads the packets, encrypts them and
passes them to a server.

The [Android developer documentation](https://developer.android.com/develop/connectivity/vpn)
states the rule:

> There's only one active service per user or profile. Starting a new service
> automatically stops an active service.

"Per user or profile" means that a work profile can run a VPN of its own, next to
the one in the personal profile. Apps in one profile still share one VPN.

The limit is on the VPN service, not on the protocols. Android does not look at
what the app does with a packet after reading it from the interface.

```
Three apps                          One app

VLESS app ───┐                      all apps ──▶ TUN ──▶ core
WARP app ────┼──▶ one slot                                ├──▶ VLESS server
Tailscale ───┘    (last wins)                             ├──▶ Cloudflare WARP
                                                          └──▶ tailnet
```

## 2. How three protocols live in one core

L×Box runs one `VpnService` and one networking core, sing-box-lx, a fork of
[sing-box](https://github.com/SagerNet/sing-box). The three networks are three
entries in the config of that core:

- **VLESS** is a proxy protocol. The core opens a connection to your server and
  hands it the destination.
- **WARP** is reached over [WireGuard](https://www.wireguard.com/), AmneziaWG (WireGuard with obfuscation) or
  MASQUE (a tunnel over QUIC). The core runs the tunnel itself.
- **Tailscale** runs inside the core as a network node of its own, in user
  space. The phone appears in your tailnet as a device.

None of them needs a second TUN interface, so Android sees one VPN. For each
connection the core goes through a list of rules from top to bottom, and the
first match picks the exit.

## 3. Step 1: add free WARP

Do this step first: the wizard tests servers and needs the VPN off.

1. Open **≡ → Subscriptions & proxy**. This is the **Servers** screen.
2. Tap **⋮ → Get WARP**. The wizard opens on the **Auto** tab.
3. Tap **Get WARP**.

The app generates the keys on the phone, registers a WARP account with
Cloudflare and tests up to 10 server candidates per transport. The private key
does not leave the phone. The wizard keeps one working AmneziaWG server and one
working MASQUE server and puts them into a new folder named `WARP`. The folder
acts as one entry and picks between the two servers by itself.

If no candidate answers on your network, the **Manual** tab lets you set the
address and the transport by hand.

## 4. Step 2: add your VLESS server

Copy the `vless://` link of your server. On the **Servers** screen tap
**⋮ → Paste from clipboard**. VLESS with Reality and with the XHTTP transport is
supported. A subscription link is pasted the same way and brings a list of
servers instead of one.

## 5. Step 3: add your tailnet

1. In the Tailscale admin console create an [auth key](https://tailscale.com/docs/features/access-control/auth-keys).
2. In L×Box tap **⋮ → Add server…** and open the **Tailscale** tab.
3. Paste the key into **Auth key**.
4. If the tailnet has subnet routers, turn on **Accept routes**.
5. Leave **Control URL (optional)** empty. A self-hosted [Headscale](https://headscale.net/) server goes
   into this field as its address.
6. Leave **Exit node (optional)** empty: in this setup Tailscale carries only
   traffic to your own machines.
7. Tap **Add**.

## 6. Step 4: decide what goes where

L×Box sends traffic to [*directions*](guide:2-directions-sets-the-exits). A direction is a named exit that picks its
servers from everything on the **Servers** screen. A fresh install has `vpn-1`
turned on, shown as `VPN ①`. An empty filter lets every server into it, WARP
included, so the two exits have to be separated.

**Keep WARP out of the main exit.** Open **Routing → Directions**, tap `VPN ①`,
type `^WARP$` into **Node filter (regex)** and turn on the `!` toggle to the left of
the field. The toggle inverts the filter: every server except the WARP folder.
The line under the field shows how many servers matched. Tap **Save**.

**Create an exit for WARP.** Tap **Add direction**, enter the tag `cloudflare`
and set its filter to `^WARP$` without the toggle. The app refers to a direction
by its tag, and the tag cannot be changed later.

The Tailscale server appears in neither list. A Tailscale server without an exit
node has no way to the internet, so directions do not offer it.

**Send the chosen apps to WARP.** Open **Routing → Rules → Add rule**. Give the
rule a name, set **Action** to the `cloudflare` direction, tap **+ Condition →
Apps**, pick the apps and tap **Save**. Domains go into a separate rule with the
**Destination / Rule sets** condition: conditions inside one rule are joined with
"and", so a rule with an app and a domain catches only that app's connections to
that domain.

**Leave the tailnet to its preset.** The **Tailscale networks** rule is in the
list on a fresh install and is turned on. It sends connections to tailnet
addresses, and to the subnets you accepted, through the Tailscale server. The DNS
of the same tailnet resolves its machine names. You do not list any addresses:
the core asks the running Tailscale node which addresses and names belong to it.

**Check the last row.** **Default traffic (no rule matched)** decides where the
rest goes. On a fresh install it points to `vpn-1`, which is your VLESS server
here.

| Traffic | What matches it | Exit |
|---|---|---|
| Machines in your tailnet | **Tailscale networks** | Tailscale |
| Apps you picked | your rule | WARP |
| Everything else | **Default traffic (no rule matched)** | VLESS |

Order matters. The app puts a new rule below **Tailscale
networks**, and that order fits here: a browser from your WARP rule still opens
tailnet machines through Tailscale. If you drag the rule above **Tailscale
networks**, all of that browser's traffic goes to WARP. A fresh install has other
rules too: **Ru internet segment** and **BitTorrent** send their traffic direct,
past all three networks. Turn off the ones you do not need.

## 7. Step 5: start and check

Tap **Start** on the home screen. Android asks for permission to create a VPN
the first time.

- In the list of directions on the home screen, open **NETWORKS**. The Tailscale
  server shows its state there: `running` when it is connected, `sign-in needed`
  when the device is not signed in to the tailnet.
- Open a machine of your tailnet by its name.
- Open **Statistics**. The **All rules** card on the **Stats** tab lists the
  rules that matched, and a tap on a connection shows the server it went through.

## 8. What this setup does not do

- It does not lift the Android limit. L×Box takes the only VPN slot, and starting
  the Tailscale or WARP app disconnects it.
- WARP and VLESS here work side by side: a connection goes through one or the
  other. To send traffic through one server and then another, L×Box has hop
  chains, which are a separate setting (**⋮ → Add hop chain…**). The steps are in
  [VLESS through WARP](case:vless-over-warp-android).
- The Tailscale rule starts matching once the node has connected to the tailnet.
  For the first moments after **Start**, a connection to a tailnet machine follows
  the rules below.

## In short

Android allows one active VPN per profile, whatever protocol it uses. One app
with one core can hold VLESS, WARP and Tailscale inside that single slot, and
three rows in a rule list decide the exit: tailnet addresses to Tailscale, the
chosen apps to WARP, the rest to your own server.

The user guide covers each part in detail:
[directions](guide:2-directions-sets-the-exits),
[rules](guide:3-rules-sets-exceptions-and-the-default-exit),
[WARP](guide:get-warp-adds-a-server-without-a-subscription) and
[Tailscale](guide:a-tailscale-node-adds-the-phone-to-your-tailscale-network). For two tailnets
see [Two Tailscale networks at once](case:two-tailscale-networks-android).
