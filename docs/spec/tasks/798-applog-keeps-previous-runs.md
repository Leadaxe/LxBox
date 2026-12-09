# 798 — The saved app log keeps warnings of previous runs

| Field | Value |
|---|---|
| Status | Done — emulator verified; released in v2.26.4 |
| Date | 2026-12-08 |
| Related tasks | [028](028-persistent-applog.md), [043F](043F-applog-per-source-quotas/spec.md), [797](797-stale-config-start-loop.md) |

## Problem

`applog.txt` and `corelog.txt` are described as a ring buffer of 200 lines /
64 KB of warnings and errors (`docs/STORAGE.md`). In fact a file held only
the last app run that wrote a warning: the first warning of a new run
rewrote the file without the lines of earlier runs. Found while checking 797
on the emulator: the Lock config warnings of two runs disappeared from the
file after a third run wrote its own warnings. A log sent after a few
restarts loses the cause of the problem.

## Diagnosis

`AppLog._writePersistent` rebuilds the file from the in-memory buffer and
skips entries marked `fromPreviousSession`. Keeping them in that loop is not
enough: the in-memory buffer (1000 app / 500 core entries of every level)
evicts the previous-run entries under the noise of the current run.

## Solution

`AppLog` keeps the lines read from the file at start in a separate list per
source, apart from the in-memory buffer. Each write puts the warnings and
errors of this run first (newest first), then the lines of earlier runs, up
to the existing limits; the oldest lines of earlier runs go first. `clear` /
`clearSource` empty that list as well. The file format, limits and the
Debug screen are unchanged.

## Verification

- Unit test `test/services/app_log_persist_across_runs_test.dart`: a new
  warning is appended to the lines of a previous run; 1100 debug lines that
  evict them from memory do not remove them from the file; at 200 lines the
  oldest previous lines go first; `clear` empties them. Passes locally.
- Emulator (build-fast of 2534be1f2): three cold runs in a row each left
  their WARNING in `applog.txt`, and lines of still earlier runs stayed;
  Debug → Log marks them as previous session. Clear empties `applog.txt` and
  `corelog.txt`; after a restart only new lines appear.
- CI bundle: an earlier test that logs a warning inside `fakeAsync` left
  `_persistWriting` raised for the rest of the run; `resetForTesting` clears
  it (test included).
