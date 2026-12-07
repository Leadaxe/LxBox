# 791 — A folder member lost the entries its node dials through

| Field | Value |
|-------|-------|
| Status | Done — seven parts, all in develop, CI green, the emulator check passed. The core overwriting three bytes of the noise packets with `reserved` is tracked by the core, not here |
| Start date | 2026-12-03 |
| End date | 2026-12-03 |
| Commits | see `git log --grep "(791)"` |
| Related specs | tasks 234F (server folders), 454/456 (node source), 404 (relay chains), 488 (`freedom` dialer target) |

Reported on 4PDA on 01.12.2026 (post 146294193): an Xray config from the
WARP generator `nellimonix/warp-config-generator-vercel` works in the root
of the servers list and turns into "Unreadable entry" in a folder — both
when pasted into the folder and when moved there from the root.

## Problem

A JSON document may hold a node that dials through another entry of the
same document:

- Xray: `streamSettings.sockopt.dialerProxy` names a sibling outbound — a
  relay (vless, trojan, socks, …) or a `freedom` entry with `fragment` /
  `noises`;
- sing-box: `detour` names a sibling outbound or endpoint.

A server in the root stores the whole document, so the reference resolves.
A folder member stores the text of one node, and that text was the node's
own entry alone (`NodeSpec.rawSource`). The entry still names its target,
the target is not in the text. On the next read the member's text is parsed
alone, the target is not found, and the parser drops the node
(`dialer_proxy_unusable` for Xray, the missing-detour verdict for sing-box):
dropping is the contract rule that keeps traffic from going direct past a
relay. The member has no node and is shown as "Unreadable entry".

All three ways into a folder build the member text the same way and are
affected:

| Way in | Place |
|--------|-------|
| Paste / file into a folder | `addMembersToFolder`, `folder_ops.dart` |
| One-time import by URL | `addUrlSnapshotToFolder`, `folder_ops.dart` |
| Move a server from the root | `moveServerToFolder`, `folder_ops.dart` |

Moving from the root also loses data: the root record with the whole
document is removed, the member keeps one entry, the move has no undo.

The generator's config is one case of it: outbound `warp`
(`protocol: wireguard`) with `dialerProxy: "noise-out"`, and `noise-out` is
a `freedom` entry with `noises`.

## Diagnosis

Reproduced by parsing, not on a device.

- A config built by the generator's `lib/builders/xray.ts`: the document
  gives one `WireguardSpec`; `FolderMember(raw: node.rawSource).node` is
  `null`, the reason in `dropped[]` is `dialer_proxy_unusable`.
- Contract corpus `body/xray`: `dialer_proxy_freedom_fragment`,
  `dialer_chain_hop_freedom_fragment`, `dialer_chain_vless_relay`,
  `dialer_proxy`, `dialer_chain`, `finalmask_tcp_fragment_freedom_dialer` —
  all six give a node from the document and `null` as a folder member.
  Xray entries without `dialerProxy` (`wireguard_settings_full`,
  `no_tag_solo`) read as a member.
- sing-box: a config with a vless outbound and `detour` to a sibling socks
  outbound gives a node with a relay from the document and `null` as a
  folder member.
- A member whose text is a small document — the owner entry followed by the
  entries it dials through — reads back to the same node: same type, same
  chain, same emitted body, no warnings. Checked on the six Xray corpus
  bodies above.

## Solution

One rule for the member text, one helper used by all three ways in.

**Rule.** The text of a folder member made from a node is:

1. the node's own entry (`rawSource`), when the entry names no other entry
   of its document — as before, byte for byte;
2. otherwise a document of the same dialect that holds the owner entry and
   every entry it dials through, following the reference from each target
   to the next, in dial order. Each entry is taken from the source document
   as is. Nothing else of the source document goes into the member: no
   other servers, no `inbounds`, `routing`, `dns`, `log`.

References followed: Xray `streamSettings.sockopt.dialerProxy`, sing-box
`detour`. In a sing-box document an entry stays in its own container
(`outbounds` or `endpoints`).

A `freedom` target is carried like any other target. The app does not make
it a relay; `fragment` set through it is applied to the owner's TLS as
before; `noises` are not read by the app at all. The entry is in the member
so that the reference resolves — the member then reads exactly as the same
document reads in the root.

The source document of a node is its `sourceExtended`; for a move from the
root the server's `rawBody` is the same document. When the document is not
available or the target is not found in it, the text stays the node's own
entry (today's behaviour) — the helper never throws and never invents an
entry.

**Not changed.** The parser, `rawSource` of a node, the drop rule for a
missing target, the registry, the contract, the storage form of a member
(`raw` + `dialect` + record fields), the invariant "one member — one node"
(the document holds one owner, so the member still yields one node),
members built from links and INI.

**Done.**

- `app/lib/controllers/subscription_controller/folder_ops.dart`:
  `memberRawFor(node, {document})` next to `memberNameHintFor`, with the
  private walkers `_memberDialRef` / `_memberDocument`; called by
  `addMembersToFolder` (document = the pasted input), `addUrlSnapshotToFolder`
  and `moveServerToFolder` (document = the server's `rawBody`) instead of
  `n.rawSource`. Delegate `SubscriptionController.memberRawFor`.
- Decisions taken on the way:
  - the owner is found in the source document by equality of its entry with
    `rawSource` (same two-space JSON), not by tag: Xray tags repeat or are
    empty; a target is found by tag, first one wins, as in the parser;
  - an array of configs (a server's `rawBody`) — the element that holds the
    owner is used;
  - any target of the chain not found → the text stays `rawSource`
    (a partial chain would be dropped on read anyway);
  - sing-box form: `{"<owner container>": [owner, …], "<other>": […]}` —
    the owner's container goes first, only non-empty containers are
    written, entries in dial order. A WireGuard endpoint with `detour` to a
    socks outbound gives `{"endpoints":[wg],"outbounds":[relay]}`. It reads
    as the root document does: `detour` targets are not node candidates of
    the sing-box parser, so the owner is the only node;
  - a sing-box `detour` to `selector` / `urltest` → `rawSource` as before.
    Such a document gives no node in the root either (`DetourToGroupWarning`
    in `dropped[]`), so no member is built from it;
  - the text is pretty JSON with a two-space indent, like `rawSource`.
- Places that take the member text, checked on the new text:
  - by test: Source Save of the unchanged text (`prepareNodeDocumentForSave`
    → `updateMemberAt`), rename (`updateMemberAt` with a new name hint, the
    text unchanged), ungroup (`ungroupMemberAt` — the server's `rawBody` is
    the member document, same node and chain), the storage record round trip
    and a re-read of the state file;
  - by reading the code, no change needed: Masquerade writes only into a
    bare sing-box body (`masqueradeWritability`: a document or Xray →
    `unsupportedFormat`, the section is off — as for the same document in
    the root); TLS of a member is a record field (`setMemberTls`), not the
    text; Tailscale fields write into the owner JSON for a document
    (`_saveTailscaleFields`); backup export writes `origin.raw` as is and
    the import dedup canonicalises a document as is (BACKUP §9 p.2); Debug
    API serializers pass `raw` as is (`subs.dart`, under `reveal`); copy in
    the node editor copies the JSON tab or the Source text as shown; a move
    of a member between folders (`moveMemberToFolder`) carries the member
    record unchanged.

## Risks and edge cases

- **Members already broken on devices are not repaired**: their target is
  not in storage. They read as "Unreadable entry" and are re-added by the
  user. No migration.
- **Places that take the member text**: the member's Source editor and its
  Save, Masquerade and TLS writes into the member source, rename (`tag` of
  the record), copy / share, move of a member out of the folder, backup
  export and import (dedup by body canon), the Debug API serializers. A
  member with a document as its text already exists (a document typed into
  the member editor, a moved server whose text gave no nodes), so each of
  these is checked on the new text, not rebuilt.
- **Dedup inside a folder**: the same node added twice gives the same text
  both times.
- **A reference ring** (`a → b → a`): the walk stops on a repeated tag.
- **A sing-box `detour` to a group** (`selector` / `urltest`): not in scope.
  If the document parse gives such a node and the member cannot carry it,
  the text stays as today and the case goes into the report.
- `noises` being dropped without a warning is a separate topic and is not
  touched here.
- **A sing-box owner in `endpoints` with its relay in `outbounds`**: the
  member text puts the owner's container first, and the app reads the owner
  because a `detour` target is not a node candidate. A reader that takes
  "the first entry of the node arrays" by a fixed container order would take
  the relay. The same document stored for a root server has the same
  property; nothing new is introduced here.

## Verification

Unit tests (new file `app/test/subscription/folder_member_dialer_targets_test.dart`,
registry loaded as in `test/parser/engine_test_setup.dart`):

1. For each of the six Xray corpus bodies listed in Diagnosis and for the
   generator's config: paste into a folder → the member has a node; its
   type, chain and emitted body equal those of the node parsed from the
   document; the member text holds the owner and its targets and no other
   outbound, no `inbounds` / `routing` / `dns`.
2. The same for a sing-box config: outbound with `detour` to a sibling
   outbound; a WireGuard endpoint with `detour` to an outbound.
3. Move from the root: an Xray document with a relay → after the move the
   member has the node with the relay; a rule or chain that pointed to the
   root node now points to the member (the existing relink).
4. One-time import by URL gives the same member text as paste.
5. A document with two servers, one of them with a relay: two members, the
   relay is in the text of its owner only.
6. An entry without a reference: the member text equals `rawSource` byte
   for byte (the corpus bodies `wireguard_settings_full`, `no_tag_solo`).
7. After a storage round trip (write, read) the member still has the node.

On the emulator: the generator's config pasted into a folder and moved from
the root shows the server with its name and `WIREGUARD · host:port`, the
server connects.

**Run (2026-12-03).** `test/subscription/folder_member_dialer_targets_test.dart`
— 24 tests, all green: points 1–7 above, plus the helper alone (document
argument without `sourceExtended`, an array of configs, a missing target, a
reference ring, a sing-box `detour` to a group), dedup of the same node added
twice, and the places that take the member text (Source Save, rename,
ungroup). With the helper short-circuited to `rawSource`, 19 of them fail.
Neighbours `test/subscription/folder_test.dart` and
`test/screens/folder_member_menu_test.dart` — green (57 tests in the three
files). Other test files that paste into folders or touch `detour` /
`dialerProxy` (`detour_path_removed`, `folder_member_build_warning`,
`toggle_during_rebuild`, `singbox_config_import`, `core_reject_manual_edit`,
`unknown_node_type`, `node_link_registry`, `debug/impair_node_scenario`,
`debug/folders_handler`, `probe`) — 106 tests, green. `flutter analyze` on
the changed files — no issues. The full suite ran in CI on the merge commit
— green.

**Emulator (2026-12-03, a develop build that includes the fix).** All five
steps passed:

1. The generator's config added to a folder: the row reads
   `warp · WIREGUARD · 162.159.192.1:2408`; the member's source holds the
   outbounds `warp` and `noise-out` only.
2. The same config added to the root and moved to a folder from the entry
   menu: the same row and source.
3. After an app restart both members read.
4. The corpus body `dialer_proxy` added to a folder: a VLESS server, the
   node editor shows the owner and its relay, the built config has
   `detour` to the relay.
5. With real WARP keys the member from step 1 connects and carries traffic
   (HTTP 200 through it).

Steps 1 and 4 added the member through the Debug API
(`/folders/{id}/members`), step 2 went through the menu.

## Docs to update

- `CHANGELOG.md` — `Unreleased → Fixed`, EN + RU line.
- `docs/STORAGE.md` — the paragraph on a member's `origin.raw`: a member
  made from a node with a dial reference holds a small document.
- `docs/STORAGE.md` — the paragraph on the source of an own server and a
  folder member said "the node only" and named a function that no longer
  exists; rewritten to what the code and the contract do (a document is
  stored trimmed to its node arrays).
- Debug API reference, `ARCHITECTURE.md`, release notes, `pubspec.yaml` —
  none (no endpoint, structure or version change).

## Unresolved / follow-up

- `noises` of an Xray `freedom` entry — part 2 below.

## Part 2 — the noise of an Xray WireGuard node becomes AmneziaWG fields

Owner's decision of 03.12.2026: carry the noise over as written, into the
AmneziaWG fields the core already has; do not replace it with `ip=quic`.

### Problem

The generator's Xray config sends noise before the WireGuard handshake: the
`warp` outbound dials through a `freedom` entry whose `settings.noises`
lists one fixed packet (built from the QUIC mask the user picked on the
site) and eight random ones. The app reads the WireGuard entry and drops
the noise: no registry record reads `noises`, the node carries no warning.
The same profile in the generator's AmneziaWG format works with the mask
(`I1` is the same packet), in the Xray format it works as plain WireGuard.

### Solution

A registry rule in the Xray mapper of `wireguard`, of the same kind as
`fragment_via_dialer` (`registry/dialer.json`): follow
`streamSettings.sockopt.dialerProxy` to the sibling entry and read it.

**When.** The owner is `protocol: wireguard`, the target is
`protocol: freedom` and its `settings.noises` is a non-empty array.

**What goes where.** The items are taken in their order:

| Xray item | Node body |
|-----------|-----------|
| `type: "hex"`, `packet` is hex of whole bytes | the next free of `i1` … `i5`: `<b 0x` + packet + `>` |
| `type: "rand"`, `packet` is `"N"` or `"A-B"` | `jc` = the number of such items; `jmin` = the smallest lower bound; `jmax` = the largest upper bound |

For the generator's config: `i1 = <b 0x…>` with its mask, `jc = 8`,
`jmin = 23`, `jmax = 911`. `i1` equals the `I1` of the same profile in the
generator's AmneziaWG format; the junk does not (its AmneziaWG format
writes `Jc 4`, `Jmin 40`, `Jmax 70` by default) — the rule carries what the
Xray text says.

**Bounds.** A body the core rejects takes the whole config down, and the
core's AmneziaWG code has failed before on field combinations (`jmax`
below `jmin`, oversized `i1` … `i5`). The registry checks only the type of
`jc` / `jmin` / `jmax` today, so the rule sets its own limits, taken from
the AmneziaWG documentation:

- a `hex` packet longer than 1280 bytes is not carried;
- a `rand` item with the lower bound above the upper one is not readable;
- the junk trio is written only when `1 ≤ jc ≤ 128` and
  `jmin ≤ jmax ≤ 1280`; otherwise none of the three is written.

A value outside the limits drops the field with the note, never the node.
The contract session checked them with `sing-box check` on the core lx.45:
the core itself rejects only `jmin > jmax` (and accepts `jmin == jmax`); the
other limits are registry policy, stricter than the core.

**Not carried.** `delay` and any other key of an item (AmneziaWG has no
counterpart); the
order between fixed and random packets (the core sends `i1` … `i5`, then
the junk); items of type `str` and `base64`; a `hex` item after the fifth;
an item whose `packet` is not readable. When something of the list is not
carried, the node gets one note-level warning that names it. When nothing
is carried, the node is as today.

**After the mapping** the fields pass the existing rules of AmneziaWG
fields unchanged (`awg_header_invalid`, the MTU ceiling of a node with
AmneziaWG fields). The rule works the same for a root server and for a
folder member: since part 1 the member keeps the `freedom` entry.

**Stored servers change on update.** A root server made from such a config
before this rule already stores the document with the `freedom` entry. Once
the rule is in, that server starts sending `i1` and the junk without any
action by the user. That is the purpose of the rule; the launcher has the
same stored documents.

**Second form, not in scope.** Current Xray writes noise on the node
itself: `streamSettings.finalmask.udp[] = {type: "noise", settings:
{reset, noise: [{rand | type + packet, delay}]}}`, and its documentation
no longer describes `freedom.settings.noises`. No such input has reached
the app; the rule for it is added when one does.

### Request to the contract

The registry and the corpus live in the launcher repository; the rule is
requested from the session that keeps the contract:

1. A record in the Xray mapper of `wireguard` as described above (`deref`
   by `tag`, `when` on `ref.dialer.protocol` and `ref.dialer.settings.noises`).
2. A note-level warning code for the items not carried.
3. Corpus bodies in `body/xray`: the generator's config (one `hex` + eight
   `rand`); `rand` only; six `hex` items; a `str` item; `noises` empty; a
   non-WireGuard owner with the same target (no AmneziaWG fields); the
   limits — a `rand` item `"23-2000"`, two hundred `rand` items, a `hex`
   packet of 1281 bytes, a `rand` item `"900-100"`.
4. If the registry language cannot express "count the items" or "smallest
   / largest bound", the new construct is described in the contract docs
   so that both engines implement it the same way.

### Verification

- The contract corpus bodies above pass in the app's corpus runner.
- A test on the generator's config: the node body holds `i1`, `jc`,
  `jmin`, `jmax` with the values above, both for a root server and for a
  folder member; the config without `noises` gives no AmneziaWG field.
- Emulator, with real WARP keys: the built config has the fields, the node
  connects and carries traffic.

### State

In the code since 03.12.2026; the emulator check is done, one open item is
with the core (below).

**Contract.** Synced to 1.1.202 (launcher commit `a9f0847c`, branch
`feat/xray-noise-awg`; the first commit of the branch, `d47ea9c4`, did not
hold 1.1.201 and was not synced). The rule is the record `noises_via_dialer` in the
Xray mapper of `wireguard` (`deref` of `dialerProxy` to `ref.dialer`, `when`
on `freedom` and an array `noises`) with a new general construct of the
registry language, `fold` (`MAPPER_ENGINE.md` §4b): an array of objects
folded into body fields. The limits are fixed by the launcher after
`sing-box check` on the core lx.45: the core itself rejects only
`jmin > jmax` and accepts `jmin == jmax`; `hex` up to 1280 bytes (2560
characters), `1 ≤ jc ≤ 128`, `jmax ≤ 1280` are registry policy. Codes:
`xray_noise_partial` (info) for what is not carried, `xray_noise_out_of_range`
(warning) for what is outside the limits; their texts come from the
registry (`warnings.json`, EN and RU), the app adds no strings.

**Engine.** `fold` is a general construct of the Dart engine, with no names
of the noise rule in the code:

- `app/lib/services/parser/engine/section.dart` — `MapperParam.fold`;
- `app/lib/services/parser/engine/interpreter.dart` — `_Run._applyFold`,
  called from `_applyParam` right after `when`, before `flatten` and the
  value of the record, and ending the record — the same place as in Go
  (`core/config/linkmap/fold.go:applyFold`, called from `applyEntry` after
  `whenHolds`).
  A record with `fold` is excluded from the "all sources absent" skip of
  the engine (`_SectionPlan._absentNoop`): it reads its own array `from`,
  not the record's source, and Go has no such skip.

Decisions taken to match the Go reference where §4b is silent:

- an item value is read like Go's `toString`: a string as is, a whole number
  without a fraction, `true`/`false`; anything else is empty (lost);
- `max_len` is compared with the length of the trimmed value in characters
  (code points) — §4b fixed it after this work showed that Go counted
  bytes;
- a number of `stats` is `[+-]?digits`, non-negative (as Go's `Atoi`);
- the next free field of `spread` starts after the last field this record
  took, and skips a field already in the body or taken by another record.

**Tests.**

- The contract corpus runner `test/contract/body_contract_test.dart`: all 11
  `body/xray/wireguard_noises_*` bodies pass (the whole file: 232 passed,
  4 skipped as before).
- `test/parser/xray_noise_to_awg_test.dart`: the generator's config as a root
  server and as a folder member — `i1`, `jc`, `jmin`, `jmax` equal those of
  the corpus expectation; the same config without `noises` gives no
  AmneziaWG field; `fold` on an artificial record — order, `carry`, unknown
  kind, `spread` to the next free / occupied / no free field, `max_len`,
  `stats` "N" and "A-B", A > B, `count_min` / `count_max` / `max_value`
  bounds, the trio whole or not at all, one loss code and one bounds code
  per node; a `fold` record whose own source is absent still runs.
- `test/subscription/folder_member_dialer_targets_test.dart` (part 1): a
  member now repeats the document node's warnings instead of having none —
  the generator's config carries `xray_noise_partial` for the `delay` of its
  noise.
- Also green locally: registry sync, invariant, load, dart refs, docs mirror,
  warning text render, parse warnings, engine primitives, `when` plan,
  mapper sections, engine without scheme names, body fields round trip;
  `tool/check_contract_lock.dart` — the copy and both mirrors match the lock.
  The full suite and analyze of the whole project are CI's.

Agreed with the launcher side on 03.12.2026:

- the rule is accepted as described; the launcher writes it in a branch and
  sends the commit, the app syncs the contract from that commit without
  waiting for the merge;
- the limits are fixed only after `sing-box check` on the current core;
- the corpus gets one more body: a single `rand` item `"100"`
  (`jmin` equal to `jmax`). If the core wants `jmin` strictly below `jmax`,
  the junk trio is dropped with the note, the values are not adjusted;
- the launcher checks whether a record made from a document loses the
  entries its node dials through, as the app did in part 1.

The app's own test (the generator's config as a root server and as a
folder member) is written together with the parser change, after the sync:
before it the test has no rule to run against.

### Emulator (2026-12-03, a develop build that includes the rule)

1. Root server from the config with one `hex` and one `rand` item: the
   built config has `i1 = <b 0xc0000000010811223344>`, `jc 1`, `jmin 23`,
   `jmax 911`; the row has the info mark with "WireGuard: part of the Xray
   noise not carried over". Passed.
2. The same config pasted into a folder and moved there from the root: the
   same four fields. Passed for the fields; the info mark is not shown —
   see "Found" below.
3. The config without `noises`: no AmneziaWG field, no mark. Passed.
4. With real WARP keys the node connects and carries traffic (HTTP 200).
   Passed. The capture shows the fixed packet and one junk packet before
   the handshake — with bytes 1–3 replaced, see "Found" below.
5. Servers added before the update got the fields after the new build was
   installed, with no action. Passed.
6. A `rand` item `"23-2000"`: no `jc` / `jmin` / `jmax`, the row shows
   "WireGuard: Xray noise out of range dropped", the node stays. Passed.

### Found

- **The core writes `reserved` over bytes 1–3 of the noise packets.** With
  a non-zero `reserved` (every WARP config of the generator has one) the
  packet `c0 00 00 00 01 08 …` leaves as `c0 78 89 95 01 08 …`; the junk
  packet is changed the same way. Cause: `ClientBind.Send`
  (`transport/wireguard/client_bind.go` of the core) stamps `reserved` into
  every outgoing datagram and does not tell WireGuard messages from
  AmneziaWG special and junk packets. Xray sends the noise from the
  `freedom` entry, outside WireGuard, so there the packet is intact. For a
  QUIC mask bytes 1–4 are the version field, so the mask is damaged. It
  concerns any AmneziaWG node with `reserved`, not only this rule. Passed
  to the core side; nothing to change in the app.
- **A folder row and the member's node screen do not show info-level
  marks.** The info mark is drawn in the subscription node list, in the
  Servers row and in the node row; the folder member row draws only
  warnings that need action. This is older than this task and holds for
  every info-level code. Fixed in part 3 below.

## Part 3 — a folder member shows info-level marks

Found by the emulator check of part 2. Decision of 03.12.2026: a defect,
fixed narrowly.

### Problem

A node may carry info-level notes (for example "part of the Xray noise not
carried over"). The Servers row, the subscription node list and the node
row show them as the info mark in the protocol line; a tap opens the text.
The row of a folder member and the node screen opened from it show nothing
for the same node: the member row draws only the warnings that need
action. A server from the generator's config has the mark in the root and
loses it when moved to a folder.

### Solution

The folder member row and the node screen of a member show the info mark
the same way the Servers row and the subscription node list do: the same
widget, the same place in the protocol line, the same sheet on tap, for
every info-level code. No new element, text or setting. Warnings that need
action are shown as before.

### Verification

- A widget test: a folder member whose node has an info-level note shows
  the mark in its row, a tap opens the same sheet as in the Servers row; a
  member without notes shows no mark; a member with a warning that needs
  action still shows its warning row.
- The same for the node screen opened from the member.
- Emulator: the generator's config in a folder — the mark and the text
  "WireGuard: part of the Xray noise not carried over" in the row and on
  the node screen, as for the same config in the root.

### State

In the code since 03.12.2026; widget tests, CI and the emulator check
pass.

**Row of a folder member** (`app/lib/screens/folder_detail_screen.dart`,
`_MemberTile`). The protocol line is a `Row` with `NodeInfoBadge` in front
of the text, exactly as in the subscription node list
(`subscription_node_list.dart`): the mark is drawn when the member has
notes and none of them is a warning or an error. With a warning or an
error, `NodeWarningRow` draws the mark at the end of its line as before,
so a member never gets two marks. An unreadable member (`node == null`)
has no notes and no mark; a member rejected by the core has no protocol
line, and its mark sits in the warning row. The notes are the same list
the row already used for the warning line (parse, stored verdict, build
warnings). Of the three existing rows the subscription node list was
taken as the model: its row has the same layout (protocol line, warning
line below), the Servers row draws a mark of the top level instead.

**Node screen.** The same `NodeSettingsScreen` opens from a folder member
(`memberIndex`) and from a root server. Both get their notes by
`warningsForConfigTag`, which finds a folder member by its config tag, so
the member's info note already reached the screen: the dot on the
Diagnostics tab and the Notifications section at its bottom, the same as
for a root server. Neither screen draws the ⓘ mark itself; nothing was
changed on the node screen.

**Tests.** `app/test/screens/folder_member_info_mark_test.dart`: the
generator's config (`contract/corpus/body/xray/wireguard_noises_generator.body`)
as a root server and as a folder member, a member without notes and a copy
of the generator member with a stored core verdict. The row: the member
with the note has the mark and no warning row, the member without notes
has none, the member with the verdict has its warning row with the mark
inside it and no second one; a tap on the mark opens `NodeWarningsSheet`
with the registry title of `xray_noise_partial`. The node screen of the
root server and of the member: the Notifications section holds the same
title. Run locally: this file and the neighbouring folder screen tests
(`folder_member_menu_test`, `folder_member_build_warning_test`,
`folder_detail_unsaved_changes_test`, `detour_path_removed_test`) — all
pass; `flutter analyze` on the changed files — no issues.

### Emulator (2026-12-03, a develop build that includes the fix)

1. The generator's config in a folder: the dimmed info mark at the start
   of the protocol line, the sheet with "WireGuard: part of the Xray noise
   not carried over" — as for the same config in the root. Passed.
2. The config without `noises` in a folder: no mark. Passed.
3. A member with a warning that needs action (`rand` `"23-2000"`): the
   warning row with one info mark at its end, no second mark in the
   protocol line. Passed.
4. The node screen opened from the member and from the root server is the
   same: the dot on the Diagnostics tab and the note in Notifications.
   Passed. The earlier report "no mark on the node screen" came from
   looking at the Node tab only.
5. An unreadable member: not checked on the emulator — the bench has none
   and the app refuses to create one. By the code such a member has no
   notes and so no mark.

### Seen on the way — fixed in part 4

- When a folder member and a root server have the same tag, the member's
  node screen shows the warnings of the root server (the owner of a tag is
  looked up root first). It happens after a server is moved to a folder
  while its copy stays in the root.
- The dot on the Diagnostics tab of a node that has only info-level notes
  is drawn in the warning colour, for a root server and for a member alike.

## Part 4 — the node screen of a folder member shows its own notes; the Diagnostics dot of info-only notes

Two things seen while doing part 3. Decision of 03.12.2026: both show a
wrong thing on the screen, both are fixed narrowly here.

### Problem

1. The node screen takes its notes by the node's tag, and the owner of a
   tag is looked up from the root down. When a folder member and a root
   server have the same tag — a server moved to a folder while its copy
   stays in the root — the member's node screen shows the warnings of the
   root server, not its own.
2. The dot on the Diagnostics tab of the node screen is drawn in the
   warning colour also when the node has only info-level notes. The info
   mark of the same notes in the lists is dimmed.

### Solution

1. A node screen opened from a folder member takes the notes of that
   member's record. A node screen opened from a root server takes the notes
   of that server, also when a folder member has the same tag. Other callers
   of the lookup by tag are not changed.
2. The dot follows the highest severity among the node's notes: info-only —
   the colour of the info mark; a warning or an error — as today. No dot
   when there are no notes, as today.

No new element or text.

### Verification

- A test with the same tag on a root server and on a folder member, the two
  carrying different notes: each node screen shows its own.
- A test of the dot: info-only notes — the info colour; with a warning — the
  warning colour; no notes — no dot; the same for a root server and for a
  member.
- Emulator: a server with a warning in the root and its copy without it in
  a folder under the same name — the member's node screen does not show the
  root's warning; the generator's config — the dot on Diagnostics is in the
  info colour.

### State

In the code since 03.12.2026; widget tests pass locally, CI and the
emulator check are pending.

**Notes of the node screen** (`app/lib/screens/node_settings_screen.dart`,
`_load`). The screen takes the record it was opened from: a folder member
(`memberIndex`) — that member's stored verdict; a root server
(`UserServer`) — the server's own. The notes are parse + stored verdict +
build warnings, put together by `recordNodeWarnings` in
`app/lib/screens/subscriptions_screen/entry_warnings.dart`. Build warnings
come from `buildWarningsOfRecordNode` (same file): the config tag is found
in the build's tag map by the node itself, so two records with one display
tag (the second gets a dedup suffix in the config) do not swap their build
warnings; the display tag is only the fallback. Both helpers are the code
the folder row already used (`_MemberTile`, `_buildWarningsOfMember` in
`folder_detail_screen.dart`), moved out so the row and the node screen
share one way of putting the notes together; the row's private copy of
the merge is gone. Any other record kind falls back to
`warningsForConfigTag`, unchanged. The lookup by tag (`ownerOfTag`) is
walked in the order of the entries, not root first: with the folder above
the root server, the root's node screen showed the member's notes, so the
fix covers both screens. Other callers of the lookup are not changed.

**The Diagnostics dot** (`NodeDiagnosticsTabLabel`,
`app/lib/widgets/node_diagnostics_tab.dart`). The colour follows the
highest severity: error — the error colour, warning — the warning colour,
info only — `nodeInfoMarkColor` (new in `app/lib/widgets/banner_palette.dart`).
The "info mark" is the dimmed ⓘ of `NodeInfoBadge`
(`colorScheme.onSurfaceVariant`), not the blue info colour of
`warningSeverityStyle`: the problem names the mark in the lists, and that
mark is dimmed. `NodeInfoBadge` now takes its colour from the same
function. The label is shared, so the same dot changes on the subscription
node screen (`node_inspect_screen.dart`) and the config outbound screen
(`outbound_view_screen.dart`). Task 501 described the dot as amber when
there are notes and red with an error; it did not mention info-only notes.

**Tests** (`app/test/screens/folder_member_info_mark_test.dart`). The same
tag on a root server and a folder member (the member renamed to the
root's name), the root with a stored core verdict, the member with the
info note only; both orders of the entries: the member's screen shows the
info note and not the verdict, its dot is the info colour; the root's
screen shows the verdict, its dot is the error colour. A build warning
(`detour_unavailable`, a warning) under the member's deduplicated config
tag: the member's screen shows it with the warning-colour dot, the root's
screen does not. Without the node screen fix three of these fail: the
member's screen with the root above, the root's screen with the folder
above, the member's screen with the build warning. The dot: info only —
the info mark colour, a verdict — the error colour, a build warning — the
warning colour, no notes — no dot, for a root server and for a member; the
label alone — info + warning gives the warning colour. Run locally: this
file (16 tests) and the neighbouring folder and node screen tests
(`folder_detail_unsaved_changes_test`, `folder_member_build_warning_test`,
`folder_member_menu_test`, `detour_path_removed_test`,
`source_build_codes_row_test`, `node_notifications_*`, `node_settings*`,
`core_reject_ui_test`) — all pass; `flutter analyze` on the changed files
— no issues. Not run: the emulator check of Verification.

**Row of a root server on Servers** (`userServerWarnings` in
`app/lib/screens/subscriptions_screen/entry_warnings.dart`, called by
`subscription_entry_subtitle.dart`). The same defect next door: the row
looked its notes up by tag, so with the folder above the root server the
root's row showed the member's notes while its node screen showed its own.
The row now takes its own record through `recordNodeWarnings` and
`buildWarningsOfRecordNode`; the subtitle passes the build's tag map for
the lookup by node. The node is the record's first node, as before: the
function never looked at the other nodes of the record, so there was no
merge across nodes to keep. The warning counter of the entry
(`entryWarningSummary`) calls the same function without build warnings,
as before. Tests (same file): the same tag on the root and the member, the
core verdict on the root or on the member, both orders of the entries —
the root's row shows the verdict only when it is the root's. Without this
change the two cases with the folder above fail. Run locally: this file
(20 tests), `subscriptions_unified_list_test`,
`subscriptions_new_entry_highlight_test`, `file_subscription_repick_test`,
`parse_input_rejected_test`, `subscription_entry_warnings_test`,
`detour_direction_gates_test`, `core_reject_ui_test`,
`source_build_codes_row_test` — all pass; `flutter analyze` on the changed
files — no issues.

**Not changed: other lookups by tag.** These still find the owner of a tag
by `ownerOfTag` / `warningsForConfigTag`, and with duplicate tags they take
the first match in the order of the entries: the node rows of the home
screen (`node_list_presenter.dart`), the outbound screen of the config
(`outbound_view_screen.dart`), the navigation to the owner
(`owner_navigation.dart`), the exit node store (`exit_node_store.dart`).
Which record owns a tag when tags repeat is a separate question.

### Part 4, addition — the record behind a config tag comes from the build

Decision of 03.12.2026: the remaining lookups by name are defects too — a
wrong record on the screen, a jump to the wrong place — and are fixed here.

**Problem.** `ownerOfTag` (`app/lib/screens/home/source_lookup.dart`) finds
the record of a config tag by the node's name: it strips the dedup suffix
`-N` and returns the first record with that name in list order. Two records
with one name — a server in the root and its copy in a folder — are told
apart in the built config (the second gets a suffix), but the lookup sends
both tags to the first record. The comment of the function accepted that as
a cosmetic trade-off; it is not accepted any more. Affected: the node list
of the home screen (`node_list_presenter.dart`), the outbound screen
(`outbound_view_screen.dart`), the jump to the owner of a node
(`owner_navigation.dart`) and the exit node store (`exit_node_store.dart`).

**Solution.** The last build already knows which node each config tag was
made from (`SubscriptionController.lastEmittedTagMap`). A lookup that has a
config tag takes the node from that map and finds the record by the node
itself (identity, as the lookup by node next to `ownerOfTag` does). The
lookup by name stays only as the fallback: no build yet, or the tag is not
in the map. A place that has no config tag, only a name from a list row,
uses the record of the row it came from.

**Limit.** No new stored field, no change of the storage form or of the
model. If a place cannot be fixed without that, it is left and named.

**Verification.** Tests with one name on a root server and on a folder
member, in both orders of the two: each of the four places resolves each of
the two config tags to its own record. Emulator: the same pair — the home
list shows each node with its own notes, the outbound screen of each shows
its own, "open the owner" from each leads to its own record.

#### State

In the code since 03.12.2026; tests pass locally, CI and the emulator
check are pending.

**The lookup** (`app/lib/screens/home/source_lookup.dart`). `ownerOfTag`,
`storedNodeOfEmittedTag` and the batch `EmittedTagLookup` take an optional
`emittedTagMap` (`lastEmittedTagMap`) and try it first: the node of the tag
→ the record that holds that node (identity, `ownerOfNode`); for a
subscription the stored node is the node of the map itself, so two nodes
with one name in one subscription are told apart too. The batch lookup
builds the index «node or chain hop → record» once per pass (no return of
tags × nodes).
The lookup by name is the fallback, as before: no build yet in this
session, the tag is not in the map, or the node of the map is no longer in
the records (the record was replaced after the build). No second lookup
function.

**What the map holds** (`buildConfig` → `nodeByEmittedTag`, read only):
the final tag of every emitted node of every subscription, folder member
and own server → that node, the same object as in the records (the folder's
nodes are its members' nodes); the tag of each hop of a node's own chain →
the node that owns the chain; with a manual group choice of a subscription
the build copies are mapped back to the stored nodes. Not put in by the
build: nodes that are off or dropped by gates and the registry, auto
groups (the build keeps them in a map of their own, `groupByEmittedTag`),
chains of the Chains screen, link groups (the link pool reports
its nodes elsewhere), Directions and the app's service outbounds. The map
lives in memory until the next build: after a start of the app it is empty
until the first build, and then the lookup by name works as before.

**The places.** The home node list (`node_list_presenter.dart`: the batch
lookup gets the map) and the outbound screen (`outbound_view_screen.dart`:
`warningsForConfigTag` already got the map and now passes it to the
lookup) show the notes of the record behind the tag; the jump to the owner
(`owner_navigation.dart`) passes the map; the exit node store
(`exit_node_store.dart`: `exitNodeTargetForTag` takes the map, for an own
server the node of the map) — callers: the Network tab of the outbound
screen and the Debug API taildrop handler. `taildropRecordForTag` of the
outbound screen already found its record by the map and is not changed.
The node screen (`node_settings_screen.dart`) passes the map to
`warningsForConfigTag` for other record kinds and gets the fix with it.
Side effect: a tag of a chain hop of a folder member now leads to the
member (the lookup by name never looked at the hops of folder members).

**Not changed:** `sourcesOfTag` — the filter by source prefix, it does not
pick a record.

**Tests.** `test/screens/home/source_lookup_test.dart`: one name on a root
server and a folder member, both orders — with the map each tag goes to its
record and its stored notes (single and batch lookup agree); without the
map — the first record with the name; a node of the map gone from the
records — the lookup by name; two nodes with one name in a subscription —
the stored node from the map; `exitNodeTargetForTag` — each tag its
Tailscale record. `test/screens/home/home_node_warnings_test.dart`: the
same pair, `warningsForConfigTag` (outbound screen) and the home rows —
the root's tag shows the core verdict, the member's tag shows nothing.
`test/screens/owner_navigation_chain_test.dart`: the jump from each tag of
the pair opens its own record; and a real build (`generateConfig`) of the
pair, both orders: the map holds the very node objects of the records,
the two tags differ, each leads to its own record. The batch lookup with
the map agrees with the single functions on every tag (the parity test of
task 772, with nodes, a chain hop and a node gone from the records).
Without the fix the four home/outbound tests and two of the four jump
tests fail (the other two lead to the first record either way); the unit
tests do not compile without the new parameter. Run locally:
`source_lookup_test` (28), `home_node_warnings_test` (16),
`owner_navigation_chain_test` (8), `folder_member_info_mark_test` (20),
`selector_member_pick_test`, `outbound_view_route_live_test`,
`taildrop_handler_test`, `path_mtu_island_test` — all pass; `flutter
analyze` on the changed files — no issues. Not run: the emulator check.
The jump test checks the pushed route and does not build the owner's
screen: `FolderDetailScreen` with `focusMemberIndex` trips a debug assert
of `ListTile` in a coloured `DecoratedBox` under the test harness.

## Part 5 — a manual pick in a group is remembered

### Problem

A member picked by hand in a group of the manual kind (`selector`) — on the
home screen with the VPN on, or on the outbound screen of the group — should
be stored with the group: a folder's group in its `manualDefault`, a
subscription's group in `groupDefaults` of the source. The next build then
writes it as the selector's `default`. `rememberGroupMember`
(`app/lib/controllers/subscription_controller.dart`) looked the group up by
its config tag in the build's map of nodes (`lastEmittedTagMap`). The build
never puts groups there: since the feature that added the pick (task 570,
26.09.2026) a group gets its tag from `allocateTag` without `noteEmitted`,
and since task 675 (23.10.2026) it is reported in a map of its own,
`groupByEmittedTag` (`lastEmittedGroupMap`). After a real build the lookup
found nothing, the function returned `false`, and the pick lived only in the
core: with the VPN on until the next restart or rebuild, without it not at
all. The existing test put the group into the node map by hand and did not
see this.

### Solution

`rememberGroupMember` takes the group from the build's map of groups, the
member from the map of nodes, as before. After a folder's group gets the new
member, the map of groups (not the map of nodes) points the group's config
tag at the changed group. Nothing else changes: the build, the storage form
and the model are as they were. A subscription's group is found in its
source by equality, which is id and tag (`NodeSpec ==`), so the build copy
of a group with a pick already applied still matches the stored group.

### Verification

`app/test/screens/selector_member_pick_build_test.dart`, a real build
through `generateConfig`, tags taken from the build's maps:

- a folder with two servers and a manual group over them: the pick returns
  `true`, the group's `manualDefault` is the picked member, the next build
  writes it as the selector's `default`, a second pick before a rebuild
  works, a new controller reads the pick from storage;
- a subscription whose sing-box body has a `selector` over two nodes: the
  pick returns `true`, `groupDefaults` holds it, the next build writes it as
  `default`, two more picks after that build work, a new controller reads
  it from storage.

Without the fix both tests fail at the first pick (`false`).
`selector_member_pick_test.dart` now puts the group into the map of groups,
as the build does.

### State

In the code since 03.12.2026. Run locally:
`selector_member_pick_build_test` (2) and `selector_member_pick_test` (4) —
all pass; `flutter analyze` on the changed files — no issues. Not run: the
full suite (CI) and the emulator.

Other places that look up a config tag in the map of nodes
(`disableNodeByCoreTag`, `enableNodeByCoreTag`, `source_lookup.dart`,
`exit_node_store.dart`, `entry_warnings.dart`, the Debug API core reject
handler) look for nodes, not groups, and are not changed.

### Core reject of a group

**Problem.** The core-reject guard (feature 478) takes the culprit's config
tag from the core's error and calls `disableNodeByCoreTag`, which looks the
tag up in the build's map of nodes. Groups (`selector` / `urltest`) are only
in the build's map of groups, so a group named by the core can't be found
there. The question was what the guard then does: stop with the error, or
hang, loop or report a false start.

**What the test showed.** `app/test/services/core_reject_group_test.dart`:
a real build (`generateConfig`), the real `AppCoreRejectHost` (its
`rebuild` and `disableNode` go into the controller); only the real start
(scripted) and `checkConfig` (method channel) are faked. A folder with two
servers and a group over them, for both a manual (`selector`) and an auto
(`urltest`) group:

- the `initialize outbound[i] <type>[<group tag>]: …` form on the first
  start: the parser checks candidates against the tags of the node map
  (`rebuild` passes `lastEmittedTagMap.keys`), the group's tag is not
  there, so no tag is matched and `disableNode` is never called. The guard
  ends `failed` with the core's text verbatim; one real start, no
  `checkConfig`, nothing disabled, no stored warning, both servers still
  in the next build;
- the decode form `decode config: outbounds[i].x: …`: the index is resolved
  from the config text, so it does turn into the group's tag and type.
  `disableNodeByCoreTag(<group tag>)` returns `null`, nothing is changed,
  the guard ends `failed` with the core's text;
- a server named first, then the group named in the `checkConfig` round:
  the server is disabled with its stored warning, the group ends the run
  `failed` with the group's error, no final start.

In every case the run is finite and the VPN is not started: outcome (B).

What is on screen (read from the code, not run on a device): the screen
shows `HomeState.lastError`, set by the real start. When the group is
named on the first start, that is the core's own text. When it is named in
a `checkConfig` round, the silent rebuild does not replace `lastError`, so
the screen still shows the first start's error (the server already
disabled); the group's text goes to the log and to `GET /core_reject`
(`error`). This holds for any error that ends the round, not only a group.
Fixed in Part 6: the error that ends a `checkConfig` round now reaches the
screen.

**Does the core name a group in practice.** From the core's source
(the local `sing-box-lx` checkout, not checked against the version the app
ships; `protocol/group/selector.go`, `urltest.go`, `box.go`,
`adapter/outbound/manager.go`):

- at creation, which `checkConfig` also sees:
  `initialize outbound[i] selector|urltest[<tag>]: missing tags` (empty
  member list) or `duplicate tag: <member>`;
- at start only, which `checkConfig` does not see:
  `start outbound/selector[<tag>]: outbound N not found: <member>` and
  `dependency[<member>] not found for outbound[<tag>]`. Neither the
  `initialize` grammar nor the decode grammar matches these: plain error.

The build doesn't write an empty group or a link to an excluded server
(the "in practice" tests of the same file): with one member of a folder's
manual or auto group disabled the group holds only the other one and its
`default` is not the disabled one; the same for a subscription's
`selector` whose `default` was disabled; with both members disabled the
group is left out of the build altogether and no group in the config
refers to the disabled servers. A group named by the core therefore points to a bug in the
build, not to a bad server, and the honest stop is the right answer.

**Limitation.** The guard never disables a group. For (A) it would need
the group tags in the parser's tag set, a lookup in the map of groups, and
a way to store a verdict on a subscription's group (today only nodes carry
`core_rejected`).

**Run.** `core_reject_group_test` (10), `core_reject_guard_test`,
`core_error_parse_test`, `selector_member_pick_build_test` — 66 in all,
all pass; `flutter analyze` on the new file — no issues. Code not changed.

## Part 6 — the screen shows the error the guard ended with

### Problem

The core-reject guard (feature 478) can end `failed` in a `checkConfig`
round: the first real start names server A, A is switched off, the config
is rebuilt and the check rejects it with an error the guard can't act on
(no tag, a group, a node named twice). No real start carries that error,
so no native event puts it into `HomeState.lastError`; the runner only
wrote it to the log, `GET /core_reject` (`error`) and the guard state. The
screen (`home_screen.dart`, `_onControllerChange`: every new `lastError`
becomes a snackbar and is cleared) had shown the first start's error,
about A, which by then was already switched off, and showed nothing for
the error that actually stopped the start. Part 5 noted this from the
code.

### What the test showed

`app/test/services/core_reject_screen_error_test.dart`: the real runner
(`runCoreRejectGuard`), the real host (`startAndAwaitVerdict`,
`checkConfig` through `BoxVpnClient.I`), a real build; only the native
side is faked: `startVPN` and `checkConfig` on the method channel, the
start's status events through `debugHandleStatusEvent` with `errorReason`
and `coreError` as the native side sends them. A listener does what the
screen does with `lastError` (records it, then `clearError()`).

Two cases, E2 without a tag and E2 naming the group: the run ends
`failed` with E2 after one round, A disabled, one real start. Before the
fix the only error that reached `lastError` was E1
(`Stopped: Failed to start service: … vless[F: A]: bad uuid`) — confirmed.

### Solution

In the runner, after the run: when it ended `failed` with an error that
is not the one the last real start returned (`AppCoreRejectHost` keeps
it as `lastStartError`), the error goes into `lastError` as
`StopReasonMsg(StopError(…))` through `HomeController.showGuardError` —
the same type and the same "Stopped: %s" text a native stop uses, no new
string. Errors of the first or the final real start already reach the
screen through the native event and are not shown twice. A rebuild that
returns nothing ends `failed` with no text and shows nothing, as before.
The switched-off server keeps its own path (stored `core_rejected`
warning); the guard's banner is raised only on a start with disabled
nodes and is not changed. E1 still flashes as a snackbar when the first
start fails, before the loop; E2 then replaces it.

### Verification

Same file: both failure cases now end with E2 as the last error shown and
not E1. Two tests pin that a real start's error is not shown twice: the
first start failing with an untagged error (no loop) shows it once; the
final start rejected after a clean check shows E1, then its own error,
nothing more. A fifth test pins the successful outcome (A disabled, check
accepted, the final start connects): exactly one error shown (E1, from
the first start, as before), the guard's banner lists A — the same with
and without the fix.

### State

In the code since 03.12.2026. Run locally: `core_reject_screen_error_test`
(5), `core_reject_group_test` (10), `core_reject_guard_test` (18),
`home_core_reject_test` (8), `core_reject_ui_test` (16),
`debug/core_reject_review_test` (5) — all pass; `flutter analyze` on the
changed files — no issues. Not run: the full suite (CI), the emulator.
The native side is not changed.

## Emulator, parts 4–6 (2026-12-03, the develop build with all six parts)

- **Part 4, own notes** (a root server and a folder member with one name,
  different notes; both orders of the two): the Servers row, the folder
  row, the node screen, the home list and the outbound screen each show the
  notes of their own record; the Diagnostics dot is yellow for the warning
  and dimmed for info only; "open the owner" leads from the root's node to
  the root server and from the member's node into the folder. No dot for a
  node without notes. Passed. Not checked: the dot on the subscription node
  screen — the bench had no subscription node with an info-only note.
- **Part 5, a manual pick in a group**: a pick in a manual group of a
  folder and in a `selector` from a sing-box body survives a rebuild and a
  force stop of the app (`default` in the built config is the picked node,
  the check goes through it). An auto group picks by itself, a manual pick
  does not stick. Passed. Not applicable: a pick on the outbound screen of
  a group with the VPN off — that screen offers no pick.
- **Part 6, regression of the core-reject guard**: an own server the app
  keeps and the core rejects (shadowsocks 2022 with a password that is not
  base64) plus a working one — the guard disables the first with the core's
  reason, the VPN comes up on the second, the banner names the disabled
  server, the first error is shown once, nothing hangs or repeats. Passed.
  The case the fix is for — the guard ending on a `checkConfig` error — is
  not reproducible by hand and is covered by the tests only. Not checked:
  two rejected servers with no working one.

## Seen on the way, outside this task — not changed

1. The first start's error is shown for a few seconds before the guard's
   loop begins, also when the VPN then comes up with the server disabled.
2. When the guard has nothing to rebuild with, its failure carries no
   text, and the screen keeps the first error. A fix needs a new string.
3. When the guard stops at the round limit by the "Stop" answer, no error
   is shown.
4. The Debug API field with the last start's error still holds the first
   error after a `checkConfig` round.
5. For the guard to remove a rejected group by itself, a verdict would
   have to be stored on a group of a subscription — a storage change.
6. `FolderDetailScreen` opened with a focused member trips a Flutter debug
   assert in tests: a `ListTile` inside a coloured `DecoratedBox` (its
   background and ink may not be visible).
7. `userServerWarnings` keeps an unused parameter (`entries`) for its
   callers.
8. Before the first build after the app starts, the lookups of part 4 go
   by name, as before — accepted as a limit on 03.12.2026.

## Part 7 — five things from the list above

Decision of 03.12.2026 on the list "Seen on the way, outside this task":
items 1, 5 and 8 stay as limits; items 2, 3, 4, 6 and 7 are fixed narrowly
here.

### What changes

1. **(item 2) The guard cannot rebuild the config.** Its failure carries no
   text today, and the screen keeps the first start's error. The screen
   shows "Couldn't rebuild the config after the core rejected it" and,
   when there is one, the core's text after it. One new interface string,
   with its `ru` and `zh` entries like the neighbouring strings; shown the
   same way as the other errors of a stop.
2. **(item 3) The guard stopped at the round limit by the "Stop" answer.**
   Nothing is shown today. The screen shows the last error of the core, the
   same way as the error the guard ended with (part 6). No new string.
3. **(item 4) The Debug API field with the last start's error** holds the
   first error after a `checkConfig` round. It holds the error the run
   ended with.
4. **(item 6) The focused member in `FolderDetailScreen`.** The row is a
   `ListTile` inside a coloured `DecoratedBox`, which trips a Flutter debug
   assert: the tile's background and ink may not be visible. The row is
   wrapped as on the neighbouring screens (`Material` / `Ink`) so that the
   highlight and the ink are visible; the look of the highlight stays.
5. **(item 7) `userServerWarnings`** loses its unused parameter `entries`;
   the callers are updated.

No change of storage or of the model. If one of the five needs it, that
one is left and named.

### Verification

- Tests with the real guard run for 1 and 2 (what reaches the screen), a
  test of the Debug API field for 3, a widget test of the focused member
  without the assert for 4; the existing tests of the Servers row for 5.
- Emulator, where it can be done by hand: the round limit with "Stop"
  (more rejected servers than the limit); the focused member row — the
  highlight and the ink on tap.

### State

In the code since 03.12.2026. No change of storage or of the model; none of
the five needed one.

1. **The guard cannot rebuild the config.** The automaton marks the run
   (`CoreRejectRun.rebuildFailed`) when the rebuild of a `checkConfig`
   round returns nothing; the rebuild before the loop (the tags of the
   first start) keeps its old path, the first start's error. The host keeps
   the build's own error only when this rebuild left it (`generateConfig`
   returns early under the lock of `PUT /config` without clearing the old
   one). The runner shows a new stop reason `StopGuardRebuildFailed`:
   "Couldn't rebuild the config after the core rejected it", then ": " and
   the build's error when there is one. ru «Не удалось пересобрать конфиг
   после отказа ядра», zh «内核拒绝配置后无法重建配置». The core's text is not
   appended: on this branch the last core text is always the rejection that
   named the server just switched off, already shown when it came from the
   first start. Files: `models/stop_reason.dart`,
   `services/core_reject/core_reject_guard.dart`, `core_reject_host.dart`,
   `core_reject_runner.dart`, `assets/l10n/{ru,zh}/ui.json`.
2. **Stop at the round limit.** The automaton remembers the last core
   rejection (the first start's or a round's) and returns it as the error
   of `stopped_by_user` only on the "Stop" answer; a cancel (the Stop
   button during the loop, also while the question is open — the cancel
   sets the flag before it answers the question, and `POST
   /core_reject/cancel`) returns no text. The runner shows it the way of
   part 6 (`StopError`, "Stopped: %s"). `GET /core_reject` → `error` now
   carries that text for `stopped_by_user` after "Stop". Files: the guard
   and the runner.
3. **Debug API `last_start_error`.** The field is `HomeState.lastStartError`
   (`GET /state`); the "already shown" rule of part 6 is a different field,
   `AppCoreRejectHost.lastStartError`, and is not changed.
   `HomeController.showGuardError` (now taking a `StopReason`) also writes
   `lastStartError`/`lastStartErrorAt`, so after a run that ended on a
   check error, a failed rebuild or "Stop" at the limit the field holds that
   error. `help.dart` and `docs/api/debug-api-reference.md` say so; the
   reference also describes `error` of `GET /core_reject`.
4. **The focused member row.** `folder_detail_screen.dart`, `_memberTile`:
   a transparent `Material` between the highlighted `AnimatedContainer` and
   the row, as on the Servers screen (`subscriptions_screen.dart`). The
   look of the highlight is the same. Before, the background was visible,
   the ink of a tap during the 2.2 s highlight was drawn under it.
5. **`userServerWarnings`** has no `entries` parameter; callers:
   `entry_warnings.dart`, `subscription_entry_subtitle.dart` (no test
   called it directly).

Tests: `core_reject_screen_error_test` 11 (5 of part 6 + 6 new: a failed
rebuild without and with a build error — the build error from a mixin with
no match, the lock of `PUT /config` for "without"; "Stop" at the limit
shows the last rejection, "Keep going" and a cancel while the question is
open or in the middle of the loop show nothing; `GET /state` →
`last_start_error` through the real `/state` handler in four of them),
`folder_member_focus_row_test` 1 (red before the fix: "ListTile background
color or ink splashes may be invisible"). Run locally, all pass (138 tests
in 16 files): the two above, `core_reject_guard_test`,
`core_reject_group_test`, `home_core_reject_test`, `core_reject_ui_test`,
`debug/core_reject_review_test`, `home_last_start_error_test`,
`stop_reason_test`, `subscription_entry_warnings_test`,
`folder_member_info_mark_test`, `home_node_warnings_test`,
`owner_navigation_chain_test`, `folder_detail_unsaved_changes_test`,
`folder_member_menu_test`, `folder_member_build_warning_test`; after the
help text change `debug/help_json_test` and `assistant/assistant_gateway_test`
(81) pass.
`flutter analyze` on the changed files — no issues; l10n checkers
(`template_check`, `ui_check`, `hardcoded_check`, `kotlin_check`,
`--strict`) — 0 failures, 0 warnings. Not run: the full suite (CI), the
emulator.

Follow-up (03.12.2026): the variant with the build's error is its own
dictionary key with a parameter, "Couldn't rebuild the config after the core
rejected it: %s" (ru «…: %s», zh «…：%s» with the full-width colon), no
longer glued in the code; a test renders both in ru and zh. A new test in
`core_reject_screen_error_test` covers an old build error left in the
controller before the locked rebuild: the screen shows the line without
it; it fails when `rebuild` drops the `identical(after, before)` check.

By hand on the emulator (not done):

- **Stop at the limit.** The limit is 10 rounds. The question comes after
  11 rejected servers: one from the first start and one per round 1–10;
  it is asked at the top of the next round. So 11 own servers the core
  rejects plus one working one. Each is an own server as a bare sing-box
  body, the same shadowsocks with its own tag:
  `{"type":"shadowsocks","tag":"bad-ss-1","server":"a.example","server_port":8388,"method":"2022-blake3-aes-128-gcm","password":"not-base64!"}`
  … `bad-ss-11`. Start → the question → Stop: the screen shows
  "Stopped: …" with the core's text about the 11th server; `GET /state` →
  `last_start_error` the same. "Keep going": the VPN comes up on the
  working one, no error. The Stop button while the question is open: no
  error.
- **A failed rebuild with a build error.** One rejected server `bad-ss`
  plus a working one and a mixin on it, e.g. target `outbounds[tag=bad-ss]`,
  op `merge`, value `{"tcp_fast_open": false}`: the first build applies
  it, the core rejects `bad-ss`, the guard switches it off, the rebuild
  fails with `Mixin "…": outbounds[tag=bad-ss]: no match`. The screen
  shows the new string with that text. The case without a build error (the
  lock of `PUT /config`) is not reachable by hand: under the lock the
  rebuild before the loop fails too, and the run ends on the first error.
- **The focused member**: "open the owner" from the node of a folder
  member — the row is highlighted; a tap during the highlight shows the
  ink.

### Emulator, part 7 (2026-12-03, a develop build with part 7)

- **The round limit**: eleven rejected servers and a working one. "Stop"
  at the question — the screen shows "Stopped: …" with the core's error
  about the eleventh server, the run's `error` and `last_start_error` hold
  the same text, the VPN is down. "Keep checking" — connected, the eleven
  are disabled, both fields are empty. Passed.
- **Nothing to rebuild with** (a mixin that has nothing to apply to after
  the server is disabled): the screen and `last_start_error` show
  "Couldn't rebuild the config after the core rejected it: …" with the
  build's error, in Russian on a Russian device; the VPN is down. Passed.
- **The focused member row**: the highlight is visible, the ink of a tap
  is drawn over it, the row opens. Passed.

Two things the check asked about, both as intended:

- The new line has no "Stopped:" prefix. Only the reasons passed through
  from the core or the native side as raw text carry it ("Stopped: %s");
  a reason the app words itself — the VPN slot taken, the start timeout,
  this one — is shown as its own sentence.
- A run cancelled by the Stop button in the middle of the loop (done
  through the Debug API; by hand the window is under a second) ends with
  no error on the screen and an empty `error` of the run, while
  `last_start_error` keeps the error of the first start. The field is the
  error of the last start or of the run's end; a cancel is not an error
  and does not replace it.

Decisions of 03.12.2026 on what part 7 itself turned up: the reason goes
into the line through a dictionary template (done, the follow-up above);
the "Stop" answer given automatically when the screen is already closed
shows the error and fills `last_start_error` too — kept, the VPN did not
come up and the reason is real; the branch with an old build error in the
controller got its test.
