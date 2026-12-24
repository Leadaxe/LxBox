# 784 — The build drops rules whose target does not exist

| Field | Value |
|-------|-------|
| Status | Done |
| Start date | 2026-12-02 |
| End date | 2026-12-02 |
| Commits | see `git log --grep "(784)"` |
| Related specs | [003-CONFIG_BUILD](../features/003-CONFIG_BUILD/FEATURE.md) P8/P9, [config-validation](../features/003-CONFIG_BUILD/FUNCTIONS/config-validation.md), [004-ROUTING](../features/004-ROUTING/FEATURE.md), [GUARDS](../../GUARDS.md) §4.4/§4.5/§4.6 |

## Problem

A routing rule whose `outbound` names a tag that is not in the config (a
raw-JSON rule on a Direction that does not exist, a preset whose `outbound`
variable names a deleted Direction, a rule that outlived its target) produced
the fatal `DanglingOutboundRef` in `validateConfig`. The whole build failed:

```
Config invalid: Rule "rules[15]" references missing outbound "All"
```

The VPN kept running on the previous config, and no new setting applied
until the user found and fixed the rule. The launcher never fails here:
`core/build/preset_outbounds.go:cleanDanglingOutboundRefInRule` quietly
removes such a rule (or retargets it to a live `route.final`).

## Diagnosis

- `validator.dart` checks `route.rules[].outbound` and `route.final` against
  the tags of `outbounds[]`/`endpoints[]` and reports every miss as fatal.
- The build had private retargets only for its own groups: replace groups
  (`retargetRulesOffDroppedReplaces`, feature 565) and link groups (feature
  033). Any other dangling target — a raw-JSON rule, a preset variable — went
  straight to the validator.
- `route.final` already falls back to `vpn-1` (early check in
  `build_config.dart`, and after the sanitiser for link groups), but the
  fallback only went to the log: `emitWarnings` reach `AppLog`, not the UI.
- DNS servers with a dangling `detour` are already dropped by the second
  fail-closed line (§441/§443) — but against the tags known at the DNS step,
  which runs **before** the graph sanitiser and chain takeover. A target those
  steps removed later dangled, and neither the sanitiser nor the validator
  looks at the DNS server → outbound edge, so the core would refuse to start.
  The launcher runs `sanitizeDNSSection` over the final tags.
- Contract registry (`app/contract/registry/warnings.json`, 1.1.193): no code
  described a routing rule left out for a missing target. `template_fragment_dropped`
  is about variable substitution and has no target parameter;
  `detour_unavailable` and `group_member_dropped` address a node, source or
  group, not a rule. No code was added to `app/contract` (synced from the
  launcher only).

## Solution

1. **Rules.** New post-step `dropDanglingRuleTargets`
   (`app/lib/services/builder/post_steps/drop_dangling_rule_targets.dart`),
   called in `build_config.dart` after the graph sanitiser and the late
   link-group retarget, before mixins. It uses the validator's predicate and
   tag set (tags of the actual `outbounds[]`/`endpoints[]` entries), so no
   rule-level `DanglingOutboundRef` survives the build. The rule is **left
   out**, not retargeted to `route.final`: the rules after it keep matching
   as if it were absent (decision on the task; the launcher retargets to a
   live `route.final` and drops only without one). Storage is untouched — the
   rule comes back with its target. Preset rules with a dangling `outbound`
   variable go through the same pass. A target that a mixin will add (mixins
   run after this step, on a copy) counts as live: when a dangling target is
   found and mixins are enabled, the step probes the mixin result for its
   tags, so a rule on a mixin-added outbound is kept.
2. **Rule name.** Taken from the owner mark of the record (`ruleOwner`,
   §771) → the rule's name in the Rules tab; a record without an owner is
   named `Route rule #N` by its position.
3. **Visible warning.** `BuildResult.droppedRuleTargets`
   (`DroppedRuleTarget {rule, target}`) and `BuildResult.routeFinalMissing`.
   `SubscriptionController` keeps them with a stamp; Home shows one SnackBar
   per build (the same pattern as "Direction matched no nodes"):
   - one rule: `Rule "%s" was left out: its target "%s" does not exist.`
   - several: `%d rules were left out: their targets do not exist.`
   - `route.final`: `Default route "%s" does not exist — traffic goes to vpn-1.`

   Each dropped rule gets the registry code `rule_target_missing`
   `{rule, target}` (contract 1.1.194, launcher `31784d00`): it goes to
   `BuildResult.buildCodes` and, as the registry line, to `emitWarnings`
   (log). The rule is not a node, so there is no addressee tag. The Home
   SnackBar has a "Show" action that opens the warnings sheet with the
   registry texts (cause and fix).
4. **`route.final`.** Both existing fallbacks now also set
   `routeFinalMissing`; a third generic check after the sanitiser moves any
   `route.final` that is not a written tag to `vpn-1` (if `vpn-1` is written;
   otherwise the validator still catches it).
   Contract 1.1.257: a stored `reject` or `drop` (a backup can bring them)
   goes to `block`, `direct` goes to `direct-out`, with a line in the log and
   no SnackBar; Default traffic shows that outbound. The stored value stays.
5. **DNS.** `healLateDanglingDnsDetours`
   (`post_steps/heal_detour_dropped_dns.dart`) reruns the second fail-closed
   line over the final tags after the sanitiser: a DNS server whose `detour`
   is no longer written is dropped, a group emptied by that is dropped, and
   the references are healed by `healDetourDroppedDnsRefs` (rules → `reject`,
   `dns.final` → stub, resolvers → replacement). Nothing dangling — not a
   byte changes.
7. **DNS servers on Home.** A server dropped for a dangling `detour` — at
   the DNS step (`resolveDnsServersBodies`, out-parameter
   `droppedDetoursOut`) or by the late pass (`droppedOut`) — goes to
   `BuildResult.droppedDnsDetours` (`DroppedDnsDetour {server, detour}`) and
   into the same Home SnackBar:
   - one server: `DNS server "%s" was left out: its detour "%s" does not exist.`
   - several: `%d DNS servers were left out: their detours do not exist.`

   Before this the drop was only in the log.
6. **Validator.** Unchanged: it stays the last line for mixins (applied after
   the build's sanitisers by design) and for configs that bypass
   `buildConfig`.

8. **Stale notice (emulator, dev.78).** After the "Show" button was added,
   the Home notice kept showing the first build's result ("3 rules… /
   Default route "Nope4"…") on every later rebuild, also in another
   workspace. Cause: a Flutter `SnackBar` with an `action` defaults to
   `persist: true` — no timeout — so the first notice stayed on screen and
   every fresh one queued behind it in the app-wide `ScaffoldMessenger`.
   Fix: the notice moved to `home/widgets/rule_targets_snack.dart`
   (`RuleTargetsSnack`) with `persist: false`; a new build result closes
   the previous notice if it is on screen, an empty result closes it and
   shows nothing, and Home closes it when the scene goes (workspace switch
   recreates `HomeScreen`). The controller replaces the result on every
   build, an empty one and a rejected (fatal) build included. The template
   warnings snack had the same `persist` default and got `persist: false`
   too.

## Risks and edge cases

- A rule that the user meant to catch traffic now silently does not, apart
  from the SnackBar and the log. This is the trade the task accepts: one rule
  must not freeze every other setting.
- Mixins can still introduce a dangling target; that remains fatal (the
  validator sees the mixin result).
- A raw-JSON array rule yields several records with the same name; each
  dropped record is listed under that name.
- Nested `rules` of a `logical` rule carry no `outbound` in sing-box; only
  the top-level target is judged, exactly like the validator.

## Verification

- `app/test/builder/dangling_rule_targets_test.dart`:
  - a raw-JSON rule on the missing Direction `All` → the build passes, the
    rule is gone from `route.rules`, its neighbour stays,
    `droppedRuleTargets == [To All → All]`, `buildCodes` holds
    `rule_target_missing {rule: To All, target: All}`, no
    `DanglingOutboundRef`;
  - the `bittorrent` preset with `outbound = vpn-9` → dropped, named by the
    rule;
  - `route_final = Gone` → `route.final == vpn-1`, `routeFinalMissing == Gone`;
  - nothing dangling → nothing dropped;
  - a rule on an outbound that a mixin appends → kept, nothing reported;
  - `dropDanglingRuleTargets` on a raw config: a record without an owner is
    named by position, live targets (outbound and endpoint) and action-only
    rules stay;
  - a template DNS server with `detour: vpn-ghost` in a full build →
    dropped, `droppedDnsDetours == [via_ghost → vpn-ghost]`;
  - `resolveDnsServersBodies` reports the dropped server and its detour;
  - `healLateDanglingDnsDetours` reports `(server, detour)`;
  - `healLateDanglingDnsDetours`: a server with a dangling `detour` and a
    group emptied by it are dropped, the DNS rule becomes `reject`,
    `dns.final` is replaced with the stub; nothing dangling → byte-identical.
- `app/test/screens/home/rule_targets_snack_test.dart`: a notice with
  "Show" (3 rules, `Nope4`) followed by one with only `Nope5` — only
  `Nope5` is on screen and it times out; an empty result and `dismiss`
  close the previous notice. The build sequence (dangling rules + `Nope4`,
  then no rules + `Nope5`) returns only the second build's result.
- Contract gates: `check_contract_lock` matches, `test/contract/` green,
  `ui_check` and `hardcoded_check` clean.
- Related suites run locally: build mixins, validator, detour/Direction gates, DNS
  fail-closed, custom rules, link groups, replace groups, migrations that
  heal Direction references, preset expansion, rule hits — green.
- Emulator scenario: Rules tab → add a raw-JSON rule
  `{"domain_suffix": ["example.com"], "outbound": "All"}` (no Direction
  `All`) → save. Expected: the config is rebuilt and applied (no "Config
  invalid" / "Config rebuild failed"), Home shows the SnackBar naming the
  rule and `All`, `route.rules` in the config view has no rule with
  `outbound: "All"`, the rule is still in the Rules tab.

## Unresolved / follow-up

- None. The registry code was added by the launcher in contract 1.1.194;
  its `dart` key names this task, not a code path — the registry gates do
  not check that key.

## Emulator acceptance

Passed on dev.79 (9a626c00e); the full report is qa-784-recheck-results.md in the shared session notes folder.

- A raw-JSON rule pointing at a missing target is left out of the config. The rule stays in storage, Home shows a notice, and the build log has the `rule_target_missing` code.
- `route_final` pointing at a missing target falls back to vpn-1, and Home shows a notice.
- A DNS server whose detour is missing is left out of the config; the VPN resolves through the remaining servers.
- After switching workspaces, every rebuild shows only its own result; the previous build's notice never appears.
