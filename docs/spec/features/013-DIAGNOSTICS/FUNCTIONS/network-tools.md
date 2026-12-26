[English](network-tools.md) · [Русский](network-tools.ru.md)

# Network and key tools

Answers about one site, the phone's clock and new keys, in the Diagnostics section.

| Field | Value |
|-------|-------|
| Feature | [013-DIAGNOSTICS](../FEATURE.md) |
| Promises | P29 |
| State | 🚧 written with the code, 2026-12-26 |

## What it does

The Diagnostics section is a list of tools in three blocks: Site, Network, Keys and time.

| Tool | Answers |
|---|---|
| Address check → "Where it goes" | the rule, the server and the DNS answer for a typed address, without opening the site |
| Which server opens it | whether the site opens directly and through each server, and at which step it fails |
| Which rule set holds it | the downloaded rule sets with this name or its addresses, and their rules |
| DNS and WHOIS | the records from the phone's network, from the VPN and from a chosen server side by side; the owner of the name or address |
| Exact time | how far the phone's clock is off; 30 s and more stops some servers |
| WireGuard keys, UUID | new keys; a public key from a private one |

## Rules and invariants

- A tool only reads: the choice of servers and the settings stay as they were.
- Nothing is asked before "Check the site"; at the Route depth the site is not opened.
- "Which server opens it" checks 20 servers at most, 3 at a time; Stop keeps what is ready.
- Different DNS answers are not called tampering without a clear sign.
- A set that was not read in full is named "not checked", never "no".
- The key screens store nothing; a key made in the AI chat is kept in that conversation.
- With the VPN on, the screens that also ask the phone's network say so before the
  check: the operator will see the name of the site. The Debug API and the assistant do
  not ask past the VPN unless told to (`system`, `direct`).

## Boundaries

- With the VPN off the way and the servers are unknown; the rest works.
- Before Android 10 the phone's network gives only addresses.

## Revisions

| # | Task | Status | What |
|---|------|--------|------|
| 1 | [822](../../../tasks/822-network-tools.md) | In progress | The list of tools and six new ones |
