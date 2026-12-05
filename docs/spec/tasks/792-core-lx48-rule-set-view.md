# 792 — Core sing-box-lx v1.14.7-lx.48 and the rule-set viewer

| Field | Value |
|-------|-------|
| Status | Done |
| Start date | 2026-12-04 |
| End date | 2026-12-05 |
| Commits | see `git log --grep "(792)"` |
| Related specs | [KERNEL.md](../../KERNEL.md), task [785](785-core-lx44.md) (previous bump), [791](791-folder-member-keeps-dialer-targets.md) (Xray noise → AmneziaWG `i1`…`i5`), core SPEC 174 (rule-set inspection), core SPEC 026 (AWG decoys vs `reserved`) |

## Problem

1. L×Box is pinned to `v1.14.7-lx.45`. The core has since added:
   - lx.46 — a legacy macOS build and `rp_filter` restore on Linux (no effect on Android);
   - lx.47 — `Libbox.inspectRuleSet(path, listLimit)` (core SPEC 174): a summary of a rule-set file without restoring every entry;
   - lx.48 — AmneziaWG decoys and junk of a WireGuard endpoint with `reserved` (WARP) leave verbatim; before, bytes 1–3 of each decoy were overwritten by `reserved` (core SPEC 026).
2. A rule-set file (`.srs`) cannot be looked into from the app. The user guide sends the user to the desktop CLI `sing-box rule-set decompile`.

## Owner decisions (03.12.2026)

1. The set is read only by the core. A Dart parser is rejected.
2. The content is shown in a field, not saved to a file. Every list is cut to 100 entries; the last line of a cut list is `… N more`.
3. Memory is checked on the device.
4. A view button sits in the rule editor. Statistics are at the top of the window and are computed when it opens; the rule-set block shows no counters in advance.
5. The window gives a verdict: the set is a flat list (OR) or compound (AND).

Decisions of AI PM on the open points: the marker is the app's (the core gives the full length); AdGuard sets show as lines with the same cut; one set opens at once, several — a list of names first; the button is an eye (`visibility`) next to the cloud in the `Rule sets in this rule: N` row, and the same for a preset; source `.json` sets open in the same window; launcher parity is out of scope.

## Solution

### Core bump

- `app/android/libbox.version` and `kCoreBuildTagsPin` → `v1.14.7-lx.48`.
- javap of `io.nekohasekai.libbox` over the lx.45 and lx.48 release AARs, one call over all classes (265 each): the only difference is `public static native StringBox inspectRuleSet(String, int)`.
- `cmd/internal/build_libbox` and `option/` have no diff between the two tags; build tags unchanged.
- AAR sha256 `ed50c10979c6a701a030b40446e582e271e30e24797ac233b72755729605846e` matches the release `SHA256SUMS`; `strings` of arm64 `libbox.so` from the AAR reports `1.14.7-lx.48` (the APK from CI is checked the same way).

### Bridge

- `:bg` method `inspectRuleSet` (`BgCcMethods`), arguments `path`, `limit`. Answer `{ok: true, json}` or `{ok: false, error}` with the core's text.
- Calls run one at a time (a lock in `:bg`): reopening the window while a large set is still read does not double the memory peak in the process that holds the tunnel.
- Long lane in `VpnPlugin`, like `checkConfig`. The call marks the core as in use (`noteCoreUse`).
- Dart: `BoxVpnClient.inspectRuleSet(path, limit: 100)` → `RuleSetInspectResult` (json or error text); timeout 60 s (1.4 s for 1.67 million suffixes on an Apple M1; a phone is slower).

### What the window shows

Route `RuleSetViewScreen` (full screen, title = the set's name).

- Name: the last path segment of the URL for a custom rule; the rule-set tag for a preset. The cache file name (`<cacheId>.srs`) is never shown.
- Line 1: `<name> · <format> v<version> · <file size>`; format `binary` or `source JSON`, taken from the answer's `format`, not from the extension.
- Line 2: the number of rules and the exact counters by kind (`counts`): known kinds through the existing plural strings (`%d domains`, `%d suffixes`, `%d keywords`, `%d domain regex`, `%d cidrs`, `%d ports`, `%d apps`, `%d package regex`); other kinds as `<core field name>: N`.
- Verdict:
  - `flat` — `Flat list — any entry matches (OR)`;
  - `compound` — `Compound — some rules need several conditions at once (AND)`, then one line per listed rule: `Rule N: <what is combined>` (N counted from 1; groups joined with ` + `; reasons `inverted`, `logical AND`, `compound rule inside logical OR`), and `and N more rules` when `compound_total` is larger than the list.
- Below: the `tree` as JSON in a read-only code field. Every list that has `<key>_total` next to it gets the last element `"… N more"`, N = total − kept, and the `_total` key is removed; for the rules list it is `rules_total` in the same object. A single value stays a scalar (it is never cut). Only `tree` is transformed.
- While reading: a progress indicator. An error: the core's text.

### Where the button is

- Custom rule with rule sets (`SrsSection`): the eye next to the cloud in `Rule sets in this rule: N`. Which sets have a file is checked at the tap (`cachedPath` of each). No file for any set — a snackbar `Download the rule sets first`. One set — the window opens. Several — a list of names; a set without a file is shown disabled with `Not downloaded`.
- Preset: the preset form has no rule-set block yet. A minimal row is added in the same style — header `Rule sets`, `Rule sets in this rule: N` (N = remote sets of the preset) and the eye; no other buttons. Only when the preset has remote sets.

### Docs

- `docs/USER_GUIDE.md` and `docs/USER_GUIDE.ru.md`: the eye replaces the reference to `rule-set decompile`.
- `docs/KERNEL.md`: the pin and the version rows lx.46–lx.48.
- CHANGELOG Unreleased.

## Memory

Core numbers (SPEC 174 §7, macOS): the call peaks at the level of a plain load of the set — 47 MB for `geosite-ru-blocked-all` (1.67 million suffixes), 6.5 MB for `geosite-category-ads-all`. The call runs in `:bg`, next to the running core. With a user memory limit (task 705) the threshold counts the Go memory of the process, so a large set can bring it near the limit. Checked on the emulator: PSS of `:bg` before, at the peak and after, with the VPN up, with and without a memory limit.

## Verification

- Unit tests: the marker transform (scalar, nested logical, AdGuard, no `_total`, rules list), the summary lines, the verdict lines.
- Emulator (session qa-emulator): smoke of the bump; WARP node with `reserved` and `i1` — tcpdump on a root AVD, bytes 1–3 of the decoy equal the configured ones, the handshake passes; the window on ads-all, ru-blocked-all (time, PSS), an AdGuard set, a `.json` set, both verdicts, a rule with several sets, a preset.

## Result (emulator, 05.12.2026, dev.71, core 1.14.7-lx.48)

- Smoke: clean start, URL Check 200.
- WARP with `reserved` and `i1` (tcpdump): the 16-byte decoy leaves byte for byte as configured (bytes 1–3 are the `i1` bytes, not `reserved`); the handshake initiation carries `reserved`, the handshake completes, URL Check 200.
- Window: ads-all (`… 59 more`, `… 650 more`, no `_total`), AdGuard lines with the cut, source JSON v3, the compound verdict with `Rule 1: destination address + destination port`, the list of two sets with `Not downloaded` greyed, a broken file — `Cannot read the rule set` and the core's text, a preset (2 sets), Russian.
- Memory, `geosite-ru-blocked-all` (1,675,002 suffixes, data after about 4.5 s), VPN up: PSS of `:bg` 122 → 211 MB with the limit Auto, 121 → 179 MB with the limit 200 MB; no core reset, the tunnel stays up. A second opening adds about 20 MB; 30 s later PSS does not go down (Go keeps the freed memory).

## Follow-up before the release (AI PM, 05.12.2026)

1. Counters of the window in English take the singular at 1 (`1 domain`, `1 port`, `and 1 more rule`): the English key has no plural forms, so the window passes a singular string for n = 1. The rest of the app is not changed.
2. Numbers of the window (counters, `… N more`) have digit groups by the interface language (`NumberFormat.decimalPattern`): `1,675,002` in English.
3. Rule-set files of a deleted rule: the Routing screen deleted them already, `DELETE /rules/{id}` of the Debug API left them (12 MB for ru-blocked-all). Both now go through one function: the files of the rule's own sets are deleted; the shared files of a preset (`<presetId>|<tag>`) are deleted only when no other copy of the same preset is left — before, deleting one copy on the Routing screen also took the file from the other copy.
   - The Debug API deletes the files only together with a successful rebuild (`DELETE /rules/{id}?rebuild=true`; the answer has `rule_set_files_deleted`). Without a rebuild the saved config still uses the files, and `config_dirty` does not survive a restart, so the next start would fail on a missing file (found on the emulator on dev.75); the files stay as orphans until the next cleanup.
4. Memory on repeated openings: 5 openings of `geosite-ru-blocked-all` with the VPN up — PSS of `:bg` 112 → 182, 196, 197, 202, 202 MB, 202 MB a minute later. The growth stops: the Go heap keeps the freed memory and reuses it; not a leak.
5. The `… N more` marker is English, so its digit groups are English in every language (`… 1,674,902 more`).

Seen on the emulator and fixed here as well (AI PM, 05.12.2026):

6. The Routing list summary of a rule takes the English singular at 1 (`1 domain — tap to edit`), through the same counter as the window (`countLabel`, `lib/services/l10n/count_label.dart`).
7. The orphan cleanup of the Routing screen (`pruneOrphans`, it existed before this task) took the files of rules the Debug API created after the screen opened: the screen's list was old. Now a file is an orphan only when neither the screen's rules nor the list read from storage right before the cleanup use it.
8. Two copies of one preset: the Routing screen keeping one is the owner's decision (§398, one rule per preset; the catalog gives no second copy). The second copy came only from `POST /rules` of the Debug API; it now answers 409 for a preset already in the rules. The screen is not changed.

Emulator, dev.75–dev.76 (05.12.2026): `1 rule · 1 domain · 1 port`; `1,675,002 suffixes` (EN), `1 675 002 суффикса` (RU), `1,675,002 个后缀` (ZH), the marker `… 1,674,902 more` in every language; deleting a rule in the UI and by `DELETE /rules/{id}?rebuild=true` removes its files, without `rebuild` the files stay and the app starts after a restart; the shared preset file stays while another copy is left.

Emulator, dev.78 (05.12.2026): the Routing summary reads `1 domain`, `1 port`, `1 app`, `2 domains` (EN) and `1 домен`, `1 порт`, `1 приложение`, `2 домена` (RU); with Routing open, a file the Debug API downloads for a new rule stays through tab switches, background and reopening; a second `POST /rules` of a preset already in the rules answers 409.
