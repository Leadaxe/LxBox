[English](stun-check.md) · [Русский](stun-check.ru.md)

# STUN check — external address, latency and NAT type over UDP through the running core

| Field | Value |
|-------|-------|
| Feature | [013-DIAGNOSTICS](../FEATURE.md) |
| Promises | P27 |
| State | ✅ written from code, 2026-12-09 |

## What it does

Answers "calls and games do not connect over the VPN": the STUN [UDP] tab in
Diagnostics has the core send a STUN request over UDP and shows the external
address the server saw, the latency and, with servers that support it, the
NAT type with a verdict for peer-to-peer calls and games. By default the
request goes by the routing rules, and the tab shows its route stages like
URL Check.

## Parameters

| Control | Value |
|---------|-------|
| Server | combo box, default `stun.l.google.com:19302`; ▾ lists the ready servers by name (Cloudflare, Google, Twilio, Nextcloud, Yandex (Telemost), stunprotocol.org (NAT type), VoIPgate (NAT type)) and, below them, recent addresses; an own address is `host:port` (IPv6 in brackets, port 1–65535), otherwise "Enter host:port" |
| Through | `Core: routing rules` (default) or a node of the group selected on Home; the list has a search field |
| Time budget | 30 s for the three phases: binding, mapping, filtering |

The ready servers come from the diagnostics targets file shared with the
desktop launcher. Only the servers marked "(NAT type)" can tell the NAT
type. Recent addresses: up to 10, newest first, until the app exits; the
list is shared with the STUN block of node diagnostics.

## Inputs / Outputs

**Inputs:** the controls above, VPN state; phases, route stages and the
result of the core STUN test.

**Outputs:**

| What is visible | When |
|-----------------|------|
| "Checking…" / "Checking NAT mapping…" / "Checking NAT filtering…" | while the check runs |
| External address (with a copy button), Latency `N ms` | as soon as the core reports them |
| NAT mapping and NAT filtering: endpoint-independent / address-dependent / address and port dependent / unknown | the result, the server and the path support the NAT test |
| Verdict: "Open NAT: peer-to-peer calls and games work." / "Restricted NAT: calls and games usually work." / "Symmetric NAT: peer-to-peer calls and games may fail or go through relays." / "NAT type is unknown." | under the NAT rows |
| "NAT type was not determined: the server or the path does not support it." | the server or the path does not support the NAT test |
| "NAT type was not determined." | the budget ran out before the mapping result; address and latency stay |
| NAT filtering "no reply to the filtering test — treated as address and port dependent" | the budget ran out during the filtering phase |
| Route stage tree | `Core: routing rules` only |
| "No answer from the STUN server." | the server did not answer the first request |
| "The core could not run the STUN test through <path>: <error>" | another core failure |
| "Start VPN to run a check" | the VPN is off; Run is disabled |
| History block | after the first finished check |

## Rules and invariants

- Runs only with the VPN on, in the running core; one check at a time.
  While it runs, the button shows "Running…" and is disabled; there is no
  Stop.
- The VPN going down and leaving the Diagnostics screen end the check.
- **Verdict:** mapping endpoint-independent with filtering
  endpoint-independent is Open; mapping endpoint-independent with any other
  filtering is Restricted; mapping address-dependent or address and port
  dependent is Symmetric; otherwise unknown.
- A check that runs out of the 30 s budget keeps what it got (address,
  latency, mapping) and names what is missing instead of a bare timeout.
- A chosen node that has left the Home group is replaced by
  `Core: routing rules`.
- Changing Server or Through clears the shown result.
- **History:** the last 20 checks with a result or an error; a check ended by
  the VPN going down or by leaving the screen is not kept. A row shows `server · path`, the external address and the
  short NAT type, or the error. Open and Restricted are a success; Symmetric,
  unknown and a partial result are a warning. A tap shows that check's
  result, route stages and parameters with "Saved result from <time>",
  without a new run. History lives in memory until the app restarts.

## Boundaries

- The STUN block of one node or group in its details is part of
  [node diagnostics](../../009-NODE_HEALTH/FUNCTIONS/node-diagnostics.md).
- The NAT test method belongs to the core; the app draws the phases and the
  result.
- Through lists only the nodes of the group selected on Home.

## Revisions

| # | Revision | Status | Summary |
|---|----------|--------|---------|
| 1 | [774](../../../tasks/774-diagnostics-targets-stun.md) | Released v2.26.1 | STUN [UDP] tab: core STUN test through a node or by the routing rules, route stages, ready servers from the shared targets file, partial result on timeout |
| 2 | [778](../../../tasks/778-network-quality-test.md) | Released v2.26.2 | History of checks |
| 3 | [793](../../../tasks/793-node-picker-search.md) | Released v2.26.3 | Search in the Through list |
