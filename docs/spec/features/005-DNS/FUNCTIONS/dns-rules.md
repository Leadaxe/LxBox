[English](dns-rules.md) · [Русский](dns-rules.ru.md)

# DNS rules — which server resolves which domains

DNS rules send specific queries to specific servers before `dns.final`; custom, template and rule
set rules and mirrors of routing rules form one ordered list.

| Field | Value |
|------|----------|
| Feature | [005-DNS](../FEATURE.md) |
| Promises | P4 P9 P11 |
| State | ✅ written from code, 2026-09-28 |

## What it does

Decides which server resolves a particular query — before `dns.final`.
Assembles `dns.rules` from four sources into one ordered list and shows the
DNS trace of routing rules and presets as a separate group, where it can be
switched off without touching the route.

## Parameters

| Kind | Source | What can be done |
|---|---|---|
| Custom rule | user: name + sing-box DNS rule body (JSON) | add, edit, on/off, move, delete (with confirmation) |
| Template | the template's `dns_options.rules` (`name`, `enabled_default`) | on/off, move |
| By rule-set (`.srs`) | record from import / Debug API (the UI does not create them) | on/off, move |
| Preset mirror | `dns_rules` of an active preset | the preset's DNS toggle (`dns_enable`) |
| Routing rule mirror | the rule's DNS options: server, Fixed IP, IPv4/IPv6 only, Block HTTPS/SVCB | the server toggle; the rest is read-only and is edited in the routing rule |

Currently the template carries no DNS rules of its own (`rules: []`):
everything that did not match goes to `dns.final`.

## Inputs / Outputs

**Inputs:** rule records, template rules, `dns_rules` of active presets,
routing rules with a DNS option, paths of downloaded `.srs`, the list of
actually emitted servers.
**Outputs:** `dns.rules[]`; for rule-set rules — local sets
(`type: local`, `format: binary`) in `route.rule_set`.

## Rules and invariants

- The order of `dns.rules` = the list order. New preset mirrors are inserted
  before the template block, new template rules — at the end; the user's
  saved order does not change.
- Mirrors of presets and rules are one atomic group ("From routing rules ·
  ordered as in Routing") in routing rule order. Custom rules are placed
  above or below the group as a whole, not inside it. The group's anchor is
  the position of the first preset record; without one — before the template
  rules; otherwise — at the end.
- A routing rule mirror is built only if the rule is enabled and contains no
  ports, protocols or `network` (they do not exist at DNS query time), and
  only if the rule has a condition the DNS layer can check: a domain, an
  app, a source address, a Wi-Fi network, or `inbound` with no `ip_cidr`
  (692). A rule made of IP ranges alone gets no mirror and no DNS section
  in the editor: the core rejects a DNS rule that points to an IP-only
  rule-set at start. The chosen server is given by tag; Force IPv4 produces a separate rule
  `{ip_version: 6, action: predefined, rcode: NOERROR}` and goes first. For
  an inline rule the match moves into a shared headless rule-set, for `.srs`
  — a reference to the same set.
- A mirror pointing to a server absent from the built list is silently not
  emitted (no warning). A server dropped because of its channel — the
  opposite: a rule pointing to it becomes `action: reject`.
- A disabled preset (routing off) gives no DNS rules; the preset's record in
  the list is only the group's position anchor and has no on/off of its own
  (a preset's DNS is switched by its DNS toggle).
- A rule-set rule without a downloaded file, and a custom or rule-set rule
  without `server` or pointing to a server absent from the built list, is
  left out of the config with the build warning `template_fragment_dropped`
  (`reason` — `rule_set` or `server`). Rules without a server (`reject`,
  `predefined`) are not checked.
- Custom rule: empty name — "Name is required"; body is not a JSON object —
  "Invalid JSON: …"; of the body's contents the client checks only the names
  of DNS servers and rule sets.
- A server or a rule set of a preset has its full name in a rule,
  `<preset_id>:<tag>` (`ru-direct:yandex_doh`), and the build does not guess
  short ones. On saving, a short name that only one preset has becomes full;
  the user's own server with that name comes first, a disabled one too. A name
  that does not exist or that several presets have — the rule is not saved and
  the reason is named. A server that is known but off is accepted; the line
  of the rule says that it does not work. The Debug API does the same.
- Short names in stored settings, workspaces, backups and imported files are
  rewritten once in the same way; unclear and missing ones stay as they are.
- A new rule starts with `example.com` and the server of DNS Final.
- A custom rule is added and edited on a full-screen editor: the name field
  and the JSON body taking the rest of the screen, Save in the app bar.
  Leaving it with Back with a name or body that differs from the opened one
  shows the shared "Unsaved changes" dialog: Save — same as the Save button
  (on an error the screen stays open with the message); Discard — leave
  without saving; Keep — stay.
- If the config contains `query_type` or `ip_version`, the legacy `strategy`
  is removed from all DNS rules (P11).
- IP addresses do not choose the DNS server (692). `ip_cidr`, `ip_is_private`
  and rule-sets of IP addresses only are left out on the way to the core; a rule
  with no domain condition left is not written to the config, with a build
  warning and a note next to it on the DNS tab. The record does not change. A
  rule with a set of both domains and addresses works by the domains. Exceptions:
  rules with `match_response`, sets whose contents are unknown, and a config
  where another rule has its own `strategy` (there a mixed set still checks the
  addresses of the answer).
- Orphans (a template rule without a template, a preset rule without an
  active preset) are removed on screen load and at build time.

## Boundaries

- The routing rule editor with the DNS option and the "DNS" badge on rules —
  [004-ROUTING](../../004-ROUTING/FEATURE.md).
- Import/export and merging of rules in a backup —
  [017-BACKUP_AND_STORAGE](../../017-BACKUP_AND_STORAGE/FEATURE.md).
- The rule editor does not check the server reference: the server may be
  removed after the rule is saved, so the check is at build time.

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 1 | [014F](../../../tasks/014F-dns-settings/spec.md) | Spec | DNS rules on the screen (back then — one JSON array) |
| 2 | [032](../../../tasks/032-dns-rules-schema-symmetry.md) | Implemented | Rule record kind `kind` + `presetId` |
| 3 | [039](../../../tasks/039-empty-template-dns-rules.md) | Implemented | Template without a catch-all rule, the rest goes to `dns.final` |
| 4 | [061](../../../tasks/061-dns-rules-refactor/spec.md) | Done | Named toggleable rules from several sources |
| 5 | [098](../../../tasks/098-reorder-subscriptions-and-unify-dns.md) | DONE | Unified drag-and-drop of DNS rules |
| 6 | [117F](../../../tasks/117F-dns-rework/spec.md) | Released | DNS option on a rule, atomic mirror group |
| 7 | [121](../../../tasks/121-preset-routing-king-dns-orphans.md) | Released | A disabled preset leaves no DNS rules |
| 8 | [231](../../../tasks/231-dns-badge-on-rules.md) | — | "DNS" chip on rules that affect DNS |
| 9 | [246](../../../tasks/246-preset-rule-array.md) | — | Legacy `strategy` is removed with `query_type`/`ip_version` |
| 10 | [253](../../../tasks/253-preset-dns-rules-array.md) | — | Preset DNS rule array, actions without a server |
| 11 | [256](../../../tasks/256-rule-force-ipv4-dns.md) | — | Force IPv4 on a user rule |
| 12 | [257](../../../tasks/257-dns-enable-unify-and-force-ipv4-visibility.md) | — | Preset DNS toggle — `dns_enable`, Force IPv4 on the DNS screen |
| 13 | [294](../../../tasks/294-dns-typed-model.md) | — | Typed rule model |
| 14 | [306](../../../tasks/306-dns-rule-delete-confirm.md) | ✅ | Confirmation for deleting a custom rule |
| 15 | [434](../../../tasks/434-srs-rule-multiple-rule-sets.md) | Done | Several `.srs` sets in one rule |
| 16 | [604](../../../tasks/604-dns-build-health-directions-bugs.md) | Done | A rule pointing to a missing server, or a rule-set rule without `server`, is left out with a warning |
| 17 | [626](../../../tasks/626-unsaved-changes-everywhere.md) | Implemented | Custom rule editor is a full-screen editor; "Unsaved changes" dialog on leaving it with an edit |
| 18 | [692](../../../tasks/692-rule-dns-option-needs-dns-visible-conditions.md) | Done | DNS option of a rule only with a condition the DNS layer can check; an IP-only rule gets no mirror |
