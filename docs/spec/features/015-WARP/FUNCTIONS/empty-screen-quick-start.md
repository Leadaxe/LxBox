[English](empty-screen-quick-start.md) · [Русский](empty-screen-quick-start.ru.md)

# WARP quick start — working servers from the empty main screen without settings

A new user who has no servers yet gets two working WARP nodes in an
auto-select group with one button, without opening any wizard.

| Field | Value |
|-------|-------|
| Feature | [015-WARP](../FEATURE.md) |
| Promises | P18–P26 (proposed, not in the feature's promise list until implemented) |
| State | ✍ draft for the owner's approval, 2026-11-29; not implemented |

## What it does

On the empty main screen (no servers at all) the app offers two ways next to
each other: add your own servers, or take free WARP. One tap on WARP:

1. registers the device with Cloudflare WARP (or reuses a registration that is
   already on the device);
2. adds two nodes with fixed parameters and no questions: an AmneziaWG node
   (WireGuard with junk packets disguised as QUIC) and a MASQUE node;
3. puts both nodes into one auto-select group, which becomes the selected
   node of the default Direction;
4. immediately checks both nodes and shows the result.

If any step fails, the user sees which step failed and why, in plain words,
plus what to try next. "Nothing happened" is never an outcome.

The same flow has three registration helpers for networks where WARP traffic
itself gets through but the registration request does not: a diagnosis of
where the registration breaks, an experimental retry with a split TLS
ClientHello, and import of a WARP registration from another device or from
the desktop launcher.

## Parameters

The user has no knobs in this flow. The values are fixed:

| Node | Parameter | Value |
|------|-----------|-------|
| AWG | Obfuscation | on, masquerade protocol QUIC, browser Chrome, Jc/Jmin/Jmax 4/40/70 |
| AWG | Endpoint | random from the pool's WireGuard blocks for the current region (as the wizard does when obfuscation is turned on) |
| AWG | Masquerade domain | random from the pool |
| AWG | Bind to this device (reserved) | off (the wizard default with obfuscation) |
| AWG | Keepalive | 25 s |
| MASQUE | Transport | Auto (h3 → h2) |
| MASQUE | Endpoint IP / port | the server from the registration / the first port of the set |
| MASQUE | SNI | random from the pool |
| both | WARP+ license | none (free account) |
| both | Re-register | off: a registration already on the device is reused |
| group | Kind and name | auto-select (urltest) group `WARP` holding exactly these two nodes |

These differ from the "Get WARP" wizard defaults (obfuscation off, endpoint
`engage.cloudflareclient.com:2408`) on purpose: the plain WireGuard handshake
is the first thing DPI blocks.

The account terms line — see "What the user sees".

## Inputs / Outputs

**Inputs:** a tap on the WARP button; the WireGuard and MASQUE registration
caches; responses of the Cloudflare registration API; the endpoint pool and
region; for import — a file or clipboard text.

**Outputs:** two new nodes and the `WARP` auto-select group; the WireGuard and
MASQUE registration caches; a result screen (success, partial success or
failure with the failed step); a registration diagnosis record in the app log
and in the support dump.

## What the user sees

Empty main screen (VPN off, zero real servers — the same condition as the
existing "Add a server" hint):

- the existing "Add a server" block with "+", "Receive from phone", "Restore
  from backup" stays;
- a new prominent button `Get free WARP servers` with one line under it:
  `Cloudflare WARP: free, no account needed. Two servers are added and tested automatically.`;
- a line about Cloudflare's terms: `⟦OWNER-TEXT: CLOUDFLARE TERMS LINE⟧` —
  the text is written by the owner; the line is not shipped while the
  placeholder is in place;
- a secondary link `I already have a WARP account` — import (see below).

During the flow — a progress list of steps with the current one marked:
`Registering WireGuard account`, `Registering MASQUE account`,
`Adding servers`, `Testing servers`. A step served from the cache is shown
as done with `(saved account)`.

Result:

| Outcome | What is shown |
|---------|---------------|
| Both nodes added, at least one answered the test | `WARP is ready` + the latency of each node + `Connect` button |
| Both nodes added, neither answered | `Servers added, but neither responded` + the per-node error + hints: try another network, add your own servers |
| One registration failed, the other succeeded | the node that succeeded is added and tested; the failed step is shown with its diagnosis and a `Try again` button for the missing node |
| Both registrations failed | `Couldn't register with Cloudflare` + the diagnosis of each attempt + `Try again`, `Import WARP account`, `Add your own server` |

## Rules and invariants

- **P18. The button appears only on the truly empty screen.** Shown with the
  VPN off and zero real servers in the config and in the sources (the
  condition of [007-NODE_LIST · P11](../../007-NODE_LIST/FEATURE.md#promises)).
  Exceptions: not shown with the VPN on, including the emergency "config
  failed to load" state, because the server test needs the VPN off
  ([009-NODE_HEALTH · P9](../../009-NODE_HEALTH/FEATURE.md#promises)).
  **Witness:** `no witness` (not implemented).
- **P19. One tap — no questions.** Between the tap and the result there are no
  dialogs or fields, except the system VPN consent if the user then presses
  `Connect`. **Witness:** `no witness`.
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
  added even if the other one failed. Since the screen is no longer empty
  after the first node, the missing node is added from the result screen
  (`Try again`) or later from the "Get WARP" wizard; the empty-screen button
  does not come back. **Witness:** `no witness`.
- **Nodes and group.** The nodes get the usual WARP tags
  (`🔥⛈️ WARP (AWG 1.5)`, `🔥🎭 WARP (MASQUE)`, suffix ` 2`… if taken). Both go
  into one `WARP` group of the auto-select kind; the group is selected in the
  default Direction so that "Tap to connect" works without settings. Earlier
  WARP nodes are not touched ([P5](../FEATURE.md#promises)).
- **Test.** Right after adding, both nodes are tested with the regular server
  test (VPN off). The result is shown per node; the test does not delete or
  disable a node that did not answer.
- **No silent end.** The flow always ends on the result screen; leaving the
  screen mid-way does not cancel registrations already done (their cache
  stays) and does not leave half-added nodes.
- **Secrets** of the registration and import never go into the log or the
  dump ([P16](../FEATURE.md#promises)).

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
- A `TLS` failure on every host while the WARP data plane may still work is
  explained in the message: `Registration is blocked on this network. WARP
  itself may still work — import an account from another device.`

### Helper (b) — split ClientHello retry (unverified hypothesis)

- **Status: an unverified hypothesis.** Two unknowns: whether a split
  ClientHello gets through the blocks seen on registration, and whether the
  app's own registration request can be sent this way at all (today TLS
  fragmentation is a property of the core config,
  [016-DPI_HARDENING](../../016-DPI_HARDENING/FEATURE.md), while registration
  is a direct request from the app).
- **P24. The retry runs only after a TLS-stage failure.** Conditions, all
  required: the plain attempt to this host failed at the `TLS` stage; the
  host's TCP connect succeeded. Exceptions: no retry after `DNS`, `TCP`,
  `HTTP` or `Response` failures — splitting cannot help there (for example
  `api.cloudflareclient.com`, which is silent on TCP from Russia).
  **Witness:** `no witness`.
- The attempt is marked in the diagnosis (`TLS (split ClientHello)`), so field
  reports tell whether the hypothesis holds. If it never helps, the helper is
  removed.

### Helper (c) — import an existing WARP registration

- **Explicit exception to "the key is born on the device".** Import brings a
  private key created elsewhere. It is a deliberate user action; the key came
  from the user's own device or launcher.
- **P25. Import adds nodes without a registration request.** After import the
  flow continues from "Adding servers" using the imported registration; no
  request goes to Cloudflare. **Witness:** `no witness`.
- Sources: the `warp[]` entries of an LX Backup file (file or clipboard),
  including a backup made by the desktop launcher if it carries `warp[]`
  (not confirmed — open question 6). Only `warp[]` is taken from the file;
  servers, settings and the rest of the backup are not applied.
- An entry without the private key or the peer key is rejected with a
  message, as on restore ([P17](../FEATURE.md#promises)).
- **P26. Import does not silently replace a live registration.** If a
  registration of the same transport is already on the device, the user is
  asked `Replace the saved WARP account?`; without a yes the existing one
  stays. (A full backup restore keeps its current rule: it never replaces a
  live registration.) **Witness:** `no witness`.
- One imported transport is enough: a WireGuard-only import gives the AWG node
  and offers to register MASQUE.

## Boundaries — not done now

- **No silent endpoint search.** On failure the flow does not quietly try
  other endpoints or ports for ~30 s; it reports and stops. Choosing other
  endpoints remains the wizard's and the experiment's job.
- No registration through another node or detour; no "register via a proxy".
- No WARP+ license in this flow (the wizard has it).
- No auto-start of the VPN after success: `Connect` is a separate tap (open
  question 4).
- No removal of the Cloudflare device on repeated attempts (as in the wizard).
- The "Get WARP" wizard, the experiment and the Debug API `POST /warp` keep
  their behavior; whether they also get the stage diagnosis — open question 3.

## Open questions for the owner

1. **Where the button lives.** Recommendation: on the empty main screen only;
   the Servers screen's empty card (with "Get Public Test Servers") gets the
   same button as a second entry point, nothing else changes there.
2. **The group.** Recommendation: a separate `WARP` auto-select group selected
   in the default Direction, rather than turning on the Direction's auto twin
   (off out of the box) — it does not change the user's Directions.
3. **Stage diagnosis everywhere.** Recommendation: yes — the same diagnosis in
   the "Get WARP" wizard and in the Debug API; registration is one mechanism.
4. **Auto-connect after success.** Recommendation: no, a `Connect` button —
   the system VPN consent must be the user's own tap.
5. **Split ClientHello: automatic or by button.** Recommendation: automatic,
   only after a TLS-stage failure, marked in the diagnosis; until field data
   confirms it, release it as experimental.
6. **Import formats.** Recommendation: LX Backup `warp[]` only in the first
   version; check whether the launcher writes `warp[]` and, if not, ask the
   launcher for it. A plain WireGuard config of a WARP account (`wgcf`
   profile) already imports as a node, not as an account — leave as is.
7. **Cloudflare terms line.** The text is yours; until it is written the
   button ships without the line or not at all — your call. Recommendation:
   not at all.
8. **Region.** Recommendation: the endpoint pool's region override applies as
   in the wizard; no separate choice in this flow.

## Docs to update

`[deferred till release]`: `CHANGELOG.md` (Unreleased — the new button);
`FEATURE.md` of 015-WARP — move P18–P26 into the promise list with witnesses;
007-NODE_LIST empty-states — the new button in the "no real servers" row;
`docs/api/debug-api-reference.md` — if the diagnosis reaches `POST /warp`.

## Revisions

| # | Revision | Status | Summary |
|---|----------|--------|---------|
| — | — | Draft | Not implemented; spec awaits the owner's approval |
