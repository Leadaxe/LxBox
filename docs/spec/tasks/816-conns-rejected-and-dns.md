# 816 — Rejected connections and DNS queries on the Conns tab

| Field | Value |
|-------|-------|
| Status | In progress: the Connections and DNS chips are written; the Rejected chip waits for a core that reports refusals |
| Start date | 2026-12-19 |
| End date | — |
| Related specs | [012-LIVE_STATE](../features/012-LIVE_STATE/FEATURE.md); core: SPEC 189 REFUSED_CONNECTIONS |

## Problem

A connection that a rule refused is visible nowhere in the app, and DNS queries
are visible only while the profiler records. Owner, 2026-12-19: "there was a
connection and it was refused, and in observability it matters to me to see that
it did not go through"; about DNS queries: "would be good to show them too".

## Solution

One list on Conns and three chips above it. Each chip switches its own kind of
rows; with one chip left on, the list holds only that kind. Approved by the owner
on 2026-12-19 from a drawing.

| Chip | On when the tab opens | Rows |
|---|---|---|
| Connections | yes | as before |
| Rejected | yes | app, address, rule, how many times, when last |
| DNS | no | app, name, record type, answer (for a negative one, its code: NXDOMAIN, SERVFAIL…) or the reason it failed, server, how many times, when last |

- The choice is not remembered.
- Newest first: a connection by its start, a refusal and a query by the last
  repeat.
- Identical refusals and identical queries are one row with a count. Identical
  queries: same app, name, record type and outcome.
- A refusal or a query stays 30 s after its last repeat, like a closed
  connection. The history button keeps everything: refusals since the VPN
  started, queries since the DNS chip was turned on (500 rows at most).
- "N active / M total" counts connections only.
- A refusal has the "no entry" road sign (a pink circle with a white bar) next
  to the word "rejected", no traffic and no close button.
- A query that a DNS rule refused is a refusal, not a DNS row.
- With every chip off the list says "Nothing to show"; with only DNS on and no
  rows — "No recent DNS queries".
- The Rejected chip is there only when the core says that it reports refusals.

### DNS subscription

The DNS rows come from a core client that subscribes to DNS alone. The
profiler's client does not fit: it brings a second stream of connections and
does not sleep in the background. The client exists while the chip is on and the
tab is on the screen, sleeps when the app is in the background and comes back
after a VPN restart. Both clients feed one receiver, so while the profiler's
client is up, the events of the Conns client are dropped: otherwise the profiler
would record every query twice.

The DNS stream no longer hands its last batch to a new subscriber: those are
events, and an old query would look like a fresh one.

## Rejected: what is left

The core format (branch, not released): the refusals come in the connections
stream, only to a client that asks for them, at most 1000 records.

- Reported by the core session on 2026-12-19, not checked against a built AAR:
  `CommandClientOptions.IncludeRefused` turns them on,
  `ConnectionEvents.RefusedIncluded()` says whether the core can report them,
  `Connection.hasRefused` marks one, `Connection.refused` holds `ruleIndex`,
  `method`, `count`, `firstAt`, `lastAt`, `queryType`. The 1.15 libbox has no
  iterators: the list comes from `Connections.Query(state, order, search,
  limit)`, and state 100 gives refusals only.
- Only the screen's client asks. This alone does not keep refusals away from the
  others: the screen's and the profiler's clients feed one receiver in the app.
- So refusals must be taken out before the connection list is handed out, into a
  list of their own. Otherwise all four readers see them: Conns and Stats, the
  speed test, and the profiler, which would mark a refusal as "likely RST /
  blocked".
- Words: "Rejected" / «Отклонено» / «已拒绝», the same as in the launcher.

## Not covered

- A query that a DNS rule answers by itself (the "Block HTTPS/SVCB records"
  preset) is not in the core's DNS stream, so it is not shown.

## Verification

- `app/test/screens/connections_filter_test.dart`: folding, the 30 s window, the
  row limit, the chips, no subscription with the chip off, no replay of old
  queries, the return after a VPN restart.
- Not verified yet: on an emulator with a CI build.
