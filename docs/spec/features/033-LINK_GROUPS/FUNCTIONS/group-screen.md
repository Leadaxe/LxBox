[English](group-screen.md) · [Русский](group-screen.ru.md)

# Group creation and screen — a link group next to the chains

A group is created from the servers screen menu, takes a row at the root of
the source list and opens its own screen: name, mode, members as link rows.

| Field | Value |
|------|----------|
| Feature | [033-LINK_GROUPS](../FEATURE.md) |
| Promises | P1 P3 P8 P11 |
| State | ✍ draft, 2026-12-01; implemented in 782 W3, not checked on a device |

## What it does

Servers screen, ⋮ menu → "Add auto group…" (right below "Add hop chain…").
The "New auto group" dialog asks only for the name; after creation the
"Auto group · <tag>" screen opens. The model at every step is the hop chain:
the same name dialog, the same row at the root of the list, the same screen
with a list of draggable rows
([006 · chain editor](../../006-DETOUR_AND_BALANCE/FUNCTIONS/chain-editor.md)).

## Layout: two tabs

The owner, 2026-12-03: "I want settings and members on separate tabs". The
tab bar follows the node screen (Node / Network / Diagnostics).

| Place | Content |
|---|---|
| Above the tabs | the title "Auto group · <tag>", ✓ Save and ⋮; the state banner ("Not in the last build: …") — seen on both tabs |
| Settings | Name, Enabled, Mode with its hint, the auto-select parameters (pool fields in load balance pool, Test URL, Interval, Tolerance in fastest node, Idle timeout, Interrupt connections on switch) — in this order |
| Members · N | N is the member count; the order hint, the member rows, the empty state, Add member, the member filters |

- The screen opens on Settings; a new group without members opens on
  Members.
- ✓ saves both tabs at once; unsaved edits survive switching tabs, and the
  unsaved-changes dialog on leaving covers both.
- Texts, logic and field order are those of the single-page screen; only the
  layout changed.

## Parameters

| Element | Behaviour |
|---|---|
| Name | `group-N` on creation (first free N); empty or taken by a root tag (server, chain, group, Direction, built-in tag) — saving is blocked with a reason; a rename rewrites links to the group |
| Enabled | a disabled group is not put into the config, links to it are handled as an unavailable target |
| Mode | the mode grid shared with the Direction twin: fastest node · load balance pool · hold until failure · priority failover, with the "how the mode works" line under it; a new group is priority failover |
| Test parameters | the auto-select parameter block, as on the Direction twin; Tolerance is shown only in fastest node; pool fields only in load balance pool |
| Members | caption "Top to bottom. In priority failover the first live member is used."; a link row: kind icon, target name, second line — place ("Folder · Work", "Subscription · <Profile-Title>", "Direction", "Hop chain", "Auto group", "Built-in"); ⚠ "Not found" on a link that does not resolve; drag handle; ✕ removes the member |
| Folder / subscription row | title — the container name; second line — "Subscription · only 🇳🇱\|NL · 14 nodes", "Subscription · except 🇳🇱\|NL · 38 nodes", "Folder · all nodes · 6 nodes" (N — the container's nodes in the last build pool after the filter); a tap opens the [Nodes from window](member-picker.md#nodes-from-name-window) with Save; ⚠ "No nodes match now" when the filter matches none, "Invalid filter" when the regex does not compile, "Not found" when the container is gone |
| Add member | opens the [member picker](member-picker.md); the pick goes to the end of the list |
| Group deletion | ⋮ → "Delete auto group" with confirmation; the text names the Directions, chains and groups where it stands |
| Leaving with unsaved edits | Save / Keep / Discard, as for a chain |

The row at the root of the servers screen: group icon, name, second line
"Auto group · <mode mark> <mode> · N members"; a disabled one is dimmed. On
the home screen the group is an auto group row, like an auto-select node: the
mode mark with the member count and the core's current selection "→ <tag>".

## Inputs / Outputs

**Inputs:** root tags (for the name check), Directions, folders,
subscriptions, chains, other groups, the last build (for ⚠ on links).
**Outputs:** a `kind: auto` record at the root of `sources[]`; a row on the
servers screen; a row on the home screen.

## Invariants

- A group is always `urltest`; it has no manual genus (`selector`) — a manual
  choice is a Direction.
- A group has no detour; a member has no parameters of its own except the
  name filter of a folder or subscription member.
- Row order on the screen = `members[]` order = `outbounds` order.
- Editing a container row so that it becomes equal to another row merges the
  two: the higher row stays, a fully identical member never stands twice.
- UI strings are English only.

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 3 | [782](../../../tasks/782-link-groups.md) | In progress | W6: Settings and Members · N tabs |
| 2 | [782](../../../tasks/782-link-groups.md) | In progress | W5: container row shows the filter and node count, tap edits the filter; ⚠ "No nodes match now" / "Invalid filter" |
| 1 | [782](../../../tasks/782-link-groups.md) | In progress | W3: menu item and name dialog, row in the Servers list, “Auto group · <tag>” screen (mode grid and auto-select parameters, member rows with place and ⚠, drag, ✕, delete from ⋮ naming Directions, chains and groups); not checked on the emulator (W4) |
