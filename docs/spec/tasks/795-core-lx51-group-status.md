# 795 — Core lx.51: lean group list, GetGroup, auto-group check status on the node screen

| Field | Value |
|-------|-------|
| Status | Done — emulator verified (lx.52, 2026-12-09); released in v2.26.4. Follow-up 2026-12-11 (check at wake, "Overdue"): emulator verified, not released |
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

## Follow-up, 2026-12-11: the check put off by the screen pause

### Problem

A user (support chat, 2026-12-11), auto group in mode fastest: the node screen
reads "Last check 15 min ago / Next check in 15 min", and the check does not
come.

### Diagnosis

- The screen is right: it polls `GetGroup` every 2 s and redraws every second.
- Background mode Always pauses the core when the screen goes off, Lazy — in
  Doze, Never — never (`BoxService`). A paused core stops the check timer of a
  group; on wake it restarts the timer for a **full** interval from the wake
  (sing `service/pause/timer.go`). With the screen turned on for a minute now
  and then, the scheduled check is put off again and again.
- "Next check" added one more interval when the check was overdue (meant for
  the tick the core skips right after an urgent check): a made-up time.
- Outside the core the only way to ask for a check is the manual one (`URLTest`
  RPC, the same as the button and the Debug API). It is not the scheduled
  run: it clears the members' penalties, probes every member and reselects
  with force; in hold it may move off the held node, in balancer it rebuilds
  the pool.
- The core does not report whether a group is on the active routing path or
  idle (no traffic for `idle_timeout`, 30 min by default); it skips such groups
  on purpose. The group status has no field for either.

### Solution

The core is not changed (owner, 2026-12-11).

1. **Check at wake** (`WakeGroupCheck`, service process, no window needed).
   5 s after a wake (the network comes back after the screen or Doze), if the
   core is still awake and there is a default network, the service takes one
   snapshot of the core's connections (open ones and those closed within the
   last 5 min — the core keeps no older ones), collects the tags of their
   chains, and asks for the manual check of each urltest group of mode fastest
   without hold (from the running config) when all of these hold:
   - the group is in the chain of a connection of the snapshot (it carries
     traffic, so it is on the active path and not idle);
   - no check is running, and there was a check (`last_check_time` > 0);
   - more than `interval` passed since the last check.
   No snapshot within 3 s — nothing is checked. A new wake cancels a pending
   one. Not checked: hold, balancer, failover (the manual check would change
   their behaviour), groups without traffic (the core checks an idle group by
   itself on its first connection), a core in mode Never (never paused).
   The first version (2026-12-11, 405c7af11) took "checked on schedule until
   the pause" from the time of the last check; the emulator showed that a
   manual check (at connect, or ours at the last wake) looks the same, and an
   unused group was checked on 3 of 5 wakes. Replaced by the traffic snapshot.
2. **"Next check" when overdue** (owner, 2026-12-11): more than 30 s past the
   due time with no check running reads "Overdue" (ru «Просрочена», zh
   «已逾期»), with no time. Gone: the extra interval added to the countdown and
   "Paused, group idle" (it said "idle" also for a group off the path or under
   the screen pause).

### Verification

- JVM unit `WakeGroupCheckTest`: overdue group with traffic → checked, also
  right after our own check; not overdue, no traffic (also right after the
  check at connect), running, hold, non-fastest, never checked → not; config
  parsing. CI runs Dart tests only: the JVM test is run
  by hand.
- Emulator: Always, screen off / on → the overdue group shows "Checking… ·
  forced" and a fresh "Last check" right after the screen comes on; Never —
  behaviour as before.

### Emulator run, 2026-12-11 (develop b4c4ec42b)

- Passed, mode Always, interval 2m: the Fastest group with traffic reads
  "Overdue", 5 s after the screen comes on "Checking… · forced", then a fresh
  "Last check" — on every wake, also with 30 s screen-on spans; an unused
  Fastest group is not checked on any of 5 wakes, also right after the check at
  connect; a hold group under the pause reads "Overdue" / «Просрочена» and gets
  no request; mode Never — no pause / wake, scheduled checks as before.
- The first build (405c7af11) checked the unused group on 3 of 5 wakes; fixed
  by the traffic snapshot (see Solution).
