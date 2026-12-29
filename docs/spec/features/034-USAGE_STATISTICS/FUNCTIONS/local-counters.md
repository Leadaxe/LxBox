[English](local-counters.md) · [Русский](local-counters.ru.md)

# Local counters — what accumulates on the phone

Per-day counters run all the time; what is kept depends on the first switch.

| Field | Value |
|------|----------|
| Feature | [034-USAGE_STATISTICS](../FEATURE.md) |
| Promises | P7 P9 |
| State | ✓ implemented in the app, 2026-12-13; released in v2.27.0-rc.3 |

## What it does

Counts, per local calendar day, the period figures (VPN on that day, share of
the day with the VPN on, starts), the failures, the rates and the "how it
works" figures of the [dictionary](dictionary.md). Settings are not stored
here: they are read when the summary is built.

## Rules and invariants

- **The counters always run**, with **Share usage statistics** on or off.
- With statistics **off** only the last 2 days are kept; anything older is
  erased. Nothing leaves the phone.
- When statistics are turned **on**, the first summary already covers those
  2 days.
- With statistics **on** the window is up to 30 days; older days fall out.
- Turning statistics **off** erases the ID and cuts the counters back to the
  last 2 days. The same happens on the server's stop answer.
- A successful send clears the sent days; a failed one leaves them.
- VPN time and starts are counted by the VPN service, so they are right even
  when the app window is killed.
- Days are local calendar days. A clock set back never gives a negative
  period: the period restarts.

- **Event counters** (failures, rates): per local day, "dictionary number →
  count". Each process writes only its own file — the VPN service its own,
  the app window side its own — and the window adds them up when the summary
  is built. A file is rewritten whole through a temporary file; an unreadable
  file counts as empty and is overwritten. A count can neither fail nor delay
  what it counts.
- A rate is the sum over the whole days of the period divided by the number
  of days, one decimal, capped by the dictionary; zero is not sent.
- **Network kind of a failure**: Wi-Fi or mobile data at the moment of the
  failure (the network under the tunnel, never the VPN itself); other kinds
  count only in the "all networks" entry. A failure found later (the VPN
  service died, the core crashed) has no network kind.
- **VPN time by network kind**: the service journal also marks the kind of
  network under the tunnel when a session starts and when the kind changes —
  only the kind (Wi-Fi, mobile data, other, none), never a network name.
- **Processor time**, per local day, as Android gives it for the app's own
  processes, without a permission: the VPN service — in total and, apart, while
  the tunnel is on and the screen is off; the window — in total and, apart,
  while it is on the screen. No timer and no wake-up of its own: the service
  writes it with its once-a-minute "alive" mark, the window when it is hidden.
  A killed process loses the open segment, processor time and hours alike (the
  service — at most a minute awake). The first day of counting is partial and
  is not sent. Less than 2 hours with the screen off, or less than 5 minutes
  with the app open — that entry is not sent.
- **Latest values** (server pick: Auto or by hand; share of servers that did
  not answer the last check) are kept as the latest value, not summed.
- **Sent once** (where the first server came from, days from install to the
  first connection): only for an install whose first launch was a fresh
  install of a version with these counters; decided once and never
  re-determined. An older install never sends them. They leave in one
  summary only: after the server accepts a regular summary that carried them,
  the app marks them sent and never sends them again; a registration (the
  summary without days) does not mark them.

## Where it lives

- One separate file: the ID, the counters of the current period, the date of
  the last successful send.
- Today (before the sending stage): the service journal, one events file per
  process, the latest values, two once-marks (fresh install; first
  connection), the subscription format and panel kind file — all in the app's
  no-backup folder.
- Not part of the backup, the transfer to another device or the dump sent to
  support.

## Boundaries

- No contents are counted: no command texts, no addresses, no names — only
  how often.
- Installed apps are never looked at.

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 1 | [Usage statistics (opt-in)](../../../tasks/809-usage-statistics.md) | Done | Counters always run; 2 days while off, 30 while on; kept out of backup, transfer and dump |
