# 823 — Quick actions only from the app itself

| Field | Value |
|-------|-------|
| Status | In progress: in the branch `claude/security-quick-actions`, waits for the emulator check |
| Start date | 2026-12-30 |
| End date | — |
| Commits | see the branch |
| Related specs | [032F](032F-quick-connect/spec.md), [014](014-quick-connect-tile-shortcut.md) |

## Problem

The main window runs a quick action (connect / disconnect / toggle) without
checking that the app or the system asked for it.

## Diagnosis

The window has to be exported: the home screen and `lxbox://` links open it. The
action was read from any intent that reached it.

## Solution

The window runs an action only when the app itself opened it
(`QuickAction.accepted`); otherwise the action is dropped and the window just
opens. Two signs of an own launch:

1. **The alias.** The tile, the shortcuts and our own receivers (the VPN consent
   path) open the window through the non-exported `activity-alias`
   `.QuickActionActivity`.
2. **The launching package named by the system.** Shortcuts pinned by older
   versions point at the window itself. The launcher does not start a shortcut's
   intent: it calls `LauncherApps.startShortcut`, and the system starts the
   intent with the identity of the publisher
   (`LauncherAppsService.startShortcutIntentsAsPublisher` →
   `startActivitiesAsPackage`). So the system names L×Box as the launching
   package. Since Android 11 it checks that name against the uid of the caller
   (`assertPackageMatchesCallingUid`); the app has shortcuts from Android 11 on,
   below it this sign is not accepted. The sender's own referrer fields are
   removed before the name is read.

So a shortcut pinned before the update works from the first tap, without opening
the app. At the first start of the `:bg` process the pinned shortcuts are also
rewritten to the alias (`QuickShortcuts.migrateIntents`, once).

A `lxbox://` link never carries an action.

## Risks and edge cases

- `am start -n com.leadaxe.lxbox/.MainActivity --es action …` from adb no longer
  switches the VPN: adb is another uid. Use the Debug API or the automation
  broadcasts.
- The automation receivers behind their toggle ([AUTOMATION](../../AUTOMATION.md))
  are unchanged.

## Verification

- `QuickActionTest` (JVM); the platform behaviour was read in the sources of
  Android 11–14 and 16.
- On an emulator: an action from another uid leaves the VPN as it was; the tile,
  the shortcut of the long press and a shortcut pinned before the update work.

## Unresolved / follow-up

- None.
