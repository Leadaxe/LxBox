[English](node-row-badges-and-menu.md) · [Русский](node-row-badges-and-menu.ru.md)

# Node row: badges and context menu — everything needed to pick a node at a glance

Each row shows the node name, the ACTIVE mark, the protocol with transport
and security, the last ping and the WireGuard state; a long press opens node
actions.

| Field | Value |
|------|----------|
| Feature | [007-NODE_LIST](../FEATURE.md) |
| Promises | P2 (the ▷ button of the active node is inactive) |
| State | ✅ written from code, 2026-09-28 |

## What it does

A single list row shows everything needed to choose a node: the name, whether
the node is active, the protocol with transport and security, the last ping
with its colour, the state of a WireGuard node, parse notifications. A long
press opens the menu of actions on the node.

## Parameters

No settings of its own. The pool badge regex is set on the auto-select group
(by default — the first flag emoji of the name), see
[006-DETOUR_AND_BALANCE](../../006-DETOUR_AND_BALANCE/FEATURE.md).

## Inputs / Outputs

**Input:** the node's tag and type from the built config, transport and
security, the latency measurement, the endpoint node state from the core,
source and build notifications, the selected member of an auto-select
group.
**Output:** a row 56 dp high and a menu.

## Rules and invariants

**The first line** — the node name as is (emoji tags are part of the name).
For service nodes the name is replaced with the title from the template with
an icon: Direct 🌐, Auto ✨ (only the Direction's auto-select twin), Block ⛔;
such rows are slightly tinted. ⚠ after the name — a node that others depend
on (DNS, detour) while it is itself dead; tapping opens the list of affected
ones.

**The second line**, left to right:

| Element | When | Look |
|---|---|---|
| `ACTIVE` | the node is selected in the Direction | green pill; bolder name, stripe on the left |
| Notification icon | the node has notifications | ⓘ / ⚠ / ⊗ by the highest level; tap — the notification sheet |
| Auto-select mode and choice | auto-select group | `🎯 [N] → node` or `🔀 [N/M]` + pool badges (`🇩🇪, 🇳🇱[2]`); in Load balance the label is shown on the Direction's Auto twin too, and without badges it lists the pool slot names |
| Protocol·transport·security | a node with a protocol | `VLESS·xhttp·Reality+Vision`, `WG·awg2`, `Hy2·TLS`; not shown for auto-select |
| WG/AWG state | the core returned the endpoint state | `up` / `sleep` / `down` / `off` (orange) |
| Ping | on the right, always at the edge | `NNMS`, `ERR`, `PING…`; `~` — a measurement of another Direction, dimmed |

- Ping colour: < 200 ms — green, < 500 — orange, otherwise and `ERR` — red.
  Block has no ping; a disabled endpoint — "—".
- When width runs short, the protocol yields first; the selected member
  holds.
- A node not matching the filter — 0.4 opacity.

**Menu** (long press):

| Item | Available |
|---|---|
| Ping | tunnel up, not busy, not block |
| Use this node | tunnel up, node not active |
| Run URLTest | auto-select group |
| Select server | the auto-select group has a selected member — highlight and scroll to it |
| View pool | the Direction's auto-select twin in round-robin mode |
| Open direction | the row is a nested Direction other than the selected one, tunnel up — switches the Direction list at the top to it, the same as picking it there |
| Turn off / Turn on | WG/AWG node, the core returned its state, tunnel up |
| View details | always — the node screen |
| Copy URI | an ordinary node; service nodes, auto-select groups and nested Directions do not have the item |

- Tapping a row only highlights it. The ▷ button on the right selects the
  node; for the active one it is ✓ and cannot be pressed.
- `NETWORKS` has no Ping, Use this node or ▷ button.
- Copy JSON / detour moved to View details. The JSON tab there shows the
  node as the core runs it (effective / original and the core's changes); with
  the tunnel down it shows no data (task 761).

## Boundaries

- Measurement, group URLTest, dependency ⚠, the endpoint switch as a mechanism
  — [009-NODE_HEALTH](../../009-NODE_HEALTH/FEATURE.md); node notifications as
  data —
  [001-SUBSCRIPTIONS](../../001-SUBSCRIPTIONS/FEATURE.md)/[002-NODE_IMPORT](../../002-NODE_IMPORT/FEATURE.md).
- The View details screen, Copy URI with confirmation for links containing a
  key — [008-NODE_EDITOR](../../008-NODE_EDITOR/FEATURE.md).
- The long-press menu of a record on the Servers screen is a different menu:
  a subscription has Update and Edit source…, a standalone server does not
  (it is edited in its card by a tap) — [server-folders.md](server-folders.md).

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 1 | [003F](../../../tasks/003F-home-screen/spec.md) | Implemented | Caption layout, ping colours, node menu |
| 2 | [094](../../../tasks/094-emoji-tags-node-settings-tabs.md) | DONE | Emoji tags in the node name |
| 3 | [099](../../../tasks/099-copy-json-into-view-json.md) | — | Copy JSON variants — in View details |
| 4 | [102](../../../tasks/102-subtitle-transport-variant.md) | DONE | Transport in the row caption |
| 5 | [103](../../../tasks/103-variant-filter-chips.md) | DONE | Transport/security labels are computed in advance |
| 6 | [208](../../../tasks/208-urltest-balancer-round-robin.md) | implemented | View pool, `🔀 [N/M]` |
| 7 | [258](../../../tasks/258-outbound-view-tabs-runtime-chain.md) | done | View details instead of View JSON |
| 8 | [355](../../../tasks/355-detour-dependency-health-warnings.md) | implemented, device-verified | ⚠ on a dead node with dependents |
| 9 | [502](../../../tasks/502-home-node-list-notification-badge.md) | Released v2.25.0 | Notification icon in the row |
| 10 | [505](../../../tasks/505-home-node-badge-user-server.md) | Released v2.25.0 | Icon on cold start and on a standalone server |
| 11 | [540](../../../tasks/540-endpoint-state-short-label-node-properties.md) | Done | Endpoint state in one word |
| 12 | [557](../../../tasks/557-kernel-lx4-wg-endpoint-toggle.md) | — | Turn off / Turn on of a WG node, the `off` state |
| 13 | [572](../../../tasks/572-notifications-group-by-code.md) | Released v2.25.7 | Node notifications grouped by code |
| 14 | [715](../../../tasks/715-auto-twin-pool-label-core-delays.md) | Done | Load balance Auto twin shows the pool label; slot names when no badge |
| 15 | [761](../../../tasks/761-core-rc2-chain-detour.md) | In progress (branch, waits for core rc2) | The JSON tab of View details shows the node from the core |
| 16 | [issue 263](https://github.com/Leadaxe/LxBox/issues/263) | Done | Open direction in the menu of a nested Direction; a tap still only highlights, Back does not return |
