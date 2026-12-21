[English](FEATURE.md) · [Русский](FEATURE.ru.md)

# Link groups — your own auto group built from nodes, folders, subscriptions and Directions

The user builds an auto group by hand: the group sits next to standalone
servers and consists of links, not nodes. A member can be a single node from
anywhere, a whole folder, a whole subscription or a Direction. The user sets
the order of members, and in priority failover mode that is the order of
fallback routes. The same group, in the same format, lives in the desktop
launcher (singbox-launcher) and moves between the apps in a backup.

| Field | Value |
|------|----------|
| Feature | 033-LINK_GROUPS |
| Type | Product feature |
| Absorbed | — (new; owner's decisions 2026-12-01, launcher SPEC 201, contract 1.1.191) |
| State | ✍ Draft, 2026-12-01; not implemented. Functions written; mobile-side differences approved 2026-12-01 |

## Purpose

Before this feature auto groups were assembled on their own or within one
container: the Direction twin `<tag>-auto` takes nodes by a filter, a fold
takes every node of its source, an auto node in a folder takes only the nodes
of that folder
([006-DETOUR_AND_BALANCE](../006-DETOUR_AND_BALANCE/FEATURE.md)). None of them
answers "my home server first, then two subscription nodes, then everything
else, and direct at the very end". The order cannot be set there, and nodes
from different places cannot be put together.

A link group answers that request. The main scenario is priority failover:
your own list of fallback routes, the first live one is used, the group goes
down when it fails and comes back up once the higher one recovers.

Principles:

- **A member is a link, not a copy.** The node stays where it is, with its own
  settings; the group points at it. An edit to the node is seen by the group
  at once.
- **A link is strict.** It remembers the kind of its target (node, Direction,
  folder, subscription) and never jumps to a same-named entity of another
  kind.
- **A broken link does not break the config.** The member is dropped with a
  warning, the group lives; a group with no live member is not put into the
  config.
- **The order reads one way.** The order of rows in the group is the order
  the core gets.
- **One form with the launcher.** A group built on the phone opens in the
  launcher with the same members, and the other way round.

Out of the box: there are no link groups.

## Promises

The feature is not implemented: every promise is `no witness`, with the
planned check named.

- **P1. A group is created by hand and sits among standalone servers.** The
  ⋮ menu of the servers screen offers "Add auto group…" right below "Add hop
  chain…"; the group gets a name (`group-N` by default) that is unique among
  root tags and takes a row at the root of the source list, like a chain.
  Tapping the row opens the group screen with link rows. On the home screen
  the group is an auto group row with the mode mark, the member count and the
  core's current selection. **Witness:** `no witness`; manual check — create
  a group, it shows on the servers screen and on the home screen.
  **Mutation:** a group created inside a folder, or with a taken name.
- **P2. A member is a link of one of four kinds.** `node` — a single node: a
  server, a hop chain, another group, a node inside a folder or subscription,
  the built-in `direct-out`; `direction` — a Direction (the group follows the
  manual selection in it) or its twin `<tag>-auto`; `folder` — a whole folder;
  `subscription` — a whole subscription. **Witness:** `no witness`; manual
  check — add one member of each kind, all four are in the group in the
  config. **Mutation:** a copy of the node in the group instead of a link.
- **P3. The order of members is the order in the config.** Rows are reordered
  by dragging; the group's `outbounds` go in that order. "Whole folder" and
  "whole subscription" unfold in place into the enabled nodes of the
  container, in its order, narrowed by the member's name filter (P11); groups
  and chains of the container are not part of the unfolding. A node that got
  into the group twice stays at its first occurrence. **Witness:** `no witness`; unit "list order = outbounds order;
  folder unfolded in place". **Mutation:** sorting, or unfolding the folder at
  the end of the list.
- **P4. A link resolves only among entities of its own kind.** A `direction`
  link whose tag now belongs to a server does not resolve; neither does a
  `folder` link carrying a subscription id. The member is dropped with the
  `group_member_dropped` warning; there is no substitution by a matching name.
  **Witness:** `no witness`; unit "a direction link to a node tag does not
  resolve". **Mutation:** resolving by the tag alone.
- **P5. Links survive a rename and a move.** Renaming a node, a chain or
  another group and moving a node to another folder rewrite member links in
  the same operation that rewrites detours and chain positions. A Direction
  tag is immutable in L×Box (only the label changes), so a `direction` link
  has nothing to be rewritten by. Deleting a node, chain, group, Direction,
  folder or subscription removes the link, and the confirmation names the
  groups that lose it. A member link to a deleted Direction is removed, not
  retargeted to `vpn-1` the way a detour is. Deleting a group behaves as
  deleting a hop chain: node links to it go out (member links of other
  groups and chain positions are removed, a node or source detour falls back
  to None). Single targets by name — a rule's target, `route_final`, a DNS
  server (a template server's outbound variable, a user server's detour),
  for instance from an imported backup — never stay pointing at the deleted
  tag: when any exist, the confirmation offers one replacement target, as
  for a deleted Direction (any rule target, `vpn-1` preselected, no "none"
  option), and they all switch to it at once. Without such references the
  confirmation stays as for a chain, without a choice. The confirmation
  names everything affected: the rules (by name, `#N` for an unnamed one),
  `route_final` and the DNS servers that switch, the nodes and sources
  whose detour falls back to None, and the Directions, chains and groups
  that lose it. **Witness:** `no witness`; units "a node rename rewrites
  the group member", "group: no choice — vpn-1, no dangling targets", "group:
  the chosen target"; widget "rules, route_final or DNS on the group — a
  target choice"; manual check — delete a Direction that is a member, the
  confirmation names the group. **Mutation:** a link left on the old name or
  moved to `vpn-1`; a group deleted with a rule or `route_final` left
  pointing at it.
- **P6. A subscription update does not erase a link.** A node gone from the
  subscription is dropped from the group at build time with a warning, the
  link stays; a node with the same tag comes back — the member comes back. A
  disabled node is not put into the config, the link stays. A "whole
  subscription" member is recomputed on its own. **Witness:** `no witness`;
  unit "node gone after an update — member dropped, link kept in storage".
  **Mutation:** purging links on update.
- **P7. The build breaks cycles, the config is built.** A member from which a
  path leads back into the group itself (through another group or a chain) is
  dropped with `group_member_dropped`. A group from which a path leads into a
  Direction is not taken into that Direction — the
  `group_cycle_through_direction` warning on the Direction names the group and
  the reason. A link to the twin `<tag>-auto` makes no cycle: the twin never
  takes a group. The form does not offer a target that leads back.
  **Witness:** `no witness`; units "a group linking a Direction is excluded
  from it", "a group ↔ group cycle is cut by one member". **Mutation:** start
  cancelled by the core's "circular outbound dependency".
- **P8. The group's mode is the shared auto-select mode.** fastest node · load
  balance pool · hold until failure · priority failover, with the same
  parameters and the same core keys as the Direction twin
  ([006 · balancing](../006-DETOUR_AND_BALANCE/FUNCTIONS/balancing.md)). A new
  group is created in priority failover. A group is always `urltest`; a manual
  choice from a set is a Direction. **Witness:** `no witness`; unit "failover →
  mode: failover without tolerance, order kept". **Mutation:** the group goes
  into the config as fastest whatever was chosen.
- **P9. An empty group does not break the start.** A group with no live member
  left is not put into the config; a warning on the group; links to it (from a
  Direction, a chain, another group) are handled as links to an unavailable
  target. **Witness:** `no witness`; unit "all members dropped — no group in
  the config". **Mutation:** an empty `urltest` in the config.
- **P10. The group travels in the backup and is read by the launcher.** LX
  Backup carries the group as a `kind: auto` record at the root of
  `sources[]`, members with `type`. A group from a launcher backup opens with
  the same members and order; on merge the record is merged by tag, like a
  chain (`backup_chain_exists`). A link without `type` (an old document) reads
  as a node, or as a Direction when the tag is a Direction name or its
  `-auto`; `direct-out` without `type` reads as a node. **Witness:** `no witness`; contract
  corpus `backup/v10_root_group`. **Mutation:**
  `backup_source_kind_unsupported` on a root group.
- **P11. A folder or subscription member can take only the nodes whose name
  matches.** Picking a folder or a subscription in the member picker opens
  the "Nodes from <name>" window: a regex field with the `!` invert toggle,
  the live line "matched: N / M nodes" and the list of matched nodes; an
  empty field means all nodes. The filter is matched against the final node
  tag (with the source prefix), case-insensitively — as a Direction filter.
  New subscription nodes that match join on the next build. One container
  can be added several times with different filters (Dutch nodes in one row
  above, the rest in another below); a fully identical member is not added
  again, and a node already taken by a higher member stays there (P3). A
  member that matches no node is left out of the build with
  `group_member_dropped` "no nodes match the filter"; its row shows ⚠ "No
  nodes match now", the group lives on. An invalid regex (for instance from
  a backup of the other client, whose regex engine differs) leaves the
  member out entirely with "invalid filter" — it never becomes "all nodes",
  unlike a Direction: in a priority failover list a whole container in place
  of a narrow block would reorder the reserve. A source prefix change
  rewrites literal occurrences of the old prefix in the member's filter, as
  for a Direction ([026 · P5](../026-DIRECTIONS/FEATURE.md#promises)).
  **Witness:** units "the filter narrows the container in place", "invert
  keeps the non-matching", "no match — member dropped, group lives",
  "invalid filter — member dropped, not all nodes", "two members of one
  container with different filters", "prefix change rewrites the member
  filter"; widget "the window counts matches, Add is disabled on an invalid
  regex"; contract corpus `backup/v10_group_filter`. **Mutation:** an invalid
  filter read as all nodes; the filter matched against the raw tag; the
  second member of the same container treated as a duplicate.

## Controlled parameters

| Where | Knob | Values | Default | Core key |
|---|---|---|---|---|
| Group | Name | free name, unique among root tags | `group-N` | `tag` |
| Group | Enabled | on/off | on | — (a disabled group is not emitted) |
| Group | Members | ordered list of links, ≥1 to get into the config | empty | `outbounds` |
| Group | Mode | fastest node · load balance pool · hold until failure · priority failover | priority failover | `mode` (`hold` → `fastest` + `tolerance: false`) |
| Group | Pool size / Pool tolerance / Sticky session by | as in auto-select | 3 / 0 / process + domain+ | `balancer{…}` — load balance pool only |
| Group | Test URL / Interval / Tolerance / Idle timeout / Interrupt | as in auto-select; Tolerance is shown only in fastest node | shared auto-select defaults | `url`, `interval`, `tolerance`, `idle_timeout`, `interrupt_exist_connections` |

Stored form of a member (contract 1.1.191):

```json
{ "type": "node",         "tag": "my-wg" }
{ "type": "node",         "folder_id": "01J…", "tag": "de-1" }
{ "type": "direction",    "tag": "vpn-1" }
{ "type": "folder",       "folder_id": "01J…" }
{ "type": "subscription", "folder_id": "01K…" }
{ "type": "subscription", "folder_id": "01K…", "filter": "🇳🇱|NL", "invert": true }
```

`filter` is the body of a regex (no slashes or flags), only on `folder` and
`subscription`; empty or absent means all nodes. `invert` is written only
with a non-empty `filter`.

`direct-out` as a member is written `type: node` (a built-in template target,
as in the contract), although in the app's model it is a Direction. Otherwise
a member built on one side would not resolve on the other. Reading:
`direct-out` with `type: node` or without `type` is the built-in target;
`type: direction` with the tag `direct-out` does not resolve, as in the
launcher.

## Inputs / Outputs

**Inputs:** standalone servers and chains; folders and subscriptions with
their nodes; Directions and their twins; other link groups; the built-in
`direct-out`; the launcher's LX Backup and the app's own.

**Outputs:** a `urltest` outbound with the group's tag; the build warnings
`group_member_dropped` and `group_cycle_through_direction`; the group row in
the server list (mode mark, member count, the core's current selection); the
group in the Direction pool; a `kind: auto` record in the backup.

## Data flow

```
member links ─► resolve by kind (node / Direction / folder / subscription)
   ▼
"whole folder / whole subscription" unfolded in place, name filter, dedup by first occurrence
   ▼
chains built ─► their tags are available to chain members
   ▼
cycles: a member leading back into the group is removed; a group leading into
        a Direction is excluded from it
   ▼
empty groups removed (to a fixpoint: a removed group may have been a member)
   ▼
urltest in the config ─► core ─► current selection and delays ─► group row
```

## Rules and guarantees

- The group's tag is its name; it lives in the shared space of root tags with
  standalone servers, chains and Directions.
- A group has no detour of its own; a member has no parameters of its own
  except the name filter of a folder or subscription member (P11).
- A group is a Direction pool candidate like a server (except the cycle case,
  P7); it does not enter the twin `<tag>-auto` or auto folds.
- A group is a rule target directly (the "Servers" section of the target
  picker, [004 · P21](../004-ROUTING/FEATURE.md#promises)) or through a
  Direction; `route.final` — only through a Direction.
- A group is offered as a hop chain position under the general chain rules.
- The built-in `block` is not offered as a member: the core picks only members
  that answered, a blocking member gives nothing.
- `detour`, chain positions and a selector's `default` stay the previous link
  without `type`.

## Boundaries

- Membership by a regex is a setting of a folder or subscription member
  (P11), always within that one container: there is no "nodes matching X
  across all sources" member (the owner's decision of 2026-12-03). The old
  auto node in a folder with a Rule keeps working as it is; it is not
  migrated, and "Add auto node…" does not come back.
- There are no hidden "best of the folder" subgroups: such a step is a
  Direction with a filter and a twin, and its `<tag>-auto` is put as a member.
- A link group is a legal detour target, as in the launcher (the owner's
  decision of 2026-12-01: "go for parity of desktop and mobile"); the ban of
  [006 · P12](../006-DETOUR_AND_BALANCE/FEATURE.md#promises) stays only for
  the auto node in a folder. A node with a detour into a group it is itself a
  member of is a cycle: the build removes the member that closes it (the node
  itself or a nested group, as in the launcher) with `group_member_dropped`. An empty or disabled group as a detour target is an
  unavailable target.
- A group is created only at the root (the owner's decision of 2026-12-01).
  Creating an auto node in a folder by hand ("Add auto node…", All / Rule /
  Pick) is removed: "remove it, we are making a proper replacement for it"
  (the owner, 2026-12-01). Already created auto nodes in folders (the owner,
  2026-12-01: "not any, only these hand-made ones", "no" — to dropping
  groups from a launcher backup, "drop only all-nodes, and once! only in the
  migration"):
  - a one-time state migration removes folder `kind: auto` nodes in the "all
    nodes" mode — `members_rule` with empty `include` and `exclude`, no
    `members[]` — of both genera, automatic (`urltest`) and manual
    (`selector`), as the launcher and contract 1.1.193 do; the app log gets a line with the tag; in the same
    operation every single target by name that pointed at a removed node —
    under its bare tag or its final tag with the folder prefix — moves to
    vpn-1, as when a Direction is deleted: rule targets (preset `outbound`
    variables included), the final route and DNS servers (detour and
    `outbound` variables of template servers); the app log names how many
    moved and from which tag. Node links to a removed node — detour, chain
    positions, group members — stay and are resolved by the build as links to
    a gone node: an unavailable detour is dropped and its server connects
    directly (`detour_unavailable`, owner decision recorded in the contract). If anything was removed, the
    user sees one notice on Home: the removed tags, how many references moved
    to vpn-1 and how many detours pointed at them;
  - every other `kind: auto` in a folder is read and lives as before: with an
    explicit `members[]` (the old Pick, provider groups from a launcher
    backup) and with a non-empty `members_rule` (Rule, an imported Xray
    balancer) — "keep them, they come from subscriptions" (the owner,
    2026-12-01);
  - backup import does not reject `kind: auto` in a folder;
  - provider groups of subscriptions are not affected.
- The manual genus (`selector`) is not made for a link group.
- There is no search over thousands of nodes in the member picker.

### What changes in neighboring features on implementation

Features describe the current state, so 006 is not edited now. Implementing
this feature changes in it:

- [006 · P14](../006-DETOUR_AND_BALANCE/FEATURE.md#promises) "does not take
  another group into the pool" — kept for the auto node in a folder, not in
  force for a link group (P2, P7).
- the rule "only nodes of its own container go into the pool" — the same.
- [006 · P12](../006-DETOUR_AND_BALANCE/FEATURE.md#promises) "a group is
  never a detour target" — kept for the auto node in a folder, not in force
  for a link group; the detour picker shows link groups.
- the auto node in a folder starts writing `type: node` on the members of an
  explicit list and reading `type` (contract 1.1.191); its set of member kinds
  stays as it is.
- mode marks of every auto group, wherever the mode is shown: 🎯 fastest,
  🚦 balancer, 📌 hold, 🔻 priority failover (were 🔀 and 🔢). The owner's
  decision in the launcher: 🔢 was "unreadable"; the apps look the same
  (approved 2026-12-01).

## Known limitations

- ⚠ A detour ring is shown in the detour picker and on the node card, but not
  in the detour rows of a folder and a subscription.
- The bulk "Delete unreachable" does not name the groups that lose a member.
- A chain position shows a group by its tag only.

## Functions

| Function | What it does | Promises | File |
|---|---|---|---|
| Group creation and screen | Creates a group from the servers screen menu, gives it a name and a mode, shows the members as link rows with the kind and place of the target, ⚠ on broken ones; reordering by dragging. | P1 P3 P8 | [group-screen.md](FUNCTIONS/group-screen.md) |
| Member picker | A pick tree: Directions; a branch per folder and subscription (the first row "Nodes of this folder…" opens the filter window, then its nodes); standalone nodes; `direct-out` as a separate row. Already picked targets are marked, ones leading back are dimmed. | P2 P7 P11 | [member-picker.md](FUNCTIONS/member-picker.md) |
| Life of links | Rewrites links on rename and move, removes them on delete naming the groups, keeps them on a subscription update. | P4 P5 P6 | [link-lifecycle.md](FUNCTIONS/link-lifecycle.md) |
| Group build | Resolve by kind, container unfolding with the name filter, cycle cutting, removal of empty groups, writing the mode. | P3 P4 P7 P8 P9 P11 | [group-build.md](FUNCTIONS/group-build.md) |
| Group in the backup | Export and import of the root `kind: auto` record, merge by tag, tolerant reading of links without `type`, the member's `filter` / `invert` carried as is. | P10 P11 | [group-backup.md](FUNCTIONS/group-backup.md) |

## Related features

- [006-DETOUR_AND_BALANCE](../006-DETOUR_AND_BALANCE/FEATURE.md) — auto-select modes and parameters, the auto node in a folder, hop chains, the dependency graph that member edges join.
- [026-DIRECTIONS](../026-DIRECTIONS/FEATURE.md) — a Direction as a group member and a group as a Direction pool candidate; `direct-out`.
- [007-NODE_LIST](../007-NODE_LIST/FEATURE.md) — the group row in the list, the current selection, the mode mark.
- [009-NODE_HEALTH](../009-NODE_HEALTH/FEATURE.md) — the delays the group selects by.
- [017-BACKUP_AND_STORAGE](../017-BACKUP_AND_STORAGE/FEATURE.md) — link storage, their rename and removal, LX Backup.
- [025-CONTRACT_REGISTRY](../025-CONTRACT_REGISTRY/FEATURE.md) — contract 1.1.191: root `kind: auto`, a member with `type`, the `group_cycle_through_direction` code.

## Maintenance notes

- `direct-out` is a Direction in the app and a node in the contract. Writing
  it as a `direction` member is wrong: the launcher will not resolve such a
  link.
- Resolve by kind is strict both ways: "fixing" a link by the tag alone brings
  back the substitution by a same-named entity that `type` protects from.
- A removed empty group may have been a member of another group, a chain hop
  or a Direction candidate — removal runs to a fixpoint, or a dangling tag
  stays in the config.
- Priority failover returns to the first member when all members are silent:
  the "direct" reserve goes as the last row, it is not replaced by a block.
