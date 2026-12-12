# 807 — Accept routes switch on the Tailscale Network tab

| Field | Value |
|---|---|
| Status | Done |
| Date | 2026-12-12 |
| Related tasks | 581 (Network tab, exit node), 613 (Settings block, advertise exit node) |
| Source | Telegram support chat, 12.12.2026: `accept_routes` can be set only in the add-server wizard; skipped there, it is turned on later only by editing JSON |
| Owner decision | 2026-12-12: «да» — a switch next to Exit node, in L×Box and the launcher, saved like Exit node |

## Problem

The add-server wizard has an **Accept routes** switch for a Tailscale node.
After the node is added, the node screen offers no way to change it: the
Network tab has the exit node and the Settings switches, but not this one.
The person has to edit the JSON body by hand.

## Solution

The Settings block of the Network tab (right under Exit node) gets a first
switch with the wizard's texts:

- title **Accept routes**, subtitle **Use subnet routes advertised by other
  tailnet devices**;
- on — `accept_routes: true` in the node body; off — the field is removed
  (the core default is off), the same as the wizard writes it;
- saved by the same path as Save choice of Exit node and the other Settings
  switches (`onSaveFields`): the body field is written into Source, checked
  by the core, the record is replaced and the config rebuilt;
- the core reads the field at start: while the saved value differs from the
  running config, the subtitle reads **Applies after VPN restart.**, as for
  Advertise.

Where the block is absent, the switch is absent too: a subscription node
(`onSaveFields` is `null`) and the Network tab with the VPN off.

## Files

- `app/lib/widgets/tailscale_network_tab.dart` — the switch, pending hint.
- `app/test/widgets/tailscale_network_tab_test.dart` — on writes
  `accept_routes: true`, off removes it; pending hint.
- `docs/spec/features/030-TAILSCALE/FEATURE*.md` — Settings table row.

No new strings: both texts already exist (wizard) with ru/zh translations.

## Acceptance

1. Own Tailscale node, VPN on, Network tab: the Settings block starts with
   Accept routes, its state follows `accept_routes` of the body.
2. Turning it on puts `"accept_routes": true` into Source; turning it off
   removes the key.
3. After the switch, until the VPN restarts, the subtitle says it applies
   after restart.
4. Subscription node: no switch.

## Verification

- Widget tests — added.
- Emulator, CI build 2.26.5-dev.14 (12.12.2026): acceptance 1–3 passed on an own
  node (on/off in Source and in the running config after a VPN restart, the
  restart hint, RU texts); a node added from the wizard with Accept routes on
  shows the switch on. Acceptance 4 (subscription node) not checked: no
  subscription Tailscale node on the stand; covered by a widget test.
