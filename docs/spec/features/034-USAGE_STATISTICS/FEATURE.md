[English](FEATURE.md) · [Русский](FEATURE.ru.md)

# Usage statistics — a daily summary of how the app is used

With the person's consent, once a day, L×Box sends a short summary: the app
version, the Android version, the language, which features are on and what
failed. Features and failures go as numbers from a shared dictionary; nothing
the person typed is ever sent. By default the summary leaves only through the
VPN or the app's own proxy.

| Field | Value |
|------|----------|
| Feature | 034-USAGE_STATISTICS |
| Type | Product feature |
| Absorbed | — (new; owner's decisions 2026-12-12 and 2026-12-13) |
| State | ✓ implemented in the app, 2026-12-13: checked by tests and on the emulator together with the statistics server; released in v2.27.0-rc.3 |

## Purpose

The only audience figures are download counters on GitHub. They do not say how
many people actually use L×Box, on which versions, from which store, which
features are on and what breaks; Google Play and F-Droid installs are not
visible at all. Without that, the choice of what to fix and what to keep is
made blind.

Most users are in Russia, where the fact of using a VPN client is itself
sensitive, and the app has promised in public that it sends nothing about
itself. The feature has to answer the questions above without breaking that
trust.

Principles:

- **Only after the person's answer.** At first run a window asks once. In every
  version except the one from F-Droid its box is ticked and OK turns
  statistics on; in the version from F-Droid the box is unticked and
  statistics stay off until the person turns them on. Back or a tap outside
  leaves them off. Nothing leaves the phone before the answer, and statistics
  can be turned off any time in Settings.
- **Never from the real address.** By default a summary leaves only through
  the tunnel or the app's own local proxy, that is through the person's
  server.
- **Numbers, not strings.** Every feature, failure and action is a number from
  a fixed dictionary; values are numbers too. Addresses, tags, names, domains,
  SSIDs, packages and keys never become a value.
- **Coarse, not exact.** Counts go in buckets, shares and rates are rounded,
  dates have no time and no zone.
- **Visible.** The person can see the exact summary that would leave now,
  decoded and as raw data, and can delete what was sent.
- **Plain words in the question, exact words in Settings.** The one-time
  question calls the data anonymous (owner's decision, 2026-12-13); the
  Settings block and the privacy policy name the random ID.

Out of the box: statistics are off until the one-time question is answered,
the second switch ("only through the VPN or proxy") is on.

## Promises

The feature is implemented in the app and released in v2.27.0-rc.3. A witness names
the test that checks the promise; a part no test covers keeps its manual
check, and a promise with no test at all is `no witness`. Tests live in
`app/test/services/usage_stats/` unless a path is given.

- **P1. Nothing leaves without an answer.** **Share usage statistics** is off
  on a fresh install and after an update, on every channel, until the
  one-time question is answered. OK turns it on only with the box ticked (the
  box starts ticked on every channel except F-Droid);
  Back and a tap outside leave it off. **Witness:**
  `app/test/screens/home/usage_stats_prompt_test.dart` (box ticked for
  GitHub and Google Play, unticked for F-Droid; Back and a tap outside leave
  statistics off; not shown again once answered); `usage_sender_test.dart`
  (switch off — no request; the question asked once). Manual check for the
  rest — no request to the statistics host in a capture over 24 h of use;
  the same after an update. **Mutation:**
  the switch on before the answer, or Back read as OK.
- **P2. With "only through the VPN or proxy" on, a summary leaves only while
  the tunnel is up or the local proxy runs.** In proxy-only mode it goes
  through the local proxy. The app does not check the path a request takes:
  a person's own rule can send it past the server (accepted by the owner).
  **Witness:** `usage_sender_test.dart` (no tunnel — no request; proxy-only
  goes through the local proxy; a SOCKS-only local proxy is not used). Manual check for the
  rest — VPN off for 3 days, nothing sent;
  VPN on, one summary with `days: 3`; proxy-only mode, the summary is seen in
  the core's connections going out through the selected server; proxy
  stopped, nothing sent. **Mutation:** a summary sent directly while the
  switch is on.
- **P3. A summary never carries a string from the person's settings.** Only
  dictionary numbers, the fixed fields of the summary and their coarse values.
  **Witness:** `usage_report_test.dart` (marker values in servers, rules,
  subscriptions and SSIDs, none of them in the built summary);
  `usage_events_test.dart` (marker strings never reach the counter files
  or the summary). **Mutation:** a
  tag, domain or SSID in a value.
- **P4. "See what is sent" shows exactly what would leave.** Decoded by the
  dictionary on top, the exact data below; the summary that leaves equals what
  the screen showed. Works with statistics off too, built from the last 2
  days, without sending. **Witness:** `no witness`; manual check — the body of
  the sent summary equals the screen. **Mutation:** the screen built by a
  separate path that drifts from the sent body.
- **P5. A dictionary number means one thing forever.** Numbers are unique; a
  removed entry stays as retired and its number is never reused; only values
  that differ from the entry's default are sent, so default settings send no
  settings entry; only the few entries with no default (device facts, the
  two send-once entries) go regardless. **Witness:**
  `usage_dictionary_test.dart` (unique numbers, no retired number reused,
  every entry has a type, a default rule and allowed values);
  `usage_report_test.dart` (only values that differ from the default;
  entries with no default always sent; a fresh install sends no settings
  entries). **Mutation:** a
  renumbered entry.
- **P6. At most one summary in 24 hours, and a failed send loses nothing.**
  A new ID with no whole day yet introduces itself with a summary without days
  (registration) at once, or as soon as the next-attempt time allows, so a new install is seen on its first day, also when the
  VPN was started without the window; a regular summary (with days) waits a
  random 5–60 minutes, set once at the first check with a path and kept
  through disconnects until the send;
  after a failure the data keeps accumulating and the next attempt comes no
  earlier than an hour later; a successful send clears the period; the period
  never exceeds 30 days and covers whole days only, up to yesterday; a
  summary the server rejects as malformed is dropped, not retried.
  **Witness:** `usage_sender_test.dart` (random delay of 5–60 minutes,
  kept through a check without a path, sent at the first check with a path
  once expired; an
  accepted summary clears the period and the next waits at least a day; no
  answer — the period is kept and the retry comes no earlier than an hour;
  400 and 413 drop the period; registration: no whole day — one summary
  without the period fields at once, once per ID, not after `newid`, again
  after the switch is turned off and on, its body equal to "See what is
  sent"; 958/959 marked sent once, only after an accepted regular summary;
  the window and the windowless pass never send at once; the windowless pass
  runs the same check);
  `usage_counters_test.dart` (whole days only). **Mutation:** a summary at the moment
  of connecting, or a lost period after a failed send.
- **P7. The counters always run.** With statistics off the phone keeps only
  the last 2 days and sends nothing; turning statistics on makes the first
  summary cover those 2 days; with statistics on the window is 30 days.
  **Witness:** `usage_counters_test.dart` (four simulated days give exactly
  two full days); `usage_sender_test.dart` (off — the last 2 days; on — up
  to 30; turning off cuts the counters to 2 days).
  **Mutation:** counters that start only at turn-on, or more than 2 days kept
  while off.
- **P8. The ID is random, short-lived and erasable.** Created when statistics
  are turned on, not derived from the device; erased when they are turned off
  and on **Delete my data**; replaced after 12 months. **Delete my data** asks
  the server to delete everything under the ID; once the server accepts, it
  turns statistics off, erases the ID and keeps only the last 2 days of
  counters on the phone. **Witness:** `usage_sender_test.dart` (UUID v4 from
  a secure random; off and on gives a new ID; replaced after 12 months;
  Delete accepted — ID erased, switch off, counters cut to 2 days; no tunnel
  or no answer — nothing erased). **Mutation:** an ID that
  survives turning off.
- **P9. The local statistics data never leaves in a backup, a transfer or a
  support dump.** **Witness:** `usage_counters_isolation_test.dart` (backup,
  transfer and dump code never reads the counters; the journal is in
  `noBackupFilesDir`; a built backup carries neither the counters nor their
  file names); `usage_state_isolation_test.dart` (a built backup and the
  settings document do not carry the ID). **Mutation:** the statistics file in a
  backup.
- **P10. The server can only stop the sending.** A "stop" answer turns the
  statistics off, erases the ID and cuts the counters to 2 days; nothing from
  the server can turn the statistics on. **Witness:**
  `usage_sender_test.dart` (stop — switch off, ID erased, counters cut to 2
  days, the question not asked again; no more summaries until the person
  turns the switch on). **Mutation:** an answer that turns the switch on.

## Controlled parameters

| Where | Knob | Values | Default |
|---|---|---|---|
| Settings → Usage statistics | Share usage statistics | on / off | off |
| Settings → Usage statistics | Send only through the VPN or proxy | on / off; greyed out while the first switch is off | on |

Fixed by the feature (filled in by the author, not by the owner): at most one
summary in 24 hours; a registration without days at once; a regular summary
after a random 5–60 minutes; retry no
earlier than an hour; a 30-day period ceiling; 2 days kept while off; the ID
replaced after 12 months.

## Inputs / Outputs

**Inputs:** the person's saved settings (read as numbers by the dictionary);
counters of the VPN service and the app (VPN time and starts, failures,
switches, actions); system facts (device kind, memory, battery restriction,
system Always-on VPN, install date: the day in the first month, then the month); the tunnel and proxy state; the
server's answer.

**Outputs:** one HTTPS request a day to the statistics server; the "See what
is sent" screen; the delete request; the switch turned off on a stop answer.

## Data flow

```
settings ──► dictionary: numbers and coarse values ─┐
counters ──► per-day records, 2 or 30 days kept ────┼─► summary for the period
system facts ───────────────────────────────────────┘         │
                                                              ▼
                       "See what is sent" ◄─── the same body ──► send (conditions met,
                                                                  at most once in 24 h)
                                                              ▼
                                       ok: period cleared · failure: keep, retry ≥ 1 h
                                       stop: switch off, ID erased, 2 days kept
```

## Rules and guarantees

- The summary format, its fields and their coarsening are fixed in the
  [report function](FUNCTIONS/report.md); the numbers in the
  [dictionary](FUNCTIONS/dictionary.md).
- Every build sends the same way: official, debug and rebuilt from source.
- Settings are read from the workspace active at the moment of counting.
- The dictionary grows with new versions without asking the person again;
  the question and the policy describe the data in general words.
- Installed apps are never looked at for statistics.

## Boundaries

- People who never connected are not counted: a summary leaves only with the
  VPN or proxy on (with the second switch on).
- Only people who agreed are counted; their share is estimated outside the
  app.
- The statistics server, its storage, counters and dashboards are a separate
  task; so are the desktop launcher and any service for VPN sellers.
- The app does not check which path the request takes: "through the VPN"
  means the tunnel is up.
- The statistics host is public; sending through the VPN or proxy is the only
  protection of the fact of sending.

## Functions

| Function | What it does | Promises | File |
|---|---|---|---|
| Consent | The one-time question, the two switches, the privacy policy link, "See what is sent", "Delete my data". | P1 P2 P4 P8 | [consent.md](FUNCTIONS/consent.md) |
| Report | When a summary leaves, what it carries, coarsening, the ID, the remote stop. | P2 P3 P6 P8 P10 | [report.md](FUNCTIONS/report.md) |
| Local counters | Per-day counters that always run; 2 days kept while off, up to 30 while on; kept out of backups, transfers and dumps. | P7 P9 | [local-counters.md](FUNCTIONS/local-counters.md) |
| Dictionary of numbers | Every entry with its number, type, allowed values, default and source. | P3 P4 P5 | [dictionary.md](FUNCTIONS/dictionary.md) |

## Related features

- [010-VPN_SERVICE](../010-VPN_SERVICE/FEATURE.md) — VPN time, starts and stops, start failures are counted there; the tunnel state gates sending.
- [017-BACKUP_AND_STORAGE](../017-BACKUP_AND_STORAGE/FEATURE.md) — the statistics data stays out of the backup.
- [031-DEVICE_TRANSFER](../031-DEVICE_TRANSFER/FEATURE.md) — the statistics data stays out of the transfer.
- [013-DIAGNOSTICS](../013-DIAGNOSTICS/FEATURE.md) — the statistics data stays out of the support dump.
- [018-WORKSPACES](../018-WORKSPACES/FEATURE.md) — which workspace settings are read from.
- [020-APP_SHELL](../020-APP_SHELL/FEATURE.md) — the first-run questions, the order after the update-check question.

## Maintenance notes

- A dictionary number is a contract with the server and the launcher: never
  renumber, never reuse; retire instead.
- "See what is sent" and the sending must share one builder, or P4 breaks
  silently.
- A new entry must not read anything the person typed. If a figure needs such
  a value, it becomes "custom", a count or a "changed" mark — or it is not
  collected.
