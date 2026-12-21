[English](full-backup-restore.md) · [Русский](full-backup-restore.ru.md)

# Full backup restore — merging or replacing settings from a backup file

LxBox restores settings from a full backup file after a preview, either merging
them with the current ones or replacing them.

| Field | Value |
|-------|-------|
| Feature | [017-BACKUP_AND_STORAGE](../FEATURE.md) |
| Promises | P4–P9 |
| State | ✅ written from code, 2026-09-28 |

## What it does

Brings settings back from a full backup file: shows what is in the file,
lets the user deselect categories and pick a mode — add to the current
settings or replace them. From the empty home screen ("Restore from
backup") — the same in one step, without a preview.

## Parameters

| Setting | Values | Default |
|---------|--------|---------|
| Categories | only those present in the file, with counters: "N server lists (S subs, C custom)", "Routing — N rules, final: …", "N app settings", "N VPN system toggles", "Debug API config (sensitive — token included)" | all present |
| Mode | "Merge with existing (recommended)" — "Adds what you don't have, keeps everything you do."; "Replace all (destructive)" | Merge |

## Inputs / Outputs

**Inputs:** a JSON file; categories and mode; Debug API `POST /backup/import
[?merge=true][&rebuild=true]` (replace by default).

**Outputs:** applied settings; the line "Imported: N server lists, routing
(N rules), N app settings, debug config, N VPN settings", with the suffixes
"(N errors)" and "· N settings not applied"; the "Restart now" button. From
the home screen — "… · fetching subscriptions…".

## Rules and invariants

- **Validation before writing.** Not JSON — "Not a valid JSON file…"; the
  root is not an object; no `app: lxbox` / `kind: backup` — "Not a LxBox
  backup file…"; no `storage` block — "Unsupported backup format. Re-export
  from a recent app version.". All — an "Invalid backup" dialog, nothing
  written.
- **Old form.** A block without the form marker migrates on parsing — before
  the preview and the filter; the migration result and losses go to the log.
- **Replace** is confirmed separately: "Replace all data?" — "This will
  overwrite your current data in the selected categories. This cannot be
  undone." A selected category is replaced wholesale by the file's content
  (a key of the category absent in the file is removed); an unselected
  category keeps the receiver's values (P7, §599).
- **What survives replace** if the file is silent about it: enabling, port
  and token of the Debug API (§413); "already asked" flags of startup
  prompts (battery, tile, update check, notifications). A Debug API key
  from the file wins; the four startup prompt flags are never accepted from
  the file in either mode and are not counted as unknown keys (§600). With the
  category deselected, VPN toggles stay at the device values.
- **Merge (§633):** adds what the receiver does not have, keeps everything
  it has. Sources — by `id`, chains — by tag; rules — a preset by `ref`, the
  others by `id` or by content, new ones go after the receiver's own rules; a
  preset the receiver has keeps its state (on or off) and parameters, a new
  one comes as in the file; Directions — by tag (`vpn-1` stays the receiver's); DNS
  servers — by tag, DNS rules — like rules; Tunnel apps — the package lists
  are joined, the mode is the receiver's unless it is Off; scalars, vars and
  VPN toggles — the receiver's value, a key the receiver lacks comes from the
  file. A file record whose tag is taken by a chain or a Direction of the
  receiver is skipped. The preview shows "new: N, already here: M" under each
  category; the summary — "Merged: N added, M already here".
- **Merge onto unchanged routing:** when the receiver's routing equals a new
  install of this version (Directions, rules and presets ignoring their `id`,
  DNS servers absent or as seeded, Tunnel apps, default outbound, VPN mode,
  mixins), the Routing keys of the file replace the receiver's whole, as in
  Replace all; a file Direction whose tag is a receiver's chain is still
  skipped. The preview shows "Not changed on this phone: taken from the file"
  under Routing; the summary counts the Routing records as added. Any
  difference (a user edit, a set from an older version) means the ordinary
  merge. The Debug API merge does the same and lists the keys in
  `applied.merge.taken_from_file`.
- **Default-deny allowlist** in both modes: top level — a closed list of
  keys, vars — app flags ∪ template vars of this build. Dropped items go to
  the log and the counter. Keys the app itself retired and that change nothing
  (a closed list, `retiredVarKeys`) stay in `dropped_keys` but are not counted
  in the summary: nothing was lost with them.
- A value outside the closed list of its setting (a backup of another version)
  is not applied: the current value stays, or the default if there is none, and
  the setting is counted with the dropped keys. It covers template variables,
  variables of preset rules and of template DNS servers, the node sort mode and
  the VPN mode. `null`, an object or a list instead of a value is treated the
  same way, also in settings without a list; an empty string in a rule or a DNS
  server record means "not set". The stack names `gvisor` and `mixed`
  are read as `go`.
- After writing — Directions seeding: an archive without them gets the
  template ones and `vpn-1`; running it again changes nothing.
- VPN toggles are applied one by one; a broken key is an error in the
  counter, the others are applied. The UI language from the backup is
  applied immediately.
- A failure of one part (sources, chains, document, Directions) — a line in
  the errors, the rest is applied.
- From the home screen: replace of all the file's categories without a
  preview, then re-reading the sources and a forced subscription update.
- Debug API: the body is `{storage, vpn_settings}` by the contract, not the
  file envelope, so there are no `app`/`kind` markers to check (they belong
  to the UI file envelope only); merge — the same
  merge as the UI (sources appended by `id`, chains by tag), the counters in
  `applied.merge`; the response carries `migrated`, the migration report and
  `dropped_keys`.

## Boundaries

- An LX Backup file is not read by this input — [transfer to desktop](desktop-transfer.md).
- Subscription nodes are not stored in the backup — they arrive with a
  subscription update. A file subscription comes back without nodes: its
  file is chosen again via "Edit source" (owner decision 2026-11-15,
  [#219](https://github.com/Leadaxe/LxBox/issues/219)).
- Importing directly into a set slot is not supported — [018-WORKSPACES](../../018-WORKSPACES/FEATURE.md).
- File picking depends on OS capabilities (on TV — a hint).

## Revisions

| # | Revision | Status | Summary |
|---|----------|--------|---------|
| 1 | [026](../../../tasks/026-backup-export-import.md) | Done | Import via the Debug API, merge/replace |
| 2 | [040F](../../../tasks/040F-backup-restore-ui/spec.md) | Implemented | Preview with categories and mode, replace confirmation |
| 3 | [063](../../../tasks/063-backup-format-snapshot-rewrite.md) | Done | Old format without a settings block is rejected |
| 4 | [159](../../../tasks/159-backup-allowlist-strict-filter.md) | Done | Strict default-deny allowlist at the input, counter of dropped items |
| 5 | [219](../../../tasks/219-deep-audit-2026-07.md) | Done (audit) | MASQUE account and profiler window survive restore |
| 6 | [393F](../../../tasks/393F-directions/spec.md) | Released v2.21.0 | Order restore → Directions seeding |
| 7 | [413](../../../tasks/413-backup-replace-keeps-debug-api.md) | Done | Replace does not kill the device Debug API |
| 8 | [439F](../../../tasks/439F-storage-contract-1-0/spec.md) | Released v2.24.0 | An old-form block migrates before the preview and the filter |
| 9 | [447](../../../tasks/447-v2-24-0-avd-findings.md) | Fixed | Replace does not reset startup prompt flags |
| 10 | [524](../../../tasks/524-unified-source-entries.md) | Released v2.25.3 | Old archives with chains are read with the Server lists checkbox |
| 11 | [600](../../../tasks/600-backup-startup-prompt-flags-not-unknown.md) | Done | Startup prompt flags in a backup are not "unknown keys" |
| 12 | [599](../../../tasks/599-backup-replace-per-category.md) | Done | Replace replaces only the selected categories |
| 13 | [607](../../../tasks/607-l10n-backup-shell-bugs-from-591.md) | Done | Config pin in Debug API config; replace keeps the VPN toggles mirror; one localized summary with the error count for both restore paths, home restore applies the language |
| 14 | [633](../../../tasks/633-backup-merge-is-merge.md) | Done | Merge merges every category: rules, Directions, DNS, Tunnel apps, chains by identity, scalars keep the receiver's value |
