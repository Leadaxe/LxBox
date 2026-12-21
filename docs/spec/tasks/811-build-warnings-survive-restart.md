# 811 — Build warnings survive a restart of the window

| Field | Value |
|-------|-------|
| Status | Parts 1–2 accepted on the emulator (13.12, f3fe3ef9a); part 3 accepted except step 15 (13.12, 4ad020ca6); part 4 (the service applies server picks the core does not see) implemented, Dart tests green, Kotlin compiled and tested only in CI, not checked on the emulator |
| Start date | 2026-12-13 |
| End date | — |
| Commits | `280fa26ef` warnings, tag map; `f3fe3ef9a` group map; `cc7fcaedc` node screen with the VPN off; part 4 — not committed yet |
| Related specs | task 772 (startup timing, «no rebuild»), §505, §615, task 791 |

## Problem

After the window process restarts (closed with Back, opened again) the «⚠ N»
badges of subscriptions and folders and the ⚠ marks on server rows that come
from the last config build are empty until the next rebuild, although the
problem they describe is still there. Not a regression: it has been so since
these records appeared (September–October 2026).

## Diagnosis

- The records live only in `SubscriptionController` memory and are filled only
  by `_generate`: `lastBuildWarningsByTag` (config tag → warnings),
  `lastSourceBuildCodes` (source `id` → codes addressed to the whole source)
  and `lastEmittedTagMap` (config tag → node).
- A cold start with an up-to-date config does not rebuild
  (`bootstrapConfigAction` → `none`, startup log «no rebuild»), so the maps stay
  empty.
- Only the config text itself goes to disk.
- `lastEmittedTagMap` is needed together with the warnings: the row and card
  helpers (`buildWarningsOfRecordNode`, `userServerWarnings`, the node card,
  the folder member) look up a node's config tag in it by identity and fall
  back to `displayTag(prefix, node.tag)`. With warnings restored but no map,
  a second node with the same tag (config tag with a dedup suffix) would show
  the first node's warnings — false text.
- Every value of `nodeBuildWarningsByEmittedTag` and `sourceBuildCodes` is a
  `RegistryWarning` (registry gate, detour yields, build codes).
- The native side writes the config through `stripClashApi`; the builder does
  not emit `experimental.clash_api`, so the saved text equals the built text.
  A mixin that adds the block makes the hash differ — the records are then
  dropped (the safe direction).

Rejected: rebuilding on start (460–600 ms on the window thread, and the build
writes to storage).

## Solution

`app/lib/services/build_records_store.dart`:

- `BuildRecords` — the three maps; the tag map is kept as references
  (`BuildNodeRef`: position in the source — list node or folder member — chain
  hop depth, the node's bare tag, and the config tag only when it differs from
  `displayTag(prefix, tag)`), grouped by source `id`. `capture` makes them by
  identity over the current sources, `resolveTagMap` turns them back into live
  nodes after rehydration; a reference whose source, position or tag does not
  match is skipped.
- `BuildRecordsStore.stage(config, records)` — called by
  `SubscriptionController.generateConfig` after a successful, non-stale build.
- `BuildRecordsStore.configSaved(text)` — called where the config is saved:
  `HomeController.saveParsedConfig` (after a successful native save, not
  awaited) and the windowless update pass (`background_pass.dart`). If the
  text is the staged one, `files/last_build_records.json` is rewritten with
  its records, `format`, `app`, `workspace` and `config_sha256` (hash in an
  isolate, together with encoding and writing the temporary file; the rename
  is on the window thread); a build without warnings writes an empty set. Any other text
  deletes the file. Of several saves in a row the last one writes.
- `BuildRecordsStore.loadFor(savedText)` — returns nothing when the config is
  locked through the Debug API, the registry is not loaded, the file is
  missing or corrupt, or the format, app version, slot name or config hash
  differ (each refusal is one info line `build records: not restored — …` in
  the app log). A warning whose code is unknown to the registry is dropped
  alone. Parameters are not checked against the code's declaration: the build
  legitimately sends undeclared ones (`field` on the sanitizer's node-drop
  branch for any code, `a`/`b`/`value`/`with` on ordered fields, the value
  map's keys on `else_code`), and such a check would eat real marks;
  parameters of another app version never get here — the whole file of
  another version is dropped.
- `SubscriptionController.restoreLastBuildRecords(savedConfig)` — loads and
  applies the records; a build generation counter bumped in `_generate` makes
  it do nothing when a fresh build ran meanwhile.
- `home_screen.dart` bootstrap: on `BootstrapConfigAction.none` with sources and
  a saved config, starts the restore without waiting — the startup path and
  the «no rebuild» line are unchanged.

Workspaces: the file is not in a slot (like `singbox_config.json`). Loading a
slot touches the settings and always rebuilds; the new config gets a new file.
If that rebuild fails, the old file still describes the config on disk, and
the slot name in it differs from the new current slot — dropped.

## Risks and edge cases

- Not restored (empty after a cold start, as before): core reject state,
  template warnings, empty-direction and dropped-rule snack bars, the base of
  the mixin preview, the Debug API views of the last build. The group map is
  restored since part 2.
- Nodes of the tag map that are not in a source (service records) are not
  restored; lookups fall back to the tag, as before.
- Renaming the current slot drops the records until the next rebuild.
- The restored tag map is also read by `disableNodeByCoreTag`,
  `enableNodeByCoreTag`, `resolveCoreRejectNavigation` and the Taildrop tag
  push on a flag toggle: after a cold start they now see the same map as
  before the exit instead of an empty one.
- The hash is taken over the text sent to the native save. A config with
  `experimental.clash_api` (only possible through a mixin) is re-encoded by
  the native side, the hash differs, and the records are dropped.
- Android auto backup (`allowBackup` not set, system default) may carry
  `files/` with the config; the pair stays consistent and the hash, version
  and slot checks still apply.

## Verification

`test/services/build_records_store_test.dart`: round trip on a real
`buildConfig` output (node warnings, source codes, tag map with a dedup suffix
resolved onto fresh node instances), `displayParams`/`ownerTag`/`applied`
preserved, hash mismatch, corrupt file, foreign format/app/slot, Debug API
lock, unknown code and parameter, an empty build overwriting, a non-build save
deleting the file, a reference that no longer matches, the controller restore,
and the race «fresh build before the load is applied».

On the emulator: with VPN up and with VPN down — close with Back, open again:
the same marks and badges; the startup log still says «no rebuild»; edit a
source so a warning changes, rebuild, reopen — the new set.

## Part 2 — the group map (13.12.2026)

### Problem

`lastEmittedGroupMap` (final config tag → auto-select group of a source) was
empty after a cold start without a rebuild. It is not only the pool badges:
`rememberGroupMember` finds the group by it
(`subscription_controller.dart:2298-2302`) and returns `false` without it.

### Diagnosis — the choice or only the display

- What the core runs with on start does not depend on the map. The selector
  takes the member stored in `cache.db` (`sing-box-lx
  protocol/group/selector.go:93-104`), and only without one the `default` of
  the config (`selector.go:107`), which the build takes from the stored
  `manualDefault` / `groupDefaults` (`server_list_build.dart:340-350`).
- VPN up, a member picked right after a cold start: the core switches
  (`node_selection.dart:168`, `:201`) and stores the pick in `cache.db`
  (`selector.go:150-153`). Then `onMemberSelected` →
  `rememberGroupMember(live: true)` (`home_screen.dart:351`) returns `false`:
  the folder's `manualDefault` / the subscription's `groupDefaults` keep the
  old member, `groupDefaultsPending` is not raised, so the start does not
  rebuild for it (`home_screen.dart:1388`). Traffic follows the pick while
  `cache.db` holds it; the `default` of every later config is the old member,
  the pick is not in settings (folder: not in a backup or workspace copy), and
  with the VPN down the node screen shows the old member from the config
  `default` (`outbound_view_screen.dart:166`).
- VPN down, a member picked on the node screen after a cold start:
  `rememberGroupMember(live: false)` (`outbound_view_screen.dart:284`) returns
  `false`, the pick is rolled back and the snack bar «Could not select this
  server» is shown (`:290`) — the choice cannot be made until a rebuild.

So the choice is lost, not only the display: a defect.

### Solution

- `BuildRecords.groupRefs` — the group map as references of the same kind as
  the tag map (source `id`, position, the group's tag, the config tag when it
  is not the plain prefixed one). A subscription group seen by the build as a
  copy with `groupDefaults` applied is found by equality (type, id, tag).
- `resolveGroupMap` resolves them onto the live nodes after rehydration; for
  a subscription with `groupDefaults` onto `withGroupDefaultsApplied()`, as
  the build sees it. A reference that does not match or does not lead to an
  auto-select node is skipped.
- `restoreLastBuildRecords` restores it with the other maps, under the same
  checks (hash, slot, app version, Debug API lock) and the same race guard.
- File format 2 (`groups`). A format 1 file is dropped: it has no group map,
  and the next rebuild writes format 2. Reading it would also be safe, but
  dropping keeps one code path; any app update drops it anyway (the version
  check).
- Not restored on purpose: the snack bars (empty directions, dropped rules),
  template warnings, the mixin preview base, the Debug API answers.

### Verification

`build_records_store_test.dart` (14 tests, all green): round trip of the group
map on a real build — a folder manual group, a folder group whose tag
collides with the direction twin `vpn-1-auto` (gets a suffix), a subscription
with a fold and a body selector with `groupDefaults`; a format 1 file is
dropped; after the restore `rememberGroupMember` stores the pick in a folder
and a subscription the same way as after a build (`live` false and true;
before the restore it returns `false`); the race test also checks the group
map. Removing the group map restore makes two tests fail.

On the emulator (add to the scenario): a folder with a manual group of two
servers. Close with Back, open again (no rebuild in the log; the restore line
ends with `N groups`, N ≥ 1). With the VPN down open the group's node screen,
pick the other server — no «Could not select this server», the pick stays;
reopen the screen — the pick is there. With the VPN up pick on the main
screen, close with Back, open again, stop and start the VPN — the same member
is selected, and the group's editor shows it as the default.

## Emulator check of parts 1–2 (13.12.2026, build f3fe3ef9a)

Accepted: steps 1–6 and 8–12 — the marks and badges are the same after Back
and reopening with the VPN off and on, the log keeps «no rebuild» and shows
the restore line, a rebuild writes the new set and an empty build clears it,
a config locked in the Debug API gives no marks and no banners, the file sits
next to the config with format 2 and its `config_sha256` equals the SHA-256 of
`singbox_config.json` (the hash matched in every run), the manual group pick
is remembered with the VPN off and on, and the pool badges are unchanged.
Not done: step 7 (an update over another build — no build with another number
at hand) and step 13 (the «before» on 280fa26ef — that build was not made).

## Part 3 — the node screen of a manual group with the VPN off (13.12.2026)

### Problem

Found on the emulator. VPN on, G1 picked on the group's node screen (the core
and the settings hold G1), no rebuild yet; the VPN is stopped. The node screen
shows G2 as selected — the `default` of the config on disk. A tap on G2 does
nothing («already selected»), the settings stay at G1, and the next start goes
through G1: the person cannot pick the server they see.

### Diagnosis

- `outbound_view_screen.dart` `_manualSelected` (≈160–170): the screen's
  pick, else the core's live pick, else the config `default`. With the tunnel
  down there is no live pick, so it showed the config `default`. A pick made
  live is written to the settings at once (`rememberGroupMember(live: true)`,
  `groupDefaultsPending`), but the config on disk keeps the old `default`
  until a rebuild.
- `_selectMember` (≈276) compares the tap with `_manualSelected` and returns
  early when they are equal — the tap on G2 was dropped there.
- Other places: the main screen shows a group's member only from the core
  (tunnel up); the group editor reads the stored `manualDefault` (correct on
  the emulator). No other reader of a selector's config `default` in the
  screens.

### Solution

- `SubscriptionController.storedGroupMember(groupTag)`: the member stored in
  the settings for a source's own manual group — the folder group's
  `manualDefault` or the subscription's `groupDefaults` — as its final config
  tag (via the last build's tag map). `null` when the group is not a source's
  own (direction, fold), nothing is stored (a subscription without
  `groupDefaults`, a folder group without `manualDefault`) or the member is not
  found.
- `_manualSelected` takes it after the live pick and before the config
  `default`. With the tunnel up nothing changes (the live pick is first);
  groups without a stored choice and directions/urltest keep the config
  `default`. The early return in `_selectMember` now compares with the stored
  pick, so a tap on the config's `default` that differs from the settings is
  written.

### Verification

`selector_member_pick_test.dart` (7 tests): with the tunnel down after a live
pick of `b` while the config `default` is `a`, the screen shows `b`; a tap on
`a` writes `groupDefaults {G: a}` and shows `a`; no stored pick and a foreign
group give `null`. `build_records_store_test.dart`: after the restore
`storedGroupMember` gives the folder's `manualDefault` and the subscription's
`groupDefaults`, and the new pick right after `rememberGroupMember`. Without
the change in `_manualSelected` the widget test fails.

On the emulator: VPN on, pick G1 on the group's node screen; stop the VPN with
no rebuild — the screen shows G1; tap G2 — it is selected, the group editor
shows G2; start the VPN — traffic through G2. A group without a stored pick
(a subscription selector never touched) still shows the config `default`.

## Emulator check of part 3 (13.12.2026, build 4ad020ca6)

Accepted: steps 14, 16 and 17 — with the VPN stopped the node screen shows
the member picked live, not the config `default`; a group without a stored
pick keeps the config `default`. Step 15 failed: with the VPN off G2 was
picked (the settings, the editor and the config `default` at the start all
held G2), but after the start the core reported `GSel = G1` and traffic went
through G1. That is part 4.

## Part 4 — a pick made with the VPN off reaches the core (13.12.2026)

### Problem

With the VPN off a person picks G2 in a manual group. The settings and the
config `default` hold G2, the screens show G2, but after the start the core
runs the group on the old G1.

### Diagnosis

- The core: `sing-box-lx/protocol/group/selector.go:93-104` — on start a
  selector takes the member stored in `cache.db` (`LoadSelected`) and only
  without it the config `default` (`:107`). `cache.db` is written by
  `SelectOutbound` (`:150-153`), i.e. by a live pick only; the template keeps
  the cache on (`wizard_template.json` `experimental.cache_file.enabled`).
- It was so before part 1: a pick with the VPN off has existed since the
  manual group got its node screen (`4ae15377c`, 26.09) and always ended in
  the settings and the config `default` only. Part 1–3 only made the pick
  possible after a restart of the window and shown correctly.
- No mechanism hands a stored pick to the core after start. After a core
  session starts the app re-applies only the disabled endpoints
  (`home_controller.dart` `_reapplyDisabledEndpoints`) and the restart flag;
  the direction picked on the main screen is not re-applied (with the tunnel
  down `switchNode` returns at once, so there is no offline direction pick
  to lose). The «§107» marks in `home_screen.dart` are the single-flight
  rebuild and the settings staging, not a restore of picks.
  `loadSavedDirection` restores which direction the main screen shows, not
  the core's member; `_applyGroups` only reads the core.
- A direction has the same core rule for its «default» server filter
  (`direction_edit_screen.dart`, `Direction.defaultFilter` → the selector's
  `default`): after a live pick in that direction a new filter changes the
  config but not the core, which keeps the member from `cache.db`. The
  «Selected server» of a manual group in the group editor
  (`auto_group_form.dart`, saved by `updateAutoMemberAt`) writes
  `manualDefault` past the node screen's path and has the same problem.

### Solution

Four entries make a pair «group config tag → member config tag»:

| Entry | When | Member |
|---|---|---|
| Manual group node screen | pick with the VPN off (`rememberGroupMember(live: false)`) | final tag from the last build's map (`storedGroupMember`) |
| Group editor, «Selected server» of a folder group | changed, VPN on or off (`updateAutoMemberAt`) | the same; a new or renamed group is not in the map — no pair, the next build's `default` decides |
| Direction «default server» filter | changed, VPN on or off: editor from Routing, from the main screen's filter menu (`node_list.dart`), Debug API `PATCH` of a direction | known after the build (empty until then); a cleared filter removes the pair |
| Manual group node screen, tap on the member already marked | VPN off (the stored pick is confirmed; the screen does not change); VPN on — nothing, as before | as for a pick |
| Settings replaced as a whole | slot load, backup restore or import (UI, Debug API `/backup/import`) — the next build save | every manual group of that build with a pick in the settings (`storedGroupMember` not `null`): the build's `default` |

The file `pending_group_picks.json` next to the config:
`{"format": 1, "config_sha256": <SHA-256 of the config the members refer
to>, "workspace": <slot>, "picks": {group: member}}`, plus
`"settings_replaced": <SHA-256 of the config on disk when the settings were
replaced>` while a seed is due (`true` in files written before the hash was
added).

**The window writes** (`pending_group_picks.dart`). Every edit is queued in
the window and takes the fcntl lock `pending_group_picks.lock`. It reads the
file again and writes a temporary file, then renames it.
- A pick hashes the config on disk. A pair written for an older config loses
  its member (it waits for the build).
- The member is written only when the disk holds the text of the last build
  (the build records `last_build_records.json` carry the same hash) and the
  config is not locked in the Debug API. Otherwise the tags of the build map
  may not belong to that config, and the pair is written without a member.
  The pick is already in the settings, so the next build gives the member;
  nothing is lost.
- Before every save of a built config (window and windowless update pass)
  every pair is recomputed from the `default` of the text about to be
  saved, under its hash. This waits for the queued edits and is awaited
  before the native save. A start or reload of the new config thus sees the
  new hash, and an edit sent without waiting just before the build (the
  main screen's filter menu) is already in the file.
  - A missing selector, no `default`, the direction's own `-auto` twin or
    `block` (the filter caught nothing, an empty direction) drop the pair.
  - The save of any other text (import, editor, Debug API) deletes the file.
- A slot load and a restore or import of a backup
  (`WorkspaceController.load`, `remountAfterExternalWrite`; every backup
  import, the Debug API's included, goes through `runExternalWrite`) drop
  the pairs: they belonged to the replaced settings. They also set the mark
  `settings_replaced`: the core keeps its member in `cache.db`, outside the
  slot and the backup, and would not see the picks stored in the new
  settings, while the manual group's screen shows them. The next build
  save (window or windowless pass; the build stages its manual groups with
  a stored pick, `stageBuild`, counted only when the mark is there) puts a
  pair for each such group, resolves it from `default` like any pair and
  removes the mark. Directions are not seeded: a live pick on the main
  screen is not written to the settings, and a seed would overwrite it on
  every slot switch. Groups without a stored pick and auto groups are not
  touched. A save of a non-build text keeps the mark for the next build.
  The mark lives in the file, so it survives the process dying before the
  build; the file is not deleted while the mark is set, by the window or
  the service. A build save in another slot clears the pairs.
- **The mark also makes the config dirty.** The «config is stale» flag a
  slot load or a restore raises (`markConfigDirty`) lives only in memory,
  and the start check compares file times at one-second resolution
  (`ConfigDirtyCheck.isDirty`). A slot load aligns the config's time to the
  settings and then touches the settings in the same second
  (`workspace_store.dart` `_touchSettings`), so after the process died the
  start found the config clean and the core came up on the previous slot's
  config (emulator, build f111a05f2; the gap predates this task: the start
  check never knew about a slot load). Now `isDirty` is also true while
  the mark is set and the config on disk is still the one the mark was
  written over (its hash; a mark without one counts as dirty). Any later
  config write — a build save removes the mark, an imported text changes
  the hash — ends it. A start without the mark reads only whether the file
  exists.
- **A start without the window does not run that config** (owner's
  decision, 14.12). The tile, the start after boot and the automation
  `START_VPN` go to the service, which never builds. Like a config from
  another app version, `BoxService.startSingbox` checks
  `PendingGroupPicks.configPredatesSettings` (Kotlin, the same rule as the
  window's: the mark is `true`, empty, or the hash of the config file; read
  under the lock; no file — one existence check) and, if so, writes
  `start_after_rebuild` and stops with the notification «Settings were
  replaced. Open the app once — the VPN starts then». The window opening
  next finds the config dirty, rebuilds it (the save removes the mark) and
  starts the VPN, as for a version mismatch.
  - From the window: Start rebuilds a dirty config before the check. When
    no rebuild happened, the window's own check (`_settingsReplacedGate`,
    before the version check) decides: a config locked in the Debug API
    starts, and the mark's value becomes `locked-config`, which matches no
    config (the service lets it through, the seed waits for a build after
    the lock is lifted) — no endless refusal. Lifting the lock
    (`setConfigLockedForDebug(false)`) turns `locked-config` back into an
    empty value: the config of the replaced settings is stale again until a
    build, and a start without the window refuses it. No mark — nothing is
    written. A failed build (its error is already shown) does not start;
    the window shows «Failed to start VPN».
  - The service drops `start_after_rebuild` after every successful start:
    otherwise a mark left by a refused start without the window would start
    the VPN on the next window opening after a manual stop. The window takes
    the mark when it opens, before its own start, so a deferred start is not
    lost (the version mismatch path works the same way).
  - A reload of a running core does not go through the start path (the
    config there was just saved by a build, which removed the mark); a
    reload without a command server and a sticky restart of the service do,
    and are refused only while the config on disk really predates the
    settings.
  - Debug API headless start (`startVpnHeadless`) skips the window's check,
    as for the version mismatch: with the mark set it is refused by the
    service.
  The mark is set before the slot is copied (`WorkspaceController.load`)
  and before a backup is written (`runExternalWrite`, again in the remount
  after it): a process killed between the two does not leave the new
  settings without it. A switch that then does not happen costs one
  rebuild. The hash is computed in place (only at the mark and at a start
  with the mark); time and size would not do, `touchConfig` changes the
  time without changing the text.
- A tap on the member already marked on a manual group's screen with the
  VPN off writes the pair as a pick does; the stored value is unchanged (a
  folder group is not rewritten). With the VPN on nothing changes.

**The service applies** (`PendingGroupPicks.kt` in `:bg`).
- `BoxService` calls it after `Started` and after a successful reload. It
  retries every 250 ms, up to 20 times, while the core does not list its
  groups.
- It reads the pairs under the lock. All members empty — nothing more. The
  hash must match `singbox_config.json`, otherwise nothing is touched.
- The core is called without the lock: a unary call has no deadline, and a
  hung core would hold a window's config save.
- Per pair it reads the full group (`getGroup`: the list carries at most 10
  members) and decides:
  - member empty, or the group could not be read — keep;
  - the core already on the member — drop, no call;
  - group gone, not a selector, member not in it — drop, no call;
  - otherwise `selectOutbound`: accepted — drop; refused — keep for the next
    start.
- Then, under the lock again, it reads the file once more and removes only
  the pairs whose value has not changed since the first read. A pick the
  window wrote during the calls survives.
- When the core took a pick and the window is attached, the screen client
  pushes a fresh groups snapshot into the window's stream
  (`BoxCommandClient.pushGroupsSnapshot`). The core sends no groups frame on
  `selectOutbound`. Without a window there is nothing to refresh; an opened
  window pulls the groups itself.

**The window is the fallback.**
- On the capture of a new core session's snapshot (start, reload, attach to
  a running tunnel), `HomeController` calls the same Kotlin function through
  `ccApplyPendingGroupPicks`. It does so only if the file exists (after the
  queued edits), no pass of the window is running and the core runs the
  config on disk (the running config compared with the saved one, the same
  check as the «restart needed» banner). A build saved without a restart
  leaves the core on the older config: the pairs belong to the config on
  disk and wait for the restart; the window neither selects nor drops them.
- If the check passes but the core's groups still differ (the comparison
  could not tell), a missing group, a missing member or a non-selector keep
  the pair here; only the service's pass right after a start or reload
  drops them.
- When the core took a pick, the window pulls a fresh groups snapshot.
- Both passes run in `:bg` under one monitor, so there is no double pick.
  A pair is removed after the pick only if neither its member nor the
  file's `config_sha256` changed meanwhile.
  The decision has one implementation (Kotlin).

**Removal by a pick in the running core.** The pair is dropped even when
remembering the pick failed (no group map yet):
- a node screen or main screen pick (`selectInGroup` and `switchNode`, both
  through `rememberGroupMember(live: true)`);
- the assistant's «pick an exit» (`AssistantCore.selectExit` → `forget`).

**With the VPN on.** A filter or editor change makes a pair too. The
rebuild and reload that usually follow apply it, and the service drops it.
A live pick after the change drops it. A change to the same value makes no
pair.

**Why pairs and not a plain compare of settings and core on every start.**
The assistant picks in any live selector, a source's manual group too, and
does not write the settings: a plain compare would undo that pick. The
service does not know the settings either.

**Two processes.**
- Window and service lock the file with the same fcntl lock. Inside `:bg` a
  monitor guards the file, because fcntl does not separate threads of one
  process.
- The windowless update pass is a second Dart engine in the same `:ui`
  process as the window, and fcntl does not separate them either. It
  touches the file only on a config save, so a lost edit needs two writes
  within the same few milliseconds.

**Hash.** Dart hashes the text it saves, the service hashes the file. The
window writes the file as is (`ConfigFile.write` strips only `clash_api`,
which the builder does not emit). Parts 1–2 on the emulator confirmed that
`config_sha256` equals the SHA-256 of `singbox_config.json`.

**Between the start of the core and its first answer to the groups list,**
traffic still goes through the old member: one retry step at most, as a
rule.

### Start without the window

The tile (`LxBoxTileService.kt:112`), autostart (`BootReceiver.kt:371`) and
the automation intents (`LxBoxIntentReceiver.kt:93`, `:142`) start
`BoxVpnService` directly. The service applies the pairs itself after the
core starts, with or without the window. Only pairs whose member is known
are applied; an edit not yet built waits for a build, as any settings
change does.

### Verification

Dart, `pending_group_picks_test.dart` (19 tests):
- The file:
  - the pair carries the hash of the config on disk;
  - a changed config empties the old members;
  - a disk config that is not the last build's text, or a config locked in
    the Debug API, gives a pair without a member;
  - removing the last pair deletes the file;
  - the direction filter: unchanged — nothing, set — waits, cleared — gone;
  - service fields and foreign keys are read.
- Saving a config:
  - a build save resolves members from `default`; the `-auto` twin,
    `block`, a missing group and a missing `default` drop the pair;
  - a foreign save deletes the file; another slot clears the pairs; no
    file — a save does not create one;
  - an edit sent without waiting just before the build is resolved by that
    build's save (the file is read from disk, past the queue);
  - VPN on: edit, then build — the pair is under the new config;
  - settings replaced: pairs dropped, the mark kept by a foreign save and
    when the last pair goes;
  - `pickedDefault`.
- The subscription controller:
  - an offline pick on the node screen gives the final member tag; a foreign
    group gives nothing;
  - a live pick drops the pair without a group map, a direction's too;
  - the folder group editor: unchanged — no pair, changed — pair, and a
    live pick afterwards drops it; an offline pick of the marked member
    gives a pair without rewriting the folder.

Dart, `pending_group_picks_seed_test.dart` (4 tests, a real build: a
folder manual group with a stored pick, a subscription group without one,
a direction with a default server filter):
- a slot load drops the old pairs and sets the mark; the build save gives a
  pair only for the folder group, member from `default`; the mark goes and
  the next build seeds nothing;
- a backup restore (`runExternalWrite`) — the same;
- the mark survives a process restart (statics reset) before the build;
- no mark — a build seeds nothing.

Dart, `selector_member_pick_test.dart`: a tap on the marked member with
the VPN off writes a pair, with the VPN on it does not; the screen stays
as it was.
- Breaking the queue wait in `exists`, the «last build only» member rule,
  the forget in `rememberGroupMember` or the editor hook makes the matching
  tests fail.

Dart, `pending_group_pick_on_start_test.dart` (9 tests, real
`HomeController`, channel mocked):
- «Started» with the file → one `ccApplyPendingGroupPicks`, then the groups
  snapshot shows G2;
- service already applied (0) and core not answering (-1) — one call, no
  error;
- the core still on the older config (a build saved without a restart) —
  no call;
- no file — no call; a reload — a second pass; a pass held in the service
  is not overlapped by the reload's pass;
- `saveParsedConfig` of a built text: when `saveConfig` reaches the native
  side, the file already has the new hash and member; a foreign text — the
  file is already gone.
- Without the call in the capture, the overlap flag or the call in
  `saveParsedConfig`, the tests fail.

Dart, `pending_group_pick_on_start_test.dart`, the window's Start after the
settings were replaced: the mark over the config on disk — no `startVPN`;
locked config — starts, the mark no longer matches but stays; the lock
lifted — the config is stale again; lifting the lock without a mark writes
no file; the config rewritten since — starts; no mark — starts. A refused
Start shows «Failed to start VPN».

Kotlin, `PendingGroupPicksTest.kt`: `configPredatesSettings` — no file, no
mark, the mark over the same config — refuse; config rewritten — not;
`true` and an empty string — refuse; `false` — not.

Dart, `pending_group_picks_seed_test.dart`, process death: a slot load or a
backup restore, then the process dies (in-memory flag lost, statics reset,
file times aligned) — a new controller's start finds the config dirty, the
build seeds the pair, and the written config is clean again; without the
mark the same start is clean.

Kotlin, `PendingGroupPicksTest.kt` (16 tests, JVM):
- the decision table, the service's pass and the window's pass;
- the pick goes once; a second pass makes no call (the service applied, the
  window does not apply again);
- already on the member, member or group gone, not a selector — no call,
  dropped;
- a refused select keeps the pair;
- the core not answering — `NOT_READY`, file untouched;
- pairs for another config are not applied;
- an empty member waits while others apply, and the window's fields
  survive;
- the window's pass on an old core keeps pairs whose group or member is
  missing;
- a pair whose member or `config_sha256` changed during the core call is not
  removed;
- the file lock is free during the core call;
- the assistant drops its group;
- no file — nothing asked.
- the `settings_replaced` mark with no pairs — nothing asked, the file
  unchanged; with a pair — after it is applied or forgotten the file stays
  with the mark.

The Kotlin code has not been compiled locally. The first compile and these
tests run in CI (`:app:testDebugUnitTest`). The hooks in `BoxService`
(start, reload, retries, push to the window) have no unit test; the emulator
checks them.

On the emulator:
1. **Tile with the window closed.** VPN on, pick G1; VPN off, pick G2; close
   the window; start from the tile. Logcat has `pending group pick
   applied: <group> → G2`, the core is on G2, traffic goes through G2.
   Restart — no such line. The line always goes to logcat (tags
   `BoxService`, `BgCcMethods`); the app log gets it only while the window
   listens to the log stream. A pair whose member the core already holds is
   dropped with `pending group pick already in effect: <group> → <member>`.
2. **Direction default server, VPN off.** Change the filter to another
   server; start from the window (it rebuilds) — the core is on the matched
   server. Clear the filter — no pair, the core stays on its member.
3. **Direction default server, VPN on.** Change the filter. The rebuild and
   reload (or a restart, if asked for) put the core on the matched server,
   and the file is gone. Pick another server on the main screen right after
   the change, before the reload — the core stays on that pick.
4. **Group editor, VPN off and on.** VPN off: change «Selected server»,
   Save, start — the core is on it. VPN on: change it, Save, reload — the
   core is on it.
5. **Quick Stop.** VPN off, pick G2; Start and Stop at once. Either the log
   has the «applied» line (the core on G2 at the next start, the file gone),
   or it has none and `pending_group_picks.json` still holds `GSel → G2`;
   then the next start gives the line and G2. Never: no line, no file and
   the core on G1.
6. **Assistant.** VPN off, pick G2; start from the tile with the window
   closed; the assistant picks G3; open the window — the core stays on G3.
7. **Imported or locked config.** Import a config (or lock it in the Debug
   API settings) and, with the VPN off, pick G2 on the group's screen. The
   file holds `GSel → ""` and a tile start does not touch the core. A start
   from the window rebuilds (the settings changed): the core is on G2. With
   the config locked, the build does not replace it; the pair waits and the
   core keeps its member.
8. **Window with VPN on.** VPN off, pick G2; start from the tile with the
   window open in the background. The main screen shows G2 without a pull
   to refresh.
9. **Slot switch.** VPN on, pick G1 (in `cache.db`); VPN off, pick G2 in
   slot Beta; load Alpha, then Beta. The group screen shows G2; start from
   the window — logcat has `pending group pick applied: <group> → G2`, the
   core is on G2. A direction whose default server was changed live on the
   main screen keeps the core's member.
10. **Backup restore.** The same with a restore of a backup holding G2
   (UI or Debug API `/backup/import`) instead of the slot switch.
11. **Process killed before the build.** Load Beta, kill the app before it
   rebuilds; `pending_group_picks.json` holds `"settings_replaced"`; open
   the window and press Start — the config is rebuilt (the new slot's
   groups are in the running config), logcat has `pending group pick
   applied: <group> → G2`, the file is gone. A plain restart without a slot
   switch rebuilds nothing.
13. **Tile after a slot switch.** Load Beta, kill the app before it rebuilds;
   start from the tile (or `START_VPN`, or reboot with autostart): the VPN
   does not come up, the notification reads «Settings were replaced. Open
   the app once — the VPN starts then», `start_after_rebuild` exists. Open
   the app: it rebuilds and starts the VPN on Beta's config, the core on G2,
   the file is gone. With the config locked in the Debug API, Start from
   the window starts the pinned config.
14. **Stale start mark.** With the window open, start from the tile after a
   slot switch and a process death (refused, `start_after_rebuild` written);
   then Start and Stop by hand from the window. `start_after_rebuild` is
   gone after the Start; reopening the app does not bring the VPN up.
12. **Tap on the marked member.** VPN on, pick G1; VPN off; restore a backup
   or clear the file by other means so the screen shows G2 and the core
   holds G1; tap G2 — the file holds the pair; start — the core is on G2.
   With the VPN on the same tap changes nothing.

## Emulator check of part 4 (13.12.2026, build 994ac3128)

Steps 18–32 of the scenario passed: a pick made with the VPN off is in the
core after a start from the window, from the tile with the window closed
and with the window in the background; the file is gone after it. Not done:
the automation start (the adb intent did not bring the VPN up) and the
assistant (not on the bench).

Found: the `pending group pick applied` line was nowhere — the service wrote
it only to the window's log stream, which drops lines while the window does
not listen. Fixed: the line goes to logcat as well, and a pair dropped
because the core is already on the member gets its own line.

## Unresolved / follow-up

- Resolved: after a slot switch or a backup restore the manual group
  screen showed the pick stored in the settings while the core started on
  the member kept in `cache.db`, and a tap on the marked member did
  nothing. The next build now seeds pairs for manual groups with a stored
  pick, and the tap writes a pair (see Part 4, Solution).


- A pair without a member waits for a build; with the config locked in the
  Debug API no build replaces the config, so such a pair stays until the
  lock is lifted (harmless: the service skips empty members).
