# 777 — Explain the node budget cut on a subscription

| Field | Value |
|-------|-------|
| Status | In progress |
| Start date | 2026-12-01 |
| End date | — |
| Commits | — |
| Related specs | node budget (`node_budget`, App settings → General → Node budget) |

## Problem

The app has one node budget (`node_budget`, default 1000) shared by all
subscriptions. Manual servers count first and are never cut; subscriptions
are trimmed to what is left. When a subscription is trimmed, its row in the
subscriptions list shows `448 of 594 nodes` and a small `⚠` icon whose
tooltip ("Node budget in App settings") opens only on long press. The
subscription screen says nothing about the cut.

A user in the support chat (01.12.2026): the warning icon is on, you open the
subscription expecting an explanation, and there is none.

The budget logic itself does not change (owner decisions 04.11.2026: one
global budget; the client is not tuned for 7k nodes).

## Solution

Two places, one text. Interface strings are English (l10n keys), with ru/zh
translations.

**Subscription screen** (`SubscriptionMeta`): under the `N nodes` row, when
the subscription is cut by the budget, a summary row built like the
neighbouring `N entries dropped` row (error-coloured `warning_amber_rounded`
14 px, `bodySmall` text, chevron). Tap opens App settings on the General
tab, where the Node budget field is.

- Regular cut: `Showing 448 of 594 nodes: the node budget (1000) is shared by all subscriptions`
- Manual servers take the whole budget (kept = 0): `No nodes shown: manual servers use the whole node budget (1000)`

**Subscriptions list** (`subscription_entry_subtitle.dart`): the same `⚠`
icon; its tooltip opens on a short tap (not long press) and carries the same
sentence. The hit area is slightly larger than the 12 px icon. Tapping the
rest of the row still opens the subscription, where the row above leads to
settings. The `Budget used by manual servers` label next to the icon stays.
The old key `Node budget in App settings` is removed.

Not to be confused with `N dropped` (entries that did not become nodes) —
that summary is separate and unchanged.

## Risks and edge cases

- The settings screen opens on the General tab, not scrolled to the field.
- A disabled subscription keeps the muted icon colour in the list, as before.

## Verification

- Widget tests: the subscription screen row (both texts, tap opens App
  settings) and the list icon (tooltip on tap with the same text).
- CI, build-fast, emulator check by the verifying session.

## Unresolved / follow-up

—
