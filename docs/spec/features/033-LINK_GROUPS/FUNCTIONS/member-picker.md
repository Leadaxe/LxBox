[English](member-picker.md) · [Русский](member-picker.ru.md)

# Member picker — a tree of link targets

A popup tree that puts one link into the group: a Direction, a whole folder
or subscription, a node inside them, a standalone node or `direct-out`.

| Field | Value |
|------|----------|
| Feature | [033-LINK_GROUPS](../FEATURE.md) |
| Promises | P2 P7 P11 |
| State | ✍ draft, 2026-12-01; implemented in 782 W3, not checked on a device |

## What it does

"Add member" on the group screen opens a tree modelled on the detour picker
(collapsible branches). A tap on a row puts one link at the end of the
members and closes the tree — accepted by the owner in the launcher ("all
convenient"). The first row of a folder or subscription branch is the
exception: it opens the "Nodes from <name>" window, and the member is added
from there (the owner, 2026-12-03: "a window with the settings should
appear on adding").

<a id="nodes-from-name-window"></a>

## "Nodes from <name>" window

| Element | Behaviour |
|---|---|
| Filter field | `!` invert toggle on the left (as on a Direction), a regex text field with the hint "e.g. 🇳🇱\|NL — empty = all nodes", the `open_in_full` button opening the full-screen node filter picker narrowed to this container's nodes |
| Count line | "matched: N / M nodes"; with invert "excluded → matched: N / M nodes"; "· K off" when K disabled nodes of the container also match; "No nodes match" at N = 0; a spinner while the pool is computed. M is the container's nodes in the last build pool, by final tag |
| Matched list | the matched nodes in container order, below the count; matching disabled nodes follow, dimmed and marked "disabled" |
| Full-screen picker | the node filter picker narrowed to the container: its count adds "· N off"; disabled nodes are listed dimmed with "disabled" (the owner, 2026-12-03: "show them, but grey"); their emoji count in the chips |
| Hint | "Empty = all nodes. New matching nodes join on every rebuild." |
| Invalid regex | the field shows "Invalid regex", Add is disabled |
| Buttons | Cancel / Add; when the window is opened for an existing row — Cancel / Save |

Adding a member equal to an existing one (same container, filter and
invert) changes nothing. A different filter on the same container is a new
member.

## Branches

| Branch | Rows | Written as |
|---|---|---|
| Directions | each Direction by its label; its twin "<label> · auto" when the Direction has auto-select on | `{type: direction, tag}` |
| folder (a branch each) | first "Nodes of this folder…" (opens the window), then its nodes, the folder's auto-select nodes included | `{type: folder, folder_id, filter?, invert?}` / `{type: node, folder_id, tag}` |
| subscription (a branch each, by Profile-Title) | first "Nodes of this subscription…" (opens the window), then its nodes, also for a folded subscription | `{type: subscription, folder_id, filter?, invert?}` / `{type: node, folder_id, tag}` |
| Nodes | standalone servers, hop chains, other link groups | `{type: node, tag}` |
| `direct-out` | a separate row under the branches, at branch level (not a leaf of the last branch) | `{type: node, tag: "direct-out"}` |

## Rules

- An already picked target carries a check mark and is not added again. The
  container row never carries the mark: the same container can be added
  again with another filter.
- A target from which a path leads back into this group (through a group, a
  chain or a Direction that took this group in) is dimmed with the second
  line "Leads back to this group" and cannot be picked.
- The built-in `block` is not offered: the core never picks a blocking
  member.
- Disabled nodes are shown dimmed but can be picked: the link is kept and the
  member comes back once the node is enabled.
- No search; with thousands of nodes a subscription branch is simply long.

## Invariants

- `direct-out` is always written `type: node` — otherwise the launcher does
  not resolve the link.
- A whole-container link writes no `tag`; a Direction link writes no
  `folder_id`.

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 2 | [782](../../../tasks/782-link-groups.md) | In progress | W5: container row → "Nodes from <name>" window with a name filter, invert and live count |
| 1 | [782](../../../tasks/782-link-groups.md) | In progress | W3: popup tree — Directions, a branch per folder and subscription, Nodes, `direct-out` row at branch level; chosen marked, leading back dimmed with “Leads back to this group”; not checked on the emulator (W4) |
