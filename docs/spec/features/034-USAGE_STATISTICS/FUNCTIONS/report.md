[English](report.md) · [Русский](report.ru.md)

# Report — when a summary leaves and what it carries

Once a day at most, with the person's consent, the app sends one summary of
the period since the last successful send.

| Field | Value |
|------|----------|
| Feature | [034-USAGE_STATISTICS](../FEATURE.md) |
| Promises | P2 P3 P6 P8 P10 |
| State | ✍ draft, 2026-12-13; not implemented |

## What it does

Builds a summary of the accumulated whole days — the settings and features
as dictionary numbers, the period figures, the failures — and sends it to
the statistics server when the conditions are met. The same summary is what
"See what is sent" shows.

## When a summary leaves

- At most one summary per 24 hours.
- Only when **Share usage statistics** is on.
- With **Send only through the VPN or proxy** on: only while the tunnel is up,
  or, in proxy-only mode, while the local proxy is running — then through it.
  "Up" is the tunnel state; the app does not check the path the request
  takes. A person's own rule (Cloudflare direct, the default route direct,
  L×Box excluded from the tunnel) can send it past the server — accepted by
  the owner.
- With it off: any time there is a network.
- Not at the moment of connecting: after a random delay of 5–60 minutes once
  the conditions are first met.
- Whole local days only: the period ends yesterday; today stays in the next
  period.
- The period is at most 30 days; older days fall out.

## The summary

One HTTPS `POST` with a JSON body to `/v1/report` on the statistics server
(the host is fixed in the server task). No cookies; `User-Agent` as in the
update check.

```json
{"p":"lxbox","id":"7f3c9a52-…","v":"2.28.0","ch":"github","sdk":35,"lang":"ru",
 "inst":"2026-09",
 "from":"2026-12-10","to":"2026-12-12","days":3,"active_days":2,"act":"101",
 "on_share":0.6,"starts_per_day":2.3,
 "f":{"1":1,"14":1,"31":2,"57":0.3,"1001":0.3}}
```

| Field | Meaning | Coarsening |
|---|---|---|
| `p` | product: `lxbox`; `launcher` later — one format and one dictionary for both | — |
| `id` | random ID, see "The ID" | — |
| `v` | app version | — |
| `ch` | install channel: `github`, `play`, `fdroid`, `other` | — |
| `sdk` | Android API level | — |
| `lang` | interface language | — |
| `inst` | month of the first install, from the system's install time | month |
| `from`, `to` | first and last local calendar day of the period | date, no time, no zone |
| `days` | days in the period | — |
| `active_days` | days on which the VPN was on at all | — |
| `act` | one mark per day from `from` to `to`: `1` — the VPN was on that day, `0` — it was not | — |
| `on_share` | average share of the day with the VPN on | step 0.05 |
| `starts_per_day` | VPN starts per day, average | one decimal |
| `f` | features, actions and failures by [dictionary](dictionary.md) number; only values that differ from the entry's default | per entry type |

No field name and no value contains the words "vpn" or "proxy": the names end
up in the server's code, which the hosting provider scans. The names on the
"See what is sent" screen are not affected — they stay on the phone.

Never in a summary: server addresses, IPs, domains, subscription addresses or
their hashes, tags and names, values of rules, SSIDs, package names, keys, the
device identifier sent to subscription panels, exact times, the country.

## The ID

- A random UUID v4, created when **Share usage statistics** is turned on. Not
  derived from the device and not the identifier sent to subscription panels.
- Erased when the switch is turned off and on **Delete my data**; a new one is
  created at the next turn-on.
- Replaced by a new one 12 months after it was created.

## Server answers

| Answer | What the app does |
|---|---|
| accepted | the sent period is cleared |
| `400`, `413` | the period is dropped: the summary is malformed and would never pass |
| `429`, `503`, network error | keeps accumulating; the next attempt at the next chance, no earlier than an hour later |
| stop | turns **Share usage statistics** off, erases the ID, cuts the counters to the last 2 days; sends nothing until the person turns the switch on again |

The server can only stop the sending, never start it. A summary for a period
the server already has from the same ID replaces the earlier one.

## Rules and invariants

- Every build sends the same way: official, debug and rebuilt from source.
- Settings are read from the workspace active at the moment of counting.
- The body sent equals the body "See what is sent" showed for the same
  moment.
- One install sends at most one summary in 24 hours; two in a day can come
  only from a reinstall or cleared data.

## Boundaries

- No check that the summary really left through the person's server (not
  taken by the owner).
- Storage, counting and dashboards on the server are the server task.

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 1 | [Usage statistics (opt-in)](../../../tasks/809-usage-statistics.md) | Draft | Summary format, sending conditions, server answers, the ID |
