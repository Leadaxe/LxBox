[English](server-folders.md) · [Русский](server-folders.ru.md)

# Server folders and the single source list — grouping standalone servers

Folders gather standalone servers (VLESS links, WireGuard and AmneziaWG
configs) under one name, switch and tag prefix, and share one ordered list
with subscriptions and chains.

| Field | Value |
|------|----------|
| Feature | [007-NODE_LIST](../FEATURE.md) |
| Promises | P14 |
| State | ✅ written from code, 2026-09-28 |

## What it does

A **folder** gathers standalone servers into one container with a shared
name, switch, tag prefix and detour policy — instead of a scatter of a dozen
imported files. Folders, subscriptions, standalone servers and chains live
in **one list** on the Servers screen, in the order the person sets.

## Parameters

| Parameter | Where | Values | Default |
|---|---|---|---|
| Folder name | folder header (Rename) | string | set on creation |
| Folder on/off | switch in the Servers list | on/off | on |
| Member on/off | switch on the member | on/off | on |
| Tag prefix, detour policy, Replace with a group | folder → Settings (the same form as for a subscription) | as for a subscription | prefix empty |
| Member's personal detour | tap on a member → node settings | node / none | none |

## Inputs / Outputs

**Input into a folder:** "Paste from clipboard", "Import from files…"
(several files), "Add by URL…" (a one-time snapshot), "Add auto node…" (an
auto-select group among the members of this folder); "Move to folder…" on a
standalone server or a member of another folder.
**Output:** nodes of enabled members with the folder prefix → config build;
the folder record in the single source list.

## Rules and invariants

- **Member ↔ node strictly 1:1.** A fragment containing several nodes is
  split into several members when added. A member stores its original text
  (a link or a whole WG/AWG config), the node is derived from it anew.
- An unnamed node from a file gets the file name without the extension;
  collisions — with a suffix.
- A disabled folder gives no nodes; a disabled member does not get into the
  config. A broken member lives in the folder ("Unreadable entry") and does
  not go into the config.
- Editing a member with unparsable text — rolled back with an error, the
  member is untouched.
- **"Add by URL…" is a snapshot:** one request, the nodes become static
  members, no subscription is created, the address is not stored ("Fetched
  once …").
- **Deleting a folder:** "Delete folder & servers" or "Keep servers" —
  members are moved out as standalone servers; auto-select groups are then
  deleted and named in the dialog; if the folder has only groups, there is
  no "Keep servers".
- **Clearing a folder:** "Clear folder…" in the ⋮ menu above the server
  list, or "Clear folder" in the delete dialog, deletes every server and
  keeps the folder, its settings and auto-select groups; a confirmation
  names the number of servers and the link groups that lose members. Links
  to the deleted servers go as on any server deletion.
- **Move out of folder** — the member becomes a standalone server right
  after the folder; an auto-select group has no such item.
- **The detour goes with the server.** Moved out or kept, a server uses the
  detour it had in the folder: its own or the common one, with the same mode;
  a switched-off one stays off. In another folder the detour of that folder
  works; without one, the former common detour becomes the server's own.
- **Tap and long press on a member.** A tap opens the node card (an auto
  node too: its Settings is the group form). The long-press menu: Move to
  folder…, Move out of folder, Delete; "Edit…" (the raw text dialog) only
  for a broken member — otherwise its text cannot be fixed.
- **Auto node pool:** the same members that may enter Direction selectors —
  Tailscale without an exit node never, a chain link (a member that another
  member uses as its personal detour) only with "Register detour servers".
  An auto node with no members is left out of the config and the build report
  says so; with the folder replaced by an Auto group the auto node is built
  but reachable from no group, and the report says that too.
- **Standalone server → folder:** its personal prefix and detour policy are
  discarded, the folder's apply. A member's personal detour survives moves
  between folders and moving out.
- Members are ordered by drag-and-drop; with an active filter inside the
  folder dragging is disabled.
- A subscription cannot be put into a folder; there are no nested folders;
  there is no member deduplication.
- The screen closes itself if the folder was deleted or disappeared.
- **The single source list:** subscriptions, servers, folders and chains are
  one sequence; dragging writes the whole permutation as one record; a chain
  can stand between a server and a subscription; deleting a record from the
  middle does not shift the neighbours; an unreadable record keeps its
  place.
- A node's membership in a folder for the main screen filter is by the
  folder's tag prefix ([filters](node-filters.md)).

- **Find & replace** (the folder's second tab): a list of rules in the
  look of the subscription Filters tab — each rule is one or more conditions
  (path, comparison, value, Not, Case-sensitive; AND / OR) and an action
  (Enable, Disable, Replace); a rule with no value acts on every server. A
  preview of the servers the rules hit, Apply. The edit is made once, in place, the way a
  hand edit is: each server keeps its own form (link, `.conf`, JSON), its
  links follow a rename; a change the server's form can't keep leaves that
  server as is with the reason. Nothing is stored in the folder and nothing
  runs later on its own; groups and unreadable entries are not touched.

- **Duplicate…** (long press on the folder): a copy of the folder with its
  servers, auto nodes and settings right below the original, under a name the
  person gives, turned off. Links inside the folder (a member's detour, the
  folder detour, an auto node's explicit members) point into the copy; links
  from outside stay on the original. Replace with a group, hop chains and
  Tailscale state directories are not copied.

## Boundaries

- Subscriptions and their update, adding a source —
  [001-SUBSCRIPTIONS](../../001-SUBSCRIPTIONS/FEATURE.md).
- Editing a member's node —
  [008-NODE_EDITOR](../../008-NODE_EDITOR/FEATURE.md); chains and detour
  policy — [006-DETOUR_AND_BALANCE](../../006-DETOUR_AND_BALANCE/FEATURE.md).
- Folding a folder into a group — [genus and fold](selector-genus-and-fold.md).
- Chains are not a filter source on the main screen.

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 1 | [234F](../../../tasks/234F-server-folders/spec.md) | Implemented, device-verified | Folder: members 1:1, shared switch, operations, snapshot by URL |
| 2 | [098](../../../tasks/098-reorder-subscriptions-and-unify-dns.md) | DONE | Dragging source records |
| 3 | [237](../../../tasks/237-folder-member-node-settings.md) | implemented | Folder member: full node settings, personal detour |
| 4 | [239](../../../tasks/239-folder-detour-symmetry.md) | implemented | Detour symmetry of a folder with a subscription |
| 5 | [278](../../../tasks/278-folder-detail-orphan-pop.md) | RELEASE v2.15.10 | An orphaned folder screen closes itself |
| 6 | [322F](../../../tasks/322F-balancer-node/spec.md) | — | "Add auto node…" — an auto-select group in a folder |
| 7 | [509](../../../tasks/509-mixed-source-reorder.md) | Released v2.25.1 | A chain is sorted together with its neighbours |
| 8 | [524](../../../tasks/524-unified-source-entries.md) | Released v2.25.3 | Single list of source records, one writer |
| 9 | [568](../../../tasks/568-source-replace-fold.md) | Implemented, awaiting merge | Replace with a group for a folder |
| 10 | [675](../../../tasks/675-folder-auto-node-silent-drop-and-pool-gates.md) | Done | Auto node: report on an empty or unreachable group, pool gates as in Directions |
| 11 | [686](../../../tasks/686-folder-auto-node-source-tab.md) | In progress | A member is edited in its card; "Edit…" only for a broken member |
| 12 | [804](../../../tasks/804-folder-find-and-replace.md) | Done | Find & replace tab: a list of rules as in subscription Filters, Enable / Disable / Replace, preview, Apply |
| 13 | [806](../../../tasks/806-folder-duplicate.md) | In progress | Duplicate a folder with its servers, turned off |
