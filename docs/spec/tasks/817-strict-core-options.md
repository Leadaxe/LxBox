# 817 — Settings the new cores no longer load

| Field | Value |
|-------|-------|
| Status | In progress: written and tested; not checked on a device |
| Start date | 2026-12-20 |
| End date | — |
| Related specs | [814](814-fast-fail-ipv6-refusal.md) came with the same core; core: `v1.14.10-lx.57`, `v1.15.0-lx.1-rc.6` |

## Problem

Three settings that work today stop the VPN from starting on the new cores, each
by failing the whole config. Checked with `sing-box check` on `1.14.9-lx.54`,
`1.14.10-lx.57`, `1.15.0-lx.1-rc.5` and `rc.6`.

| Setting | Fails on |
|---|---|
| A key that does not belong to the action in a `reject` or `route-options` rule, for example `outbound` or a typo. Comes from rules written as raw JSON | lx.57, rc.5, rc.6 |
| TLS Fragment and TLS Record Fragment on together, for a node or in a rule | rc.6 |
| `"sniffer": ["tailscale"]`; `protocol: tailscale` loads and never matches | rc.6 |

## Solution

The build repairs the config it generates; what the user wrote is not changed.

- **Extra key:** removed, with a warning that names the rule and the keys. The
  older core ignored it, so the rule does the same as before. Rules with other
  actions are left alone: they were strict already.
- **Both fragmentation methods:** on a core not older than `1.15.0-lx.1-rc.6`
  `record_fragment` stays, with a warning. This does change behaviour: one
  method works instead of two. The screen already advises starting with Record
  Fragment. On the 1.14 line both stay. The node test config gets the same.
- **Tailscale:** on the same cores the name becomes `tailscale-disco`, silently.

Code: `app/lib/services/builder/post_steps/heal_core_strict_options.dart`.

## Verification

- `app/test/builder/heal_core_strict_options_test.dart`.
- `sing-box check` on lx.57 and rc.6 over configs built from the shipped
  template: every preset on, the target left as is, `vpn-1`, `direct-out`,
  `reject`, `drop`, with each fragmentation switch.
- Not checked: the presets whose rule sets have to be downloaded first.
