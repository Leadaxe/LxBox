# 799 — Clear a folder: delete all its servers, keep the folder

| Field | Value |
|---|---|
| Status | Done in code — widget tests pass; emulator check pending |
| Date | 2026-12-08 |
| Related tasks | 234 (folders), 236 (Delete unreachable), 439 (node links on delete) |
| Issue | [#239](https://github.com/Leadaxe/LxBox/issues/239) |

## Problem

A folder holds a set of servers that the user replaces as a whole — for
example a fresh set from a WARP generator. The folder carries its own setup:
name, detour, prefix and other settings, auto nodes, its place in the list
and in Directions. Today the only ways to empty it are deleting servers one
by one, or deleting the folder (with or without its servers) and building it
again from scratch.

## Solution

A **Clear folder** action deletes every server of the folder and keeps the
folder itself. Owner's choice (2026-12-08, mockups A and C): the action is
reachable from two places.

### Where

1. **Folder screen, ⋮ menu above the server list** (the "Test actions"
   menu): a new last item **Clear folder…** below **Sort by ping**,
   separated by a divider.
   - Enabled when the folder has at least one server that is not an auto
     node, and no test is running or stopping.
   - Unlike the other items of this menu it does not wait for a finished
     test.
   - Opens the **Clear folder?** confirmation (below).
2. **Delete folder? dialog** (shared by the folder screen trash button and
   the folder's long-press menu on the Servers screen): a new button
   **Clear folder** between **Keep servers** and **Delete folder & servers**.
   - Shown on the same condition as **Keep servers**: the folder has at
     least one server that is not an auto node.
   - The button opens the same **Clear folder?** confirmation as the ⋮
     item: the Delete folder? text speaks about deleting the folder (its
     server count includes auto nodes, it says auto nodes are deleted, its
     link group note counts the whole folder), so it cannot confirm
     clearing.
   - On the folder screen the screen stays open after clearing (the folder
     still exists); on the Servers screen nothing navigates.

### Clear folder? confirmation (from the ⋮ menu)

- Title **Clear folder?**
- Text: **Delete all N servers from "NAME"? The folder, its settings and
  auto nodes stay.** N counts servers without auto nodes.
- If link groups contain servers of this folder by node, the same paragraph
  about link groups losing members as when deleting one folder server. A
  link group member that is the whole folder is not counted: the folder
  stays.
- Buttons: **Cancel**, **Delete servers** (error colour), as in
  **Delete unreachable?**.

### What is deleted and what stays

- Deleted: every folder member that is not an auto node, including broken
  entries.
- Stays: the folder entry with its name, settings and position; auto nodes
  (they belong to the folder setup and pick from whatever servers are added
  next); Directions and rules that point to the folder or to its auto nodes.
- The deletion is the existing bulk member removal used by **Delete
  unreachable** (`removeMembersAt`), so links behave exactly as there
  (task 439, D-114): a detour of another server that pointed to a deleted
  server is removed, a chain loses that position, and the usual notice about
  removed links is shown. Servers added later under the same names do not
  restore those links.
- Rules and DNS servers cannot target a folder member (only standalone
  servers are rule targets, task 790), so no replacement choice is asked.
- Ping results of the deleted servers disappear with them.

## Risks and edge cases

- A folder made only of auto nodes: the ⋮ item is disabled, the dialog
  button is not shown.
- A folder with auto nodes and no servers after clearing: the list shows only
  the auto nodes; the "Folder is empty" state appears only when there are no
  members at all (unchanged).
- Not covered: undo; keeping detour links for servers re-added with the same
  names.

## Verification

- Widget tests (`test/screens/folder_member_menu_test.dart`):
  - the Delete folder? dialog shows **Clear folder** next to **Keep
    servers**; a folder of auto nodes only shows neither;
  - Clear folder from that dialog asks Clear folder?, then deletes the
    servers; the folder, its auto nodes and the screen stay;
  - Clear folder… from the ⋮ menu: the count leaves out auto nodes; the link
    group note names a group holding a folder server and leaves out groups
    holding the whole folder or an auto node.
- Controller behaviour is the existing `removeMembersAt`, already covered.
- Emulator: clear a folder with an auto node and a server used as a detour
  by another server; the folder, its settings and auto node stay, the
  detour is removed with the notice.
