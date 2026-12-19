# 814 — A tunnel without IPv6 refuses at once, and the app goes to IPv4

| Field | Value |
|-------|-------|
| Status | In progress: the keys are written behind a core version check, the threshold is empty until the core with `lx.fast_fail` is pinned; emulator checks are with the emulator session |
| Start date | 2026-12-19 |
| End date | — |
| Related specs | core: SPEC 187 FAST_FAIL, `docs-lx/lx-connection-path.md`; the launcher makes the same change with the same keys |

## Problem

The selected node is a WireGuard or AmneziaWG server without an IPv6 address,
the app connects to a site's IPv6 address. The `sniff` line is the first rule,
so the core accepts every TCP connection before it picks an outbound, and then
drops it. For the app the connection took place: it does not try the site's
IPv4 address, and the site does not open.

## Solution

Two keys in the generated config, written together:

```jsonc
"lx": { "fast_fail": true },
"route": { "rules": [
  { "action": "sniff", "inbound": ["tun-in"], "timeout": "300ms",
    "tcp_lookahead": { "ip_version": [6] } }
] }
```

- The tunnel refuses a connection it cannot carry by its own settings (no
  address of that IP version, or the address is outside `allowed_ips`). The app
  gets a refusal and goes to IPv4.
- Only IPv6 goes past `sniff` without a name. IPv4 waits for the name as before.
- On by default, with a switch in Traffic Processing under Sniff timeout:
  "Fast fail for unsupported traffic" (`fast_fail_enabled`; owner's decision
  2026-12-19). Off — neither key is written. While the threshold below is empty
  the switch is not shown: it would change nothing.
- `tcp_lookahead` goes only on the `sniff` line of Traffic Processing, wherever
  the rule stands; the line is found by its owner, not by position. `sniff`
  lines in the user's own rules are left alone. With Packet sniffing off only
  `lx.fast_fail` is written.

### Core version check

One check (owner's decision 2026-12-19): the core is not older than the
threshold, `kFastFailMinCore` in `app/lib/services/builder/fast_fail.dart`. An
older core does not load a config with these keys, so an unknown core version
gets no keys either: an empty string, `unknown` (what a core built without a
version reports) or any other text that is not a version.

The threshold is empty now: no released core has the keys. **Fill it when
pinning the first core that has them, with the version of that very core.** A
threshold from the 1.14 line must not be used while a 1.15 core is pinned:
`1.15.0-lx.1-rc.5` is newer than any `1.14.x-lx.N` by number and has no keys,
the VPN would not start.

The code writes the keys, not the template: nothing has to be removed for an
older core, so no build path can leak them.

### Moving Traffic Processing

Owner's decision 2026-12-19, for advanced users: a setting in the preset, "Allow
moving this rule" (`move_enabled`, off).

- Off: as before, the rule is first and cannot be dragged.
- On: it is dragged like any other rule, and a rule dropped at the very top goes
  above it. It keeps its place across restarts, builds and backup import.
- Turned off again: it returns to the top at once, the rules that stood there
  move below it.

## What does not change

- Reject rules keep their order. The template has no reject for apps that could
  work without a name: Block Ads goes by domain, the reject of Tunnel ingress
  goes by the tunnel's inbound, which the `sniff` line does not cover.
- No second `sniff` line. A user's "allow these sites, reject the rest" refuses
  an allowed site over IPv6, and the app opens it over IPv4 (owner's decision:
  a reject that matched without a name is a real refusal).
- Proxy nodes and nodes with IPv6 (WARP) behave as before. An auto group
  refuses only if every node in it would.

## Side effects when the route's last outbound is a tunnel without IPv6

- A site that a rule by name sends elsewhere is refused over IPv6 and opens
  over IPv4.
- BitTorrent peers with IPv6 addresses are refused over TCP; before, the preset
  sent them directly. UDP does not change.

- A rule by name with "IPv6 only" answers IPv4 queries with nothing, so after a
  refusal the site does not open at all. No exception for it (owner's decision
  2026-12-19): the shipped template has no such rule, it appears only when the
  user picks this IP version.

### The line under a preset in the Routing list

It names the changed settings with the titles of the rule window, not with
variable names: "Allow moving this rule: on". A list option shows its title, an
outbound the label of the Direction; a setting without a title keeps its
variable name. Which settings are listed is as before: the ones that differ
from the default, two at most. Fast fail is not listed while its switch is
hidden.

## Verification

- `app/test/builder/fast_fail_test.dart`: the shape of both keys; no keys below
  the threshold, for an unknown or unreadable version and with an empty
  threshold; a full build with the threshold set; a build
  from the shipped template for the pinned core; the switch off; a moved preset.
- `app/test/services/builder/rule_order_test.dart`: the rule moves only with the
  setting on, keeps its place, returns to the top when it is turned off.
- `app/test/services/lx_backup_import_test.dart`: a backup brings the moved rule
  in at its place only with the setting on (contract 1.1.235).
- Emulator, 2026-12-19, build `8c3951edf`: moving the rule passed — update over
  an older build, drag, restart, return to the top, backup and restore, the
  Russian and Chinese texts, the Debug API. Found there and fixed: after a PATCH
  that turned the setting off, `GET /rules` kept the old place.
- Not checked on Android: whether the refusal reaches the app, and whether the
  system names the app that owns a connection on its first packet (the Unknown
  traffic preset depends on it). Needs an emulator run with a core that has the
  keys.
