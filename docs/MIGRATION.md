# Moving to L×Box from WireGuard and AmneziaVPN

[Русский](MIGRATION.ru.md)

WireGuard tunnels and AmneziaWG servers work in L×Box unchanged: the same key,
the same server. Only the config moves; the server needs no new setup. The
screenshots are from WireGuard 1.0.20260315 and AmneziaVPN 5.1.1; the data in
them is made up, and keys and addresses are hidden.

The shortest way is the original config from your provider or administrator:
a `.conf` file, a QR code or a `vpn://` key. If you still have it, add it to
L×Box directly and skip the sections below:

- a file — **Servers** → **⋮** → **Import from file…**;
- a QR code — **Servers** → **⋮** → **Scan QR code**;
- text or a key — paste it into the **Subscription URL or proxy link** field
  at the top of **Servers** and tap **+**.

## From WireGuard

A single tunnel in WireGuard has no Share button and no QR code. The app only
gives out all tunnels at once, as one zip archive. L×Box does not open the
archive: the `.conf` files are extracted from it first.

### Step 1. Export the tunnels to an archive

In WireGuard: **⋮** → **Settings** → **Export tunnels to zip file**. The
archive `wireguard-export.zip` goes to the Download folder. If the phone has a
screen lock, WireGuard asks you to unlock it.

<img src="screenshots/migration/wg-1-tunnels.jpg" width="240" alt="Tunnel list in WireGuard"/>
<img src="screenshots/migration/wg-2-export.jpg" width="240" alt="WireGuard settings, Export tunnels to zip file"/>
<img src="screenshots/migration/wg-3-saved.jpg" width="240" alt="WireGuard shows where the archive was saved"/>

### Step 2. Extract the .conf files from the archive

In the Files app, open Downloads and tap `wireguard-export.zip`: the archive
opens as a folder with one `.conf` file per tunnel. Long-press to select the
files → **⋮** → **Extract to…** → choose Downloads → **Extract**. The `.conf`
files appear next to the archive.

<img src="screenshots/migration/files-1-zip-opened.jpg" width="240" alt="The archive opened in Files, Home.conf and Work.conf inside"/>
<img src="screenshots/migration/files-2-extract-to.jpg" width="240" alt="Both files selected, Extract to in the menu"/>
<img src="screenshots/migration/files-3-extract-here.jpg" width="240" alt="Downloads chosen, the Extract button"/>
<img src="screenshots/migration/files-4-extracted.jpg" width="240" alt="Home.conf and Work.conf in Downloads"/>

### Step 3. Add the files to L×Box

In L×Box: **Servers** → **⋮** → **Import from file…** → pick a `.conf` file.
The node is named after the file and appears in the list. If you pick several
files at once, L×Box offers to put them into one folder.

<img src="screenshots/migration/lxbox-1-import-menu.jpg" width="240" alt="Servers menu, Import from file"/>
<img src="screenshots/migration/lxbox-2-pick-conf.jpg" width="240" alt="File picker: Home.conf and Work.conf"/>
<img src="screenshots/migration/lxbox-3-imported.jpg" width="240" alt="Home and Work nodes in the Servers list"/>
<img src="screenshots/migration/lxbox-4-node.jpg" width="240" alt="The Home node screen"/>

## From AmneziaVPN

For a server added to AmneziaVPN with a key, the app shows neither the key, nor
the config, nor a QR code. The AmneziaVPN backup (`.backup`) is encrypted and
L×Box does not read it. So what moves is the original `vpn://` key — the one
you got from your provider or administrator.

Paste the key into the **Subscription URL or proxy link** field at the top of
**Servers** and tap **+**. If the key is saved as a file, **Servers** → **⋮**
→ **Import from file…** works too. The node takes the server name from the
key — the one AmneziaVPN shows in its server list.

<img src="screenshots/migration/lxbox-5-key-in-field.jpg" width="240" alt="A vpn:// key pasted into the field on Servers"/>
<img src="screenshots/migration/lxbox-6-key-added.jpg" width="240" alt="The Work node from the key in the Servers list"/>
<img src="screenshots/migration/lxbox-7-key-node.jpg" width="240" alt="The Work node screen, AmneziaWG protocol"/>

L×Box takes only AmneziaWG and WireGuard servers from a key; the other
AmneziaVPN protocols (OpenVPN, Xray and others) in the key are skipped.

## What will not work

- Taking tunnels from WireGuard or AmneziaVPN without the user: both apps keep
  their configs in their private folder, and Android gives other apps no
  access to it.
- Opening a zip archive in L×Box: to an archive L×Box answers “This is a zip
  archive. Extract the .conf files from it first, then import them.”

  <img src="screenshots/migration/lxbox-8-zip-refused.jpg" width="240" alt="L×Box message about a zip archive"/>
- Opening a `.conf` file from Files straight in L×Box through “Open with” or
  “Share”: L×Box is not in those lists; the file is added with
  **Import from file…**.
