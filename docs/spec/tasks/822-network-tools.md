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

- Nothing is asked before the check: **Where it goes** appears after "Check the
  site" or Enter, and picking an address from the list only fills the field (owner,
  2026-12-26). It names the Direction and the server, the rule, the rule set by which
  it matched, the other sets that hold the address, the address from DNS. A new
  address, app or depth removes the result.
- The depth decides what is shown. Route: only "Where it goes", the site is not
  opened. DNS: only the address from DNS. Connection only and Full: "Where it goes", then
  DNS, Connection, TLS and Response; each step opens the core's stages.
- After a connection the block shows the way it really took (the `route`, `group`
  and `dial` stages); the arrow of its first row opens those stages. A different rule
  or Direction than `MatchRoute` answered goes into the copied report as one line;
  another server of the same group is balancing, not a difference.
- The core takes the earliest failure for the cause, so a DNS query of one type
  without an answer hides the real one. When another query gave the address, the
  cause is the first failure outside the app's DNS.
- The core starts TLS with the site together with the connection to the server, so a
  step is timed after the end of the one before; the arrow keeps the core's own
  times. An answer of DNS taken ready is marked "from cache".
- An address blocked by a rule is not a failure: "Blocked by the rule …", no steps
  after the route. A failure names the step and the cause in words.
- 403, 407, 429 and 451 — the site refused, 5xx — an error of the site; any other answer,
  401 and 404 too, means that the site was reached.
- The known reasons and finding details of the core are shown in words, an unknown
  reason as it is; unknown details stay in the copied report.
- The answer comes from the core's `MatchRoute`, with the inbound and the package
  of real traffic. DNS is asked as an app behind TUN does, otherwise rules and
  sets by IP cannot be decided. The protocol and client are left to the sniffer.
- No rule matched — "By default". A rule the core could not decide is named with
  the reason. A failed call shows its text.
- `POST /diagnostics/route` gives the same to the Debug API and to the AI chat (a
  read, no card).

## Verification

Unit and widget tests: the answer of the core, no matched rule, a refusal, a failed
call, a stopped check, the way of the connection against the answer of `MatchRoute`,
the VPN off, a 320 dp screen with a large font.

## Unresolved / follow-up

The other tools: time, keys, rule sets, DNS and WHOIS, servers for one address.
