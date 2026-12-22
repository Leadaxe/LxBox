---
title: sing-box client for macOS: Apple Silicon and Intel
desc: Install a graphical sing-box client on a Mac: which build fits Apple Silicon, recent Intel and macOS 10.13–11, how to add a VLESS link and check the route.
card: One launcher for Apple Silicon and for Intel Macs down to macOS 10.13. Which build to take and how to connect the first server.
route: Mac → Sing-Box Launcher → your server → internet
topic: setup
product: launcher
kind: article
order: 500
date: 2026-12-22
related: sing-box-gui-windows, manage-sing-box-openwrt-remote, sing-box-iphone
---
# Which sing-box client works on my Mac, including an old Intel one?

[Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher) is a free open-source window for
the sing-box core on macOS. It takes a subscription, a VLESS link or a WireGuard `.conf` and starts
the VPN without hand-written JSON. There are two Mac builds: a universal one, and one for Intel Macs
on macOS 10.13 to 11.

## Pick the build

| Your Mac | macOS | File in the release |
|---|---|---|
| Apple Silicon | 13 Ventura and newer | `…-macos.zip` |
| Intel | 12 Monterey and newer | `…-macos.zip` |
| Intel | 10.13 High Sierra to 11 Big Sur | `…-macos-catalina.zip` |

Both files are on the [latest release page](https://github.com/Leadaxe/singbox-launcher/releases/latest).
There is no `.dmg`: the app comes as a ZIP. The Apple menu → **About This Mac** shows your chip and
macOS version.

An Intel Mac with macOS older than 13 gets a legacy core build. It has no `naive` protocol, so naive
servers are left out of the config with a warning. VLESS servers stay.

## Install

**With the script.** It picks the build by macOS version, puts the app into `/Applications` and
clears the quarantine mark. The core comes with it. You can
[read the script](https://github.com/Leadaxe/singbox-launcher/blob/main/scripts/install-macos.sh)
before running it.

```bash
curl -fsSL https://raw.githubusercontent.com/Leadaxe/singbox-launcher/main/scripts/install-macos.sh | bash
```

At the end the script offers to create a protected copy of the core for the system-wide VPN. macOS
asks for the administrator password once. If you skip this, the launcher asks on the first start.

**With Homebrew.** The cask lives in [Leadaxe/homebrew-tap](https://github.com/Leadaxe/homebrew-tap).
The core downloads on the first launch.

```bash
brew install --cask leadaxe/tap/singbox-launcher
```

**By hand.** Unpack the ZIP, then clear the quarantine mark in the folder with the app:

```bash
xattr -cr "singbox-launcher.app" && chmod +x "singbox-launcher.app/Contents/MacOS/singbox-launcher"
```

If macOS still refuses to open it, go to **System Settings → Privacy & Security → Open Anyway**.
Apple describes this button [on its support page](https://support.apple.com/en-us/102445).

## Add a server and connect

1. Open the launcher, tab **Local**. If the core is missing, press **Download**.
2. Press **⚙️ Configurator** and open the **Sources** tab.
3. Paste a subscription URL, a server link such as `vless://…`, or the text of a WireGuard `.conf`,
   and press **Add**.
4. Look through **Rules** and **DNS**. The ready-made rule sets are described
   [in the README](https://github.com/Leadaxe/singbox-launcher#declarative-routing-with-preset-bundles).
5. Press **Save**, go back to **Local** and press **Start**.

No server yet? An empty **Sources** tab has the **Get free WARP servers** button. It registers a
Cloudflare WARP account and adds the servers for you.

Settings from the phone move over as well. L×Box on Android has
[Transfer to desktop](guide:transfer-to-desktop-moves-the-shared-part-of-settings-to-the-desktop-launcher),
and the launcher reads that file in **Configurator → Final → Backup**.

## How to check

- The left column of **Local** lists the servers with their ping.
- The **Diagnostics** tab has **IP Check Services**. The page you open should show the address of
  your server.
- **Traffic profiler**, the button under Start/Stop, lists the connections: which program opened
  them, where they go and through which server.

## Limits and common mistakes

- **The app is not signed with an Apple developer certificate.** That is why macOS asks about it on
  the first launch, and why the quarantine step exists.
- **Apple Silicon on macOS 12.** The window opens, but the core needs macOS 13.
- **`curl: (60) … certificate is not yet valid`.** The Mac's clock is behind. Turn on automatic date
  and time and run the command again.
- **DNS goes past the tunnel.** macOS sends system DNS queries through the physical network
  interface, so DNS rules may not apply to them. The project
  [documents the cause and a workaround](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.md#tun-is-up-but-dns-queries-go-past-the-tunnel).
- **The core does not start.** Open **Diagnostics → Log window** and look for the line with `FATAL`.
  It names the part of the config that failed.
- **You only need sing-box with your own JSON.** The sing-box project has
  [its own Apple client](https://sing-box.sagernet.org/en/docs/clients/apple/) for macOS 13 and newer.

The same launcher runs [on Windows](case:sing-box-gui-windows) and can manage
[sing-box on a router](case:manage-sing-box-openwrt-remote).
