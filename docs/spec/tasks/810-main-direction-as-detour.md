# 810 — The main direction can be used as detour

Status: implemented, accepted on the emulator (13.12.2026); released in v2.27.0-rc.3.
Follow-up (13.12.2026, contract 1.1.221): build warnings for a direction left
without servers — implemented, unit tests green; not checked on the emulator.
Owner decision: 13.12.2026 00:15 — "принято" on showing the "Use as detour"
checkbox on vpn-1, and "да, принято" on refusing a detour that would leave
vpn-1 without servers. It replaces the answer given in issue #188 (01.11.2026).

## Problem

Every direction except `vpn-1` has the **Use as detour** checkbox in its
editor. Without it a direction is not offered in the "go through" picker of a
server, a folder, a subscription or a chain position. Users who keep their
upstream servers in `vpn-1` have to create a second direction that only
contains `vpn-1` and tick the checkbox there.

Asked for by: support chat 17.09, 27.10 and 12.12.2026, issue #188.
"Delete vpn-1", "switch vpn-1 off" and "change its tag" are **not** part of
this task; `vpn-1` stays undeletable and always on.

## Diagnosis

The restriction is a product decision, not a technical need. It lives in
three places: the editor hides the checkbox, the stored `detour: true` is
dropped on read for the tag `vpn-1`, and the Debug API answers 409.

The checkbox does not reroute the direction itself. It only lets other
servers go through it, so the role of `vpn-1` as the default target of rules,
DNS servers and the default route is not affected.

Loops are already handled by the build for every direction and group:

- a server whose detour leads into a group it belongs to is taken out of that
  group for this build (its detour is kept), with a warning naming the server;
  this reaches through nested groups and the auto twin of a direction;
- a direction does not take a chain or a manual group that passes through it;
- any other ring is cut at the edge that closed it;
- a direction left without servers gets `block`.

Nothing is changed in the stored settings by these rules.

## Solution

### Was → now on screen

Routing → Directions → `vpn-1` → section **Behavior**:

```
was                                   now
Behavior                              Behavior
                                      [ ] Use as detour
                                          can be picked as a detour target
                                          for servers and folders
[x] Interrupt existing connections    [x] Interrupt existing connections
```

With the checkbox on, the title gets the same mark as every detour direction
(`VPN ①` → `⚙ VPN ①`) and `vpn-1` appears in the "go through" pickers.

### Was → now in the stored settings

```json
// was: the flag is dropped on read
{"tag": "vpn-1", "label": "VPN ①", "enabled": true, "detour": false}

// now: kept as written
{"tag": "vpn-1", "label": "⚙ VPN ①", "enabled": true, "detour": true}
```

A server that uses it:

```json
{"tag": "exit-de", "type": "vless", "detour": "vpn-1"}
```

Built config, when `exit-de` also matches the filter of `vpn-1`: `exit-de` is
not among the options of `vpn-1` and `vpn-1-auto`, and keeps
`"detour": "vpn-1"`.

### New refusal: the main direction must keep a server

Applies only when the chosen detour target is the main direction (`vpn-1`),
at the moment the user saves a detour on a server, a folder, a subscription
or a chain position.

- Condition: after this save, every server that the filter of `vpn-1` selects
  would go through `vpn-1` (directly or through a group or twin inside it),
  so the build would take all of them out and put `block` into `vpn-1`.
- Then: the save is refused, the previous value stays, the message below is
  shown the same way other save refusals on that screen are shown.
- Not refused: `vpn-1` that is already empty before the save (no servers at
  all, or the filter selects none) — nothing gets worse.
- Not covered: `vpn-1` emptied later by another route (its filter edited, a
  subscription update removing servers, a backup restore, the Debug API
  writing sources). There the existing behaviour stays: `block` in the
  direction and a build warning.
- The Debug API refuses the same save with 409 and the same text.

Message (English only, as all UI):

> This would leave %s without servers: every server in it would go through
> it. Keep at least one server in %s that does not use it as detour.

`%s` is the title of the main direction as shown in the list.

### What does not change

- Users who do not tick the checkbox: nothing.
- The workaround with a second direction keeps working.
- Other directions: no new refusal, behaviour as before.
- Backups: a backup with `"detour": true` on `vpn-1` opened in an older
  version loses the flag on read; servers that pointed at `vpn-1` then get the
  existing "detour unavailable" handling (they stay in the config and go
  direct, with a warning). Named in the release notes.

### Both clients

The launcher follows the same rule for its main group; the contract gets one
line: the main direction may carry the detour flag, and a save that would
leave it without servers is refused. Handed to the launcher through the
project lead.

## Risks and edge cases

- The whole subscription set to go through `vpn-1` while `vpn-1` holds only
  that subscription — the refusal above.
- A server silently missing from the `vpn-1` list on the home screen after it
  was set to go through `vpn-1`: the warning is shown at build time, not next
  to the list. Checked on the emulator before code (below); if the warning is
  not visible to the user, that is reported to the owner, not fixed here.
- The build warning for the exclusion exists in English only.

## Verification

Before code, existing behaviour on the emulator (with a non-main direction):
a server through a direction it belongs to; the same through an auto group
and a manual group; a chain through a direction whose filter selects it.
For each: VPN starts, the server is out of the group, where the warning is
seen.

After code: checkbox on `vpn-1`, picker offers it, one server through `vpn-1`
works, the refusal with its text on server / folder / subscription / chain
position, old backup without the flag unchanged.

Checked by unit tests (13.12.2026), not on the emulator:

- the stored `"detour": true` on `vpn-1` is read as written, the label gets
  the ⚙ mark; the Debug API `PATCH /directions/vpn-1 {"detour": true}`
  answers 200;
- the refusal check: refused when every server of `vpn-1` goes through it
  (directly, through a group whose members include it, through another
  direction that includes it, through an auto group whose members all go
  through it, a chain with a `vpn-1` position); not refused when one server
  stays, when `vpn-1` is already empty or its filter selects nothing, for a
  detour on `vpn-1-auto`, for a target other than `vpn-1`, when the source's
  detour mode is None;
- the Debug API: `PATCH /nodes/{tag}` and `PATCH /subs/{id}` answer 409 with
  the message text when the only server would go through `vpn-1`, the
  previous value stays; with a second server the save goes through;
- a folder with a tag prefix and a `vpn-1` filter over final tags: the folder
  policy on `vpn-1` and the detour of its last remaining member answer 409
  (not 400), the first member is saved, and with a filter that selects
  nothing the save goes through.

- parity with the real config build: for a server directly through `vpn-1`,
  one server left, a source prefix with a filter over final tags, an auto
  group of a folder whose members all go through `vpn-1`, a collapsed
  subscription (with and without a free server next to it) and a chain with a
  `vpn-1` position (and one without), the check says "left without servers"
  exactly when the built `vpn-1` holds only `block`. "Already empty" (no
  servers, or the filter selects none): the build also gives `block`, the
  check does not refuse, as the spec says.

Not covered by tests: the chain Debug API path.

The screens (server, folder, subscription, chain editor) call the same check
and show the message in the SnackBar already used for save refusals there;
they are not covered by widget tests.

### Build warnings for a direction left without servers (contract 1.1.221)

Was: a server left out of a direction it goes through got
`node_detour_through_group` with the advice "Nothing to do… the nodes keep
working and still dial through it" — false when the direction is left with no
servers.

Now, when the group is a direction (not a folder's collapsed group, not a
`-auto` twin of a direction that still has servers) and after the exclusion
only `block` / `direct-out` are left in it:

- traffic goes to `block` (the default without Include direct-out) →
  `node_detour_through_blocked_direction`;
- traffic goes to `direct-out` (Include direct-out on) →
  `node_detour_direction_now_direct`.

"Traffic goes to" is the selector's `default`, or its first option without
one — the same rule the core follows. Parameters: `direction` — the direction
title as shown in the list, `count`, `tags`; one entry per source ×
direction, an entry through the twin joins it; addressed to the source and
each node, like the old code. A node whose detour the build removed (it goes
direct) keeps the old code: "through direction …" would be false for it.
Titles, texts, causes and steps come from the registry; the code-specific
part is only the choice of the code.

Checked by unit tests (13.12.2026), `test/builder/detour_direction_gates_test.dart`:
direction emptied with Include direct-out off → the blocked code, no old code
for those nodes, parameters `direction` (title), `count`, `tags`; with it on →
the direct code; another server left → old code with `group` = tag; a twin
with a live direction and a folder's collapsed group → old code; a direction
with an auto twin emptied whole → one entry of the new code; the EN and RU
texts of both codes render from the registry with no placeholders left; the
classification on literal configs (`[block, direct-out]` with default block,
`[direct-out]`, `[block]` — Include block only, `[direct-out, block]` — both
options, a server or another direction left) and "the detour still leads
there" (through a group; a node whose detour was removed does not).
Existing tests that pinned the old code on an emptied direction now expect
the new one.

Also fixed here (13.12.2026): a node whose detour the build removed (its
target, such as a `-auto` twin left without members, was dropped) goes
direct and gets `detour_unavailable`; it no longer also gets
`node_detour_through_group` with "the nodes keep working and still dial
through it". A node whose detour still leads into the group keeps the old
code. Unit test: the twin cases in `detour_direction_gates_test.dart`. A run
of all `test/builder`, the direction corpus, the golden configs and the
source badge row found no node that is left out of a group, lost its detour
and has no `detour_unavailable`.

Contract 1.1.222 (13.12.2026): the two codes name every node whose detour in
the final config leads into the emptied direction — directly or through a
group that holds nothing alive but such directions — not only the nodes taken
out of it; a source with no node taken out gets its own entry, a node without
a source an entry without an address. A group with anything else alive (a
server, `block`, `direct-out`, another direction) does not count; a node whose
detour was removed is not named. The trigger is unchanged: a direction empty
by its filter gives no entry. The graph pass's own lines about the same block
("…which is now blocked…", "no members left after graph sanitation") are not
written when the registry entry for that direction is; without one they stay.
Unit tests, `detour_direction_gates_test.dart`: two nodes of one source (one
taken out, one not) → one entry, `count` 2, both tags, EN/RU texts; another
source → its own entry; through a group holding only the direction → entry;
a mixed group, a removed detour, a direction empty by filter → none; a node
without a source → entry without an address; `[direct-out, block]` and
`[block]` without default → the direct and the blocked code; one journal line
per entry, the graph-pass line kept when there is no entry; the flagship case
now names the client nodes. Not checked on the emulator.

Not checked on the emulator: the ⚠ on the server row, the "⚠ N" badge on the
source, the note under the server and the Debug log line with the new codes.
To check: a direction (Use as detour on) whose filter selects one server, set
that server to go through it; with Include direct-out off and on.

## Unresolved / follow-up

- "Delete or switch off vpn-1" and "change the tag" — not decided.

Checked on the emulator (13.12.2026, develop build with this change):

- the checkbox is shown on `vpn-1`, the label gets the ⚙ mark; `vpn-1` still
  cannot be disabled or deleted; the detour pickers of a server, a folder, a
  subscription and a chain position offer it;
- a server through `vpn-1` is saved, the VPN starts, the core log shows its
  traffic going through the server selected in `vpn-1`;
- the refusal, EN and RU text as written here: on the server, folder and
  subscription screens at the moment of picking, in the chain editor on Save;
  the previous value stays;
- no refusal when the `vpn-1` filter selects nothing, for another direction,
  and for a direction that only holds `vpn-1`;
- a backup made before this change restores with `vpn-1` unchanged;
- the corrected texts: one entry named by the direction title at a folder;
  the chain editor names the direction that includes the server.

Not checked on the emulator: the stored warning parameter (no Debug API call
returns build warnings with parameters; covered by a unit test) and the
broken-chain banner text for this case (the banner showed another broken
chain of the test setup; covered by unit tests).

Seen there and left as is: a server outside folders and subscriptions that
was left out of `vpn-1` has no mark on its own card — the mark is on its row
in another direction's list and in the log.

Checked on the emulator (13.12.2026, develop build with contract 1.1.223),
the warnings of a direction left without servers:

- blocked and "goes directly": title, text, cause and fix items, EN and RU,
  letter for letter as in the registry; one entry per source with all its
  servers that go through the direction; a server of another source and a
  server outside folders get their own entry;
- through a direction that holds only the emptied one — the entry is there;
  through a group that also holds a live server — no entry;
- both "Include direct-out" and "Include block": the text follows where the
  traffic goes;
- the log has one line per source and direction, without the graph pass's own
  lines; in practice the blocked case blocks the connection and the direct
  case connects directly (core log).

Not checked there: the launcher window.

Seen there and left as is: a direction that is empty because its filter
selects nothing blocks the traffic of the servers that go through it, and
nothing is shown at the folder or the servers — only the log line about the
filter. Closed by contract 1.1.224 (owner's "yes", 13.12.2026), see below. After the app window is reopened the source badges are empty until
the next config rebuild.

### A direction empty by its filter (contract 1.1.224)

The two codes now apply to a direction without servers for any reason: its
filter selects none, the servers it selects were taken out (they go through
it), or both — when at least one node of the final config goes through it.
Addressing and rules are as before (through a group only when nothing else
alive is in it; a node whose detour was removed is not named). A direction
without servers that nobody goes through gives no entry. The cause of both
codes names both reasons. The build's line "Direction "…" (…): node filter
matched no nodes — traffic is blocked (default) / goes direct" stays: it is
about the direction itself; the registry entries stand next to it, and there
is no third line about the same event (the graph pass does not write its own
lines here, the direction was already blocked by the build).

A direction that holds only a direction empty by filter (`vpn-3` =
`[vpn-2]`) is not empty itself: the entry names the empty direction
(`⚙ VPN ②`), the one whose traffic is blocked.

The main direction whose filter selects nothing: a server set to go through
it is still saved (no refusal: it was empty before the save), and the build
now marks the server.

Checked by unit tests (13.12.2026), `detour_direction_gates_test.dart`: empty
by filter with two nodes of one source and one of another → one entry per
source, `count` and `tags` right, nodes marked; the cause EN/RU as in the
registry; with Include direct-out → the direct code and the "traffic goes
direct" line; nobody through it → no entry, the filter line stays; three
journal lines about the direction (the filter line and two entries); a
direction holding only the empty one → entry names the empty one; the main
direction empty by filter → no refusal, entry present. The earlier test
"empty by filter → no entry" now expects the entry. Not checked on the
emulator.
