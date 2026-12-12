[English](raw-json-rules.md) · [Русский](raw-json-rules.ru.md)

# Raw JSON rule — any sing-box route rule written by hand

A rule body can be written as raw sing-box JSON, which gives access to every condition and action
the Inline form does not expose.

| Field | Value |
|------|----------|
| Feature | [004-ROUTING](../FEATURE.md) |
| Promises | P12 |
| State | ✅ written from code, 2026-09-28 |

## What it does

Lets the user write a core route rule in full, as in the sing-box documentation:
any conditions (including `invert`, `domain_regex`, logical `and`/`or`) and
any action — `hijack-dns`, `sniff`, `resolve`, `route-options`,
`reject` with options, `route`. This is the way out for everything the Inline form
cannot express, without a separate model for every field.

## Parameters

| Parameter | Value |
|---|---|
| Source | **Raw JSON** (the kind switch in the editor) |
| Body | one JSON object — one `route.rules` rule; or an array of such objects — one rule of several parts |

Such a rule has no target, condition sections, Wi-Fi, DNS option or Action & Resolve:
everything is inside the body. The target picker is not shown in the list row.
The exception is a rule of several parts where a part has
`"outbound": "@outbound"`: that part goes to the Direction chosen for the rule, and
the rule has the usual target picker (below).

## Inputs / Outputs

**Inputs:** the body text.
**Outputs:** the body is put into `route.rules` as is, at its place in the list
order; the parts of an array go in a row, in array order.

## Rules and invariants

- **Editor:** an empty body ("Enter a JSON object."), invalid JSON
  ("Invalid JSON.") and a scalar are not saved. An array is one rule of
  several parts (owner's decision, 2026-12-12; before it the editor refused
  arrays and storage split them into "name", "name #2"…). An array is not
  saved when it is empty ("Enter at least one rule object."), when an element
  is not an object ("Element N is not a JSON object.") or when an element
  holds `refs` ("Element N: "refs" works only in a single-rule body."), N
  counting from 1. The same check applies to the form's Save button, Save in
  the header and Save from the unsaved changes dialog; the typed text stays in
  the field. The form cannot show a rule of several parts.
- **One rule of several parts:** one name, one switch, one place in the list,
  one hit counter. The list row reads "7 rules: route-options ×6, route →
  warp-v6": the number of parts and their actions in order, equal neighbours
  collapsed as ×N, a `route` action with its target. A rule of one object
  shows the start of its JSON, as before.
- **Storage and backup:** the array is one record (`body` is the array); an
  array of one object is written as the object. Rules that were split into
  "name", "name #2"… earlier stay separate.
- **Direction of a rule of several parts:** a part whose `outbound` is
  exactly `"@outbound"` goes to the Direction chosen for the rule. The rule window
  then shows the usual Action picker (no Reject, no Resolve only); without a
  choice Save is closed with "Choose a Direction for the parts with
  "outbound": "@outbound".". The list row has the usual target picker; with no
  choice it shows the warning icon instead. The choice is stored as
  `vars.outbound` of the record, like `out` of a preset. The build puts it in
  place of `@outbound` before the target check; with no choice the whole rule is
  dropped with the usual warning, for example
  "Rule "Telegram" was left out: its target "@outbound" does not exist." Renaming a Direction keeps the
  choice; disabling or deleting it moves the choice with the other rule
  targets. Reject and drop are never a choice: read from a backup they
  count as no choice, the Debug API refuses them. The Debug API reads and
  writes the choice as `outbound`.
- **Build:** an empty body, broken JSON, a scalar — the rule is skipped with
  a warning, the rest of the config is built. The parts of an array go into
  `route.rules` in a row; non-objects are dropped. The parts work together,
  so the whole rule is skipped, with one warning, when any part targets an
  `outbound` that is not in the config, refers to a `rule_set` that is not in
  the config, or holds `refs`.
- Comment keys `//…` are removed recursively with a warning — the core
  rejects unknown fields; a rule consisting only of comments
  is not emitted. Other unknown fields are not touched — the core will reject them.
- The `outbound` target inside the body is checked by the build, like all
  rules: a rule with a target that is not in the config is skipped and named
  in a warning.
- Rule equality — by JSON content; a change of formatting only
  counts as an edit in the editor.
- A disabled rule is not emitted.

## Boundaries

- The meaning of the body is not checked by the client, except for `//` keys and the target; schema
  errors are caught by the core in the pre-start check.
- A reference of a one-object body to a rule_set that is not in the config is
  not healed by the client (a rule of several parts is skipped whole, above).

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 1 | [225](../../../tasks/225-raw-json-routing-rule.md) | ✅ Implemented | The Raw JSON rule kind: an object or an array, skipping a broken one with a warning |
| 2 | [350](../../../tasks/350-comment-keys-gate.md) | ✅ Released v2.19.3 | Removing comment keys `//…` |
| 3 | [447](../../../tasks/447-v2-24-0-avd-findings.md) | Fixed | Save in the editor header — the same check as the form's |
| 4 | [439F](../../../tasks/439F-storage-contract-1-0/spec.md) | — | A rule record holds one object: an array is not saved in the editor (replaced by 5) |
| 5 | [Rule of several parts](../../../tasks/225-raw-json-routing-rule.md#правило-из-нескольких-частей-решение-владельца-12122026) | ✅ Implemented | An array is one rule of several parts: one record, one row, skipped whole |
| 6 | [Direction of a rule of several parts](../../../tasks/225-raw-json-routing-rule.md#направление-у-правила-из-частей-outbound-решение-владельца-12122026) | ✅ Implemented | A part with `"outbound": "@outbound"` goes to the Direction chosen for the rule |
