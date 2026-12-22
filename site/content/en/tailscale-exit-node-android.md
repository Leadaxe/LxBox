---
title: Tailscale exit node on an Android phone and TV, without a VPS
desc: Use a home computer as a Tailscale exit node for an Android phone or TV with L×Box: set up the machine, pick it as an exit, choose which apps use it.
card: The phone or TV reaches the internet through your home computer. No rented server is needed.
route: phone or TV → home computer (exit node) → internet
topic: availability
kind: case
order: 420
date: 2026-12-22
related: tailscale-without-app-headscale, home-nas-tailscale-and-vpn-android, vpn-android-tv-setup-from-phone
---
# How do I use my home computer as a VPN exit for an Android phone or TV?

Turn the computer into a Tailscale exit node and name it in L×Box. Sites then see your home
address wherever the phone is: in a hotel, on mobile data, on public Wi-Fi. You do not rent a
server and do not open a port on the router. In L×Box you can also give this exit to some apps
only and leave the rest on another server.

Tailscale describes an [exit node](https://tailscale.com/docs/features/exit-nodes) as a device
that carries the internet traffic of others in the same tailnet. Without one, Tailscale only
connects your devices to each other.

## Prepare the home computer

1. Install Tailscale on a machine that stays on. On Linux, first enable IP forwarding, then run:

   ```
   sudo tailscale set --advertise-exit-node
   ```

   The page [Configure a device as an exit node](https://tailscale.com/docs/features/exit-nodes/configure)
   has the steps for every platform.
2. In the admin console open **Machines**, find the computer and choose **Edit exit node** in its
   menu. Allow it to act as an exit node.
3. Write down the computer's name or its `100.x.y.z` address.

With a self-hosted Headscale the approval is a command on the server. It is described in the
Headscale [routes reference](https://headscale.net/stable/ref/routes/).

## Steps in L×Box on the phone

1. Create an [auth key](https://tailscale.com/docs/features/access-control/auth-keys) in the admin
   console.
2. Open **≡ → Subscriptions & proxy → ⋮ → Add server…**, the **Tailscale** tab.
3. Type `home-exit` into **Tag (optional)** and paste the key into **Auth key**.
4. Put the name or address of the computer into **Exit node (optional)**.
5. Tap **Add**.
6. On the home screen tap **Start**, choose `VPN ①` and tap `home-exit` in the list. This is the exit
   now.

The exit node field changes the role of the server. With it, L×Box offers the node in
[directions](guide:2-directions-sets-the-exits), like any other server. Without it, the node only
reaches your own machines.

## Only some apps through home

1. In **Routing → Directions** tap **Add direction**. Set the tag to `home` and the filter to
   `^home-exit$`.
2. In **Routing → Rules → Add rule** pick the apps with **+ Condition → Apps** and set **Action** to
   `home`.
3. To keep the rest away from the home computer, open `VPN ①`, type `^home-exit$` into the filter and
   turn on the `!` toggle.

[Rules](guide:3-rules-sets-exceptions-and-the-default-exit) also accept sites, so one site can go
through home while the browser as a whole does not.

## On an Android TV

Two ways are possible:

- Set everything up on the phone and send the settings to the TV
  [by QR code](case:vpn-android-tv-setup-from-phone). The TV signs in to the tailnet as another
  device. A one-off key that the phone has used will not let it in, so create a key for the TV and
  enter it with **Replace key** on the node's **Network** tab.
- If the TV needs nothing except Tailscale, the
  [official app](https://tailscale.com/docs/install/android) also runs on Android TV.

## How to check

- Leave the home Wi-Fi and open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace).
  The `ip` line should show the address of your home connection.
- Long-press the node and open **View details → Network**. In **Exit node** the home computer is selected, and the line under
  it says whether the path to it is direct or goes through a relay.
- In **Statistics** the connection shows `home-exit`.

## Limits and common mistakes

**The speed is limited at home.** Each page comes to the computer first and is then sent to you.
You cannot download faster than your home line uploads.

**The computer is asleep.** The exit is gone, and the internet through it stops. Turn off sleep on
that machine, or put a second server behind it with
[automatic switching](case:auto-switch-vpn-servers).

**The computer is missing from the Exit node list.** It has not been approved in the admin console, or
the access rules of the tailnet do not allow you to use exit nodes.

**The exit picked on the Network tab differs from the saved one.** A tap there switches at once and
does not change the server's settings. A warning sign and the **Save choice** button appear. Tap the
button to keep the new exit. Servers that came from a subscription do not have it.

**The home network does not open.** An exit node is for the internet. For devices such as a printer
turn on **Accept routes** and make the computer a
[subnet router](https://tailscale.com/docs/features/subnet-routers) as well.

**The phone itself as an exit.** The **Network** tab has **Advertise this device as exit node**. It
works after a VPN restart and is not available while the node uses someone else's exit. More about
the form is in the guide:
[the Tailscale node](guide:a-tailscale-node-adds-the-phone-to-your-tailscale-network).
