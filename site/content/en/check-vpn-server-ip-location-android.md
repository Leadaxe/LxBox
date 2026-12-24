---
title: Check a VPN server's IP and location on Android
desc: See which IP address, country and provider sites get from a VPN server without switching to it, test all servers at once, and learn why locations differ.
card: The app sends one request through the chosen server and shows its address, country and provider.
route: phone → chosen server → IP check service → address, country, provider
topic: flexibility
kind: case
order: 1090
date: 2026-12-23
related: vpn-ip-keeps-changing-sticky-server, auto-switch-vpn-servers, several-vpn-subscriptions-one-app
---
# How do I check a VPN server's IP and location without switching to it?

A server is called "Germany", but which country do sites see? In L×Box open the server and tap
**Run** on its **Diagnostics** tab. One request goes through this server, even if another one is
selected now. You see its external address, country and provider. The check works with the
VPN on or off.

## Check one server

1. Open **≡ → Subscriptions & proxy**. Tap a standalone server or a server in a folder. For a subscription, open it
   and tap a server on the **Nodes** tab.
2. Go to the [**Diagnostics** tab](guide:the-diagnostics-tab-sends-a-test-request-through-one-node).
3. In **Endpoint** tap ▾ and choose a service from the table.
4. Tap **Run**. The answer of the service appears in **Response**, with a copy button.

| Endpoint | What to read in the answer |
|---|---|
| **Cloudflare trace**, the default | `ip` is the address, `loc` is the country code |
| **IP & location** | country, region, city, network number; the service is [IP2Location](https://www.ip2location.io/) |
| **IP info** | country, city and `org`, the network owner; the service is [IPinfo](https://ipinfo.io/) |
| **IP & provider (ip.wtf)** | address, location and network |

You can type your own `http://` or `https://` address into the field. The service you choose sees
the address of the server.

The `colo` field in the Cloudflare answer is
[the data centre that served the request](https://developers.cloudflare.com/fundamentals/reference/cdn-cgi-endpoint/).
It is not the location of your server.

## Check all servers

- With the VPN on, tap the speedometer on the home screen. It sends a request through every server of
  the current direction and shows the time.
- With the VPN off, use the speedometer of a
  [subscription or folder](guide:the-subscription-screen-has-four-tabs-nodes-settings-source-filters).
- `ERR` means that
  [the request did not finish in time](guide:ping-is-a-request-through-the-node-not-a-tcp-check).
  A long press on the home screen speedometer opens **Ping Settings** with another **Test URL** and
  timeout.
- In a subscription or folder **⋮ → Disable unreachable** switches off the servers that did not
  answer.

This check shows who works and how quickly they answer. It does not show countries: for
those, run **Diagnostics** on each server you need.

## Why the country is not the one in the name

**The name is only text.** Your provider wrote it. The flag in a server name is also not a
measurement.

**Location databases disagree.** Each service keeps its own database of addresses. Networks publish
the location of their addresses themselves, for example in
[geofeed files](https://www.rfc-editor.org/rfc/rfc8805), and databases update at different times.
Compare two services before you decide that the server is wrong.

**The location is virtual.** The address is registered in one country and the server stands in
another. IPinfo describes
[how it finds such servers](https://ipinfo.io/blog/vpn-location-mismatch-report).

**Google has its own opinion.** It can take into account where the devices that use the address are.
Proton VPN explains this
[in its help](https://protonvpn.com/support/google-location-error).

**The exit is not the entrance.** A provider can accept you at one address and release traffic from
another. **Diagnostics** shows the exit, which is what sites see.

## How to check what sites see now

**Diagnostics** checks one server. To see your current route, open
[cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace) in a browser with the VPN on.
If the address is not the one from **Diagnostics**, the browser goes through another server. In
**Statistics** tap its connection to see
[which one](guide:statistics-shows-which-servers-a-connection-went-through).

The speed of the current route is shown by **≡ → Diagnostics → Speed Test**. To compare servers,
[switch between them](guide:speed-test-measures-speed-to-a-test-server-over-the-current-route) and
repeat the test.

## Limits and common mistakes

**`Connected to …` is not the address of the server.** This line under the answer names the service
the core connected to. Read the address in the answer itself.

**The answer does not come.** L×Box waits 10 seconds. Try another **Endpoint**: the default one
works by IP address and needs no DNS, the others need it.

**An auto-select server.** It has no connection of its own. With the VPN on the answer comes from the
server it picked. With the VPN off open one of its members.

**The check in View details does not run.** On the home screen a long press on a server opens
**View details**. The check works there only with the VPN on.

**The address over UDP can differ.** The **STUN [UDP]** block on the same tab shows the external
address for UDP. [STUN](https://www.rfc-editor.org/rfc/rfc8489) is the protocol that calls and games
use to learn it.

**The address changes between checks.** Your traffic may go through an auto-select or a balancer. See
[how to keep one server](case:vpn-ip-keeps-changing-sticky-server). To switch by itself to a server
that answers, set up [automatic selection](case:auto-switch-vpn-servers).
