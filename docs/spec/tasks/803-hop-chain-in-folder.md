# 803 — Hop chain in a folder: Move to folder… and back

| Field | Value |
|---|---|
| Status | Done (develop, emulator 2026-12-11: 12 steps + retest of the folder label, the delete dialog line and own-backup restore) |
| Date | 2026-12-11 |
| Related tasks | 234 (folders), 393 (hop chains), 439 (sources list and node links) |
| Owner decision | 2026-12-11, "да" to "a chain gets Move to folder and back, as in the launcher" |

## Problem

On the Servers screen a hop chain lives only at the root of the list. A
folder holds servers and auto groups, not chains, so a long press on a chain
offers no way to put it into a folder. The launcher can: a folder's node list
holds chains as well, and a chain moves between folders like any node.

A second, existing defect sits on the same gap. A launcher backup with a
chain inside a folder comes into L×Box without that chain: the Transfer
screen drops it with a "kind not supported" line, and a full L×Box backup
of such a file drops it without a word.

## Solution

Same model as the launcher.

### What the user sees

| Where | Before | After |
|---|---|---|
| Long press on a chain at the root of Servers | Delete | **Move to folder…**, Delete |
| Folder screen, Servers tab | servers only | servers, then the folder's chains (same row as on Servers, without the drag strip) |
| Long press on a chain in a folder | — | **Move to folder…**, **Move out of folder**, Delete |
| Tap / switch on a chain row in a folder | — | open the chain editor / turn the chain on or off, as on Servers |
| Delete a folder that has chains | — | its chains go to the root of Servers |
| Launcher backup with a chain in a folder | chain lost | chain restored in its folder |

**Move to folder…** opens the same folder picker as for a standalone server,
**New folder…** included. Chains are not dragged inside a folder: their
place is after the folder's servers.

### Rules

1. The chain's name does not change when it moves: the folder prefix is not
   added, the folder's shared detour does not apply (the launcher does the
   same — a folder detour skips chains). Rules, groups and other chains that
   use the chain keep working without rewriting.
2. A chain in a turned-off folder is not built into the config, like the
   folder's servers. Its own switch keeps its value.
3. A chain can start from another chain only if that chain is placed above
   it. A move that would break this is refused, nothing is written, and the
   bottom line says why:
   `Not moved: hop chain "%s" starts from hop chain "%s", which has to stay above it in the list.`
4. Editing or renaming a chain never changes its folder; only a move does.

### Storage and backup

- In `lxbox_settings.json` and in the Transfer backup a chain in a folder is
  a node of the folder's `nodes[]` (kind `chain`), the form the contract
  already describes and the launcher writes. No new field, no contract bump.
- In memory chains stay one list in source order; the folder is a field of
  the chain. The single reader of `sources[]` lifts folder chains right after
  their folder; the single writer puts them back into the folder's `nodes[]`
  after its servers. A chain whose folder is gone is written at the root.
- Links: L×Box keeps a link to a chain as its name. The launcher addresses a
  folder chain only as `{folder_id, tag}` (a root `{tag}` finds only root
  nodes there), so the Transfer export writes links to folder chains as
  pairs; the import maps the folder id, and the build resolves both forms.
- The Transfer import writes chains after the sources, so a chain of a folder
  created by that import lands in the folder, not at the root.
- Old backups have no chains in folders and open unchanged. L×Box 2.26.4 and
  older reading a new backup lose chains that sit in folders; by the owner's
  rule of 2026-12-09 only the newest version must read every older backup.

### Not in this task

- A folder picked whole in a rule or group ("all its servers") does not
  include its chains.
- The Debug API shows the folder of a chain (`folder_id` in `/chains`) but
  has no move command.

## Contract

`corpus/backup/v10_sources_union.expected.lxbox.json`: L×Box no longer
drops the folder chain, so the warning `backup_source_kind_unsupported` goes
away and folder Europe gains `de-via-nl`. Changed in the vendored copy; the
same edit is requested from the contract repository.

## Verification

- Unit: `test/services/chain_in_folder_storage_test.dart` (file form, move
  both ways, refused move, folder delete, launcher file, export → import),
  `test/builder/chain_in_folder_emit_test.dart` (no prefix, turned-off
  folder, `{folder_id, tag}` link), backup corpus and Transfer decoder tests.
- Emulator: move a chain into a folder and back from both screens, turn the
  folder off and on, delete the folder, export and import a backup.
