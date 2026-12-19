# 804 — Find & replace in a folder

| Field | Value |
|---|---|
| Status | Done — reworked 2026-12-14 to the look and logic of the subscription Filters tab (a list of rules, the same rule editor); the rework is covered by unit and widget tests and a green CI run, not run on the emulator (owner, 2026-12-14: «давай без эмулятора. задача стандартная»); the earlier one-form version was emulator-verified on dev.42 and dev.48 |
| Date | 2026-12-11 |
| Related tasks | 234 (folders), 236 (folder test actions), 237 (member settings), 302 / 307 / 332 (subscription import rules), 439 (node links) |
| Source | GitHub issue #238 |
| Owner decision | 2026-12-11: a tab in the folder; a preview of who is hit, Apply; nothing is stored; actions Enable, Disable, Replace; the contract and storage do not change; "делай". 2026-12-14: «шаблон замен в папке не так сделан как шаблон замен в подписке и он менее удобен … взять логику и дизайн из подписки и просто заменить на логику разовой замены и надо связки правил сделать» — the tab takes the look and the rule logic of the subscription Filters tab: a list of rules, several conditions joined by AND / OR, the same rule editor |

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

The tab looks and works like the Filters tab of a subscription: a list of
rules, each rule opened in the same full-screen editor. The difference is
when the rules run: here once, on Apply, and they are not kept.

```
[ Servers | Find & replace | Settings ]

(i) Rules change the servers of this folder once, when you tap the
    button below. They are not kept after you leave the folder.

[on] Replace  * contains tribukvy.ltd            [del] [drag]
              * = limonix.pw
[on] Disable  tag !contains WARP                 [del] [drag]

Preview                          12 of 120 servers
WARP-LTE-1   a1.tribukvy.ltd → a1.limonix.pw
WARP-LTE-9   Stays as is: …
Show all 12
[ ▶ Change 11 servers                         ] [ + ]
```

Rule editor (Add rule / tap on a rule) — the editor of the Filters tab:

```
[x] Add rule                                   Save
[ Rule | Matches ]

Conditions                              (AND | OR)
[ Path ▾ (whole node)                        ] [x]
[ contains ▾ ] [ Value                          ]
[ ] Not        [ ] Case-sensitive
+ Add condition

Action
( Disable ) ( Enable ) ( Replace )
  Replace only:
  [ Target path ▾                               ]
  ( Set whole value ) ( Substitute part )
  [ Find inside the value ]      Substitute part only
  [ New value                                   ]
```

| Element | Behaviour |
|---|---|
| Rule list | Rules run top to bottom; drag to reorder. A rule row: switch (off = the rule is skipped), action badge, the conditions in one line, for Replace the target and the new value; tap opens the editor, the bin removes the rule. Empty list: "No rules yet. Add one to change or switch many servers at once." |
| Conditions | One or more; with two or more an AND / OR switch appears. Each: Path, comparison (`contains` default, `equals`, `matches` — regular expression), Value, Not, Case-sensitive. |
| Path, Target path | Combobox: a text field with ▾ suggestions — the paths of the folder's servers (`peers.0.address`, `mtu`, `jc`, `tag`, `server_port`…), any path can be typed. An empty Path = search the whole server. The Filters tab of a subscription gets the same suggestions from the subscription's servers. |
| Value | Text. **Every Value empty = the rule acts on every server of the folder** (line under the heading: "Leave the value empty to act on every server."; the rule row then reads "every server"). This is the one difference from a subscription rule, which needs a condition. |
| Enable / Disable | Turn the matching servers on / off. In a list the last rule that matched a server decides its switch. |
| Replace → Set whole value | The Target path's value becomes New value. Needs a Target path. |
| Replace → Substitute part | Only the found text inside the value is replaced. "Find inside the value" is plain text; left empty, the condition's own pattern is used (with `matches` — as a regular expression, `$1`, `$2` in New value are its groups). Target path empty = the text is replaced in every value of the server. With "every server" the text to find must be typed. |
| New value | May be empty (removes the found text, e.g. a piece of the name). |
| Matches (editor tab) | What this one rule does to the folder's servers, by the same plan as Apply: will be enabled / disabled, `old → new` per field, "Already on" / "Already off", "Stays as is: <reason>". |
| Preview | Under the rule list, for all switched-on rules together; recomputed when the list changes. Count line "N of M servers" (N — servers the rules touch, M — servers of the folder; groups and unreadable entries not counted). Per server: `old → new` per field (the new name is the one that will be stored: a taken name already has its `-2`), `on → off`, "Already on" / "Already off", or "Stays as is: <reason>". First 5 rows, then "Show all N". |
| Button | "Change N servers" (N = 1: "Change 1 server") — N = servers that will actually change. Nothing to change → "Nothing to change", greyed. Next to it "+" — Add rule. |
| After Apply | The screen goes to Servers; a bottom line "Changed N servers", plus "N stayed as is." when some did. The rule list stays while the folder screen is open; closing the folder screen drops it. |

Default action of a new rule: Disable (as in Filters). Suggestions come from
the folder's own servers, so a WireGuard server shows `peers.0.address`, not
`server`.

### Rules

1. **Which entries.** Only servers: a folder entry that reads as a server.
   An auto group and an entry that does not read are not shown, not counted
   and never touched. Hop chains in the folder are not folder entries and are
   out of scope.
2. **Where the conditions and the edit work.** On the server's body the way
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
   All rules run over the body first, in list order — a rule sees the edit
   of the rule before it. Writing back, reading back and the address and
   port checks happen once, on the result of all rules: a server either
   takes the whole result or stays as is, switch included.
4. **Links survive.** The edit goes the same way as a hand edit
   (`updateMemberAt`): the record keeps its personal detour, TLS policy and
   other record fields; a changed `tag` renames the server and detours,
   hop chains, groups and rules that point at it follow the new name. One
   Apply = one write of the folder and one link update for all renames.
5. **Enable / Disable** set the switch the same way as the server's own
   switch: Enable also clears a stored core-rejected verdict.
6. **A changed body clears the core-rejected verdict** and turns the server
   on, the same as a hand edit of the body. An Enable / Disable rule that
   matched the same server is stronger: the server ends up as that rule
   says.
7. **Apply works on the folder as it is at the moment of the press**: the
   preview is computed again, so a server added or removed in between is
   counted correctly.
8. Nothing is stored: no new field in the folder record, the settings file
   or the backup; the contract does not change. The rule list lives in the
   open folder screen only.
9. A rule that is switched off, not finished (a broken regular expression,
   Replace without a target and without a text to find) is skipped.

### Not in scope

- Rules kept in the folder and run on import (discussed and rejected: hidden
  logic, a hand edit would be overwritten).
- The same in the desktop launcher (it has no editing that survives
  updates at all; separate request Leadaxe/singbox-launcher#169).
- The "Enable import rules" master switch of the Filters tab: nothing here
  runs on its own, so there is nothing to switch off.

### Findings

- AmneziaWG MTU from a link or `.conf` was capped at 1280 on reading, so
  `mtu = 1400` on such a server stayed as is. Since 19.12.2026 the MTU is kept
  as written ([task 473](473-contract-115-awg-mtu-by-registry.md)), and the
  change is saved.

## Implementation

- `widgets/import_rule_editor.dart`: the rule editor screen and the rule
  row, shared by the Filters tab and this tab. Parameters: the Matches
  preview function, path suggestions, "empty value = every server".
- `services/subscription/import_rules.dart`: `applyRulesToJson` — the body
  of `applyRulesToNode` over a given map; `jsonFieldPaths` — path
  suggestions from a set of bodies.
- `models/import_rule.dart`: `writeJsonPath` walks list indexes
  (`peers.0.address`), as `readJsonPath` already does; an index outside the
  list is refused.
- `services/folder_find_replace.dart`: `folderRule` (a tab rule → an engine
  rule, "every server" included); `planFolderEdit(folder, rules)` →
  per-member plan (change / already / stays as is + reason, new text, new
  switch state, name); `folderFieldPaths(folder)` — suggestions.
- `SubscriptionController.applyFolderEdit(index, rules)` (folder_ops):
  plans again on the current folder, writes all members in one list, one
  `_relink` with all renames, one `_persist`.
- `screens/folder_detail/find_replace_tab.dart` — the tab: rule list,
  preview, bottom bar.

## Acceptance

- Domain: one rule — Path empty, Value `tribukvy.ltd`, Replace, Target path
  empty, Substitute part, New value `limonix.pw` → every server with the old
  domain (link, `.conf`, JSON) has the new one in its source; a detour to it
  and a chain through it still resolve.
- `jc` set to 6 on every AWG server of the folder; other values unchanged.
- Two rules in one Apply (`jc` = 6, then `jmin` = 50) change both values.
- Two conditions joined by OR hit the servers matching either.
- Value left empty: the rule acts on every server of the folder.
- The rule editor and the rule row are the ones of the Filters tab; the
  Filters tab looks and works as before, plus path suggestions.
- Disable with Not: every server except those whose name contains `WARP`
  turned off; the preview count matches.
- A tag rename through Replace keeps detours that point at the server.
- A change the source form can't keep shows "Stays as is" and is not written.
- Unit tests for the planner (each source form, Not, empty value, rename,
  stays-as-is reasons) and for `writeJsonPath` with an index.
