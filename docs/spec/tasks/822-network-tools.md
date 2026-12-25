# 822 — Network and key tools in Diagnostics

| Field | Value |
|-------|-------|
| Status | In progress: "Where it goes" is written; the other tools come after it |
| Start date | 2026-12-26 |
| End date | — |
| Related specs | [url-check](../features/013-DIAGNOSTICS/FUNCTIONS/url-check.md), [027-DEBUG_API](../features/027-DEBUG_API/FEATURE.md); core: SPEC 139 §3.7 `MatchRoute` |

## Problem

The app does not answer where a site or an app will go before it is opened: which
rule takes it, because of which rule set, through which server.

## Solution

The URL Check tab becomes **Address check**. The owner approved the drawing on
2026-12-26.

- **Where it goes** is counted on Enter or 0.8 s after the last letter, without
  opening the site: the Direction and the server, the rule, the rule set by which
  it matched, the other sets that hold the address, the address from DNS. A new
  count cancels the old one.
- The former check with all its settings and history stays below. Its stages are
  grouped into Route, DNS, Connection, TLS and Response; each opens the core's
  stages. The depth, headers and "From scratch" rows stay under a result.
- The answer comes from the core's `MatchRoute`, with the inbound and the package
  of real traffic. DNS is asked as an app behind TUN does, otherwise rules and
  sets by IP cannot be decided. The protocol and client are left to the sniffer.
- No rule matched — "By default". A rule the core could not decide is named with
  the reason. A failed call shows its text.
- `POST /diagnostics/route` gives the same to the Debug API and to the AI chat (a
  read, no card).

## Verification

Unit and widget tests: the answer of the core, no matched rule, a refusal, a failed
call, the pause and the cancelled count, the VPN off, a 320 dp screen with a large font.

## Unresolved / follow-up

The other tools: time, keys, rule sets, DNS and WHOIS, servers for one address.
