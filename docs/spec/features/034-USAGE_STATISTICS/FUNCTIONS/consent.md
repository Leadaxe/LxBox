[English](consent.md) · [Русский](consent.ru.md)

# Consent — the question, two switches, "See what is sent", "Delete my data"

The person decides whether statistics are sent and how; everything they
decide lives in one block of Settings.

| Field | Value |
|------|----------|
| Feature | [034-USAGE_STATISTICS](../FEATURE.md) |
| Promises | P1 P2 P4 P8 |
| State | ✓ implemented in the app, 2026-12-13; released in v2.27.0-rc.3 |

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

[✓] Don't send while roaming
    Wait for a network that is not roaming.

    See what is sent
    Last sent: 14 Dec, 09:12
    Delete my data
```

- **Share usage statistics** — off until the person answers the one-time
  question or turns it on here, on every install channel.
- **Send only through the VPN or proxy** — on by default; greyed out while the
  first switch is off. Works the same in every mode, including proxy-only, and
  lives only in Settings.
- **Don't send while roaming** — on by default, also for people who had
  statistics on before it appeared; greyed out while the first switch is off.
  While it is on and the phone's network is roaming, nothing is sent: the
  summary waits for a network that is not roaming, collected data and the
  schedule stay as they were. With the VPN on, the network under the VPN
  counts.
- **Privacy policy** opens the policy section about statistics.
- **See what is sent** opens a screen with the summary that would be sent now:
  first the phone language and region and the app's region (**Phone language**,
  **Phone region**, **Usage region**, each only when the summary has it), then the decoding by the dictionary
  (`Auto groups, Fastest: 1`), below it the exact JSON. Available with the first switch off too: it shows what the
  first summary would carry, built from the last 2 days; nothing is sent.
  Before the first whole day it shows the registration — the header and `f`
  without the period fields — which is what leaves after consent once there
  is a path and the next-attempt time allows.
- **Last sent** — a line under **See what is sent** with the day and time the
  last report or registration was accepted by the server, in the phone's time
  zone and the interface language: `Last sent: 14 Dec, 09:12`. **Not sent
  yet** until the first one is accepted. Turning the first switch off and
  **Delete my data** do not clear it.
- **Delete my data** asks the server to delete everything stored under the
  current ID; once the server accepts, it turns statistics off, erases the
  local ID and keeps only the last 2 days of counters on the phone.
  Confirmation: **Delete the statistics sent from this device?** [Cancel]
  [Delete]. If the request cannot be sent now: **Could not reach the server.
  Try again with the VPN on.**

## One-time question

New installs see it at first run, after the question about the update check;
people who update see it once at the first launch of the new version.

```
Help improve L×Box

L×Box sends anonymous usage data to help improve the app. You can turn
it off any time in App Settings → General.

[✓] Share anonymous usage statistics
    [✓] Don't send while roaming

                                                              [OK]
```

The box starts ticked in every version except the one from F-Droid
(Google Play, GitHub, and an APK installed by hand, which counts as GitHub)
and unticked in the version from F-Droid. While it is unticked, a red block
shows under it:

```
This data is critically important for the development of the app and
is truly anonymous. By keeping the box ticked you help the project grow.
See the full list of what is sent
```

In the F-Droid version the second sentence reads **By ticking the box you
help the project grow.** — there the block is visible from the start. **See
the full list of what is sent** opens the "See what is sent" screen; coming
back keeps the box as it was.

- With the box ticked there is one button, **OK**: it turns **Share usage
  statistics** on.
- With the box unticked **OK** is replaced by two buttons: **No, thanks** on
  the left leaves statistics off, the highlighted **OK, send** on the right
  turns them on.
- **Back** or a tap outside closes the window and leaves statistics off,
  whatever the box shows.
- **Don't send while roaming** sits under the main box, starts ticked and is
  greyed out while the main box is unticked; **OK** / **OK, send** keep what
  it shows.

## Rules and invariants

- Turning **Share usage statistics** on creates a new ID; turning it off
  erases the ID and cuts the local counters to the last 2 days.
- The one-time question calls the data anonymous (owner's decision,
  2026-12-13); the Settings block and the privacy policy describe it exactly,
  with the random ID.
- A new dictionary entry in a new version does not bring the question back.
- The question is asked once: not after the server stopped the statistics,
  not when sharing is already on; turning the switch in Settings counts as an
  answer. OK, Back and a tap outside all count as an answer; the "asked" mark
  is written after the answer, so an app killed with the question on screen
  asks again at the next launch.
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
| 1 | [Usage statistics (opt-in)](../../../tasks/809-usage-statistics.md) | Done | Settings block, one-time question, "See what is sent", "Delete my data" |
| 2 | [Usage statistics (opt-in)](../../../tasks/809-usage-statistics.md) | Done | "Don't send while roaming", on by default |
