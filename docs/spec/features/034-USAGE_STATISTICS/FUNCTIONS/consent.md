[English](consent.md) · [Русский](consent.ru.md)

# Consent — the question, two switches, "See what is sent", "Delete my data"

The person decides whether statistics are sent and how; everything they
decide lives in one block of Settings.

| Field | Value |
|------|----------|
| Feature | [034-USAGE_STATISTICS](../FEATURE.md) |
| Promises | P1 P2 P4 P8 |
| State | ✓ implemented in the app, 2026-12-13; not yet released |

## What it does

Asks once, keeps the answer in two switches, shows the exact summary that
would leave, and deletes what was sent on request.

## Settings block

```
Usage statistics

[ ] Share usage statistics
    Once a day: app version, Android version, language, which features
    are on and what failed. A random ID, not linked to you.
    Privacy policy

[✓] Send only through the VPN or proxy
    Never send from your real address.

    See what is sent
    Delete my data
```

- **Share usage statistics** — off by default, on every install channel.
- **Send only through the VPN or proxy** — on by default; greyed out while the
  first switch is off. Works the same in every mode, including proxy-only, and
  lives only in Settings.
- **Privacy policy** opens the policy section about statistics.
- **See what is sent** opens a screen with the summary that would be sent now:
  first decoded by the dictionary (`Auto groups, Fastest: 1`), below it the
  exact JSON. Available with the first switch off too: it shows what the
  first summary would carry, built from the last 2 days; nothing is sent.
- **Delete my data** asks the server to delete everything stored under the
  current ID, then erases the local ID and the accumulated data.
  Confirmation: **Delete the statistics sent from this device?** [Cancel]
  [Delete]. If the request cannot be sent now: **Could not reach the server.
  Try again with the VPN on.**

## One-time question

New installs see it at first run, after the question about the update check;
people who update see it once at the first launch of the new version.
Closing it with Back means Skip.

```
Share usage statistics?

Once a day, while the VPN is on, L×Box sends the app version, Android
version, language, which features are on and what failed. A random ID,
not linked to you. No server addresses, no subscriptions, no sites.

See what is sent                                   [Skip]  [Share]
```

## Rules and invariants

- Turning **Share usage statistics** on creates a new ID; turning it off
  erases the ID and cuts the local counters to the last 2 days.
- The word "anonymous" is not used: with a lasting ID the data is
  pseudonymous.
- A new dictionary entry in a new version does not bring the question back.
- The question is asked once: not after the server stopped the statistics,
  not when sharing is already on; turning the switch in Settings counts as an
  answer. Back or a tap outside means Skip.
- **Delete my data** is available while there is an ID (sharing on). It goes
  the same way as a summary: with **Send only through the VPN or proxy** on
  and the tunnel down it is not sent and the message above is shown. Only an
  accepted request erases the ID; with no answer or a refusal nothing changes
  on the device.
- Both switches and the "asked" mark live in the statistics file, not in the
  settings: a backup restored on another phone does not turn sharing on.
- Texts not fixed above: turning sharing off shows **Statistics are off. The
  ID on this device is erased.**; an accepted delete — **Statistics deleted
  from the server and this device.**; a refused one — **The server did not
  delete the data. Try again later.**
- The question appears only in a version released when the statistics server
  already accepts summaries, first in a beta: it is asked once and must not
  be spent on a dead address.

## Boundaries

- Store declarations and the privacy policy text are filled outside the app.

## Revisions

| # | Revision | Status | Summary |
|---|---|---|---|
| 1 | [Usage statistics (opt-in)](../../../tasks/809-usage-statistics.md) | Draft | Settings block, one-time question, "See what is sent", "Delete my data" |
