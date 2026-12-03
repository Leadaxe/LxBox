[English](group-backup.md) · [Русский](group-backup.ru.md)

# Group in the backup — root `kind: auto` in LX Backup

A group travels in the backup as a record at the root of `sources[]` and the
launcher reads it with the same members; a launcher backup reads the same
way here.

| Field | Value |
|------|----------|
| Feature | [033-LINK_GROUPS](../FEATURE.md) |
| Promises | P10 P11 |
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
- A `folder` / `subscription` member carries `filter` (regex body) and
  `invert` as is; `invert` is written only with a non-empty `filter`; on
  `node` and `direction` the keys are not written. A filter invalid for this
  client's regex engine is imported unchanged: the build drops the member
  with "invalid filter", the row shows ⚠.
- An older client without the keys reads such a member as the whole
  container (unknown key note): wider, not broken.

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
| 1 | [782](../../../tasks/782-link-groups.md) | In progress | W5: `filter` / `invert` of a container member in the record, contract corpus `backup/v10_group_filter` |
