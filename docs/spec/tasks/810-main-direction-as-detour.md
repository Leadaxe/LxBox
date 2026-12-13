# 810 — The main direction can be used as detour

Status: implemented, accepted on the emulator (13.12.2026); released in v2.27.0-rc.3.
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
