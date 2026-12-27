[English](node-detour.md) · [Русский](node-detour.ru.md)

# Node detour — routing a server through another server first

A custom server or folder member can reach the internet through another
node; the path is previewed in packet order, and a broken reference never
turns into a direct connection.

| Field | Value |
|------|----------|
| Feature | [006-DETOUR_AND_BALANCE](../FEATURE.md) |
| Promises | P1 P12 |
| State | ✅ written from code, 2026-09-28 |

## What it does

Lets a custom server or a folder member "go through another server first":
the **Detour** block in the node settings ("Route through another server
first"); the **Detour server** row opens the target picker. Under the row —
a path preview in packet order: `Phone → <hops> → <node> → Internet`, with
the target expanded by its own detour (up to six hops), or "Traffic goes
directly to this server.". If the last build removed the detour (target
unavailable, `detour_unavailable`), the preview is struck through and a ⚠
line under it says the server goes directly; the chosen target stays. The
same applies to the source-wide detour on the Settings tab of a subscription
or folder ("nodes connect directly").

## Parameters

| Knob | Values | Default | Core key |
|---|---|---|---|
| Detour server | None (direct) · member of this folder · detour Direction · replace group · free server · member of another folder | None | the node's `detour` |

Sections of the "Detour server" picker, top to bottom:

| Section | Who is in it | When visible |
|---|---|---|
| None (direct) | — | always |
| This folder (N) | members of its own folder, except itself and groups; "Chains inside the folder get the folder detour appended" | only in the folder context |
| Directions | enabled Directions with "Use as detour", caption "Switchable detour direction", the current selection in parentheses | when there is at least one |
| Replace groups | replace groups of enabled sources, every mode, except the group of its own source and a Direction namesake; `mode · source` (task 756); since 27.12.2026 the row of the source itself (790) | when there is at least one |
| Standalone servers | nodes of enabled standalone servers, except itself and groups; `TYPE · server:port` | otherwise "No standalone servers available" |
| `<folder name> (N)` — one per folder | enabled members of another enabled folder (not the one being configured), except groups; `TYPE · server:port`; collapsed like "This folder" | the folder has at least one such member |

## Inputs / Outputs

**Inputs:** the user's choice; the source list; Directions; current group
selections (for the caption in parentheses).
**Outputs:** an address reference in storage (a folder member — the pair
"folder + raw tag", the rest — a root tag); `detour` with the final tag in
the config; a warning if the node dropped out.

## Rules and invariants

- A server cannot go through itself: "A server cannot detour through
  itself". In a folder, a ring of personal detours is rejected immediately:
  "This would create a detour loop inside the folder".
- Members of other folders are targets: the reference is the pair "folder +
  raw tag", like a member of its own folder. Renaming the member or moving it
  to another folder rewrites the reference; deleting it clears the reference
  with a notification; a disabled member or folder leaves the reference
  unavailable (`detour_unavailable`, the node connects directly).
- A node (standalone or folder member) whose detour path, by the current
  settings of its source, comes back to the node being configured is shown
  muted with "leads back here" and cannot be picked — the build drops every
  node of such a ring.
- Subscription nodes are never targets.
- An auto-select node (group) is never a target and has no Detour block
  itself (P12). The ban lives in the picker: a `detour` to an auto-select
  node that arrives in a body or via import is accepted by the build.
- A source's replace group (Replace with a group) is a target in every mode
  (Manual, Auto, Both): the reference is a root one, to the group name. The
  picker does not offer the group of the node's own source (task 756).
- The reference is resolved in the build's second pass, when all final tags
  are known; the target may be lower in the source list.
- Unavailable target (task 739): a reference to a missing/disabled node, a
  turned-off Direction or a deleted source → the detour is removed, the node
  stays in the config and connects directly; code `detour_unavailable` marks
  the node and its source row (one record per source × target).
- A reference to itself or into a ring of references → the node is not
  emitted ("Node "…" was skipped: its detour … did not resolve — …"); nodes
  that went through it keep working without the detour, with the same code.
- Under a detour assigned by the build, the node body yields: `tls.fragment`
  (and the orphaned `fragment_fallback_delay` if there is no
  `record_fragment`) and WireGuard `listen_port` are removed with a code;
  in an author JSON body `tls.fragment` stays, marked "not applied".
- Detour through WireGuard/AmneziaWG is allowed (the former §130 prohibition
  is lifted).
- "Force direct-out" as a detour is not done: the core breaks every
  connection of such a node; a direct exit is None.

## Boundaries

- Detour of a whole subscription/folder — [source-detour-policy.md](source-detour-policy.md).
- A Direction target and its healing — [026-DIRECTIONS](../../026-DIRECTIONS/FUNCTIONS/direction-as-detour.md).
- Storing references, updating them when nodes are renamed or deleted —
  [017-BACKUP_AND_STORAGE](../../017-BACKUP_AND_STORAGE/FEATURE.md).
- Other node settings — [008-NODE_EDITOR](../../008-NODE_EDITOR/FEATURE.md).

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 1 | [018F](../../../tasks/018F-detour-server-management/spec.md) | Policy in 026 | Initial model of detour/jump servers |
| 2 | [006](../../../tasks/006-per-node-detour-toggles.md) | Done | Detour registration at the server level |
| 3 | [080](../../../tasks/080-detour-override-picker-prefix-aware.md) | ✅ Implemented | The picker stores the tag with the source prefix |
| 4 | [128](../../../tasks/128-force-direct-out-detour.md) | Won't-fix | `detour: direct-out` is not offered |
| 5 | [130](../../../tasks/130-awg-detour-exclude-wireguard.md) | SUPERSEDED | The AWG→WG prohibition lifted following the core |
| 6 | [237](../../../tasks/237-folder-member-node-settings.md) | implemented | Personal detour of a folder member |
| 7 | [239](../../../tasks/239-folder-detour-symmetry.md) | implemented | Single picker: free servers + own folder |
| 8 | [252](../../../tasks/252-physical-packet-route-line.md) | IMPLEMENTED | Path preview in packet order |
| 9 | [439F](../../../tasks/439F-storage-contract-1-0/spec.md) | Released v2.24.0 | A reference is an address `{folder_id?, tag}`, fail-closed |
| 10 | [574](../../../tasks/574-tls-fragment-yields-to-detour.md) | Released v2.25.7 | `tls.fragment` yields to a build detour |
| 11 | [756](../../../tasks/756-detour-picker-replace-groups.md) | Done | Replace groups section in the picker |
| 12 | [239](../../../tasks/239-folder-detour-symmetry.md) | Done (develop) | Members of other folders in the picker, ring check for nodes |
