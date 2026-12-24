---
title: Transfer VPN settings to a new phone or computer in one file
desc: Move VPN subscriptions, servers and routing rules to a new Android phone, or between the phone and a computer. What the file holds and what it does not.
card: Subscriptions, servers and rules move to a new phone or to a computer in one file.
route: old phone → backup file → new phone | phone → shared file → computer
topic: setup
kind: case
order: 870
date: 2026-12-22
related: vpn-android-tv-setup-from-phone, migrate-from-other-clients, share-vpn-rules-and-servers-link-qr
---
# How do I transfer VPN settings to a new phone or a computer?

In L×Box open **App Settings → General → Backup & restore**, tap **Export...** and open the file on
the new phone. For a computer use the **Transfer to desktop** card on the same screen: it writes a
file that the desktop client reads.

## Which button for which move

| Move | On the source | On the target |
|---|---|---|
| Phone → new phone | **Export...** | **Restore from backup** or **Pick file...** |
| Phone → computer | **Transfer to desktop → Export** | Sing-Box Launcher: **Import…** |
| Computer → phone | Sing-Box Launcher: **Export…** | **Transfer to desktop → Import** |
| Phone → TV | **Send to TV** | **Receive from phone** |

The two kinds of file do not replace each other. An **Export...** file is a full copy for L×Box
itself. A **Transfer to desktop** file holds the part both programs understand. The TV has its
[own article](case:vpn-android-tv-setup-from-phone).

## To a new phone

1. On the old phone tap **Export...**. The boxes **Server lists**, **Routing**, **App settings** and
   **VPN system toggles** are already ticked.
2. Choose **Save to file**, **Save to Downloads** or **Share**. The file is called
   `lxbox-backup-v<version>-<date>.json`.
3. Move the file to the new phone by cable, cloud drive or a private message to yourself.
4. Install L×Box there. On the empty home screen tap **Restore from backup** and choose the file.
   Subscriptions update at once.
5. Tap **Start**. Android asks for permission to create a VPN connection, as on any first start.

[Google's own phone-to-phone transfer](https://support.google.com/android/answer/6193424) is a
separate thing. For L×Box use this file: you see what is in it, and it works between any two Android
phones.

## If the new phone already has settings

Tap **Pick file...**. The **Import backup** window shows the creation date, the app version and the
contents with counters. Untick what you do not want, then choose the mode:

- **Merge with existing** is the default. It adds what is missing and keeps yours. New rules go
  below your own, so yours have priority.
- **Replace all** swaps the ticked parts for the contents of the file. This cannot be undone.

All categories are described in
[Export](guide:export-saves-the-chosen-categories-to-a-file) and
[Import](guide:import-shows-the-files-contents-before-applying).

## Between the phone and a computer

[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher) is our client for Windows, macOS and
Linux. The shared file carries subscriptions, servers, rules, DNS and the settings both sides have.

1. On the phone tap **Transfer to desktop → Export**. The **Not included in the file** window lists
   what has no place in the shared format.
2. On the computer open **Configurator → Final → Backup** and click **Import…**.
3. For the way back click **Export…** there, and on the phone use **Transfer to desktop → Import**.

Before it applies anything, the phone shows what came and a **Not applied as-is** list. Details:
[Transfer to desktop](guide:transfer-to-desktop-moves-the-shared-part-of-settings-to-the-desktop-launcher).

## How to check

1. The summary after an import names the numbers: `Imported: 2 server lists, routing (18 rules), 40
   app settings`.
2. In **≡ → Subscriptions & proxy** every subscription has a server count. If it is zero, tap ⟳.
3. Turn on the VPN and open [cloudflare.com/cdn-cgi/trace](https://www.cloudflare.com/cdn-cgi/trace).
   The `ip=` line shows the address of your server.

## Limits and common mistakes

**The file is a key to your servers.** Subscription links and server passwords are in it as plain
text. Do not post it in a chat, and delete it after the move. Leave **Debug API config** unticked: it
contains an access token.

**Import from the computer replaces your rules.** The window says `Importing replaces the current
rules`. Run an ordinary **Export...** first if the phone has rules you need.

**The old phone has an old version.** Files made by L×Box 2.26.0 or newer are not read by earlier
versions. Update the app on the receiving side:
[releases](https://github.com/Leadaxe/LxBox/releases).

**The new phone gets a stub instead of servers.** The provider may count devices. Remove the old
phone in the provider's panel, as in
[“App not supported”](case:subscription-app-not-supported-empty-list).

**A subscription from a file is empty.** The backup does not store its servers. Open **Edit source**
and choose the file again.

**Only one workspace was saved.** The backup contains the current
[workspace](case:vpn-profiles-home-work-android). Load the next one and repeat **Export...**.

**You come from another app.** Its backup is a different format. See
[moving from other clients](case:migrate-from-other-clients). To pass on a few rules, not everything,
[send them as a link](case:share-vpn-rules-and-servers-link-qr).
