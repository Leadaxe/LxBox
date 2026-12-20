# 817 — Settings the new cores no longer load

| Field | Value |
|-------|-------|
| Status | In progress: written, tested, checked on the emulator; keeping TLS Record Fragment waits for the owner's word, this branch is not merged before it |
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
| TLS Fragment and TLS Record Fragment on together, for a node or in a rule with an outbound. In a `route-options` rule the pair failed on every core before too | rc.6 |
| `"sniffer": ["tailscale"]`; `protocol: tailscale` loads and never matches | rc.6 |

## Solution

The build repairs the config it generates; what the user wrote is not changed.

- **Extra key:** removed, with a warning that names the rule and the keys. The
  older core ignored it, so the rule does the same as before. Rules with other
  actions are left alone: they were strict already.
- **Both fragmentation methods:** from `1.15.0-lx.1-rc.6` on
  `record_fragment` stays, with a warning: the screen advises starting with it.
  This does change behaviour, one method works instead of two. On the 1.14 line
  both stay, except in a `route-options` rule. The node test gets the same.
- **Last condition removed:** the rule is left out of the config, with a
  warning: the core accepts `reject` without conditions, and it would block all
  traffic. A rule that had no conditions to begin with stays.
- **Tailscale:** the name is written the way the core knows it, silently:
  `tailscale-disco` from `1.15.0-lx.1-rc.6` on, `tailscale` before. An unknown
  core version changes nothing.

Code: `app/lib/services/builder/post_steps/heal_core_strict_options.dart`.

## Verification

- `app/test/builder/heal_core_strict_options_test.dart`.
- `sing-box check` on lx.57 and rc.6 over configs built from the shipped
  template: every preset on, the target left as is, `vpn-1`, `direct-out`,
  `reject`, `drop`, with each fragmentation
  switch, and raw JSON rules with extra keys and the old Tailscale name.
- Emulator, 2026-12-20, `v1.14.10-lx.57` and `v1.15.0-lx.1-rc.6`: a `reject` rule
  with an extra key works and the key is named in the warning; a `reject` rule
  whose only condition is `query_type` is left out, the VPN starts and the sites
  open; the rule text in the editor does not change.
- Not checked: a phone; the presets whose rule sets have to be downloaded first.
