# 800 — Current speed on the home traffic bar and on Statistics

| Field | Value |
|---|---|
| Status | Done — emulator-verified 2026-12-09 (2.26.3-dev.34, 360 dp and 411 dp); released in v2.26.4 |
| Date | 2026-12-08 |
| Related specs | [012-LIVE_STATE / connection-status](../features/012-LIVE_STATE/FUNCTIONS/connection-status.md), [012-LIVE_STATE / traffic-statistics](../features/012-LIVE_STATE/FUNCTIONS/traffic-statistics.md) |
| Issue | [#235](https://github.com/Leadaxe/LxBox/issues/235) |

## Problem

The app shows only the volume transferred during the session. Seeing how fast
traffic goes right now takes a separate app; Android does not show it either.
On the Statistics summary card the values are set in 16 bold, and long ones
(`13.42 GB`, `612.4 MB`) run into each other on a 360 dp screen.

## Diagnosis

The core already sends the session totals (`uplinkTotal` / `downlinkTotal`) in
the status stream, every 0.5 s on the home screen and every 0.1 s while
Statistics is open. Speed is the change of the totals over time; it costs no
extra polling and no new request to the core. In the background the status
stream sleeps on purpose (battery), so speed is shown only on screens that
already receive it.

## Solution (owner decisions 2026-12-08, mockup accepted)

**Home traffic bar**

- Two modes of the ↑ / ↓ chips: volume (as now, the default) and speed
  (`128.0 KB/s`; `0 B/s` when idle).
- A short tap on the ↑ / ↓ chips switches the mode; the choice is saved and
  survives a restart. A long press on the bar opens Statistics (it used to be a
  tap).
- Owner decision 2026-12-13: a short tap on the right part of the bar — the
  connection counters, the recording indicator, the time and the empty space
  between them, everything to the right of ↓ — opens Statistics again, as it
  did before this task. Only the left part (↑ / ↓) switches the mode.
- The long-press hints on the two connection counters are removed: the long
  press now belongs to the whole bar.
- The font of the bar does not change.

**Statistics summary card**

- Upload and Download show the speed in the large line and the session volume
  under it, small and grey. No switch here: both numbers are visible.
- Value font 16 → 14, icons 24 → 20; Connections and LxBox keep their content,
  with the same smaller font.

**Speed calculation**

- Speed = change of the session total / elapsed time, over a window of at
  least 1 s (the home bar is redrawn at most once per second anyway).
- A sample with a gap over 3 s (the stream slept in the background) is not
  shown as speed: the window restarts. A total that went down (new core
  session) gives 0, not a negative value.

**Not done (owner decisions)**

- Speed in the notification: it needs the status stream in the background and
  a notification update every second — battery cost.
- Volume per node: not needed, the overall speed is enough.

## Implementation

- `SpeedMeter` (`app/lib/services/speed_meter.dart`) — the window / gap /
  reset rules above; one instance in `HomeController` (fed at the 1 s traffic
  emit) and one in the Statistics screen (fed by the 0.1 s stream).
- `TrafficSnapshot.uploadSpeed` / `downloadSpeed`; Debug API `traffic.up_speed`
  / `traffic.down_speed`.
- The bar mode — storage key `home_show_speed` (app settings, travels in the
  backup).
- The two removed hints were dropped from the ru / zh dictionaries.

## Verification

- Unit test of the speed calculation (window, gap, reset).
- Emulator: the bar switches by tap, opens Statistics by long press, the mode
  survives an app restart; Statistics shows speed and volume without overlap.
- Widget test (2026-12-13): a tap on ↑ / ↓ switches the mode and opens
  nothing; a tap on either connection counter or the empty right part opens
  Statistics; a long press on ↑ / ↓ opens Statistics.

**Emulator result (2026-12-09).** All steps passed. On 360 dp the first
layout let a long Download speed crowd the Upload column; the summary now uses
four equal columns and a long value scales down. Not reproduced: both speeds
long at once (the built-in speed test loads one direction at a time).
