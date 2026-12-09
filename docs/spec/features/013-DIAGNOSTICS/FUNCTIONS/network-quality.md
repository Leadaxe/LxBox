[English](network-quality.md) · [Русский](network-quality.ru.md)

# Network Quality — speed, responsiveness under load and idle latency through the running core

| Field | Value |
|-------|-------|
| Feature | [013-DIAGNOSTICS](../FEATURE.md) |
| Promises | P28 |
| State | ✅ written from code, 2026-12-09 |

## What it does

Answers "the VPN is on, but the network feels slow": the Network Quality tab
in Diagnostics runs the core's network quality test and shows download and
upload speed, responsiveness under load (RPM) and idle latency. By default
the test takes the path of ordinary traffic, by the routing rules; a node
in Through sends it through that node.

## Parameters

| Control | Value |
|---------|-------|
| Config | combo box with the address of the test server's config; ▾ lists Apple (default) and Cloudflare; an own address is accepted if it is `http://` or `https://` with a host, otherwise "Enter an http:// or https:// address" |
| Through | `Core: routing rules` (default) or a node of the group selected on Home; the list has a search field |
| Duration | up to 20 s; the caption under Through says so ("noticeable on mobile data") |

The ready configs come from the diagnostics targets file shared with the
desktop launcher.

## Inputs / Outputs

**Inputs:** the controls above, VPN state; progress and result of the core
test (phase, numbers, accuracy of each number, error).

**Outputs:**

| What is visible | When |
|-----------------|------|
| "Measuring idle latency…" / "Measuring download…" / "Measuring upload…" and the numbers measured so far | while the test runs; a number still at 0 is not shown |
| Download speed, Upload speed (`N Mbps`, from 1000 Mbps `N Gbps`, one decimal), Download RPM, Upload RPM | the result; shown even when the core gave 0 |
| Idle latency `N ms` | the result, if the core measured it |
| `low accuracy` next to a number | the result, the core marked that number's accuracy as low |
| "Through <node>" / "Through Core: routing rules" | under the result |
| The core's error text, in red | the test failed |
| "Start VPN to run a check" | the VPN is off; Run is disabled |
| History block | after the first run |

## Rules and invariants

- Runs only with the VPN on, in the running core; one run at a time.
- Run turns into Stop while the test runs. Stop, the VPN going down and
  leaving the Diagnostics screen end the test; a stopped test is not an
  error.
- `Core: routing rules` runs the test with an empty tag: the core routes it
  as ordinary traffic. RPM by the routing rules is lower than through a node
  and is not comparable with it.
- A chosen node that has left the Home group is replaced by the group's
  active node.
- Changing Config or Through clears the shown result.
- **History:** the last 20 runs (result, error or "Stopped") with time,
  path and `↓ speed · ↑ speed`; a run with a `low accuracy` number is
  marked as a warning. A tap shows that run's result and parameters with
  "Saved result from <time>", without a new run. History lives in memory
  until the app restarts.

## Boundaries

- Latency and download/upload speed against a chosen speed test server,
  without RPM — [speed test](../../009-NODE_HEALTH/FUNCTIONS/speed-test.md).
- The test server and the measurement method belong to the core; the app
  passes the config address, the tag and the duration and draws the numbers.
- Through lists only the nodes of the group selected on Home.

## Revisions

| # | Revision | Status | Summary |
|---|----------|--------|---------|
| 1 | [778](../../../tasks/778-network-quality-test.md) | Released v2.26.2 | Network Quality tab: core test through a node or by the routing rules, ready configs, history of runs |
| 2 | [785](../../../tasks/785-core-lx44.md) | Released v2.26.2 | Core in which the test with an empty tag follows the routing rules |
| 3 | [793](../../../tasks/793-node-picker-search.md) | Released v2.26.3 | Search in the Through list |
