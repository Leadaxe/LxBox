[English](group-check-status.md) · [Русский](group-check-status.ru.md)

# Group check status — pings, penalties and the check timer of an auto group

The screen of an auto group shows what the core knows about it right now: the
ping and the penalties of each member, the node in use, when the group was
last checked and when the next check comes.

| Field | Value |
|------|----------|
| Feature | [006-DETOUR_AND_BALANCE](../FEATURE.md) |
| Promises | P13 |
| State | ✍ draft, 2026-12-07; owner's design accepted 2026-12-07 |

## What it does

Main screen → tap an auto node (the Direction's Auto, an auto-select node, an
auto group) → its screen, Overview tab. While the tunnel is up, the rows under
Mode show the live state of the group. The desktop launcher shows the same in
the node window of the group.

```
Mode        Fastest node
Last check  2 min ago
Next check  in 1 min
Members     5  ▸            (collapsed, as before)
  ● Netherlands #64                 167 ms
    Switzerland #7                  182 ms
    France #33     ⚠ 3 penalties    210 ms   (row in the error colour)
    Romania #83      1 penalty      232 ms
```

## Rows

| Row | Value | Shown |
|---|---|---|
| Last check | "Never" before the first check; "just now" under 5 s; "N s ago" under a minute; "N min ago" under an hour; "Nh ago" | tunnel up, core gave the status |
| Next check | "in N s" under a minute; "in N min"; "Checking…" while a check runs, "Checking… · forced" for a forced one, "Checking… · urgent switch" when it moved the selection urgently; while any "Checking…" shows, a small spinner follows the text and disappears when the check ends; "Overdue" when the due time passed more than 30 s ago and no check runs | tunnel up, core gave the status; hidden while "Last check" is "Never" and no check runs |
| Members | as before: count, collapsed; expanding lists the members | always |

The next check is `last_check_time + interval_seconds`. When it is late, the
app does not know when it comes (the core paused with the screen off, a group
idle for `idle_timeout` or off the active path, a tick skipped right after an
urgent check — the core reports none of these), so the row says "Overdue" and
gives no time.

After the core wakes (background mode Always: the screen comes on; Lazy: Doze
ends) the app asks the core for the manual check of every overdue Fastest group
(not hold) that carries traffic (it is in the chain of a connection the core
holds: open, or closed within the last 5 min). Hold, balancer and
failover are left alone: the manual check clears penalties and reselects with
force.

In hold the core moves `last_check_time` on the scheduled check of the held
node too. In hold the last check is the later of `last_check_time` and the
held node's test time: with the current core the two agree, and the rule keeps
the row right if `last_check_time` lags behind the node's test.

## Member row

| Element | Rule |
|---|---|
| ● | the core's current selection (`selected`); fastest, hold and failover. Balancer keeps its ✓ "in the pool" mark, manual groups keep the radio |
| Ping | the core's last test of the member: "N ms" in the usual latency colours; nothing when the core has no result. The core erases the result of a failed test, so a member that stopped answering shows nothing; "ERR" in the error colour (as in the main list) appears only for a result with a test time and no delay, which core lx.51 does not send. A test older than two intervals is dimmed (in hold only the held node is tested) |
| Penalties | "1 penalty" / "N penalties", only when above 0; from 3 the node is bad: "⚠" before the count and the row in the error colour |

Penalties exist only in fastest and hold; failover and balancer show pings
and the check times only.

## Live updates

- The screen polls `GetGroup(tag)` every 2 s while it is open (any tab), the
  tunnel is up and the app is in the foreground; the times tick every second
  between polls.
- Leaving the screen, sending the app to the background or stopping the
  tunnel stops the polling.
- No status (tunnel down, the group is not in the running core, a core
  without the fields): the check rows and penalties are hidden, the members
  come from the config, no pings.

## Launcher

Node window of a group, section "Group members (N)": "Last check" and "Next
check" rows after "Test interval", same texts and rules; penalties between the
member name and its delay, a bad member highlighted. Data from
`GroupDetailSource.GroupDetail` polled every 2 s while the window is open;
the Clash transport has no such source and shows no block. Times of a remote
daemon in the future (clock skew) read as "just now".

## Invariants

- Membership of every list comes from `GetGroup` or the config, never from the
  lean group list (at most 10 items per group).
- Penalties and the check state are read only from `GetGroup`.
- UI strings are English; ru / zh through the catalog.

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 1 | [795](../../../tasks/795-core-lx51-group-status.md) | In progress | first version: check rows, member ping and penalties, polling `GetGroup` |
