[English](local-counters.md) · [Русский](local-counters.ru.md)

# Local counters — what accumulates on the phone

Per-day counters run all the time; what is kept depends on the first switch.

| Field | Value |
|------|----------|
| Feature | [034-USAGE_STATISTICS](../FEATURE.md) |
| Promises | P7 P9 |
| State | ✍ draft, 2026-12-13; not implemented |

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

## Where it lives

- One separate file: the ID, the counters of the current period, the date of
  the last successful send.
- Not part of the backup, the transfer to another device or the dump sent to
  support.

## Boundaries

- No contents are counted: no command texts, no addresses, no names — only
  how often.
- Installed apps are never looked at.

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 1 | [Usage statistics (opt-in)](../../../tasks/809-usage-statistics.md) | Draft | Counters always run; 2 days while off, 30 while on; kept out of backup, transfer and dump |
