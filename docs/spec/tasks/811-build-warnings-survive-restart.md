# 811 — Build warnings survive a restart of the window

| Field | Value |
|-------|-------|
| Status | Implemented, unit tests green; not checked on the emulator |
| Start date | 2026-12-13 |
| End date | — |
| Commits | — |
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

- Not restored (empty after a cold start, as before): `lastEmittedGroupMap`
  (pool badges, manual group member choice), core reject state, template
  warnings, empty-direction and dropped-rule snack bars, the base of the mixin
  preview, the Debug API views of the last build.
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

## Unresolved / follow-up

—
