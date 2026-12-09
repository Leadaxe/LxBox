# 795 — Core lx.51: lean group list, GetGroup, auto-group check status on the node screen

| Field | Value |
|-------|-------|
| Status | Done — emulator verified (lx.52, 2026-12-09); released in v2.26.4 |
| Start date | 2026-12-07 |
| End date | — |
| Commits | see `git log --grep "(795)"` |
| Related specs | feature 006 → [group check status](../features/006-DETOUR_AND_BALANCE/FUNCTIONS/group-check-status.md), [balancing](../features/006-DETOUR_AND_BALANCE/FUNCTIONS/balancing.md); core sing-box-lx SPEC 168 §6.1, §7 |

## Problem

The owner, 2026-12-07: the core got better observability (penalties, the
state of a check); the auto node should show the ping of each member, its
penalties, when the last check was and when the next one comes.

Core v1.14.7-lx.51 (SPEC 168 §6.1) splits the group status in two:

- `GetGroups` and every `SubscribeGroups` frame carry at most 10 items per
  group (selected first, then `selected_udp`, then config order), plus
  `items_total` and `pool_size`. The check state, the settings and the
  penalties are not filled there.
- `GetGroup(tag)` (unary) returns one group in full: every item, the
  penalties of each, `tolerance`, `hold`, `interval_seconds`,
  `check_running`, `check_forced`, `check_urgent`, `last_check_time`.
- The core sends no frame when a check starts or ends; the dynamics are read
  by polling `GetGroup` while a group screen is open (owner's decision in the
  core). Older cores are not supported.

Without changes, the app cuts every list built from group items to 10.

## Diagnosis

Consumers of group items (inventory 2026-12-07):

| Place | Uses | With the 10-item cap |
|---|---|---|
| `node_selection.dart` `applyGroup` → `HomeState.nodes` | full membership | the main list shows 10 of 112; mass ping and auto-ping cover 10 |
| `setAutomationActiveState(nodes)` → `AutomationCache` | full membership | the Tasker node list has 10 |
| `appfunctions/AssistantCore.kt` (`liveGroups`) | full membership | wrong exit count, list cut, selecting an exit past 10 fails with "No such exit" |
| `chain_hop.dart` `groupsWithoutChainHops` | items | fewer than 10 real members once hops are filtered |
| everything that reads `selected`, `type`, `selectable` | — | unaffected |

Node pings shown on the main screen come from `GetOutbounds` and the app's own
tests, not from group items: unaffected.

## Solution

Owner's decisions, 2026-12-07:

1. **Membership from `GetGroup`.** The members of the selected Direction (the
   main list, mass ping, auto-ping, the Tasker list) and of the assistant's
   groups come from one `GetGroup(tag)`: on tunnel start, config reload, a
   change of the selected Direction and pull-to-refresh. Subscription frames
   give only `selected`. With the tunnel down the list comes from the config,
   as before. Nothing is cut to 10.
2. **Check status on the auto node screen** — see
   [group check status](../features/006-DETOUR_AND_BALANCE/FUNCTIONS/group-check-status.md).
   Members stay collapsed, as now. Times tick while the screen is open.
3. **Launcher parity:** the same block in the node window
   (`ui/servers_node_info.go`) on top of `services.GroupDetailSource`
   (launcher develop e16c9d8a / be7f51d2).

Code (L×Box):

- Kotlin: `serializeGroup` carries `itemsTotal`, `poolSize`, the check state,
  the settings and per-item `penalties`; a unary `getGroup(tag)` on both roles.
- Dart: `CcGroup` gets the new fields; `CcChannel.getGroup(tag)`.
- `kCoreBuildTagsPin` and `app/android/libbox.version` → lx.51 once tagged.

## Verification

- Unit: `CcGroup.fromMap` with and without the new keys; the status line
  for every state (never, ticking, due, checking forced / urgent, paused);
  membership from `GetGroup` for a 112-node Direction.
- Emulator (after the lx.51 tag): a Direction with more than 10 nodes shows
  all of them; Tasker list complete; the auto node screen shows pings,
  penalties, last / next check, "Checking…" during a manual test; ru / zh.
- Launcher: the node window of an auto group on lx.51.

### Emulator run, 2026-12-08 (develop 2f01e27ca, core lx.51)

- Passed: a 280-node subscription keeps all 269 members on the main list and
  in mass ping; Last / Next check tick, `Checking… · forced` then `just now`;
  polling resumes after the background; stopping the tunnel hides the rows
  without a crash; a manual pick far past the first ten works; Tailscale with a
  `null` `tailscaled.state` comes back up, the other nodes keep working; no
  crashes or ANR.
- Fixed after the run: in hold the core moves `last_check_time` only on an
  urgent switch (`holdCheck` returns before `urgentEnd` while the held node
  answers), so a held group under traffic read "Paused, group idle". The client
  now takes the later of `last_check_time` and the held node's test time
  (`groupCheckStatus`; the launcher `groupLastCheck`).
- Dropped from the spec: `ERR`. The core erases the history of a failed test, so
  a failed member has no result at all; the screen shows nothing.
- Not seen: penalties (no failing connections on the bench).
