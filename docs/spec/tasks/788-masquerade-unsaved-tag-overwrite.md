# 788 — Masquerade on the node screen saved an unsaved Tag and overwrote the Source edit

| Field | Value |
|-------|-------|
| Status | Done |
| Start date | 2026-12-02 |
| End date | 2026-12-02 |
| Commits | see `git log --grep "(788)"` |
| Related specs | [008-NODE_EDITOR](../features/008-NODE_EDITOR/FEATURE.md), [node-settings](../features/008-NODE_EDITOR/FUNCTIONS/node-settings.md); tasks 626 (unsaved edits on leaving), 623 |

Found while checking GitHub issue #229 (how settings on the node screen are
saved). The save model of the screen is not changed: the mix is intended by
the decisions of tasks 623, 636 and 626 — blocks that change how the node
connects (Detour, Masquerade, TLS, incoming connections, Skip presets, the
Tailscale Network tab) apply at once, text fields (Tag, Source) wait for
Save; the owner confirmed it on 02.12.2026 and asked to fix only the data
loss. The launcher keeps its own model (everything waits for Save of the
window); the difference stays.

## Problem

On the node screen, picking a Masquerade value writes the source at once
through `_saveSource`. That write took the current Tag field as well: a Tag
edited but not saved with Save went into storage together with the
Masquerade choice, and a Source text edited but not saved was replaced by
the stored source with Masquerade applied. The Masquerade rows were blocked
only when the Source text differed (`sourceDirty: _sourceCtrl.text != raw`),
not when the Tag did.

## Solution

`app/lib/screens/node_settings_screen.dart`: the Masquerade section is
blocked by the screen's `_dirty` (any unsaved Tag or Source edit, the same
flag that asks on leaving, task 626), not only by a Source edit. While an
edit is unsaved the rows do not open and show the existing note
"Source has unsaved changes.".

## Risks and edge cases

- The Tailscale Network tab writes the record at once; it does not touch
  the Source text.

## Verification

- `app/test/screens/node_settings_unsaved_changes_test.dart`: with an
  unsaved Tag edit the Masquerade row does not open and storage keeps the
  old tag (fails on the old line).
- Emulator (qa-emulator): edit Tag, tap Masquerade → the note, nothing saved;
  Save, then Masquerade works.

## Unresolved / follow-up

Issue #229 stays open by the owner's decision: whether one model for the whole screen is worth it is to be decided later. After the release it gets the answer why the screen works this way.
