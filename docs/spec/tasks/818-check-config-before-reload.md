# 818 — A refused config does not turn the VPN off on reload

| Field | Value |
|-------|-------|
| Status | Done: written, tested, checked on the emulator |
| Start date | 2026-12-20 |
| End date | 2026-12-20 |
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
- Nodes are not switched off here; that stays with Start.

Not covered: the background update with the window closed (the owner's decision
of 2026-12-11: if it did not come up, stop), and a config the core accepts but
fails to start, for example a port in use.

## Verification

- `app/test/controllers/reload_checks_config_test.dart`.
- Emulator, 2026-12-20, `v1.15.0-lx.1-rc.6`: with a shadowsocks node whose key
  is too short the VPN stays on after Reload, a tap on the button, the Debug API
  and the automatic restart, the reason is on the screen, and a 109 MB download
  in progress finishes intact. With the node removed the new config applies. Six
  changes in a row on a full set of rules and nodes: no false refusals.
- Cost: 0.06 s more on 59 nodes, about 0.1 s on 1007; the peak memory is the same.
- Not checked: a phone; the assistant; a core that does not answer within 10 s.
