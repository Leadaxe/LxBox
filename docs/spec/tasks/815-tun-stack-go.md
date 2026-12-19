# 815 — TUN Stack: `go` instead of `gvisor` and `mixed`

| Field | Value |
|-------|-------|
| Status | In progress: code, tests and the VPN on the emulator are done; the exchange file is not checked in the launcher and in L×Box 2.26 |
| Start date | 2026-12-19 |
| End date | — |
| Related specs | features 003 (config build), 017 (backup), 024 (template) |

## Problem

The core 1.15 is built without gVisor. `protocol/tun/inbound.go` silently
replaces `gvisor` and `mixed` with the core's own TCP/IP stack, whose name is
`go`. The Stack list offered `system`, `gvisor`, `mixed`: two names for one
thing, and neither is what runs.

## Solution

Owner's decisions, 2026-12-19: «значит должно быть написано в выборе go»,
«писать и показывать go для новых ядер», «и go стек по умолчанию для новых
ядер».

| | Before | After |
|---|---|---|
| Stack list | `system`, `gvisor`, `mixed` | `go`, `system` |
| Default | `system` | `go` |
| Stored `gvisor`, `mixed` | — | read as `go` |
| Stored `system` | `system` | `system` |
| Config on core 1.15+ | `gvisor` / `mixed` as chosen | `"stack": "go"` |

The default is not stored: it lives in the template, so there is no migration.
Who never touched Stack gets `go` with the next config rebuild. An app
update rebuilds the config by itself. Exception: before v1.4.0 (April 2026) the
Apply button of VPN Settings stored every value of the screen, so a `system`
stored back then cannot be told from a chosen one and stays.

All rules are in `app/lib/services/tun_stack.dart`:

- **Reading.** Old names become `go` at every entrance to the storage: loading
  the file (a Workspaces slot too), a full backup (replace and merge), the
  desktop transfer, a write through `setVar` (Debug API). The file itself is
  not rewritten on load; the storage version does not change.
- **Config.** `go` goes only to a core 1.15 or newer. The list comes from the
  template shipped with the core, so the check is a safety net for a rollback
  of the pin: an older core gets `gvisor` if the user chose `go`, and the
  former default `system` if nothing was chosen. If the core did not name its
  version (busy at that moment), the field is empty: both lines accept it, and
  on 1.15 it is the same `go`.
- **Exchange files.** `go` is written as `gvisor`, both in the full backup and
  in the desktop transfer.

### Why `gvisor` in the files

The core 1.14 refuses `go`: `unknown stack: go`, the VPN does not start. The
launcher (pinned to 1.14.9-lx.56) and L×Box before 2.27 put the value from a
file into the config without a check, and released versions cannot be fixed.
`gvisor` is accepted by both lines of the core, and this build reads it back as
`go`, so nothing is lost between two new L×Box. The contract is not changed.

The launcher has the same change for a target with the core 1.15 or newer; with
a 1.14 core it keeps `system` / `gvisor` / `mixed`. The note of `tun_stack`
in `registry/vars.json` ("options are identical") is then to be reworded there.

## Risks and edge cases

- **Any non-empty `stack` is deprecated in 1.15** and is scheduled for removal
  in 1.17. For `go` the empty value means the same; the field is written by the
  owner's decision. Before a core 1.17 the key has to leave the template.
- **Tunnel ingress.** On the `go` stack, connections that a peer of a client
  tunnel opens to the device itself do not pass the route rules (under
  investigation in the core, SPEC 188). With `go` as the default this concerns
  everyone who has such a server, not only those who chose `gvisor`.
- Usage statistics name the setting, not its values: no change there.

## Verification

- `app/test/services/tun_stack_test.dart`: the list and the default, every way
  in, both files, the core versions.
- Goldens of the storage fixture with `mixed`: the config of a 1.14 core gets
  `gvisor`.
- Emulator, Android 16, build `e01ce44f2`, core 1.15.0-lx.1-rc.5, 2026-12-19:
  with no saved `tun_stack` the running config has `"stack": "go"` and the
  Stack row shows `go`; TCP, QUIC, UDP with a reply and DNS pass; three
  restarts and `go` → `system` → `go` with the VPN on come up each time, with
  no panic in the core log.
- Not checked: import of a new file into the launcher and into L×Box 2.26.
