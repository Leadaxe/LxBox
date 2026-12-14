# 812 — Traffic quota and expiry in the Servers list

| Field | Value |
|-------|-------|
| Status | Implemented; widget tests green locally; not checked on the emulator (owner's decision 14.12: no emulator run) |
| Start date | 2026-12-14 |
| End date | — |
| Related specs | launcher: the same data in the Sources list row |

## Problem

The traffic quota and the expiry date a provider sends in the
`subscription-userinfo` header were visible only on the subscription screen
(Servers → tap a subscription). Users asked in the support chat to see them
without opening each subscription. The launcher already shows both in the row
of its Sources list.

## Solution

A subscription row in the Servers list gets a second line under
«4 nodes · 3h · just now»:

- `12.30 GB / 50.00 GB used` — when the provider sent a quota (total > 0);
- `18 days left` / `5 hours left` / `Expired` — when the provider sent an
  expiry date.

The words and number formats are those of the subscription screen. No data
from the provider — no line; only an expiry — only the expiry. The colour is
the usual muted colour of the row (dimmed for a disabled subscription); nothing
is highlighted in red. The home screen and the VPN notification are unchanged.

## Verification

- `app/test/screens/subscription_entry_quota_test.dart`: quota and expiry,
  expiry only / expired, no data.
- A render of the real row widgets (five subscriptions) was shown to the owner.
