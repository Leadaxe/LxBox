# 818 — A refused config does not turn the VPN off on reload

| Field | Value |
|-------|-------|
| Status | Done: written, tested, checked on the emulator |
| Start date | 2026-12-20 |
| End date | 2026-12-20; nodes on restart 2026-12-21; background update 2026-12-22 |
| Related specs | [478F](478F-core-rejected-node-auto-disable/spec.md) protects Start; [817](817-strict-core-options.md) |

## Problem

On reload the core closes the running instance before it builds the new one. If
it refuses the new config, for example because of one node in an updated
subscription, the VPN that worked a moment ago is off. Start is protected
against such a node, reload is not.

## Solution

Approved by the owner on 2026-12-20: ask the core before the reload.

- A changed config goes through `checkConfig` first. Refused: the reload does
  not happen, the VPN stays on the config it runs, the reason is shown as
  "Reload failed: …", the "restart VPN" banner stays.
- `HomeController.reloadVpn`: Reload in the button's menu, "Auto-restart VPN on
  settings change", a subscription set to reload after its update, the
  assistant, the Debug API.
- `HomeController.reconnect`, before the stop: a tap on the button after a
  change ("Rebuild config + reconnect") and Reconnect in its menu.
- The config the core already runs is not checked: a reload to recover the
  connection takes as long as before.
- No answer from the core (the 10 s limit): the reload goes on as before.
- Nodes the core names are switched off, as on Start (the owner's decision of
  2026-12-21; until then this stayed with Start). The refusal starts the same
  quiet loop of [478F](478F-core-rejected-node-auto-disable/spec.md) without its
  two real starts: the node is switched off with the core's reason, the config
  is rebuilt and checked again, the same limit of 10 rounds and the same
  question; the running VPN is not touched all this time. A clean config is
  then applied by the reload as usual and the "N disabled" banner shows the
  nodes. A refusal not about a node, the same node named twice, Stop on the
  question or a cancel: no reload, the reason is shown as above. While the loop
  runs the Start/Stop button stays Stop and stops the VPN.

- The background update with the window closed (the owner's decision of
  2026-12-22; it replaces the decision of 2026-12-11 "if it did not come up,
  stop"). When the update is about to restart a running VPN, the new config
  goes through `checkConfig` before it is written. Nodes the core names are
  switched off by the same loop and limit; there is no window to ask, so the
  limit counts as Stop. A clean config is written and the VPN restarts on it;
  on opening the window the same "N disabled" banner shows the nodes. A refusal
  not about a node, the limit, or no answer from the core within 10 s: the new
  config is not written and the VPN keeps running on the old one; the window
  rebuilds the config on opening and shows the reason as "Reload failed: …"
  (no reason when the core did not answer). An update that does not restart
  the VPN writes the config as before, without a check.

- Start past the Start button — the quick settings tile, boot, automation,
  the assistant, the watchdog, Always-on (the owner's decision of 2026-12-22):
  nothing is checked beforehand; a start the core refuses is repaired with the
  same loop without a window and repeated once, see
  [478F](478F-core-rejected-node-auto-disable/spec.md), section 3d.

Not covered: a config the core accepts but fails to start, for example a port
in use.

## A change from the AI chat or the Debug API

The owner's decision of 2026-12-27, after the same in the launcher ("это в LxBox
тоже надо"): a change the core will not accept is refused at once, with the
core's reason, and is not saved.

- The change runs on a copy of the settings and of the sources
  (`SettingsDraft`, `SubscriptionController.forkDraft`), the whole config is
  built from the copy and goes through `checkConfig`. Accepted: the copy becomes
  the settings and is written to disk. Refused: the copy is dropped, 422
  `core_refused` with the core's words and `field`, the field of the request if
  there is one. Effects outside the settings (files, the VPN service, the
  screen) wait for the copy to be accepted: `SettingsStorage.afterCommit`.
- The config was refused before the change too: saved, the old error is named
  (`core_error_before`). Otherwise nothing could be repaired.
- Servers the change adds or switches on: the refused ones are saved switched
  off with the reason (`core_rejected`), as Start would do. All of them refused:
  422, except a subscription.
- No answer in 10 s: saved, and the answer says so (`core_check`). A config that
  did not build: saved with `rebuild_error`, as before; a circle of detours
  keeps its own refusal (400).
- Something else changed the settings while the core was thinking (a person in
  the window, an update): the change is repeated over the new settings, three
  times at most, then 409 and nothing is saved.
- AI chat: changes that go in a row are one group, judged once and saved
  together or not at all. The refusal names the action the core stops at (found
  by halving the group). A group ends at an action that cannot run on a copy: a
  VPN restart, loading a subscription.
- Not asked: deleting, switching off, moving, loading and updating
  subscriptions, restoring a backup or a snapshot, settings outside the config.
  `edit_routes.dart` lists both kinds; a test fails for a new route in neither.
- The windows of the app and the system assistant's calls are unchanged.
- Cost at 1000 nodes: a check of 0.15–0.27 s; a single change without
  `?rebuild=true` also builds the config (0.3–0.7 s). The AI chat gets one check
  per group.

## Verification

- `app/test/controllers/reload_checks_config_test.dart`.
- Changes from the API and the chat: `app/test/services/debug/core_gate_test.dart`,
  `app/test/services/ai_chat/batch_runner_test.dart`.
- The same on the emulator, 2026-12-27: a wrong variable, JSON rule, mixin, DNS
  server and server key are refused with 422 and leave the settings as they were
  (80–200 ms); two downloads of 99 MB finish intact during 13 changes, the VPN
  does not restart; what a person changes in the window during 135 changes from
  the API stays. With 1000 nodes a change takes 150 ms, 247 ms with
  `?rebuild=true`, a refusal 238 ms. A field of a JSON rule the build does not
  know is dropped by the build, so the core has nothing to refuse.
- Not checked: groups of changes of the AI chat with a real model (tests only);
  a phone.
- Emulator, 2026-12-20, `v1.15.0-lx.1-rc.6`: with a shadowsocks node whose key
  is too short the VPN stays on after Reload, a tap on the button, the Debug API
  and the automatic restart, the reason is on the screen, and a 109 MB download
  in progress finishes intact. With the node removed the new config applies. Six
  changes in a row on a full set of rules and nodes: no false refusals.
- Cost: 0.06 s more on 59 nodes, about 0.1 s on 1007; the peak memory is the same.
- Not checked: a phone; the assistant; a core that does not answer within 10 s.
- Switching nodes off on restart: `app/test/services/core_reject_guard_test.dart`
  (group 818), `app/test/controllers/reload_checks_config_test.dart`; the
  emulator check goes with the core `v1.15.0-lx.1-rc.7` acceptance.
- Emulator, 21.12, two defects found and fixed:
  - Reload went without a check, and a node the core refuses stopped the VPN
    (1 of 25 taps). Right after a restart the app had no copy of the running
    config yet, and saving the same config again cleared the "restart needed"
    flag. Now Reload checks the config whenever that copy is missing.
  - The banner of the nodes turned off on restart did not show: the tunnel
    dropped for a moment during that restart, and a dropped tunnel takes the
    banner away. Now the first drop within 60 s after such a restart keeps it.
- Background update with the window closed:
  `app/test/services/background_update/background_core_check_test.dart` (the
  check and the loop without a window, the limit as Stop, no answer, the banner
  and the reason carried to the window).
