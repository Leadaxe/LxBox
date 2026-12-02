# 788 — Masquerade on the node screen saved an unsaved Tag and overwrote the Source edit

| Field | Value |
|-------|-------|
| Status | Done |
| Start date | 2026-12-02 |
| End date | 2026-12-02 |
| Commits | see `git log --grep "(788)"` |
| Related specs | [008-NODE_EDITOR](../features/008-NODE_EDITOR/FEATURE.md), [node-settings](../features/008-NODE_EDITOR/FUNCTIONS/node-settings.md); tasks 626 (unsaved edits on leaving), 623 |

Found while checking GitHub issue #229 (how settings on the node screen are
saved). The save model of the screen itself is not changed here: it waits for
the owner's decision.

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

- The Tailscale Network tab writes the record the same way; it does not
  touch the Source text. Left as is until the screen's save model is decided.

## Verification

- `app/test/screens/node_settings_unsaved_changes_test.dart`: with an
  unsaved Tag edit the Masquerade row does not open and storage keeps the
  old tag (fails on the old line).
- Emulator (qa-emulator): edit Tag, tap Masquerade → the note, nothing saved;
  Save, then Masquerade works.

## Unresolved / follow-up

The save model of the node screen (issue #229) — owner's decision pending.
