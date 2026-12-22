---
title: OpenVPN, WireGuard, VLESS and Tailscale in one Android app
desc: How to add an OpenVPN server to L×Box next to WireGuard, VLESS and Tailscale: an .ovpn file rewritten as sing-box JSON, with an example, checks and limits.
card: An OpenVPN server is added as JSON and runs in the same app as WireGuard, VLESS and Tailscale.
route: phone → OpenVPN → router or office | phone → WireGuard or VLESS → internet | phone → tailnet
topic: protocols
kind: case
order: 240
date: 2026-12-22
related: work-vpn-anyconnect-and-personal-vpn-android, tailscale-and-wireguard-android, vless-over-warp-android
---
# Can one Android app run OpenVPN together with WireGuard, VLESS and Tailscale?

Yes, with one inconvenience: L×Box does not open `.ovpn` files. An OpenVPN server is added as
JSON in the format of its core, sing-box. You write it once from the lines of your `.ovpn`, and
after that the server is an entry in the list like any other.

It is worth the trouble when the old router or the office speaks only OpenVPN, while the rest of
your servers are WireGuard or VLESS. Android keeps
[one VPN service active](https://developer.android.com/develop/connectivity/vpn), so separate
apps would push each other out.

## What works

The core has an
[OpenVPN client](https://sing-box.sagernet.org/configuration/endpoint/openvpn-client/) with:

- UDP and TCP, and several server addresses tried in order;
- `tls-auth`, `tls-crypt` and `tls-crypt-v2`;
- sign-in with certificates, with a username and password, or with both;
- compression;
- routes and DNS pushed by the server.

## An .ovpn file and the same server in JSON

The file:

```
client
dev tun
proto udp
remote vpn.example.com 1194
remote-cert-tls server
data-ciphers AES-256-GCM:AES-128-GCM
cipher AES-256-CBC
auth SHA256
auth-user-pass
key-direction 1
<ca> … </ca>
<cert> … </cert>
<key> … </key>
<tls-auth> … </tls-auth>
```

The JSON:

```
{
  "type": "openvpn-client",
  "tag": "office-openvpn",
  "server": "vpn.example.com",
  "server_port": 1194,
  "network": "udp",
  "username": "user",
  "password": "password",
  "tls": {
    "certificate": ["-----BEGIN CERTIFICATE-----", "…", "-----END CERTIFICATE-----"],
    "client_certificate": ["-----BEGIN CERTIFICATE-----", "…", "-----END CERTIFICATE-----"],
    "client_key": ["-----BEGIN PRIVATE KEY-----", "…", "-----END PRIVATE KEY-----"],
    "control_wrap": {
      "type": "tls_auth",
      "key": ["-----BEGIN OpenVPN Static key V1-----", "…", "-----END OpenVPN Static key V1-----"],
      "direction": "client"
    }
  },
  "data_ciphers": ["AES-256-GCM", "AES-128-GCM"],
  "data_ciphers_fallback": "AES-256-CBC",
  "auth": "SHA256"
}
```

Each line of a certificate or key is a separate string in the list.

| In `.ovpn` | In JSON |
|---|---|
| `remote host port` | `server`, `server_port` |
| several `remote` lines | `servers`, a list of `server`, `server_port`, `network` |
| `proto udp`, `proto tcp` | `network`: `udp` or `tcp` |
| `<ca>`, `<cert>`, `<key>` | `tls.certificate`, `tls.client_certificate`, `tls.client_key` |
| `<tls-auth>` and `key-direction 1` | `tls.control_wrap`, type `tls_auth`, direction `client` |
| `<tls-crypt>` | `tls.control_wrap`, type `tls_crypt`, no direction |
| `cipher` | `data_ciphers_fallback` |

`remote-cert-tls server` is the core's default and needs no field. The meaning of each `.ovpn`
line is in the
[OpenVPN manual](https://openvpn.net/community-docs/community-articles/openvpn-2-6-manual/).

## Steps in L×Box

1. Open **≡ → Subscriptions & proxy**, tap **⋮ → Add server…** and go to the **Paste JSON** tab.
2. Paste the JSON and tap **Add**.
3. To send all traffic through OpenVPN, pick this server on the home screen.
4. To reach only the network behind it, open the server and turn on **Only its own networks** on
   the **Node** tab. Then check that **Tunnel routes** is on in **Routing → Rules**. Everything
   else keeps going to the
   [server chosen in the Direction](guide:servers-carry-traffic-only-through-directions).
5. Tap **Start**.

WireGuard configs and VLESS links are added with **⋮ → Paste from clipboard**, and Tailscale has
its own tab in **Add server…**.

## How to check

Open an address behind the OpenVPN server, then tap the connection in **Statistics**: the server
is named there. If the server is your general exit, its **Diagnostics** tab
[sends a test request](guide:the-diagnostics-tab-sends-a-test-request-through-one-node) through it.
With **Only its own networks** on, the row shows `no route` in place of a ping, which is normal.

## Limits and common mistakes

**`cipher` copied as it is.** In JSON the field with that name belongs to the static-key mode.
With certificates, use `data_ciphers_fallback`.

**File paths.** A line like `ca ca.crt` points to a file next to the config. The phone has no such
file: paste its contents.

**`dev tap` does not work.** The core supports `tun` only. PKCS#12 containers and `scramble`
obfuscation are not supported either.

**The JSON holds your key and password.** Write it on your own device and do not paste it into
online services.

For an AnyConnect or FortiGate office there is a form instead of JSON: see
[Work VPN and personal VPN at once](case:work-vpn-anyconnect-and-personal-vpn-android). Splitting
two tunnels is shown step by step in
[Tailscale and WireGuard together](case:tailscale-and-wireguard-android). The guide describes
[adding one server](guide:standalone-server--one-entry-added-by-hand).
