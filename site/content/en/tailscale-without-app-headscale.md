---
title: Tailscale on Android without the Tailscale app, or Headscale
desc: Join a tailnet from Android without the official client: a Tailscale node in L×Box with an auth key, or your Headscale address in Control URL. All steps.
card: The phone joins a tailnet as a node inside L×Box, with Tailscale's control server or your own Headscale.
route: phone → L×Box → machines of your tailnet | phone → your VPN server or directly → internet
topic: setup
kind: case
order: 410
date: 2026-12-22
related: home-nas-tailscale-and-vpn-android, two-tailscale-networks-android, tailscale-exit-node-android
---
# How do I use Tailscale on Android without installing the Tailscale app?

Add the tailnet to L×Box as a server. You need one auth key. The phone joins the network as its own
device, opens machines by name and keeps the VPN slot shared with your other servers. The same
form accepts the address of a Headscale server.

## When this is useful

The [official Tailscale app](https://tailscale.com/docs/install/android) is enough if Tailscale is
the only VPN on the phone. It takes the
[single VPN slot](https://developer.android.com/develop/connectivity/vpn) of Android, though, and any
other VPN then has to be off. A node inside L×Box works next to VLESS, WireGuard or WARP.

The node uses the
[Tailscale endpoint of sing-box](https://sing-box.sagernet.org/en/docs/configuration/endpoint/tailscale/).
It runs inside the app, without root.

## Steps with a Tailscale account

1. In the Tailscale admin console, on the Keys page, create an
   [auth key](https://tailscale.com/docs/features/access-control/auth-keys). A one-off key is enough
   for one phone.
2. In L×Box open **≡ → Subscriptions & proxy** and tap **⋮ → Add server…**. Go to the
   **Tailscale** tab.
3. Paste the key into **Auth key**. Leave **Control URL (optional)** empty.
4. In **Hostname (optional)** type the name under which the phone should appear in the network.
5. Turn on **Accept routes** if some machines are reached through a
   [subnet router](https://tailscale.com/docs/features/subnet-routers).
6. Leave **Exit node (optional)** empty. It is needed only when the internet should also go through
   one of your machines; that is a [separate setup](case:tailscale-exit-node-android).
7. Tap **Add**, return to the home screen and tap **Start**.

**Ephemeral** suits a test: the device leaves the tailnet when it goes offline. For your own phone
keep it off.

## The same with Headscale

[Headscale](https://github.com/juanfont/headscale) is a self-hosted control server for Tailscale
clients. The phone needs its address and a key.

1. On the server create a pre-auth key. The Headscale
   [getting started page](https://headscale.net/stable/usage/getting-started/) gives the command:

   ```
   headscale preauthkeys create --user <USER_ID>
   ```

   By that page, the key works once and is valid for one hour.
2. Put the key into **Auth key** in the same form.
3. Put the address of the server, for example `https://headscale.example.com`, into
   **Control URL (optional)**.
4. The rest of the form does not change.

Open `https://headscale.example.com/health` in the phone's browser before you start. If the page does
not load, the node will not connect either.

## If only the control server is hard to reach

The node talks to the control server to sign in and to learn about other devices. When this address
does not open from your network, choose another server of your own, not one from a subscription, in
**Detour server** of the Tailscale node. Only the
[connection to the control server](guide:a-tailscale-node-adds-the-phone-to-your-tailscale-network)
goes through it. The direct path between the phone and your machines stays as it was.

## How to check

- On the home screen open the list of directions and choose **NETWORKS**. The node should read
  `running`. `sign-in needed` means that the key was not accepted.
- Long-press the node, open **View details** and go to the **Network** tab. It shows the network name, this phone with its
  MagicDNS name and addresses, and the list of devices.
- Tap a device and use **Ping**.
- Open one of your machines by its name in a browser. Names work when
  [MagicDNS](https://tailscale.com/docs/features/magicdns) is on in the tailnet.

The node appears in the admin console, or in `headscale nodes list`, as a new machine.

## Limits and common mistakes

**The key has expired or was already used.** Open the **Network** tab and tap **Replace key**. After
the first sign-in the registration lives on the phone, and the key is not asked for again.

**The app's data was cleared.** The registration is erased with it. The phone joins as a new
device and needs a new key.

**A name or address does not open, though the node is `running`.** Check in **Routing → Rules** that
the ready-made rule [**Tailscale networks**](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules)
is on. A fresh install has it on.

**The node is missing from `VPN ①`.** This is expected. Without an exit node it leads only to your
machines, so L×Box lists it under **NETWORKS**.

**Both apps are installed.** Starting the Tailscale app takes the slot, and L×Box stops. Two apps with
one account also show up as two devices.

**Other mesh networks.** L×Box has no node for ZeroTier, NetBird or EasyTier.

With **Allow Taildrop** on, files travel between the phone and your devices through the Share menu.
A pair of tailnets is covered in [Two Tailscale networks at once](case:two-tailscale-networks-android).
