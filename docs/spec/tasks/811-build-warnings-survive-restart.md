# 811 — Build warnings survive a restart of the window

| Field | Value |
|-------|-------|
| Status | Parts 1–2 accepted on the emulator (13.12, f3fe3ef9a); part 3 implemented, unit tests green, not checked on the emulator |
| Start date | 2026-12-13 |
| End date | — |
| Commits | `280fa26ef` warnings, tag map; `f3fe3ef9a` group map; part 3 — not committed yet |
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

## Unresolved / follow-up

—
