# 790 — A rule or a DNS server can go straight to a server, a Tailscale node, a chain or an auto group

| Field | Value |
|-------|-------|
| Status | Done |
| Start date | 2026-12-03 |
| End date | 2026-12-03 |
| Commits | see `git log --grep "(790)"` |
| Related specs | [004-ROUTING](../features/004-ROUTING/FEATURE.md) · [005-DNS](../features/005-DNS/FEATURE.md) · [026-DIRECTIONS](../features/026-DIRECTIONS/FEATURE.md) · [033-LINK_GROUPS](../features/033-LINK_GROUPS/FEATURE.md) · tasks 782, 783, 784 · launcher SPEC 205 |

## Problem

Users want a rule to go to one particular server without creating a Direction
for it. Rule targets and DNS detours offered only `direct`, Directions,
`block` and Reject. Targets other than Directions were not offered because
subscription node tags change on every refresh. Since 2.26.2 the build drops a
rule whose target is missing and shows a warning (task 784). Deleting a
Direction or a group asks for a replacement target (task 783). With these two
safeguards, a rule can point at targets whose tags do not change on their own.

## Allowed targets ("Servers")

- **Server**: a single root server (`UserServer` record, not in a folder or a
  subscription) without a record tag prefix. Hop nodes inside the record are
  not offered. The launcher does not apply a tag prefix to a root node, so a
  prefixed server would have different final tags on the two sides (AI PM,
  03.12.2026: tag parity with the launcher). Setting a prefix on a server that
  is already a target takes it out of Servers: its rules are left out by the
  build with the task 784 warning, DNS servers drop out; references are not
  moved to the prefixed tag.
- **Tailscale node**: a root Tailscale record.
- **Hop chain**: a root chain.
- **Auto group**: a link group (feature 033), including one whose members are
  folders or subscriptions.

Only enabled targets are offered: an enabled record with an enabled main node,
an enabled chain, an enabled group. Subscription and folder nodes are not
offered: their tags change on refresh.

A server or Tailscale node whose final tag got a collision suffix (`-1`, `-2`,
because another source has the same tag) is not offered. Its tag depends on
the order of sources and would change without the user doing anything.

A rule that already points at a target outside this list (from a backup, a
raw-JSON body, a disabled server) is shown with its tag, as before (task 782).

## Where the choice is offered

- the Action of an own rule, in the editor and in the row picker on the Rules tab;
- the outbound variable of a preset rule;
- the detour of an own DNS server;
- the outbound variable of a template DNS server.

Default traffic (`route.final`), the delete replacement choice, and the
Direction and group editors are unchanged. They still offer only `direct`,
Directions and `block`.

## UI (approved by the owner, do not change)

The Action field (`app/lib/widgets/outbound_picker.dart`). The list is
two-level, three groups with headers (owner decision 03.12.2026, accepted live
in the launcher, SPEC 205 §10):

- **System**: `direct`, `block`, Reject and, for a rule, Resolve only (what
  the field has; a DNS detour has only `direct`). Always open, not collapsible.
- **Directions**: all Directions (and a current target that is in no group,
  shown by its tag). Always open, not collapsible.
- **Servers (N)**: collapsed by default.

Within Servers:

- A tap on it expands the list of servers in place. The menu stays open.
- A server row has the name on the left and the kind on the right: the protocol
  in its usual spelling, the same set as the launcher (VLESS, VMess, Hysteria2,
  OpenConnect, MASQUE, WireGuard, AmneziaWG…; unknown — upper case; owner,
  03.12.2026),
  "Tailscale", the group mode emoji (as on the Servers screen) and the mode
  name as in the launcher, Latin in every language, with "· N" (for example
  "🎯 fastest · 3", "🔻 failover · 4"; N is the member count), or "chain · N"
  (N is the position count).
- With no such servers the item is absent.
- When the current target is in Servers, the section opens already expanded.
- The closed field shows "name · kind".
- Texts are English only.
- The target of a disabled rule or preset, or of one waiting for its rule
  sets, can be picked; picking it does not enable the rule (owner, 03.12.2026,
  as in the launcher). The row picker on the Rules tab was never greyed out by
  these states, and the choice only rewrites the target.

The standard `DropdownButton` cannot expand a section. The picker opens its own
menu (`showMenu`) with the group headers and the collapsible section. Places
outside rule targets and DNS detours (the delete replacement choice) keep the
previous dropdown.

## Behaviour

- **Build.** The rule `outbound` and the DNS `detour` hold the final tag:
  the tag the server, Tailscale node, chain or group has in the config. The build
  needs no change: the target is in `outbounds[]`/`endpoints[]`.
- **Missing target.** The existing mechanisms apply. A rule whose target
  is not in the config is left out with the warning on Home (task 784). A DNS
  server whose detour is not in the config is not emitted (005 · P2). A rule
  on a disabled or empty group goes to `route.final` (033, as today).
- **Delete.** Deleting a root server, a Tailscale node, a chain or a group
  that rules or DNS servers point at shows the task 783 confirmation. It lists
  the references and offers one replacement target, `vpn-1` by default. The
  replacement choice is the same as for a Direction (`deleteReplacementTags`):
  `direct`, enabled Directions, `vpn-1`. Without such references the
  confirmation stays as it was.
- **Rename.** Renaming a server or Tailscale node, or renaming a chain or
  group, moves the rules and DNS servers to the new final tag (a prefix
  change does not: see Allowed targets). Groups and chains already do this. Servers do it in this task.
  A server renamed while it is turned off moves them too, to the tag it gets
  when turned on (fixed 2026-12-19; before, they kept the old name and were
  left out by the build). They stay where they are when the old or the new
  name belongs to another target (a server that is on, a group, a chain) or
  the old name is also carried by another server that is off.
- **Backup.** The target is the final tag in `body.outbound` of a rule and in
  `detour` / the `outbound` variable of a DNS server. The import already counts
  root node, group and chain tags as known targets (`lxImportKnownTargets`,
  contract BACKUP.md §3, D-117). The contract form is unchanged. Confirm with
  the launcher session.
- **Rule exchange file.** The import of `lxbox-rules-*.json` accepts a target
  from Servers as is; before, it moved the rule to `vpn-1` and disabled it.

## Solution

1. `app/lib/services/rule_target_servers.dart`: `RuleTargetServer {tag, kind,
   detail, count, mode}` and `collectRuleTargetServers(lists, chains, groups,
   directions)`. Final tags come from `computeNodeLinkPool(...).finalOf`. The
   result keeps enabled root servers whose final tag equals the display tag,
   enabled root chains and enabled groups.
2. `OutboundPicker` gets `servers` (default empty). When non-empty: an
   `InputDecorator` field showing "name · kind", and its own popup menu with
   the collapsible section (expanded when the value is among the servers).
3. Wiring: Routing screen (row picker, editor, preset variables), DNS tab
   (own server detour, template server variable).
4. Storage:
   - node rename and prefix change call `_retargetOutboundRefs` with the map of
     final tags before → after;
   - `nodeDeleteImpact` and the replacement for root server deletion (`removeAt`);
   - `chainDeleteImpact` and `_deleteChain(tag, {to})`.
5. Delete dialogs: the root server list menu, the server screen and the chain
   editor use `showDeleteRetargetDialog` (`app/lib/screens/target_delete_confirm.dart`).
   Without references the previous confirmation stays.
6. Rule exchange import: the valid targets add the Servers tags.
7. Debug API: `DELETE /chains/{tag}?target=T` and `DELETE /subs/{id}?target=T`
   (single server), default `vpn-1`, other targets → 400; `healed.target` in
   the response.
8. Build: `findCapturedTargets` and the `rule_target_not_root` code;
   `BuildResult.capturedTargets` → `SubscriptionController.capturedTargets` →
   the Home SnackBar (`rule_targets_snack.dart`).
9. Contract synced to 1.1.200 (launcher `a99d99a1`; 1.1.199 — `rule_target_not_root` drops the rule; 1.1.200 — `dns_detour_not_root` for a DNS server): BACKUP.md §3
   and NODE_LINK.md §9.2 allow a root node as a rule target; the code
   `rule_target_not_root`. The backup form is unchanged: the target is the
   final tag string in `body.outbound`, DNS `detour` and `vars.outbound`.

## Risks and edge cases

- A DNS detour to a Tailscale endpoint or a chain: the build lets it through,
  and the core must accept it. Checked on the emulator.
- A group with no members is not emitted. A rule on it goes to `route.final` (033).
- Tag capture. Tags are allocated in source order. If a source ABOVE the
  server later emits a node with the same tag (a subscription refresh, a new
  server, a reorder), that node takes the tag and the server becomes `NL-1`.
  A rule on `NL` would then go to the other node. Tags are not reserved (that
  would change allocation for everyone, AI PM 03.12.2026). Subscription nodes
  are not allowed as targets (owner, 03.12.2026), so the build treats this
  like a missing target: a rule whose stored target, or a non-preset DNS
  server whose detour, is the final tag of a subscription or folder node is
  left out of the config (the DNS server drops out with its rules, as in
  005 · P2), storage is untouched. A rule gets the registry code
  `rule_target_not_root` {rule, target} (contract 1.1.198), a DNS server
  `dns_detour_not_root` {server, target} (contract 1.1.200; the same as the
  launcher), a line in the build report and the Home SnackBar ("Rule "X" was
  left out: its target "NL" is a node of "Work", not your server. The server
  may have been renamed.", Show opens the registry entry).
  Rules that a preset spreads over nodes (§578) have no stored target and are
  not checked (`findCapturedTargets`,
  `app/lib/services/builder/post_steps/drop_dangling_rule_targets.dart`).
- A chain the build cannot emit for static reasons (fewer than two
  positions, a repeat, a self reference — `chainEmitError`) is not offered. A
  chain dropped by the build for a dynamic reason (chain takeover: a node used
  in two chains) is still offered; a rule on it is left out with the task 784
  warning (QA 790, `chok731`).
- Deleting a server that is a chain position: the confirmation lists the
  chain under "These lose the link" (QA 790); a chain left with one position
  is not emitted (§393 D2).
- Moving a server into a folder or disabling it takes it out of Servers
  without a question; its rules are left out by the build with the task 784
  warning, DNS servers drop out (005 · P2).

## Verification

- Unit: `test/services/rule_target_servers_test.dart` (root only, enabled
  only, suffixed node skipped, kinds and counts, rename and prefix map, every
  target is a known backup import target);
  `test/services/delete_retarget_storage_test.dart` (chain impact, delete to
  the chosen target, invalid target, retarget by map);
  `test/subscription/server_target_retarget_test.dart` (controller: rename via
  `updateConnectionAt`, `removeAt(to:)`, invalid target);
  `test/builder/captured_rule_targets_test.dart` (tag capture: a folder above
  the server takes its tag — the rule and the DNS server are not in the
  config, `rule_target_not_root` for both; the server above the folder — the
  rule stays, no warning);
  `test/screens/home/rule_targets_snack_test.dart` (the capture line and Show).
- Widget: `test/widgets/outbound_picker_servers_test.dart` — `servers: null`
  keeps the dropdown; System and Directions headers, System above Directions,
  a header is not selectable, no Servers group without servers; collapsed, expands in place without closing; a server row
  selects; expanded for a server value; the closed field shows "name · kind";
  a long name in a row without width does not break the layout.
- Emulator (qa-emulator session):
  1. A rule to a single server, to a Tailscale node, to a group, to a chain:
     the traffic goes there (connections show the outbound).
  2. A DNS server detour to a server, a Tailscale node and a chain: the
     VPN starts and the queries go through it.
  3. Delete a server with a rule on it: the confirmation lists it, `vpn-1`
     preselected; after Delete the rule is on `vpn-1`.
  4. Screenshots of the closed field and the expanded list.

## Unresolved / follow-up

- None.

## Found in QA: URL Check routed a domain rule by `route.final`

QA item 3: with a domain rule on a single server, URL Check (Diagnostics)
showed the route stage `rule: final`, `outbound: vpn-1`, `domain_origin: none`,
while the real request went by the rule. The same for any domain rule.

- **Cause (L×Box).** The test request (`StartConnectionTest`) had a package
  name and `appDNS`, but no inbound. With `appDNS` the core connects to the IP
  from the DNS answer; only sniff gives it the domain, and the template's
  sniff rule is bound to an inbound (`tun-in` for vpn and vpn_proxy,
  `mixed-in` for proxy, `wizard_template.json`). Without an inbound sniff did
  not fire. The kernel session proved it with a test (`79c15701f`, `lx`).
- **Fix.** The URL Check request (`BoxCommandClient.startConnectionTest`) and
  the assistant's URL check (`AssistantCore.runUrlCheck`) set the inbound of
  the current mode: `ConnTestInbound` (`app/android/.../vpn/ConnTestInbound.kt`),
  from the Dart mirror `has_tun`. The domain is not substituted in the core:
  with sniff off that would misreport the other way (AI PM).
- **"Any app" (no app chosen).** Entering through `tun-in` without a package,
  the test was caught by the Unknown traffic preset (`inbound: tun-in`,
  `invert package_name_regex "^"` → `direct-out`) and showed a path past the
  VPN that no real app has (QA, dev.23). Real traffic in the TUN always has an
  owner, so "Any app" now carries a synthetic package
  `lxbox.connection-test.any-app` (`ConnTestInbound.packageFor`): it matches
  "some package" and no per-app rule names it. In the "only selected apps"
  VPN mode the core marks it `excluded_from_vpn`, which is true for an app
  outside the list.
- **Connect depth.** The test sends no payload at Connect, so sniff has no
  SNI and domain rules cannot match there; only HTTP (Full) shows the route of
  a domain rule. The core is not changed (AI PM). On Connect the result shows
  one line under the summary, in the style of the neighbouring notes: "Connect
  sends no data, so rules by domain are not matched. Use Full to see the route
  of a domain rule." (text by the AI PM; ru, zh).
- **Assistant summary** (`/assistant/check-url`, AppFunctions) took the first
  `route` stage. A DNS server with a detour adds a nested `route` under
  `app_dns` before the root one, so the summary named the DNS detour (MASQUE)
  while the tree showed the request's own route. It now takes the root `route`
  stage (`parent == 0`, as the core's findings), `AssistantLogic.routeFromStages`;
  test `AssistantLogicTest.routeFromStagesTakesRootRouteNotNestedDns`.
- **Other checks.** The node check (`getURLViaOutbound` / test with an
  outbound tag) does not route. STUN and Network Quality "Core: routing rules"
  enter the router with a domain destination (`started_service_nq_lx.go`,
  STUN the same), so domain rules match without sniff; they have no inbound
  parameter in the API — only rules bound to an inbound would differ.
- **Tests.** `android/app/src/test/.../vpn/ConnTestInboundTest.kt` (mode →
  inbound; CI does not run Kotlin unit tests);
  `app/test/vpn/conn_test_inbound_template_test.dart` (the template's sniff
  inbounds are exactly the tags `ConnTestInbound` uses).
- **Emulator** (qa-emulator, dev.25, `55919f318`): vpn mode — "Any app"
  example.com on Full and Connect → `final` → vpn-1 (no longer unknown-apps);
  ifconfig.me on Full → `rule_set=Rule 790` → MASQUE, domain by sniff; on
  Connect → `final` with the note; with Chrome the same. Proxy mode — inbound
  `mixed-in`, the same routes. The assistant summary matches the root route.

## Update 2026-12-19: folder servers as targets

Owner, 19.12.2026: rules should offer folder servers the same way the detour
picker does, in both apps. The look below: «да, согласен, делаем в таком
виде». **Status:** implemented in L×Box on a branch, contract 1.1.233 (launcher
branch `claude/folder-rule-targets`, not merged there yet). Not checked on the
emulator.

**Before → after, the target picker** (rule Action, DNS server detour, the
outbound variable of a preset rule and of a template DNS server):

```
Before                     After
System                     System
  direct, block, Reject      direct, block, Reject
Directions                 Directions
  VPN ①                      VPN ①
▸ Servers (4)              ▸ Servers (4)
                           ▸ 📁 Work (5)
                           ▸ 📁 Home (3)
```

- One collapsed branch per enabled folder, in the order of the sources, after
  Servers, as in the Detour server picker (239). It expands in place and is
  already expanded when the current target is in it. The search covers folder
  servers too. The row and the closed field look like those of a server:
  name · kind.
- Offered: an enabled member that parses. Not offered: a member that is off,
  an auto node or a hop chain of the folder, a member whose final tag got a
  collision suffix, any subscription node. A folder with nothing to offer has
  no branch.
- Default traffic is unchanged.

**Storage.** The same string: the final tag, for a member it is the folder
prefix + its tag. No new field in the backup or the rule exchange file. A
member tag is stable: a folder has no refresh, only the user changes it.

**References follow the user's actions** (one map of final tags before →
after, `serverTargetMoves`):

| Action | Rules and DNS servers on the server |
|---|---|
| rename of the server, Find & replace, change of the folder prefix | move to the new final tag |
| move into a folder, out of it, to another folder, ungroup | move to the new final tag |
| the server or its folder is turned off | stay; left out of the config with the task 784 warning until it is back |
| the new final tag has a collision suffix | stay on the old tag; left out of the config |
| delete of the server, of several, of the folder with its servers | the replacement question of task 783, `vpn-1` by default |

**Tag capture.** A subscription node holding the target tag: the rule is left
out, as today. A folder member holding it: allowed, except when another own
server (standalone or in a folder) has the same final tag before suffixes: it
is unclear which one was meant, so the rule is left out with
`rule_target_not_root` (DNS server: `dns_detour_not_root`), and the picker does
not offer such a server. A namesake counts when it goes into the config or is a
standalone server that is off; a folder server that is off does not count, so a
turned-off copy of a folder (Duplicate) does not break the rules of the
original.

**Code.** `app/lib/services/rule_target_servers.dart` (`serverTargetTags`,
`folderTargetTags`, `serverTargetMoves`; the pool of all nodes is computed only
when a rule or a DNS server holds a tag that changed); the picker —
`app/lib/widgets/outbound_picker_servers.dart`; deletion —
`confirmTargetDelete`, `confirmFolderTargets`; Debug API — `?target=` of
`DELETE /folders/{id}` and `DELETE /folders/{id}/members/{idx}`.

**Import** (contract 1.1.233, BACKUP.md §3; `LxFileTargets`). A target of the
file is looked up in this order: root names of the file, the servers of its
folders, the names of the receiver. A name that the merge itself gave is not a
name of the receiver.

- A standalone server of the file: the target becomes its tag after the merge
  (`DE` landed as `DE-2`, or was recognised by its body under another name).
  Two under one tag: the first. The name of a Direction, a fold, a chain or a
  group of the file is stronger. Links of nodes and chains (`{tag}`) follow the
  server the same way.
- A folder server has two names in a file, `WorkDE` (launcher) and `Work DE`
  (L×Box), both with the postfix of the folder. One match is taken even if it is
  off. Of several, the only one that is on; several on, or all off: unclear.
  Also unclear: a root name or another server has its final tag here.

An unclear or unknown target: the value stays, the rule or the DNS server
arrives turned off with `backup_unknown_outbound`, `reason` `ambiguous` or
`not_found`; the import preview has its own text for `ambiguous`. The same for
the parts of a JSON rule and the outbound variables of presets, where only an
unclear target turns the rule off. `route.final` does not take folder servers.

A server that the import ADDS gets a free name (BACKUP.md §9 item 2, the owner's
decision of 19.12.2026): its final tag is compared with every node and root name
here, the ones that are off too, and with the other servers of the file; a taken
one gets `-2`, `-3` on the raw tag. Names are given to standalone servers first,
then to the folder servers that are on, then to the rest. A node that was here,
or was recognised by its body, keeps its name. Names of subscription nodes are
not in the storage, so `cachedSubscriptionNodeTags` reads them from the saved
responses, in a separate isolate.

**Deletion through the Debug API** (owner, 19.12.2026). `DELETE /subs/{id}`,
`DELETE /folders/{id}` and `DELETE /folders/{id}/members/{idx}` no longer move
the references to `vpn-1` silently: when a rule, `route_final` or a DNS server
uses a deleted server and `?target=` is absent, the answer is 409, `error` and
`conflicts` name the references, nothing is deleted. A server that is off
counts too, in the app as well: its rules are asked about. `keep_servers=true`
needs no target. Deleting a direction, a chain or a group keeps the `vpn-1`
default.

**Verification.** `rule_target_servers_test.dart`,
`captured_rule_targets_test.dart`, `server_target_retarget_test.dart`,
`outbound_picker_servers_test.dart`, `folders_handler_test.dart`.

**Order of work.** 1) the contract: the two norms above, the texts of the two
codes (they call the target "a subscription node"), a corpus case; 2) the
launcher and L×Box; 3) both apps released close to each other: an app without
this change leaves a rule on a folder server out of the config.

## Update 2026-12-19: every own server has its own name

Owner, 19.12.2026: «лучше имена собирать сразу уникальными — в обоих проектах»,
the look of the window — «да все так». Contract 1.1.234, NODE_LINK.md §3.

**Was.** L×Box saved two own servers under one name, and the build gave the
second one `-1`, `-2` in the order of the sources.

**Rule.** The final name (container prefix + tag, without the build suffix) of
an own server differs from every other own server (standalone and in folders,
the ones that are off too), auto node of a folder, hop chain, auto group,
Direction and its `-auto`, "Replace with a group" name and built-in tag. Nodes
of subscriptions do not count: their set changes by itself.

| Action | When the name is taken |
|---|---|
| Save of one server: the node screen, the editor in a folder, the Network tab | the window below; nothing is saved until the name is free. A name that was a duplicate before the edit is checked the same way |
| adding: paste, file, link, form, WARP, snapshot of a subscription, Debug API | a free name at once, no window |
| move into a folder, out of it or between folders, dissolving a folder, Duplicate folder, Find & replace | a free name at once, no window; rules, DNS servers and links follow the server. The preview of Find & replace shows the final name, also when one rule gives several servers the same name |
| `raw` in the Debug API | 409 with the free name in `suggested`, nothing is saved |

```
Name already taken
“NL” is already in the folder “Work”.
Every server needs its own name.
New name:
[ NL-2                         ]
                   Cancel   Save
```

The first line for the other owners of the name: `“%s” is already the name of a
server outside folders.`, `“%s” is already the name of a Direction, chain or
group.` The field is filled with the first free `X-2`, `X-3`. Save is off while
the name in the field is taken or empty. Cancel returns to the edit, the text
stays. Where a switch or a choice is written at once (the Network tab,
Masquerade, Edit JSON, Edit INI), Cancel leaves the node as it is stored: no
unsaved edit, the same tab.

**Where.** `services/server_names.dart` (`ServerNames`: taken names, holder,
free name), `_nameTaken` and `_freeNewNames` in
`subscription_controller/folder_ops.dart`, `widgets/name_taken_dialog.dart`
(`saveWithFreeName`).

**A record with several nodes** (a list of links, a JSON document). On adding,
every node gets a free name: the first one in the record, the others in the
text. On Save only the name of the record, that is of its first node, is
checked. A `vpn://` key with several servers keeps the names of all but the
first: they are inside the key.

**Change of the folder prefix** (contract 1.1.236, launcher `52aac21c`). No
window: a server of the folder, off too, whose new final name is taken outside
the folder gets a free raw tag (`DE` → `DE-2`) at once; links, rules and DNS
servers follow it. The other servers of the folder keep their names, two
namesakes inside it as well. Both ways of writing the prefix, the folder screen
(when the field loses focus) and `PATCH /subs/{id}` of the Debug API, go
through `relinkServerTagPrefix`, which calls `_freePrefixedNames`. The norm also
unlinks a copy of a subscription node on rename; L×Box does not store that link
(`origin.sub_url`), so there is nothing to unlink.

**Not covered.** Names duplicated in storage stay until the server is saved or
the prefix of its folder changes; until then the build gives the suffix, as
before. Changing the tag prefix of a standalone server does not check names.

Tests: `app/test/subscription/unique_server_names_test.dart`,
`app/test/services/debug/folders_handler_test.dart`,
`app/test/widgets/name_taken_dialog_test.dart`.

## Docs to update

- `docs/spec/features/004-ROUTING/FEATURE.md` (+ ru): P21, the Rule target row.
- `docs/spec/features/004-ROUTING/FUNCTIONS/rule-actions.md`, `rule-transfer.md` (+ ru).
- `docs/spec/features/005-DNS/FEATURE.md` (+ ru): `detour` choice, P2 heal on delete.
- `docs/spec/features/033-LINK_GROUPS/FEATURE.md` (+ ru): a group is a direct rule target.
- `docs/api/debug-api-reference.md`: `DELETE /chains/{tag}?target=`, `DELETE /subs/{id}?target=`.
- Release notes draft: `docs/releases/next-draft-rule-target-servers.md`.
- `CHANGELOG.md`, `ARCHITECTURE.md`: none (the draft goes into the release notes at release time).

## Update 2026-12-27: a replaced folder is a target; the target window

Owner, 27.12.2026: "самое главное, что в рулах нельзя выбрать"; "так автоузел
надо же к папке привязять , может ее выбираемой сделать?"; "выбор направления /
узла и прочее мы в лаунчере в центр экрана перенесли из выпадашки"; approved
with the mockups: "да мне нравится. оба ответа да".

### A replaced folder or subscription (565F, `replace`)

- **Offered** in every list of rule targets and DNS detours, all three modes
  (Manual, Auto, Both), when its source is on, has at least one server that is
  on, and the build gives the group its name (no `replace_tag_conflict`). The
  target is the group name. The twin `<tag>-auto` of Both is not offered.
- **Row.** The folder row itself is the target: a tap on it picks the group,
  the arrow on the right expands the servers of the folder. The right side is
  the auto mode and the number of servers ("🎯 fastest · 2"); Manual shows
  "manual · N", Both "both · N". The row is titled with the
  name of the folder or subscription; a group name that differs is small under
  it (on the right there is no room beside the mode on a phone), the closed
  field shows the folder and the mode, search finds both (as in the launcher, AI PM 27.12.2026). A subscription has no arrow: its nodes are not targets.
- A folder that is not replaced only expands, as before. Servers of a replaced
  folder stay targets.
- **Off or empty folder**: the rule goes to `route.final`, as for a link group.
- **Rename**: references follow (task 820).
- **Turning the replacement off, deleting the folder or subscription** (with
  or without keeping its servers) while a rule, `route.final` or a DNS server
  uses the group: the task 783 confirmation with one replacement target.
  Detours, chains and groups that lose the link are named in the same
  question, also when no rule uses the group (`lost_detours` in the API).
  Changing the mode asks nothing.
- `Default traffic` and the replacement choice still offer no groups and servers.

### Directions

- A group the node filter already lets in is shown ticked and greyed under
  Replace groups: "already in by the node filter". Nothing is stored.
- Turning a replacement on (it was off): the group is added to `include` of
  each Direction that had a server of this source by its filter and whose
  filter does not let the group name in. Other Directions do not change;
  stored settings are not migrated.
- Turning it off or deleting the source removes the group name from `include`,
  unless another root name carries it.

### Target window

One centred window replaces the drop-down lists and the bottom sheets that
choose an exit: rule and preset targets, DNS detour, Default traffic, the
replacement on delete, detour, chain position, group member, Through in
Diagnostics. Lists of modes, types and intervals stay.

Direction on Home had this window in 2.27.4 and is a drop-down list again
(owner's decision, 29.12.2026: "на главной мне не нравится новый выбрр, хочу
вренуть выпадашку"): under the field, Networks last, unavailable while the VPN
is off or busy. The other places keep the window.

- Title, ×, a search field (no autofocus) and the list. At most 3/4 of the
  screen high; only the list scrolls. Above the keyboard it shrinks; on a low
  screen it takes the height there is.
- Folders are collapsed; the branch of the current target is open and the
  list is scrolled to it. The current target has a check mark.
- Search goes over all sections, collapsed ones too.
- **Detour uses the same rows** (owner, 27.12.2026: "и в детурах выбор такой
  же, верно?"): a replaced folder is a selectable folder row instead of the
  separate section Replace groups (task 756). The group of the holder's own
  source is not offered; a target that leads back is greyed, as before.

### API and the assistant

- `GET /groups` also lists replaced sources that are targets: `{tag, enabled,
  group_type, replaces: {folder_id, kind, name, mode}, members, strategy}`.
  PATCH and DELETE of such a tag → 409 naming `PATCH /subs/{id} {"replace"}`.
- `POST /groups` with all the servers of one source that is already replaced
  creates it; `note` in the answer names the ready group (not a refusal, as in
  the launcher, AI PM 27.12.2026).
- `PATCH /subs/{id} {"replace": null}` and the deletion of the source with
  references → 409 with the list; `?target=` moves them.
- A rule can be pointed at one server of a folder as well (owner, 27.12.2026:
  "или узел папки"): the summary gives each server the name to use in a rule.
- `/help` says that the name of a group works as `outbound` and DNS `detour`.

- **The assistant aims at the folder, not at a Direction around it** (owner,
  28.12.2026: "А чё создает через направление? Могла бы и через папку
  делать."): no new command, the answers it reads
  first say it. `GET /assistant/overview` has `sources` next to `directions`;
  there, in `GET /subs`, `/folders`, the answer of `PATCH /subs/{id}` and the
  summary for the chat each folder and subscription has `rule_target`: the name
  to use, or null with `make_group` {method, path, body}. The name in
  `make_group` is free, so the replacement and the rule go in one batch, with
  one consent. No new screens.

### Verification of the update

Unit: targets (three modes, off, empty, name conflict, subscription), turning
on and off with Directions and references, API set and unset. Widget: pick the
folder, expand it, search, a list longer than the screen, open keyboard.
Emulator: a rule through the group carries traffic; deletion with a rule;
chain positions over a subscription of several hundred servers; the assistant
asked for "an auto node on WARP" makes no second group.
