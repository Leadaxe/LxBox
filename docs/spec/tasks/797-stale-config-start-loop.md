# 797 — Start loop after an update when the config cannot be rebuilt

| Field | Value |
|---|---|
| Status | Done — emulator verified; released in v2.26.4 |
| Date | 2026-12-08 |
| Related tasks | [768](768-rebuild-config-after-app-update.md), [107](107-lazy-persist-stale-read-race.md), 037 (config lock, Debug API) |
| Issue | [#246](https://github.com/Leadaxe/LxBox/issues/246) |

## Problem

After an app update (2.26.2, Pixel 10) every Start, pressed in the open
window, ends with the alert "L×Box was updated. Open the app once to finish
the update — the VPN starts then." The window is already open; the text is
false and the VPN never starts.

## Diagnosis

- The service refuses a config whose version stamp
  (`files/singbox_config.version`) belongs to another app version
  (`BoxService.startSingbox`, task 768). The stamp is written only when the
  window saves a rebuilt config (`ConfigFile.write`).
- On a cold start the stale stamp raises `configDirty`, bootstrap goes to the
  rebuild branch, but `SubscriptionController.generateConfig()` returns null.
  The author's log: `update: deferred start skipped — config still dirty`,
  `bootstrap … (rebuild 0 ms)`, no `saveParsedConfig ENTER`.
- Start in the window tries the rebuild again; on failure it starts with the
  saved config by design (task 107: "start with the old config, the banner
  stays"). The service sees the old stamp and refuses with the update text.
  The comment in `BoxService.kt` that the window never starts a stale config
  is wrong.
- `generateConfig()` returns null in two cases, and neither leaves a trace in
  the exported log (it keeps WARNING/ERROR from previous sessions and no INFO):
  1. **Lock config (debug)** is on (Debug API, task 037): early exit with an
     INFO line; `lastError` stays null, so Start shows nothing at all.
     "rebuild 0 ms" points to this case.
  2. An exception in `_generate`: `lastError` is set and Start shows
     "Config rebuild failed: …", but nothing is written to the log.
- The two cases cannot be told apart from the author's log. The emulator
  (develop 3bede182c, stale stamp written by hand, cold start) reproduces
  the loop with Lock config on: `rebuild 0 ms`, the INFO skip line on every
  rebuild, no `saveParsedConfig ENTER`, no "Config rebuild failed" snackbar,
  every Start stops with the update text, the stamp stays old. With the lock
  off the cold start rebuilds, the stamp becomes current and the deferred
  start brings the VPN up.

## Solution

1. **Log.** `generateConfig()` writes WARNING when it skips because the config
   is locked, and ERROR with the error text when the build fails. Each text is
   written once per process run (repeats of the same text are skipped), so the
   persistent log is not flooded by the many rebuild triggers.
2. **One check before every start from the window.** `HomeController`'s common
   start path (`_startInternal`: Start button, automation, Debug API
   `start-vpn`, the core reject guard) asks the native side whether the saved
   config is from another app version. If it is:
   - **config locked:** the pinned config is started as task 037 intends. The
     window re-saves the same config text through the existing `saveConfig`,
     which writes the current stamp; WARNING in the log. If the new core
     rejects the pinned config, the user sees the core's own error.
   - **not locked (the rebuild failed):** the VPN is not started; the user
     sees `VPN not started: the config is from the previous app version and
     could not be rebuilt`, right after the existing `Config rebuild failed:
     <reason>` snackbar of Start. ERROR in the log, next to the build error
     from step 1.
   Start on the home screen with the config locked and settings changed
   (`configDirty`) shows `Config locked (Debug API): started without rebuild`
   — after an update and in any other case, since the lock skipped the rebuild
   silently before.
3. **Deferred start after an update** (bootstrap, task 768): with the config
   locked the start proceeds after step 2 re-stamps the config, instead of
   being skipped as "still dirty".
4. **Unlocking** (settings switch and Debug API `PUT /settings/config_locked`
   with `false`) raises `configDirty`, so the window rebuilds the config with
   the current version. Without this a re-stamped old config would survive the
   unlock until some unrelated change.
5. The alert text in `BoxService` stays: it is correct for a start from the
   tile, autostart or Intent API before the window opened. The wrong comment
   is fixed.

Out of scope: a start through Debug API `start-vpn-headless` goes straight to
the service and keeps the current behavior.

## Owner decisions (2026-12-08)

- Locked config after an update: start the pinned config, as above.
- The fix goes into 2.26.4.
- The User guide gets the symptom in "Common problems".

## Risks and edge cases

- Re-saving the same text through `saveConfig` notifies `:bg`
  (`configSaved`); the text is unchanged, so nothing is reloaded.
- A failed rebuild with a stamp of the current version keeps the task 107
  behavior: Start uses the saved config.

## Verification

- Emulator, before the fix: Debug API + Lock config, stale stamp (install over
  or edit `singbox_config.version`), cold start, Start → loop reproduced.
- Emulator, after the fix: the same steps → VPN starts with the pinned config,
  WARNING in the log, snackbar shown; unlock → config rebuilt, stamp current.
- Emulator after the fix (build-fast of e1531a518 = 05ad5928e + docs, stale
  stamp written by hand): locked cold start → one WARNING about the lock;
  Start → the snackbar, WARNING "stamp updated", VPN connected, stamp
  current, repeated Start without the update text. Locked, start from the
  tile with the window closed → the service refuses (correct), the window
  opened afterwards starts the VPN itself. Unlock in the UI → the config is
  rebuilt on return home, the banner goes. No lock, stale stamp → rebuilt on
  cold start, Start works. Both WARNING lines reach `applog.txt` and survive
  a process restart.
- Unit test `test/controllers/stale_config_start_gate_test.dart`: stale +
  not locked → no `startVPN`, the reason set; stale + locked → the same text
  re-saved, start goes on; current stamp → the gate stays out; unlocking
  raises `configDirty`. Passes locally.

## Tile refusal: notification and a second error (after 2.26.4)

Found on the emulator while checking a start from the tile with a stale
config.

- The refusal notification (id 2) goes through `boxvpn_vpn_channel` with LOW
  importance: it lands in the Silent section, without sound or a heads-up
  banner. Owner (2026-12-08): this is fine, no change.
- Right after `stopAndAlert` with the update text, logcat showed a second
  `Start failed` / `stopAndAlert: Job was cancelled`. Cause: `stopAndAlert`
  stops the service (`stopSelf` → `onDestroy` → `serviceScope.cancel()`),
  and the start coroutine gets the cancellation when it leaves
  `withContext(Main)`; the generic `catch (Throwable)` around the start took
  it for a start failure. The second call threw at its own `withContext` and
  did not replace the notification. Fix: the start coroutine rethrows
  `CancellationException` without an alert (`BoxService.onStartCommand`).
  This applies to every refusal through `stopAndAlert` during start.
  Emulator (build-fast of be195eaae, tile start with a stale stamp, one run):
  a single `stopAndAlert` with the update text, no `Start failed` or
  cancellation line, notification id 2 shown; the window opened afterwards
  started the VPN and wrote the current stamp. The second error was seen in
  one earlier run only, so one clean run does not rule out a timing race.
