---
title: sing-box GUI for Linux: build from source
desc: Build a sing-box GUI on Ubuntu, Debian, Fedora or openSUSE: packages, the build script or Docker, TUN capabilities and the errors you may meet.
card: One script or one Docker command builds the program. Ready-made packages do not exist yet.
route: Linux → Sing-Box Launcher → your server → internet
topic: availability
product: launcher
kind: article
order: 830
date: 2026-12-22
related: nekoray-alternative, sing-box-gui-windows, manage-sing-box-openwrt-remote
---
# Is there a sing-box GUI for Linux?

Yes, if you are ready to build it. [Sing-Box Launcher](https://github.com/Leadaxe/singbox-launcher) is
a free open-source window for sing-box: you add links and subscriptions, choose rules and press
**Start**. There is no ready-made Linux package yet. The build takes one script or one Docker command
and gives you a single x86-64 program file.

## Build with the script

1. Install Go 1.26 from [go.dev](https://go.dev/dl/) or from your distribution. Check it with
   `go version`.
2. Install the system packages. For Debian and Ubuntu:

   ```bash
   sudo apt-get update && sudo apt-get install -y \
     build-essential pkg-config libgl1-mesa-dev libxcursor-dev \
     libxrandr-dev libxi-dev libxinerama-dev libxft-dev \
     libxkbcommon-x11-dev libxxf86vm-dev libwayland-dev
   ```

   For Fedora:

   ```bash
   sudo dnf install -y \
     mesa-libGL-devel libXcursor-devel libXrandr-devel libXi-devel \
     libXinerama-devel libXft-devel libxkbcommon-x11-devel \
     libXxf86vm-devel wayland-devel
   ```

   The lists for openSUSE, RHEL 9, Rocky and AlmaLinux are in the
   [Linux build guide](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/BUILD_LINUX.md#requirements).
3. Get the source and run the script:

   ```bash
   git clone https://github.com/Leadaxe/singbox-launcher.git
   cd singbox-launcher
   ./build/build_linux.sh
   ```

The script checks the packages and prints the install command if one is missing. The finished
`singbox-launcher` file appears in the same folder. If that name is taken, the new file is called
`singbox-launcher-1`.

## Or build in Docker

This way the libraries stay out of your system. Run it from the root of the repository:

```bash
docker build -f build/Dockerfile.linux --target export -o type=local,dest=. .
chmod +x singbox-launcher
```

## First start

1. Run `./singbox-launcher`.
2. If the **Local** tab says the core is missing, press **Download** there. The launcher uses its own
   sing-box build with XHTTP and AmneziaWG. A `sing-box` from your distribution is checked last, and
   the [README explains the search order](https://github.com/Leadaxe/singbox-launcher#linux-1).
3. Press **⚙️ Configurator**, open **Sources**, paste a link or a subscription address, press **Add**.
4. Press **Save**, return to **Local** and press **Start**.
5. The system VPN (TUN) needs two capabilities on the core file. If they are missing, the
   *Linux capabilities required* window shows the command with your path. In the default folder it is:

   ```bash
   sudo setcap 'cap_net_admin,cap_net_bind_service=+ep' \
     ~/.local/share/singbox-launcher/bin/sing-box
   ```

6. Press **Start** again.

## How to check

- The list on **Local** shows a ping for each server that answers.
- **Diagnostics → IP Check Services** opens sites that show your address. It should be the server's.
- **Traffic profiler** shows which program opened a connection and which server it used.

## Limits and common mistakes

- **`Package gl was not found` or `Xcursor.h: No such file`.** A system package is missing. Run the
  script again and install what it prints, or see the
  [build errors](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/BUILD_LINUX.md#troubleshooting).
- **Start asks for capabilities again.** A core update writes a new file, and the capabilities are
  lost. Repeat the command. If it does not help, the partition is mounted with `nosuid`. The way out is
  [in the troubleshooting guide](https://github.com/Leadaxe/singbox-launcher/blob/main/docs/TROUBLESHOOTING.md#start-asks-for-linux-capabilities-again-and-again).
- **A password is asked at start, stop or network change.** `systemd-resolved` asks permission for each
  DNS change. A user's recipe is in
  [this discussion](https://github.com/Leadaxe/singbox-launcher/issues/126). The project has not
  verified it on every distribution.
- **The VPN is on, but nothing loads.** On systems with `firewalld`, check that
  **TUN auto redirect (Linux)** is on in the Configurator's **Settings**.
- **No desktop on the machine.** The core runs without a window, and its packages are on the
  [sing-box site](https://sing-box.sagernet.org/installation/package-manager/).
- **Updates.** Run `git pull` in the source folder and build again.

## If the build fails

Write in [GitHub issues](https://github.com/Leadaxe/singbox-launcher/issues): name your distribution
and paste the error text.

On other computers the launcher installs without a build: see [Windows](case:sing-box-gui-windows) and
[macOS](case:sing-box-client-macos).
