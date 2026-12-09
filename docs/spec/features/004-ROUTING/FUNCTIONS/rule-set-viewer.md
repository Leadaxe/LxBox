[English](rule-set-viewer.md) · [Русский](rule-set-viewer.ru.md)

# Rule-set viewer — what a downloaded .srs or .json set holds, as the core reads it

| Field | Value |
|-------|-------|
| Feature | [004-ROUTING](../FEATURE.md) |
| Promises | P22 |
| State | ✅ written from code, 2026-12-09 |

## What it does

Answers "what does this list catch": the eye next to the cloud in
the Rule sets block of a rule opens a downloaded set. The window shows the
number of rules, the number of entries of each kind, whether the set is a
flat list or has rules that need several conditions at once, and the set
itself as JSON with long lists cut. The core reads the file; the app does
not parse it.

## Parameters

| Control | Value |
|---------|-------|
| Eye (`View rule set`) | in the "Rule sets in this rule: N" row of a rule, left of the cloud; a preset rule with remote sets has a Rule sets block with the same row and eye, without a cloud |
| Set choice | one set opens at once; with several, a list of names comes first (the last segment of the set's URL; for a preset, the set's tag); a set that is not downloaded is greyed out with "Not downloaded" |
| List cut | 100 entries per list |

## Inputs / Outputs

**Inputs:** the cached file of the set, binary `.srs` or source `.json`
(the core tells them apart by content); the core's summary of it.

**Outputs:**

| What is visible | When |
|-----------------|------|
| Title: the set's name | the window is open |
| `<name> · format vN` or `<name> · source JSON vN`, then the file size | the core has read the set |
| Counters line, for example "1 rule · 99 domains · 840 suffixes · 2 domain regex" | same; the kinds are domains, suffixes, keywords, domain regex, cidrs, ports, apps, package regex and AdGuard rules, any other kind as `<field>: N` |
| "Flat list — any entry matches (OR)" | no rule of the set needs several conditions at once |
| "Compound — some rules need several conditions at once (AND)" and a line per such rule: "Rule N: destination address + destination port", "inverted", "logical AND", "compound rule inside logical OR"; then "and N more rules" | the set has such rules |
| Read-only JSON field with the set; a cut list ends with `… N more` | the core has read the set |
| "Reading the rule set…" | while the core reads |
| "Cannot read the rule set" and the error text | the core failed to read the file, did not answer in 60 s, or gave an answer the app cannot read |
| "Download the rule sets first" (snackbar) | none of the rule's sets is downloaded |

## Rules and invariants

- Only the core reads the set; the app keeps no parser of its own.
- The summary is computed when the window opens. The Rule sets row shows no
  counters in advance.
- The counters and the verdict cover the whole set; only the JSON field is
  cut.
- In `… N more`, N is the full length of the list minus the entries shown.
  The marker is part of the JSON text and stays in English in every
  interface language.
- Whether a file is downloaded is checked at the moment of the tap.
- Works with the VPN off: reading the set does not need the tunnel.
- The window does not save the set to a file and does not change it.

## Boundaries

- Downloading, caching and refreshing the sets —
  [external rule sets and the local cache](remote-rule-sets.md).
- The rule's own conditions (domains, ports, apps) are not shown here; they
  are in the rule editor — [inline rules](inline-rules.md).
- A set that is not downloaded cannot be viewed.

## Revisions

| # | Revision | Status | Summary |
|---|----------|--------|---------|
| 1 | [792](../../../tasks/792-core-lx48-rule-set-view.md) | Released v2.26.3 | Eye in the Rule sets row of a rule and of a preset rule; the core's summary of `.srs` and source `.json` sets: counters, flat or compound verdict, JSON with lists cut to 100 |
