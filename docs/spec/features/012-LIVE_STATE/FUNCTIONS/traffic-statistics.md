[English](traffic-statistics.md) · [Русский](traffic-statistics.ru.md)

# Traffic statistics — volume, active connections and traffic by routing rule

The Stats tab answers "how much and by which rule" for the current core
session.

| Field | Value |
|-------|-------|
| Feature | [012-LIVE_STATE](../FEATURE.md) |
| Promises | P6 P23 |
| State | ✅ written from code, 2026-09-28 |

## What it does

The Stats tab of the Statistics screen: how much has been transferred in the
session, how many connections are active right now, how much memory the app
takes and how the current connections are distributed across routing rules —
expandable down to an individual connection.

## Parameters

No settings of its own. While the screen is open, the status tick is 0.1 s
(see [data-channels](data-channels.md)).

## Inputs / Outputs

**Inputs:** `CommandStatus` ticks; the connection snapshot (live only —
`closedAt == 0`); the user rule catalog; the running config (for the detour
chain under a card); the core rule counters (`GetRules`: `Index`,
`MatchCount`, `Upload`, `Download` of every `route.rules` and `dns.rules`
entry and of the final of each list, since core `v1.14.4-lx.39`), polled
every 5 s while the screen is open; the map "config entry → rule" the config
build stores next to the config.

**Outputs:**

| Block | Content |
|-------|---------|
| Summary | Upload, Download (current speed in the large line, session volume under it), Connections (number of live ones; tap → Conns), LxBox (memory; tap → breakdown) |
| Open now, by rule | a card per rule: ↑/↓ total, number of connections, under the name — the `↳ via …` detour chain; sorted by volume; expanding — connections `host:port`, TCP/UDP, rule, age, ↑/↓ |
| All rules | every rule that matched since the core started: name, ⚡ hits (connections the rule decided; `· DNS N` — DNS queries by its DNS entries), ↑/↓ traffic of its connections, closed and open; two lines per rule (the name over the numbers); sorted by traffic; the last row — "Default traffic" (the route final). Subtitle "⚡ connections · since HH:MM" |
| Numbers ↔ % | a tap on the numbers of any row switches all rows between numbers and shares: hits, DNS queries and traffic as a percent of the sum over the shown rows (rules and the final); below 1% — `<1%` |
| Never matched (N) | a filter chip in the same card: rules that are in the running config and never matched — neither a connection nor a DNS query |
| "Rule hits are counted for the config the VPN started with — reconnect to see them for the current rules." | instead of the rows, when the counters cannot be laid onto the current rules (rules below) |
| Memory | a sheet: process RSS/PSS, Core memory (the core's own memory, with the Memory limit next to it when a number is chosen), breakdown by OS memory categories, core goroutines, `connectionsIn` / `connectionsOut`; a tap on a row copies it |

## Rules and invariants

- Closed connections are not included in the statistics: otherwise the number
  and the distribution would be inflated by history.
- Rule name: the core's raw rule string is matched against the user rule
  catalog (whitespace normalization, tolerant of the core truncating long
  lists); not found or empty — `final`; the result is cached.
- The connection host is the domain if there is one, otherwise the host from
  the destination address.
- Cards are grouped by rule, not by node; the `↳ via …` line appears only
  when the rule's traffic went through a detour chain, so a plain setup
  shows no such line. Kept as is (audit 591, 2026-10-13).
- "Memory" on the card is that of the whole app process, not only the core:
  the core lives in the same process. The core's own memory (its Go runtime,
  core lx.29+) is the Core memory row in the sheet; the Memory limit is
  compared with that figure. An older core does not report it, and the row
  is hidden.
- Cards are recomputed at most once per 0.7 s, the window counts from the end
  of the previous recomputation; the first snapshot — at once.
- **Rule counters (All rules) come from the core, not from the live
  connections:** a rule whose connections are already closed stays in the
  card. The count starts at the core start and restarts on a config reload;
  "since HH:MM" shows the VPN start or the last successful reload; a restart
  this app process did not see (the sum went down) — the moment it was
  noticed.
- **One rule — several config entries.** A rule hit is the sum of its
  terminal entries (all but `sniff`, `resolve`, `route-options`): a
  connection stops at exactly one terminal entry. A rule with only
  non-terminal entries ("Resolve first" without a route) — the largest of
  them. Traffic is the sum over its entries.
- **When the counters are laid onto rules** — all at once: the VPN is on;
  the core returned the final entries (an older core does not — then the card
  is the old distribution of live connections); the running config is not
  older than the saved one (the "restart needed" verdict is off); the saved
  config is the one the map was built for (hash of the config text); the
  number of entries and the type and action verb of every entry match the
  map. Otherwise — the reconnect line.
- **Never matched** excludes rules that are off or emit nothing, and Traffic
  Processing: a zero on its `hijack-dns` is normal (the tunnel takes DNS
  itself, core SPEC 167 §6). Entries without an owning rule (added by a mixin,
  DNS Settings rules) are not shown.
- Until the first snapshot arrives — a loading indicator; no connections —
  "No active connections".

## Boundaries

- There is no per-app breakdown on Stats, and it is not planned
  (owner decision 2026-09-29, audit [591](../../../tasks/591-spec-kit-revision-audit.md)) — it is in the profiler
  ([028-TRAFFIC_PROFILER](../../028-TRAFFIC_PROFILER/FEATURE.md)).
- Rules and their texts — 004-ROUTING.

## Revisions

| # | Revision | Status | Essence |
|---|----------|--------|---------|
| 1 | [016F](../../../tasks/016F-statistics-and-connections/spec.md) | Implemented | Summary, traffic with expansion, detour chain under the node |
| 2 | [122F](../../../tasks/122F-commandclient-migration/spec.md) | Implemented | Grouping by rule instead of by node; "Top apps" removed |
| 3 | [165](../../../tasks/165-rule-name-registry.md) | Implemented | Rule name from the catalog + cache |
| 4 | [176](../../../tasks/176-connections-filterstate-all-consumer-side-filter.md) | Implemented, device-verified | Stats — a slice of live ones only |
| 5 | [242](../../../tasks/242-stats-memory-detail-popup.md) | — | Memory breakdown, navigation by tapping the chips |
| 6 | [771](../../../tasks/771-rule-hit-counters.md) | Done | All rules (formerly By routing rule) from the core counters: hits and traffic since the VPN start, Never matched filter |
| 7 | [800](../../../tasks/800-current-speed-home-stats.md) | Implemented | Summary: speed and volume under Upload / Download, smaller font |
