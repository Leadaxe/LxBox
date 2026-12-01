# 783 — Deleting a Direction or an auto group: one replacement target picked in the confirmation

| Field | Value |
|-------|-------|
| Status | Done |
| Start date | 2026-12-02 |
| End date | 2026-12-02 |
| Commits | see `git log --grep "783"` |
| Related specs | [026-DIRECTIONS](../features/026-DIRECTIONS/FEATURE.md) P1 · [033-LINK_GROUPS](../features/033-LINK_GROUPS/FEATURE.md) P5 · [027-DEBUG_API](../features/027-DEBUG_API/FEATURE.md) |

## Problem

1. Deleting a Direction silently moved every rule, `route_final` and DNS server
   that named it (or its `<tag>-auto`) to `vpn-1`. The confirmation said only
   "References to it fall back to vpn-1"; the user could not send them
   anywhere else and did not see what exactly moved.
2. Deleting an auto group (feature 033, task 782 W3) left rule targets,
   `route_final` and DNS servers pointing at the deleted tag. The UI does not
   offer a group as a rule target, but an imported backup can carry one. A
   dangling rule target is a fatal `DanglingOutboundRef`
   (`app/lib/services/builder/validator.dart`): the VPN does not start.

## Diagnosis

- Direction deletion: `_deleteDirection` (`app/lib/services/settings_storage/directions.dart`)
  called `_healDirectionRefs`, which is `_retargetOutboundRefs(directionRefRetarget(tag, 'vpn-1'))`
  — the target was hard-wired. The same helper serves disabling, which stays on `vpn-1`.
- Group deletion: `_removeLinkGroup` (`.../link_groups.dart`) cleared chain
  positions, member links and detours, but deliberately did not touch single
  targets by name (W3 followed the launcher's chain deletion); the confirmation
  only warned "will point to a missing target".
- The same retarget core `_retargetOutboundRefs` already rewrote rules
  (including outbound-type preset variables), `route_final` and DNS servers
  (template outbound variables, `body.detour` of user servers) for chain
  rename — it needed only a target parameter.

## Solution

Owner decisions: the confirmation is always shown; one target for all
switching references, `vpn-1` preselected, no "none" option; the choice offers
`direct-out`, enabled Directions and `vpn-1`, except the deleted Direction and its `-auto` (`block` is not offered).

- **Allowed targets** — `deleteReplacementTags` (`app/lib/models/direction.dart`):
  `direct-out`, enabled Directions and always `vpn-1` minus the deleted tag and
  its `-auto`. `block` is not offered: DNS servers switch to the same target,
  and a DNS server on `block` stops resolving. Storage, both dialogs and the Debug API use it; anything else is an
  `ArgumentError` before any write.
- **Storage.** `_deleteDirection(tag, {to = 'vpn-1'})` and
  `_removeLinkGroup(tag, {to = 'vpn-1'})` move rules, `route_final` and DNS
  servers to `to` through `_retargetOutboundRefs`; references to `<tag>-auto`
  go there too (a group has no twin, only its tag moves). Detours, chain
  positions, group members and `include` of other Directions are removed as
  before. `LinkGroupDeleteResult` gained `rules` and `dnsServers`.
- **Impact for the confirmation.** `SettingsStorage.directionDeleteImpact`
  (new) and `linkGroupDeleteImpact` share `_outboundRefImpact` (the same
  predicates as the retarget) and `_detourCarrierNames`; the Direction impact
  also lists chains (`clearChainHopRefs`), groups (`dropGroupDirectionMembers`)
  and Directions holding it in `include`.
- **Dialog** — `app/lib/widgets/delete_retarget_dialog.dart`
  (`showDeleteRetargetDialog`, `DeleteRefs`). Sections "These will switch to
  the chosen target:" (rules, Default route, DNS servers) with the existing
  `OutboundPicker` labelled "Switch to", and "These lose the link:" (detour and
  chains, groups, Direction options). No switching references — no picker;
  no references at all — "Nothing refers to it.".
- **Direction editor** (`direction_edit_screen.dart`): title "Delete
  direction?", lead "Direction %s will be deleted.", the dialog above; the
  result carries `deleteTarget`. `routing_screen.dart` passes it to
  `DirectionMutations.delete(..., to:)` and no longer shows a SnackBar after
  deletion — everything was listed in the confirmation.
- **Auto group** (`link_group_edit_screen.dart`, `link_group_edit_flow.dart`):
  with rules, `route_final` or DNS on the group — the same dialog with the
  group's title and first phrase; otherwise the previous confirmation
  unchanged, without a choice.
- **Debug API** `DELETE /directions/{tag}?target=T`: default `vpn-1`; a target
  outside the allowed set → 400. `healed.target` names where `rules` and
  `dns_servers` went; help and `docs/api/debug-api-reference.md` updated. There
  is no Debug API route for deleting an auto group.
- **Strings.** Added: "Direction %s will be deleted.", "Nothing refers to it.",
  "Switch to", "These will switch to the chosen target:", "Rules: %s",
  "Default route", "DNS servers: %s", "These lose the link:", "Detour and
  chains: %s", "Groups: %s", "Direction options: %s" (ru, zh). Removed (no
  longer used): "Remove "%1$s" (%2$s)? References to it fall back to vpn-1.",
  "deleted", "Rules will point to a missing target: %s", "Default traffic
  (route.final) will point to a missing target", "DNS servers will point to a
  missing target: %s".

- **Delete from Home.** The Direction editor opened from the Home node list
  ignored a delete result, so deleting there did nothing. It now goes the same
  way as from Routing: the same confirmation and target choice, then
  `DirectionMutations.delete`, a config rebuild and the auto-reload gate
  (`app/lib/screens/home/widgets/node_list.dart`).

## Risks and edge cases

- `block` is not offered, although a rule may point at it: a DNS server
  switched to `block` would stop resolving, and the DNS editors never offer it.
- `direct-out` as a DNS detour is normalized away by the builder (direct needs
  no detour) — the server simply goes direct.
- Disabling a Direction still moves references to `vpn-1` without a choice —
  out of scope.
- Deleting a Direction from the Home node list editor: that path ignores a
  deletion result (pre-existing), untouched here.

## Verification

- Unit (`test/services/delete_retarget_storage_test.dart`): Direction — impact
  lists all seven kinds; no choice → `vpn-1` with `-auto` references; chosen
  target → rules, `route_final`, DNS on it and the rest removed; a target
  outside the picker → `ArgumentError`, nothing written. Group — impact; no
  choice → `vpn-1`; chosen target; invalid target → group stays.
  `test/services/link_groups_storage_test.dart`: group removal now moves
  `route_final` to `vpn-1`.
- Widget: `test/widgets/delete_retarget_dialog_test.dart` (picker shown or not,
  `vpn-1` by default, chosen target returned, Cancel → null);
  `test/screens/link_group_edit_screen_test.dart` (choice with rules, none
  without).
- Debug API: `test/services/debug/directions_handler_test.dart` — `?target=`
  moves rules, `route_final` and DNS; bad target → 400; `healed.target`.
- Emulator scenario:
  1. Routing → add a Direction `vpn-2`; a rule on `vpn-2`, Default traffic on
     `vpn-2`, a user DNS server with detour `vpn-2`, a source with detour
     `vpn-2`. Open `vpn-2` → Delete: the confirmation lists the rule, Default
     route, the DNS server, the source; "Switch to" shows `vpn-1`. Pick
     `direct`, Delete: the rule, Default traffic and DNS server are on
     direct-out, the detour is None, the VPN starts.
  2. Delete a Direction nothing points to: "Nothing refers to it.", no picker.
  3. Import a backup whose rule and `route_final` name an auto group; delete
     the group: the confirmation has the picker; after Delete the rule and
     `route_final` are on the chosen target and the VPN starts.

## Unresolved / follow-up

- Disabling a Direction still moves its references to `vpn-1` in storage with
  no choice; re-enabling does not bring them back. That is the owner decision
  of 28.06.2026 (task 202, variant B) and is kept as is.
