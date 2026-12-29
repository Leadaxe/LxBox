[English](report.md) · [Русский](report.ru.md)

# Report — when a summary leaves and what it carries

Once a day at most, with the person's consent, the app sends one summary of
the period since the last successful send.

| Field | Value |
|------|----------|
| Feature | [034-USAGE_STATISTICS](../FEATURE.md) |
| Promises | P2 P3 P6 P8 P10 |
| State | ✓ implemented in the app, 2026-12-13; released in v2.27.0-rc.3 |

## What it does

Builds a summary of the accumulated whole days — the settings and features
as dictionary numbers, the period figures, the failures — and sends it to
the statistics server when the conditions are met. The same summary is what
"See what is sent" shows.

## When a summary leaves

- At most one summary per 24 hours — or less often when the server asks
  (`next`, 1…7 days).
- Only when **Share usage statistics** is on.
- With **Send only through the VPN or proxy** on: only while the tunnel is up,
  or, in proxy-only mode, while the local proxy is running — then through it.
  "Up" is the tunnel state; the app does not check the path the request
  takes. The kind, address, port and login of the local proxy are taken from
  the config the tunnel runs with (with the tunnel down — the config file it
  will start with), not from the saved settings: they can differ until the
  config is rebuilt. The saved settings decide only when that config cannot
  be read. A person's own rule (Cloudflare direct, the default route direct,
  L×Box excluded from the tunnel) can send it past the server — accepted by
  the owner.
- With it off: any time there is a network.
- A regular summary (one with days) does not leave at the moment of
  connecting: at the first check when it is due and there is a path, the app
  sets a time a random 5–60 minutes ahead and keeps it until the send. A
  check without a path leaves it alone: a tunnel taken down and brought up
  again does not move it. The time has come and there is a path — the summary
  leaves in that same check, with no new delay. The time is erased just before
  the request, when there is nothing to send, on turning statistics off and on
  **Delete my data**; a time more than 60 minutes ahead (the clock was set
  back) is set again. The registration (below) leaves at once.
- Whole local days only: the period ends yesterday; today stays in the next
  period.
- The period is at most 30 days; older days fall out.
- No whole day counted yet — the registration goes if it is due; otherwise no
  request at all.
- The check "is it time" runs in the window on opening, return from the
  background, every tunnel state change, right after consent and on a timer
  to the nearest due time; a check asked for while another runs is run once
  more after it.
- Without the window the background update job (the same job that updates
  subscriptions with the window closed) runs the same check: it wakes at the
  statistics due time, and, when sending needs the tunnel, only while the
  phone's own signs show the tunnel up: the tunnel journal has an open session
  from this boot and the VPN service process is running (the "alive" mark
  need not be fresh). The check itself has the final word on the path. Besides
  the hourly run, a one-off run of the job is set for a future statistics due
  time (needs a network; survives a reboot; a new time replaces it, "no due
  time" removes it). External limit: in deep sleep Android runs jobs only in
  its maintenance windows, so "at the due time" means "at the first such
  window after it". In proxy-only mode on SOCKS with
  "only through the VPN or proxy" there is never a path, so the job is not
  woken for statistics at all; saving another mode recomputes it at once.
  The VPN service asks for a run of that
  job about ten seconds after the tunnel comes up (as a rule within a minute),
  so a VPN started by a tile,
  autostart, always-on or automation sends without the window. After an app
  update the job waits until the window is opened once.
- Never two sends at once: the window and the windowless pass are two engines
  in one process and send only while holding one claim kept by Android code
  of that process; the claim lapses after two minutes or when the pass ends.

## Registration — a summary without days

The first contact of a new ID: it lets the server count a new install on the
first day, not on the third.

- The body is the header and `f`, exactly what "See what is sent" shows before
  the first whole day; none of the seven period fields (`from`, `to`, `days`,
  `active_days`, `act`, `on_share`, `starts_per_day`) is present, not even
  empty. `inst` as in any summary.
- Leaves without the random delay — at once, or at the first moment the
  next-attempt time allows — when all hold: consent is on,
  there is a path (same rules as a summary), there is no whole day, nothing
  with this ID has been settled yet, and the ID was not replaced at the
  server's request (`newid`) — a replaced ID waits for its regular summary.
- An answer that is not the server's (502, 520, a body that is not JSON) is
  a passing failure: the registration retries in an hour, as with no answer;
  `429`/`503` from the server wait `next` days, as a summary.
- An install updated from an older version whose current ID the server
  already accepted (a summary sent or dropped by the server after that ID was
  created) is taken as registered.
- Once per ID: settled by `200` and by `400`/`413`; any accepted regular
  summary settles it too. Turning the switch off and on and **Delete my data**
  create a new ID, which registers again. The next-attempt time holds as for
  a summary.
- After it the schedule is as before: the next summary no earlier than `next`
  days; the accumulated days are untouched.
- "Sent once" entries (958, 959) are marked sent only after an accepted
  regular summary that carried them, never after a registration.

## The summary

One HTTPS `POST` with a JSON body to `/v1/report` on the statistics server
(the host is fixed in the server task). No cookies; `User-Agent` as in the
update check.

```json
{"p":"m","id":"7f3c9a52-…","v":"2.27.0","ch":"github","sdk":35,"lang":"ru",
 "sys_lang":"ru","region":"RU","app_region":"RU","inst":"2026-09",
 "from":"2026-12-10","to":"2026-12-12","days":3,"active_days":2,"act":"101",
 "on_share":0.6,"starts_per_day":2.3,
 "f":{"1":1,"10":1,"401":1,"950":0.6,"954":0,"955":5,"1100":0.3}}
```

| Field | Meaning | Coarsening |
|---|---|---|
| `p` | product: `m` — L×Box, `d` — the desktop launcher; one protocol, a dictionary per product | — |
| `re` | `1` in the first summary with an ID the server asked to replace; absent otherwise | — |
| `id` | random ID, see "The ID" | — |
| `v` | app version | — |
| `ch` | install channel: `github`, `play`, `fdroid` | — |
| `sdk` | Android API level | — |
| `lang` | interface language | — |
| `sys_lang` | language set in the phone settings: the first system language, not the app's own; 2–3 lowercase Latin letters (`ru`, `fil`); absent when the phone gives none or it does not fit the format | language only, no script or variant |
| `region` | region set in the phone settings, from the same system language: 2 uppercase Latin letters (`RU`, `DE`) or 3 digits (`419`); absent when the language has no region or it does not fit the format | — |
| `app_region` | the region the app goes by: the Usage region setting; on Auto, the country of the mobile network, then of the SIM, then of the phone locale; 2 uppercase Latin letters; an empty string when there is none or the setting is "Not set"; computed when the summary is built | country only |
| `inst` | date of the first install, from the system's install time: `YYYY-MM-DD` while fewer than 30 days have passed to the last day of the report, then `YYYY-MM` | day in the first 30 days, then month |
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
device identifier sent to subscription panels, exact times, the location.
The country is not determined by the SIM, the mobile network, the time zone or
the address: the only place-related value is `region`, the region chosen in
the phone settings.

## The ID

- A random UUID v4, created when **Share usage statistics** is turned on. Not
  derived from the device and not the identifier sent to subscription panels.
- Erased when the switch is turned off and on **Delete my data**; a new one is
  created at the next turn-on.
- Replaced by a new one 12 months after it was created.
- Replaced when an answer carries `"newid": 1`; the first summary accepted
  with that ID carries `"re": 1`. The counters and the period are kept.
- Kept with both switches, the question mark and the send times in one file
  of its own on the device, outside the settings: a backup, a transfer, a
  support dump, a restore and a workspace switch do not carry or change it.

## Server answers

| Answer | What the app does |
|---|---|
| `200 {"ok":true}` | the sent period is cleared; the next summary no earlier than `next` days (1 when absent or outside 1…7); a registration is settled and clears nothing |
| `400`, `413` | the period is dropped: the summary is malformed and would never pass; a registration is settled and not repeated |
| `429`, `503`, any other code, a body that is not JSON | keeps accumulating; the next attempt no earlier than `next` days (1 when absent) |
| no answer (network error, time-out) | keeps accumulating; the next attempt no earlier than an hour later |
| `"stop": true` | turns **Share usage statistics** off, erases the ID, cuts the counters to the last 2 days; sends nothing until the person turns the switch on again |

The server can only stop the sending, never start it. One request per
attempt, a short time-out, no redirects, at most 4 KB of the answer read. A summary for a period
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
| 1 | [Usage statistics (opt-in)](../../../tasks/809-usage-statistics.md) | Done | Summary format, sending conditions, server answers, the ID |
| 2 | [Registration and the windowless check](../../../tasks/809-usage-statistics.md#revision-first-registration-and-the-windowless-check-2026-12-13) | Done | A summary without days at once, the check without the window, the sent-once mark |
| 3 | [The delay survives a disconnect](../../../tasks/809-usage-statistics.md#revision-the-random-delay-survives-a-disconnect-the-job-wakes-for-it-2026-12-19) | Done | The random delay is kept until the send; the background job wakes at the due time |
