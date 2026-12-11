# 806 — Duplicate a folder with its servers

| Field | Value |
|---|---|
| Status | In progress |
| Date | 2026-12-12 |
| Related tasks | 234 (folders), 237 (member settings), 322 (auto node in a folder), 439 (node links), 445 (Tailscale state directories), 568 (Replace with a group), 803 (hop chain in a folder) |
| Source | Telegram chat, #Предложения, 10.12.2026: a new folder is filled by moving servers one by one; asked for multi-select or for copying a whole folder with its contents and renaming it |
| Owner decision | 2026-12-12: «добавь еще возможности копирования папок с узлами — это просят юзеры», in 2.26.5 |

## Problem

A folder is filled by hand: each server is moved or pasted on its own. To
make a second folder that differs from the first in a few servers or in its
settings (for example one folder for Wi-Fi and one for mobile data, switched
by their on/off switches), the person rebuilds it from scratch.

## Solution

**Duplicate…** in the folder's long-press menu on the Servers screen, between
Rename… and Delete…. It asks for the new folder's name (prefilled
"<name> copy", the same dialog as Rename) and puts the copy right after the
original.

### What the copy holds

| Part | In the copy |
|---|---|
| Servers (members) | Each one, in the same order, with its text, its on/off state, name, personal detour, TLS policy and record fields (`skip_tailscale_presets`, `allow_*`, `own_routes`, Taildrop flags) |
| Auto nodes of the folder | Each one, with the same settings; its explicit members point at the copy's servers |
| Tag prefix, detour policy, TLS policy, folder ping URL and timeout | As in the original |
| Links inside the folder | A personal detour or a folder detour that points at a server of the original folder points at the same server of the copy. Links to anything outside the folder stay as they are |
| On/off | **Off.** Turned on, the copy's servers would at once join every Direction and group whose filter takes them, next to the original's. The person turns it on when ready |
| Replace with a group | **Not copied.** The group name is a name in the config, one per group; the copy is not folded. It can be folded again in its Settings under another name |
| Hop chains placed in the folder | **Not copied.** A chain is its own record with its own name in the config; it stays in the original folder |
| Tailscale state directory (`state_dir_id`) | **Not copied.** A shared directory would make two nodes one machine; a Tailscale node of the copy signs in as a new machine |
| Links from outside to the original's servers (Directions, groups, chains, other servers' detour) | Untouched: they keep pointing at the original |

The original folder does not change.

## Contract and storage

No change: the copy is an ordinary folder record with a new `id` and
`created_at`.

## Verification

- Unit: duplicate of a folder with a plain member, a member with a personal
  detour to a sibling, an auto node with explicit members, a member with a
  `state_dir_id`, a folded folder → copy right after the original, off, new
  id, same members; sibling links point into the copy; `state_dir_id` empty;
  `replace` null; the original unchanged; a link to a server outside the
  folder unchanged.
- Emulator: long-press a folder → Duplicate… → name → the copy is below the
  original, off, with the same servers; turned on, the VPN starts and both
  folders' servers are in the config.
