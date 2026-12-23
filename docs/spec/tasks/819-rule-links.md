# 819 — Rules as a link

| Field | Value |
|-------|-------|
| Status | Rules: done, checked on the emulator. Subscription and server links, the slash form: written and tested, a tap in Chrome is not checked yet |
| Start date | 2026-12-21 |
| End date | 2026-12-23 |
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

Written as `lxbox://<action>/<data>` since 2026-12-23 (see "Subscription and
server links"). Until then links were written as `lxbox://rules:<data>`; that
form and `lxbox:rules:<data>` are still read. The internal `route:`, `add:`,
`share:` keep the colon, are not touched and are not opened from outside.

1. **Rules inside the link:** `lxbox://rules/<data>`. `<data>` is the same JSON
   as the export file (`app`, `kind`, `format`, `source_app_version`, `rules`,
   `dns_servers`, `dns_rules`; no `created_at`, no indentation) in UTF-8,
   compressed with raw deflate per RFC 1951 without the zlib header (Dart
   `ZLibEncoder(raw: true)`) and written as base64url (RFC 4648 §5) without `=`.
   Reading is lenient, in this order: drop spaces and line breaks, turn `+/`
   into `-_`, cut `=`; then try raw deflate, zlib, uncompressed JSON. The
   unpacked data is limited to 5 MB, like a file. A link is read at any length.
   `format: 1` (the old L×Box form) is read only by L×Box; links are written
   with `format: 2`.
2. **Rules by address:** `lxbox://rules/https://host/path.json`. The app
   downloads the file (same format as the export file) and shows the same
   preview. `https` only; `http` is refused. Up to 5 MB, 30 s.

### Length limit

A generated link is at most **4000 characters**, one Telegram message. The
limit is for writing only.
Longer: "Copy as link" is disabled with the note "Too long for a link (%d of
4000 characters) — save a file instead". Long lists go as a file or as a file
on a site plus a link with its address.

### Generating

Export rules… → the same steps → the sheet of ways gets "Copy as link"
("Opens L×Box with these rules to review"). It puts the link on the
clipboard: "Link copied".

### Reading

- **From outside:** a tap on `lxbox://rules/…` in a browser or another app
  opens L×Box (cold start and a running app). The app opens Routing → Rules
  and the import preview.
- **Inside:** Import rules… asks "From file" / "From link". "From link" opens
  a field for an `lxbox://rules/…` link or an `https://` address of a rules
  file; a matching link on the clipboard is put there.
- An `lxbox://` link with another action from outside: "This link is not
  supported by this app version".

### Confirmation

Always the existing import preview: rules with checkboxes, warnings, Cancel
and "Import (N)". A rule with no target at all comes disabled, sent to `vpn-1`,
with "No target — set to vpn-1, rule disabled" (contract rule: the side puts
its main direction; in the launcher it is the first main direction). Nothing changes before "Import". On top of it:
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

Agreed with the launcher on 2026-12-21.

- The wrapper `{app, kind: "rules", format: 2, …}` and its reading rules go
  into the contract (`BACKUP.md`, a schema, corpus cases): every record gets a
  new id; a foreign `num` is dropped; a target the recipient does not have
  sends the rule to the side's main direction, disabled with a warning. The
  contract names no literal tag for the main direction. A rule with no target
  comes disabled too. The unpacked data is limited to 5 MB; the 4000 limit is
  for writing only; lenient reading has a fixed order (above); `format: 1` is
  not in the contract (BACKUP.md §12). The launcher writes
  the contract; L×Box takes it by the usual sync. Draft passed through the
  project lead.
- Of the actions under `lxbox://` both sides accept `rules`, `sub` and `node`
  from outside.
- The launcher's entry is different: a button on its Rules tab with its own
  preview window. The reading rules are the same.

## Subscription and server links

Owner, 2026-12-23, "yes" to the proposal: a tap on such a link offers to add a
subscription or a server and asks first, in L×Box and in the launcher. The norm
is contract 1.1.260, BACKUP.md section 13; shared cases are in
`corpus/lxbox_link/`.

- `lxbox://sub/<data>` is a subscription address with an optional `#name`;
  `lxbox://node/<data>` is what the paste accepts as a server, one or several.
  The data is base64url, percent-encoded or open; the contract says how to tell
  them apart.
- **The slash form.** Owner, 2026-12-23: "change the format everywhere". In
  `lxbox://rules:<data>` a browser takes the data for a port number and rejects
  the address. Checked with a mouse click in Chrome 159: the colon form does not
  call the app, `lxbox://X/…` does, and `//`, `#`, `&`, `%`, `+` arrive intact.
  The earlier check with `adb VIEW` went past the browser and did not show it.
- **From outside:** the Servers screen and the usual add confirmation, titled
  "Add servers", with the full address or a line per server. From the clipboard,
  the input field and a QR code the same confirmation opens. `lxbox://rules/`
  from the clipboard or a QR code opens the rules preview.
- Nothing is added or downloaded before "Add". The name goes to the
  subscription's name; a pasted plain address works as before.
- A subscription that is already there is added again, as with a pasted address.
- A link that comes during a cold start waits until the sources are read.
- Reasons: "This link is empty or damaged", "This link has no subscription
  address", "This link has a subscription address instead of a server", "This
  link is too large", "This link is not supported by this app version".

## Not covered

A QR code of a link, "Share as link", "copy as an lxbox link" for a
subscription or a server, paste of an `lxbox://` link inside a folder.

## Verification

- Unit tests: encode → decode round trip, lenient decoding, limit, errors.
- Emulator: export → Copy as link → open the link from outside (adb VIEW) →
  preview → import; Import → From link with the link and with an https
  address; a damaged link; Cancel during the download.
- Subscription and server links: the shared corpus
  (`lxbox_link_corpus_test.dart`), the confirmation and "nothing is added
  without Add" (`lxbox_link_add_test.dart`). Emulator: a tap on a page in
  Chrome, cold start and a running app — not done yet.
