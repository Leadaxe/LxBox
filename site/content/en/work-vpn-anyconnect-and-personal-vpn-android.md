---
title: AnyConnect (OpenConnect) and a personal VPN at once on Android
desc: How to run a work VPN (AnyConnect, FortiGate, GlobalProtect via OpenConnect) next to your own server on one Android phone, how to check it, what may not work.
card: Office networks go to the company gateway, everything else goes to your own server.
route: phone → company gateway → office | phone → your server → internet
topic: combos
kind: case
order: 210
date: 2026-12-22
related: tailscale-and-wireguard-android, android-one-vpn-three-networks, home-nas-tailscale-and-vpn-android
---
# Can I use a work AnyConnect VPN and my own VPN at the same time on Android?

Your company gave you a Cisco AnyConnect, FortiGate or GlobalProtect address with a login.
Your own server runs in another app. Connect to work and the personal VPN drops; connect the
personal one and the office wiki is gone.

Android allows
[one active VPN service per user or profile](https://developer.android.com/develop/connectivity/vpn),
so two apps cannot both hold a tunnel. One app can hold two. The sing-box core inside L×Box
has an [OpenConnect client](https://sing-box.sagernet.org/en/docs/configuration/endpoint/openconnect/),
which speaks the AnyConnect protocol and its relatives, and it runs next to VLESS, WireGuard
and the rest.

## What you get

- Networks announced by the company gateway go to the office tunnel.
- Office names are resolved by the DNS server the gateway hands out.
- All other traffic goes through your own server.

## Before you start

Ask your IT department whether a third-party client is allowed. Some gateways check the device
before letting it in, and the
[OpenConnect project](https://www.infradead.org/openconnect/anyconnect.html) describes such a
check for Cisco. A policy that admits only the official client is a reason to stop here.

## Steps in L×Box

**Add your own server.**

1. Copy the server's link. In L×Box open **≡ → Subscriptions & proxy** and tap
   **⋮ → Paste from clipboard**.

**Add the work gateway.**

2. On the same screen tap **⋮ → Add server…** and open the **OpenConnect** tab.
3. In **Gateway** choose the type. The default is `FortiGate (fortinet)`, so for Cisco switch
   it to `Cisco AnyConnect (anyconnect)`. GlobalProtect, F5, Pulse and Juniper are in the same
   list.
4. Fill in **Server** (`vpn.example.com`, port 443 if omitted), **Username** and **Password**.
   If the company told you to pick a group at sign-in, enter it in **Group / Realm**.
5. If the gateway uses a certificate that Android does not trust, open **Security**, set
   **Server certificate** to `Pinned fingerprint` and tap **Fetch from server**. Compare the
   fingerprint with the one from IT before you accept it.
6. Tap **Add**.

**Split the traffic.**

7. Open the new server and turn on **Only its own networks** on the **Node** tab. The tunnel
   now receives only the networks it announces.
8. Go to **Routing → Directions**, tap `VPN ①`, enter the work server's name in
   **Node filter (regex)** and turn on the `!` toggle to the left of the field. The
   [Direction](guide:2-directions-sets-the-exits) now holds every server except that one.
9. In **Routing → Rules** check that **Tunnel routes** is on and that the last row,
   **Default traffic (no rule matched)**, points to `VPN ①`.
10. Tap **Start**.

If the gateway asks for a second factor, a `Sign-in required` notification appears. Tap it,
type the code and tap **Submit**.

## How to check

- Open the work server's **Network** tab with the VPN on. It shows the state, the transport
  (DTLS or TLS), the address and the DNS servers received, or the error text.
- Open an office site by name, then any public site.
- In **Statistics** tap both connections. The first should name the work server, the second
  your own.
- `no route` in place of a ping on the work server is normal here: a ping is a request to the
  internet, and this tunnel no longer leads there.

## Limits and common mistakes

**AnyConnect with browser sign-in does not work.** Single sign-on through the browser is
implemented for FortiGate only. For the other types the app says
`SSO for this gateway type is not supported yet`. A username, a password and a code typed into
a form are supported.

**What has been tried on a live gateway.** The project has connected to a FortiGate with a
username and password. AnyConnect uses the same form and the same core component, but neither it
nor the entry of a one-time code has been confirmed on a live gateway. If yours refuses the connection, the **Network** tab
shows the reason; it is the text to put in
[a report](https://github.com/Leadaxe/LxBox/issues).

**All traffic goes to the office.** The gateway announces the default route, meaning the company
wants everything in its tunnel. **Only its own networks** follows what the gateway announces,
so the split is up to the gateway's administrator.

**The connection takes several seconds.** When UDP to the gateway does not get through, the
core falls back to TLS after about 8 seconds. **TCP only (no DTLS)** in **Advanced** skips the
wait.

**Office computers cannot reach the phone.** The **Tunnel ingress** rule rejects incoming
connections from the tunnel. The switches that allow them are in the server's own settings.

## Read more

The guide explains
[ready-made rules](guide:presets--a-catalog-of-ready-made-rules-to-copy-into-rules),
[adding one server](guide:standalone-server--one-entry-added-by-hand) and
[the order of rules](guide:3-rules-sets-exceptions-and-the-default-exit). If the office runs
WireGuard, see [Tailscale and WireGuard together](case:tailscale-and-wireguard-android). Three
networks in one slot are covered in
[VLESS, WARP and Tailscale at once](case:android-one-vpn-three-networks).
