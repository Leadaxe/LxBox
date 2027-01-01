# 828 — Tailscale: direct connections via the detour server

| Field | Value |
|---|---|
| Status | Spec ready, not started |
| Date | 2027-01-02 |
| Related tasks | 435 (Tailscale node), 807 (Accept routes switch), 762 (node detour in the API) |
| Related specs | [030-TAILSCALE](../features/030-TAILSCALE/FEATURE.md) |
| Core | v1.15.0-lx.1 line (already pinned in `app/android/libbox.version`); no core change needed |
| Owner decision | 2027-01-02: one switch under Detour, off by default; a separate relay server stays JSON-only; L×Box and the launcher |

## Problem

A Tailscale node has one **Detour** row, like any node. The server chosen
there carries two of the node's three paths:

| Path | What it is | Goes through Detour |
|---|---|---|
| Control | sign-in, the list of devices | yes |
| Relay | traffic through a Tailscale relay when devices cannot reach each other | yes (our core keeps the 1.14 behaviour; upstream 1.15 would send it around) |
| Direct | UDP between two devices | **no** |

So a person who put the node behind a proxy still shows their real address
to every device of the tailnet they connect to directly, and the screen says
nothing about it. Core 1.15 has a key for the third path
(`wireguard_dialer`), but today it can only be typed into JSON, and it has to
repeat the detour tag by hand.

## Solution

### Screen

On the Settings tab of a Tailscale node, right under the **Detour** row:

```
Detour                          ⚙ jump
Direct connections via detour   [ off ]
  Off: devices connect to each other directly, bypassing
  the detour server. On: all Tailscale traffic goes through it.
```

- Title: **Direct connections via detour**.
- Subtitle: **Off: devices connect to each other directly, bypassing the
  detour server. On: all Tailscale traffic goes through it.**
- Built like the neighbouring rows of the same tab (`Skip Tailscale presets`,
  the `Handshake detour` block); a disabled state shows its reason in the
  subtitle the way `Handshake detour` does.

| Condition | Switch |
|---|---|
| Node is not Tailscale | absent |
| The node has no effective detour (neither its own nor the folder's) | absent |
| The node has an effective detour | shown, follows the flag; default off |
| The body sets `listen_port` or `relay_server_port` | shown, disabled, off; subtitle **Not available with a listening port** |
| The body has its own `wireguard_dialer.detour` | shown, disabled; subtitle **Set in JSON**; the body value is not touched |
| The Detour row itself cannot be changed here (read-only node) | same availability as the Detour row |

New strings (en, with ru and zh translations): the title, the subtitle,
**Not available with a listening port**, **Set in JSON**.

### What is stored

A client flag in the node record: `direct_via_detour: true`. Only `true` is
written; off removes the key. It is stored and saved by the same path as
`handshake_detour_warmup` (a client key of the record that the core never
sees). The name is a proposal to the contract — see «Contract requests».

The flag does not hold a tag: the node's detour lives outside the body (own
detour of the server, detour of the folder member, detour of the folder) and
is resolved at build.

### What the build writes

When the flag is on **and** the node has an effective detour **and** the body
has neither `listen_port` nor `relay_server_port` **and** the body has no
`wireguard_dialer.detour` of its own, the emitted endpoint gets

```json
{ "type": "tailscale", "tag": "ts", "detour": "jump",
  "wireguard_dialer": { "detour": "jump" } }
```

with the same tag that goes into `detour`. A `wireguard_dialer` object
already present in the body without `detour` keeps its other keys; `detour`
is added to it.

| Case | Result |
|---|---|
| Flag on, detour removed later | nothing is written; the flag stays in the record and works again when a detour is chosen |
| Flag on, the detour server changed or renamed | the new tag is written on the next build, no user action |
| Flag on (set through the API or a backup), body has `listen_port` / `relay_server_port` | `wireguard_dialer.detour` is not written; coded warning on the node `tailscale_direct_detour_listen_conflict` |
| Body has its own `wireguard_dialer.detour` | emitted as is, the flag is ignored |
| Body has its own `wireguard_dialer.detour` together with `listen_port` / `relay_server_port` | the core refuses such a config; handled by the contract rule below |
| Flag in the stored record | never reaches the core config |
| Folder detour | the flag is per node; it uses whatever detour the node effectively gets, the folder has no switch of its own |

The change applies the way a change of the Detour row applies (config
rebuild).

### Separate relay server — JSON only

`derp_dialer` gets no form control. Written into the body, it is kept and
emitted as is: control goes through `detour`, relay through
`derp_dialer.detour`. The core requires `derp_region` or `derp_servers` next
to it.

### API

`PATCH /nodes/{tag}` accepts `{"direct_via_detour": true | false}` next to
the existing `detour`, `handshake_detour`, `handshake_detour_warmup`; node
reads show the value; the API help and the assistant's call description list
it. Setting `true` on a node where the switch would be disabled returns the
same reason as the screen shows. Setting and clearing both work — reading
alone is not enough.

### Launcher

Same behaviour, same flag, same build result, same API field; the layout is
the launcher's own. The owner's decision for L×Box applies to the launcher
as is.

## Contract requests (to the launcher session, through the PM)

1. Registry, `protocols/tailscale.json`: declare `wireguard_dialer` and
   `derp_dialer` (objects of dialer fields), `min_core` 1.15. Today both are
   unknown keys and get `json_field_unknown`.
2. Check: `wireguard_dialer.detour` together with `listen_port` or
   `relay_server_port` — the core refuses to load. Proposed action: drop
   `wireguard_dialer.detour` with a coded warning, the node stays.
3. Check: `derp_dialer.detour` without `derp_region` and without
   `derp_servers` — the core refuses to load. Proposed action: drop
   `derp_dialer.detour` with a coded warning.
4. The client flag `direct_via_detour` (name, where it lives in the record,
   backup) and the build rule from «What the build writes», with corpus
   cases.

The exact core messages and field shapes are taken from the core's consumer
notes for the 1.15 line, not from this file.

## Files (L×Box)

- `app/lib/screens/node_settings_screen.dart` — the switch under Detour.
- `app/lib/models/node_spec_emit.dart` / the server-list build — the flag is
  stripped, `wireguard_dialer.detour` is written with the resolved tag.
- `app/lib/services/debug/handlers/nodes.dart`, `serializers/` — API field,
  help.
- Localisation: four new strings, en / ru / zh.
- `docs/spec/features/030-TAILSCALE/FUNCTIONS/tailscale-node*.md` — the
  switch, the three paths, the JSON-only relay key.
- Contract sync to the version that carries the requests above.

## Risks and edge cases

- **The detour server must carry UDP.** If it does not, the direct path does
  not come up and devices talk through a relay. No check in the app; the
  subtitle is the only explanation.
- **Slower.** With the switch on, device-to-device traffic makes the detour
  hop. This is the price of hiding the address, hence off by default —
  nothing changes for existing users.
- **Not covered:** a folder-level switch, a form control for `derp_dialer`,
  any change to the Network tab.

## Acceptance

1. Tailscale node without a detour: no switch. Detour chosen: the switch
   appears, off.
2. Switch on: the running config has `wireguard_dialer.detour` equal to the
   node's `detour`; the stored body has no `wireguard_dialer`; the flag is
   absent from the running config.
3. Another detour server chosen: the running config follows after the
   rebuild.
4. Body with `listen_port`: the switch is disabled with the reason; the
   config loads.
5. Body with its own `wireguard_dialer.detour`: **Set in JSON**, the value
   reaches the config unchanged.
6. API: set, clear, read; the refusal reason on a node with `listen_port`.
7. Existing node after the update: config byte-identical to the one before.
8. Live run, two devices of one tailnet, node behind a proxy that carries
   UDP, switch on: the devices reach each other, and no UDP leaves the
   device straight to the other device's address. Record what the Network
   tab shows as the path; a misleading line there is reported, not fixed in
   this task.

## Verification

Not started. Item 8 has never been run by anyone, the core author included:
the behaviour of the direct path through a proxy is known from the core code
and its notes only.
