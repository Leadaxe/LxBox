# 808 — Nobody forces the IP version by default

| Field | Value |
|---|---|
| Status | Done |
| Date | 2026-12-12 |
| Related tasks | 232 (IPv6 opt-in and the cascade), 249 (IPv4 default strategy), 256/257 (Force IPv4 of a rule), 263/264/265 (Traffic Processing, ref vars), 683 (rule DNS section), 711 (ru-direct resolve) |
| Source | Launcher work accepted by the owner: `singbox-launcher` `SPECS/210-F-N-IP_VERSION_NOT_FORCED_BY_DEFAULT`, contract 1.1.218–1.1.220 |
| Owner decision | 2026-12-12: «По умолчанию должен быть IPv6 на интерфейсе… и для роутеров, и для мобилы, для всех. Потому что за интерфейсом может быть какой-нибудь warp с IPv6 адресом. По умолчанию все эти стратегии надо, чтобы были не заданы. Вообще никак не заданы… русский сегмент внутри должен иметь галочку только IPv4… после этого я смогу писать правила, что YouTube ходит по IPv6». On the resolve strategy: it becomes a variable of the Traffic Processing preset. Order: the launcher first, then L×Box. Target release: 2.27.0 rc (core 1.15). |

## Problem

The template assumes IPv6 either exists everywhere or nowhere. One switch,
**Enable IPv6** (off by default), decides three things at once:

```json
"inbounds": [{ "type": "tun", "address": ["172.16.0.1/30"] }],
"dns":   { "strategy": "ipv4_only" },
"route": { "rules": [ { "action": "resolve", "strategy": "ipv4_only" } ] }
```

IPv6 is a property of a direction, not of the device: the phone's network may
have none while WARP behind the same tunnel has it. With the defaults above
IPv6 is cut off before a direction is chosen, so a rule «this site goes to
WARP over IPv6» cannot be written.

## What it becomes

By default the template decides nothing about the IP version. The one who
knows decides: a preset — for its segment, a rule — for its direction.

```json
"inbounds": [{ "type": "tun", "address": ["172.16.0.1/30", "fdfe:dcba:9876::1/126"] }],
"dns":   { /* no strategy key */ },
"route": { "rules": [ { "action": "resolve", "inbound": ["tun-in"] /* no strategy key */ } ] }
```

Core facts this rests on (checked in `sing-box-lx`): the `resolve` action
only affects connections that arrive with a name (proxy mode, FakeIP); in
plain VPN mode the app picks the IP version from the DNS answer; without
`dns.strategy` app queries pass as asked, and the core's own lookups take A
and AAAA, IPv4 first; `strategy` in DNS rules is deprecated since 1.14 and
with FakeIP refuses to start — it is never written.

### 1. Enable IPv6 — on by default, address only

| | Was | Becomes |
|---|---|---|
| Default | `false` | `true` |
| What it controls | tunnel IPv6 address + cascade (`#on_change`) to `dns_strategy` and `resolve_strategy` | tunnel IPv6 address only; `#on_change` removed |
| Tooltip | «Add an IPv6 address to the tunnel. Off by default — turn on only if your network has working IPv6. Turning on sets resolution to prefer IPv4, turning off forces IPv4-only…» | «Give the tunnel an IPv6 address, so IPv6 traffic can reach an outbound that has IPv6 (WARP, for example) even when your own network has none. Which IP version a domain resolves to is not decided here: see the DNS strategy, the Resolve strategy of Traffic Processing and the IPv4 only option of the rule presets. Turned off, the tunnel has no IPv6 address: an app may still get an IPv6 answer, but its connection will not go through the tunnel over IPv6.» |

### 2. DNS strategy — not set by default

`dns_strategy`: default is the empty string, «not set». The option list
becomes `Not set (default)` (value `""`), `prefer_ipv4`, `prefer_ipv6`,
`ipv4_only`, `ipv6_only`. With «not set» the `strategy` key is **absent**
from `config.dns` (not `""`). An explicit value is written as before.
Tooltip: «IP version of DNS answers (sing-box dns.strategy). Not set: an app
gets the address type it asked for, and when the core looks up a name itself
it takes both IPv4 and IPv6, IPv4 first. A value set here applies to every
domain at once; to limit one group of sites, use the IPv4 only option of a
rule preset or a rule of your own instead.»

### 3. Resolve strategy — a variable of the Traffic Processing preset

| | Was | Becomes |
|---|---|---|
| Declaration | global variable in the `internal` section, default `ipv4_only`; the preset refers to it by `{"ref": "resolve_strategy"}` | own variable of the `traffic-processing` preset, right after `resolve_enabled`; default `""` |
| Options | four core values | `Not set (default)` + four core values |
| Stored | `vars.resolve_strategy` of the document | `vars.resolve_strategy` of the `traffic-processing` record in `rules[]` (written only when it differs from the default) |
| Form | always editable | greyed out when «Resolve destination IP» is off (`#enable: ["@resolve_enabled"]`), shown as its sub-field (indent, no divider) |
| Config | `"strategy": "@resolve_strategy"` always | key present only when the value is not empty |

Tooltip: «IP version for destination address resolution, applied to
connections from every inbound. Not set: the core looks up both IPv4 and
IPv6 addresses and tries IPv4 first. A value set here applies to every
destination at once; to limit one group of sites, use the IPv4 only option
of a rule preset or a rule of your own instead.»

`resolve_enabled` stays a global variable referenced by `ref` (the FakeIP
preset drives it through `#on_change`).

The root name `resolve_strategy` is a tolerant read form (contract
`registry/vars.json`): no writer emits it; a reader moves the value into the
preset record when the record has no value of its own.

### 4. «IPv4 only» lives inside the presets

Presets that by default send traffic to `direct-out` and select it by domain
carry the checkbox `force_ipv4`, on by default. With it on the preset adds:

1. a DNS rule — an empty answer to an IPv6 query for the preset's domain
   sets: `{"rule_set": [...], "ip_version": 6, "action": "predefined", "rcode": "NOERROR"}`;
2. a route rule before the preset's own rule:
   `{"rule_set": [...], "action": "resolve", "strategy": "ipv4_only"}`.

With it off neither is in the config. Sets matched by IP (geoip, apps) are
not part of these two rules.

| Preset | Was | Becomes |
|---|---|---|
| `ru-direct` | checkbox, DNS rule and resolve present | unchanged |
| `ru-inside` | checkbox and resolve; no DNS rule | DNS rule added (as in the launcher) |
| `vowifi` | no checkbox; IPv4 came from the global strategy | checkbox added, both rules over `vowifi-epdg` |
| `fcm-push` | no checkbox; IPv4 came from the global strategy | checkbox added, both rules over the preset's domain conditions |
| `games` | exists in the launcher only | not created in L×Box (recorded gap) |

`bittorrent`, `private-ip`, `unknown-traffic`, `tunnel-*`, `tailscale`,
`tg-ipv6`, `block-*`, `fakeip` do not select direct traffic by domain — no
checkbox.

Checkbox title: `IPv4 only` in all four presets (was `Force IPv4`), the
launcher's accepted text. Tooltip: «Resolve these domains to IPv4 only.
Keeps them working on networks without working IPv6. Turn off if your
network has working IPv6.» (`ru-direct` keeps its sentence about the DNS
toggle).

### 5. A rule of one's own

Record field `resolve.strategy` (`prefer_ipv4` / `prefer_ipv6` / `ipv4_only`
/ `ipv6_only`; no key — not set), shared with the launcher since contract
1.1.219 (`BACKUP.md` §2). Build, both sides:

- before the route rule — `resolve` with the same condition and this
  `strategy`;
- `ipv4_only` — an empty answer to an IPv6 query (`ip_version: 6`) over the
  rule's domain conditions; `ipv6_only` — the same for `ip_version: 4`
  (**new in L×Box**); `prefer_*` — the `resolve` only;
- the launcher writes `dns.forceIpv4: true` next to `resolve.strategy:
  ipv4_only`. Such a record gives **one** empty-answer DNS rule and **one**
  `resolve`, not two of each;
- a saved `dns.forceIpv4` without `resolve.strategy` builds as `ipv4_only`:
  the `resolve` + `ipv4_only` rule appears before the route rule (contract
  corpus `rule_tree/block_https_over_tree`, `rule_tree/invert_block_https`).
  Was: only the empty answer to IPv6 queries.

Editor, as in the launcher (owner's decision 12.12.2026): in the DNS tab of
the rule window the «Force IPv4 (drop AAAA)» checkbox is replaced by one
«IP version» list — `Not set (default)` / `IPv4 only` / `IPv6 only` /
`Prefer IPv4` / `Prefer IPv6`. It writes `resolve.strategy`; its width
follows the longest item; it is disabled in Fixed IP mode and without a
domain condition. The Strategy list under «Resolve before routing» is
removed:

- a chosen version means resolve before the rule (the «Resolve before
  routing» checkbox shows on and is locked while a version is chosen);
- `Not set` removes the strategy, and removes `resolve` too when the entry
  existed only for the version (created by the list, or loaded with nothing
  but a strategy and the Advanced fields empty); a `resolve` the user set up
  himself stays;
- a saved `dns.forceIpv4` without `resolve.strategy` shows as `IPv4 only`;
  choosing `IPv4 only` also writes `dns.forceIpv4: true` (older builds read
  it), any other value removes it.

Switching the answer from Default to Dedicated server ticks Block HTTPS/SVCB.
On the DNS screen the rule aspect row reads «IPv4 only» or «IPv6 only»
(also for `ipv6_only`); removing it clears the rule's version. Debug API:
`force_ipv4` is still accepted on input; the output gives `resolve.strategy`.

### 6. Saved settings of existing users

Stored values (emulator, build over old data): `dns_strategy` is always
stored once the DNS screen was saved (`ipv4_only`); `resolve_strategy` and
`ipv6_enabled` are stored only after the user touched them (the cascade
wrote both strategies). «Chosen by hand» cannot be told from «set by the
switch», so a one-time translation runs when the document is read by the
new version (`storage_version` 2 → 3):

| Stored | Becomes |
|---|---|
| strategy `prefer_ipv4` (any `ipv6_enabled`) | not set — for the core it is the same order as «not set» |
| strategy `ipv4_only`, `ipv6_enabled` false or absent | not set |
| strategy `ipv4_only`, `ipv6_enabled` true | kept — a manual choice |
| strategy `prefer_ipv6`, `ipv6_only` | kept |
| `ipv6_enabled` false | removed (the default is now true) |

The rule is applied to `dns_strategy` and to the root `resolve_strategy`
independently, with the `ipv6_enabled` value as stored **before** it is
removed. After that a surviving root `resolve_strategy` moves into the
`vars` of the `traffic-processing` record (the record's own value wins; no
record — the record is created the way the app creates it for a changed
preset variable, or the value is dropped if the form has no such record —
recorded in the report). The root key is removed in every case. The
translation is written to the app log with the old and new values.

Where the translation runs: the settings document on disk, every Workspaces
slot (when the slot is read — the mark is the slot's own `storage_version`),
the `storage` block of the app's internal backup, the body of Debug
`POST /backup/import`. Idempotent; a version-3 document is not touched: a root `resolve_strategy`
written into a version-3 internal snapshot by hand is an unknown name there
and is dropped on import (the move into the preset is done for version-2
documents and for LX Backup files).

### 7. Backup and rule files exchanged with the launcher

- LX Backup (contract format), export: `dns_strategy` «not set» is written
  as an explicit empty string; the root `resolve_strategy` is never written
  (`portable: false`); the preset's value travels in the `vars` of the
  `traffic-processing` record of `rules[]`; `ipv6_enabled` as before.
- Import: values in the file are explicit — the translation of §6 is not
  applied to `dns_strategy` and `ipv6_enabled`. Exception: a root
  `resolve_strategy` in the file is moved into the preset record by the
  rule of §6 (`prefer_ipv4`, and `ipv4_only` with `ipv6_enabled` false or
  absent **in the file**, are read as «not set» and not moved). An empty
  `dns_strategy` in the file means «not set» and overwrites a stored value.
- Rules file (rule export/import): the `traffic-processing` record carries
  `vars.resolve_strategy`; a rule carries `resolve.strategy`.

## Where each setting lives and what happens to it

| Place | `ipv6_enabled` | `dns_strategy` | `resolve_strategy` |
|---|---|---|---|
| Template (`wizard_template.json`) | default true, `#on_change` removed, new tooltip | default `""`, options with `Not set (default)`, new tooltip; `config.dns.strategy` under `#notEmpty` | removed from `internal`; declared in `traffic-processing`; rule key under `#notEmpty` |
| Screen | VPN Settings → TUN switch | DNS Settings → Strategy list: shows `Not set (default)` for the empty value instead of substituting `ipv4_only` | Traffic Processing preset form, sub-field of «Resolve destination IP» |
| Storage | `vars.ipv6_enabled` | `vars.dns_strategy` | `rules[]` record `traffic-processing` → `vars.resolve_strategy` |
| Config-affecting keys list (`SettingsStorage`) | stays | stays | removed (a preset variable) |
| Readers with a hard-coded default | six WARP/scan call sites read `'false'`, see below | DNS controller falls back to the template default (now empty) | — |
| LX Backup portable names | stays | stays, empty string allowed | removed from the list; tolerant read |
| Contract | sync 1.1.220 (`registry/vars.json`, `registry/presets.json`, `BACKUP.md` §2, `backup.schema.json`, corpus) | same | same |
| Translation of saved values | §6 | §6 | §6 + move into the preset record |
| Fixtures / golden | `fixtures/storage/{avd_v0,rich_v0}.json` and their golden backups/configs regenerate; both fixtures translate to «not set» — a case with a manual `prefer_ipv6` / `ipv6_only` / `ipv4_only`+IPv6 on is added by a test | same | same |
| l10n (`ru`, `zh` template and ui) | new tooltip | new tooltip, `Not set (default)` | new tooltip, title |
| Docs | `docs/TEMPLATE.md`, `docs/STORAGE.md`, `docs/ARCHITECTURE.md`, DNS feature spec | same | same |

### WARP server address over IPv6

Six call sites (WARP wizard, quick start, endpoint picker, scanner seed,
folder scan, subscription controller) read `ipv6_enabled` with the default
`'false'` to decide whether a random **IPv6 address of the WARP server** may
be chosen. There the switch stood for «the network has IPv6», which it no
longer means: with the switch on for everyone, a device on an IPv4-only
network would get a dead server address. These sites stop reading the
switch; an IPv6 server address is allowed only when a non-tunnel network
interface of the device has a global IPv6 address (`2000::/3`).

This is checked when the server address is chosen — a WARP node is created
or re-created, the scanner takes its seed — and not at config build. An
address already chosen is not revisited when the network changes. If the
interfaces cannot be read, the answer is IPv4.

## Edge cases

- Proxy-only mode (no TUN): no tunnel address; §2–§5 work the same.
- FakeIP on: `resolve_enabled` is off (its cascade is unchanged), the
  Resolve strategy field is greyed; its stored value is kept and returns
  when resolution is turned on again.
- Enable IPv6 turned off by hand: no address; strategies stay «not set».
- A value outside the option list in storage: shown as is in the DNS list
  is not possible — it is shown as `Not set (default)` and left in storage
  until the user saves the screen.
- Older app versions reading a new backup: an empty `dns_strategy` is
  outside their list — they show and use `ipv4_only`; the preset variable
  is unknown to them and dropped. No data loss on the new side.

## Out of scope

- The composition and names of the Russian presets; a `games` preset.
- Per-outbound strategy (`domain_resolver.strategy`), any core change.

## Acceptance

1. New profile, defaults: two TUN addresses; no `dns.strategy`; the common
   `resolve` has no `strategy`; `ru-direct` domain sets have the empty IPv6
   answer and `resolve` + `ipv4_only` before the preset rule.
2. Toggling Enable IPv6 does not change either strategy.
3. An explicit strategy reaches the config; back to «not set» removes the
   key. Same for the preset's Resolve strategy.
4. «IPv4 only» off in a preset → both of its rules disappear.
5. Existing user (`ipv4_only`, IPv6 off or absent) after the update builds
   the config of item 1; a manual `prefer_ipv6` survives; the translation
   runs once.
6. Rule: `ipv6_only` → empty answer to an IPv4 query + `resolve`;
   `ipv4_only` + `dns.forceIpv4` → one of each.
7. LX Backup round trip with the launcher's form: «not set» survives both
   ways; a root `resolve_strategy` lands in the preset record.
8. The core accepts the default config, with FakeIP and without; the VPN
   starts; a site through direct and a site through WARP open.
9. Contract corpus runner, registry guards (`portable` names, config var
   keys), golden storage tests pass.

## Verification

CI: checks green on `441180015` and `e6b58748a` (develop); full local run
9248 tests, analyze and l10n gates clean.

Emulator (2026-12-12, build-fast of `441180015`, app 2.27.0-rc.1-dev.33,
core 1.15.0-lx.1-rc.3, installed over the data of 2.26.4-dev.105) — all
items passed:

- the core accepts the config, the VPN starts, with FakeIP and without;
- update over old data: `storage_version` 3, `dns_strategy "ipv4_only" ->
  not set` in the app log, two TUN addresses, no `dns.strategy`; Workspaces
  slots translate when read, once; a manual `prefer_ipv6` / `ipv6_only`
  survives, the resolve strategy moves into the Traffic Processing record;
- DNS screen shows `Not set (default)`; Resolve strategy is greyed under a
  switched-off Resolve destination IP; «IPv4 only» in four presets adds and
  removes its pair of rules;
- a site through direct opens over IPv4, `ipv6.google.com` opens through
  WARP, the exit address through WARP is IPv6;
- rule window: the «IP version» list, `ipv6_only` answers IPv4 queries
  empty, `ipv4_only` + saved checkbox give one rule of each kind;
- LX Backup both ways, a root `resolve_strategy` lands in the preset, a
  backup of the old build brings `ipv4_only` back as an explicit value;
- WARP quick start on a network without global IPv6 picks IPv4 server
  addresses.

Local tests:

- `app/test/storage_migration/ip_version_not_forced_test.dart` — the real
  template and a stored profile of 2.23.2 (`ipv4_only`, IPv6 off) built into
  a config: defaults (item 1, also `vowifi`, `fcm-push`; `ru-inside` through
  the preset expansion), checkbox off (4), explicit strategies and back
  (3), Enable IPv6 (2), translation table, preset record, form-3 no-op,
  repeat run (5), rule versions and the launcher record (6), backup both
  ways (7) — 22 cases pass.
- `test/services/warp/device_ipv6_test.dart` (global IPv6 outside the
  tunnel, failure → IPv4), `test/screens/custom_rule_edit/preset_var_enable_test.dart`
  (Resolve strategy greyed with resolution off).
- Contract corpus runner, registry guards, golden storage tests (goldens
  regenerated; the diff reviewed), backup and preset expansion tests pass;
  l10n checkers `--strict` clean.
- `sing-box check` (an older local core, `1.14.7-lx.1` from `sing-box-lx`;
  the app ships a newer one) accepts the
  built config with `ru-direct`, `vowifi`, `fcm-push` and a rule with
  `ipv6_only`, with FakeIP and without; with FakeIP the empty IPv6 answers
  stand before the `A/AAAA → fakeip` rule.
- Not done: item 8 on a device (VPN start, sites through direct and WARP).
