# 809 — Usage statistics (opt-in)

| Field | Value |
|---|---|
| Status | Stage 1 done (counters, dictionary, report, Settings block, See what is sent); stage 2 done (event counters: failures, rates, network kind, Auto switches, newcomers, panel kind); stage 3 done in the app (consent, ID, sending, Delete my data); released in v2.27.0-rc.3 |
| Date | 2026-12-12 |
| Related tasks | 395 (first-run question about the update check), 390 (install channel) |
| Owner decision | 2026-12-12, in discussion: consent only; through the VPN; two switches; a local summary sent at most once a day; a generated ID for unique users; features sent as numbers; details in "Owner decisions" below |

## Problem

The only audience figures are GitHub download counters. They do not say how
many people actually use L×Box, on which versions, from which store, which
features are on, and what breaks. Google Play and F-Droid installs are not
visible at all.

The app sends nothing about itself today, and says so in public: the privacy
policy, the store description and the README promise "no analytics, no
telemetry". Most users are in Russia, where the fact of using a VPN client is
itself sensitive.

## Owner decisions (verbatim, 2026-12-12)

- «только с согласия, только через включённый VPN. принято.»
- «настройки простые: 1. разрешить анонимную статистику использования (дать
  политику) 2. отправлять только через vpn»
- «статистика должна накапливаться, локально усредняться, отправляться не чаще
  раза в сутки, если не отправилась накапливаться далее.»
- «мы должны знать количество уникальных пользователей так что id генерировать
  надо»
- «% времени суток как включен впн, сколько запусков, функции с последней
  отправки, частота действий (не количество) усредненное на сутки»
- «галочка снимается если только прокси (явно)»
- «я предлагаю всем функциям дать номера (их сотни могут быть) и передавать
  номерами f1:2,f2:30»
- Improvements: «из первой группы беру все 3 из второй 2,3,4,5» — days in the
  report, failures, install month and the Play cross-check are in; the server
  keeps no sender address, values are coarsened, the ID has a lifetime and a
  delete button, the local file stays out of backups and dumps. **Not taken:**
  checking that the report really left through the server.
- Subscription domain hash: not collected («да» to "number of subscriptions,
  no domain hash").
- «как будет сервер хранить это следующий этап» — the server is a separate task.

## Owner decisions on the question window (verbatim, 2026-12-13)

They replace the earlier Skip / Share question and the rule "the word
anonymous is not used" for the question window.

- «очень плохой вопрос — отпугивающий. в других приложениях галка стоит,
  кнопка ок, в лучшем случае есть описание куда пойти выключить. И никто не
  пишет в ппапе че собираем, просто анонимные данные для улучшения приложения»
- «при снятии галки надо красный блок — типа эти данные критически важны для
  развития приложения и понасточщему анонимны, полный спиок данных смотри тут»
- «типа ставя галку вы поможете развивать проект»
- to the line about turning it off: «any time»
- «а можем сделать для юзеров гитхаба — по умолчанию стоит и для плея, а для
  fdroid не стоит»; on the mockup with this rule: «да, запускай».

## Solution

### What the person sees

**Settings.** A new block **Usage statistics**:

```
Usage statistics

[ ] Share usage statistics
    Once a day: app version, Android version, language, which features
    are on and what failed. A random ID, not linked to you.
    Privacy policy

[✓] Send only through the VPN or proxy
    Never send from your real address.

    See what is sent
    Last sent: 14 Dec, 09:12
    Delete my data
```

- **Share usage statistics** — off until the person answers the one-time
  question or turns it on here, for every install channel.
- **Send only through the VPN or proxy** — on by default; greyed out while the first
  switch is off.
- **Privacy policy** opens the policy section about statistics.
- **See what is sent** opens a screen with the report that would be sent now:
  first the phone language and region (**Phone language**, **Phone region**,
  each only when the report has it), then decoded by the dictionary
  (`Auto groups, Fastest: 1`), below it the exact JSON. Available with the first switch off too: it shows what the
  first report would carry, built from the last 2 days; nothing is sent.
- **Last sent** — a line under **See what is sent** with the day and time the
  last report or registration was accepted by the server, in the phone's time
  zone and the interface language: `Last sent: 14 Dec, 09:12`. **Not sent
  yet** until the first one is accepted. Turning the first switch off and
  **Delete my data** do not clear it.
- **Delete my data** — asks the server to delete everything stored under the
  current ID, then erases the local ID and the accumulated data. Confirmation:
  **Delete the statistics sent from this device?** [Cancel] [Delete]. If the
  request cannot be sent now: **Could not reach the server. Try again with the
  VPN on.**

**One-time question.** New installs see it at first run, after the question
about the update check; people who update see it once at the first launch of
the new version.

```
Help improve L×Box

L×Box sends anonymous usage data to help improve the app. You can turn
it off any time in App Settings → General.

[✓] Share anonymous usage statistics

                                                              [OK]
```

The box starts ticked on every install channel except `fdroid` (that is
`github` and `play`; an APK installed by hand resolves as `github`) and
unticked for `fdroid`. While it is unticked a red block (error colours of the
theme) shows under it: **This data is critically important for the
development of the app and is truly anonymous. By keeping the box ticked you
help the project grow.** (for `fdroid`: **…By ticking the box you help the
project grow.**) and the link **See the full list of what is sent**, which
opens the "See what is sent" screen. OK applies the box; Back or a tap outside
leaves statistics off whatever the box shows. All three count as the answer.

The question window calls the data anonymous (owner, 2026-12-13). The Settings
block and the privacy policy keep the exact description with the random ID,
and Google Play's Data safety still declares it as an identifier.

**Proxy-only mode.** There is no tunnel; the report goes through the app's
own local proxy, that is through the selected server, so the real address is
not shown. The switch works the same in every mode and lives only in Settings
(owner, 2026-12-12: «да, галка работает тогда остается только в настройках»).

### When a report is sent

- At most one report per 24 hours — or less often when the server asks: its
  answers `200`, `429` and `503` carry `next`, a whole number of days 1…7.
  After `200` the next report goes no earlier than `next` days later; no field
  or a value outside 1…7 means one day. This lets the server lower its load
  without a new app release; accuracy is not lost — the days of the period are
  marked in `act` and the 30-day window stays (owner, 2026-12-13: «да»; «можно
  поставить будет хоть раз в 1 неделю и так сэкономить статистику и нагрузку»).
- Only when **Share usage statistics** is on.
- With **Send only through the VPN or proxy** on: only while the tunnel is up,
  or, in proxy-only mode, while the local proxy is running — then through it. "Up" is
  the tunnel state; the app does not check which path the request takes. A
  person's own rule (Cloudflare direct, default route direct, L×Box excluded
  from the tunnel) can send it past the server — accepted by the owner.
- With it off: any time there is a network.
- Not at the moment of connecting: a random delay of 5–60 minutes after the
  conditions are first met.
- A failed send changes nothing locally: the data keeps accumulating and the
  next attempt is made no earlier than a day later (or `next` days, when the
  answer has it). This covers every answer except `200`, `400` and `413`,
  including unknown codes (500, 502, 520, 403) and Cloudflare's own error page
  with a non-JSON body. Only when there was no answer at all (network error,
  timeout) the retry is no earlier than an hour later. Why: with the server
  closed for a day, hourly retries from 10 thousand installs would exhaust
  the account's daily request limit (owner, 2026-12-13: «да»).
- Accumulation ceiling: 30 days. Older days fall out of the window.
- A report covers whole local days only: `to` is yesterday. Today stays in the
  new period.
- A successful send clears the accumulated period.
- No whole day counted yet — nothing is sent: the server refuses a report
  without `from` / `to` / `days` / `act` with `400`.
- The server's answers, as deployed: `200 {"ok":true,"next":N}` — accepted;
  `200 {"ok":true,"stop":true}` — remote stop, the report is not recorded:
  the app turns statistics off, erases the ID and the accumulated period and
  does not turn it on by itself again; `503 {"ok":false,"next":N}` — a pause
  (also the intake ceiling, the spent budget of new IDs, a database failure):
  keep accumulating, come back in N days; `429 {"ok":false,"next":N,"newid":1}`
  — the per-ID limit or an ID with someone else's marks. The server accepts
  `to` no older than three days before today (UTC) and not in the future; a
  phone clock more than three days off gets `400` and the period is dropped.
- Server answers: `400` and `413` — the period is dropped (the report is
  malformed and will never pass); `429`, `503`, any other code and a network error — keep
  accumulating and try later, as above; "stop" — see Remote stop. Paths `/v1/report` and
  `/v1/delete`; the host is fixed in the server spec.
- No field name and no value in a report contains the words "vpn" or "proxy":
  the names end up in the server's code, which Cloudflare scans.

- **Remote stop** (owner: «да»). The server may answer "stop": the app turns
  **Share usage statistics** off, erases the ID, cuts the counters back to the
  last 2 days, and
  sends nothing until the person turns the switch on again. The server can
  only stop the sending, never start it.
- **Every build sends** (owner: «нет, все»): official, debug and rebuilt from
  source alike. Test devices and other people's builds are part of the figures.
- **Workspaces** (owner: «да»; «по рабочим пространствам могут отличаться так
  что по ситуации»). Settings are read from the workspace active at the
  moment of counting; if the person switched workspaces during the period,
  a `flag` is 1 when it was on in any of them, a `choice` and a `bucket` take
  the latest value.
- **No second question when the dictionary grows** (owner: «нет» to asking
  again for a new kind of data). The question and the policy describe the
  data in general words; new entries appear with new versions without asking.

### The report

One HTTPS `POST` with a JSON body to the statistics server (host is set in the
server task). No cookies; `User-Agent` as in the update check.

```json
{"p":"m","id":"7f3c9a52-…","v":"2.27.0","ch":"github","sdk":35,"lang":"ru",
 "sys_lang":"ru","region":"RU","inst":"2026-09",
 "from":"2026-12-10","to":"2026-12-12","days":3,"active_days":2,"act":"101",
 "on_share":0.6,"starts_per_day":2.3,
 "f":{"1":1,"10":1,"401":1,"950":0.6,"954":0,"955":5,"1100":0.3}}
```

| Field | Meaning | Coarsening |
|---|---|---|
| `p` | product: `m` — L×Box (mobile), `d` — the desktop launcher. One protocol for both; each product has its own dictionary of numbers (owner, 2026-12-13: «M … mobile … и D, desktop … протокол общий, но свой набор фич») | — |
| `id` | random UUID, see "The ID" | — |
| `v` | app version | — |
| `ch` | install channel: `github`, `play`, `fdroid` | — |
| `sdk` | Android API level | — |
| `lang` | interface language | — |
| `sys_lang` | language set in the phone settings (owner, 2026-12-13: «да добавлять»): the first system locale, not the app's own language; `^[a-z]{2,3}$`; absent when missing or malformed | language subtag only |
| `region` | region set in the phone settings, from the same locale (owner, 2026-12-13: «это берем»); `^([A-Z]{2}\|[0-9]{3})$`; absent when the locale has none or it is malformed | — |
| `inst` | date of the first install (from the system's install time): `YYYY-MM-DD` while fewer than 30 days have passed to the last day of the report (`to`), then `YYYY-MM` | day in the first 30 days, then month |
| `from`, `to` | first and last local calendar day of the period | date, no time, no zone |
| `days` | days in the period | — |
| `active_days` | days on which the VPN was on at all | — |
| `act` | one mark per day of the period, from `from` to `to`: `1` — the VPN was on that day, `0` — it was not; lets the server count live users per day, week and month exactly when a report is late | — |
| `on_share` | average share of the day with the VPN on | step 0.05 |
| `starts_per_day` | VPN starts per day, average | one decimal |
| `f` | features, actions and failures by dictionary number | per entry type |

Never in a report: server addresses, IPs, domains, subscription URLs or their
hashes, tags and names, rules' values, SSIDs, package names, keys, `x-hwid`,
exact times, the location. The country is not determined by the SIM, the
mobile network, the time zone or the address; the only place-related value is
`region`, taken from the phone settings.

### The dictionary of numbers

One file per product, read by that product and by the server. A number is
written with the product letter wherever people read it — `M414`, `D12`; in
the report the keys of `f` are bare numbers, the product is in `p`. An entry
may name its twin in the other product (`same`), so that the two can be
compared later. Each entry:
number, name for the "See what is sent" screen, type, allowed values, default,
and the app version the number first appeared in (the server needs it to
count "share of people with it on" only among versions that know the number).

Rules:
1. A number is given once and forever. A removed entry stays in the file as
   retired; its number is never reused. A test guards uniqueness and that no
   retired number comes back.
2. Values are numbers only. Variants are coded by a table in the entry
   (`vpn`=0, `proxy`=1, `both`=2). A list (presets, protocols) is one entry per
   element with 0/1.
3. Only values that differ from the entry's default are sent. The version `v`
   tells the server which dictionary the client knows; a missing number means
   "default".
4. Anything the person typed is never a value: it becomes "custom" or a count.
5. Upper bounds: a `rate` is at most 1000 per day (a larger value is sent as
   1000); "servers in total" is at most 50001 ("more than 50,000"). The server
   drops anything above.
6. The dictionary lives in the app as a machine-readable JSON file; the table
   in the feature docs is built from it, the server reads the same file.

Entry types:

| Type | What it is | Sent as |
|---|---|---|
| `flag` | on/off; on when it was on at least once in the period | 1 or 0 — sent when it differs from the entry's default, so turning off something that is on by default is sent as 0 |
| `choice` | one of a fixed list; the latest value in the period | variant code |
| `bucket` | a count of things the person has | the lower bound of the bucket: 0, 1, 2 (=2–5), 6 (=6–20), 21 (=21+); an entry may name its own buckets |
| `rate` | how often something happened, per day, averaged over the period | one decimal |
| `share` | a share of time, 0–1 | step 0.05 |
| `level` | share of a settings group changed from the defaults | 0, 20, 50, 70, 100 |

Number ranges: 1–999 settings and features, 1000–1999 failures, 2000–2999
one-off actions.

The full table, one row per number:
[the dictionary](../features/034-USAGE_STATISTICS/FUNCTIONS/dictionary.md).

**First set.** The settings and features below are visible from data already
saved. The period figures (`active_days`, `on_share`, `starts_per_day`) and
all failures need new counters in the VPN service and the app — that is part
of this task. Final numbers are fixed in the dictionary file at implementation.

| Area | Entries |
|---|---|
| Auto groups | groups created by the person, per mode (Fastest, Load balance, Hold, Failover) — `bucket` each |
| WARP | WARP account exists; WARP+; MASQUE account exists; MASQUE servers — `flag`/`bucket` |
| Tailscale | Tailscale servers `bucket`; exit node used; accept routes |
| WireGuard | WireGuard servers `bucket`; AmneziaWG servers `bucket` |
| Per-app | Tunnel apps mode (`off`/`allow`/`deny`); apps in that list — buckets 1–5, 6–20, 21–50, more; rules with an app condition `bucket`; apps named across those rules — same app buckets (owner, 2026-12-12: «пользуется ли роутингом по приложениям и как интенсивно») |
| Rule sets | own srs rules `bucket` |
| Presets | one `flag` per preset of the template, except the one that is always on (Traffic Processing) — for it a `level`: the share of its settings changed from the defaults (owner, 2026-12-13) |
| Rules | own rules built in the form `bucket`; own rules written as JSON `bucket` (owner, 2026-12-12: «да»); one `flag` per condition kind in use, the kinds only the form offers included (source ports, process names and paths — owner, 2026-12-13) |
| DNS | default DNS server (template list or "custom"); own DNS servers `bucket` |
| Servers | servers in total, subscriptions' servers included — own buckets: up to 10, 11–100, 101–1000, then in steps of 1000 (1001–2000, 2001–3000, …), sent as the lower bound like every bucket (owner, 2026-12-12: «и далее шагом в тыщу»); one `flag` per protocol present; subscriptions `bucket`; single servers `bucket`; chains, folders, link groups `bucket` |
| Subscriptions | auto-update on; format of the answer per kind present (links, sing-box JSON, Xray JSON, Clash, WireGuard file — owner, 2026-12-13: «да, добавляй») — `flag` each; public test list in use |
| Anti-DPI | TLS Fragment; Record Fragment; Mixed-case SNI |
| Mode | VPN / proxy / both; IPv6 on; background mode |
| App | Workspaces `bucket`; Automation API on; automation commands received per day `rate`; AI assistant control on; assistant calls per day `rate`; Debug API on; Debug API requests per day `rate` (owner, 2026-12-13: «пользуются ли Debug API») (owner, 2026-12-12: «да»; only the rate, no command contents, no sender app) |

**Level of change in fine settings** (owner, 2026-12-12: «я бы писал уровень
изменения, типа поменял от стандартных — 0, поменял до 20%, 50%, 70%, 100%»).
Fine settings are not sent one by one. For each settings group one entry: the
share of the group's settings that differ from the default — sent as 0, 20,
50, 70 or 100 (rounded up to the nearest level; 0 only when nothing is
changed).

| Where | Groups, one entry each |
|---|---|
| VPN settings | General, Network, Auto proxy, DNS, TUN, VPN mode, DPI bypass, Sniff guard, WireGuard, QUIC, Optimization (memory limit, keep the VPN on exit, allow VPN bypass, root redirect) |
| App settings | General, Appearance, Subscriptions, Automation, Diagnostics |

A group's list of settings is fixed in the dictionary; a setting that already
has its own entry above still counts in its group.

**Failures** (1000+, all `rate`): VPN start failed, one entry per cause from a
fixed list (no network, the core refused the config, start timed out, VPN
permission revoked, no location permission for Wi-Fi rules, other — owner, 2026-12-12: «да»); tunnel stopped by itself;
subscription update failed; config build failed; app crash. Only the kind and
the rate — no texts, no addresses.

**How it works for people** (owner, 2026-12-12: «все берем»; all need new
counters, part of this task):

| Entry | Type |
|---|---|
| Share of VPN time on Wi-Fi and on mobile data | share, step 0.05 |
| Every failure also split by Wi-Fi / mobile data | `rate` |
| Auto switches the server, times per day | `rate` |
| Share of servers that do not answer the check | `choice`: few, about half, almost all |
| Device kind: phone, tablet, TV | `choice` |
| Memory of the device | `bucket`: up to 2 GB, 3–4, 5–8, more |
| Battery restriction lifted for L×Box | `flag` |
| System "Always-on VPN" is on | `flag` |
| Where the first server came from: free WARP, subscription, pasted link, public list, other — sent once, in the first report after the first connection | `choice` |
| Days from install to the first connection: same day, 1–3, 4–7, longer — sent once, in the same report | `choice` |

**Second set** (needs new marks in the code, separate step after the first is
accepted): recognising WARP servers by the Cloudflare peer key; one-off actions
(speed test, backup export, transfer, diagnostics) as `rate`; background
subscription update passes; manual pick versus Auto.

**Panel type** (first set). A guess by marks in the answer's headers, one `flag` per
kind present among the person's subscriptions: `3x-ui`, `Remnawave`,
`Marzban family` (Marzban and Marzneshin answer identically), `unknown`.
Read from the panels' sources on 2026-12-12:

| Kind | Mark | How dependable |
|---|---|---|
| 3x-ui | headers `Hide-Settings` or `Routing-Enable` | the best of the three; a seller's proxy can strip them |
| Remnawave | header `subscription-refill-date` | specific, but present only when the user has a refill date; sellers can add and remove any header |
| Marzban family | quoted `content-disposition` file name together with `support-url` and `profile-web-page-url` | weak |
| unknown | none of the above | — |

There is no mark that belongs to one panel for certain, so the figure is an
estimate with a large `unknown` share, good for "which panels are common", not
for exact shares. Not verified on live answers: no saved real answer with
headers was found; checking it takes one real subscription per panel. Only the
kind is sent — never a header value.

### The ID

- A random UUID v4, created when **Share usage statistics** is turned on.
  Not `x-hwid`, not derived from the device.
- Erased when the switch is turned off and on **Delete my data**; a new one is
  created at the next turn-on.
- **Stable** (owner, 2026-12-13: «идентификатор надо чтобы не часто менялся и
  не менялся при обновлении — это важно т.к. будет защита от наплыва подделок
  работать»). The ID survives an app update, a restart of the phone, a change
  of the active workspace, a settings restore from backup and clearing the
  cache. It changes only in the cases listed here: the switch turned off,
  **Delete my data**, the app's data cleared or the app reinstalled, and the
  12-month replacement and a replacement asked by the server. The server limits how many new IDs it accepts per day,
  so every needless new ID costs a real person a place in that budget.
- Replaced by a new one 12 months after creation (owner, 2026-12-13:
  «согласен»).
- **Replaced when the server asks** (owner, 2026-12-13: «пусть сервер
  статистики в ответе научится требовать перегенерации id»). Any JSON answer
  of the server may carry `"newid": 1`. The app then erases the ID and creates
  a new one before the next report; the counters and the period are kept.
  After `200` the report is accepted and only the next one goes with the new
  ID; after a refusal the same period goes again with the new ID, at the usual
  time of the next attempt. The app obeys at most once per report: there is no
  immediate resend, so a server that keeps asking gets one new ID per attempt,
  never a burst. The 12-month term is counted from the new ID's creation.
  The first report with an ID created on the server's request carries
  `"re": 1`, so that the server does not count it as a new person; the mark
  does not name the old ID. In the week and the month of a replacement the
  person is counted twice — under the old ID and the new one. One person over two years
  counts as two; daily, weekly and monthly figures are not affected.

### What stays on the phone

- One separate file with the ID, the counters of the current period and the
  date of the last successful send.
- Not part of the backup, the transfer to another device, or the dump sent to
  support.
- **The counters always run** (owner, 2026-12-13: «суточные счетчики крутиться
  и набираться всегда должны, если стата выключена — очищаться по прошествии
  2х суток … галку поставили, а данные за 2 суток уже есть»). With **Share
  usage statistics** off the app keeps only the last 2 days: anything older is
  erased. Nothing leaves the phone while the switch is off.
- When the switch is turned on, the first report already covers those 2 days.
- With the switch on, the window is the 30 days named above.
- When the switch is turned off, the ID is erased and the counters are cut
  back to the last 2 days.

### What the server must do (contract for the server task)

- Does not store or log the address a report came from (it is the address of
  the person's VPN server). Request logs for this endpoint are off.
- Rejects unknown numbers and values outside an entry's allowed range.
- Deletes everything under an ID on a delete request.
- A report for a period the server already has from the same ID replaces the
  earlier one, it is not added.
- Keeping (owner: «срок анонимных данных (дистилята в отчете) — не ограничен,
  а точные данные — назовем»): the counters distilled from reports, with no
  ID, are kept without a limit; reports with the ID are kept for a term that
  is named in the server task and in the privacy policy.
- Storage, counters, dashboards — the server task.

### Texts and declarations that change

- Privacy policy (EN, RU): a section "Usage statistics" — asked once at first
  run (box ticked on every channel except F-Droid, unticked for F-Droid); the
  counters are kept on the device for 2 days even while it is off and never
  leave it until the statistics are on; what
  is sent, the ID and its lifetime, how to see and delete it, where it goes;
  the line "No analytics, telemetry or crash reporting services" is replaced by
  "No third-party analytics, advertising or crash reporting SDKs" plus how
  the one-time question works per channel.
- Store description (EN, RU) and README: "no analytics / no telemetry" →
  "no third-party analytics; optional usage statistics", with the per-channel
  default of the question.
- Google Play, Data safety (filled by the owner in the console): Device or
  other IDs; App info and performance → Diagnostics; App activity → App
  interactions. Collected, not shared, optional, purpose Analytics, encrypted
  in transit, deletion on request available. Category names to be re-read on
  the live form when filling it.
- F-Droid: no build difference (the APK is compared byte for byte, so it has
  no channel define; the channel is detected at runtime from the installing
  app, the F-Droid client). In the F-Droid
  build the box is unticked and statistics stay off until the person turns
  them on — the documented exemption from the "Tracking" mark; the final word
  is the maintainer's.

## Risks and edge cases

- **People who never connected are invisible.** A report leaves only with the
  VPN on, so "installed and never connected" cannot be counted here; a rough
  estimate is downloads against new IDs per month.

- **Only people who agree are counted.** The share of those who agree is
  estimated from Google Play: active devices in Play Console against reports
  with `ch=play`.
- **Direct path with the VPN on** — see "When a report is sent"; accepted.
- **Phone clock changed / day skipped.** Days are local calendar days; a
  period longer than 30 days is cut to the last 30; a clock set back never
  produces a negative period — the period restarts.
- **App killed while the VPN runs.** VPN time and starts are counted by the
  VPN service, not by the window.
- **Two reports in a day** (reinstall, cleared data): the server task decides
  how to count; the client guarantees one per 24 hours per install.
- **Forged reports.** The endpoint is public. The dictionary's types and
  ranges let the server drop impossible values; rate limits are the server task.
- **The statistics host is public.** It is written in the open source and seen
  from outside when a report leaves directly, so a neutral name hides nothing
  (owner, 2026-12-13). The only protection is sending through the VPN or proxy.
- **Installed apps are never looked at for statistics.** Whether Tasker or
  MacroDroid is installed is not collected (owner, 2026-12-12: «да, не
  берём»): Google treats the list of installed apps as sensitive data, and the
  privacy policy promises it stays on the device.
- **Not covered:** the launcher; a service for VPN sellers (reports per
  subscription at the seller's initiative) — separate topics.

## Verification

1. Fresh install: the question appears once after the update-check question;
   With the box unticked OK gives way to two buttons, **No, thanks** and the
   highlighted **OK, send** (it turns statistics on).
   Back, a tap outside, and No, thanks leave both the switch and
   the network silent (no request to the statistics host in a capture over
   24 h of use); the box starts ticked on every channel except F-Droid,
   unticked for F-Droid.
2. Update from the previous version: the question appears once; the answer is
   remembered.
3. Share on, VPN on: one report within 5–60 minutes, the next no earlier than
   24 h later; its body equals what **See what is sent** showed.
4. Share on, VPN off, "only through the VPN" on: nothing is sent for 3 days;
   after the VPN is turned on one report arrives with `days: 3` and the right
   `active_days`.
5. Server unreachable: no data lost, the next report covers the whole period.
6. Proxy-only mode, proxy running: the report leaves through the local proxy
   (seen in the core's connections as going out through the selected server);
   proxy stopped: nothing is sent.
7. With Share off the counters run and hold no more than the last 2 days
   (checked after 4 days of use); turning Share on sends a first report that
   covers those 2 days. Turning Share off erases the ID and cuts the counters
   to 2 days; turning it on creates a new
   ID.
8. **Delete my data** sends the request and erases local data.
9. The file is absent from a backup, a transfer and a support dump.
10. Dictionary test: unique numbers, retired numbers not reused, every entry
    has type, allowed values and the version it appeared in; a report built
    from default settings carries no settings entries (entries with no
    default — device kind, memory, the "sent once" pair — are still there).
11. No report ever contains a string from the person's settings (test with
    marker values in servers, rules, subscriptions, SSIDs).

## Order of work

**Stage 1 — before the server exists** (owner, 2026-12-13: «запускай
исполнителя, пока собираете статистику за 2 дня, чтобы она во внутреннем
хранилище уже была. Делай интерфейс, галочка «Отправлять статистику» пока
недоступна, пока сервера нету. То есть все подготавливай. Формат JSON»):

- the dictionary as a JSON file in the app;
- the counters in internal storage with the 2-day window: the period figures
  (days with the VPN on, share of the day, starts) and every entry read from
  saved settings; entries that need new counters (failures, Wi-Fi / mobile
  data, Auto switches, first server, rates) come with stage 2;
- the report built as JSON exactly as it would be sent;
- the Settings block, with both switches greyed out, and **See what is sent**
  working on real local data:

```
Usage statistics

[ ] Share usage statistics                               (greyed out)
    Not available yet. L×Box keeps counters for the last 2 days on this
    device; nothing is sent.

[✓] Send only through the VPN or proxy                   (greyed out)

    See what is sent
```

- no one-time question, no **Delete my data**, no network code: nothing can
  leave the device in this stage;
- the privacy policy gets the line about counters kept on the device.

**Stage 2** — the remaining counters. **Stage 3** — sending, the question,
**Delete my data**, the remote stop; released only when the server works.


The statistics server is made first (owner, 2026-12-13: «конечно мы сначала
сервер статистики сделаем»). The question and the switches appear only in a
version released when the server already accepts reports, and first in a beta
version: the question is asked once and must not be spent on a dead address.

## Stage 1 — what was done

Nothing is sent: no network code for statistics exists in this stage.

**Where it lives**

- Dictionary: `app/assets/usage_stats/dictionary.m.json` (`p: m`, `format: 1`,
  172 entries; each has `n`, `name`, `type`, `values` with English labels and
  Russian ones for the docs, `default` or `send: always/once`, `source`,
  `queue`, `since` + `planned`, `same: null`; machine `key` for presets,
  condition kinds and protocols; `settings` for the template groups 900–909;
  `step`/`max` for "servers in total"). Model and loader:
  `app/lib/services/usage_stats/usage_dictionary.dart`. The doc tables are
  rebuilt from it by `app/tool/usage_stats/dictionary_tables.dart`
  (`--check` to compare): only the table rows and the three total lines are
  written, the prose between tables stays hand-written. The run over the
  current `dictionary.md` / `dictionary.ru.md` gives no difference.
- Counters: the VPN service writes a journal
  (`android/.../vpn/UsageJournal.kt`, hooked into `BoxService.setStatus`
  `Started`/`Stopped`, `onDestroy` and the one-minute watchdog tick) into
  `noBackupFilesDir/usage_stats/`: `sessions.log` — start (`s`), stop (`e`)
  and continued-from-the-window-border (`c`) marks with wall and monotonic
  time; `alive` — the last minute mark of a running tunnel. The service is the
  only writer and trims the journal to today plus the 2 previous local days on
  every start and stop, at the first minute mark after midnight and when its
  process starts (`BoxApplication`); a start after a killed process first closes the
  dangling session at the last alive mark of the same run. The window reduces
  the journal by local day (`usage_counters.dart`): duration by the monotonic
  clock (a clock set back never gives a negative period; after a reboot the
  wall delta, not below zero), split at local midnights, capped at 86 400 s a
  day; days after today are ignored. The app writes one more file there,
  `since` — the moment counting began (first launch of this version).
- Snapshot of features from saved settings: `usage_features.dart` (pure
  function over the settings document of the active workspace; subscription
  servers come from the live subscription list when the home screen has
  loaded it).
- Subscription response format (701–704, 706, 707): `usage_formats.dart`. The
  subscription list forgets the format of an answer once it is parsed, so it
  is remembered on every successful update — a network refresh, a file
  subscription being added, a new source through Edit source — in
  `usage_stats/sub_formats.json` next to the counters (`noBackupFilesDir`,
  outside the settings, the backup, the transfer, the dump and the launcher
  contract). The file maps the subscription ID (a random UUID) to a format
  code: `uri` (a list of links, a `vpn://` link too), `singbox`, `xray`,
  `wg` (a WireGuard file — counted in 706 together with single servers and
  folder members from such a file), `ovpn` (an OpenVPN profile, 707),
  `clash`. Nothing else: no address, no
  name, no response headers. A successful answer of an unknown form removes
  the subscription's record. Clash is the one format remembered on a failed
  update: the app does not read it, the answer (JSON with `proxies`, or YAML
  with `proxies:` / `proxy-groups:` / `proxy-providers:` at a line start)
  gives no servers and the update stays failed — only the code is written,
  the subscription behaves as before. Any other failed update leaves the
  record as it was. The write is not awaited and swallows any
  error, so it can neither fail nor delay an update; writes go through one
  queue, so subscriptions updated at once do not lose each other's records.
  A subscription not updated since this version has no format and does not
  count; the format is never guessed from stored servers. The report counts
  only subscriptions of the active workspace's list. The file keeps only
  records of subscriptions that exist now: the current list plus the lists
  of the saved workspaces (the current workspace's own slot is skipped — it
  may lag behind the scene). This one cleanup runs on every write and when
  the report is built, so deleting a subscription, deleting a whole
  workspace and restoring a backup over the lists all drop the records of
  the subscriptions that are gone. The record being written is kept even if
  its subscription is not saved yet; while a workspace switch is half done,
  or a list cannot be read, nothing is cleaned.
- Public test servers list (705): 1 when a subscription address equals a list
  of the public servers manifest already loaded by the app. Statistics never
  fetches the manifest, and the Get Public Test Servers picker is turned off
  in this version, so the manifest is never loaded and 705 is 0 for everyone
  (stays so until the picker is turned back on).
- Device (954–957): `usage_device.dart` asks Android through one method of
  the VPN plugin channel, `getUsageDeviceFacts`, when the report is built (on
  the See what is sent screen), not at app start. What the system does not
  give leaves no key, and the entry is not sent at all:
  - kind (954): TV by `UI_MODE_TYPE_TELEVISION` or `FEATURE_LEANBACK` (the
    same test as the window's), tablet from a smallest width of 600 dp
    (`Configuration.smallestScreenWidthDp`), otherwise phone; every version;
  - memory (955): `ActivityManager.MemoryInfo.advertisedMem` (the nominal
    size, Android 14 / API 34+,
    <https://developer.android.com/reference/android/app/ActivityManager.MemoryInfo#advertisedMem>),
    below that `totalMem` (memory left after the kernel, so a bit under the
    nominal size); whole GB rounded up, then the dictionary bucket;
  - battery restriction lifted (956):
    `PowerManager.isIgnoringBatteryOptimizations` (API 23+, every supported
    version, <https://developer.android.com/reference/android/os/PowerManager#isIgnoringBatteryOptimizations(java.lang.String)>);
  - system Always-on VPN (957): `VpnService.isAlwaysOn()` (Android 10 / API
    29+, <https://developer.android.com/reference/android/net/VpnService#isAlwaysOn()>),
    asked of an unbound instance in the window process. The system answers
    `true` only to the app that owns the running VPN, so with the tunnel off
    it reads `false` whatever the setting. The value is therefore read only
    while L×Box's own VPN network is up — `NetworkCapabilities.getOwnerUid()`
    (API 29+, <https://developer.android.com/reference/android/net/NetworkCapabilities#getOwnerUid()>)
    gives the UID only to the VPN's owner. The entry has no default
    (`send: when_read`): 1 or 0 goes only when read that way; with the
    tunnel off, in proxy-only mode and on Android 7–9 (no public way to read
    it) it is not sent at all. "Block connections without VPN"
    (`isLockdownEnabled`) has no dictionary entry and is not read.
- Report: `usage_report.dart`; screen data: `usage_stats_service.dart`;
  screen: `app/lib/screens/usage_stats_screen.dart`; Settings block: App
  settings → General, after Updates.

**Decisions at the forks**

- "2 days": the file keeps today plus 2 whole previous days; the report
  covers whole days only (`to` = yesterday), so the first report has 2 days.
  The day counting began (`since`) is not whole and is left out, so a new
  install shows "No full day counted yet" until the second day after install.
- `id` is left out of the report (not `null`): there is no ID until sharing
  can be turned on.
- With no whole day the report has no period fields (`from`, `to`, `days`,
  `active_days`, `act`, `on_share`, `starts_per_day`), only the product,
  version, channel, SDK, language, install month and `f`.
- A start of the service by the system (sticky restart) counts as a start.
  Proxy-only mode goes through the same service status, so "on" there means
  the local proxy runs.
- Dictionary names on the screen are English (from the JSON), as in the spec.
- Workspaces (850): 0 while only one workspace exists, otherwise the number
  of all workspaces.
- Default DNS (500): a value equal to `<tag>-dns` of a Tailscale, OpenVPN or
  OpenConnect server counts as a node's own DNS (30; tags are compared, never
  sent), any other non-template value as custom (99).
- x-hwid in the Subscriptions group (922) always counts as unchanged: it is
  generated at random, "changed" cannot be told.

**Not counted in this stage**

- Public test servers list (705): the picker is turned off, so it is 0.
- Every other `counter` entry (failures, Wi-Fi / mobile data, Auto switches,
  non-answering servers, first server, rates, panel kinds) — stage 2.

**Checked**

- Dart tests `app/test/services/usage_stats/`: dictionary guard (unique
  numbers in ranges, issued numbers never dropped, every entry complete, 172
  = rows of the doc table, doc tables equal the JSON render); reduction
  (4 simulated days → 2 whole days, midnight while running, clock set back,
  reboot, alive mark of another run, continued session, `since`); report
  (step 0.05, one decimal, rate ≤ 1000, servers ≤ 50001, bucket lower bounds,
  levels, flag on by default sent as 0, no `vpn`/`proxy` in the JSON, no
  settings entries after first-run seeding, marker strings in servers,
  subscriptions, folders, rules, JSON rules, DNS, per-app list, proxy
  credentials and typed variables never reach the report); isolation (backup,
  transfer and dump code does not know the counters or the formats file, a
  built backup does not carry them, the service writes into
  `noBackupFilesDir`); formats and device
  (`usage_formats_device_test.dart`: a refresh remembers the format, a failed
  one gives none except Clash (kept, the update still failed), a WireGuard
  file counts in 706, deleting the subscription removes the record, records
  of a deleted workspace and of lists replaced by a backup restore are
  cleaned, URL and name markers are in neither the file nor the report,
  memory buckets on their borders, phone / tablet / TV, a value the system
  did not give is not sent, Always-on read as off is sent as 0).
- Kotlin JVM test `UsageJournalTest` (window after 4 days, window border,
  killed session, reboot, a week idle) — `UsageJournal.kt` and the test
  compiled and run outside Gradle; the small hooks in `BoxService.kt` and
  `BoxApplication.kt` are compiled by CI only.
- Not checked on a device: the journal written by the running service; the
  device facts method (`VpnPlugin.kt`) is compiled by CI only.

## Stage 2 — what was done

Owner, 2026-12-13: «да, начинай». Nothing is sent; no network code.

**How it is stored**

- Event counters: one file per process, one writer each, in the same
  no-backup folder: `events.bg` — the VPN service process; `events.ui` — the
  window process (the window's own native code, and the Dart code of the
  window and of the background subscription pass, which hand an event to
  native code through one channel method and never wait for it). A line is
  `<local day> <number> <count>`. The writer keeps events in memory, writes
  them in its own thread (several events between writes go in one write),
  rewrites the file whole through a temporary file and a rename, and keeps
  today plus the window's past days (the same window as the journal; stage 3
  raises it); each process also trims its file when it starts, so old days
  go even without new events. Unreadable lines are dropped, so a broken file counts as empty
  and is overwritten. A count is one line at the place of the event, in
  `try`, not awaited.
- A failure is counted three times when the network is known: the entry
  (+0), and +1 on Wi-Fi or +2 on mobile data. The network is the one under the
  tunnel at that moment (the VPN network itself is skipped; the service with
  the tunnel up asks its own default-network monitor); other kinds and "no
  network" go into +0 only. A failure found later (a dead service process, a
  core crash) has no network kind.
- Latest values of the window (server pick, non-answering share, first
  server) — `state.ui`, `<key> <number>`, written by the window process.
- Newcomers: the window process writes `newbie` once at its first start in
  this version — `1` when the install was never updated (first install time
  equals last update time), else `0`; the service writes `first_start` once
  at the first tunnel start — `<time> <install time>` for a newcomer, `-`
  otherwise. Neither is trimmed by the window. Stage 3 marks the once report
  sent (`once_sent` in `state.ui`); after that 958/959 are never sent or
  re-determined.
- VPN time by network kind: the service journal gets marks `W`/`M`/`O`/`N`
  (Wi-Fi, mobile data, other, none) right after a start and when the kind
  under the tunnel changes (default-network callback; written only on a
  change, only while the tunnel is up and a session is open). Trimming carries the kind in
  force to the window border. 950/951 are the share of VPN time, not of the
  day; without VPN time nothing is sent.
- The report sums the event files over the whole days of the period and
  divides by the number of days (rate entries only).

**What is counted, and where (by meaning)**

| Entries | Where it is counted |
|---|---|
| 1010 core refused the config | the core's start call threw (any error of that call: the app does not tell a config error from a busy port or a locked cache file) |
| 1020 start timed out | the service's own start limit fired, or the window's limit for a start that did not connect (the window then force-stops the service, so the two do not both fire) |
| 1030 VPN permission | the system VPN consent was not given: refused in the dialog (window or quick start), or a start without a window (Debug API / automation, AI assistant) found no permission |
| 1040 other | core library did not load, empty config, no command server |
| 1050 no location permission | the config needs Wi-Fi state, the location permission is missing |
| 1100 tunnel stopped by itself | the core restart over its limit or refused on a running tunnel; the service process died with the tunnel up (found at the next start), except a phone restart (the boot moment differs), an app update and — on Android 11+ — a stop by the person in system settings, the process's own exit and a crash. Not counted: a stop command (button, notification, automation, tile), another VPN app taking the slot |
| 1200 subscription update failed | the two failure exits of one update attempt (zero servers parsed; any error) — manual, periodic and background alike; retries inside one attempt are one count |
| 1300 config build failed | the config builder failed (a dropped build of a stale workspace controller and a locked config are not failures) |
| 1400 app crash | an unhandled asynchronous Dart error of the window; a core panic of the previous service process (the core's crash file); a crash of the service process found in the system exit list (Android 11+) — one count per death |
| 952 Auto switches | the service compares two snapshots of the core's groups of the same tunnel (a groups stream it holds while the tunnel is up and the config has a Direction auto group; the core sends a snapshot after a group check): a Direction's auto group changed its server while the Direction pointed at it (Auto chosen) in both snapshots; with a server picked by hand the auto group switches idle and is not counted. Not counted either: the choice the core restores at a tunnel start or core restart, and every change until the group's first check round of that core session has ended (the urgent pick by the first answering node, then the pick once slow members answer — the first measured choice). Counted with the window closed and the screen off too; the same comparison sends the automation event `ACTIVE_NODE_CHANGED` with `reason=urltest` |
| 10 server pick | the window, at the same snapshot: the shown Direction's selection — its auto group (Auto), `direct-out` (direct), otherwise by hand; kept on change |
| 953 non-answering servers | the end of a finished mass check of a Direction: share of checked servers with no answer |
| 958 first server | the first add while the server list is empty: Get WARP / MASQUE (free WARP), a subscription address or file (subscription), a pasted text (pasted link), QR, file, the manual form (other); remembered at the first save |
| 959 days to the first connection | install time and the first tunnel start of a newcomer |
| 710 background passes | a background pass that starts updating |
| 852 automation commands | every intent command and every Tasker/Locale setting received |
| 854 AI assistant calls | every app function call |
| 856 Debug API requests | every request that passed the token check |
| 2000–2003 | speed test started; backup saved or shared; transfer sent and accepted; a diagnostics run started (URL check, network quality, STUN) |
| 720–723 panel kind | next to the subscription format, from the header names of a network update (file subscriptions and cached answers give none); only the panel code is kept |
| 110 WARP servers | from saved settings: WireGuard servers with the Cloudflare peer key; its source in the dictionary is now `settings` |

**Not counted, or counted as something else**

- 1000–1002 "no network": the app does not check the network before a start
  and the core does not name it as a cause; listed in `kUsageNotCounted`
  (`usage_dictionary.dart`) with the reason, so the entry is never sent.
  Such failures land in 1010 or 1040.
- 1010 also covers every other error of the core's start call; telling a
  config refusal apart would need the core's error kind.
- 1030 also counts a person who closes the consent dialog the first time.
- 1100 on Android 7–10: a stop by the person in system settings and a core
  exit after a panic cannot be told from a kill; they count.
- 10 is counted only while the window process is alive (it is the
  Direction shown on the main screen). 952 was too until 2.27.0-rc.3; now the
  service counts it.
- 958 "public list" (4): the public servers picker is off in this version, so
  it never happens.
- An uncaught Kotlin error of the window process and Flutter framework errors
  (layout and build errors, which do not stop the app) are not counted.

**Dictionary changes**

- 10, 110, 710, 2000–2003 moved from the second queue to the first
  (`since: 2.28.0`, planned), as they are now counted.
- 110: `source` `counter` → `settings`.
- Doc tables regenerated.

**Checked**

- Dart: `usage_events_test.dart` (window and whole days, rates with one
  decimal and ceiling, zero not sent, unreadable file, Wi-Fi / mobile split,
  VPN time by network kind over midnight and from the window border, sent
  once for newcomers only and never after `once_sent`, Auto switches, pick
  codes, non-answering share, marker strings in neither files nor report);
  `usage_panels_test.dart`; `usage_counters_guard_test.dart` (every counter
  entry is counted or listed); WARP in `usage_report_test.dart`; isolation
  test extended to the new files.
- Kotlin JVM (outside Gradle): `UsageJournalTest` (network marks, carry over
  the border, dangling session behind a mark), `UsageEventsTest` (merge,
  window, unreadable lines, local day, latest values).
- Not checked on a device: every native hook (service, window plugin,
  background pass channel, AppFunctions, receivers) is compiled by CI only.

## Stage 3 — what was done

**Where it lives**

- State file `no_backup/usage_stats/share.json` next to the counters
  (`app/lib/services/usage_stats/usage_identity.dart`): both switches, the
  ID and its creation time, the `re` mark, the last day already sent or
  dropped (`floor`), the last successful send, the next-attempt time, the
  random delay, "question asked", "stopped by the server", the last answer.
  Written through a temporary file and a rename, read from disk before every
  decision. The switches are here and not in the settings on purpose: the
  settings travel with a backup, a transfer and a workspace slot, so a
  restored backup would turn sharing on without consent and a workspace
  switch would ask again.
- 30-day window: while sharing is on the app writes a `window` file (`30`)
  in the same directory; `UsageJournal.kt` reads it on every write and keeps
  that many days, otherwise 2; the event files of stage 2 (`UsageEvents.kt`,
  written by both processes) take the same window from the file through
  `UsageJournal.windowDays`. The journal has one
  writer, so "the period is cleared" (accepted, 400/413) and "cut to 2 days"
  (off, Delete, stop) move `floor`; the window reduction starts after it.
- Sending: `usage_sender.dart` — the decision, the answers, the transport,
  Delete my data; the server is one constant `kUsageStatsServer`.
  The check runs on the window's events (open, return from the background,
  any tunnel state change) and on one window timer to the nearest stored due
  time. No alarm, no WorkManager, no service; with the window closed the
  check waits for the next opening. The background subscription pass is not
  used for it.
- The path: with "only through the VPN or proxy" on — tunnel status
  `connected` read right before the request; in proxy-only mode the request
  goes through the app's own inbound (`PROXY host:port`, `0.0.0.0` →
  `127.0.0.1`, login and password from the mode settings when auth is on);
  a SOCKS-only inbound cannot carry it, so nothing is sent. Otherwise
  `DIRECT` — with the tunnel up that is the app's ordinary traffic, which the
  tunnel takes. Off — `DIRECT` any time.
- Request: `dart:io` `HttpClient`, connect time-out 10 s, whole attempt
  20 s, no redirects, at most 4 KB of the answer read, `User-Agent` as in the
  update check, no cookies. Neither the ID nor the body is written to the
  app log.
- See what is sent builds the body by the same function as the send (window,
  `floor`, `id` and `re` included).
- Debug API: `GET /usage/state` (switches, `has_id`, never the ID; next
  attempt, last code and result), `POST /usage/send` (no random delay, other
  conditions apply; `?skip_wait=true` also lifts the next-attempt time).
- Settings block: `app_settings_screen/widgets/usage_stats_block.dart`;
  question: `home/usage_stats_prompt.dart`, the last step of the first-run
  sequence.

**Decisions at the forks**

- `re` is cleared only by an accepted summary: a `503` on the first summary
  with a new ID would otherwise count the person as new.
- A `200` whose body is not `{"ok":true,…}` (a captive portal page) is a
  refusal, not an acceptance.
- `400` / `413` — the next attempt no earlier than a day too.
- `"stop": true` is obeyed in any JSON answer.
- 12-month replacement carries no `re` (the spec ties `re` to the server's
  request only).
- The question is shown on every build, development ones included (the
  update question skips them).
- Delete my data is available only while an ID exists; with "only through the
  VPN or proxy" on and the tunnel down it is not sent; only an accepted answer
  erases anything.
- Turning sharing off shows a short message; turning it on — none.
- `/v1/delete` counts as done only on `200` with `{"ok":true}`; the server
  spec gives no answer form for it, nor for an ID already deleted.
- A clock set back: a next-attempt time more than 7 days ahead is not waited
  for, and a `floor` at today or later is ignored (the server replaces a
  period it already has from the same ID).
- The proxy login and password go through `addProxyCredentials`: the
  `PROXY user:pass@host:port` form passes them percent-encoded, unreadable
  for the proxy.
- Without the statistics file (no storage) the question is not asked: the
  answer could not be kept.

**Checked**

- `app/test/services/usage_stats/usage_sender_test.dart`: UUID v4; on/off
  (ID, window file, cut to 2 days); 12 months; every sending condition (off,
  delay 5–60 min not re-rolled, no tunnel re-rolls the delay, no whole day —
  no request, next attempt, send-now); every answer (`next` 1…7 and invalid
  values, 503, 429 + `newid`, 200 + `newid`, unknown codes and non-JSON, 200
  with a portal page, 400/413, no answer, stop); `re` in exactly one accepted
  summary; the switch turned off during the request; the next-attempt time
  written before the request; Delete accepted / no tunnel / no answer /
  refused / no ID; the question once, not after stop; the window (2 / 30 /
  `floor`); proxy path, SOCKS refused; the transport against a local server
  (4 KB cap, no redirects, nothing listening).
- `usage_state_isolation_test.dart`: backup, transfer, dump, workspaces and
  settings storage code never name the state; a built backup and the settings
  document do not carry the ID; the ID survives the settings files being
  replaced; the service reads the window file.

**Verification items:** 1–2 (question once, answer kept) — logic by test, the
dialog itself on the emulator; 3 (one report in 5–60 min, next after 24 h,
body equals See what is sent) — by test with a stand-in server, the live
server on the emulator; 4 (3 days without the tunnel → `days: 3`) — window by
test, the journal of the running service on the emulator; 5 — by test;
6 (proxy-only through the local proxy) — path by test, the connection on the
emulator; 7 — by test except the running journal; 8 — by test, the live delete
on the emulator; 9 — by test; 10–11 — stage 1 tests.

## Question window, 2026-12-13 — what was done

- `home/usage_stats_prompt.dart`: the window `UsageStatsPromptDialog` — title,
  one line with the way to turn it off, the box, the red block while it is
  unticked, one OK. The box starts from `InstallSourceResolver.current`:
  ticked for every channel except `fdroid`, unticked for `fdroid`. OK returns the box,
  Back and a tap outside return nothing; the "asked" mark is still written
  after the answer. The content scrolls on small screens and large fonts.
- The way to turn it off is named as the interface names it: the drawer item
  **App Settings**, tab **General** (the block lives in
  `app_settings_screen/widgets/usage_stats_block.dart`).
- Dictionaries: the old title and text of the question removed; **Skip**,
  **Share** and **See what is sent** stay, they are used elsewhere.

**Known exceptions**

- An APK downloaded by hand from the F-Droid website is installed by the
  system installer, not the F-Droid client; like every APK without the
  `LXBOX_DISTRIBUTION` define it then resolves as `github` and gets the box
  ticked.
- The **Share usage statistics** switch in Settings stays off for someone who
  has not answered the question yet; only the question window starts ticked.

**Checked**

- `app/test/screens/home/usage_stats_prompt_test.dart`: `github` and `play` —
  box ticked, no red block, OK turns statistics on; unticking shows the red
  block, ticking hides it, OK unticked leaves statistics off and marks the
  question asked; Back and a tap outside leave statistics off and mark it
  asked; `fdroid` — box unticked, red block at once with the "By ticking"
  wording, OK leaves statistics off, ticking and OK turns them on; a screen
  pushed over the window and closed keeps the box as it was; 320×480 at
  double text size shows no overflow; not shown again once answered.

## Phone language and region, 2026-12-13 — what was done

Owner, 2026-12-13, verbatim: on adding the phone language as a separate
field — «да добавлять, а страну можем понимать?»; on the region from the
phone settings (ru-RU, en-DE, fa-IR) — «это берем»; on taking the region
from the phone settings together with the language — «да».

- Two header fields after `lang`: `sys_lang` and `region` (see the table in
  "The report"). A missing or malformed value leaves the key out; never `null`
  or an empty string.
- Source (`UsageLocale.kt`, answered by `getUsageDeviceFacts` as `sysLang`
  and `sysRegion`): the first system locale, not the app's. The app sets its
  own language through `LocaleManager.applicationLocales` (Android 13+), and
  then `Locale.getDefault()`, `LocaleList.getDefault()`, the app's
  configuration and Flutter's `PlatformDispatcher` give the app language.
  So on Android 13+ — `LocaleManager.getSystemLocales()` (the system list
  without the per-app override); below 13 there is no per-app language in
  the system and the app does not change the default locale itself —
  `Resources.getSystem().configuration.locales`. Language: the first subtag of
  `toLanguageTag()` (modern codes `he`, `id`, `yi` instead of `iw`, `in`,
  `ji`), `und` dropped; region: `Locale.country`. Script, variant and
  extensions are never taken. SIM, mobile network, time zone and location are
  not read.
- Format is checked twice: in Kotlin and in Dart (`usageSystemLocale`,
  `usage_device.dart`): language `^[a-z]{2,3}$`, region
  `^([A-Z]{2}|[0-9]{3})$`.
- The device facts are read once per report: the same answer gives the
  device entries (954–957) and the header fields.
- **See what is sent**: two lines above the dictionary decoding,
  **Phone language — ru** and **Phone region — RU** (RU: «Язык телефона»,
  «Регион телефона»), each only when the report has the field. The screen had
  no lines for the other header fields; the JSON below shows them as before.
- The privacy policy (EN, RU) names the language and region from the phone
  settings and says the country is not determined from the SIM, the network
  or the address.

**Checked**

- `app/test/services/usage_stats/usage_formats_device_test.dart`: both fields
  in the header right after `lang`; `lang` and `sys_lang` differ when the
  interface language differs from the phone's; no region — no key; no answer
  — no keys; malformed values (`RU`, `ru_RU`, `und`, `RUS`, `4190`, non-strings
  and others) — no key; `419` accepted.
- `app/android/app/src/test/kotlin/com/leadaxe/lxbox/vpn/UsageLocaleTest.kt`:
  language and region of `ru-RU`, `fil-PH`, `es-419`; no region for `fa`;
  script, variant and extensions dropped; `iw`/`in` go out as `he`/`id`;
  root, `und` and malformed locales give nothing. Run by CI.
- Not checked on a device: the system locale on Android 13+ with an app
  language different from the phone's (App Settings → Appearance → Language),
  to be looked at in the JSON of See what is sent.

## Unresolved / follow-up

- Filled in by the author, not by the owner: the 30-day ceiling, the 5–60
  minute delay, the one-hour retry after no answer, the buckets, the
  number ranges. Dropping the word "anonymous" was reversed by the owner for
  the question window on 2026-12-13.

- Server on Cloudflare Workers: host, storage, counters, dashboard, delete.
- Second set of dictionary entries.
- The launcher.
- A service for VPN sellers.
- A public page with the summary figures (owner: «потом сделаем»).

## Install date to the day — what was done

Owner, 2026-12-13: «ну надо писать как давно установлено первый раз приложения,
не версия а именно всего, если менее месяца то с точностью до дня, если более
то с точностью до месяца».

- `inst` keeps its name. `usageInstallMark` (`usage_report.dart`): fewer than
  30 days from the install day to the last day of the report (`to`) —
  `YYYY-MM-DD`, otherwise `YYYY-MM`. Counting from `to` makes a resend of the
  same report carry the same value. With no whole days in the report (the
  preview on the install day) the age is counted from today.
- The source did not change: the system's first-install time, which updates do
  not move.
- The server counts "new" by this date, not by a new ID; `re` stays for the
  flood guard only.

## Revision: first registration and the windowless check, 2026-12-13

Owner, 2026-12-13 ~19:20: «мне кажется, что при первом выходе в VPN он должен
сразу же пойти клиент и представиться на сервер, сказать, что вот я новенький,
новая регистрация. А то, получается, это какая-то лажа ждать еще черт знает
сколько». The registration leaves at once, without the random delay.

**Problem.** A new install reached the server only on the third day: the day
of the first launch is not a whole day, and a report goes only for whole past
days. Whoever connected once and never opened the window again was never
counted — the "is it time" check lived in the window only.

**Registration — a report without days.**
- Same address `/v1/report`, same header and `f` as "See what is sent" shows
  on the install day; the seven period fields (`from`, `to`, `days`,
  `active_days`, `act`, `on_share`, `starts_per_day`) are absent.
- Leaves when all hold: consent is on; there is a path (same path rules as a
  report); there is no whole day for a regular report; nothing with this ID has
  been settled yet (state field `reg`); the ID was not issued by the server's
  `newid` (`re`) — a replaced ID waits for its regular report, or the server
  would count the same person as new.
- At once: no random 5–60-minute delay. The next-attempt time is honoured as
  for a regular report.
- `200`: registration settled; next attempt after `next` days (no field — one
  day); the sent-through day (`floor`) does not move. `newid` is handled as
  before, and no registration follows it (`re`).
- `400`, `413`: settled, never repeated (an older server does not know this
  body).
- No answer: retry no earlier than an hour; `429`, `503`, other codes: no
  earlier than `next` days, exactly as a regular report (decision of
  2026-12-13 on the daily request limit; open question to the owner whether a
  registration should retry hourly on `429`/`503`).
- Switch off and on, "Delete my data" → new ID → registration possible again.
  Any settled regular report also marks it settled. A person who agrees later
  and already has whole days sends a regular report; no registration.
- 958/959 ("sent once") are marked sent (`once_sent` in `state.ui`) only after
  a `200` to a regular report whose `f` carried them. Not after a
  registration: the server does not store a registration's `f`.

**The check without the window.**
- Window alive: on open, return from background, every tunnel state change,
  right after consent, and by the window timer. A check asked for while
  another runs is not dropped: it runs once more after it.
- Window closed: the background update job (the same job and engine as the
  windowless subscription update, no new service) also wakes for statistics.
  The window and each check hand Android one statistics due time and whether
  it needs the tunnel. The hourly job starts the engine when subscriptions or
  statistics are due; for statistics that need the tunnel it first reads the
  tunnel journal (`sessions.log`/`alive`) and does nothing when the tunnel is
  down. The subscription part of the pass runs only when subscriptions are
  due, exactly as before.
- The VPN service, when the tunnel comes up, asks for a one-off run of the same
  job about ten seconds later, as a rule within a minute (the one-off job has a
  one-minute deadline; a run at the deadline with no network is left to the
  hourly job), when statistics are on
  (`window` marker present). Started by a tile, autostart, always-on or
  automation, the registration leaves without the window.
- Due time: off or stopped — none; a pending next-attempt time or delay — that
  time; otherwise now, except when the registration is settled and there are
  no whole days yet — the next local midnight.
- The engine builds the same body as the window: it reads the install channel,
  the app language, the device facts and the subscription nodes the same way.
- After an app update, until the window is opened once, the engine does not
  start (unchanged rule of the background job): statistics wait for the
  window too.

**No two sends at once.** The window and the windowless engine are two Dart
isolates in one process (`:ui`), so the in-isolate "running" flag does not
cover both. Each check takes a claim held by the `BackgroundUpdate` Kotlin
object (main thread of `:ui`, so taking it is atomic) and releases it at the
end; a claim is dropped after two minutes and when the windowless pass ends.
A check that does not get the claim returns "busy". Inside the claim the state
file is read from disk, and the next-attempt time is written before the
request. Only `:ui` sends: the service in `:bg` only asks for the job.

**`state.ui` writer.** Only Kotlin `UsageState.put` in `:ui` writes it, on one
single-thread executor; the window and the windowless engine both reach it
through the `usageState` channel method. The once-sent mark goes the same way.

**Acceptance remarks, 2026-12-13 (4ad020ca6).**
- Proxy-only on SOCKS with "only through the tunnel": the statistics due time
  handed to Android is "never" — no hourly or tunnel-up engine starts for
  nothing; the window recomputes on its next check.
- 705: the public lists are compared against a copy of the repository
  manifest (`kUsagePublicListSources`, a test keeps it equal) plus the loaded
  manifest — no longer 0 when the (closed) screen was not opened.
- A registration answered by something that is not the server (502/520, not
  JSON) retries in an hour; the server's `429`/`503` wait `next` days.
- A state file of an older version (no `reg` key) counts as registered only
  when a send accepted or dropped by the server is not older than the
  current ID (a switch turned off and on before the update leaves the new ID
  unregistered); the key is now always written.
- Saving the VPN mode or the proxy protocol recomputes the background due
  time at once (leaving SOCKS no longer waits for the next window event).
- The once-sent mark is answered after the file is written, and the sender
  awaits it: the windowless engine does not close before the write.
- The body-equals-screen test runs the real screen builder and the real send
  builder.
- Known limit: the tunnel journal's "alive" mark may be older than three
  minutes in deep sleep; an hourly wake then skips, the send moves, not lost.

**Send path by the running tunnel (81c94d2a1 and the fix after it).** The
proxy kind, address, port and login come from the running kernel config —
the window and the windowless pass ask `:bg` the same way (a large answer
travels as a transfer file); the service answers through the window's client
when the window is present, otherwise through a one-off kernel client closed
right after the call (only while the command server is open — the same rule
as the window's client — and with a 5-second limit) — else from the config file the service starts with,
else from the saved settings. Only the `inbounds` array is parsed (the key
must be followed by a colon; a slice with neither `tun` nor `mixed-in` falls
back to the full parse). The kernel config is not cached between checks: a
core reload does not always change the tunnel state, so a cached copy could
go stale without a signal. The config is
read only while statistics are on and a due time would otherwise be handed to
the background job.

**Debug API.** `GET /usage/state` gains `registered` (settled for this ID)
and `registration_due`; `POST /usage/send` may answer `check: registration`.

**Done (9c7aa3a4a, e82c7f695).** Statistics tests 116 → 146, all pass;
`flutter analyze` clean on the touched folders. Kotlin (job, claim, kick from
the service, shared device facts and installer) is not compiled locally — CI
builds it; the device path is checked by the emulator scenario. The live
server accepts the registration body (coordinator, 2026-12-13).

## Revision: the time of the last send in Settings, 2026-12-14

Owner, 2026-12-14: «хочу видеть это на телефоне, и думаю всего добавить одну
строку под «See what is sent», например «Last sent: 14 Dec, 09:12» и «Not sent
yet», пока ничего не уходило».

**Problem.** The Settings block did not say when the last report left; the
time was only in the Debug API (`last_sent`), that is from a computer.

**Done.** **See what is sent** in the Settings block has a second line:
`Last sent: 14 Dec, 09:12` — the stored time of the last accepted report or
registration (the same value as `last_sent` in the Debug API), in the phone's
time zone, month name in the interface language; **Not sent yet** while there
is none. The sender and the stored state are not touched: the line survives
turning statistics off and **Delete my data**, as the stored time does. The
block reads the state when it opens, so a send that happens while Settings is
on screen shows after reopening. Russian and Chinese translations added.

Not run, by the owner's word: no tests, no emulator.

## Revision: the random delay survives a disconnect, the job wakes for it, 2026-12-19

Owner, 2026-12-19, on «Отдаю оба исправления исполнителю в таком виде, без
добавки случайных минут — согласны?»: «да, делай два исправления».

**Problem.** Of 57 beta devices, 19 sent the registration and then went
silent; people who keep the VPN on for short stretches got their first regular
report days late. Two causes in the code:
1. Every check without a path (tunnel connecting, down, restarting) erased the
   random 5–60-minute delay, and the next check with the tunnel rolled a new
   one. With sessions shorter than the delay the report never left.
2. Without the window nothing woke the app at the delay's end. The VPN service
   asks for a run only when the tunnel comes up; the hourly job sent only while
   the journal's "alive" mark was younger than three minutes, and that mark is
   written by a coroutine timer that stops while the phone sleeps.

**Fix 1 — the delay is rolled once per send.**
- Rolled at the first check with a path when a regular report is due; stored
  until the report is sent.
- A check without a path leaves it alone.
- Due and a path — the request goes in that same check, without a new delay
  (no extra random minutes after an expired delay, by the owner's word).
- Erased as before: just before the request, when there is nothing to send
  (no whole day and the registration is done), on turning statistics off and
  on **Delete my data**.
- A stored delay more than 60 minutes ahead (the clock was set back) is
  invalid and is rolled again — the erasing on a missing path used to heal
  this case.

**Fix 2 — the background job wakes at the due time.**
- When the app hands a future due time to Android, Android also gets a one-off
  job for that moment (own job id, needs a network, survives a reboot);
  posting a new time replaces it, "no due time" removes it. The same due time
  posted again does not repost the job. A pass started by this job is a
  statistics pass, as one started by the tunnel kick; the job's own pass does
  not repost it while it runs (that would stop the pass) — the new time is
  applied when the pass ends.
- "The tunnel is up" for the job (with **Send only through the VPN or
  proxy**): the tunnel journal has an open session started in this boot, and
  the app's VPN-service process is running. No freshness of the "alive" mark.
  Not the system's VPN flag: proxy-only mode has no system VPN, and the flag is
  also set by another app's VPN. The final word on the path stays with the
  check itself. With the tunnel off the job does not start the app's engine
  for statistics.
- Kept: the due time is stored in the job's file and the one-off job is
  re-posted from it whenever the jobs are ensured (every due time the app
  posts); after an app update the job still waits until the window is opened
  once.
- External limit: in Android's deep sleep (Doze) a job runs only in the
  system's maintenance windows, so "at the due time" means "at the first
  window after it".

**Verification.** `usage_sender_test.dart`: the delay survives a check without
a path and the report leaves at it; the delay expires while the tunnel is down
— the report leaves at the first check with the tunnel; a far-future delay is
rolled again; the due time handed to Android keeps the stored delay. Kotlin is
built by CI; the device path is not run in this revision.

## Revision: Don't send while roaming, 2026-12-22

**Owner's decision (verbatim, 2026-12-22):** «лучше с галкой по умолчанию
включенной — не отправлять в роуминге».

**What the person sees.**
- A new switch **Don't send while roaming** (RU «Не отправлять в роуминге»):
  in the one-time question under the main box (greyed out while the main box
  is unticked) and in App Settings → General right after **Send only through
  the VPN or proxy** (greyed out while sharing is off), with the subtitle
  **Wait for a network that is not roaming.** (RU «Ждать сеть не в роуминге.»)
- On by default, also for people who had statistics on before it appeared: a
  missing value counts as on.

**Behaviour.**
- Stored next to **Send only through the VPN or proxy** in the statistics file
  (`no_roaming`), not in the settings; the Debug API state shows it.
- With the switch on, a check on a roaming network sends nothing and writes
  nothing: collected days, the random delay, the next-attempt time and the
  registration stay as they were; the next check on a network that is not
  roaming sends as usual.
- Roaming is Android's view of the active network (no "not roaming"
  capability). With the VPN on, the network under the VPN counts: the phone is
  roaming only if every underlying network with internet is roaming.
- The background job: the one-off job at the due time and the tunnel kick ask
  Android for a network that is not roaming; the due-time job also checks
  roaming itself when it wakes (Android starts it at the deadline without the
  network condition) and, while roaming, is reposted to wait for a network
  that is not roaming, without a deadline. The hourly job shared with
  subscriptions is unchanged.
- With the switch off nothing changes against the earlier behaviour.
- The usage feature flags are not extended: the neighbouring statistics
  switches are not reported there either.

**Verification.** `usage_sender_test.dart`: roaming with the switch on — no
send, delay and next-attempt time kept, the background gets "not roaming";
off roaming — sent; switch off — sent while roaming; a file without the key
reads as on. `usage_stats_prompt_test.dart`: the box is ticked by default,
greyed out with the main box unticked, its state is saved on OK. Kotlin is
built by CI; the device path (emulator `gsm data roaming`) is handed to the
emulator session.

## Revision: processor time and the China preset, 2026-12-29

**Owner's decisions (2026-12-29, relayed by the project manager).** Processor
time is counted; per day in total: «а можно еще сколько всего тратит в
сутки?»; the interface apart: «только погашенный не все. может интерфейс жрет
мы же не знаем». Battery per cent is declined.

**Entries.** 960 — the VPN service, seconds per hour with the tunnel on and the
screen off; 961 — window and service together, minutes per day; 962 — the
window alone, seconds per hour while it is on the screen (the service is left
out, or a download through the VPN would look like a hungry interface); 415 —
the preset China internet segment. Without a value there is no entry, never a
zero.

**Behaviour.** `UsageCpu.kt`: each process counts itself
(`Process.getElapsedCpuTime`), segments close at the "alive" mark, at screen on
and off, at start and stop of the tunnel, at show and hide of the window. The
service's lines go under the "alive" mark in the same write. The averages —
`usage_cpu.dart`; rules in
[local-counters.md](../features/034-USAGE_STATISTICS/FUNCTIONS/local-counters.md).

**Verification.** `UsageCpuTest.kt`: a segment over midnight, a new process
(phone restart, new version), a moved clock, broken lines. `usage_cpu_test.dart`:
the partial first day, the minimums, no counter — no entry.
