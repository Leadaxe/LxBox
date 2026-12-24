---
title: Keep a VPN running after closing the app on Mac and Windows
desc: How to keep the VPN connected after you quit the app and bring it up at startup: the core as a system service, start at sign-in, tray and launch flags.
card: The core runs as a system service, so quitting the window does not drop the connection. How to set it up on a Mac and on Windows.
route: Computer → sing-box service → your server → internet|Launcher window: open or closed
topic: availability
product: launcher
kind: article
order: 960
date: 2026-12-22
related: sing-box-client-macos, sing-box-gui-windows, which-program-connects-where-windows-mac
---
# How do I keep the VPN running after I close the app on Mac or Windows?

[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher) can run the sing-box core as a
system service. You then quit the program and the VPN stays connected. The service starts with the
computer, so the VPN also comes back after a restart. This works on macOS and on 64-bit Windows 10
and 11.

## Closing the window and quitting are different

The launcher has two engines. A new installation uses the first one.

| | Process (classic) | Daemon (lxd) |
|---|---|---|
| Systems | Windows, macOS, Linux | macOS, Windows 10 and 11 (x64, arm64) |
| Window closed, tray icon left | VPN stays on | VPN stays on |
| **Quit** in the tray menu | VPN stops | VPN stays on |
| System rights for TUN | asked again in a new launcher session | once, when the service is installed |

If you only need to hide the window, close it and leave the icon in the tray. If the VPN has to
survive **Quit**, use the Daemon engine.

## Set it up on a Mac

1. Stop the VPN. The engine cannot be switched while it runs.
2. Open **Local → ⚙ → LOCAL** and choose **Daemon (lxd)**.
3. On the **Core** tab take the install command. You can copy it or press **Run in Terminal**. It
   starts with `sudo`, so macOS asks for the administrator password there.
4. The command prints a one-time invite. Paste it on the **Pairing** tab and press **Pair**.
5. Press **Start**. Starting, stopping and applying a new config no longer ask for a password.

macOS keeps the service as a
[launchd daemon](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html).
It loads when the system boots and starts the last working config. If you pressed Stop before the
restart, the VPN stays off.

## Set it up on Windows

1. Press **Start** with TUN on. Without administrator rights the launcher shows **TUN needs
   administrator rights**.
2. Choose **Install service** and confirm one Windows prompt. The launcher installs the service,
   pairs with it, switches the engine and starts the VPN.

The service has the
[automatic start type](https://learn.microsoft.com/en-us/windows/win32/services/automatically-starting-services),
so the VPN comes up before anyone signs in. The launcher itself then works without administrator
rights.

To have the launcher in the tray too, open **Settings → Connection** and tick **Start with
Windows**. The second box, **Connect VPN at sign-in**, also presses Start for you.
[The project's notes on start at sign-in](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.md#start-with-windows-and-connecting-at-sign-in)
describe the variants without the service.

## Without the service: launch flags

The Process engine suits Linux, Windows 7 and anyone who does not want a service. Two
[launch flags](https://github.com/Leadaxe/singbox-launcher#command-line-flags) help here:

```bash
singbox-launcher -start         # auto-start VPN on launch
singbox-launcher -tray          # start minimized to system tray
singbox-launcher -start -tray   # combined
```

Give the third line to the autostart tool of your system: LaunchAgents on a Mac,
`systemd --user` on Linux, or
[Task Scheduler](https://learn.microsoft.com/en-us/windows/win32/taskschd/task-scheduler-start-page)
on Windows. For TUN on Windows the task needs *Run with highest privileges* and a delay of 30–60
seconds, because the network may not be up right after sign-in.

The tray menu has **Start VPN**, **Stop VPN**, **Open** and **Quit**. With the Process engine it
also has **Select Proxy** for changing the server.

## How to check

- Connect, open [browserleaks.com/ip](https://browserleaks.com/ip) and note the address. Quit the
  launcher from the tray and reload the page. The address should be the same.
- On Windows open Services and find `sing-box-lxd`. It should be running.
- On a Mac open the launcher again. The **LOCAL** tab shows the state of the service.
- Restart the computer and check the address before you open the launcher.

## Limits and common mistakes

- **The VPN stops when you quit, although the service is installed.** Look at **Stop VPN when
  quitting the launcher** on the **LOCAL** tab. It should be off.
- **Daemon is chosen, but the old engine still works.** The switch happens after pairing. Paste the
  invite and press **Pair**.
- **Two copies start on Windows.** Use either Task Scheduler or **Start with Windows**, not both.
- **The boxes on the Connection page are grey.** The launcher runs as administrator. Start it the
  usual way and change them there.
- **The core was updated, the service was not.** The service runs its own protected copy. Use
  **Install or update service** on the **Core** tab after downloading a new core.
- **A bad config does not leave you without a VPN.** The service checks a new config first. If the
  new one fails to start, it returns to the last working one.
- **Linux and Windows 7 have no Daemon engine for the local computer.**

How the service is built and removed is in
[the engine documentation](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/DAEMON_AND_REMOTE.md).
The first installation is covered separately [for the Mac](case:sing-box-client-macos),
[for Windows](case:sing-box-gui-windows) and [for Linux](case:sing-box-gui-linux).
