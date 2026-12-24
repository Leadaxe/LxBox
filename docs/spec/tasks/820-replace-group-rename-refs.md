# 820 — References follow a renamed source group

| Field | Value |
|-------|-------|
| Status | In 2.27.0. Written and tested; the emulator check goes with the 2.27.0 build |
| Start date | 2026-12-24 |
| End date | 2026-12-24 |
| Related specs | [568](568-source-replace-fold.md) source fold; [selector genus and fold](../features/007-NODE_LIST/FUNCTIONS/selector-genus-and-fold.md); contract `NODE_LINK.md` §6 |
| Issues | [#264](https://github.com/Leadaxe/LxBox/issues/264) |

## Problem

A subscription or a folder is replaced with a group, the group is ticked in a
direction. Rename the group: the tick is gone, the group has to be ticked again.
Rules, DNS servers, detours and chains on the group broke the same way.

## Diagnosis

The settings tab of both screens only assigned the new `replace` and saved the
source. Every reference kept the old `replace.tag`. The contract (NODE_LINK §6,
row "renaming a fold") requires rewriting them; the launcher does it in
`RenameFoldRefs`.

## Solution

One entry point, `SubscriptionController.setSourceReplace`, for a subscription
and a folder. The Debug API has no field that writes `replace`, so nothing to
change there.

- Rewritten: Direction `include`; a Direction default filter that is exactly
  the name (`Name` or `^Name$`); rules, preset outbound variables,
  `route_final`; DNS server detour and outbound variable; source detour, node
  detour, `handshake_detour`; chain positions; root group members. Written to
  disk together with the source.
- `<tag>-auto` is rewritten only if the mode is Both before and after.
- Not rewritten when the old name still belongs to a direction, chain, group or
  another fold: the references stay with that owner. A server with the same name
  is not an owner, the build gives it a suffix.
- Not rewritten when the new name (or its `-auto`) is taken by such an owner:
  a reference never moves to another target. The editor already warns about it.
- An empty name, turning the fold off and a change of the mode rewrite nothing.
- Screens opened before the rename (Routing, its DNS tab, the direction editor)
  hold a buffer; they catch up with the rename, so their next save does not
  bring the old name back.

## Not covered

- A direction's node filter that selects the group by a regular expression is
  not rewritten: the contract does not list it.
- The rule editor left open during a rename saves the target it was opened with.

## Verification

- `test/subscription/source_replace_rename_test.dart` — every kind of reference
  for a subscription and a folder, and the edge cases. Red before the change.
- `test/screens/routing_directions_reorder_test.dart` — Routing and the
  direction editor open during a rename.
- `test/screens/dns_settings_screen/dns_servers_reorder_test.dart` — the DNS tab.
