---
title: Local SOCKS5 proxy on Android (127.0.0.1) without a VPN
desc: Run a local SOCKS5 and HTTP proxy on an Android phone, send one app through it, and keep the VPN slot free. Modes, port, password and a check.
card: One app goes through your server by a local proxy address, and the VPN slot stays free.
route: Telegram → 127.0.0.1:2080 → your server | other apps → ordinary network
topic: setup
kind: case
order: 1080
date: 2026-12-23
related: two-vpns-at-once-android, share-vpn-hotspot-no-root, split-tunneling-android
---
# How do I run a local SOCKS5 or HTTP proxy on Android for one app?

L×Box can open a proxy at `127.0.0.1:2080` on the phone itself. An app where you enter this address
goes through your VLESS, WireGuard or other server. In **Proxy** mode no VPN is created at all:
there is no key icon, and another VPN app can stay connected. Root is not needed.

## Choose a mode

The switch is in [**VPN Settings → Mode**](guide:operating-mode-tunnel-local-proxy-or-both).

| Mode | Whose traffic goes through L×Box | VPN slot of Android |
|---|---|---|
| **VPN**, the default | all apps, or the ones chosen in **Tunnel apps** | taken |
| **Proxy** | only apps where you entered the proxy | free |
| **VPN + Proxy** | the tunnel as usual, plus everyone who comes to the proxy port | taken |

Android keeps
[one active VPN service per user or profile](https://developer.android.com/develop/connectivity/vpn).
**Proxy** mode does not use it. For other ways to combine two VPNs see
[two VPNs at once](case:two-vpns-at-once-android).

## Turn the proxy on

1. Add a server or a subscription and make sure it works in the usual **VPN** mode.
2. Open **VPN Settings → Mode** and choose **Proxy**, or **VPN + Proxy**.
3. In the **Local proxy** block leave **Local proxy protocol** = **Mixed**. One port then accepts both
   HTTP and SOCKS5: this is the
   [mixed inbound of sing-box](https://sing-box.sagernet.org/configuration/inbound/mixed/).
4. Leave **Listen address** = `127.0.0.1` and **Listen port** = `2080`. The proxy is reachable only
   from this phone.
5. Turn on **Require auth** and fill in **Proxy username** and **Proxy password**. Without them any
   app on the phone can use the port.
6. Return to the home screen and start L×Box. If it was running, restart it.

## Connect one app

The app must have a proxy setting of its own.

**Telegram.** Open **Settings → Data and Storage → Proxy Settings**; the path is in the
[Telegram documentation](https://core.telegram.org/proxy). Add a **SOCKS5** proxy: server
`127.0.0.1`, port `2080`, and the username and password from step 5.

**A terminal.** In curl the address goes after `-x`:

`curl -x socks5h://user:password@127.0.0.1:2080 https://www.cloudflare.com/cdn-cgi/trace`

With `socks5h` the proxy resolves the site name; this is described in the
[curl manual](https://curl.se/docs/manpage.html).

**Another app.** Look for "Proxy" in its network settings. Choose SOCKS5
([RFC 1928](https://www.rfc-editor.org/rfc/rfc1928)) or HTTP. The address and the port are the same.

## System HTTP proxy: a different switch

In **VPN** and **VPN + Proxy** modes the **Tunnel options** block has **System HTTP proxy**, off by
default. Android then tells all apps in the tunnel the address of a local HTTP proxy. Chrome and
Google Play use it and connect over TCP, without QUIC. 

The switch works
[on Android 10 and newer](https://developer.android.com/reference/android/net/VpnService.Builder#setHttpProxy%28android.net.ProxyInfo%29).
For apps this is a recommendation. The ones that ignore it go
[through the tunnel as usual](guide:mode-selects-the-operating-mode-and-tunnel-options).

## How to check

- Run the curl command above. The `ip=` line must show the address of your server. The same page in a
  browser without a proxy shows your ordinary address if you chose **Proxy** mode.
- Open **Statistics → Conns**. Connections that came to the port carry the address they came from
  and the name of the entrance. Tap one to see
  [the server it used](guide:statistics-shows-which-servers-a-connection-went-through).

## Limits and common mistakes

**Nothing goes through L×Box in Proxy mode.** This mode does not catch traffic by itself. Only apps
with the proxy address go through it.

**Rules for apps do not fire.** In **Proxy** mode the core does not know which app opened the
connection, so **Tunnel apps** and app conditions
[have no effect](guide:common-problems-symptom-cause-action). Rules by domain and address work. In
**VPN + Proxy** mode the **INBOUND** condition separates proxy traffic from the tunnel.

**Connection refused.** L×Box is stopped, or the port in the app differs from **Listen port**.
The port must be between 1024 and 65535.

**The app asks for a proxy type.** MTProto is a different protocol. L×Box offers HTTP and SOCKS5.

**The app loses the network when L×Box stops.** An app with a proxy set by hand keeps going to the
closed port. Turn the proxy off in the app too.

**A laptop or TV cannot connect.** The address `127.0.0.1` means the device itself. To let other
devices in, set **Listen address** = `0.0.0.0`; the password then becomes mandatory. The steps are in
[Share a VPN over a hotspot](case:share-vpn-hotspot-no-root).

**The app has no proxy setting.** Use **VPN** mode and
[choose the apps for the tunnel](case:split-tunneling-android).
