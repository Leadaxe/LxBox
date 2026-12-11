# 804 — Find & replace in a folder

| Field | Value |
|---|---|
| Status | Done — emulator-verified on dev.42 (domain replace in link / .conf / JSON, Disable with Not, detour kept) and dev.48 (empty replacement leaving a bad address stays as is, "1 server") |
| Date | 2026-12-11 |
| Related tasks | 234 (folders), 236 (folder test actions), 237 (member settings), 302 / 307 / 332 (subscription import rules), 439 (node links) |
| Source | GitHub issue #238 |
| Owner decision | 2026-12-11: a tab in the folder; one condition, one action, a preview of who is hit, Apply; nothing is stored; actions Enable, Disable, Replace; the condition row is "field — value", the next row "comparison — Not"; the contract and storage do not change; "делай" |

## Problem

A folder holds servers added by hand. When a provider changes its domain
(`tribukvy.ltd` → `limonix.pw`) or a working set of AmneziaWG values
(`jc`/`jmin`/`jmax`), every server of the folder has to be edited one by
one. Deleting the servers and importing them again is not a way out: a
deleted server leaves every detour, hop chain and explicit group member it
was in (owner's decision 09.12.2026), and those links have to be made again
by hand.

A subscription has the Filters tab for this, but its rules work differently:
they are kept with the subscription and run on every update over a freshly
downloaded list. A folder has no update; its servers are the user's own.

## Solution

A **Find & replace** tab on the folder screen, between Servers and Settings.
It edits the folder's servers in place, once, the way a hand edit in the
server's editor does. Nothing new is kept in the folder; nothing runs later
on its own.

### What the user sees

```
[ Servers | Find & replace | Settings ]

Which servers
[ Field ▾ (whole server) ] [ Value            ]
[ contains ▾             ] [ ] Not

Action
( Enable ) ( Disable ) ( Replace )
  Replace only:
  [ Field ▾ (whole server) ]
  [ Find            ] [ Replace with      ]

Preview                          12 of 120 servers
WARP-LTE-1   a1.tribukvy.ltd → a1.limonix.pw
WARP-LTE-9   Stays as is: …
Show all 12
                               [ Change 11 servers ]
```

| Element | Behaviour |
|---|---|
| Field (condition) | Combobox: a text field with ▾ suggestions — the paths of the folder's servers (`peers.0.address`, `mtu`, `jc`, `tag`, `server_port`…), any path can be typed. Empty = the whole server (search anywhere). |
| Value | Text. Empty = every server of the folder (Not is then off and greyed). |
| comparison | `contains` (default), `equals`, `matches` (regular expression). Case-insensitive, as the Filters default. |
| Not | Inverts the condition: the action hits the servers that do NOT match. |
| Enable / Disable | Turn the matching servers on / off. |
| Replace → Field | Where to write. Empty = the whole server: Find is replaced in every value. |
| Replace → Find | Empty = the Field's whole value is set to Replace with. Filled = only that text inside the value is replaced (plain text, not a pattern). |
| Replace → Replace with | The new value or text. May be empty (removes the found text, e.g. a piece of the name). |
| Preview | Recomputed as the form changes. Count line "N of M servers" (M — servers of the folder, groups and unreadable entries not counted). Per server: what changes (`old → new` per field, `on → off`), "Already on" / "Already off", or "Stays as is: <reason>". First 5 rows, then "Show all N". |
| Button | "Enable N servers" / "Disable N servers" / "Change N servers" (N = 1: "… 1 server") — N = servers that will actually change. Nothing to change → "Nothing to change", greyed. |
| After Apply | The screen goes to Servers; a bottom line "Enabled N servers" / "Disabled N servers" / "Changed N servers", plus "N stayed as is." when some did. The form keeps its values while the folder screen is open, so the next field (jmin after jc) is one more Apply. |

Default action: Enable (first chip). Field suggestions come from the
folder's own servers, so a WireGuard server shows `peers.0.address`, not
`server`.

### Rules

1. **Which entries.** Only servers: a folder entry that reads as a server.
   An auto group and an entry that does not read are not shown, not counted
   and never touched. Hop chains in the folder are not folder entries and are
   out of scope.
2. **Where the condition and the edit work.** On the server's body the way
   the core gets it:
   - source written as a sing-box object → that object itself (it goes to
     the core as written); unknown keys stay;
   - link or `.conf` → the body the app makes from it (the JSON tab of the
     server editor).
3. **How the edit is written back — in the server's own form.**
   - sing-box object: the edited object, JSON with a two-space indent (as
     Save on the Source tab; comments are not kept).
   - `.conf`: a `.conf` made from the edited body; refused when the body has
     a key `.conf` cannot hold.
   - link: a link made from the edited body.
   - Then the written text is read back; when it does not give exactly the
     edited body (a value the app changes on reading, a key the form drops),
     the server **stays as is** with the reason "its link can't keep this
     change" / "its .conf can't keep this change". The server's form is never
     switched to JSON on the way.
   - Xray JSON and a sing-box document (`outbounds` / `endpoints`, a
     server with detour nodes inside) → "Stays as is: this source form can't
     be edited here".
   - The result does not read as a server → "Stays as is: not a valid
     server after the change".
   - A server address or port the edit changed and left invalid (a host
     with an empty label or a trailing dot, such as `de.` after removing
     `tribukvy.ltd`; a port outside 1–65535) → "Stays as is: the server
     address / the port is not valid after the change". Checked fields:
     `server`, `server_port`, `peers.N.address`, `peers.N.port`; values the
     edit did not change are not judged.
4. **Links survive.** The edit goes the same way as a hand edit
   (`updateMemberAt`): the record keeps its personal detour, TLS policy and
   other record fields; a changed `tag` renames the server and detours,
   hop chains, groups and rules that point at it follow the new name. One
   Apply = one write of the folder and one link update for all renames.
5. **Enable / Disable** set the switch the same way as the server's own
   switch: Enable also clears a stored core-rejected verdict.
6. **A changed body clears the core-rejected verdict** and turns the server
   on, the same as a hand edit of the body.
7. **Apply works on the folder as it is at the moment of the press**: the
   preview is computed again, so a server added or removed in between is
   counted correctly.
8. Nothing is stored: no new field in the folder record, the settings file
   or the backup; the contract does not change.

### Not in scope

- Rules kept in the folder and run on import (discussed and rejected: hidden
  logic, a hand edit would be overwritten).
- The same in the desktop launcher (it has no editing that survives
  updates at all; separate request Leadaxe/singbox-launcher#169).
- Several conditions with AND/OR (the subscription Filters keep them).

### Findings

- AmneziaWG MTU from a link or `.conf` is already capped at 1280 on reading
  (registry rule, `awg_mtu_clamped`), so `mtu = 1400` on such a server stays
  as is with "its link/.conf can't keep this change". A plain WireGuard
  server takes it.

## Implementation

- `services/subscription/import_rules.dart`: `applyRulesToJson` — the body
  of `applyRulesToNode` over a given map (the node one calls it with
  `emitRaw`).
- `models/import_rule.dart`: `writeJsonPath` walks list indexes
  (`peers.0.address`), as `readJsonPath` already does; an index outside the
  list is refused.
- `services/folder_find_replace.dart`: the form (`FolderEditQuery`) → one
  `ImportRule`; `planFolderEdit(folder, query)` → per-member plan
  (change / already / stays as is + reason, new text, dialect, name);
  `folderFieldPaths(folder)` — suggestions.
- `SubscriptionController.applyFolderEdit(index, query)` (folder_ops):
  plans again on the current folder, writes all members in one list, one
  `_relink` with all renames, one `_persist`.
- `screens/folder_detail/find_replace_tab.dart` — the tab; the folder
  screen gets a third tab.

## Acceptance

- Domain: Field empty, Value `tribukvy.ltd`, Replace, Field empty, Find
  `tribukvy.ltd`, Replace with `limonix.pw` → every server with the old
  domain (link, `.conf`, JSON) has the new one in its source; a detour to it
  and a chain through it still resolve.
- `jc` set to 6 on every AWG server of the folder; other values unchanged.
- Disable with Not: every server except those whose name contains `WARP`
  turned off; the preview count matches.
- A tag rename through Replace keeps detours that point at the server.
- A change the source form can't keep shows "Stays as is" and is not written.
- Unit tests for the planner (each source form, Not, empty value, rename,
  stays-as-is reasons) and for `writeJsonPath` with an index.
