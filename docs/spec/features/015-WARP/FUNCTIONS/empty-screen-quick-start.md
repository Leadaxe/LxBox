[English](empty-screen-quick-start.md) · [Русский](empty-screen-quick-start.ru.md)

# WARP quick start — working servers from an empty server list without settings

A new user who has no servers yet gets two working WARP nodes, folded into an
auto-select group, with one button and without opening any wizard.

| Field | Value |
|-------|-------|
| Feature | [015-WARP](../FEATURE.md) |
| Promises | P18–P25 (proposed, not in the feature's promise list until implemented) |
| State | implemented on develop, accepted on the emulator 2026-11-29; real bypass on T2 LTE not verified with this build |

## Goal

The simplest possible mode for a new user: one button, and that's it. No
fields, no choices, no knowledge of protocols, endpoints or Cloudflare; the
user presses the button and gets working servers or an honest "not ready".

## What it does

Where the user has no servers at all, the app offers two ways next to each
other: add your own servers, or take free WARP. One tap on WARP opens the
"Get WARP" wizard on its `Auto` tab and starts at once; the tab does
everything in front of the user, in two stages.

**Stage 1 — registration.** The device is registered with Cloudflare WARP
twice: a WireGuard account and a MASQUE account (the MASQUE one in two
requests: registration, then enrollment of its key). A registration that is
already on the device is reused.

**Stage 2 — finding a working combination.** For each transport the app
makes 10 candidate nodes on the same account: the first with the default
values, the other nine with different addresses, ports and domains from the
endpoint pool. The candidates of one transport are tested one after another
in candidate order, the two transports side by side; a transport stops at
its first candidate that answers. That candidate is kept; the others are
never added to the server list.

The two kept nodes — AmneziaWG (WireGuard with junk packets disguised as
QUIC) and MASQUE — go into a new folder `WARP`, shown by default as an
auto-select group. The tab ends with "ready" or "not ready" and `OK`.

The nodes are ordinary nodes: once added they behave like any other WireGuard
or MASQUE node — edit, share, export, back up.

If any step fails, the tab shows which step failed and why, in plain words,
plus what to try next. "Nothing happened" is never an outcome.

For networks where WARP traffic itself gets through but the registration
request does not, stage 1 has two helpers: a diagnosis of where the
registration breaks, and a retry with the ClientHello split into TLS records.

## Parameters

The user has no knobs in this flow.

Fixed for all candidates:

| Transport | Parameter | Value |
|-----------|-----------|-------|
| AWG | Obfuscation | on, masquerade protocol QUIC, browser Chrome, Jc/Jmin/Jmax 4/40/70 |
| AWG | Bind to this device (reserved) | off (the wizard default with obfuscation) |
| AWG | Keepalive | 25 s |
| MASQUE | Transport | Auto (h3 → h2) |
| both | WARP+ license | none (free account) |
| both | Re-register | off: a registration already on the device is reused |

Candidate 1 — the defaults:

| Transport | Endpoint | Domain |
|-----------|----------|--------|
| AWG | `162.159.192.1:2408` | masquerade domain `www.microsoft.com` |
| MASQUE | `162.159.198.2:443` (the address answers both h3 and h2) | SNI `www.microsoft.com` |

Not `engage.cloudflareclient.com:2408` — that endpoint is dropped whole on
Russian mobile networks. Not `www.google.com` as the AWG masquerade domain or
the MASQUE SNI — the owner rated it worse. The defaults live in the endpoint pool, so they
are changed without changing logic; a region section of the pool
(`loc.<country>`, picked by "Usage region") may override them.

Candidates 2–10 — built from the pool, region applied, no two alike:

| Transport | Address | Port | Domain |
|-----------|---------|------|--------|
| AWG | random from the WireGuard blocks | from the WireGuard port set, extra ports included | masquerade domain from the WireGuard domain pool |
| MASQUE | from the h3 hosts with an h3 port, or from the h2 block (minus exclusions) with an h2 port | per that set | SNI from the MASQUE SNI pool |

| Folder | Value |
|--------|-------|
| Name and view | `WARP`, the two kept nodes; view "Auto" (one auto-select group). With servers through a NAT64 gateway — up to five nodes and the view "Manual" with an auto node first: [nat64-gateways.md](nat64-gateways.md) |

## Inputs / Outputs

**Inputs:** a tap on the WARP button; the WireGuard and MASQUE registration
caches; responses of the Cloudflare registration API; the endpoint pool and
region; the results of the candidates' test run.

**Outputs:** up to two new nodes in the `WARP` folder; the WireGuard and
MASQUE registration caches; the `Auto` tab with the result; a record of
the registration diagnosis and of every candidate's test result in the app
log and in the support dump.

## What the user sees

**The "Get WARP" wizard has two tabs:** `Auto` (this flow, no fields) and
`Manual` (today's wizard with all its fields: transport, obfuscation,
endpoint, SNI, WARP+ license, Re-register). `Auto` is the default tab
everywhere.

**Entry points** — three:

- the empty main screen (VPN off, zero real servers — the same condition as
  the existing "Add a server" hint): the "Add a server" block with "+",
  "Receive from phone", "Restore from backup" stays; next to it — the
  prominent button `Get free WARP servers`;
- the empty card of the Servers screen: the same button next to the existing
  "Get Public Test Servers"; nothing else there changes;
- the Servers screen menu item "Get WARP".

Conditions: the empty-screen buttons open the wizard on `Auto` and start
the flow at once — one tap in total. The menu item opens the wizard on
`Auto` and waits for the `Get WARP` button, so the user can switch to
`Manual` first. Switching tabs while the flow runs is not possible; after
the result both tabs are available again.

**The header** is the same on both tabs: the Cloudflare cloud, the title
`Cloudflare WARP`, the tab's description and the terms line under it. On `Auto`
it is shown until the flow starts, above the `Get WARP` button.

**The `Auto` tab** while the flow runs and until `OK`:

- no header; the terms line at the top:
  `By using WARP you agree to the Cloudflare terms.` (one line) — with a
  link to Cloudflare's terms page. The same line, with the same link, is in
  the header of both tabs;
- the steps with the current one marked: `Registering WireGuard account`,
  `Registering MASQUE account`, `Testing candidates`, `Testing NAT64
  gateways`, `Adding servers`. A
  registration served from the cache is shown done with `(saved account)`. A
  failed step shows its diagnosis lines (helper a) right under it;
- after the test, one line per transport, e.g.
  `AWG: #3 answered (120 ms), #1–#2 silent`,
  `MASQUE: none of 10 answered`;
- the end:

| Outcome | What is shown |
|---------|---------------|
| A candidate answered on both transports | `Ready` + the latency of each kept node + `Connect` and `OK` |
| A candidate answered on one transport only | `Partly ready` — the kept node is added; the other transport's line says nothing answered; `Try again` for it; `OK` |
| Registered, but no candidate answered on either transport | `Not ready: no working WARP server on this network` + hints: try another network, add your own servers; `Try again`, `OK` |
| One registration failed | the other transport goes on as above; the failed registration with its diagnosis; `Try again` for it |
| Both registrations failed | `Not ready: couldn't register with Cloudflare` + the diagnosis of each attempt + `Try again`, `OK` |
| The L×Box VPN is off, but the app's network goes through a VPN (another app's, or ours left behind) | nothing is registered or tested; `Not ready: another VPN is using this phone's network. Turn it off, then try again.` + `Try again`, `OK` |

While the candidates are tested the screen stays on; it is released when the
run ends, also when the wizard was closed meanwhile (with the screen off the
phone puts the app to sleep and the test stalls; owner, 2026-12-10).

## Rules and invariants

- **P18. The button appears only where there are no servers.** On the main
  screen — with the VPN off and zero real servers in the config and in the
  sources (the condition of
  [007-NODE_LIST · P11](../../007-NODE_LIST/FEATURE.md#promises)); on the
  Servers screen — when its source list is empty. Exceptions: not shown with
  the VPN on, including the emergency "config failed to load" state, because
  the server test needs the VPN off
  ([009-NODE_HEALTH · P9](../../009-NODE_HEALTH/FEATURE.md#promises)).
  **Witness:** `no witness`.
- **P19. One tap — no questions.** Between the tap and the result there are no
  dialogs or fields. The VPN is not started by the flow: `Connect` is a
  separate tap, and the system VPN consent, if asked, follows it.
  **Witness:** `no witness`.
- **P20. The registration cache is respected.** If a WireGuard or MASQUE
  registration is already on the device (servers were deleted, a backup was
  restored), it is reused and no new registration is made for that transport
  ([P4](../FEATURE.md#promises)). Otherwise there are two registrations — two
  devices in Cloudflare's eyes. All 10 candidates of a transport use the
  same registration. **Witness:** `no witness`.
- **P21. Each step's failure is named.** Steps in order: WireGuard
  registration (`POST /reg`), MASQUE registration (`POST /reg`), MASQUE
  enrollment (`PATCH /reg/{id}`), the candidates' test, adding nodes. The
  error shows the step, the host and the stage (see P23). **Witness:**
  `no witness`.
- **P22. Partial success is kept.** A transport with a kept node gets its node
  even if the other transport failed at registration or found no working
  candidate. Since the list is no longer empty after the first node, the
  missing node is added from the tab (`Try again`) or later from the
  `Manual` tab; the empty-screen button does not come back. A node added
  by `Try again` goes into the same `WARP` folder. **Witness:**
  `no witness`.
- **P25. Candidates in order, one winner per transport.** Conditions:
  - exactly 10 candidates per registered transport: candidate 1 — the
    defaults, candidates 2–10 — from the pool, no two with the same address,
    port and domain;
  - the candidates of one transport are tested strictly one after another,
    in candidate order, by the regular server test (VPN off); the two
    transports are tested side by side. Reason: all 10 candidates share one
    account key, and the server keeps one session per key, so candidates
    tested at the same time knock each other out and give false timeouts;
  - a transport stops at its first candidate that answers, and that
    candidate is kept: the defaults win whenever they work; candidates after
    it are not tested;
  - candidates that were not kept leave no trace in the server list, the
    config or the folders; their results stay only in the log and the dump.

  Exceptions: a transport whose registration failed has no candidates; a
  transport with no answering candidate gets no node — the flow does not add
  a node known to be dead. `Try again` builds a new set of 10 for that
  transport (candidate 1 again the defaults, 2–10 drawn anew). **Witness:**
  `no witness`.
- **Nodes and folder.** The kept nodes get the usual WARP tags
  (`WARP WireGuard`, `WARP MASQUE`, suffix ` 2`… if taken; before v2.27.6
  `🔥⛈️ WARP (AWG 1.5)`, `🔥🎭 WARP (MASQUE)`). The
  folder `WARP` (suffix ` 2`… if the name is taken) is created with the "Auto"
  view, so the user's Directions get one auto-select group instead of two
  nodes; "Tap to connect" works without settings. The folder's view and
  contents are then the user's to change as with any folder. Earlier WARP
  nodes are not touched ([P5](../FEATURE.md#promises)).
- **No silent end.** The tab always ends with a result; closing the app
  mid-way does not cancel registrations already done (their cache stays) and
  leaves neither candidates nor half-added nodes.
- **Secrets** of the registration never go into the log or the dump
  ([P16](../FEATURE.md#promises)).

### Helper (a) — where the registration breaks

- **P23. A registration failure is classified by stage.** For each host tried:
  `DNS` (the name did not resolve), `TCP` (connect timeout or refused), `TLS`
  (the handshake did not complete: reset, timeout or alert after
  ClientHello), `HTTP` (the server answered with a code), `Response` (the
  answer is not a valid registration). The user sees one line per host, e.g.
  `api.devices.cloudflare.com — TLS: no answer after ClientHello`.
  **Witness:** `no witness`.
- The same record (time, network type, host, resolved address, stage, error,
  elapsed time; no keys or tokens) goes into the app log and into the support
  dump as "last WARP registration attempt".
- The same diagnosis is used by every registration path: this flow, the
  "Get WARP" wizard, the experiment and the Debug API `POST /warp` (the
  answer carries the stage per host).
- A `TLS` failure on every host, split round included, is explained in the
  tab: `Registration is blocked on this network. WARP itself may still
  work — add a WARP server from another device.` "Add a WARP server" is the
  ordinary node import: a link, a QR code, "Receive from phone" or a backup
  from a device where registration went through.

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
  no button:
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
- The attempt is marked in the log and the dump (mode `split`, per host), so
  field reports show how often it saves a registration.
- **A registration that went through only thanks to the split says so, but
  not how.** The step on the tab is shown done with a second line:
  `Bypassed a network restriction.` No visible text on the tab names the
  method (no "split", "fragment", "ClientHello"); the diagnosis lines in the
  tab show a split attempt the same as a plain one. The method is written
  only to the log and the dump. A registration that passed plain gets no
  such line.

## Boundaries — not done now

- No search beyond the 10 candidates of one press: no background re-search,
  no growing the set. `Try again` is a new press with a new set.
- No keeping of several winners per transport: one node per transport.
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
- The Cloudflare terms line is on both tabs of the wizard: in the
  header under the description, and at the top of `Auto` once the flow starts.
- The flow is the `Auto` tab of the "Get WARP" wizard, `Auto` is the default
  tab everywhere; the empty-screen buttons start it at once.
- No separate account import: nodes are standard, they travel as standard
  nodes.
- The split ClientHello is automatic, as a second round after all hosts
  failed plain (order in P24).
- Two stages: registration, then 10 candidates per transport — the defaults
  first, then combinations from the pool; one node kept per transport, the
  rest dropped. Candidates of one transport are tested in order, stopping at
  the first that answers (implementation decision: they share one account
  key, so testing them at once gives false timeouts). Not a fixed combination measured
  on many networks in advance.
- The default AWG masquerade domain and MASQUE SNI are `www.microsoft.com`,
  not `www.google.com`.

## Open questions for the owner

None.

## Docs to update

`[deferred till release]`: `CHANGELOG.md` (Unreleased — the new button);
`FEATURE.md` of 015-WARP — move P18–P25 into the promise list with
witnesses; 007-NODE_LIST empty-states — the new button in the "no real
servers" row; `docs/api/debug-api-reference.md` — the stage diagnosis in the
`POST /warp` answer.

## Revisions

| # | Revision | Status | Summary |
|---|----------|--------|---------|
| — | — | Draft | Not implemented; spec awaits the owner's approval |
