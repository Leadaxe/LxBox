[English](group-build.md) · [Русский](group-build.ru.md)

# Group build — from links to a `urltest` outbound

The build turns links into members, cuts cycles, removes empty groups and
writes the mode by the same rule as the Direction twin.

| Field | Value |
|------|----------|
| Feature | [033-LINK_GROUPS](../FEATURE.md) |
| Promises | P3 P4 P7 P8 P9 P11 |
| State | ✍ draft, 2026-12-01; not implemented |

## Steps

1. Nodes, chains and Directions are built; their final tags are in the link
   target dictionary before group members resolve (otherwise a chain member
   does not resolve).
2. A link resolves by kind: `node` — among nodes (root or the `folder_id`
   container), chains, groups, built-in tags; `direction` — among Directions
   and their `-auto`; `folder` / `subscription` — among containers of that
   kind. Not resolved — `group_member_dropped`.
3. "Whole container" unfolds in place into enabled nodes, in container order;
   the container's groups and chains are not included. Then the member's
   name filter: the final tag is matched case-insensitively, a node is kept
   when `match != invert`. No node left — `group_member_dropped` with the
   reason "no nodes match the filter"; the regex does not compile — the whole
   member is dropped with "invalid filter" (never "all nodes"). A repeated
   node keeps its first occurrence.
   The `member` parameter names a filtered member with its filter
   (`subscription "Name" ~ "🇳🇱|NL"`, `!~` when inverted), so two members of
   one container get ⚠ on their own rows.
4. Cycles over the shared edge graph (group members, chain hops, node
   detours, Direction pools):
   - a member from which a path returns into the group is removed with
     `group_member_dropped`; in a group ↔ group cycle the member is removed
     from the group that stands higher in the source list;
   - a group from which a path leads into a Direction is not taken into its
     pool — `group_cycle_through_direction {group, direction}` on the
     Direction;
   - a link to the twin `-auto` makes no cycle.
5. Empty groups are removed to a fixpoint: a removed group may have been a
   member of another group, a hop or a Direction candidate.
6. Emit: `{type: urltest, tag, outbounds}` + mode: `fastest` — no `mode`;
   `hold` — `mode: fastest` + `tolerance: false`; `failover` — `mode:
   failover` without `tolerance`; `balancer` — `mode: balancer` +
   `balancer{}`; the downgrade for a core older than lx.40 — as for twins.

## What is lifted for link groups

| Auto-select node restriction | For a link group |
|---|---|
| only nodes of its own container go into the pool | not in force |
| a group is not put into a `urltest` | not in force: a group member and a Direction member are legal |
| a group is not in the twin `<tag>-auto` or a fold | in force |

## Invariants

- A broken link does not break the build: only ⚠ and a dropped member.
- The start is never cancelled by the core's "circular outbound dependency".
- In a Direction pool a group is a candidate like a server, except the cycle
  case.

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 2 | [782](../../../tasks/782-link-groups.md) | In progress | W5: member name filter after unfolding; no match and invalid filter drop the member |
| 1 | [782](../../../tasks/782-link-groups.md) | In progress | W2: build — resolve by kind, in-place expansion, cycles, empty groups to a fixpoint, mode via `buildAutoGroup`; detour onto a group |
