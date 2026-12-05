# 793 — Search in the node pickers

| Field | Value |
|-------|-------|
| Status | Done |
| Start date | 2026-12-05 |
| End date | 2026-12-06 |
| Commits | see `git log --grep "(793)"` |
| Related specs | task [790](790-rule-target-servers.md) (rule target menu System / Directions / Servers), feature 033 (auto groups), task [782](782-link-groups.md) (member tree) |

## Problem

Users keep hundreds and thousands of nodes. A tester sent a screenshot of the chain window `Add position` (Directions / Servers) with a magnifier drawn in its header: the list has to be scrolled by hand to find one node. The owner put search into release 2.26.3.

## Owner decision (05.12.2026)

One search for every window where a node is picked from a long list:

- the magnifier (`Icons.search`) in the header of the sheet;
- a tap shows a field with focus;
- the list is filtered by the name and the subline (kind, source), case-insensitive;
- a section header with no matching row is hidden;
- nothing found — the line `No matches`;
- clearing the field and closing the search bring back the whole list.

Samples: the regex search on Home (`filter_widgets.dart`) and the app picker search (`app_picker_screen.dart`). No new interface language; one shared widget for all windows.

## Solution

### Shared widget — `app/lib/widgets/picker_search.dart`

- `PickerItem(search: [...], build: ...)` — one row: the texts searched (lower-cased once, when the window opens) and the tile builder. The tile is the same with and without a query.
- `PickerSection(title, items)` — `title == null` is a row without a header (`None (direct)`, `direct-out`, `Core: routing rules`); it is filtered like any other row.
- `filterPickerSections(sections, query)` — pure filter: query trimmed and lower-cased, substring match over the row texts, sections without a match dropped, order kept.
- `SearchablePickerSheet(title, sections, idle)` — the header (title + 🔍). Without the search open the window draws its own list `idle` exactly as before (expandable branches, placeholders, keys used by the existing tests). With the search open the header becomes the field (autofocus, magnifier prefix, ✕ clear inside when not empty, close button at the right) and the body is a flat list: section header + matching rows, built lazily (`ListView.builder`). An empty query in the open search shows every section flat. While the search is open the sheet keeps its maximum height, so the header does not jump with each letter; above the keyboard it takes what is left.
- `idle == null` — the window has no own layout; the sections are drawn flat and lazily (STUN, Network quality).

### Windows

| Window | File | Rows searched by |
|---|---|---|
| Chain: `Add position` | `screens/chain_edit_screen.dart` | label, tag, subline (`N hops`, server data); auto group: tag and its line |
| Detour of a node, folder, subscription: `Detour server` | `widgets/detour_target_picker.dart` | None; folder members, Directions (label with the current pick, tag), replace groups (mode, source), auto groups, standalone servers (tag, `TYPE · server:port`) |
| Auto group: `Add member` | `widgets/link_group_member_picker.dart` | title, subtitle; in a folder or subscription branch also the branch name (the source: typing a subscription name shows its nodes); `direct-out` |
| Rule target and DNS detour (menu System / Directions / Servers) | `widgets/outbound_picker_servers.dart`, `outbound_picker.dart` | System and Directions by their label, servers by tag and kind (`VLESS`, `fastest · 3`, `chain · 2`) |
| Diagnostics, STUN: `Through` | `screens/diagnostics/stun_tab.dart` | node tag, `Core: routing rules` |
| Diagnostics, Network quality: `Through` | `screens/diagnostics/network_quality_tab.dart` | same |

Deviations, named:

- **Rule target and DNS detour stay a menu** (owner decision 03.12.2026, task 790). The popup route does not move over the keyboard, so a field inside the menu is not used. The `Servers (N)` row gets a 🔍 at the right; a tap closes the menu and opens the shared sheet `Target` with the field already open and the same three sections. Without a tap the menu is unchanged.
- **STUN and Network quality** sheets had no header; they get the header `Through` (the label of the field that opens them) with the 🔍.
- Disabled rows (`leads back here`, a chosen member) stay disabled in the results; placeholders (`No standalone servers available`, `No other servers in this folder`) are not rows and are hidden while searching.

### Strings

New: `Search`, `No matches`, `Close search` (ru, zh). Reused: `Clear`, `Target`, `Through`.

## Risks and edge cases

- Thousands of nodes: the lower-cased text of a row is computed once; the results list is lazy. The idle list of the chain, detour and member windows is drawn as before (eager), as it was.
- The search is a substring, not a regex: `.` and `*` are literal.
- Every picker sheet is capped at 3/4 of the screen (the chain's existing constraint, `showPickerSheet`); with the keyboard the list takes what is left above it.
- A modal sheet removes the top padding from `MediaQuery`, so `SafeArea` inside it does not see the status bar. With the keyboard open, a sheet that kept its maximum height rose under the status bar (emulator, dev.84: the field and both ✕ under the clock, taps lost) in every window except the chain, which caps the sheet itself at 3/4 of the screen. All six windows now open through `showPickerSheet` with the chain's cap; the keyboard lifts the content inside that height.

## Verification

- `app/test/widgets/picker_search_test.dart`: the filter (case, subline, untitled rows, empty sections dropped, nothing found, blank query) and the sheet at text scale 1.0 and 1.5 (🔍 → focused field → filter → `No matches` → clear → close).
- Existing picker tests unchanged (keys and idle layout kept).
- Emulator, dev.84 and dev.86 (`18b1dbeda`): every window above at font 1.0 and 1.5, en and ru. On dev.84 the field went under the status bar in all windows but the chain (see Risks). On dev.86 it sits below the status bar in every window, the ✕ buttons take a tap in the middle, and the list scrolls above the keyboard.

## Unresolved / follow-up

—
