# 823 — Home screen controls for VPN and servers

| Field | Value |
|---|---|
| Status | Implemented, launcher check pending |
| Start date | 2026-12-27 |
| Related | [Issue 269](https://github.com/Leadaxe/LxBox/issues/269), [Quick toggle](../features/014-AUTOMATION/FUNCTIONS/quick-toggle.md) |

## Problem

Changing the tunnel requires opening the shade or finding the app. A second,
larger control should also offer the servers of a selectable group.

## Diagnosis

`LxBoxTileService` lives alongside the VPN in `:bg`. The authoritative
`TunnelState` is local to that process. The tile can collapse the shade to
request permission. A home screen action needs its own user-initiated consent
flow. The core owns live selection and `PendingGroupPicks` applies choices
made offline to the matching saved configuration.

## Solution

`VpnWidgetProvider` and `ServerWidgetProvider` share the service process and
render `TunnelState.snapshot` via `WidgetViews`. Service events, teardown,
configuration and locale changes refresh all copies without polling. Each
copy of the larger widget keeps its own page and group in `NativeCache`.
The switch starts as a single round 1×1 button. A launcher cell can be
taller than it is wide. Scale the entire circular icon uniformly inside the
cell and keep the full cell tappable. On horizontal resize, use a 2×1 bar
with the app name and state. Each copy responds to its own width. Resizing
back restores the single button without changing the tunnel.

The power bar sends a state-specific command. `WidgetConnectActivity` checks
permission on a user-initiated start and rechecks the tunnel after the dialog.
Stop uses the same service entry point as the tile. Neither transition offers
a power action. Proxy mode skips system VPN preparation.

`WidgetServers` reads selectable core groups when connected and selectors in
the saved configuration when disconnected. A live pick updates the core and
the open app. An offline pick is queued under the existing file lock with
the config digest. The widget never rewrites the config or starts VPN on a
server tap. Paging replaces the previous buttons so delayed taps cannot be
redirected to a different server.

## Local checks

- Flutter 3.47.1, JDK 17, Android SDK 37.0. The operator requested a local
  ARM64 release build with a disposable debug signing key. The APK passed
  signature and alignment verification. Its manifest contains both providers
  and the consent activity in `:bg`, all private. The packaged compact layout
  requests one cell in both dimensions and supports horizontal resizing.
  All four button images have square viewports. Both layouts scale their
  images uniformly. The wide layout shows the status at 100 dp and above.
  The disposable build used a separate application ID so it could coexist
  with an earlier test build. The project keeps its original ID.
- `flutter analyze --no-pub`, strict hardcoded string and architecture checks,
  and `git diff --check` passed.
- All 31 JVM tests passed across `VpnWidgetTest`, `PendingGroupPicksTest` and
  `TunnelStateTest`. The first run exposed six failures when replacing a
  pending file on Windows. The Windows path now uses an atomic move with
  replacement. Android keeps its same-directory rename.

## Device checks still pending

- Check all four states, repeated or stale taps, start failure and revocation.
- Accept and deny VPN permission, then retry. Proxy mode skips consent.
- Exercise both sizes together, also after changing language, removing a
  widget, restarting the service process and switching VPN from the app or tile.
- Check independent pages, an empty config, live changes and a queued pick
  after a configuration change. Never apply a stale pick to a different group.
- Verify layout at different sizes and with long server names. Neither a
  device nor an emulator was used for this change.
- Add two switches. Resize just one horizontally from 1×1 to 2×1 and back.
  Check that both keep a round icon, including on tall launcher grids, and
  only the wider copy shows the state in text. A launcher may keep the old
  placement after an upgrade. Check a newly added widget as well.
