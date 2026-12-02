[English](group-backup.md) · [Русский](group-backup.ru.md)

# Group in the backup — root `kind: auto` in LX Backup

A group travels in the backup as a record at the root of `sources[]` and the
launcher reads it with the same members; a launcher backup reads the same
way here.

| Field | Value |
|------|----------|
| Feature | [033-LINK_GROUPS](../FEATURE.md) |
| Promises | P10 |
| State | ✍ draft, 2026-12-01; not implemented |

## What it does

- Export: `{kind: "auto", tag, enabled, group{group_type: "urltest",
  members[], strategy}}` at the group's place in the source list; every
  member carries `type`.
- Import: a root `kind: auto` is no longer rejected with
  `backup_source_kind_unsupported`. Merge by tag with the same rule and code
  as a chain: a taken tag — the record is skipped with `backup_chain_exists`.
- On merge the `folder_id` of whole-container links and of links to
  container nodes is rewritten together with the other links of the backup
  (corpus case `v10_root_group.pre`).
- The auto node in a folder writes `type: node` on an explicit list.

## Reading a link

| In the document | Reads as |
|---|---|
| `type` present | as written, strictly |
| no `type`, the tag is a Direction name or its `-auto` | `direction` |
| no `type`, `direct-out` | built-in target (`node`) |
| no `type`, otherwise | `node` |

`detour`, chain hops and a selector's `default` have no `type`: it is dropped
on reading and not written.

## Invariants

- `lx_backup` stays 4, reading is tolerant.
- An export → import round trip keeps members and order byte for byte.

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| — | — | — | the implementation task is opened after the spec is approved |
