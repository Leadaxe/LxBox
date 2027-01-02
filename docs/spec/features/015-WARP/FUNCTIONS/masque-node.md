[English](masque-node.md) · [Русский](masque-node.ru.md)

# WARP MASQUE node — WARP over HTTP/3 or HTTP/2

A MASQUE node needs its own MASQUE registration, separate from the WireGuard
one.

| Field | Value |
|-------|-------|
| Feature | [015-WARP](../FEATURE.md) |
| Promises | P9, P10, P11, P12 |
| State | ✅ written from code, 2026-09-28 |

## What it does

The Transport = MASQUE switch gives the same WARP over a different transport:
IP packets inside HTTP/3 (QUIC) or HTTP/2 (TCP) to Cloudflare — from outside
it is ordinary HTTPS on 443 and neighbouring ports, and the exit is often in a
different country. The node is a sing-box-lx core `masque` outbound with the
`cloudflare` profile.

## Parameters

| Parameter | Core key | Values | Default |
|-----------|----------|--------|---------|
| Transport | `vhttp` | Auto (h3 → h2) · HTTP/3 (QUIC) · HTTP/2 (TCP) | Auto in the wizard; `h3` for a link without `vhttp`, the generator's h3 node and the Debug API |
| Endpoint IP | `server` | IP; presets per transport; 🎲 | empty = the registration server (shown as a hint) |
| Port | `server_port` | the transport's port set + input | the first port of the set |
| SNI | `tls.server_name` | domain; MASQUE SNI pool; 🎲 | random from the pool |
| Idle timeout (min) | `idle_timeout` | minutes → `Nm`; empty/0 — not written | empty |
| Keep-alive (sec) | `keep_alive_period` | seconds → `Ns`; unavailable with HTTP/2 | empty |
| Fixed | `profile: cloudflare`, `mtu: 1300`, `ip`/`ipv6` from the registration | — | — |

WARP MASQUE: MTU 1300 by default for new nodes (owner's call 22.12.2026; at 1280
QUIC over IPv6 through WARP does not come up — the browser's first packet is 1298
bytes). A node you already have keeps the `mtu` of its link (1280); a link
without `mtu` still parses to 1280.

## Inputs / Outputs

**Inputs:** a MASQUE registration (cache or fresh), wizard input, the pool's
MASQUE section.

**Outputs:** a single server with the link `masque://<key>@<server>:<port>?
publickey=…&address=…&profile=cloudflare&vhttp=…&mtu=1300[&sni=…]
[&idle_timeout=…][&keep_alive=…]#…`; in the config — a `masque` outbound in
the new schema. Tag `🔥🎭 WARP (MASQUE)`, a taken one — the suffix ` 2`…; the
snack "Added MASQUE node"; on a build failure — "Invalid MASQUE config".

## Rules and invariants

- **Core schema.** Only `vhttp` and the nested `tls{}` are written to the
  config; the old root `network`/`sni` are never written (the old and new
  name with different values — the core refuses). An empty SNI — no `tls`
  block, the core decides. The wizard does not set `tls.disable_sni`.
- **Old links.** The `network=` parameter in `masque://` is not read
  (contract 0.8.0): such a link is parsed, but the HTTP version is taken by
  default — `h3`. A link without `vhttp` — an explicit `h3`, not `auto`; a
  junk value → `h3` with a registry warning.
- **The HTTP version belongs to the node.** It is not written to the
  registration cache; one registration spawns nodes of any version, the WARP
  node's identity does not depend on the version.
- **Changing it later.** The settings of the server have the list HTTP version under
  Server and Port: Auto, HTTP/3, HTTP/2. It shows what the server has and writes at
  once; a server nobody touched stays as it is. HTTP/2 is off while a handshake
  detour is chosen, a handshake detour is off with HTTP/2, each with the reason.
  An address that does not take the chosen version: the field says so and has a button
  with one that does, nothing changes by itself.
  Debug API: `vhttp` in `PATCH /nodes/{tag}`.
- **Handshake detour: the mode.** Under the warm-up, only with a jump server chosen: Auto
  (its UDP first, if that fails a temporary HTTP/2 tunnel), UDP only, Over HTTP/2. Core
  from `1.15.0-lx.1-rc.19`; on an older one the line is grey and names the version. In
  the record, the backup, the graph and the checks the keys are flat
  (`handshake_detour`, `…_warmup`, `…_mode`; Auto is no key); the last step of the build
  writes them as the block `handshake` for a core from rc.19, and flat without the mode,
  with a report code, for an older one. A block in the JSON of a node is taken apart on
  reading, a foreign tag in it has no effect. A node with a jump server never gets into
  the config without it. The Tunnel section shows the step of the opening, the way the
  tunnel was opened and the reason of a failure in words; while it opens, it is asked
  once a second. Debug API: `handshake_detour_mode` in `PATCH /nodes/{tag}`. **Witness:**
  units "rc.19: ключи блоком handshake", "rc.18: ключи плоские", "через jump-сервер:
  шаги и причины отказа".
- **IP:port.** A set IP or port goes only into the node, the cache keeps the
  registration server. What the person typed or picked stays on a
  transport change; if the address does not take the new version, the same advice
  with a button stands under it. Any address and any port from 1 to 65535 can be typed.
- **The list of hosts depends on the transport.** Auto — all addresses and blocks,
  h3 — no blocks, h2 — no `.198.1` and `.199.1`; the marks are those of the
  [server settings](nat64-gateways.md). A block puts in a random address of it. 🎲: h3 — from the h3 hosts, h2/Auto — a random address of the block
  except exclusions; port — with h3 and Auto 443 or 8443, with h2 any of the set.
- **SNI, timeouts** are applied to the cache without a new registration.
- **TLS fragmentation** (a global setting) reaches the node with `h2` and
  `auto`, not under a detour; with `h3` — silently not.

## Boundaries

- WARP+ and AWG obfuscation are not provided for MASQUE.
- Automatic fallback of `auto` from h3 to h2, remembering the winner, timeout
  defaults — core behaviour (the core's FEATURE 009-MASQUE_WARP).
- The `standard` profile, importing foreign MASQUE configs — outside the
  feature (parsing — 002-NODE_IMPORT).

## Revisions

| # | Revision | Status | Summary |
|---|----------|--------|---------|
| 1 | [130F](../../../tasks/130F-masque-warp-transport/spec.md) | Released v2.9.0 | MASQUE transport, `masque` outbound, SNI and timeouts in the wizard |
| 2 | [305](../../../tasks/305-masque-endpoint-h2-pool-and-override.md) | implemented, device-verified | Manual IP:port, ports per transport, override only into the node |
| 3 | [393](../../../tasks/393-masque-config-schema-migration.md) | Released v2.20.8 | `vhttp` + `tls{}` instead of `network`/`sni`, the HTTP version belongs to the node |
| 4 | [402](../../../tasks/402-direction-chain-label-removed.md) | Done (part B) | `vhttp=auto` — the wizard default |
| 5 | [420](../../../tasks/420-masque-pool-per-transport.md) | Done (unit) · DEVICE-PENDING | Hosts per transport, preset host reset on transport change |
