# 819 — Rules as a link

| Field | Value |
|-------|-------|
| Status | In progress |
| Start date | 2026-12-21 |
| End date | — |
| Related specs | [396](396-rule-export-import.md) rule export and import; [rule exchange](../features/004-ROUTING/FUNCTIONS/rule-transfer.md) |
| Issues | [#252](https://github.com/Leadaxe/LxBox/issues/252), [#253](https://github.com/Leadaxe/LxBox/issues/253) |

## Problem

Rules move between devices only as a file: Export rules… saves it, Import
rules… picks it. Users want to pass rules as a link in a chat, on a page or
in a bot, and to import a rules file by its address. The app opens no
external links at all.

## Decision

Owner, 2026-12-21: "turn a rule into a link, teach the app to read and to
generate rule links". Details settled with the project lead the same day.

### Link format

The grammar of the app's internal links stays: `lxbox://<action>:<payload>`.
The new action is `rules`; the internal `route:`, `add:`, `share:` are not
touched and are not opened from outside.

1. **Rules inside the link:** `lxbox://rules:<data>`. `<data>` is the same JSON
   as the export file (`app`, `kind`, `format`, `source_app_version`, `rules`,
   `dns_servers`, `dns_rules`; no `created_at`, no indentation), compressed with
   raw DEFLATE and written as base64url without `=`.
   Reading is lenient: standard base64, `=` padding, zlib-wrapped data and
   uncompressed JSON are accepted too.
2. **Rules by address:** `lxbox://rules:https://host/path.json`. The app
   downloads the file (same format as the export file) and shows the same
   preview. `https` only; `http` is refused. Up to 5 MB, 30 s.

### Length limit

A generated link is at most **4000 characters**, one Telegram message.
Longer: "Copy as link" is disabled with the note "Too long for a link (%d of
4000 characters) — save a file instead". Long lists go as a file or as a file
on a site plus a link with its address.

### Generating

Export rules… → the same steps → the sheet of ways gets "Copy as link"
("Opens L×Box with these rules to review"). It puts the link on the
clipboard: "Link copied".

### Reading

- **From outside:** a tap on `lxbox://rules:…` in a browser or another app
  opens L×Box (cold start and a running app). The app opens Routing → Rules
  and the import preview.
- **Inside:** Import rules… asks "From file" / "From link". "From link" opens
  a field for an `lxbox://rules:…` link or an `https://` address of a rules
  file; a matching link on the clipboard is put there.
- An `lxbox://` link with another action from outside: "This link is not
  supported by this app version".

### Confirmation

Always the existing import preview: rules with checkboxes, warnings, Cancel
and "Import (N)". Nothing changes before "Import". On top of it:
- from outside: "Opened from a link. Check the rules before importing.";
- by address: "Downloaded from %s" (the host).

No separate window before the download: the preview after it is the
confirmation. While the file downloads, a window shows "Downloading rules…"
with progress and Cancel. Imported rules behave as from a file. A running VPN
is not touched.

### Errors

- "This link has no rules or is damaged" — empty payload, bad base64, not
  inflatable, not JSON.
- "Only https addresses are allowed".
- "Could not download rules: %s"; "The file is too large".
- File errors — as for a file today.

### The launcher

The launcher has no rule links, no scheme and no rule export. The format is
passed to it by the project lead with the proposal to read such a link when
it is pasted.

## Not covered

Links that add a subscription or a server (#253), a QR code, "Share as link",
Smart-paste on the Servers screen.

## Verification

- Unit tests: encode → decode round trip, lenient decoding, limit, errors.
- Emulator: export → Copy as link → open the link from outside (adb VIEW) →
  preview → import; Import → From link with the link and with an https
  address; a damaged link; Cancel during the download.
