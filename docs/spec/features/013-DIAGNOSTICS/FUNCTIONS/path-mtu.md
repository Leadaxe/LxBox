[English](path-mtu.md) · [Русский](path-mtu.ru.md)

# Path MTU — the largest packet the user's network lets through

Measured in the Diagnostics section and on the direct node, past the tunnel and without the core.

| Field | Value |
|-------|-------|
| Feature | [013-DIAGNOSTICS](../FEATURE.md) |
| Promises | P25 |
| State | ✅ written with the code, 2026-11-10 |

## What it does

Answers "everything hangs" on a network that silently drops large packets: an
operator black hole around 1280–1340 bytes kills WireGuard / AWG / MASQUE
tunnels with the default MTU. The **Path MTU** island on the Diagnostics tab of
the `direct` node sends ping packets of different sizes with "do not fragment"
over the physical network and shows the largest IP packet that got an answer,
plus the MTU to set on tunnel nodes.

## Parameters

| Parameter | Value |
|-----------|-------|
| Target | field, default `8.8.8.8`; an IP or a host name (resolved by the physical network's DNS, not the tunnel's); ▾ lists well-known addresses (Google, Cloudflare, Quad9, OpenDNS, Yandex, two IPv6); a port (`host:443`, `[v6]:443`) is silently dropped — ICMP has no ports |
| Upper bound | the MTU of the physical interface; 1500 when the system does not report it |
| Own limit (Upper limit) | a row under Target, opened by the gear in the island header; empty — up to the interface MTU; a number 576…9000 from the ▾ list (1500, 4000, 9000) or typed. With it sizes are probed up to it, above the interface MTU too. Not stored: reset on leaving the screen. A number out of range — Run is disabled, "From 576 to 9000" under the field. While a limit is set the row stays visible with the gear closed |
| Lower floor | 576 (IPv4 target) / 1280 (IPv6 target) |
| Reachability probe | 84 bytes |
| Attempts per size | up to 2, 1 s timeout each; "does not fit the interface" is not repeated |

## Inputs / Outputs

**Inputs:** the Target field, the Run / Stop button; the physical network
(interface, transport, MTU).

**Outputs:**

| What is visible | When |
|-----------------|------|
| "Interface  wlan0 (Wi-Fi) · MTU 1500" | at once, before a run |
| "Path MTU N" + "Network drops packets above N" | a size above N left and got no answer |
| "Path MTU N" + "Nothing is cut on the way. The limit is the interface MTU (N), it is set by the network, not by L×Box" | the interface MTU itself passed, or the next size did not fit the interface |
| "Path MTU N" + "Nothing is cut on the way" | an own limit below the interface MTU passed, or the interface MTU is unknown |
| "Recommended tunnel MTU": WireGuard / AWG ≤ N − 60 (IPv6 target: − 80), MASQUE ≤ N − 79 (IPv6 target: − 99) | with a result |
| "Path MTU below 576/1280" | even the floor size did not pass |
| "Target does not answer ping" | the small packet got no answer twice; no numbers, no recommendation |
| "No network" | no physical network |
| "Probes (N)", collapsed: "size · ok 38 ms / no reply / does not fit the interface" | after the first probe; filled as probes arrive |
| Copy button | copies the whole report as text, probes included |

Debug API: `POST /action/pathmtu[?target=]` — the same search, JSON answer
([reference](../../../../api/debug-api-reference.md)).

## Rules and invariants

- The result is the size of the **whole IP packet**, not the ping payload.
- Works with the VPN on and off: probes go through an ICMP socket bound to the
  physical network (and protected from the tunnel when the VPN is up); the
  system `ping` is not used.
- The search: the small packet, then the interface MTU (passed — done), then
  the floor, then a binary search to a difference of 1.
- A reply of any length counts (some servers cut the echo).
- Stop takes effect between probes; leaving the screen stops the run.
- Among nodes — only on `direct`: ICMP does not go through proxy nodes. The
  Path MTU tab of the Diagnostics section (menu) holds the same island; a
  running measurement survives switching the section's tabs.
- The network sets the limit, not the app: a packet with "do not fragment"
  larger than the interface MTU does not leave the device, the system refuses
  it at once. Above 1500 shows up only where the interface MTU is larger
  (jumbo frames, up to 9000) or the system understated it.
- The search with an own limit above the interface MTU: after the interface
  MTU, a probe one byte larger; did not fit or got no answer — done; passed
  (the system understated the MTU) — a probe of the limit and a binary search
  in between. An own limit not above the interface MTU is itself the first
  large probe.
- On a 9000 interface with a network that cuts large packets the search takes
  up to ~30 s.

## Boundaries

- A round trip: a reply of the same size has to come back.
- The path to the target may differ from the path to a node's server — the
  Target field is for that.
- Always-on VPN with "Block connections without VPN" may forbid bypassing the
  tunnel: the result is "Target does not answer ping".
- Measuring through proxy nodes or chain hops — not done.
- The HTTP check above it — [node diagnostics](../../009-NODE_HEALTH/FUNCTIONS/node-diagnostics.md).

## Revisions

| # | Revision | Status | Summary |
|---|----------|--------|---------|
| 1 | [725](../../../tasks/725-path-mtu-direct-diagnostics.md) | In progress | Path MTU island on the direct node, Debug API `/action/pathmtu` |
| 2 | [725](../../../tasks/725-path-mtu-direct-diagnostics.md) | In progress | Path MTU tab in the Diagnostics section; own search limit (gear, Upper limit, up to 9000); a note that the limit is the interface MTU and the network sets it |
| 3 | [725](../../../tasks/725-path-mtu-direct-diagnostics.md) | In progress | Probes are sent at exactly the size shown; before, they were 8 bytes smaller and the result was 8 bytes too high. The MASQUE recommendation counts the outer IP and UDP headers (− 79 / − 99 instead of − 51) |
