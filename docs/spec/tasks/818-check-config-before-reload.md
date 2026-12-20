# 818 — A refused config does not turn the VPN off on reload

| Field | Value |
|-------|-------|
| Status | In progress: written, tested; not yet checked on the emulator |
| Start date | 2026-12-20 |
| End date | — |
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
- One place, `HomeController.reloadVpn`, so it covers the button, "Auto-restart
  VPN on settings change", the assistant and the Debug API.
- The config the core already runs is not checked: a reload to recover the
  connection takes as long as before.
- No answer from the core (the 10 s limit): the reload goes on as before.
- Nodes are not switched off here; that stays with Start.

Not covered: the background update with the window closed (the owner's decision
of 2026-12-11: if it did not come up, stop), and a config the core accepts but
fails to start, for example a port in use.

## Verification

- `app/test/controllers/reload_checks_config_test.dart`.
