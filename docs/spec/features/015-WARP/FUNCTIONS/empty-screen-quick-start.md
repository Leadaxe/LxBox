[English](empty-screen-quick-start.md) · [Русский](empty-screen-quick-start.ru.md)

# WARP quick start — working servers from an empty server list without settings

A new user who has no servers yet gets two working WARP nodes, folded into an
auto-select group, with one button and without opening any wizard.

| Field | Value |
|-------|-------|
| Feature | [015-WARP](../FEATURE.md) |
| Promises | P18–P24 (proposed, not in the feature's promise list until implemented) |
| State | ✍ draft, owner decisions of 2026-11-29 applied; one question open (default combination); not implemented |

## What it does

Where the user has no servers at all, the app offers two ways next to each
other: add your own servers, or take free WARP. One tap on WARP opens a
window that does everything in front of the user:

1. registers the device with Cloudflare WARP (or reuses a registration that is
   already on the device);
2. adds two standard nodes with fixed parameters and no questions: an
   AmneziaWG node (WireGuard with junk packets disguised as QUIC) and a MASQUE
   node;
3. puts both nodes into a new folder `WARP`, shown by default as an
   auto-select group;
4. checks both nodes;
5. ends with "ready" or "not ready" and an `OK` button.

The nodes are ordinary nodes: once added they behave like any other WireGuard
or MASQUE node — edit, share, export, back up.

If any step fails, the window shows which step failed and why, in plain words,
plus what to try next. "Nothing happened" is never an outcome.

For networks where WARP traffic itself gets through but the registration
request does not, the flow has two helpers: a diagnosis of where the
registration breaks, and an experimental retry with a split TLS ClientHello.

## Parameters

The user has no knobs in this flow. The values are fixed:

| Node | Parameter | Value |
|------|-----------|-------|
| AWG | Obfuscation | on, masquerade protocol QUIC, browser Chrome, Jc/Jmin/Jmax 4/40/70 |
| AWG | Endpoint | the fixed quick-start endpoint from the pool (not random) |
| AWG | Masquerade domain | the fixed quick-start domain from the pool |
| AWG | Bind to this device (reserved) | off (the wizard default with obfuscation) |
| AWG | Keepalive | 25 s |
| MASQUE | Transport | Auto (h3 → h2) |
| MASQUE | Endpoint IP / port | the fixed quick-start address and port from the pool |
| MASQUE | SNI | the fixed quick-start SNI from the pool |
| both | WARP+ license | none (free account) |
| both | Re-register | off: a registration already on the device is reused |
| folder | Name and view | `WARP`, exactly these two nodes; view "Auto" (one auto-select group) |

These differ from the "Get WARP" wizard defaults (obfuscation off, endpoint
`engage.cloudflareclient.com:2408`) on purpose: the plain WireGuard handshake
is the first thing DPI blocks.

**One stable combination, not a lottery.** The quick start does not
randomise: every user gets the same endpoint, port, SNI and masquerade
domain, chosen so that it works in most regions. The combination lives in
the endpoint pool as its own "quick start" entry, so it is replaced without
changing logic when Cloudflare or the blocks move. A region section of the
pool (`loc.<country>`, picked by "Usage region") may override it only where
the default is known to fail in that country.

Candidates to measure before release (owner's question 1): AWG
`162.159.192.1:2408` with masquerade domain `www.google.com`; MASQUE
`162.159.198.2:443` (the address answers both h3 and h2) with SNI
`www.cloudflare.com`. Not `engage.cloudflareclient.com:2408` — that endpoint
is dropped whole on Russian mobile networks.

## Inputs / Outputs

**Inputs:** a tap on the WARP button; the WireGuard and MASQUE registration
caches; responses of the Cloudflare registration API; the endpoint pool.

**Outputs:** two new nodes in the `WARP` folder; the WireGuard and MASQUE
registration caches; the progress window with the result; a registration
diagnosis record in the app log and in the support dump.

## What the user sees

**Entry points** — two, same button and same flow:

- the empty main screen (VPN off, zero real servers — the same condition as
  the existing "Add a server" hint): the "Add a server" block with "+",
  "Receive from phone", "Restore from backup" stays; next to it — the
  prominent button `Get free WARP servers`;
- the empty card of the Servers screen: the same button next to the existing
  "Get Public Test Servers"; nothing else there changes.

**The window** opens on tap and stays until `OK`:

- the terms line at the top:
  `By using WARP you agree to the Cloudflare WARP Terms of Service.` — with a
  link to Cloudflare's terms page. The same line, with the same link, is shown in the
  "Get WARP" wizard above `Register`;
- the steps with the current one marked: `Registering WireGuard account`,
  `Registering MASQUE account`, `Adding servers`, `Testing servers`. A step
  served from the cache is shown done with `(saved account)`. A failed step
  shows its diagnosis lines (helper a) right under it;
- the end:

| Outcome | What is shown |
|---------|---------------|
| Both nodes added, at least one answered the test | `Ready` + the latency of each node + `Connect` and `OK` |
| Both nodes added, neither answered | `Not ready: servers added, but neither responded` + the per-node error + hints: try another network, add your own servers; `OK` |
| One registration failed, the other succeeded | `Partly ready` — the node that succeeded is added and tested; the failed step with its diagnosis; `Try again` for the missing node; `OK` |
| Both registrations failed | `Not ready: couldn't register with Cloudflare` + the diagnosis of each attempt + `Try again`, `OK` |

## Rules and invariants

- **P18. The button appears only where there are no servers.** On the main
  screen — with the VPN off and zero real servers in the config and in the
  sources (the condition of
  [007-NODE_LIST · P11](../../007-NODE_LIST/FEATURE.md#promises)); on the
  Servers screen — when its source list is empty. Exceptions: not shown with
  the VPN on, including the emergency "config failed to load" state, because
  the server test needs the VPN off
  ([009-NODE_HEALTH · P9](../../009-NODE_HEALTH/FEATURE.md#promises)).
  **Witness:** `no witness` (not implemented).
- **P19. One tap — no questions.** Between the tap and the result there are no
  dialogs or fields. The VPN is not started by the flow: `Connect` is a
  separate tap, and the system VPN consent, if asked, follows it.
  **Witness:** `no witness`.
- **P20. The registration cache is respected.** If a WireGuard or MASQUE
  registration is already on the device (servers were deleted, a backup was
  restored), it is reused and no new registration is made for that transport
  ([P4](../FEATURE.md#promises)). Otherwise there are two registrations — two
  devices in Cloudflare's eyes. **Witness:** `no witness`.
- **P21. Each step's failure is named.** Steps in order: WireGuard
  registration (`POST /reg`), MASQUE registration (`POST /reg`), MASQUE
  enrollment (`PATCH /reg/{id}`), adding nodes, testing. The error shows the
  step, the host and the stage (see P23). The host-trying rules stay as in
  [P2](../FEATURE.md#promises): any HTTP response is final for that host.
  **Witness:** `no witness`.
- **P22. Partial success is kept.** A node whose registration succeeded is
  added even if the other one failed. Since the list is no longer empty after
  the first node, the missing node is added from the window (`Try again`) or
  later from the "Get WARP" wizard; the empty-screen button does not come
  back. A node added by `Try again` goes into the same `WARP` folder.
  **Witness:** `no witness`.
- **Nodes and folder.** The nodes get the usual WARP tags
  (`🔥⛈️ WARP (AWG 1.5)`, `🔥🎭 WARP (MASQUE)`, suffix ` 2`… if taken). The
  folder `WARP` (suffix ` 2`… if the name is taken) is created with the "Auto"
  view, so the user's Directions get one auto-select group instead of two
  nodes; "Tap to connect" works without settings. The folder's view and
  contents are then the user's to change as with any folder. Earlier WARP
  nodes are not touched ([P5](../FEATURE.md#promises)).
- **Test.** Right after adding, both nodes are tested with the regular server
  test (VPN off). The result is shown per node; the test does not delete or
  disable a node that did not answer.
- **No silent end.** The window always ends with a result; closing the app
  mid-way does not cancel registrations already done (their cache stays) and
  does not leave half-added nodes.
- **Secrets** of the registration never go into the log or the dump
  ([P16](../FEATURE.md#promises)).

### Helper (a) — where the registration breaks

- **P23. A registration failure is classified by stage.** For each host tried:
  `DNS` (the name did not resolve), `TCP` (connect timeout or refused), `TLS`
  (the handshake did not complete: reset, timeout or alert after
  ClientHello), `HTTP` (the server answered with a code), `Response` (the
  answer is not a valid registration). The user sees one line per host, e.g.
  `api.devices.cloudflare.com — TLS: connection reset after ClientHello`.
  **Witness:** `no witness`.
- The same record (time, network type, host, resolved address, stage, error,
  elapsed time; no keys or tokens) goes into the app log and into the support
  dump as "last WARP registration attempt".
- The same diagnosis is used by every registration path: this flow, the
  "Get WARP" wizard, the experiment and the Debug API `POST /warp` (the
  answer carries the stage per host).
- A `TLS` failure on every host is explained in the window: `Registration is
  blocked on this network. WARP itself may still work — add a WARP server
  from another device.` "Add a WARP server" is the ordinary node import: a
  link, a QR code, "Receive from phone" or a backup from a device where
  registration went through.

### Helper (b) — retry with the ClientHello split into TLS records

- **Measured on 2026-11-29** (Android phone, T2 LTE in Russia, no VPN, Wi-Fi
  off; a test client sending the same registration host and path):

  | Host | Plain | TCP split (1 byte / inside SNI / 5-byte pieces) | Two TLS records (at byte 1 / inside SNI) |
  |------|-------|------------------------------------------------|------------------------------------------|
  | `api.devices.cloudflare.com` | passes | passes | passes |
  | `api.cloudflareclient.com` | TCP connects, then silence after ClientHello — 6 s timeout, every time | same timeout, every variant | passes, ~0.1–0.2 s, every time, both addresses |

  On a home Wi-Fi network everything passed, but that network's router
  intercepts traffic, so it is not evidence.
- **What this shows.** On this network the block is "silence after
  ClientHello", not a reset; cutting the ClientHello into TCP segments does
  not help; splitting it into two TLS records does. The request can be sent
  this way by the app itself, without the core.
- **What it does not show.** On this network the first host already passes
  without tricks, so the user would register anyway. No network has been
  seen yet where both hosts are blocked and the split saves the
  registration. One operator, one day.
- **P24. Attempt order: all hosts plain, then the split round.** Automatic,
  no button (owner decision 2026-11-29):
  1. `api.devices.cloudflare.com` — plain;
  2. `api.cloudflareclient.com` — plain;
  3. if neither gave an HTTP response — the same hosts in the same order with
     the ClientHello split into two TLS records (TCP segments are not cut).

  Conditions and exceptions:
  - any HTTP response, from any attempt, is final — no further attempts
    ([P2](../FEATURE.md#promises));
  - the split round takes only hosts whose plain attempt failed at the `TLS`
    stage (reset, or no answer to ClientHello within the timeout) with TCP
    connected; a host that failed at `DNS` or `TCP` is skipped — splitting
    cannot help there;
  - the host that answered serves the rest of the flow (MASQUE enrollment,
    license) in the same mode, plain or split.

  **Witness:** `no witness`.
- The attempt is marked in the diagnosis (`TLS (split ClientHello)`), so field
  reports show how often it saves a registration.

## Boundaries — not done now

- **No silent endpoint search.** On failure the flow does not quietly try
  other endpoints or ports for ~30 s; it reports and stops. Choosing other
  endpoints remains the wizard's and the experiment's job.
- No special "WARP account import": a WARP node from another device comes in
  as any node does (link, QR, "Receive from phone", backup).
- No registration through another node or detour; no "register via a proxy".
- No WARP+ license in this flow (the wizard has it).
- No auto-start of the VPN after success.
- No removal of the Cloudflare device on repeated attempts (as in the wizard).

## Owner decisions (2026-11-29)

- Entry points: the empty main screen and the empty Servers card.
- Grouping: a folder of the two nodes whose default view is the auto-select
  group.
- Stage diagnosis: in every registration path, including the wizard and the
  Debug API.
- No auto-connect: a separate `Connect` button.
- The Cloudflare terms line sits in the progress window, and the same line
  is added to the "Get WARP" wizard above the `Register` button (today the
  wizard has none).
- The nodes use one stable default combination that works in most regions,
  not random values; a region may override it in the pool.
- No separate account import: nodes are standard, they travel as standard
  nodes.
- The split ClientHello is automatic, as a second round after all hosts
  failed plain (order in P24).

## Open questions for the owner

1. **The default combination.** Recommendation: take the candidates above,
   measure them through the real core on Russian LTE (two operators) and on
   one foreign network before release; fix the winners in the pool's quick
   start entry.

## Docs to update

`[deferred till release]`: `CHANGELOG.md` (Unreleased — the new button);
`FEATURE.md` of 015-WARP — move P18–P24 into the promise list with
witnesses; 007-NODE_LIST empty-states — the new button in the "no real
servers" row; `docs/api/debug-api-reference.md` — the stage diagnosis in the
`POST /warp` answer.

## Revisions

| # | Revision | Status | Summary |
|---|----------|--------|---------|
| — | — | Draft | Not implemented; spec awaits the owner's approval |
