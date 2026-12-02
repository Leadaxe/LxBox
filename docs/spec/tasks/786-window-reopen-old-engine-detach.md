# 786 — Reopening the app right after Back cuts the new window off the tunnel

| Field | Value |
|-------|-------|
| Status | Done |
| Start date | 2026-12-02 |
| End date | 2026-12-02 |
| Commits | see `git log --grep "(786)"` |
| Related specs | 747 (the `:bg` process and the window's event channel), 155 (dead engine sinks), 778 (Network Quality) |

## Problem

Found at the emulator acceptance of the core lx.44 (task 785); the same on the
release 2.26.1, so not new. With the VPN connected, close the app with Back
(Diagnostics → Back ×3) and open it again at once, while the window process
is still alive. The new window:

- shows `NETWORKS` in the Direction field instead of the Direction;
- Network Quality says `not connected` though the tunnel is up;
- the Debug API does not answer (`bind failed on :9269`);
- in 1–2 runs of 5 the app stops the VPN by itself about 15 s later.

On the emulator: 2.26.1 — window broken in 4–5 of 5, VPN stopped in 1 of 5;
develop dev.83 — 5 of 5 and 2 of 5.

## Diagnosis

Logcat of the window process (`qa-785-logcat-ui-race.txt`): the process stays
the same, a second Flutter engine is created for the new activity, and the old
engine is detached **after** it — Android delays `onDestroy` of the finished
activity until the new one is up:

```
13:07:43.90  configureFlutterEngine, onAttachedToEngine (new)
13:07:44.95  Debug API: bind failed on :9269 (the old engine still holds the port)
13:07:44.99  statusEventChannel.onListen (new)
13:07:45.10  onDetachedFromEngine (old)
```

`VpnPlugin.onDetachedFromEngine` cleared things that are one per process, not
one per engine:

- `BgClient.disconnect()` — the window's event channel to `:bg`. The new
  plugin had just opened its own (`BgClient.connect` replaces the reader), so
  the old engine closed the new window's channel. The new reader is closed as
  "stopped", so no `onLost` and no re-attach: the new window gets no frames.
- `uiDetached` to `:bg` — `:bg` takes the window as closed: drops the stream
  subscriptions, closes the screen core client and the event pipe. Hence
  `not connected` in Network Quality and no groups (`NETWORKS`).
- `AutomationBridge.bridgeChannel/appContext` and `BgClient.journal` — set by
  the new plugin, nulled by the old one.

**Why the VPN stops.** The new window's status stream from the core gets no
snapshots. The home controller's heartbeat (`heartbeat.dart`, 5 s tick, dead
after 8 s of silence twice) takes the tunnel for dead, `_onTunnelDead` →
`stopVPN` → `BoxVpnService.stopAwait`, about 10–15 s after the window opened.
Confirmed on the emulator (dev.83, 5 runs): the VPN stopped in 2 of 5; in
both the new window had subscribed to the status stream 108–208 ms before the
old engine detached, then `Heartbeat: cc status silent 9s` / `14s`,
`Tunnel appears dead (heartbeat lost)`, `stopAwait`, and Home showed
"Connection lost — VPN tunnel is not responding". In the other 3 the old
engine detached before the subscription: the heartbeat does not count silence
before the first snapshot (`lastCcStatusAt == null`), so the VPN survived —
the window was still broken in one of them (`NETWORKS`, zeros). The old engine's own
heartbeat is not the cause: it is stopped on `onAppPaused`.

The Debug API: the Dart server of the old engine still holds the port when the
new engine binds it, and the server did not retry.

## Solution

- `VpnPlugin` (`app/android/.../vpn/VpnPlugin.kt`): a process-wide `owner` —
  the plugin of the engine that holds the window. The attaching plugin takes
  it. On detach every plugin clears its own channels, receiver and scope; only
  the owner closes the event channel, tells `:bg` the window is closed and
  clears the automation bridges and the journal. A superseded plugin does not
  re-attach to `:bg` (`attachToBg`, `onBgLost`, the retry) and does not send
  stream subscribe/cancel to `:bg` — the subscriptions there are one per
  process by stream name, and the old Dart isolate cancelling its streams
  would drop the new window's.
- Second round (emulator on `72becb46f`: window fine, VPN still stopped in 4 of
  5 when the new window subscribed to status 50–100 ms before the old engine
  detached). The old engine's Dart goes to the background and calls the
  screen-client methods of `:bg`: `onAppPaused` → `pauseClients`,
  `_stopCcStreams` → `disconnectScreen`. The screen client is one per process,
  so the new window's status stream went silent and its heartbeat stopped the
  VPN. In the logcat of a failed run (`qa-786b-run2`) the old engine detaches
  at 04.884, then `onMethodCall: ccPauseClients` ×2 and `ccConnectScreen` come
  at 04.938–04.952, each followed by "Tried to send a platform message
  response, but FlutterJNI was detached" — the calls were already queued from
  the old engine when its handler was cleared; `status disconnected gen=3`
  follows. A superseded plugin now answers `ccConnectScreen`, `ccDisconnectScreen`,
  `ccConnectProfiler`, `ccDisconnectProfiler`, `ccPauseClients`,
  `ccResumeClients`, `ccResyncForReopen`, `ccSetStatusFast` with success and
  does nothing (`SCREEN_CLIENT_METHODS`).
- Debug API (`lib/services/debug/transport/server.dart`): `startRetrying` —
  while the port is busy, up to 10 retries a second apart; a new start or
  `stop()` cancels the wait.

Along the way (from the same acceptance): Network Quality shows zero
figures in the result as the launcher does — task 778, last section.

## Risks and edge cases

- Two live activities at once (`singleTop` allows a second one in another
  task): the last attached engine owns the window, the earlier one keeps its
  own channels but no longer gets the `:bg` event stream — as before, the
  event channel was one per process.
- If the new engine detaches first (the new window closed within a second),
  the old one is no longer the owner and does not clear anything; the window
  process then exits by the `liveWindows` count as before.

## Verification

- Local: `server_integration_test.dart` (the port frees up during retries;
  `stop()` cancels them), `network_quality_test.dart`,
  `diagnostics_history_test.dart`.
- CI green; build-fast APK.
- Emulator (qa-emulator): the scenario above 5 of 5 — the window shows the
  Direction, Network Quality runs, the Debug API answers, the VPN stays up
  for at least 30 s; plus a plain close (Back, wait, open) and a Home →
  reopen.

Result (emulator, 02.12.2026):
- dev.90 (`72becb46f`, first fix): the window kept the Direction and the Debug
  API answered (`busy → retrying → listening`), but the VPN still stopped in
  4 of 5 — the second cause above.
- dev.94 (`6fd891191`): 5 of 5 clean — the new window subscribed before the
  old engine detached in 3 of them; Direction shown, Debug API answers,
  traffic grows, no `stopAwait` in 30 s, `from a superseded engine — ignored`
  ×2 in every logcat. A plain close (`owner=true`, the window process exits),
  Home → reopen and an automation command after a quick reopen work.
- Not linked to this task: the first Network Quality run in a fresh window
  timed out three times while the stand's MASQUE was dropping; the next runs
  passed.

## Unresolved / follow-up

None.
