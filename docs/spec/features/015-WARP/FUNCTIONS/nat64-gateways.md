[English](nat64-gateways.md) · [Русский](nat64-gateways.ru.md)

# NAT64 gateways — WARP with another exit country

A WARP server reached through a public NAT64 gateway exits in the country of
the gateway. Auto adds such servers by itself; in the settings of any WARP
server the gateway is one more row of the **Server** list.

| Field | Value |
|-------|-------|
| Feature | [015-WARP](../FEATURE.md) |
| Promises | P26–P30 |
| State | implemented for v2.27.6 |

## What it does

Cloudflare picks the exit country of WARP by the address the connection comes
from. A public NAT64 gateway turns an IPv4 server into an IPv6 address
(`gateway prefix + IPv4`), so Cloudflare sees the gateway instead of the phone.
The gateway answers only over IPv6. A network without IPv6 gets it from another
WARP server set as **Detour**.

### Auto: up to five servers

| # | Server | How it goes | In auto-select |
|---|--------|-------------|----------------|
| 1 | `WARP WireGuard` | directly | yes |
| 2 | `WARP MASQUE` | directly | yes |
| 3 | `WARP NAT64 🇳🇱` | WireGuard behind a gateway, Detour — 1 | no, by hand |
| 4 | `WARP MASQUE + NAT64 🇳🇱` | MASQUE behind a gateway, Detour — 2 | no, by hand |
| 5 | `WARP MASQUE 🇳🇱` | opens through 3 (Handshake detour), then directly | yes |

- 1 is silent → 3 goes through 2; 2 is silent → 4 goes through 1. 3 is missing
  or does not carry it → 5 opens through 4.
- After [the search for 1 and 2](empty-screen-quick-start.md) the step
  `Testing NAT64 gateways` asks `cdn-cgi/trace` through the servers themselves,
  with the VPN off.

### Server and Port in the settings of a WARP server

WARP over WireGuard and over MASQUE have **Server**, **Port** and the dice
instead of the read-only address. Both are fields with a list: the arrow opens it, one's own
address or port is typed into the field and is written when typing ends (Enter or leaving the
field); a wrong one is not written, the reason stands under the field and in the message of Save. The label of Server names
the protocol:

- **Server** — `Direct` (addresses and blocks of the pool, the recommended one marked, at
  MASQUE the HTTP versions of each; IPv6 ones have the mark `IPv6`, the network of the Zero Trust client is last) and `Through a NAT64 gateway` (city, flag,
  the `IPv6` mark, address);
- **Port** — the ports of the pool, at MASQUE 443 and 8443 marked as reliable and the rest, except with HTTP/2, as `HTTP/3 not on every network`, `Fallback` ones at WireGuard;
  behind a gateway only the ports checked through
  gateways;
- the dice — a new address and port; behind a gateway and in the network of Zero Trust only a port, with a handshake detour only an
  address that takes both HTTP versions. At MASQUE with Auto or HTTP/3 the port is 443 or 8443,
  with HTTP/2 any of the list.

The `Manual` tab of Get WARP offers the same gateways at the end of its address
lists.

### Under the address

- The network of the phone has no IPv6, the address needs it and Detour is empty — a line with a
  warning sign: `No IPv6 on your network. Add an IPv4 WARP server in Detour to connect to this IPv6
  server.` With a handshake detour, where Detour is not available: `No IPv6 on your network. This address
  will not open with a handshake detour.` It follows the network; unknown — no
  line. The choice is not forbidden.
- At a gateway always: `All traffic of this server goes through the gateway, which a third party
  runs.`

The `Manual` tab has the same lines.

### The hint under Detour

Shown only while the server stands behind a gateway:

| Case | Text |
|------|------|
| Detour is empty, the network has IPv6 | `The gateway is reached over IPv6.` |
| Detour is empty, the network has no IPv6 | only the button `Use <server> as detour` |
| Detour is set | `IPv6 comes from <server>.` |
| The server in Detour has no IPv6 address of its own | orange: `<server> has no IPv6 address, the gateway will not answer. Choose another server.` |

IPv6 is judged by the network the phone uses now, without the VPN.

## Parameters

Section `nat64` of the pool file: `gateways` (`name`, `country`, `prefix`),
`wireguard` and `masque` (`server` — the IPv4 behind the gateway,
`ports` — the ports checked through gateways). The order of `gateways` is the
order of the search.

MTU of a server inside another WARP server: 1200 at WireGuard, 1150 at MASQUE. A server
moved to a gateway by hand and given a Detour gets the same limit in the built config and in
Test, unless its own MTU is lower; the server itself keeps its MTU.

Debug API: `GET /warp/servers`, `PATCH /nodes/{tag}` `{"server","port"}`,
`nat64` in the answer of `POST /warp/quick`.

## Rules and invariants

- **P26. A gateway counts only if it changed the exit.** The first gateway in
  order is taken whose answer has another `loc` and another `colo` than the
  direct server. The flag in the name is the `loc` of the answer, not the
  country of the gateway. **Witness:** unit "a gateway that keeps the country is
  passed over; the flag follows the check".
- **P27. Without gateways the run is still a success.** 1 and 2 are added as
  before; the tab names every server that was not added and the reason.
  **Witness:** unit "nothing through gateways: nothing found, every reason is
  given".
- **P28. Auto-select never takes a server whose whole traffic goes through a
  gateway.** With 3 or 4 the folder is a group chosen by hand (`Manual`); its
  first, default choice is the auto node `WARP auto` with the rest. Without them
  the folder stays an `Auto` group. **Witness:** unit "servers left out of
  auto-select: Manual view, the auto node is first and takes the rest; links
  point inside the folder".
- **P29. Address and port are saved together,** one edit of the source; the
  rest of the source stays. Changing the server does not change the port.
  **Witness:** units of the group "address and port in the source".
- **P30. The Server list of a MASQUE node has only what its HTTP version can
  open.** Auto: all. HTTP/3: no blocks. HTTP/2: no `162.159.198.1` and
  `162.159.199.1`. Every item names its HTTP versions; all but the addresses with
  both say "no handshake detour": it opens over HTTP/2 and moves to HTTP/3. With core
  1.15.0-lx.1-rc.19 the HTTP/3-only addresses say "handshake detour over UDP only",
  except in the mode Over HTTP/2, and the dice picks them too. A block
  puts a random address of it into the node, never one that has an item of its own.
  **Witness:** unit "lists: MASQUE addresses and blocks by the HTTP version".
- A gateway is asked twice before the next one.
- The Test button measures 5 with the VPN off too, through its whole chain.
  The Test of a folder with such servers waits 12 s: WireGuard repeats a lost
  handshake after 5 s.
- A server is not added when the one it goes through is no longer in the
  folder: without it the server would exit in the user's own country.
- Servers created before are not changed.

## Boundaries

- The gateways are public and free: their speed and life are not promised. All
  traffic of 3 and 4 goes through the gateway; of 5 — only the opening.
- No choice of country in Auto: the first gateway that fits is taken.
